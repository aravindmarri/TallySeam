import SwiftData
import XCTest
@testable import TallySeam

/// Bills and subscriptions recorded, converted, linked and managed on the real store (2.2): one payment, one schedule,
/// one save, and nothing left behind when a save is refused. Synthetic data only.
@MainActor
final class ObligationIntegrationTests: XCTestCase {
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
        let kinds: [UUID: CategoryKind]
        var context: ModelContext { persistence.context }

        func all() throws -> [TransactionRecord] { try transactions.allRecords() }
        func allBills() throws -> [RecurringBill] { try context.fetch(FetchDescriptor<RecurringBill>()) }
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

    private func setup(_ kind: ObligationKind, paid: Bool = true, rule: RecurrenceRule = .monthly, due: Date? = nil) -> ObligationSetup {
        var s = ObligationSetup(kind: kind, isPaid: paid)
        s.rule = rule
        s.dueDate = due
        return s
    }

    private func spending(_ s: Store, in month: Date? = nil) throws -> Int64 {
        FinanceCalculationService(calendar: calendar)
            .summary(of: try s.all(), in: calendar.monthRange(containing: month ?? now), currencyCode: "USD").expenseMinorUnits
    }

    // MARK: Recording

    func testAPaidSubscriptionIsOnePaymentAndOneSchedule() throws {
        let s = try makeStore()
        let r = try s.obligations.record(entry("17.99", "Netflix", .create(setup(.subscription))), categoryKinds: s.kinds, now: now)
        let all = try s.all(), bills = try s.allBills()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(bills.count, 1)
        XCTAssertEqual(all[0].amountMinorUnits, 1_799)
        XCTAssertEqual(all[0].recurringBillId, bills[0].id)
        XCTAssertEqual(all[0].categoryId, try s.category("Subscriptions"))
        XCTAssertEqual(bills[0].title, "Netflix")
        XCTAssertEqual(bills[0].expectedAmountMinorUnits, 1_799)
        XCTAssertEqual(bills[0].nextDueDate, at(2027, 1, 21))
        XCTAssertEqual(bills[0].categoryId, try s.category("Subscriptions"))
        XCTAssertEqual(r.nextDueDate, at(2027, 1, 21))
        XCTAssertEqual(try spending(s), 1_799, "Counted once")
        XCTAssertEqual(try s.obligations.kind(of: bills[0]), .subscription)
    }

    func testAnUnpaidBillIsNotSpendingUntilItIsPaid() throws {
        let s = try makeStore()
        var c = entry("120", "City Electric", .create(setup(.bill, paid: false, due: at(2027, 1, 5))))
        c.draft.notes = "Account ends 0000"
        let r = try s.obligations.record(c, categoryKinds: s.kinds, now: now)
        XCTAssertNil(r.transaction)
        XCTAssertTrue(try s.all().isEmpty)
        let bill = try XCTUnwrap(s.allBills().first)
        XCTAssertEqual(bill.nextDueDate, at(2027, 1, 5))
        XCTAssertEqual(bill.notes, "Account ends 0000")
        XCTAssertEqual(try spending(s), 0)

        try s.obligations.record(entry("120", "City Electric", .payExisting(bill.id), on: at(2027, 1, 4)), categoryKinds: s.kinds, now: at(2027, 1, 4))
        XCTAssertEqual(try s.all().count, 1)
        XCTAssertEqual(bill.nextDueDate, at(2027, 2, 5))
        XCTAssertEqual(try spending(s, in: at(2027, 1, 4)), 12_000)
        XCTAssertEqual(try s.allBills().count, 1)
    }

    func testAVariableBillExpectsNoAmount() throws {
        let s = try makeStore()
        var v = setup(.bill)
        v.amountVaries = true
        try s.obligations.record(entry("83.10", "Water", .create(v)), categoryKinds: s.kinds, now: now)
        XCTAssertNil(try XCTUnwrap(s.allBills().first).expectedAmountMinorUnits)
        XCTAssertEqual(try s.all().first?.amountMinorUnits, 8_310)
    }

