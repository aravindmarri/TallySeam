import SwiftData
import XCTest
@testable import TallySeam

/// Defects found in the 2.2 release audit (docs/release/PRODUCTION_AUDIT.md). Each test fails on version 2.2 for the
/// defect named above it. Synthetic data only.
@MainActor
final class ReleaseRegressionTests: XCTestCase {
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
        let categories = try p.context.fetch(FetchDescriptor<SpendingCategory>())
        return Store(persistence: p, transactions: TransactionRepository(context: p.context), bills: BillRepository(context: p.context, calendar: calendar),
                     obligations: ObligationRepository(context: p.context, calendar: calendar),
                     liabilities: LiabilityRepository(context: p.context, calendar: calendar), drafts: InboxDraftRepository(context: p.context),
                     movements: MoneyMovementRepository(context: p.context),
                     kinds: Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.kind) }))
    }

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private var now: Date { at(2026, 12, 21) }

    private func entry(_ amount: String, _ merchant: String, _ choice: ObligationChoice, on date: Date? = nil) -> TransactionComposition {
        var d = TransactionDraft(currencyCode: "USD", date: date ?? now)
        d.amountText = amount
        d.merchant = merchant
        return TransactionComposition(draft: d, obligation: choice)
    }

    private func scheduled(_ s: Store, _ name: String, _ amount: String, due: Date, rule: RecurrenceRule = .monthly,
                           kind: ObligationKind = .bill, category: UUID? = nil, on date: Date? = nil) throws -> RecurringBill {
        var v = ObligationSetup(kind: kind, isPaid: false)
        v.rule = rule
        v.dueDate = due
        var c = entry(amount, name, .create(v), on: date)
        c.draft.categoryId = category
        let id = try s.obligations.record(c, categoryKinds: s.kinds, now: date ?? now).billId
        return try XCTUnwrap(s.bills.fetch(id: id))
    }

    private func pay(_ s: Store, _ bill: RecurringBill, _ cents: Int64, on date: Date) throws -> TransactionRecord {
        try s.bills.markPaid(billId: bill.id, payment: .newTransaction(amountMinorUnits: cents, date: date, paymentMethodId: nil), now: date)
    }

    private func model(_ s: Store, _ route: QuickCaptureRoute = .new(.expense)) throws -> QuickCaptureModel {
        let m = QuickCaptureModel(route: route, currencyCode: "USD", saver: s.transactions, drafts: s.drafts, movements: s.movements,
                                  obligations: s.obligations, calendar: calendar, now: now)
        m.load(try QuickCaptureLoader.load(context: s.context, carryingFor: m.carryLookupIds), now: now)
        return m
    }

    /// QA-01. "Already Set Up" picks the first bill by itself; choosing another one must bring that bill's own values.
    func testChoosingAnotherBillReplacesWhatTheFirstOneFilledIn() throws {
        let s = try makeStore()
        let rent = try scheduled(s, "Rent", "1500", due: at(2026, 12, 23))
        let phone = try scheduled(s, "Phone", "60", due: at(2026, 12, 28))
        let m = try model(s)
        m.payObligation(rent.id)
        m.payObligation(phone.id)
        XCTAssertEqual(m.entry.minorUnits, 6_000)
        XCTAssertEqual(m.draft.merchant, "Phone")
        m.save(now: now)
        XCTAssertEqual(try s.bills.payments(billId: phone.id).map(\.amountMinorUnits), [6_000])
    }

    /// QA-02. A one-time bill whose only payment is deleted is owed again, as after Unlink.
    func testDeletingAOneTimeBillsPaymentMakesItOwedAgain() throws {
        let s = try makeStore()
        let bill = try scheduled(s, "Permit", "60", due: at(2026, 12, 28), rule: .once)
        let paid = try pay(s, bill, 6_000, on: now)
        XCTAssertFalse(bill.isActive)
        try s.transactions.delete(id: paid.id)
        XCTAssertTrue(try s.bills.payments(billId: bill.id).isEmpty)
        XCTAssertTrue(bill.isActive, "No payment exists, so it is still owed")
    }

    /// QA-03. Deleting the payment just recorded and paying again must not skip a month.
    func testDeletingTheLatestPaymentAndPayingAgainSkipsNoPeriod() throws {
        let s = try makeStore()
        let bill = try scheduled(s, "Electricity", "150", due: at(2026, 12, 28))
        let paid = try pay(s, bill, 15_000, on: now)
        XCTAssertEqual(bill.nextDueDate, at(2027, 1, 28))
        try s.transactions.delete(id: paid.id)
        XCTAssertEqual(bill.nextDueDate, at(2026, 12, 28), "The December bill is unpaid again")
        _ = try pay(s, bill, 15_000, on: now)
        XCTAssertEqual(try s.bills.payments(billId: bill.id).count, 1)
        XCTAssertEqual(bill.nextDueDate, at(2027, 1, 28), "One payment moves the bill one period")
    }

    /// QA-04. A bill paid late is asked about too when the same payment is entered again.
    func testASecondPaymentOnTheSameDayIsAskedAboutWhenTheFirstWasLate() throws {
        let s = try makeStore()
        let bill = try scheduled(s, "Internet", "50", due: at(2026, 12, 1), on: at(2026, 11, 20))
        _ = try pay(s, bill, 5_000, on: at(2026, 12, 20))
        XCTAssertEqual(bill.nextDueDate, at(2027, 1, 1))
        XCTAssertThrowsError(try pay(s, bill, 5_000, on: at(2026, 12, 20)), "The bill screen")
        XCTAssertThrowsError(try s.obligations.record(entry("50", "Internet", .payExisting(bill.id), on: at(2026, 12, 20)), categoryKinds: s.kinds, now: at(2026, 12, 20)),
                             "Quick Add")
        XCTAssertEqual(try s.all().count, 1)
        XCTAssertEqual(bill.nextDueDate, at(2027, 1, 1))
    }

    /// Must stay allowed after the QA-04 fix: several overdue periods caught up on one day.
    func testCatchingUpSeveralOverduePeriodsOnOneDayIsNotQuestioned() throws {
        let s = try makeStore()
        let bill = try scheduled(s, "Internet", "50", due: at(2026, 10, 1), on: at(2026, 9, 20))
        for _ in 0..<3 { _ = try pay(s, bill, 5_000, on: at(2026, 12, 20)) }
        XCTAssertEqual(try s.all().count, 3)
        XCTAssertEqual(bill.nextDueDate, at(2027, 1, 1))
    }

    /// QA-05. Payments of a deleted bill are ordinary expenses: they can be linked to its replacement.
    func testAPaymentOfADeletedBillCanJoinAnotherBill() throws {
        let s = try makeStore()
        let bill = try scheduled(s, "Internet", "50", due: at(2026, 12, 21))
        let paid = try pay(s, bill, 5_000, on: now)
        try s.bills.delete(id: bill.id)
        let again = try scheduled(s, "Internet", "50", due: at(2026, 12, 21))
        XCTAssertNoThrow(try s.obligations.link(transactionId: paid.id, toBill: again.id, now: now))
    }

    /// QA-06. Paying from the bill's screen notices the same payment already typed or imported, like Quick Add.
    func testTheBillScreenAsksAboutAPaymentAlreadyRecorded() throws {
        let s = try makeStore()
        let bill = try scheduled(s, "Internet", "50", due: at(2026, 12, 21))
        var d = TransactionDraft(currencyCode: "USD", date: now)
        d.amountText = "50"
        d.merchant = "INTERNET"
        try s.transactions.save(d, categoryKinds: s.kinds, now: now)
        XCTAssertThrowsError(try pay(s, bill, 5_000, on: now))
        XCTAssertEqual(try s.all().count, 1)
    }

    /// QA-07. A payment that is no longer an expense doesn't leave its one-time bill finished.
    func testAOneTimeBillsPaymentThatBecomesIncomeLeavesItOwed() throws {
        let s = try makeStore()
        let bill = try scheduled(s, "Permit", "60", due: at(2026, 12, 28), rule: .once)
        var d = TransactionDraft(editing: try pay(s, bill, 6_000, on: now))
        d.type = .income
        d.categoryId = nil
        XCTAssertNil(try s.transactions.save(d, categoryKinds: s.kinds, now: now).recurringBillId)
        XCTAssertTrue(bill.isActive)
    }

    /// QA-08. A spoken entry is matched when the bank posts it a day or more later, like a typed one.
    func testAVoiceEntryMatchesAStatementRowPostedLater() throws {
        let csv = "Date,Description,Amount\n2026-12-22,Blue Cafe,-6.50"
        let table = try CSVParser.parse(csv)
        let source = CSVImportSource(table: table, hasHeaderRow: true)
        func duplicates(_ from: TransactionSource) -> Int {
            let r = TransactionRecord(transactionDate: now, amountMinorUnits: 650, currencyCode: "USD", merchant: "Blue Cafe", title: "Blue Cafe",
                                      transactionType: .expense, source: from)
            return CSVTransactionImporter.plan(source: source, mapping: source.suggestedMapping(calendar: calendar, locale: Locale(identifier: "en_US")),
                                               options: CSVImportOptions(currencyCode: "USD", paymentMethodId: nil), categories: [], existing: [r],
                                               suggester: HeuristicCategorySuggestionService(), calendar: calendar).duplicateCount
        }
        XCTAssertEqual(duplicates(.manual), 1)
        XCTAssertEqual(duplicates(.voice), 1)
    }

    /// QA-09. The app's own export keeps its currencies when it is imported again (or the rows are refused).
    func testReimportingAnExportNeverRelabelsACurrency() throws {
        let yen = TransactionRecord(transactionDate: now, amountMinorUnits: 3_000, currencyCode: "JPY", title: "Ramen", transactionType: .expense)
        let csv = CSVTransactionExporter.csv(records: [yen], categoryNames: [:], paymentMethodNames: [:], calendar: calendar)
        let source = CSVImportSource(table: try CSVParser.parse(csv), hasHeaderRow: true)
        let plan = CSVTransactionImporter.plan(source: source, mapping: source.suggestedMapping(calendar: calendar, locale: Locale(identifier: "en_US")),
                                               options: CSVImportOptions(currencyCode: "USD", paymentMethodId: nil), categories: [], existing: [],
                                               suggester: HeuristicCategorySuggestionService(), calendar: calendar)
        XCTAssertTrue(plan.recordsToImport(includeDuplicates: false).allSatisfy { $0.currencyCode == "JPY" }, "¥3,000 became $3,000.00")
    }

    /// QA-10. Taking a late payment off a bill and putting it back moves the due date once in all.
    func testUnlinkingAndRelinkingALatePaymentMovesTheDueDateOnce() throws {
        let s = try makeStore()
        let bill = try scheduled(s, "Internet", "50", due: at(2026, 12, 1), on: at(2026, 11, 20))
        let paid = try pay(s, bill, 5_000, on: at(2026, 12, 20))
        try s.obligations.unlink(transactionId: paid.id, now: now)
        try s.obligations.link(transactionId: paid.id, toBill: bill.id, now: now)
        XCTAssertEqual(try s.bills.payments(billId: bill.id).count, 1)
        XCTAssertEqual(bill.nextDueDate, at(2027, 1, 1))
    }

    /// QA-11. Resuming or skipping a loan's reminder keeps the loan and its bill on the same date.
    func testSkippingALoansReminderMovesTheLoanToo() throws {
        let s = try makeStore()
        var l = LoanRecord(name: "Car loan", kind: .auto, currencyCode: "USD", createdAt: now)
        l.paymentMinorUnits = 30_000
        l.nextPaymentDate = at(2026, 12, 28)
        let loan = try s.liabilities.createLoan(l, balanceMinorUnits: 900_000, asOf: now, now: now)
        let billId = try s.liabilities.enableReminder(loanId: loan.id, now: now)
        try s.bills.skipPeriod(billId: billId)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, try s.bills.fetch(id: billId)?.nextDueDate)
        try s.obligations.pause(billId: billId)
        try s.obligations.resume(billId: billId, now: at(2027, 4, 2))
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, try s.bills.fetch(id: billId)?.nextDueDate)
    }

    /// QA-12. After Add Another, the bill choices show the store as it is now.
    func testAddAnotherOffersBillsAsTheyAreAfterTheSave() throws {
        let s = try makeStore()
        let bill = try scheduled(s, "Permit", "60", due: at(2026, 12, 28), rule: .once)
        let m = try model(s, .payObligation(bill.id))
        m.save(now: now)
        guard case .saved = m.phase else { return XCTFail(m.errorMessage ?? "not saved") }
        m.addAnother()
        XCTAssertEqual(m.obligationOptions.map(\.id), try s.obligations.options().map(\.id), "A finished bill isn't offered again")
    }

    /// QA-13. "Record anyway" answers one question about one name; another name is asked about again.
    func testAnAnsweredDuplicateQuestionIsForThatNameOnly() throws {
        let s = try makeStore()
        _ = try scheduled(s, "Rent", "900", due: at(2026, 12, 28))
        _ = try scheduled(s, "Water", "40", due: at(2026, 12, 28))
        // The same payment typed earlier, so a second question follows the first.
        var typed = TransactionDraft(currencyCode: "USD", date: now)
        typed.amountText = "900"
        typed.merchant = "Rent"
        try s.transactions.save(typed, categoryKinds: s.kinds, now: now)
        let m = try model(s)
        XCTAssertTrue(m.setAmountInput("900", decimalSeparator: "."))
        m.setMerchant("Rent")
        m.chooseKind(.bill)
        m.save(now: now)
        m.saveAllowing(try XCTUnwrap(m.pendingDuplicate), now: now)
        XCTAssertEqual(m.pendingDuplicate?.check, .payment)
        m.pendingDuplicate = nil
        m.setMerchant("Water")
        m.save(now: now)
        XCTAssertEqual(m.pendingDuplicate?.check, .name, "Water is set up already and was never asked about")
    }

    /// QA-15. A free trial's first payment isn't due before the trial ends.
    func testAnUnpaidTrialIsNotDueBeforeItEnds() throws {
        let s = try makeStore()
        var v = ObligationSetup(kind: .subscription, isPaid: false)
        v.startedOn = now
        v.trialEndsOn = at(2027, 1, 20)
        let r = try s.obligations.record(entry("9.99", "Music Club", .create(v)), categoryKinds: s.kinds, now: now)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(s.bills.fetch(id: r.billId)).nextDueDate, calendar.startOfDay(for: at(2027, 1, 20)))
    }
}
