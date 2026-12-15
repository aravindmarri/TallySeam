import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Tally Liabilities against a real store (schema 12.0.0): one event per payment, linking existing transactions,
/// edits and deletes, purposes, personal lending, reminders, backup and restore, Delete All, the update from
/// 11.0.0 and Daily Allowance. Synthetic data only.
@MainActor
final class LiabilityIntegrationTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var roots: [URL] = []

    override func tearDown() {
        for url in roots { try? FileManager.default.removeItem(at: url) }
        roots = []
        super.tearDown()
    }

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, year: Int = 2027) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private var now: Date { at(3, 20) }

    private struct Store {
        let persistence: PersistenceService
        let liabilities: LiabilityRepository
        let transactions: TransactionRepository
        let backup: BackupService
        @MainActor var context: ModelContext { persistence.context }
    }

    private func makeStore(persistence: PersistenceService? = nil) throws -> Store {
        let p = try persistence ?? PersistenceService(inMemory: true)
        let folder = FileManager.default.temporaryDirectory.appending(path: "LiabilityReceipts-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(folder)
        return Store(persistence: p, liabilities: LiabilityRepository(context: p.context, calendar: calendar),
                     transactions: TransactionRepository(context: p.context),
                     backup: BackupService(context: p.context, storage: ReceiptStorageService(rootURL: folder)))
    }

    private func record(_ amount: Int64, _ date: Date, _ type: TransactionType = .expense, currency: String = "USD", title: String = "Synthetic",
                        refund: Bool = false) -> TransactionRecord {
        TransactionRecord(transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: amount, currencyCode: currency, title: title,
                          transactionType: type, isRefund: refund)
    }

    @discardableResult
    private func insert(_ r: TransactionRecord, into s: Store) throws -> TransactionRecord {
        s.context.insert(MoneyTransaction(record: r))
        try s.context.save()
        return r
    }

    private func loanRecord(_ name: String = "Car loan", kind: LoanKind = .auto, currency: String = "USD", payment: Int64? = 66_277, next: Date? = nil,
                            card: UUID? = nil) -> LoanRecord {
        LoanRecord(name: name, kind: kind, lender: "Northwind Auto Finance", currencyCode: currency, interestType: .fixed, rateMilliPercent: 6_000,
                   paymentMinorUnits: payment, nextPaymentDate: next, cardPaymentMethodId: card, createdAt: at(1, 1))
    }

    private func count<T: PersistentModel>(_ type: T.Type, in s: Store) throws -> Int { try s.context.fetchCount(FetchDescriptor<T>()) }

    private func balance(_ loan: LoanRecord, in s: Store, asOf: Date? = nil) throws -> Int64? {
        try s.liabilities.ledger().balance(of: loan, asOf: asOf ?? now, calendar: calendar)?.principalMinorUnits
    }

    private let example = LoanAllocation(principalMinorUnits: 56_277, interestMinorUnits: 10_000)

    // MARK: Creating loans

    func testAnExistingLoanCreatesNoMoneyMovement() throws {
        let s = try makeStore()
        for kind in LoanKind.allCases {
            try s.liabilities.createLoan(loanRecord("\(kind.title) A", kind: kind), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        }
        XCTAssertEqual(try count(LoanAccount.self, in: s), LoanKind.allCases.count)
        XCTAssertEqual(try count(LoanBalanceEvent.self, in: s), LoanKind.allCases.count)
        // No income, deposit or any other transaction is made up for a loan that already existed.
        XCTAssertEqual(try count(MoneyTransaction.self, in: s), 0)
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 0)
        XCTAssertTrue(try s.liabilities.integrityIssues().isEmpty)
    }

    func testLoanValidationAndOneLoanPerCard() throws {
        let s = try makeStore()
        XCTAssertThrowsError(try s.liabilities.createLoan(loanRecord("  "), balanceMinorUnits: 1, asOf: at(3, 1), now: now))
        XCTAssertThrowsError(try s.liabilities.createLoan(loanRecord(), balanceMinorUnits: -1, asOf: at(3, 1), now: now))
        XCTAssertThrowsError(try s.liabilities.createLoan(loanRecord(currency: "??"), balanceMinorUnits: 1, asOf: at(3, 1), now: now))
        var badRate = loanRecord()
        badRate.rateMilliPercent = 100_001
        XCTAssertThrowsError(try s.liabilities.createLoan(badRate, balanceMinorUnits: 1, asOf: at(3, 1), now: now))
        XCTAssertEqual(try count(LoanAccount.self, in: s), 0)

        let card = UUID()
        try s.liabilities.createLoan(loanRecord("Card", kind: .creditCard, card: card), balanceMinorUnits: 50_000, asOf: at(3, 1), now: now)
        XCTAssertThrowsError(try s.liabilities.createLoan(loanRecord("Card again", kind: .creditCard, card: card), balanceMinorUnits: 50_000, asOf: at(3, 1), now: now)) {
            XCTAssertEqual($0 as? LiabilityError, .cardAlreadyTracked)
        }
        XCTAssertEqual(try count(LoanAccount.self, in: s), 1)
        XCTAssertEqual(try count(LoanBalanceEvent.self, in: s), 1, "the refused loan left nothing behind")
        // A paid-off balance of zero is allowed.
        try s.liabilities.createLoan(loanRecord("Paid"), balanceMinorUnits: 0, asOf: at(3, 1), now: now)
    }

    // MARK: Recording a payment

    func testAPaymentIsOneEventAndCanBeUndoneExactly() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(next: at(3, 15)), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        let billId = try s.liabilities.enableReminder(loanId: loan.id, now: now)
        let recorded = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(3, 15), allocation: example), now: now)

        XCTAssertEqual(try count(MoneyTransaction.self, in: s), 1, "one cash event, not one per part")
        XCTAssertEqual(try count(LoanPayment.self, in: s), 1)
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 1)
        XCTAssertEqual(recorded.transaction.amountMinorUnits, 66_277)
        XCTAssertEqual(recorded.transaction.transactionType, .expense)
        XCTAssertEqual(recorded.transaction.recurringBillId, billId, "the loan's bill is the same obligation, paid once")
        XCTAssertEqual(try balance(loan, in: s), 943_723)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, at(4, 15))
        let bill = try XCTUnwrap(try s.context.fetch(FetchDescriptor<RecurringBill>()).first)
        XCTAssertGreaterThan(bill.nextDueDate, at(3, 15), "the bill moved on once")
        XCTAssertTrue(try s.liabilities.integrityIssues().isEmpty)

        // Reports count $100.00 of it; the cash plan counts all $662.77.
        let ledger = try LiabilityRepository.reportingLedger(context: s.context)
        let records = try s.transactions.allRecords()
        XCTAssertEqual(LedgerReporting.reportingRecords(records, ledger: ledger).map(\.amountMinorUnits), [10_000])
        XCTAssertEqual(LedgerReporting.reportingRecords(records, ledger: ledger, mode: .cashPlan).map(\.amountMinorUnits), [66_277])

        try s.liabilities.undo(recorded)
        XCTAssertEqual(try count(MoneyTransaction.self, in: s), 0)
        XCTAssertEqual(try count(LoanPayment.self, in: s), 0)
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 0)
        XCTAssertEqual(try balance(loan, in: s), 1_000_000)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, at(3, 15))
        XCTAssertEqual(bill.nextDueDate, at(3, 15))
    }

    func testABreakdownThatDoesNotAddUpSavesNothing() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        let wrong = LoanAllocation(principalMinorUnits: 56_277, interestMinorUnits: 9_999)
        XCTAssertThrowsError(try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(3, 15), allocation: wrong), now: now)) {
            XCTAssertEqual($0 as? LiabilityError, .allocationDoesNotAddUp)
        }
        XCTAssertThrowsError(try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 0, date: at(3, 15)), now: now))
        XCTAssertThrowsError(try s.liabilities.recordPayment(LoanPaymentDraft(loanId: UUID(), amountMinorUnits: 100, date: at(3, 15)), now: now))
        XCTAssertEqual(try count(MoneyTransaction.self, in: s), 0)
        XCTAssertEqual(try count(LoanPayment.self, in: s), 0)
        XCTAssertFalse(s.context.hasChanges, "a refused payment leaves nothing pending")
    }

    func testAPaymentWithoutABreakdownShowsTheCashAndWaits() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        let recorded = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(3, 15)), now: now)
        XCTAssertEqual(try balance(loan, in: s), 1_000_000, "confirmed principal is not reduced by a guess")
        let ledger = try s.liabilities.ledger()
        XCTAssertEqual(ledger.balance(of: loan, asOf: now, calendar: calendar)?.unallocatedPaymentCount, 1)
        XCTAssertEqual(LedgerReporting.reportingRecords(try s.transactions.allRecords(), ledger: ledger).map(\.amountMinorUnits), [66_277])

        // Completed later.
        try s.liabilities.setAllocation(example, paymentId: recorded.payment.id, now: now)
        XCTAssertEqual(try balance(loan, in: s), 943_723)
        XCTAssertThrowsError(try s.liabilities.setAllocation(LoanAllocation(principalMinorUnits: 1), paymentId: recorded.payment.id, now: now))
        XCTAssertEqual(try balance(loan, in: s), 943_723, "a refused breakdown changes nothing")
        try s.liabilities.setAllocation(nil, paymentId: recorded.payment.id, now: now)
        XCTAssertEqual(try balance(loan, in: s), 1_000_000)
    }

    func testExtraPaymentsDoNotMoveTheSchedule() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(next: at(3, 15)), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 20_000, date: at(3, 10), kind: .extra,
                                                         allocation: LoanAllocation(principalMinorUnits: 20_000)), now: now)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, at(3, 15))
        XCTAssertEqual(try balance(loan, in: s), 980_000)
        // A principal-only payment is not spending at all, but it still left the cash plan.
        let ledger = try LiabilityRepository.reportingLedger(context: s.context)
        XCTAssertTrue(LedgerReporting.reportingRecords(try s.transactions.allRecords(), ledger: ledger).isEmpty)
        XCTAssertEqual(LedgerReporting.reportingRecords(try s.transactions.allRecords(), ledger: ledger, mode: .cashPlan).count, 1)
    }

    func testClosedLoansRefusePaymentsAndStatusesRoundTrip() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(kind: .student), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        for status in LoanStatus.allCases {
            try s.liabilities.setStatus(status, loanId: loan.id, now: now)
            XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.status, status)
        }
        try s.liabilities.setStatus(.paidOff, loanId: loan.id, now: now)
        XCTAssertNotNil(try s.liabilities.loan(id: loan.id)?.closedAt)
        XCTAssertThrowsError(try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 100, date: at(3, 15)), now: now)) {
            XCTAssertEqual($0 as? LiabilityError, .loanClosed)
        }
    }

    func testBalanceRowsForCapitalizationForgivenessAndRates() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(kind: .student), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        try s.liabilities.addBalanceEvent(LoanBalanceEventRecord(loanId: loan.id, date: at(3, 5), kind: .capitalizedInterest, amountMinorUnits: 12_345, createdAt: now), now: now)
        let forgiven = try s.liabilities.addBalanceEvent(LoanBalanceEventRecord(loanId: loan.id, date: at(3, 6), kind: .forgiveness, amountMinorUnits: 100_000, createdAt: now), now: now)
        XCTAssertEqual(try balance(loan, in: s), 912_345)
        try s.liabilities.deleteBalanceEvent(id: forgiven.id)
        XCTAssertEqual(try balance(loan, in: s), 1_012_345)
        XCTAssertThrowsError(try s.liabilities.addBalanceEvent(LoanBalanceEventRecord(loanId: loan.id, date: at(3, 6), kind: .forgiveness, amountMinorUnits: 0, createdAt: now), now: now))
        // A loan always keeps one reported balance.
        let report = try XCTUnwrap(try s.liabilities.ledger().events.first { $0.kind == .reportedBalance })
        XCTAssertThrowsError(try s.liabilities.deleteBalanceEvent(id: report.id))
        try s.liabilities.addBalanceEvent(LoanBalanceEventRecord(loanId: loan.id, date: at(3, 18), kind: .reportedBalance, amountMinorUnits: 990_000, createdAt: now), now: now)
        XCTAssertEqual(try balance(loan, in: s), 990_000)

        let change = try s.liabilities.addRateChange(LoanRateChangeRecord(loanId: loan.id, effectiveDate: at(3, 10), rateMilliPercent: 7_250, createdAt: now), now: now)
        XCTAssertEqual(try s.liabilities.ledger().rateChanges.map(\.rateMilliPercent), [7_250])
        XCTAssertThrowsError(try s.liabilities.addRateChange(LoanRateChangeRecord(loanId: loan.id, effectiveDate: at(3, 10), rateMilliPercent: -1, createdAt: now), now: now))
        try s.liabilities.deleteRateChange(id: change.id)
        XCTAssertTrue(try s.liabilities.ledger().rateChanges.isEmpty)
        XCTAssertEqual(try count(MoneyTransaction.self, in: s), 0, "balance rows never create transactions")
    }

    // MARK: Linking a transaction that is already recorded

    func testAssociatingKeepsTheTransactionAndAddsNoSecondOne() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        var original = record(66_277, at(3, 15), title: "Northwind payment")
        original.receiptId = UUID()
        original.recurringBillId = UUID()
        try insert(original, into: s)

        try s.liabilities.associate(transactionId: original.id, loanId: loan.id, allocation: example, now: now)
        XCTAssertEqual(try s.transactions.allRecords(), [original], "same id, amount, date, receipt and bill; nothing added")
        XCTAssertEqual(try balance(loan, in: s), 943_723)
        XCTAssertTrue(try s.liabilities.integrityIssues().isEmpty)

        // Never twice, and never to two loans.
        let other = try s.liabilities.createLoan(loanRecord("Other"), balanceMinorUnits: 5_000, asOf: at(3, 1), now: now)
        XCTAssertThrowsError(try s.liabilities.associate(transactionId: original.id, loanId: other.id, allocation: nil, now: now)) {
            XCTAssertEqual($0 as? LiabilityError, .transactionAlreadyLinked)
        }
        XCTAssertEqual(try count(LoanPayment.self, in: s), 1)

        try s.liabilities.unlinkPayment(transactionId: original.id)
        XCTAssertEqual(try s.transactions.allRecords(), [original])
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 0)
        XCTAssertEqual(try balance(loan, in: s), 1_000_000)
    }

    func testAssociatingRefusesWhatWouldBeWrong() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        let income = try insert(record(66_277, at(3, 15), .income), into: s)
        let refund = try insert(record(66_277, at(3, 15), refund: true), into: s)
        let euros = try insert(record(66_277, at(3, 15), currency: "EUR"), into: s)
        let expense = try insert(record(66_277, at(3, 15)), into: s)
        let shared = try insert(record(8_000, at(3, 16)), into: s)
        let splits = SplitRepository(context: s.context)
        let person = try splits.addPerson(name: "Sam")
        try splits.setSplit(transaction: shared, shares: [person.id: 4_000])

        func refused(_ id: UUID, _ allocation: LoanAllocation? = nil, _ expected: LiabilityError) {
            XCTAssertThrowsError(try s.liabilities.associate(transactionId: id, loanId: loan.id, allocation: allocation, now: now)) {
                XCTAssertEqual($0 as? LiabilityError, expected)
            }
        }
        refused(income.id, nil, .notAnOutflow)
        refused(refund.id, nil, .notAnOutflow)
        refused(euros.id, nil, .currencyMismatch)
        refused(UUID(), nil, .transactionNotFound)
        refused(expense.id, LoanAllocation(principalMinorUnits: 66_276), .allocationDoesNotAddUp)
        refused(shared.id, nil, .transactionIsSplit)
        XCTAssertEqual(try count(LoanPayment.self, in: s), 0)
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 0)
        XCTAssertFalse(s.context.hasChanges)
    }

    // MARK: Edits and deletes

    func testEditingOrDeletingTheTransactionKeepsEverythingTrue() throws {
        let s = try makeStore()
        try s.persistence.seedDefaultsIfNeeded()
        let kinds = try ReferenceDataRepository(context: s.context).categoryKinds()
        let loan = try s.liabilities.createLoan(loanRecord(), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        let recorded = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(3, 15), allocation: example), now: now)

        // A new amount: the old parts no longer add up, so the breakdown is cleared and asked for again.
        var edit = TransactionDraft(editing: recorded.transaction)
        edit.amountText = "700.00"
        try s.transactions.save(edit, categoryKinds: kinds, now: now)
        XCTAssertEqual(try count(LoanPayment.self, in: s), 1)
        XCTAssertNil(try s.liabilities.payment(transactionId: recorded.transaction.id)?.allocation)
        XCTAssertEqual(try balance(loan, in: s), 1_000_000)
        XCTAssertTrue(try s.liabilities.integrityIssues().isEmpty)

        // Deleting the transaction removes its links in the same save.
        try s.transactions.delete(id: recorded.transaction.id)
        XCTAssertEqual(try count(LoanPayment.self, in: s), 0)
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 0)
        XCTAssertEqual(try count(LoanAccount.self, in: s), 1)
        XCTAssertTrue(try s.liabilities.integrityIssues().isEmpty)
    }

    func testALinkThatNoLongerFitsIsRemovedOnEdit() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        let recorded = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(3, 15), allocation: example), now: now)
        var changed = recorded.transaction
        changed.transactionType = .income
        try s.liabilities.transactionEdited(from: recorded.transaction, to: changed, now: now)
        try s.context.save()
        XCTAssertEqual(try count(LoanPayment.self, in: s), 0)
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 0)
        XCTAssertEqual(try count(MoneyTransaction.self, in: s), 1, "the transaction itself is never deleted by a link")
    }

    func testDeletingALoanKeepsItsTransactions() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(3, 15), allocation: example), now: now)
        try s.liabilities.addRateChange(LoanRateChangeRecord(loanId: loan.id, effectiveDate: at(3, 10), rateMilliPercent: 7_250, createdAt: now), now: now)
        try s.liabilities.deleteLoan(id: loan.id)
        XCTAssertEqual(try count(LoanAccount.self, in: s), 0)
        XCTAssertEqual(try count(LoanPayment.self, in: s), 0)
        XCTAssertEqual(try count(LoanBalanceEvent.self, in: s), 0)
        XCTAssertEqual(try count(LoanRateChange.self, in: s), 0)
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 0)
        XCTAssertEqual(try s.transactions.allRecords().map(\.amountMinorUnits), [66_277], "it counts as an ordinary expense again")
        XCTAssertTrue(try s.liabilities.integrityIssues().isEmpty)
    }

    // MARK: Reminders

    func testRemindersReuseBillsAndNeverDuplicateTheObligation() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(next: at(3, 15)), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        let billId = try s.liabilities.enableReminder(loanId: loan.id, now: now)
        XCTAssertEqual(try count(RecurringBill.self, in: s), 1)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.billId, billId)
        try s.liabilities.disableReminder(loanId: loan.id, now: now)
        XCTAssertNil(try s.liabilities.loan(id: loan.id)?.billId)
        XCTAssertEqual(try s.context.fetch(FetchDescriptor<RecurringBill>()).first?.isActive, false, "paused, with its history kept")

        // An existing bill for the same payment can be used instead of a second one.
        try s.liabilities.enableReminder(loanId: loan.id, existingBillId: billId, now: now)
        XCTAssertEqual(try count(RecurringBill.self, in: s), 1)
        try BillRepository(context: s.context).delete(id: billId)
        XCTAssertNil(try s.liabilities.loan(id: loan.id)?.billId)

        let noDate = try s.liabilities.createLoan(loanRecord("No date"), balanceMinorUnits: 1, asOf: at(3, 1), now: now)
        XCTAssertThrowsError(try s.liabilities.enableReminder(loanId: noDate.id, now: now))
    }

    // MARK: Purposes

    func testPurposesAreValidatedAndReplaceEachOther() throws {
        let s = try makeStore()
        let received = try insert(record(20_000, at(3, 10), .income, title: "Zelle payment"), into: s)
        func classify(_ p: TransactionPurpose, linked: UUID? = nil, expected: Int64? = nil, on id: UUID? = nil) throws {
            try s.liabilities.classify(TransactionClassificationRecord(transactionId: id ?? received.id, purpose: p, counterparty: "  Sam  ",
                                                                       linkedTransactionId: linked, expectedBackMinorUnits: expected, confirmedAt: now), now: now)
        }
        try classify(.giftReceived)
        try classify(.workPayment)
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 1, "one purpose per transaction")
        XCTAssertEqual(try s.liabilities.classification(transactionId: received.id)?.purpose, .workPayment)
        XCTAssertEqual(try s.liabilities.classification(transactionId: received.id)?.counterparty, "Sam")

        XCTAssertThrowsError(try classify(.giftGiven)) { XCTAssertEqual($0 as? ClassificationError, .wrongDirection) }
        XCTAssertThrowsError(try classify(.loanPayment)) { XCTAssertEqual($0 as? ClassificationError, .alreadyLoanPayment) }
        XCTAssertThrowsError(try classify(.loanRepaymentReceived)) { XCTAssertEqual($0 as? ClassificationError, .personalDebtRequired) }
        XCTAssertThrowsError(try classify(.loanDisbursement)) { XCTAssertEqual($0 as? ClassificationError, .loanRequired) }
        XCTAssertThrowsError(try classify(.giftReceived, on: UUID())) { XCTAssertEqual($0 as? ClassificationError, .transactionNotFound) }
        XCTAssertEqual(try s.liabilities.classification(transactionId: received.id)?.purpose, .workPayment, "refused changes leave the purpose alone")

        try s.liabilities.removeClassification(transactionId: received.id)
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 0)
        XCTAssertEqual(try s.transactions.allRecords(), [received], "a purpose never edits its transaction")
    }

    func testReimbursementLinksAreChecked() throws {
        let s = try makeStore()
        let dinner = try insert(record(10_000, at(3, 2), title: "Team dinner"), into: s)
        let shared = try insert(record(9_000, at(3, 3), title: "Shared cab"), into: s)
        let back = try insert(record(6_000, at(3, 9), .income), into: s)
        let more = try insert(record(5_000, at(3, 10), .income), into: s)
        let euros = try insert(record(1_000, at(3, 10), .income, currency: "EUR"), into: s)
        let splits = SplitRepository(context: s.context)
        try splits.setSplit(transaction: shared, shares: [try splits.addPerson(name: "Ana").id: 4_500])
        func link(_ source: TransactionRecord, to expense: UUID?) throws {
            try s.liabilities.classify(TransactionClassificationRecord(transactionId: source.id, purpose: .reimbursement, linkedTransactionId: expense,
                                                                       confirmedAt: now), now: now)
        }
        try s.liabilities.classify(TransactionClassificationRecord(transactionId: dinner.id, purpose: .reimbursableExpense, expectedBackMinorUnits: 8_000,
                                                                   confirmedAt: now), now: now)
        XCTAssertThrowsError(try s.liabilities.classify(TransactionClassificationRecord(transactionId: dinner.id, purpose: .reimbursableExpense,
                                                                                        expectedBackMinorUnits: 10_001, confirmedAt: now), now: now)) {
            XCTAssertEqual($0 as? ClassificationError, .invalidExpectedAmount)
        }
        try link(back, to: dinner.id)
        XCTAssertThrowsError(try link(more, to: dinner.id)) { XCTAssertEqual($0 as? ClassificationError, .reimbursementTooLarge) }
        XCTAssertThrowsError(try link(more, to: shared.id)) { XCTAssertEqual($0 as? ClassificationError, .linkedExpenseIsSplit) }
        XCTAssertThrowsError(try link(more, to: back.id)) { XCTAssertEqual($0 as? ClassificationError, .linkedExpenseNotAnExpense) }
        XCTAssertThrowsError(try link(more, to: more.id)) { XCTAssertEqual($0 as? ClassificationError, .linkedToItself) }
        XCTAssertThrowsError(try link(euros, to: dinner.id)) { XCTAssertEqual($0 as? ClassificationError, .linkedExpenseOtherCurrency) }
        try link(more, to: nil)

        let ledger = try s.liabilities.ledger()
        let records = try s.transactions.allRecords()
        let report = LedgerReporting.reimbursements(records, ledger: ledger)
        XCTAssertEqual(report.lines.first?.netMinorUnits, 4_000)
        XCTAssertEqual(report.lines.first?.outstandingMinorUnits, 2_000)
        XCTAssertEqual(report.unlinked.map(\.id), [more.id])
        // Neither reimbursement is income; the dinner counts what it really cost.
        let counted = LedgerReporting.reportingRecords(records, ledger: ledger)
        XCTAssertFalse(counted.contains { $0.id == back.id || $0.id == more.id })
        XCTAssertEqual(counted.first { $0.id == dinner.id }?.amountMinorUnits, 4_000)

        // The expense is deleted: its reimbursement stays, clearly unlinked, and is still not income.
        try s.transactions.delete(id: dinner.id)
        XCTAssertNil(try s.liabilities.classification(transactionId: back.id)?.linkedTransactionId)
        XCTAssertEqual(try s.liabilities.classification(transactionId: back.id)?.purpose, .reimbursement)
        XCTAssertTrue(try s.liabilities.integrityIssues().isEmpty)
    }

    // MARK: Personal lending and borrowing

    func testMoneyLentIsAReceivableAndItsRepaymentIsNotIncome() throws {
        let s = try makeStore()
        let sent = try insert(record(50_000, at(3, 2), title: "Zelle to Sam"), into: s)
        let debt = try s.liabilities.createDebt(PersonalDebtRecord(direction: .lent, counterparty: " Sam Rivera ", originalMinorUnits: 1, currencyCode: "USD",
                                                                   date: at(1, 1), transactionId: sent.id, createdAt: now), now: now)
        XCTAssertEqual(debt.counterparty, "Sam Rivera")
        XCTAssertEqual(debt.originalMinorUnits, 50_000, "the amount comes from the linked transaction")
        XCTAssertEqual(try s.liabilities.classification(transactionId: sent.id)?.purpose, .moneyLent)

        let back = try insert(record(20_000, at(3, 10), .income, title: "Zelle from Sam"), into: s)
        try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debt.id, kind: .repayment, amountMinorUnits: 1, date: at(1, 1), transactionId: back.id,
                                                               createdAt: now), now: now)
        try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debt.id, kind: .interest, amountMinorUnits: 500, date: at(3, 11), createdAt: now), now: now)
        var ledger = try s.liabilities.ledger()
        XCTAssertEqual(PersonalDebtMath.balance(debt, entries: ledger.debtEntries).remainingMinorUnits, 30_000)
        XCTAssertTrue(LedgerReporting.reportingRecords(try s.transactions.allRecords(), ledger: ledger).isEmpty, "lending is not spending; repayment is not income")
        XCTAssertEqual(try count(MoneyTransaction.self, in: s), 2, "entries never create transactions")

        // Not more than is owed, and one entry per transaction.
        XCTAssertThrowsError(try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debt.id, kind: .repayment, amountMinorUnits: 30_001, date: at(3, 12),
                                                                                    createdAt: now), now: now)) {
            XCTAssertEqual($0 as? LiabilityError, .repaymentTooLarge)
        }
        XCTAssertThrowsError(try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debt.id, kind: .repayment, amountMinorUnits: 1, date: at(3, 12),
                                                                                    transactionId: back.id, createdAt: now), now: now)) {
            XCTAssertEqual($0 as? LiabilityError, .transactionAlreadyLinked)
        }
        try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debt.id, kind: .forgiven, amountMinorUnits: 30_000, date: at(3, 13), createdAt: now), now: now)
        ledger = try s.liabilities.ledger()
        XCTAssertTrue(PersonalDebtMath.balance(debt, entries: ledger.debtEntries).isSettled)
        XCTAssertTrue(try s.liabilities.integrityIssues().isEmpty)

        // Deleting the repayment's transaction removes its entry: what is owed goes back up.
        try s.transactions.delete(id: back.id)
        XCTAssertEqual(try s.liabilities.ledger().debtEntries.filter { $0.kind == .repayment }.count, 0)

        try s.liabilities.deleteDebt(id: debt.id)
        XCTAssertEqual(try count(PersonalDebt.self, in: s), 0)
        XCTAssertEqual(try count(PersonalDebtEntry.self, in: s), 0)
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 0)
        XCTAssertEqual(try count(MoneyTransaction.self, in: s), 1)
    }

    func testMoneyBorrowedIsALiabilityAndNotIncome() throws {
        let s = try makeStore()
        let received = try insert(record(80_000, at(3, 2), .income, title: "From Ana"), into: s)
        let debt = try s.liabilities.createDebt(PersonalDebtRecord(direction: .borrowed, counterparty: "Ana", originalMinorUnits: 80_000, currencyCode: "USD",
                                                                   date: at(3, 2), transactionId: received.id, createdAt: now), now: now)
        let paid = try insert(record(30_000, at(3, 12), title: "To Ana"), into: s)
        try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debt.id, kind: .repayment, amountMinorUnits: 30_000, date: at(3, 12), transactionId: paid.id,
                                                               createdAt: now), now: now)
        let ledger = try s.liabilities.ledger()
        let records = try s.transactions.allRecords()
        XCTAssertTrue(LedgerReporting.reportingRecords(records, ledger: ledger).isEmpty)
        XCTAssertEqual(LedgerReporting.reportingRecords(records, ledger: ledger, mode: .cashPlan).map(\.id), [paid.id])
        let statement = NetWorthStatement.make(base: NetWorth(cashMinorUnits: 0, bankMinorUnits: 100_000, investmentsMinorUnits: 0, creditCardDebtMinorUnits: 0),
                                               currencyCode: "USD", ledger: ledger, now: now, calendar: calendar)
        XCTAssertEqual(statement.borrowedMinorUnits, 50_000)
        XCTAssertEqual(statement.netWorthMinorUnits, 50_000)

        // A pre-existing debt with no transaction creates nothing but the record.
        try s.liabilities.createDebt(PersonalDebtRecord(direction: .borrowed, counterparty: "Lee", originalMinorUnits: 5_000, currencyCode: "USD",
                                                        date: at(1, 2), createdAt: now), now: now)
        XCTAssertEqual(try count(MoneyTransaction.self, in: s), 2)
        // The wrong direction is refused: spending can't be "money borrowed".
        XCTAssertThrowsError(try s.liabilities.createDebt(PersonalDebtRecord(direction: .borrowed, counterparty: "Kim", originalMinorUnits: 1, currencyCode: "USD",
                                                                             date: at(1, 2), transactionId: paid.id, createdAt: now), now: now))
    }

    // MARK: Daily Allowance

    func testPayingALoanNeverGrowsTheAllowance() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        try insert(record(4_000, at(3, 5), title: "Groceries"), into: s)
        let before = try DailyAllowanceLoader.personalRecords(context: s.context).map(\.amountMinorUnits).reduce(0, +)
        try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(3, 15), allocation: example), now: now)
        let lent = try insert(record(10_000, at(3, 16), title: "To Sam"), into: s)
        try s.liabilities.createDebt(PersonalDebtRecord(direction: .lent, counterparty: "Sam", originalMinorUnits: 10_000, currencyCode: "USD", date: at(3, 16),
                                                        transactionId: lent.id, createdAt: now), now: now)
        let plan = try DailyAllowanceLoader.personalRecords(context: s.context)
        // The whole payment is counted once: not $100.00 (which would free up allowance) and not twice.
        XCTAssertEqual(plan.map(\.amountMinorUnits).reduce(0, +), before + 66_277)
        XCTAssertEqual(plan.count, 2)
    }

    // MARK: Backup, restore and Delete All

    private func fill(_ s: Store) throws -> (loan: LoanRecord, debt: PersonalDebtRecord) {
        let loan = try s.liabilities.createLoan(loanRecord(next: at(3, 15)), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(3, 15), allocation: example), now: now)
        try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 40_000, date: at(3, 16), kind: .extra), now: now)
        try s.liabilities.addBalanceEvent(LoanBalanceEventRecord(loanId: loan.id, date: at(3, 5), kind: .capitalizedInterest, amountMinorUnits: 1_000, createdAt: now), now: now)
        try s.liabilities.addRateChange(LoanRateChangeRecord(loanId: loan.id, effectiveDate: at(3, 10), rateMilliPercent: 7_250, createdAt: now), now: now)
        let sent = try insert(record(50_000, at(3, 2), title: "To Sam"), into: s)
        let debt = try s.liabilities.createDebt(PersonalDebtRecord(direction: .lent, counterparty: "Sam", originalMinorUnits: 50_000, currencyCode: "USD",
                                                                   date: at(3, 2), transactionId: sent.id, createdAt: now), now: now)
        try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debt.id, kind: .repayment, amountMinorUnits: 5_000, date: at(3, 8), createdAt: now), now: now)
        let dinner = try insert(record(10_000, at(3, 3), title: "Dinner"), into: s)
        let back = try insert(record(6_000, at(3, 9), .income), into: s)
        try s.liabilities.classify(TransactionClassificationRecord(transactionId: back.id, purpose: .reimbursement, linkedTransactionId: dinner.id,
                                                                   confirmedAt: now), now: now)
        return (loan, debt)
    }

    func testEverythingRoundTripsThroughABackupAndRestoresOnce() throws {
        let source = try makeStore()
        let made = try fill(source)
        let payload = try source.backup.makePayload(now: now)
        XCTAssertEqual(payload.liabilities?.loans.count, 1)
        XCTAssertEqual(payload.liabilities?.payments.count, 2)
        let data = try BackupService.encode(payload)

        let target = try makeStore()
        let summary = try target.backup.restore(try BackupService.decode(data))
        XCTAssertEqual(summary.loansAdded, 1)
        XCTAssertEqual(summary.loanPaymentsAdded, 2)
        XCTAssertEqual(summary.personalDebtsAdded, 1)
        XCTAssertEqual(summary.purposesAdded, 4)
        XCTAssertEqual(summary.liabilityItemsSkipped, 0)
        XCTAssertTrue(try target.liabilities.integrityIssues().isEmpty)
        XCTAssertEqual(try balance(made.loan, in: target), try balance(made.loan, in: source))
        let copied = try BackupLiabilityData.make(from: target.context), original = try BackupLiabilityData.make(from: source.context)
        XCTAssertEqual(Set(copied.loans), Set(original.loans))
        XCTAssertEqual(Set(copied.payments), Set(original.payments))
        XCTAssertEqual(Set(copied.balanceEvents), Set(original.balanceEvents))
        XCTAssertEqual(Set(copied.rateChanges), Set(original.rateChanges))
        XCTAssertEqual(Set(copied.debts), Set(original.debts))
        XCTAssertEqual(Set(copied.debtEntries), Set(original.debtEntries))
        XCTAssertEqual(Set(copied.classifications), Set(original.classifications))
        let sourceLedger = try source.liabilities.ledger(), targetLedger = try target.liabilities.ledger()
        XCTAssertEqual(LedgerReporting.reportingRecords(try target.transactions.allRecords(), ledger: targetLedger).map(\.amountMinorUnits).sorted(),
                       LedgerReporting.reportingRecords(try source.transactions.allRecords(), ledger: sourceLedger).map(\.amountMinorUnits).sorted())

        // Restoring the same backup again adds nothing and changes nothing.
        let again = try target.backup.restore(try BackupService.decode(data))
        XCTAssertEqual(again.loansAdded, 0)
        XCTAssertEqual(again.loanPaymentsAdded, 0)
        XCTAssertEqual(again.personalDebtsAdded, 0)
        XCTAssertEqual(again.purposesAdded, 0)
        XCTAssertGreaterThan(again.liabilityItemsSkipped, 0, "what is left out is counted, never silently dropped")
        XCTAssertEqual(try count(LoanAccount.self, in: target), 1)
        XCTAssertEqual(try count(LoanPayment.self, in: target), 2)
        XCTAssertEqual(try count(LoanBalanceEvent.self, in: target), 2)
        XCTAssertEqual(try count(PersonalDebtEntry.self, in: target), 1)
        XCTAssertEqual(try count(TransactionClassification.self, in: target), 4)
    }

    func testABackupWithoutTheSectionStillRestores() throws {
        let source = try makeStore()
        try insert(record(4_000, at(3, 5)), into: source)
        var payload = try source.backup.makePayload(now: now)
        payload.liabilities = nil       // as written by 2.1 and earlier
        let target = try makeStore()
        let summary = try target.backup.restore(try BackupService.decode(try BackupService.encode(payload)))
        XCTAssertEqual(summary.transactionsAdded, 1)
        XCTAssertEqual(summary.loansAdded, 0)
        XCTAssertEqual(try count(LoanAccount.self, in: target), 0)
    }

    func testRestoredMetadataNeverChangesWhatIsAlreadyHere() throws {
        // This iPhone already has the transaction, with no purpose. A backup claims it is a principal-only loan
        // payment (which would take it out of spending) and a reimbursement link. Neither may be applied.
        let source = try makeStore()
        let made = try fill(source)
        let payload = try source.backup.makePayload(now: now)

        let target = try makeStore()
        for t in payload.transactions { try insert(t, into: target) }
        let before = try target.transactions.allRecords()
        let summary = try target.backup.restore(payload)
        XCTAssertEqual(summary.purposesAdded, 0)
        XCTAssertEqual(summary.loanPaymentsAdded, 0)
        XCTAssertEqual(try count(TransactionClassification.self, in: target), 0)
        XCTAssertEqual(try count(LoanPayment.self, in: target), 0)
        XCTAssertEqual(try target.transactions.allRecords(), before)
        // The loan and the personal debt are new here, so they are added, unlinked from the transactions that were not.
        XCTAssertEqual(summary.loansAdded, 1)
        XCTAssertEqual(try balance(made.loan, in: target), 1_001_000)
        XCTAssertNil(try target.liabilities.ledger().debts.first?.transactionId)
        XCTAssertGreaterThan(summary.liabilityItemsSkipped, 0)
        XCTAssertTrue(try target.liabilities.integrityIssues().isEmpty)
        // Spending on this iPhone is exactly what it was.
        XCTAssertEqual(LedgerReporting.reportingRecords(before, ledger: try target.liabilities.ledger()), before)
    }

    func testHostileSectionsAreRefusedWhole() throws {
        let source = try makeStore()
        _ = try fill(source)
        let good = try source.backup.makePayload(now: now)
        let section = try XCTUnwrap(good.liabilities)
        XCTAssertNoThrow(try section.validate(transactions: good.transactions))

        var cases: [(String, BackupLiabilityData)] = []
        func mutate(_ name: String, _ change: (inout BackupLiabilityData) -> Void) {
            var copy = section
            change(&copy)
            cases.append((name, copy))
        }
        mutate("duplicate loan id") { $0.loans.append($0.loans[0]) }
        mutate("duplicate payment for one transaction") {
            var p = $0.payments[0]; p.id = UUID(); $0.payments.append(p)
        }
        mutate("two purposes for one transaction") {
            var c = $0.classifications[0]; c.id = UUID(); $0.classifications.append(c)
        }
        mutate("breakdown that doesn't add up") { $0.payments[0].allocation = LoanAllocation(principalMinorUnits: 1) }
        mutate("negative part") { $0.payments[0].allocation = LoanAllocation(principalMinorUnits: 70_000, interestMinorUnits: -3_723) }
        mutate("payment for a missing loan") { $0.payments[0].loanId = UUID() }
        mutate("payment for a missing transaction") { $0.payments[0].transactionId = UUID() }
        mutate("loan without a reported balance") { $0.balanceEvents.removeAll { $0.kind == .reportedBalance } }
        mutate("balance row for a missing loan") { $0.balanceEvents[0].loanId = UUID() }
        mutate("negative balance") { $0.balanceEvents[0].amountMinorUnits = -5 }
        mutate("rate out of range") { $0.rateChanges[0].rateMilliPercent = 100_001 }
        mutate("loan with an empty name") { $0.loans[0].name = " " }
        mutate("loan in an invalid currency") { $0.loans[0].currencyCode = "??" }
        mutate("payment in another currency than its loan") { $0.loans[0].currencyCode = "EUR" }
        mutate("debt with zero amount") { $0.debts[0].originalMinorUnits = 0 }
        mutate("entry for a missing debt") { $0.debtEntries[0].debtId = UUID() }
        mutate("repaid more than lent") { $0.debtEntries[0].amountMinorUnits = 50_001 }
        mutate("purpose for a missing transaction") { $0.classifications[0].transactionId = UUID() }
        mutate("loan payment purpose without a payment row") { $0.payments.removeAll() }
        mutate("purpose in the wrong direction") {
            let i = $0.classifications.firstIndex { $0.purpose == .reimbursement }!
            $0.classifications[i].purpose = .giftGiven
        }
        mutate("reimbursement linked to itself") {
            let i = $0.classifications.firstIndex { $0.purpose == .reimbursement }!
            $0.classifications[i].linkedTransactionId = $0.classifications[i].transactionId
        }
        mutate("money lent without its record") {
            let i = $0.classifications.firstIndex { $0.purpose == .moneyLent }!
            $0.classifications[i].personalDebtId = nil
        }
        mutate("too many loans") {
            let template = $0.loans[0]
            $0.loans = (0...LoanRecord.maximumLoans).map { _ in var l = template; l.id = UUID(); return l }
        }
        for (name, bad) in cases {
            XCTAssertThrowsError(try bad.validate(transactions: good.transactions), name)
            let target = try makeStore()
            var payload = good
            payload.liabilities = bad
            XCTAssertThrowsError(try target.backup.restore(payload), name)
            XCTAssertEqual(try count(LoanAccount.self, in: target), 0, name)
            XCTAssertEqual(try count(MoneyTransaction.self, in: target), 0, "\(name): nothing at all is imported")
            XCTAssertEqual(try count(TransactionClassification.self, in: target), 0, name)
        }
    }

    func testDeleteAllRemovesLoansDebtsAndPurposes() throws {
        let s = try makeStore()
        _ = try fill(s)
        _ = try s.backup.deleteAllData()
        XCTAssertEqual(try count(LoanAccount.self, in: s), 0)
        XCTAssertEqual(try count(LoanPayment.self, in: s), 0)
        XCTAssertEqual(try count(LoanBalanceEvent.self, in: s), 0)
        XCTAssertEqual(try count(LoanRateChange.self, in: s), 0)
        XCTAssertEqual(try count(PersonalDebt.self, in: s), 0)
        XCTAssertEqual(try count(PersonalDebtEntry.self, in: s), 0)
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 0)
        XCTAssertEqual(try count(MoneyTransaction.self, in: s), 0)
    }

    // MARK: Update from 11.0.0

    func testVersion11StoreMigratesTo12AndNothingIsReclassified() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "LiabilityStore-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        roots.append(folder)
        let url = folder.appending(path: "TallySeam.store")
        let old = [record(66_277, at(2, 15), title: "Northwind Auto Finance"), record(20_000, at(2, 20), .income, title: "Zelle from Sam"),
                   record(4_321, at(3, 2), title: "Groceries")]
        do {
            let schema = Schema(versionedSchema: TallySeamSchemaV11.self)
            let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let context = ModelContext(container)
            for r in old { context.insert(MoneyTransaction(record: r)) }
            context.insert(Budget(categoryId: nil, amountMinorUnits: 310_000, currencyCode: "USD", effectiveStartMonth: at(1, 1)))
            context.insert(RecurringBill(title: "Rent", expectedAmountMinorUnits: 150_000, currencyCode: "USD", recurrenceRule: .monthly, nextDueDate: at(3, 20)))
            context.insert(AppSettings())
            try context.save()
        }
        let s = try makeStore(persistence: try PersistenceService(storeURL: url))
        XCTAssertEqual(Set(try s.transactions.allRecords()), Set(old), "every transaction is exactly as it was")
        XCTAssertEqual(try count(Budget.self, in: s), 1)
        XCTAssertEqual(try count(RecurringBill.self, in: s), 1)
        XCTAssertEqual(try count(AppSettings.self, in: s), 1)
        // The update adds empty tables: no loan, no purpose and no link is created for old transactions.
        XCTAssertEqual(try count(TransactionClassification.self, in: s), 0)
        XCTAssertEqual(try count(LoanAccount.self, in: s), 0)
        XCTAssertEqual(try count(LoanPayment.self, in: s), 0)
        XCTAssertEqual(try count(LoanBalanceEvent.self, in: s), 0)
        XCTAssertEqual(try count(LoanRateChange.self, in: s), 0)
        XCTAssertEqual(try count(PersonalDebt.self, in: s), 0)
        XCTAssertEqual(try count(PersonalDebtEntry.self, in: s), 0)
        let ledger = try s.liabilities.ledger()
        XCTAssertTrue(ledger.isEmpty)
        XCTAssertEqual(Set(LedgerReporting.reportingRecords(old, ledger: ledger)), Set(old), "totals are unchanged by the update")

        // The new tables work on the migrated store, and only when the person acts.
        let loan = try s.liabilities.createLoan(loanRecord(), balanceMinorUnits: 1_000_000, asOf: at(3, 1), now: now)
        try s.liabilities.associate(transactionId: old[0].id, loanId: loan.id, allocation: example, now: now)
        XCTAssertEqual(try balance(loan, in: s), 1_000_000, "dated before the reported balance, so already inside it")
        XCTAssertTrue(try s.liabilities.integrityIssues().isEmpty)
    }

    // MARK: Larger stores

    /// Stores 1,000, 10,000 and 50,000 transactions with a loan paid from every 25th, then measures loading the
    /// ledger, the two projections and the loan's balance. Times are printed for the test log; the bounds are loose.
    func testLedgerLoadsAndProjectsAt1kTo50kTransactions() throws {
        for size in [1_000, 10_000, 50_000] {
            let s = try makeStore()
            let loan = try s.liabilities.createLoan(loanRecord(), balanceMinorUnits: 900_000_000, asOf: at(1, 1, year: 2020), now: now)
            var payments = 0
            for i in 0..<size {
                let r = record(Int64(1_000 + i % 9_000), at(1, 2, year: 2020).addingTimeInterval(Double(i) * 3_600), i % 7 == 0 ? .income : .expense)
                s.context.insert(MoneyTransaction(record: r))
                guard i % 25 == 1, r.transactionType == .expense else { continue }
                s.context.insert(LoanPayment(record: LoanPaymentRecord(loanId: loan.id, transactionId: r.id,
                                                                       allocation: LoanAllocation(principalMinorUnits: r.amountMinorUnits - 100, interestMinorUnits: 100),
                                                                       createdAt: now)))
                s.context.insert(TransactionClassification(record: TransactionClassificationRecord(transactionId: r.id, purpose: .loanPayment, loanId: loan.id,
                                                                                                   confirmedAt: now)))
                payments += 1
            }
            try s.context.save()

            var started = Date()
            let ledger = try s.liabilities.ledger()
            let loadMs = Int(Date().timeIntervalSince(started) * 1_000)
            let records = try s.transactions.allRecords()
            started = Date()
            let counted = LedgerReporting.reportingRecords(records, ledger: ledger)
            let plan = LedgerReporting.reportingRecords(records, ledger: ledger, mode: .cashPlan)
            let projectMs = Int(Date().timeIntervalSince(started) * 1_000)
            started = Date()
            let b = try XCTUnwrap(ledger.balance(of: loan, asOf: at(1, 1, year: 2030), calendar: calendar))
            let overview = LiabilityOverviewBuilder.build(ledger, now: at(1, 1, year: 2030), calendar: calendar)
            let balanceMs = Int(Date().timeIntervalSince(started) * 1_000)
            print("LIABILITY-PERF store transactions=\(size) payments=\(payments) ledgerLoadMs=\(loadMs) projectionsMs=\(projectMs) balanceAndOverviewMs=\(balanceMs)")

            XCTAssertEqual(ledger.payments.count, payments)
            XCTAssertEqual(counted.count, size, "each payment still counts its interest")
            XCTAssertEqual(plan.count, size)
            XCTAssertEqual(b.principalPaidSinceReport, ledger.payments.compactMap { $0.allocation?.principalMinorUnits }.reduce(0, +))
            XCTAssertEqual(overview.openLoanCount, 1)
            XCTAssertLessThan(loadMs + projectMs + balanceMs, 30_000)
        }
    }
}