    func testAOneTimeBillFinishesWhenItIsPaid() throws {
        let s = try makeStore()
        let c = entry("60", "Permit", .create(setup(.bill, paid: false, rule: .once, due: at(2026, 12, 28))))
        try s.obligations.record(c, categoryKinds: s.kinds, now: now)
        let bill = try XCTUnwrap(s.allBills().first)
        XCTAssertTrue(bill.isActive)
        let paid = try s.bills.markPaid(billId: bill.id, payment: .newTransaction(amountMinorUnits: 6_000, date: now, paymentMethodId: nil), now: now)
        XCTAssertFalse(bill.isActive)
        XCTAssertEqual(bill.nextDueDate, at(2026, 12, 28))
        XCTAssertThrowsError(try s.bills.markPaid(billId: bill.id, payment: .newTransaction(amountMinorUnits: 6_000, date: now, paymentMethodId: nil), now: now))
        try s.obligations.unlink(transactionId: paid.id, now: now)
        XCTAssertTrue(bill.isActive, "Owed again")
        XCTAssertEqual(try s.all().count, 1)
    }

    func testTermsAndTypeAreSavedWithTheSubscription() throws {
        let s = try makeStore()
        let type = try XCTUnwrap(s.context.fetch(FetchDescriptor<SubscriptionType>()).first)
        var v = setup(.subscription, paid: false, due: at(2027, 1, 10))
        v.typeId = type.id
        v.paysAutomatically = true
        v.remindersOn = false
        v.startedOn = at(2026, 12, 10)
        v.trialEndsOn = at(2027, 1, 10)
        try s.obligations.record(entry("9.99", "Music Club", .create(v)), categoryKinds: s.kinds, now: now)
        let bill = try XCTUnwrap(s.allBills().first)
        XCTAssertEqual(try s.bills.terms(billId: bill.id), BillTermsRecord(billId: bill.id, paysAutomatically: true, remindersOff: true,
                                                                          startedOn: at(2026, 12, 10), trialEndsOn: at(2027, 1, 10)))
        XCTAssertEqual(try SubscriptionRepository(context: s.context).typeId(for: bill.id), type.id)
        XCTAssertEqual(try BillTermsStore.silencedBillIds(context: s.context), [bill.id])
        try s.bills.delete(id: bill.id)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<BillTerms>()), 0)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<SubscriptionLink>()), 0)
    }

    func testADeletedSubscriptionsCategoryComesBack() throws {
        let s = try makeStore()
        let id = try s.category("Subscriptions")
        for c in try s.context.fetch(FetchDescriptor<SpendingCategory>()) where c.id == id { s.context.delete(c) }
        try s.context.save()
        try s.obligations.record(entry("5", "News", .create(setup(.subscription))), categoryKinds: s.kinds.filter { $0.key != id }, now: now)
        XCTAssertEqual(try s.all().first?.categoryId, try s.category("Subscriptions"))
        XCTAssertEqual(try s.obligations.options().first?.kind, .subscription)
    }

    // MARK: Never twice

    func testTheSameEntryIsNeverSavedTwice() throws {
        let s = try makeStore()
        let c = entry("17.99", "Netflix", .create(setup(.subscription)))
        try s.obligations.record(c, categoryKinds: s.kinds, now: now)
        XCTAssertThrowsError(try s.obligations.record(c, allowing: Set(ObligationDuplicate.Check.allCases), categoryKinds: s.kinds, now: now)) {
            XCTAssertEqual($0 as? RepositoryError, .alreadyRecorded)
        }
        let scheduled = entry("40", "Internet", .create(setup(.bill, paid: false, due: at(2027, 1, 3))))
        try s.obligations.record(scheduled, categoryKinds: s.kinds, now: now)
        XCTAssertThrowsError(try s.obligations.record(scheduled, allowing: Set(ObligationDuplicate.Check.allCases), categoryKinds: s.kinds, now: now))
        XCTAssertEqual(try s.all().count, 1)
        XCTAssertEqual(try s.allBills().count, 2)
    }

    func testASecondPaymentOfOnePeriodIsAskedAbout() throws {
        let s = try makeStore()
        let r = try s.obligations.record(entry("50", "Internet", .create(setup(.bill))), categoryKinds: s.kinds, now: now)
        let again = entry("50", "Internet", .payExisting(r.billId), on: at(2026, 12, 22))
        XCTAssertThrowsError(try s.obligations.record(again, categoryKinds: s.kinds, now: now)) {
            XCTAssertEqual(($0 as? ObligationDuplicate)?.check, .period)
        }
        XCTAssertThrowsError(try s.bills.markPaid(billId: r.billId, payment: .newTransaction(amountMinorUnits: 5_000, date: now, paymentMethodId: nil), now: now))
        XCTAssertEqual(try s.all().count, 1)
        XCTAssertEqual(try s.allBills().first?.nextDueDate, at(2027, 1, 21), "A refused payment moves nothing")
        try s.obligations.record(again, allowing: [.period], categoryKinds: s.kinds, now: now)
        XCTAssertEqual(try s.all().count, 2)
        XCTAssertEqual(try s.allBills().first?.nextDueDate, at(2027, 2, 21))
    }

    func testABillWithTheSameNameIsAskedAbout() throws {
        let s = try makeStore()
        try s.obligations.record(entry("17.99", "Netflix", .create(setup(.subscription))), categoryKinds: s.kinds, now: now)
        let again = entry("17.99", "NETFLIX", .create(setup(.subscription)), on: at(2027, 1, 21))
        XCTAssertThrowsError(try s.obligations.record(again, categoryKinds: s.kinds, now: at(2027, 1, 21))) {
            XCTAssertEqual(($0 as? ObligationDuplicate)?.check, .name)
        }
        XCTAssertEqual(try s.allBills().count, 1)
    }

    func testAPaymentAlreadyTypedOrImportedIsAskedAbout() throws {
        let s = try makeStore()
        var typed = TransactionDraft(currencyCode: "USD", date: at(2026, 12, 20))
        typed.amountText = "17.99"
        typed.merchant = "NETFLIX.COM"
        typed.source = .statementImport
        let existing = try s.transactions.save(typed, categoryKinds: s.kinds, now: now)
        XCTAssertThrowsError(try s.obligations.record(entry("17.99", "Netflix", .create(setup(.subscription))), categoryKinds: s.kinds, now: now)) {
            guard case .paymentAlreadyRecorded(let id, _, _)? = $0 as? ObligationDuplicate else { return XCTFail("\($0)") }
            XCTAssertEqual(id, existing.id)
        }
        XCTAssertTrue(try s.allBills().isEmpty, "Nothing is kept from the refused save")
        XCTAssertEqual(try s.all().count, 1)
    }

    // MARK: All or nothing

    func testARefusedSaveLeavesNothingBehind() throws {
        let s = try makeStore()
        var c = entry("50", "Rent", .create(setup(.bill)))
        c.carried = CarriedPurpose(purpose: .moneyLent, counterparty: "Sam", debtDirection: .lent)
        XCTAssertThrowsError(try s.obligations.record(c, categoryKinds: s.kinds, now: now)) { XCTAssertEqual($0 as? ObligationIssue, .otherPurpose) }
        XCTAssertTrue(try s.all().isEmpty)
        XCTAssertTrue(try s.allBills().isEmpty)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<BillTerms>()), 0)

        c.carried = nil
        c.inboxDraftId = UUID()
        XCTAssertThrowsError(try s.obligations.record(c, categoryKinds: s.kinds, now: now), "The inbox entry is already gone")
        XCTAssertTrue(try s.allBills().isEmpty)
        try s.context.save()
        XCTAssertTrue(try s.all().isEmpty, "Nothing was left pending for a later save")
    }

    func testAPaymentThatCannotBeSavedDoesNotMoveTheBill() throws {
        let s = try makeStore()
        let r = try s.obligations.record(entry("50", "Internet", .create(setup(.bill, paid: false, due: at(2026, 12, 25)))), categoryKinds: s.kinds, now: now)
        XCTAssertThrowsError(try s.obligations.record(entry("0", "Internet", .payExisting(r.billId)), categoryKinds: s.kinds, now: now))
        XCTAssertEqual(try s.allBills().first?.nextDueDate, at(2026, 12, 25))
        XCTAssertTrue(try s.all().isEmpty)
    }

    func testAnInboxEntryIsFinishedInTheSameSaveAndComesBackWithUndo() throws {
        let s = try makeStore()
        let c0 = entry("17.99", "Netflix", .create(setup(.subscription)))
        var carried = CarriedPurpose(purpose: .expense)
        carried.obligation = c0.obligation
        let kept = try s.drafts.saveDraft(c0.draft, carrying: carried, replacing: nil, now: now)
        XCTAssertEqual(try s.drafts.carriedPurpose(draftId: kept.id)?.obligation, c0.obligation)
        var c = c0
        c.inboxDraftId = kept.id
        let r = try s.obligations.record(c, categoryKinds: s.kinds, now: now)
        XCTAssertEqual(try s.drafts.count(), 0)
        try s.obligations.undo(r, restoringDraft: kept, carrying: carried)
        XCTAssertEqual(try s.drafts.count(), 1)
        XCTAssertEqual(try s.drafts.carriedPurpose(draftId: kept.id)?.obligation, c0.obligation)
        XCTAssertTrue(try s.all().isEmpty)
        XCTAssertTrue(try s.allBills().isEmpty)
    }

    func testUndoPutsTheScheduleBack() throws {
        let s = try makeStore()
        let first = try s.obligations.record(entry("50", "Internet", .create(setup(.bill, paid: false, due: at(2026, 12, 25)))), categoryKinds: s.kinds, now: now)
        let paid = try s.obligations.record(entry("50", "Internet", .payExisting(first.billId)), categoryKinds: s.kinds, now: now)
        XCTAssertEqual(try s.allBills().first?.nextDueDate, at(2027, 1, 25))
        try s.obligations.undo(paid)
        XCTAssertEqual(try s.allBills().first?.nextDueDate, at(2026, 12, 25))
        XCTAssertTrue(try s.all().isEmpty)
        XCTAssertEqual(try s.allBills().count, 1)
    }

    func testAPurposeCanGoWithABill() throws {
        let s = try makeStore()
        var c = entry("30", "Design App", .create(setup(.subscription)))
        c.carried = CarriedPurpose(purpose: .reimbursableExpense, counterparty: "Work", expectedBackMinorUnits: 3_000)
        let r = try s.obligations.record(c, categoryKinds: s.kinds, now: now)
        XCTAssertEqual(try s.liabilities.classification(transactionId: XCTUnwrap(r.transaction).id)?.purpose, .reimbursableExpense)
    }

    // MARK: Transactions that already exist

    func testConvertingKeepsTheTransactionAndTheSpending() throws {
        let s = try makeStore()
        var d = TransactionDraft(currencyCode: "USD", date: at(2026, 12, 10))
        d.amountText = "25"
        d.merchant = "Cloud Storage"
        d.notes = "Family plan"
        d.receiptId = UUID()
        d.categoryId = try s.category("Shopping")
        let before = try s.transactions.save(d, categoryKinds: s.kinds, now: at(2026, 12, 10))
        let spent = try spending(s)
        let r = try s.obligations.convert(transactionId: before.id, to: setup(.subscription), now: now)
        let after = try XCTUnwrap(s.all().first)
        XCTAssertEqual(try s.all().count, 1)
        XCTAssertEqual(after.id, before.id)
        XCTAssertEqual(after.amountMinorUnits, 2_500)
        XCTAssertEqual(after.transactionDate, before.transactionDate)
        XCTAssertEqual(after.receiptId, before.receiptId)
        XCTAssertEqual(after.notes, "Family plan")
        XCTAssertEqual(after.createdAt, before.createdAt)
        XCTAssertEqual(after.recurringBillId, r.billId)
        XCTAssertEqual(after.categoryId, try s.category("Subscriptions"))
        XCTAssertEqual(try spending(s), spent)
        XCTAssertEqual(r.nextDueDate, at(2027, 1, 10))
        XCTAssertThrowsError(try s.obligations.convert(transactionId: before.id, to: setup(.bill), now: now)) {
            XCTAssertEqual($0 as? ObligationIssue, .alreadyLinked)
        }
    }

    func testAnOldPaymentJoinsTheHistoryWithoutMovingTheBill() throws {
        let s = try makeStore()
        let r = try s.obligations.record(entry("50", "Internet", .create(setup(.bill, paid: false, due: at(2026, 12, 25)))), categoryKinds: s.kinds, now: now)
        func expense(_ date: Date) throws -> UUID {
            var d = TransactionDraft(currencyCode: "USD", date: date)
            d.amountText = "50"
            d.merchant = "Internet"
            return try s.transactions.save(d, categoryKinds: s.kinds, now: now).id
        }
        let old = try expense(at(2026, 10, 25)), current = try expense(at(2026, 12, 20))
        XCTAssertFalse(try s.obligations.link(transactionId: old, toBill: r.billId, now: now))
        XCTAssertEqual(try s.allBills().first?.nextDueDate, at(2026, 12, 25))
        XCTAssertTrue(try s.obligations.link(transactionId: current, toBill: r.billId, now: now))
        XCTAssertEqual(try s.allBills().first?.nextDueDate, at(2027, 1, 25))
        XCTAssertEqual(try s.bills.payments(billId: r.billId).map(\.id), [current, old])
        try s.obligations.unlink(transactionId: current, now: now)
        XCTAssertEqual(try s.bills.payments(billId: r.billId).map(\.id), [old])
        XCTAssertEqual(try s.all().count, 2)
    }

    func testALoanPaymentCannotBecomeABill() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(LoanRecord(name: "Car loan", kind: .auto, currencyCode: "USD", createdAt: now), balanceMinorUnits: 900_000,
                                                asOf: now, now: now)
        let paid = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 30_000, date: now), now: now)
        XCTAssertThrowsError(try s.obligations.convert(transactionId: paid.transaction.id, to: setup(.bill), now: now)) {
            XCTAssertEqual($0 as? ObligationIssue, .otherPurpose)
        }
    }

    func testPayingALoansReminderRecordsOneLoanPayment() throws {
        let s = try makeStore()
        var l = LoanRecord(name: "Car loan", kind: .auto, currencyCode: "USD", createdAt: now)
        l.paymentMinorUnits = 30_000
        l.nextPaymentDate = at(2026, 12, 28)
        let loan = try s.liabilities.createLoan(l, balanceMinorUnits: 900_000, asOf: now, now: now)
        let billId = try s.liabilities.enableReminder(loanId: loan.id, now: now)
        let r = try s.obligations.record(entry("300", "Car loan", .payExisting(billId)), categoryKinds: s.kinds, now: now)
        XCTAssertEqual(try s.all().count, 1)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<LoanPayment>()), 1)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, at(2027, 1, 28))
        XCTAssertEqual(try s.bills.fetch(id: billId)?.nextDueDate, at(2027, 1, 28))
        try s.obligations.undo(r)
        XCTAssertTrue(try s.all().isEmpty)
        XCTAssertEqual(try s.bills.fetch(id: billId)?.nextDueDate, at(2026, 12, 28))
    }

    func testAnEditThatIsNoLongerAnExpenseLeavesTheBill() throws {
        let s = try makeStore()
        let r = try s.obligations.record(entry("50", "Internet", .create(setup(.bill))), categoryKinds: s.kinds, now: now)
        var d = TransactionDraft(editing: try XCTUnwrap(r.transaction))
        d.amountText = "55"
        XCTAssertEqual(try s.transactions.save(d, categoryKinds: s.kinds, now: now).recurringBillId, r.billId)
        d.type = .income
        d.categoryId = nil
        XCTAssertNil(try s.transactions.save(d, categoryKinds: s.kinds, now: now).recurringBillId)
        XCTAssertEqual(try s.allBills().count, 1)
    }

    // MARK: Managing

    func testCancellingKeepsPaymentsAndResumingSkipsWhatPassed() throws {
        let s = try makeStore()
        let r = try s.obligations.record(entry("17.99", "Netflix", .create(setup(.subscription))), categoryKinds: s.kinds, now: now)
        try s.obligations.cancel(billId: r.billId, now: at(2027, 1, 5))
        let bill = try XCTUnwrap(s.bills.fetch(id: r.billId))
        XCTAssertFalse(bill.isActive)
        XCTAssertEqual(try s.bills.terms(billId: r.billId).cancelledOn, at(2027, 1, 5))
        XCTAssertEqual(try s.bills.payments(billId: r.billId).count, 1)
        XCTAssertEqual(try spending(s), 1_799)
        XCTAssertTrue(try s.obligations.options().isEmpty)

        XCTAssertEqual(try s.obligations.resume(billId: r.billId, now: at(2027, 4, 2)), at(2027, 4, 21))
        XCTAssertTrue(bill.isActive)
        XCTAssertNil(try s.bills.terms(billId: r.billId).cancelledOn)
        XCTAssertEqual(try s.all().count, 1, "Skipped months are never recorded as payments")

        try s.obligations.pause(billId: r.billId)
        XCTAssertFalse(bill.isActive)
        XCTAssertNil(try s.bills.terms(billId: r.billId).cancelledOn, "Paused, not cancelled")
    }

    func testChangingThePriceOnlyChangesWhatIsExpected() throws {
        let s = try makeStore()
        let r = try s.obligations.record(entry("17.99", "Netflix", .create(setup(.subscription))), categoryKinds: s.kinds, now: now)
        var d = BillDraft(currencyCode: "USD", nextDueDate: at(2027, 1, 21))
        d.editingId = r.billId
        d.title = "Netflix"
        d.amountText = "19.99"
        d.categoryId = try s.category("Subscriptions")
        d.rule = .yearly
        try s.bills.save(d, now: now)
        XCTAssertEqual(try s.all().first?.amountMinorUnits, 1_799)
        XCTAssertEqual(try s.bills.fetch(id: r.billId)?.expectedAmountMinorUnits, 1_999)
        XCTAssertEqual(try s.bills.fetch(id: r.billId)?.recurrenceRule, .yearly)
    }

    // MARK: Backup

    func testBillTermsAndOneTimeBillsSurviveABackup() throws {
        let s = try makeStore()
        var v = setup(.subscription, paid: false, due: at(2027, 1, 10))
        v.paysAutomatically = true
        try s.obligations.record(entry("9.99", "Music Club", .create(v)), categoryKinds: s.kinds, now: now)
        func payload(_ s: Store) throws -> BackupPayload {
            try BackupService(context: s.context, storage: ReceiptStorageService(rootURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
                .makePayload(now: now)
        }
        XCTAssertEqual(try payload(s).schemaVersion, 1, "Older versions can still read it")
        try s.obligations.record(entry("60", "Permit", .create(setup(.bill, paid: false, rule: .once, due: at(2026, 12, 28)))), categoryKinds: s.kinds, now: now)
        let backup = try payload(s)
        XCTAssertEqual(backup.schemaVersion, 2, "A one-time bill needs 2.2")
        XCTAssertEqual(backup.billTerms?.count, 1)
        let decoded = try BackupService.decode(BackupService.encode(backup))
        try decoded.validate()

        let other = try makeStore()
        try BackupService(context: other.context, storage: ReceiptStorageService(rootURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
            .restore(decoded)
        let bills = try other.allBills()
        XCTAssertEqual(Set(bills.map(\.recurrenceRule)), [.monthly, .once])
        let music = try XCTUnwrap(bills.first { $0.title == "Music Club" })
        XCTAssertTrue(try other.bills.terms(billId: music.id).paysAutomatically)

        var bad = decoded
        bad.billTerms = [BillTermsRecord(billId: UUID(), paysAutomatically: true)]
        XCTAssertThrowsError(try bad.validate())
    }
}
