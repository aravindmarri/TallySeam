import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Links between money records stay true whichever screen changes them: statement confirm and undo, the transaction
/// editor, a bill marked paid, the loan's own screen and Quick Add. Each test first shows the defect it guards
/// against in its name. Encrypted backups are checked after every kind of change. Synthetic data only.
@MainActor
final class FinancialIntegrityTests: XCTestCase {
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

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private var now: Date { at(7, 20) }

    private struct Store {
        let persistence: PersistenceService
        let liabilities: LiabilityRepository
        let transactions: TransactionRepository
        let bills: BillRepository
        let statements: StatementRepository
        let backup: BackupService
        let kinds: [UUID: CategoryKind]
        let bank: PaymentMethod
        @MainActor var context: ModelContext { persistence.context }
    }

    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let folder = FileManager.default.temporaryDirectory.appending(path: "IntegrityReceipts-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(folder)
        let bank = PaymentMethod(name: "Everyday Checking", type: .debitCard, lastFourDigits: "2222")
        p.context.insert(bank)
        try p.context.save()
        return Store(persistence: p, liabilities: LiabilityRepository(context: p.context, calendar: calendar),
                     transactions: TransactionRepository(context: p.context), bills: BillRepository(context: p.context, calendar: calendar),
                     statements: StatementRepository(context: p.context),
                     backup: BackupService(context: p.context, storage: ReceiptStorageService(rootURL: folder)),
                     kinds: try ReferenceDataRepository(context: p.context).categoryKinds(), bank: bank)
    }

    private func record(_ amount: Int64, _ date: Date, _ type: TransactionType = .expense, title: String = "Synthetic",
                        method: UUID? = nil) -> TransactionRecord {
        TransactionRecord(transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: amount, currencyCode: "USD", merchant: title,
                          title: title, transactionType: type, paymentMethodId: method)
    }

    @discardableResult
    private func insert(_ r: TransactionRecord, into s: Store) throws -> TransactionRecord {
        s.context.insert(MoneyTransaction(record: r))
        try s.context.save()
        return r
    }

    private func loanRecord(next: Date? = nil) -> LoanRecord {
        LoanRecord(name: "Car loan", kind: .auto, lender: "Northwind Auto Finance", currencyCode: "USD", interestType: .fixed, rateMilliPercent: 6_000,
                   paymentMinorUnits: 66_277, nextPaymentDate: next, createdAt: at(1, 1))
    }

    private let example = LoanAllocation(principalMinorUnits: 56_277, interestMinorUnits: 10_000)

    private func edit(_ id: UUID, in s: Store, _ change: (inout TransactionDraft) -> Void) throws {
        let current = try XCTUnwrap(try s.transactions.fetch(id: id)?.record)
        var d = TransactionDraft(editing: current)
        change(&d)
        try s.transactions.save(d, categoryKinds: s.kinds, now: now)
    }

    private func amount(_ id: UUID, in s: Store) throws -> Int64? { try s.transactions.fetch(id: id)?.amountMinorUnits }

    private func assertIntact(_ s: Store, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertEqual(try s.liabilities.integrityIssues(), [], file: file, line: line)
    }

    /// A July bank statement for the checking account with the given withdrawal lines.
    private func saveBank(_ withdrawals: [String], in s: Store) throws -> ImportedStatement {
        let text = ["Wells Fargo Everyday Checking", "Statement period 07/01/2026 - 07/31/2026", "Beginning balance $5,000.00",
                    "Ending balance $4,330.00", "Withdrawals"] + withdrawals
        let p = StatementImportService.preview(text: DocumentText(pages: [DocumentPage(index: 0, lines: text, source: .plainText)]),
                                               format: .text, defaultCurrency: "USD", calendar: calendar, now: at(8, 1))
        XCTAssertEqual(p.kind, .bankStatement)
        return try s.statements.saveStatement(p, filename: "bank.pdf", fingerprint: UUID().uuidString, paymentMethodId: s.bank.id,
                                              config: ReconciliationConfig(), calendar: calendar)
    }

    private func line(_ statement: ImportedStatement, in s: Store) throws -> StatementTransaction {
        try XCTUnwrap(try s.statements.fetchLines(statementId: statement.id).first)
    }

    // MARK: 1. Statement confirm and undo

