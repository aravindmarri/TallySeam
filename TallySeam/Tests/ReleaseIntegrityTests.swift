import SwiftData
import XCTest
@testable import TallySeam

/// Money and backup defects found in the 2.2 release audit (docs/release/PRODUCTION_AUDIT.md), and the bill rules added
/// with their fixes. Synthetic data only.
@MainActor
final class ReleaseIntegrityTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private var folders: [URL] = []

    override func tearDown() {
        for url in folders { try? FileManager.default.removeItem(at: url) }
        folders = []
        super.tearDown()
    }

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private var now: Date { at(2028, 3, 20) }

    @MainActor
    private struct Store {
        let persistence: PersistenceService
        let transactions: TransactionRepository
        let bills: BillRepository
        let obligations: ObligationRepository
        let liabilities: LiabilityRepository
        let splits: SplitRepository
        let backup: BackupService
        var context: ModelContext { persistence.context }
        func count<T: PersistentModel>(_ type: T.Type) throws -> Int { try context.fetchCount(FetchDescriptor<T>()) }
    }

    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        let folder = FileManager.default.temporaryDirectory.appending(path: "IntegrityReceipts-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        return Store(persistence: p, transactions: TransactionRepository(context: p.context), bills: BillRepository(context: p.context, calendar: calendar),
                     obligations: ObligationRepository(context: p.context, calendar: calendar),
                     liabilities: LiabilityRepository(context: p.context, calendar: calendar), splits: SplitRepository(context: p.context),
                     backup: BackupService(context: p.context, storage: ReceiptStorageService(rootURL: folder)))
    }

    private func record(_ amount: Int64, _ date: Date, _ type: TransactionType = .expense, currency: String = "USD", title: String = "Synthetic",
                        bill: UUID? = nil) -> TransactionRecord {
        TransactionRecord(transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: amount, currencyCode: currency, title: title,
                          transactionType: type, recurringBillId: bill)
    }

    @discardableResult
    private func insert(_ r: TransactionRecord, into s: Store) throws -> TransactionRecord {
        s.context.insert(MoneyTransaction(record: r))
        try s.context.save()
        return r
    }

    private func debt(_ amount: Int64, currency: String = "USD", on date: Date? = nil, due: Date? = nil, transaction: UUID? = nil) -> PersonalDebtRecord {
        var d = PersonalDebtRecord(direction: .lent, counterparty: "Sam", originalMinorUnits: amount, currencyCode: currency, date: date ?? at(2028, 3, 1),
                                   createdAt: at(2028, 3, 1))
        d.dueDate = due
        d.transactionId = transaction
        return d
    }

    private func entry(_ debt: UUID, _ kind: PersonalDebtEntryKind, _ amount: Int64, transaction: UUID? = nil) -> PersonalDebtEntryRecord {
        PersonalDebtEntryRecord(debtId: debt, kind: kind, amountMinorUnits: amount, date: at(2028, 3, 10), transactionId: transaction, createdAt: at(2028, 3, 10))
    }

    /// What is on this iPhone goes into a new one, whatever was edited before.
    private func assertBackupRestores(_ s: Store, line: UInt = #line) throws {
        let payload = try s.backup.makePayload(now: now)
        let fresh = try makeStore()
        XCTAssertNoThrow(try fresh.backup.restore(try BackupService.decode(try BackupService.encode(payload))), line: line)
        XCTAssertEqual(try fresh.count(PersonalDebt.self), try s.count(PersonalDebt.self), line: line)
        XCTAssertEqual(try fresh.count(PersonalDebtEntry.self), try s.count(PersonalDebtEntry.self), line: line)
        XCTAssertEqual(try fresh.count(LoanAccount.self), try s.count(LoanAccount.self), line: line)
        XCTAssertEqual(try fresh.count(MoneyTransaction.self), try s.count(MoneyTransaction.self), line: line)
    }

    // MARK: PER-01. A debt edit never makes the backup impossible to restore

    func testADebtCannotBeLoweredBelowWhatWasPaidBack() throws {
        let s = try makeStore()
        var d = try s.liabilities.createDebt(debt(10_000), now: now)
        try s.liabilities.addDebtEntry(entry(d.id, .repayment, 8_000), now: now)
        d.originalMinorUnits = 5_000
        XCTAssertThrowsError(try s.liabilities.updateDebt(d, now: now))
        XCTAssertEqual(try s.liabilities.ledger().debts.first?.originalMinorUnits, 10_000, "Nothing changed")
        d.originalMinorUnits = 8_000
        XCTAssertNoThrow(try s.liabilities.updateDebt(d, now: now))
        try assertBackupRestores(s)
    }

    func testAnAmountAddedToADebtStaysWhileItIsPaidBack() throws {
        let s = try makeStore()
        let d = try s.liabilities.createDebt(debt(5_000), now: now)
        let more = try insert(record(5_000, at(2028, 3, 10)), into: s)
        let added = try s.liabilities.addDebtEntry(entry(d.id, .increase, 5_000, transaction: more.id), now: now)
        let back = try s.liabilities.addDebtEntry(entry(d.id, .repayment, 8_000), now: now)
        XCTAssertThrowsError(try s.liabilities.deleteDebtEntry(id: added.id))
        XCTAssertThrowsError(try s.transactions.delete(id: more.id), "Deleting its transaction would do the same")
        XCTAssertEqual(try s.count(PersonalDebtEntry.self), 2)
        XCTAssertEqual(try s.count(MoneyTransaction.self), 1)
        try s.liabilities.deleteDebtEntry(id: back.id)
        XCTAssertNoThrow(try s.liabilities.deleteDebtEntry(id: added.id))
        try assertBackupRestores(s)
    }

    func testMovingADebtsTransactionPastItsDueDateKeepsTheBackupGood() throws {
        let s = try makeStore()
        let paid = try insert(record(5_000, at(2028, 3, 1)), into: s)
        try s.liabilities.createDebt(debt(5_000, due: at(2028, 3, 15), transaction: paid.id), now: now)
        var draft = TransactionDraft(editing: paid)
        draft.date = at(2028, 3, 18)
        _ = try? s.transactions.save(draft, categoryKinds: [:], now: now)
        try assertBackupRestores(s)
    }

    func testADebtsCurrencyStaysWhileATransactionIsLinked() throws {
        let s = try makeStore()
        var d = try s.liabilities.createDebt(debt(10_000), now: now)
        let back = try insert(record(2_000, at(2028, 3, 10), .income), into: s)
        try s.liabilities.addDebtEntry(entry(d.id, .repayment, 2_000, transaction: back.id), now: now)
        d.currencyCode = "EUR"
        XCTAssertThrowsError(try s.liabilities.updateDebt(d, now: now)) { XCTAssertEqual($0 as? LiabilityError, .debtCurrencyInUse) }
        try assertBackupRestores(s)
    }

    /// A phone that already holds such a debt (saved by 2.0 to 2.2), and the backups it wrote, still restore.
    func testABackupWrittenWithAnOverpaidDebtStillOpens() throws {
        let s = try makeStore()
        let d = try s.liabilities.createDebt(debt(10_000, due: at(2028, 3, 15)), now: now)
        try s.liabilities.addDebtEntry(entry(d.id, .repayment, 8_000), now: now)
        let row = try XCTUnwrap(s.context.fetch(FetchDescriptor<PersonalDebt>()).first)
        row.originalMinorUnits = 5_000
        row.date = at(2028, 3, 18)
        try s.context.save()
        try assertBackupRestores(s)
        XCTAssertNoThrow(try BackupService.restorePreflight(for: s.backup.makePayload(now: now)))
    }

    // MARK: PER-02, PER-03, PER-09. Restoring adds what is missing and changes nothing else

    func testRestoringNeverPutsAnOldSplitBack() throws {
        let s = try makeStore()
        let e = try insert(record(10_000, at(2028, 3, 10)), into: s)
        let sam = try s.splits.addPerson(name: "Sam").id
        try s.splits.setSplit(transaction: e, shares: [sam: 6_000])
        let payload = try s.backup.makePayload(now: now)
        try s.splits.removeSplit(transactionId: e.id)
        var draft = TransactionDraft(editing: e)
        draft.amountText = "40"
        try s.transactions.save(draft, categoryKinds: [:], now: now)
        _ = try s.backup.restore(payload)
        XCTAssertEqual(try s.count(TransactionSplit.self), 0)
        XCTAssertEqual(try s.transactions.allRecords().map(\.amountMinorUnits), [4_000])

        let fresh = try makeStore()
        _ = try fresh.backup.restore(payload)
        XCTAssertEqual(try fresh.count(TransactionSplit.self), 1, "A new iPhone gets the split with its expense")
    }

    func testACardLoanSurvivesTheDeletionOfItsCard() throws {
        let s = try makeStore()
        let card = PaymentMethod(name: "Synthetic Card", type: .creditCard)
        s.context.insert(card)
        try s.context.save()
        let cardId = card.id
        try s.liabilities.createLoan(LoanRecord(name: "Card debt", kind: .creditCard, currencyCode: "USD", cardPaymentMethodId: cardId, createdAt: now),
                                     balanceMinorUnits: 50_000, asOf: at(2028, 3, 1), now: now)
        var payload = try s.backup.makePayload(now: now)
        try ReferenceDataRepository(context: s.context).deletePaymentMethod(id: cardId)
        XCTAssertNil(try s.liabilities.ledger().loans.first?.cardPaymentMethodId)
        try assertBackupRestores(s)

        // The same loan in a backup written before the fix, where its card is already gone.
        payload.paymentMethods = []
        let fresh = try makeStore()
        XCTAssertEqual(try fresh.backup.restore(payload).loansAdded, 1)
    }

    func testARestoredLoanWithoutItsPaymentsIsPointedOut() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(LoanRecord(name: "Car", kind: .auto, currencyCode: "USD", createdAt: at(2028, 3, 1)), balanceMinorUnits: 100_000,
                                                asOf: at(2028, 3, 1), now: at(2028, 3, 1))
        _ = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 10_000, date: at(2028, 3, 10)), now: now)
        let payload = try s.backup.makePayload(now: now)
        try s.liabilities.deleteLoan(id: loan.id)
        let summary = try s.backup.restore(payload)
        XCTAssertEqual(summary.loansAdded, 1)
        XCTAssertEqual(summary.loansMissingPayments, 1)
        let new = try makeStore() // Kept in a constant: the database closes when its store is released.
        XCTAssertEqual(try new.backup.restore(payload).loansMissingPayments, 0, "Nothing is missing on a new iPhone")
    }

    // MARK: PER-04, PER-07. Stored and exported years are Gregorian on every calendar

    func testStoredMonthsAndExportsIgnoreTheDeviceCalendar() throws {
        for id in [Calendar.Identifier.japanese, .buddhist, .gregorian] {
            var c = Calendar(identifier: id)
            c.timeZone = calendar.timeZone
            XCTAssertEqual(SnapshotMonth.key(for: now, calendar: c), 202_803, "\(id)")
            XCTAssertEqual(CountedMonth.key(for: now, calendar: c), 202_803, "\(id)")
            let month = try XCTUnwrap(SnapshotMonth.date(for: 202_803, calendar: c))
            XCTAssertEqual(calendar.dateComponents([.year, .month], from: month), DateComponents(year: 2028, month: 3))
            let csv = CSVTransactionExporter.csv(records: [record(1_000, now)], categoryNames: [:], paymentMethodNames: [:], calendar: c)
            XCTAssertTrue(csv.contains("2028-03-20"), "\(id)")
            XCTAssertEqual(CSVDateParser.parse("2028-03-20", order: .yearMonthDay, calendar: c), at(2028, 3, 20), "\(id)")
        }
    }

    // MARK: FIN-02. One expense is reduced for one reason only

    func testALoanPaymentOrAReimbursedExpenseCannotBeSplit() throws {
        let s = try makeStore()
        let alex = try s.splits.addPerson(name: "Alex").id
        let loan = try s.liabilities.createLoan(LoanRecord(name: "Car", kind: .auto, currencyCode: "USD", createdAt: now), balanceMinorUnits: 2_000_000,
                                                asOf: at(2028, 3, 1), now: now)
        let payment = try insert(record(66_277, at(2028, 3, 10)), into: s)
        try s.liabilities.associate(transactionId: payment.id, loanId: loan.id,
                                    allocation: LoanAllocation(principalMinorUnits: 56_277, interestMinorUnits: 10_000), now: now)
        XCTAssertThrowsError(try s.splits.setSplit(transaction: payment, shares: [alex: 33_138])) { XCTAssertEqual($0 as? SplitError, .countedAnotherWay) }

        let expense = try insert(record(10_000, at(2028, 3, 11)), into: s), back = try insert(record(5_000, at(2028, 3, 12), .income), into: s)
        try s.liabilities.classify(TransactionClassificationRecord(transactionId: back.id, purpose: .reimbursement, linkedTransactionId: expense.id, confirmedAt: now), now: now)
        XCTAssertThrowsError(try s.splits.setSplit(transaction: expense, shares: [alex: 5_000])) { XCTAssertEqual($0 as? SplitError, .countedAnotherWay) }
        XCTAssertEqual(try s.count(TransactionSplit.self), 0)
        XCTAssertNoThrow(try s.splits.setSplit(transaction: expense, shares: [:]), "Removing a split is always allowed")
    }

    // MARK: UX-01, FIN-04. Forecast

    func testPayingABillLeavesTheForecastUnchanged() {
        let id = UUID()
        func bill(_ due: Date) -> ForecastBillInput {
            ForecastBillInput(id: id, expectedAmountMinorUnits: 150_000, currencyCode: "USD", rule: .monthly, customIntervalDays: 3, nextDueDate: due, isActive: true)
        }
        var history: [TransactionRecord] = []
        for m in [12, 1, 2] {
            let y = m == 12 ? 2027 : 2028
            history += [record(300_000, at(y, m, 1), .income), record(100_000, at(y, m, 15)), record(150_000, at(y, m, 3), bill: id)]
        }
        func net(_ r: [TransactionRecord], _ due: Date) -> [Int64] {
            CashFlowForecastService.forecast(records: r, bills: [bill(due)], goalPlansPerMonthMinorUnits: 0, currencyCode: "USD", now: at(2028, 3, 2),
                                             calendar: calendar, monthsAhead: 3).months.map(\.cumulativeMinorUnits)
        }
        let unpaid = net(history, at(2028, 3, 3))
        XCTAssertEqual(unpaid, [50_000, 100_000, 150_000])
        XCTAssertEqual(net(history + [record(150_000, at(2028, 3, 2), bill: id)], at(2028, 4, 3)), unpaid)
    }

    func testLoanPaymentsRecordedBeforeTheReminderAreNotCountedTwice() {
        let bill = ForecastBillInput(id: UUID(), expectedAmountMinorUnits: 66_277, currencyCode: "USD", rule: .monthly, customIntervalDays: 15,
                                     nextDueDate: at(2028, 4, 15), isActive: true)
        let payments = [record(66_277, at(2027, 12, 15)), record(66_277, at(2028, 1, 15)), record(66_277, at(2028, 2, 15))]
        let f = CashFlowForecastService.forecast(records: payments, bills: [bill], goalPlansPerMonthMinorUnits: 0, currencyCode: "USD", now: now, calendar: calendar,
                                                 monthsAhead: 2, loanPaymentsWithReminder: Set(payments.map(\.id)))
        XCTAssertEqual(f.averageEverydaySpendingMinorUnits, 0)
        XCTAssertEqual(f.months.last?.billsMinorUnits, 66_277)
    }

    // MARK: FIN-05, FIN-09, FIN-10, FIN-11

    func testAnEqualPaymentIsNotAPriceIncrease() {
        let bill = UUID()
        // The first counts only its interest in reports, the latest has no breakdown yet. Both were 662.77.
        let first = record(10_000, at(2028, 2, 15), bill: bill), latest = record(66_277, at(2028, 3, 15), bill: bill)
        var input = TallyInsightsInput(now: now, calendar: calendar, firstWeekday: 1, currencyCode: "USD", records: [first, latest],
                                       bills: [InsightBillInput(id: bill, title: "Car", expectedAmountMinorUnits: 66_277, currencyCode: "USD", rule: .monthly,
                                                                customIntervalDays: nil, isActive: true, isSubscription: false)])
        input.paidAmounts = [first.id: 66_277, latest.id: 66_277]
        XCTAssertTrue(TallyInsightsService.evaluate(input).priceIncreases.isEmpty)
        input.paidAmounts = [first.id: 60_000, latest.id: 66_277]
        XCTAssertEqual(TallyInsightsService.evaluate(input).priceIncreases.map(\.previousMinorUnits), [60_000])
    }

    func testARateChangeInsideAPromotionWaitsForItsEnd() throws {
        let loan = LoanRecord(name: "Promo", kind: .personal, currencyCode: "USD", interestType: .fixed, rateMilliPercent: 10_000, paymentMinorUnits: 50_000,
                              promoRateMilliPercent: 0, promoEndDate: at(2028, 12, 1), createdAt: at(2028, 3, 1))
        let change = LoanRateChangeRecord(loanId: loan.id, effectiveDate: at(2028, 6, 1), rateMilliPercent: 12_000, createdAt: at(2028, 3, 1))
        let balance = LoanBalance(principalMinorUnits: 1_000_000, reportedOn: at(2028, 3, 1), reportedMinorUnits: 1_000_000, principalPaidSinceReport: 0,
                                  otherChangesSinceReport: 0, unallocatedPaymentCount: 0, unallocatedMinorUnits: 0, overpaidMinorUnits: 0)
        guard case .estimate(let plan, _, _) = LoanProjection.plan(loan: loan, balance: balance, rateChanges: [change], now: at(2028, 3, 1), calendar: calendar) else {
            return XCTFail("An estimate was expected")
        }
        XCTAssertEqual(plan.rate(on: at(2028, 8, 1)), 0)
        XCTAssertEqual(plan.rate(on: at(2028, 12, 2)), 12_000)
    }

    func testThisYearComparesWithTheSameDayLastYear() {
        for (day, lastDay) in [(at(2028, 2, 28), at(2027, 2, 28)), (at(2028, 2, 29), at(2027, 2, 28)), (at(2027, 2, 28), at(2026, 2, 28)), (at(2028, 3, 1), at(2027, 3, 1))] {
            let range = MoneyWrappedService.range(.year, now: day, calendar: calendar)
            let previous = MoneyWrappedService.previousRange(.year, range: range, calendar: calendar)
            XCTAssertTrue(previous.contains(lastDay))
            XCTAssertFalse(previous.contains(lastDay.addingTimeInterval(86_400)))
        }
    }

    func testDaysMeetExactlyWhereClocksChangeAtMidnight() throws {
        for (zone, y, m, d) in [("America/Santiago", 2026, 9, 6), ("Africa/Cairo", 2026, 4, 24), ("America/Havana", 2026, 3, 8), ("America/New_York", 2028, 3, 12)] {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let noon = try XCTUnwrap(c.date(from: DateComponents(year: y, month: m, day: d, hour: 12)))
            let day = c.dayRange(containing: noon), next = c.dayRange(containing: noon.addingTimeInterval(86_400))
            XCTAssertEqual(day.end, next.start, zone)
            let month = c.monthRange(containing: noon)
            XCTAssertEqual(month.end, c.monthRange(containing: month.end.addingTimeInterval(86_400)).start, zone)
        }
    }

    // MARK: Month-end bills keep their day

    private func dueDates(_ first: Date, rule: RecurrenceRule = .monthly, day: Int? = nil, count: Int) throws -> [Date] {
        let s = try makeStore()
        var draft = BillDraft(currencyCode: "USD", nextDueDate: first)
        draft.title = "Rent"
        draft.rule = rule
        draft.dueDay = day
        let bill = try s.bills.save(draft, now: first)
        var dates = [first]
        for _ in 0..<count {
            try s.bills.skipPeriod(billId: bill.id)
            dates.append(bill.nextDueDate)
        }
        return dates
    }

    func testAShortMonthNeverMovesTheLaterDueDates() throws {
        XCTAssertEqual(try dueDates(at(2027, 1, 30), count: 4), [at(2027, 1, 30), at(2027, 2, 28), at(2027, 3, 30), at(2027, 4, 30), at(2027, 5, 30)])
        XCTAssertEqual(try dueDates(at(2027, 1, 29), count: 2), [at(2027, 1, 29), at(2027, 2, 28), at(2027, 3, 29)])
        XCTAssertEqual(try dueDates(at(2028, 1, 30), count: 2), [at(2028, 1, 30), at(2028, 2, 29), at(2028, 3, 30)], "Leap year")
        XCTAssertEqual(try dueDates(at(2027, 1, 31), count: 3), [at(2027, 1, 31), at(2027, 2, 28), at(2027, 3, 31), at(2027, 4, 30)])
        XCTAssertEqual(try dueDates(at(2027, 1, 28), count: 2), [at(2027, 1, 28), at(2027, 2, 28), at(2027, 3, 28)])
        XCTAssertEqual(try dueDates(at(2027, 4, 30), count: 1), [at(2027, 4, 30), at(2027, 5, 30)], "The 30th, as entered")
        XCTAssertEqual(try dueDates(at(2027, 4, 30), day: BillSchedule.lastDayOfMonth, count: 2), [at(2027, 4, 30), at(2027, 5, 31), at(2027, 6, 30)], "The last day, as chosen")
        XCTAssertEqual(try dueDates(at(2028, 2, 29), rule: .yearly, count: 4), [at(2028, 2, 29), at(2029, 2, 28), at(2030, 2, 28), at(2031, 2, 28), at(2032, 2, 29)])
    }

    func testBillsSavedBeforeTheirDayWasKept() throws {
        let s = try makeStore()
        func old(_ due: Date) throws -> RecurringBill {
            let b = RecurringBill(title: "Old", expectedAmountMinorUnits: 1_000, recurrenceRule: .monthly, nextDueDate: due)
            s.context.insert(b)
            try s.context.save()
            return b
        }
        let thirtieth = try old(at(2027, 1, 30)), last = try old(at(2027, 2, 28))
        for b in [thirtieth, last] { for _ in 0..<2 { try s.bills.skipPeriod(billId: b.id) } }
        XCTAssertEqual(thirtieth.nextDueDate, at(2027, 3, 30))
        XCTAssertEqual(last.nextDueDate, at(2027, 4, 30), "On a month's last day it stays on the last day, as before")
    }

    func testEditingABillKeepsItsDayUnlessTheDateChanges() throws {
        let s = try makeStore()
        var draft = BillDraft(currencyCode: "USD", nextDueDate: at(2027, 1, 30))
        draft.title = "Rent"
        let bill = try s.bills.save(draft, now: now)
        try s.bills.skipPeriod(billId: bill.id)
        draft.editingId = bill.id
        draft.nextDueDate = bill.nextDueDate
        draft.amountText = "900"
        try s.bills.save(draft, now: now)
        try s.bills.skipPeriod(billId: bill.id)
        XCTAssertEqual(bill.nextDueDate, at(2027, 3, 30), "Only the amount was edited")
        draft.nextDueDate = at(2027, 4, 15)
        try s.bills.save(draft, now: now)
        try s.bills.skipPeriod(billId: bill.id)
        XCTAssertEqual(bill.nextDueDate, at(2027, 5, 15))
        draft.rule = .weekly
        draft.nextDueDate = bill.nextDueDate
        try s.bills.save(draft, now: now)
        XCTAssertNil(bill.customIntervalDays)
    }

    func testABillPaidOnTheThirtiethKeepsThatDayEverywhere() throws {
        let s = try makeStore()
        var d = TransactionDraft(currencyCode: "USD", date: at(2027, 1, 30))
        d.amountText = "20"
        d.merchant = "Music Club"
        let r = try s.obligations.record(TransactionComposition(draft: d, obligation: .create(ObligationSetup(kind: .bill))), categoryKinds: [:], now: at(2027, 1, 30))
        let bill = try XCTUnwrap(s.bills.fetch(id: r.billId))
        XCTAssertEqual(bill.nextDueDate, at(2027, 2, 28))
        // Reminders, the forecast and the bill choices all look several dates ahead.
        var settings = BillReminderSettings()
        settings.isEnabled = true
        settings.showDetails = true
        settings.daysBefore = 0
        let fires = BillReminderPlanner.plan([BillReminderInput(bill)], settings: settings, now: at(2027, 2, 1), calendar: calendar).map(\.fireDate)
        XCTAssertEqual(fires.map { calendar.component(.day, from: $0) }, [28, 30, 30])
        let fresh = try makeStore()
        _ = try fresh.backup.restore(s.backup.makePayload(now: now))
        let restored = try XCTUnwrap(fresh.bills.fetch(id: bill.id))
        try fresh.bills.skipPeriod(billId: restored.id)
        XCTAssertEqual(restored.nextDueDate, at(2027, 3, 30), "The day travels in the backup")
        // Deleting that payment steps back by the same rule.
        try s.bills.skipPeriod(billId: bill.id)
        XCTAssertEqual(BillSchedule.previousDueDate(before: bill.nextDueDate, rule: .monthly, customIntervalDays: bill.customIntervalDays, calendar: calendar), at(2027, 2, 28))
    }

    func testADueDateMovedToAMonthsEndIsNotTheLastDayOfEveryMonth() throws {
        let s = try makeStore()
        var draft = BillDraft(currencyCode: "USD", nextDueDate: at(2027, 4, 15))
        draft.title = "Rent"
        let bill = try s.bills.save(draft, now: now)
        draft.editingId = bill.id
        draft.dueDay = 15
        draft.nextDueDate = at(2027, 4, 30)
        try s.bills.save(draft, now: now)
        try s.bills.skipPeriod(billId: bill.id)
        XCTAssertEqual(bill.nextDueDate, at(2027, 5, 30))
    }

    func testALoanWhoseFrequencyChangedFollowsItsOwnSchedule() throws {
        let s = try makeStore()
        var l = LoanRecord(name: "Car", kind: .auto, currencyCode: "USD", frequency: .monthly, createdAt: at(2027, 6, 1))
        l.nextPaymentDate = at(2027, 6, 5)
        var loan = try s.liabilities.createLoan(l, balanceMinorUnits: 500_000, asOf: at(2027, 6, 1), now: at(2027, 6, 1))
        try s.liabilities.enableReminder(loanId: loan.id, now: at(2027, 6, 1))
        loan = try XCTUnwrap(s.liabilities.loan(id: loan.id))
        loan.frequency = .weekly
        try s.liabilities.updateLoan(loan, now: at(2027, 6, 2))
        _ = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 10_000, date: at(2027, 6, 5)), now: at(2027, 6, 5))
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, at(2027, 6, 12), "Weekly, though its reminder is still monthly")
    }

    func testALoanWithAReminderKeepsItsDayAfterFebruary() throws {
        let s = try makeStore()
        var l = LoanRecord(name: "Car", kind: .auto, currencyCode: "USD", createdAt: at(2027, 1, 1))
        l.nextPaymentDate = at(2027, 1, 31)
        let loan = try s.liabilities.createLoan(l, balanceMinorUnits: 500_000, asOf: at(2027, 1, 1), now: at(2027, 1, 1))
        let billId = try s.liabilities.enableReminder(loanId: loan.id, now: at(2027, 1, 1))
        for (paid, next) in [(at(2027, 1, 31), at(2027, 2, 28)), (at(2027, 2, 28), at(2027, 3, 31))] {
            _ = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 10_000, date: paid), now: paid)
            XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, next)
            XCTAssertEqual(try s.bills.fetch(id: billId)?.nextDueDate, next)
        }
    }

    // MARK: A payment below the expected amount is asked about

    func testASmallerPaymentIsAskedAboutBeforeItFinishesThePeriod() throws {
        let s = try makeStore()
        var draft = BillDraft(currencyCode: "USD", nextDueDate: at(2028, 3, 25))
        draft.title = "Electricity"
        draft.amountText = "150"
        let bill = try s.bills.save(draft, now: now)
        let part = BillPayment.newTransaction(amountMinorUnits: 10_000, date: now, paymentMethodId: nil)
        XCTAssertThrowsError(try s.bills.markPaid(billId: bill.id, payment: part, now: now)) {
            let question = $0 as? ObligationDuplicate
            XCTAssertEqual(question, .lessThanExpected(title: "Electricity", paid: 10_000, expected: 15_000, currencyCode: "USD", nextDueDate: at(2028, 4, 25)))
            let text = question?.message(now: now, calendar: calendar, locale: Locale(identifier: "en_US")) ?? ""
            for part in ["$100.00", "$50.00", "$150.00", "April 25"] { XCTAssertTrue(text.contains(part), text) }
        }
        XCTAssertEqual(try s.count(MoneyTransaction.self), 0, "Cancel saves nothing")
        XCTAssertEqual(bill.nextDueDate, at(2028, 3, 25))

        // Quick Add and the full editor ask the same thing.
        var d = TransactionDraft(currencyCode: "USD", date: now)
        d.amountText = "100"
        let c = TransactionComposition(draft: d, obligation: .payExisting(bill.id))
        XCTAssertThrowsError(try s.obligations.record(c, categoryKinds: [:], now: now)) { XCTAssertEqual(($0 as? ObligationDuplicate)?.check, .amount) }
        XCTAssertNoThrow(try s.obligations.record(c, allowing: [.amount], categoryKinds: [:], now: now))
        XCTAssertEqual(try s.transactions.allRecords().map(\.amountMinorUnits), [10_000])
        XCTAssertEqual(bill.nextDueDate, at(2028, 4, 25))
        // The expected amount or more is never asked about.
        XCTAssertNoThrow(try s.bills.markPaid(billId: bill.id, payment: .newTransaction(amountMinorUnits: 16_000, date: at(2028, 4, 25), paymentMethodId: nil), now: at(2028, 4, 25)))
    }

    // MARK: Deleting a payment

    func testDeletingAnOlderPaymentLeavesTheDueDate() throws {
        let s = try makeStore()
        var draft = BillDraft(currencyCode: "USD", nextDueDate: at(2028, 1, 10))
        draft.title = "Phone"
        let bill = try s.bills.save(draft, now: now)
        func pay(_ date: Date) throws -> TransactionRecord {
            try s.bills.markPaid(billId: bill.id, payment: .newTransaction(amountMinorUnits: 5_000, date: date, paymentMethodId: nil), now: date)
        }
        let january = try pay(at(2028, 1, 10)), february = try pay(at(2028, 2, 10))
        try s.transactions.delete(id: january.id)
        XCTAssertEqual(bill.nextDueDate, at(2028, 3, 10), "February is still paid")
        try s.bills.skipPeriod(billId: bill.id)
        try s.transactions.delete(id: february.id)
        XCTAssertEqual(bill.nextDueDate, at(2028, 4, 10), "March was skipped since, so nothing is guessed")
    }
}
