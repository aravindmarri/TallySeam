import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Phase F money integrity: split shares stay within the expense, statement undo cleans up like a
/// normal delete, the yearly subscription figure is exact, and the donut label is honest.
/// In-memory store, synthetic data only.
@MainActor
final class PhaseFIntegrityTests: XCTestCase {
    private var persistence: PersistenceService!
    private var transactions: TransactionRepository!
    private var splits: SplitRepository!
    private var statements: StatementRepository!
    private var card: PaymentMethod!
    private var context: ModelContext { persistence.context }
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }()

    override func setUp() async throws {
        persistence = try PersistenceService(inMemory: true)
        try persistence.seedDefaultsIfNeeded()
        transactions = TransactionRepository(context: context)
        splits = SplitRepository(context: context)
        statements = StatementRepository(context: context)
        card = PaymentMethod(name: "Synthetic Card", type: .creditCard, lastFourDigits: "1111")
        context.insert(card)
        try context.save()
    }

    // MARK: Helpers

    private func day(_ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: 12)) ?? .now }

    private var kinds: [UUID: CategoryKind] {
        get throws { try ReferenceDataRepository(context: context).categoryKinds() }
    }

    /// A $30.00 expense with $20.00 owed by one synthetic person.
    private func splitExpense(paymentMethodId: UUID? = nil) throws -> TransactionRecord {
        var d = TransactionDraft(currencyCode: "USD", date: day(7, 6))
        d.title = "Synthetic Dinner"; d.amountText = "30.00"; d.paymentMethodId = paymentMethodId
        let saved = try transactions.save(d, categoryKinds: try kinds)
        let friend = try splits.addPerson(name: "Friend A")
        try splits.setSplit(transaction: saved, shares: [friend.id: 2_000])
        return saved
    }

    private func storedAmount(_ id: UUID) throws -> Int64? { try transactions.fetch(id: id)?.amountMinorUnits }

    private func saveCard(purchases: [String]) throws -> ImportedStatement {
        let text = ["Chase", "Card ending in 1111", "Opening/Closing Date 07/01/2026 - 07/31/2026", "Previous Balance $0.00",
                    "New Balance $0.00", "Purchases"] + purchases
        let p = StatementImportService.preview(text: DocumentText(pages: [DocumentPage(index: 0, lines: text, source: .plainText)]),
                                               format: .text, defaultCurrency: "USD", calendar: cal, now: day(8, 1))
        return try statements.saveStatement(p, filename: "card.pdf", fingerprint: UUID().uuidString, paymentMethodId: card.id,
                                            config: ReconciliationConfig(), calendar: cal)
    }

    private func line(_ s: ImportedStatement, _ text: String) throws -> StatementTransaction {
        try XCTUnwrap(try statements.fetchLines(statementId: s.id).first { $0.originalDescription.contains(text) })
    }

    // MARK: Split shares stay within the expense

    func testEditingSplitExpenseBelowSharesIsRefused() throws {
        let saved = try splitExpense()
        var edit = TransactionDraft(editing: saved)
        edit.amountText = "10.00"
        XCTAssertThrowsError(try transactions.save(edit, categoryKinds: try kinds)) {
            XCTAssertEqual($0 as? RepositoryError, .splitNoLongerFits)
        }
        XCTAssertEqual(try storedAmount(saved.id), 3_000, "the amount is unchanged")
        XCTAssertFalse(context.hasChanges)

        edit.amountText = "20.00"
        try transactions.save(edit, categoryKinds: try kinds)
        XCTAssertEqual(try storedAmount(saved.id), 2_000, "an amount that still covers the shares is saved")
    }

    func testSplitExpenseCantBecomeRefundIncomeOrOtherCurrency() throws {
        let saved = try splitExpense()
        var refund = TransactionDraft(editing: saved)
        refund.isRefund = true
        XCTAssertThrowsError(try transactions.save(refund, categoryKinds: try kinds)) {
            XCTAssertEqual($0 as? RepositoryError, .splitNoLongerFits)
        }
        var income = TransactionDraft(editing: saved)
        income.type = .income
        XCTAssertThrowsError(try transactions.save(income, categoryKinds: try kinds))
        var euro = TransactionDraft(editing: saved)
        euro.currencyCode = "EUR"
        XCTAssertThrowsError(try transactions.save(euro, categoryKinds: try kinds))
        let stored = try XCTUnwrap(try transactions.fetch(id: saved.id))
        XCTAssertEqual(stored.transactionType, .expense)
        XCTAssertFalse(stored.isRefund)
        XCTAssertEqual(stored.currencyCode, "USD")
    }

    func testEditingExpenseWithoutSplitIsUnchanged() throws {
        var d = TransactionDraft(currencyCode: "USD", date: day(7, 6))
        d.title = "Synthetic Lunch"; d.amountText = "30.00"
        let saved = try transactions.save(d, categoryKinds: try kinds)
        var edit = TransactionDraft(editing: saved)
        edit.amountText = "1.00"; edit.isRefund = true
        try transactions.save(edit, categoryKinds: try kinds)
        XCTAssertEqual(try storedAmount(saved.id), 100)
    }

    func testSplitStillFitsRules() {
        let r = TransactionRecord(transactionDate: day(7, 6), amountMinorUnits: 3_000, currencyCode: "USD", title: "Synthetic",
                                  transactionType: .expense)
        XCTAssertTrue(TransactionRepository.splitStillFits(shares: [], record: r, previousCurrencyCode: "EUR"))
        XCTAssertTrue(TransactionRepository.splitStillFits(shares: [1_000, 2_000], record: r, previousCurrencyCode: "USD"))
        XCTAssertFalse(TransactionRepository.splitStillFits(shares: [1_000, 2_001], record: r, previousCurrencyCode: "USD"))
        XCTAssertFalse(TransactionRepository.splitStillFits(shares: [1_000], record: r, previousCurrencyCode: "EUR"))
        XCTAssertFalse(TransactionRepository.splitStillFits(shares: [.max, 1], record: r, previousCurrencyCode: "USD"))
    }

    func testConfirmWithStatementAmountBelowSharesIsRefused() throws {
        let saved = try splitExpense(paymentMethodId: card.id)
        let s = try saveCard(purchases: ["07/06 SYNTHETIC DINNER 15.00"])
        let l = try line(s, "SYNTHETIC")
        XCTAssertThrowsError(try statements.confirm(lineId: l.id, transactionId: saved.id, useStatementAmount: true)) {
            XCTAssertEqual($0 as? RepositoryError, .splitNoLongerFits)
        }
        XCTAssertEqual(try storedAmount(saved.id), 3_000)
        XCTAssertNotEqual(l.status, .matched, "nothing is confirmed when the shares don't fit")

        // Confirming without changing the amount still works.
        try statements.confirm(lineId: l.id, transactionId: saved.id)
        XCTAssertEqual(l.status, .matched)
        XCTAssertEqual(try storedAmount(saved.id), 3_000)
    }

    // MARK: Statement undo cleans up

    func testUndoingStatementCreatedTransactionRemovesSharesAndSubscriptionLink() throws {
        let s = try saveCard(purchases: ["07/12 SYNTHETIC STORE 25.00"])
        let l = try line(s, "SYNTHETIC")
        let id = try statements.createTransaction(lineId: l.id, decision: NewTransactionDecision(type: .expense, title: "Synthetic Store"))
        let record = try statements.moneyTransaction(id: id).record
        let friend = try splits.addPerson(name: "Friend B")
        try splits.setSplit(transaction: record, shares: [friend.id: 1_000])
        let subs = SubscriptionRepository(context: context)
        let type = try subs.addType(name: "Synthetic Type")
        try subs.setType(type.id, for: id)
        XCTAssertEqual(try splits.shares(for: id).count, 1)

        try statements.undo(lineId: l.id)
        XCTAssertNil(try transactions.fetch(id: id))
        XCTAssertTrue(try splits.shares(for: id).isEmpty, "no orphan split share")
        XCTAssertNil(try subs.typeId(for: id), "no orphan subscription link")
        XCTAssertTrue(try context.fetch(FetchDescriptor<TransactionSplit>()).isEmpty)
        XCTAssertTrue(try context.fetch(FetchDescriptor<SplitPerson>()).contains { $0.id == friend.id }, "the person is kept")
    }

    // MARK: Subscription yearly figure

    func testYearlyAmountIsExactNotRoundedMonthlyTimesTwelve() {
        XCTAssertEqual(SubscriptionMath.yearlyAmount(expected: 10_000, rule: .yearly, customDays: nil), 10_000)
        XCTAssertEqual(SubscriptionMath.yearlyAmount(expected: 1_000, rule: .weekly, customDays: nil), 52_000)
        XCTAssertEqual(SubscriptionMath.yearlyAmount(expected: 1_250, rule: .monthly, customDays: nil), 15_000)
        XCTAssertEqual(SubscriptionMath.yearlyAmount(expected: 3_000, rule: .custom, customDays: 30), 36_500)
        XCTAssertEqual(SubscriptionMath.yearlyAmount(expected: 1_000, rule: .custom, customDays: 7), 52_143)   // 52142.86
        XCTAssertNil(SubscriptionMath.yearlyAmount(expected: nil, rule: .monthly, customDays: nil))
        XCTAssertNil(SubscriptionMath.yearlyAmount(expected: 100, rule: .custom, customDays: 0))
        XCTAssertEqual(SubscriptionMath.yearlyAmount(expected: .max, rule: .weekly, customDays: nil), Int64.max)
        XCTAssertEqual(SubscriptionMath.yearlyAmount(expected: .max, rule: .custom, customDays: 1), Int64.max)
        // The old figure for a $100.00 yearly bill was $99.96.
        XCTAssertEqual(SubscriptionMath.yearly(SubscriptionMath.monthlyAmount(expected: 10_000, rule: .yearly, customDays: nil) ?? 0), 9_996)
    }

    // MARK: Category donut

    func testDonutCentreIsNotLabelledAsTheExpenseTotal() {
        let groceries = UUID(), electronics = UUID()
        let records = [
            TransactionRecord(transactionDate: day(7, 3), amountMinorUnits: 10_000, currencyCode: "USD", title: "Synthetic",
                              transactionType: .expense, categoryId: groceries),
            TransactionRecord(transactionDate: day(7, 4), amountMinorUnits: 5_000, currencyCode: "USD", title: "Synthetic",
                              transactionType: .expense, categoryId: electronics, isRefund: true),
        ]
        let service = FinanceCalculationService(calendar: cal)
        let range = cal.monthRange(containing: day(7, 15))
        let slices = service.expensesByCategory(records, in: range, currencyCode: "USD").map(\.minorUnits).clampedSum()
        let expenses = service.summary(of: records, in: range, currencyCode: "USD").expenseMinorUnits
        XCTAssertEqual(slices, 10_000)
        XCTAssertEqual(expenses, 5_000)
        XCTAssertNotEqual(CategoryChart.centerTitle, "Total", "the slice sum can differ from Expenses, so it isn't called Total")
    }
}

