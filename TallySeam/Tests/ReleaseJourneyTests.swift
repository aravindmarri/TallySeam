import SwiftData
import XCTest
@testable import TallySeam

/// Whole journeys on the real store (2.2): each one follows the same money from the first tap to the totals, through
/// the models and repositories the screens use. Synthetic data only.
@MainActor
final class ReleaseJourneyTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    @MainActor
    private struct Store {
        let persistence: PersistenceService
        let transactions: TransactionRepository
        let bills: BillRepository
        let obligations: ObligationRepository
        let liabilities: LiabilityRepository
        let drafts: InboxDraftRepository
        let movements: MoneyMovementRepository
        let investments: InvestmentRepository
        let checking: UUID, savings: UUID, card: UUID
        let kinds: [UUID: CategoryKind]
        var context: ModelContext { persistence.context }
        func all() throws -> [TransactionRecord] { try transactions.allRecords() }
        func category(_ name: String) throws -> UUID {
            try XCTUnwrap(context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.name == name }).id
        }
    }

    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let checking = PaymentMethod(name: "Synthetic Checking", type: .debitCard), savings = PaymentMethod(name: "Synthetic Savings", type: .bankTransfer),
            card = PaymentMethod(name: "Synthetic Card", type: .creditCard)
        [checking, savings, card].forEach { p.context.insert($0) }
        try p.context.save()
        let categories = try p.context.fetch(FetchDescriptor<SpendingCategory>())
        return Store(persistence: p, transactions: TransactionRepository(context: p.context), bills: BillRepository(context: p.context, calendar: calendar),
                     obligations: ObligationRepository(context: p.context, calendar: calendar),
                     liabilities: LiabilityRepository(context: p.context, calendar: calendar), drafts: InboxDraftRepository(context: p.context),
                     movements: MoneyMovementRepository(context: p.context),
                     investments: InvestmentRepository(context: p.context), checking: checking.id, savings: savings.id, card: card.id,
                     kinds: Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.kind) }))
    }

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private var now: Date { at(2026, 12, 21) }

    private func model(_ s: Store, _ route: QuickCaptureRoute = .new(.expense)) throws -> QuickCaptureModel {
        let m = QuickCaptureModel(route: route, currencyCode: "USD", saver: s.transactions, drafts: s.drafts, movements: s.movements,
                                  obligations: s.obligations, calendar: calendar, now: now)
        m.load(try QuickCaptureLoader.load(context: s.context, carryingFor: m.carryLookupIds), now: now)
        return m
    }

    private func saved(_ m: QuickCaptureModel, file: StaticString = #filePath, line: UInt = #line) throws -> TransactionRecord {
        m.save(now: now)
        guard case .saved(let r) = m.phase else {
            XCTFail("not saved: \(m.errorMessage ?? "") \(m.issues.map(\.message))", file: file, line: line)
            throw CancellationError()
        }
        return r
    }

    private func amount(_ m: QuickCaptureModel, _ text: String) { XCTAssertTrue(m.setAmountInput(text, decimalSeparator: ".")) }

    /// Spending and income as Home and Reports count them.
    private func totals(_ s: Store, in month: Date? = nil) throws -> [Int64] {
        let counted = LedgerReporting.reportingRecords(try s.all(), ledger: try s.liabilities.ledger())
        let sum = FinanceCalculationService(calendar: calendar).summary(of: counted, in: calendar.monthRange(containing: month ?? now), currencyCode: "USD")
        return [sum.expenseMinorUnits, sum.incomeMinorUnits]
    }

    private func bill(_ s: Store) throws -> RecurringBill {
        let all = try s.context.fetch(FetchDescriptor<RecurringBill>())
        XCTAssertEqual(all.count, 1)
        return try XCTUnwrap(all.first)
    }

    // MARK: B. A subscription from its first payment to its history

    func testJourneyBSubscriptionPaidEditedPausedResumedCancelled() throws {
        let s = try makeStore(), m = try model(s)
        amount(m, "17.99")
        m.setMerchant("Netflix")
        m.acceptSuggestion()
        let first = try saved(m)
        let b = try bill(s)
        XCTAssertEqual(try totals(s), [1_799, 0])
        XCTAssertEqual(b.nextDueDate, at(2027, 1, 21))

        // The price goes up: only what is expected changes.
        var edit = BillDraft(currencyCode: "USD", nextDueDate: b.nextDueDate)
        edit.editingId = b.id
        edit.title = "Netflix"
        edit.amountText = "19.99"
        edit.categoryId = b.categoryId
        edit.rule = .monthly
        try s.bills.save(edit, now: now)
        XCTAssertEqual(try totals(s), [1_799, 0])

        // Paused over January, resumed in February: January is skipped, never recorded.
        try s.obligations.pause(billId: b.id)
        XCTAssertTrue(try s.obligations.options().isEmpty)
        XCTAssertEqual(try s.obligations.resume(billId: b.id, now: at(2027, 2, 2)), at(2027, 2, 21))
        XCTAssertEqual(try s.all().count, 1)

        try s.bills.markPaid(billId: b.id, payment: .newTransaction(amountMinorUnits: 1_999, date: at(2027, 2, 21), paymentMethodId: s.card), now: at(2027, 2, 21))
        XCTAssertEqual(b.nextDueDate, at(2027, 3, 21))
        XCTAssertEqual(try totals(s, in: at(2027, 1, 15)), [0, 0])
        XCTAssertEqual(try totals(s, in: at(2027, 2, 15)), [1_999, 0])

        try s.obligations.cancel(billId: b.id, now: at(2027, 3, 1))
        XCTAssertFalse(b.isActive)
        XCTAssertEqual(try s.bills.payments(billId: b.id).map(\.amountMinorUnits), [1_999, 1_799])
        XCTAssertEqual(try s.bills.payments(billId: b.id).last?.id, first.id)
        XCTAssertEqual(try totals(s), [1_799, 0], "Cancelling changes no past total")
        XCTAssertTrue(try s.obligations.options().isEmpty)
    }

    // MARK: C. An upcoming bill, paid, undone and paid again

    func testJourneyCUpcomingBillPaidUndonePaidAgain() throws {
        let s = try makeStore(), plan = try model(s, .newObligation(.bill))
        amount(plan, "150")
        plan.setMerchant("Electricity")
        plan.updateSetup { $0.dueDate = self.at(2026, 12, 28) }
        plan.save(now: now)
        XCTAssertEqual(plan.phase, .scheduled(title: "Electricity", kind: .bill))
        let b = try bill(s)
        XCTAssertEqual(try totals(s), [0, 0], "Upcoming isn't spent")
        XCTAssertTrue(try s.all().isEmpty)

        let m = try model(s, .payObligation(b.id))
        _ = try saved(m)
        XCTAssertEqual(try totals(s), [15_000, 0])
        XCTAssertEqual(b.nextDueDate, at(2027, 1, 28))

        m.undo { _ in false }
        XCTAssertTrue(m.isEditing)
        XCTAssertEqual(try totals(s), [0, 0])
        XCTAssertEqual(b.nextDueDate, at(2026, 12, 28))
        XCTAssertTrue(b.isActive)

        _ = try saved(m)
        XCTAssertEqual(try totals(s), [15_000, 0])
        XCTAssertEqual(try s.bills.payments(billId: b.id).count, 1)
        XCTAssertEqual(b.nextDueDate, at(2027, 1, 28), "One payment, one period")
    }

    // MARK: D. Money moved between two accounts

    func testJourneyDTransferCountsNowhereAndUndoRemovesIt() throws {
        let s = try makeStore(), m = try model(s, .new(.transfer))
        amount(m, "500")
        m.selectMethod(s.checking)
        m.chooseDestination(.account(s.savings))
        let r = try saved(m)
        XCTAssertEqual(r.amountMinorUnits, 50_000)
        XCTAssertEqual([r.paymentMethodId, r.transferDestinationPaymentMethodId], [s.checking, s.savings])
        XCTAssertEqual(try totals(s), [0, 0])
        m.save(now: now)
        XCTAssertEqual(try s.all().count, 1, "A second tap records nothing")
        m.undo { _ in false }
        XCTAssertTrue(try s.all().isEmpty)
    }

    // MARK: E. A card purchase and the card's repayment

    func testJourneyECardPurchaseIsSpentOnceWhenTheCardIsPaidOff() throws {
        let s = try makeStore(), buy = try model(s)
        amount(buy, "80")
        buy.setMerchant("Grocer")
        buy.selectCategory(try s.category("Groceries"))
        buy.selectMethod(s.card)
        let purchase = try saved(buy)
        XCTAssertEqual(try totals(s), [8_000, 0])

        let repay = try model(s, .new(.transfer))
        amount(repay, "80")
        repay.selectMethod(s.checking)
        repay.chooseDestination(.card(s.card))
        let repayment = try saved(repay)
        XCTAssertEqual(try s.all().count, 2)
        XCTAssertEqual(try totals(s), [8_000, 0], "The repayment isn't spending again")
        XCTAssertEqual(try s.liabilities.classification(transactionId: repayment.id)?.purpose, .creditCardRepayment)

        // Deleting the purchase leaves the repayment, which still counts nowhere.
        try s.transactions.delete(id: purchase.id)
        XCTAssertEqual(try s.all().map(\.id), [repayment.id])
        XCTAssertEqual(try totals(s), [0, 0])
    }

    // MARK: F. An expense becomes a subscription and is taken off it again

    func testJourneyFConvertUnlinkAndRelinkKeepOneExpense() throws {
        let s = try makeStore(), m = try model(s)
        amount(m, "25")
        m.setMerchant("Cloud Storage")
        let expense = try saved(m)
        var setup = ObligationSetup(kind: .subscription, isPaid: true)
        setup.rule = .monthly
        let receipt = try s.obligations.convert(transactionId: expense.id, to: setup, now: now)
        let b = try bill(s)
        XCTAssertEqual(try s.bills.payments(billId: b.id).map(\.id), [expense.id])
        XCTAssertEqual(try totals(s), [2_500, 0])
        XCTAssertEqual(b.nextDueDate, at(2027, 1, 21))

        try s.obligations.unlink(transactionId: expense.id, now: now)
        XCTAssertEqual(try s.all().map(\.id), [expense.id])
        XCTAssertNil(try s.all().first?.recurringBillId)
        XCTAssertEqual(try totals(s), [2_500, 0])
        XCTAssertEqual(b.nextDueDate, now, "The period it paid is owed again")

        XCTAssertTrue(try s.obligations.link(transactionId: expense.id, toBill: receipt.billId, now: now), "It pays that period again")
        XCTAssertEqual(try s.bills.payments(billId: b.id).map(\.id), [expense.id])
        XCTAssertEqual(b.nextDueDate, at(2027, 1, 21))
        XCTAssertEqual(try s.all().count, 1)
    }

    // MARK: K. Net worth from what is stored

    func testJourneyKNetWorthFollowsBalancesNotTransactions() throws {
        let s = try makeStore()
        func overview() throws -> NetWorthOverview {
            NetWorthOverview.make(snapshots: try s.context.fetch(FetchDescriptor<MonthlySnapshot>()).map(\.balances),
                                  holdings: try s.context.fetch(FetchDescriptor<Investment>()).map(\.holding),
                                  ledger: try s.liabilities.ledger(), currencyCode: "USD", now: now, calendar: calendar)
        }
        XCTAssertTrue(try overview().isEmpty)
        try s.investments.recordSnapshot(month: 202612, currencyCode: "USD", cash: 10_000, bank: 500_000, investments: 0, creditCardDebt: 20_000, now: now)
        let fund = try s.investments.add(ticker: "TST", name: "Test Fund", kind: .etf, shareMicros: 10_000_000, purchasePriceMinorUnits: 9_000,
                                         currentPriceMinorUnits: 10_000, currencyCode: "USD", now: now)
        let loan = try s.liabilities.createLoan(LoanRecord(name: "Car loan", kind: .auto, currencyCode: "USD", createdAt: now), balanceMinorUnits: 300_000,
                                                asOf: at(2026, 12, 1), now: now)
        _ = try s.liabilities.createDebt(PersonalDebtRecord(direction: .lent, counterparty: "Sam", originalMinorUnits: 7_000, currencyCode: "USD",
                                                            date: now, createdAt: now), now: now)
        let before: Int64 = 10_000 + 500_000 + 100_000 + 7_000 - 20_000 - 300_000
        XCTAssertEqual(try overview().netWorthMinorUnits, before)

        // An ordinary expense and a transfer never move reported balances.
        let m = try model(s)
        amount(m, "40")
        _ = try saved(m)
        XCTAssertEqual(try overview().netWorthMinorUnits, before)

        // A price, a corrected check-in and a euro balance.
        try s.investments.updatePrice(fund, currentPriceMinorUnits: 12_000, now: now)
        XCTAssertEqual(try overview().netWorthMinorUnits, before + 20_000)
        try s.investments.recordSnapshot(month: 202612, currencyCode: "USD", cash: 10_000, bank: 510_000, investments: 0, creditCardDebt: 20_000, now: now)
        try s.investments.recordSnapshot(month: 202612, currencyCode: "EUR", cash: 0, bank: 999_900, investments: 0, creditCardDebt: 0, now: now)
        XCTAssertEqual(try overview().netWorthMinorUnits, before + 30_000, "The month is replaced, and euros are never added to dollars")
        XCTAssertEqual(try s.liabilities.ledger().loans.map(\.id), [loan.id])
    }
}