    func testStatementAmountOnALoanPaymentNoLongerLeavesABreakdownThatDoesNotAddUp() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(), balanceMinorUnits: 1_000_000, asOf: at(7, 1), now: now)
        let paid = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(7, 15),
                                                                    paymentMethodId: s.bank.id, allocation: example), now: now)
        let statement = try saveBank(["07/15 NORTHWIND AUTO FINANCE 670.00"], in: s)
        let l = try line(statement, in: s)

        // Before: the amount became 670.00 while the breakdown still said 562.77 + 100.00, and the balance fell by 562.77.
        try s.statements.confirm(lineId: l.id, transactionId: paid.transaction.id, useStatementAmount: true, now: now)
        XCTAssertEqual(try amount(paid.transaction.id, in: s), 67_000)
        XCTAssertNil(try s.liabilities.payment(transactionId: paid.transaction.id)?.allocation, "the breakdown is asked for again")
        XCTAssertEqual(try s.liabilities.ledger().balance(of: loan, asOf: now, calendar: calendar)?.principalMinorUnits, 1_000_000)
        try assertIntact(s)

        // Undo puts the amount back and still leaves every link true.
        try s.statements.undo(lineId: l.id)
        XCTAssertEqual(try amount(paid.transaction.id, in: s), 66_277)
        XCTAssertNotNil(try s.liabilities.payment(transactionId: paid.transaction.id), "still a payment of the loan")
        try assertIntact(s)
    }

    func testStatementAmountCanNotPayBackMoreThanAPersonalDebtOwes() throws {
        let s = try makeStore()
        let debt = try s.liabilities.createDebt(PersonalDebtRecord(direction: .lent, counterparty: "Sam", originalMinorUnits: 50_000,
                                                                   currencyCode: "USD", date: at(7, 1), createdAt: now), now: now)
        let back = try insert(record(50_000, at(7, 15), .income, title: "Sam", method: s.bank.id), into: s)
        try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debt.id, kind: .repayment, amountMinorUnits: 50_000, date: at(7, 15),
                                                               transactionId: back.id, createdAt: now), now: now)
        let text = ["Wells Fargo Everyday Checking", "Statement period 07/01/2026 - 07/31/2026", "Beginning balance $5,000.00",
                    "Ending balance $5,600.00", "Deposits", "07/15 MOBILE DEPOSIT SAM 600.00"]
        let p = StatementImportService.preview(text: DocumentText(pages: [DocumentPage(index: 0, lines: text, source: .plainText)]),
                                               format: .text, defaultCurrency: "USD", calendar: calendar, now: at(8, 1))
        let statement = try s.statements.saveStatement(p, filename: "bank.pdf", fingerprint: UUID().uuidString, paymentMethodId: s.bank.id,
                                                       config: ReconciliationConfig(), calendar: calendar)
        let l = try line(statement, in: s)

        // Before: the repayment silently became 600.00 on a 500.00 debt.
        XCTAssertThrowsError(try s.statements.confirm(lineId: l.id, transactionId: back.id, useStatementAmount: true, now: now)) {
            XCTAssertEqual($0 as? LiabilityError, .editWouldOverpayDebt)
        }
        XCTAssertEqual(try amount(back.id, in: s), 50_000, "nothing changed")
        XCTAssertNotEqual(try s.statements.fetchLine(id: l.id).status, .matched)
        try assertIntact(s)
    }

    // MARK: 2. Personal debts and reimbursements when a linked transaction is edited

    func testARepaymentEditedAboveWhatIsOwedIsRefused() throws {
        let s = try makeStore()
        let debt = try s.liabilities.createDebt(PersonalDebtRecord(direction: .lent, counterparty: "Sam", originalMinorUnits: 20_000,
                                                                   currencyCode: "USD", date: at(7, 1), createdAt: now), now: now)
        let back = try insert(record(15_000, at(7, 10), .income, title: "Sam"), into: s)
        try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debt.id, kind: .repayment, amountMinorUnits: 15_000, date: at(7, 10),
                                                               transactionId: back.id, createdAt: now), now: now)
        XCTAssertThrowsError(try edit(back.id, in: s) { $0.amountText = "250.00" }) {
            XCTAssertEqual($0 as? LiabilityError, .editWouldOverpayDebt)
        }
        XCTAssertEqual(try amount(back.id, in: s), 15_000)
        // Within what is owed, the entry follows the edit.
        try edit(back.id, in: s) { $0.amountText = "200.00" }
        XCTAssertEqual(try s.context.fetch(FetchDescriptor<PersonalDebtEntry>()).first?.amountMinorUnits, 20_000)
        try assertIntact(s)
    }

    func testMoneyLentCanNotBeEditedBelowWhatWasAlreadyRepaid() throws {
        let s = try makeStore()
        let sent = try insert(record(30_000, at(7, 1), title: "To Sam"), into: s)
        let debt = try s.liabilities.createDebt(PersonalDebtRecord(direction: .lent, counterparty: "Sam", originalMinorUnits: 30_000,
                                                                   currencyCode: "USD", date: at(7, 1), transactionId: sent.id, createdAt: now), now: now)
        try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debt.id, kind: .repayment, amountMinorUnits: 25_000, date: at(7, 9),
                                                               createdAt: now), now: now)
        XCTAssertThrowsError(try edit(sent.id, in: s) { $0.amountText = "200.00" }) {
            XCTAssertEqual($0 as? LiabilityError, .editWouldOverpayDebt)
        }
        XCTAssertEqual(try amount(sent.id, in: s), 30_000)
        try assertIntact(s)
    }

    func testAnExpenseCanNotShrinkBelowWhatWasPaidBackForIt() throws {
        let s = try makeStore()
        let dinner = try insert(record(10_000, at(7, 3), title: "Dinner"), into: s)
        let back = try insert(record(6_000, at(7, 9), .income, title: "Alex"), into: s)
        try s.liabilities.classify(TransactionClassificationRecord(transactionId: back.id, purpose: .reimbursement, linkedTransactionId: dinner.id,
                                                                   confirmedAt: now), now: now)
        XCTAssertThrowsError(try edit(dinner.id, in: s) { $0.amountText = "50.00" }) {
            XCTAssertEqual($0 as? ClassificationError, .expenseSmallerThanReimbursements)
        }
        XCTAssertEqual(try amount(dinner.id, in: s), 10_000)
        try edit(dinner.id, in: s) { $0.amountText = "60.00" }
        XCTAssertEqual(try s.liabilities.classification(transactionId: back.id)?.linkedTransactionId, dinner.id)
        try assertIntact(s)
    }

    func testAReimbursementCanNotGrowPastItsExpense() throws {
        let s = try makeStore()
        let dinner = try insert(record(10_000, at(7, 3), title: "Dinner"), into: s)
        let back = try insert(record(6_000, at(7, 9), .income, title: "Alex"), into: s)
        try s.liabilities.classify(TransactionClassificationRecord(transactionId: back.id, purpose: .reimbursement, linkedTransactionId: dinner.id,
                                                                   confirmedAt: now), now: now)
        XCTAssertThrowsError(try edit(back.id, in: s) { $0.amountText = "120.00" }) {
            XCTAssertEqual($0 as? ClassificationError, .reimbursementTooLarge)
        }
        XCTAssertEqual(try amount(back.id, in: s), 6_000)
        try assertIntact(s)
    }

    func testAnExpenseThatIsNoLongerAnExpenseReleasesItsReimbursements() throws {
        let s = try makeStore()
        let dinner = try insert(record(10_000, at(7, 3), title: "Dinner"), into: s)
        let back = try insert(record(6_000, at(7, 9), .income, title: "Alex"), into: s)
        try s.liabilities.classify(TransactionClassificationRecord(transactionId: back.id, purpose: .reimbursement, linkedTransactionId: dinner.id,
                                                                   confirmedAt: now), now: now)
        // Before: the reimbursement kept pointing at what was now income, as if it paid back income.
        try edit(dinner.id, in: s) { $0.type = .income; $0.categoryId = nil }
        let c = try XCTUnwrap(try s.liabilities.classification(transactionId: back.id))
        XCTAssertEqual(c.purpose, .reimbursement, "it stays a reimbursement")
        XCTAssertNil(c.linkedTransactionId, "clearly unlinked")
        try assertIntact(s)
    }

    // MARK: 4. One loan payment path: Bills, Loans and Quick Add

    func testPayingALoansBillRecordsALoanPaymentAndMovesBothOnce() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(next: at(7, 15)), balanceMinorUnits: 1_000_000, asOf: at(7, 1), now: now)
        let billId = try s.liabilities.enableReminder(loanId: loan.id, now: now)

        // Before: the bill made a plain expense, moved itself on and left the loan still due on July 15.
        let paid = try s.bills.markPaid(billId: billId, payment: .newTransaction(amountMinorUnits: 66_277, date: at(7, 15), paymentMethodId: s.bank.id),
                                        now: now)
        let payment = try XCTUnwrap(try s.liabilities.payment(transactionId: paid.id))
        XCTAssertEqual(payment.loanId, loan.id)
        XCTAssertEqual(try s.liabilities.classification(transactionId: paid.id)?.purpose, .loanPayment)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, at(8, 15))
        XCTAssertEqual(try s.bills.fetch(id: billId)?.nextDueDate.formatted(.dateTime.month().day()),
                       at(8, 15).formatted(.dateTime.month().day()))
        XCTAssertEqual(try s.transactions.fetch(id: paid.id)?.recurringBillId, billId)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 1, "one transaction, never two")
        try assertIntact(s)
    }

    func testPayingALoansBillWithARecordedExpenseLinksItToTheLoan() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(next: at(7, 15)), balanceMinorUnits: 1_000_000, asOf: at(7, 1), now: now)
        let billId = try s.liabilities.enableReminder(loanId: loan.id, now: now)
        let existing = try insert(record(66_277, at(7, 14), title: "Northwind"), into: s)
        try s.bills.markPaid(billId: billId, payment: .existingTransaction(id: existing.id), now: now)
        XCTAssertEqual(try s.liabilities.payment(transactionId: existing.id)?.loanId, loan.id)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, at(8, 15))
        XCTAssertEqual(try s.transactions.fetch(id: existing.id)?.recurringBillId, billId)
        XCTAssertEqual(try amount(existing.id, in: s), 66_277, "the linked expense is not rewritten")
        try assertIntact(s)
    }

    // MARK: 5. Duplicate payments and schedule advancement

    func testASecondSameDayPaymentIsRefusedOnEveryPathUntilConfirmed() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(next: at(7, 15)), balanceMinorUnits: 1_000_000, asOf: at(7, 1), now: now)
        let billId = try s.liabilities.enableReminder(loanId: loan.id, now: now)
        let draft = LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(7, 15))
        try s.liabilities.recordPayment(draft, now: now)

        // Before: the loan's screen, its bill and Quick Add each recorded the same payment again and moved the schedule twice.
        XCTAssertThrowsError(try s.liabilities.recordPayment(draft, now: now)) { XCTAssertEqual($0 as? LiabilityError, .possibleDuplicatePayment) }
        XCTAssertThrowsError(try s.bills.markPaid(billId: billId, payment: .newTransaction(amountMinorUnits: 66_277, date: at(7, 15, 18),
                                                                                           paymentMethodId: nil), now: now)) {
            XCTAssertEqual($0 as? LiabilityError, .possibleDuplicatePayment)
        }
        XCTAssertThrowsError(try s.liabilities.recordMovement(.loanPayment(draft), categoryKinds: s.kinds, now: now)) {
            XCTAssertEqual($0 as? LiabilityError, .possibleDuplicatePayment)
        }
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<LoanPayment>()), 1)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, at(8, 15), "moved once")

        // Confirmed by the person, a genuine second payment is recorded.
        var again = draft
        again.allowsSameDayDuplicate = true
        try s.liabilities.recordPayment(again, now: now)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<LoanPayment>()), 2)
        // A different amount on the same day is not a duplicate.
        try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 10_000, date: at(7, 15), kind: .extra), now: now)
        try assertIntact(s)
    }

    func testAnOlderPaymentEnteredLateNeverMovesTheSchedule() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(loanRecord(next: at(7, 15)), balanceMinorUnits: 1_000_000, asOf: at(5, 1), now: now)
        let billId = try s.liabilities.enableReminder(loanId: loan.id, now: now)
        let billDue = try XCTUnwrap(try s.bills.fetch(id: billId)?.nextDueDate)
        // May's payment, entered in July: it is history. Before, it pushed the July 15 payment that is still owed to August.
        let may = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(5, 15)), now: now)
        XCTAssertFalse(may.advancedSchedule)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, at(7, 15))
        XCTAssertEqual(try s.bills.fetch(id: billId)?.nextDueDate, billDue)
        // A payment in the period now due (from June 15) moves it on, even a few days early.
        let july = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(7, 12)), now: now)
        XCTAssertTrue(july.advancedSchedule)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, at(8, 15))
        // Undo puts both back exactly.
        try s.liabilities.undo(july)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, at(7, 15))
        XCTAssertEqual(try s.bills.fetch(id: billId)?.nextDueDate, billDue)
        try assertIntact(s)
    }

    // MARK: 3. Encrypted backup after every kind of change

    func testAnEncryptedBackupRestoresExactlyAfterEveryFinancialChange() throws {
        let s = try makeStore()
        var steps: [String] = []
        func check(_ step: String, file: StaticString = #filePath, line: UInt = #line) throws {
            steps.append(step)
            let password = "SYNTHETIC-PASS-1"
            let encrypted = try BackupCrypto.encrypt(try BackupService.encode(try s.backup.makePayload(now: now)), password: password,
                                                iterations: BackupCrypto.allowedIterations.lowerBound)
            let restored = try makeStore()
            _ = try restored.backup.restore(try BackupService.decode(try BackupCrypto.decrypt(encrypted, password: password)))
            XCTAssertEqual(try restored.liabilities.integrityIssues(), [], "after \(step)", file: file, line: line)
            let a = try BackupLiabilityData.make(from: s.context), b = try BackupLiabilityData.make(from: restored.context)
            XCTAssertEqual(Set(b.loans), Set(a.loans), "loans after \(step)", file: file, line: line)
            XCTAssertEqual(Set(b.payments), Set(a.payments), "payments after \(step)", file: file, line: line)
            XCTAssertEqual(Set(b.classifications), Set(a.classifications), "purposes after \(step)", file: file, line: line)
            XCTAssertEqual(Set(b.debts), Set(a.debts), "debts after \(step)", file: file, line: line)
            XCTAssertEqual(Set(b.debtEntries), Set(a.debtEntries), "debt entries after \(step)", file: file, line: line)
            XCTAssertEqual(try restored.transactions.allRecords().map(\.amountMinorUnits).sorted(),
                           try s.transactions.allRecords().map(\.amountMinorUnits).sorted(), "amounts after \(step)", file: file, line: line)
            for loan in try s.liabilities.ledger().loans {
                XCTAssertEqual(try restored.liabilities.ledger().balance(of: loan, asOf: now, calendar: calendar)?.principalMinorUnits,
                               try s.liabilities.ledger().balance(of: loan, asOf: now, calendar: calendar)?.principalMinorUnits,
                               "balance after \(step)", file: file, line: line)
            }
        }

        let loan = try s.liabilities.createLoan(loanRecord(next: at(7, 15)), balanceMinorUnits: 1_000_000, asOf: at(7, 1), now: now)
        try check("loan created")
        let billId = try s.liabilities.enableReminder(loanId: loan.id, now: now)
        let paid = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(7, 15),
                                                                    paymentMethodId: s.bank.id, allocation: example), now: now)
        try check("payment with breakdown")
        try edit(paid.transaction.id, in: s) { $0.amountText = "670.00" }
        try check("payment amount edited")
        let payment = try XCTUnwrap(try s.liabilities.payment(transactionId: paid.transaction.id))
        try s.liabilities.setAllocation(LoanAllocation(principalMinorUnits: 57_000, interestMinorUnits: 10_000), paymentId: payment.id, now: now)
        try check("breakdown added again")
        let byBill = try s.bills.markPaid(billId: billId, payment: .newTransaction(amountMinorUnits: 66_277, date: at(8, 14), paymentMethodId: nil),
                                          now: now)
        try check("bill paid")
        let movement = try s.liabilities.recordMovement(.loanPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 5_000, date: at(7, 18),
                                                                                    kind: .extra)), categoryKinds: s.kinds, now: now)
        try check("Quick Add payment")
        try s.liabilities.undoMovement(movement)
        try check("Quick Add payment undone")
        let sent = try insert(record(50_000, at(7, 2), title: "To Sam"), into: s)
        let debt = try s.liabilities.createDebt(PersonalDebtRecord(direction: .lent, counterparty: "Sam", originalMinorUnits: 50_000, currencyCode: "USD",
                                                                   date: at(7, 2), transactionId: sent.id, createdAt: now), now: now)
        let back = try insert(record(5_000, at(7, 8), .income, title: "Sam"), into: s)
        try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debt.id, kind: .repayment, amountMinorUnits: 5_000, date: at(7, 8),
                                                               transactionId: back.id, createdAt: now), now: now)
        try check("debt and repayment")
        try edit(back.id, in: s) { $0.amountText = "80.00" }
        try check("repayment edited")
        let dinner = try insert(record(10_000, at(7, 3), title: "Dinner"), into: s)
        let refund = try insert(record(6_000, at(7, 9), .income, title: "Alex"), into: s)
        try s.liabilities.classify(TransactionClassificationRecord(transactionId: refund.id, purpose: .reimbursement, linkedTransactionId: dinner.id,
                                                                   confirmedAt: now), now: now)
        try check("reimbursement linked")
        try edit(dinner.id, in: s) { $0.amountText = "90.00" }
        try check("expense edited")
        try s.transactions.delete(id: byBill.id)
        try check("bill payment deleted")
        try s.liabilities.undo(paid)
        try check("first payment undone")
        XCTAssertEqual(steps.count, 13)
    }
}