// MARK: Split balances and refunds

extension PhaseFIntegrityTests {
    /// A refund that has split rows (from older data or a restore) no longer makes anyone owe money,
    /// matching Home and Reports, which already leave such shares out.
    func testSplitBalancesIgnoreSharesOnRefunds() {
        let person = UUID()
        let day = Date(timeIntervalSince1970: 1_780_000_000)
        let expense = TransactionRecord(transactionDate: day, amountMinorUnits: 4_000, currencyCode: "USD",
                                        title: "Dinner", transactionType: .expense)
        let refund = TransactionRecord(transactionDate: day, amountMinorUnits: 1_000, currencyCode: "USD",
                                       title: "Returned item", transactionType: .expense, isRefund: true)
        let splits = [SplitShare(transactionId: expense.id, personId: person, shareMinorUnits: 2_000),
                      SplitShare(transactionId: refund.id, personId: person, shareMinorUnits: 500)]
        let balances = SplitMath.balances(splits: splits, ledger: [], transactions: [expense, refund], currencyCode: "USD")
        XCTAssertEqual(balances[person], 2_000)
    }
}

// MARK: Split refusal only when split fields change

extension PhaseFIntegrityTests {
    /// A row stored before Phase F whose split no longer fits (here, a split expense later marked as a refund)
    /// can still have its title, category or note corrected.
    func testUnrelatedEditOfOlderSplitRowStillSaves() throws {
        let saved = try splitExpense()
        let stored = try XCTUnwrap(try transactions.fetch(id: saved.id))
        stored.isRefund = true
        try context.save()

        var edit = TransactionDraft(editing: stored.record)
        edit.title = "Synthetic Dinner (corrected)"
        try transactions.save(edit, categoryKinds: try kinds)
        XCTAssertEqual(try transactions.fetch(id: saved.id)?.title, "Synthetic Dinner (corrected)")
    }

    /// Undoing a statement confirm can't put back an amount smaller than the split made after it.
    func testUndoThatWouldLeaveSharesLargerThanTheExpenseIsRefused() throws {
        let saved = try splitExpense(paymentMethodId: card.id)
        let s = try saveCard(purchases: ["07/06 SYNTHETIC DINNER 50.00"])
        let l = try line(s, "SYNTHETIC")
        try statements.confirm(lineId: l.id, transactionId: saved.id, useStatementAmount: true)
        XCTAssertEqual(try storedAmount(saved.id), 5_000)

        let confirmed = try XCTUnwrap(try transactions.fetch(id: saved.id)).record
        let friend = try splits.addPerson(name: "Friend B")
        try splits.setSplit(transaction: confirmed, shares: [friend.id: 5_000])

        XCTAssertThrowsError(try statements.undo(lineId: l.id)) {
            XCTAssertEqual($0 as? RepositoryError, .splitNoLongerFits)
        }
        XCTAssertEqual(try storedAmount(saved.id), 5_000, "nothing changed")
    }
}
