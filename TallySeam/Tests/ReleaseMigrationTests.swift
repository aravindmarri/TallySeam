import SwiftData
import XCTest
@testable import TallySeam

/// The updates people on 2.0 and 2.1 take: stores written with schema 12.0.0 and 13.0.0 open in the current one with every
/// row, amount and link as it was. Also what happens to a store that can't be opened. Synthetic data only.
@MainActor
final class ReleaseMigrationTests: XCTestCase {
    private var folders: [URL] = []
    private let day = Date(timeIntervalSince1970: 1_780_000_000)

    override func tearDown() {
        for url in folders { try? FileManager.default.removeItem(at: url) }
        folders = []
        super.tearDown()
    }

    private func newStoreURL() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ReleaseStore-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        return folder.appending(path: "TallySeam.store")
    }

    private struct Written {
        var transactions: [TransactionRecord]
        var loan: LoanRecord
        var payment: LoanPaymentRecord
        var debt: PersonalDebtRecord
        var repayment: PersonalDebtEntryRecord
        var billId: UUID
    }

    /// Fills a store of an older version with what that version could hold: money, a bill, a loan with a payment and its
    /// breakdown, and a debt with a repayment.
    private func write(_ version: any VersionedSchema.Type, to url: URL, extra: (ModelContext) -> Void = { _ in }) throws -> Written {
        let schema = Schema(versionedSchema: version)
        let container = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
        let context = ModelContext(container)
        func money(_ amount: Int64, _ type: TransactionType, _ code: String = "USD", bill: UUID? = nil) -> TransactionRecord {
            TransactionRecord(transactionDate: day, createdAt: day, updatedAt: day, amountMinorUnits: amount, currencyCode: code, title: "Synthetic \(amount)",
                              transactionType: type, recurringBillId: bill)
        }
        let bill = RecurringBill(title: "Rent", expectedAmountMinorUnits: 150_000, currencyCode: "USD", recurrenceRule: .monthly, nextDueDate: day.addingTimeInterval(864_000))
        context.insert(bill)
        let records = [money(66_277, .expense), money(500_000, .income), money(150_000, .expense, bill: bill.id), money(1_234, .expense, "JPY"),
                       money(2_000, .income)]
        for r in records { context.insert(MoneyTransaction(record: r)) }
        let loan = LoanRecord(name: "Car", kind: .auto, currencyCode: "USD", interestType: .fixed, rateMilliPercent: 6_000, paymentMinorUnits: 66_277,
                              nextPaymentDate: day.addingTimeInterval(2_000_000), createdAt: day)
        let payment = LoanPaymentRecord(loanId: loan.id, transactionId: records[0].id, allocation: LoanAllocation(principalMinorUnits: 56_277, interestMinorUnits: 10_000), createdAt: day)
        context.insert(LoanAccount(record: loan))
        context.insert(LoanBalanceEvent(record: LoanBalanceEventRecord(loanId: loan.id, date: day.addingTimeInterval(-864_000), kind: .reportedBalance, amountMinorUnits: 1_000_000, createdAt: day)))
        context.insert(LoanPayment(record: payment))
        context.insert(TransactionClassification(record: TransactionClassificationRecord(transactionId: records[0].id, purpose: .loanPayment, loanId: loan.id, confirmedAt: day)))
        let debt = PersonalDebtRecord(direction: .lent, counterparty: "Sam", originalMinorUnits: 5_000, currencyCode: "USD", date: day, createdAt: day)
        let repayment = PersonalDebtEntryRecord(debtId: debt.id, kind: .repayment, amountMinorUnits: 2_000, date: day, transactionId: records[4].id, createdAt: day)
        context.insert(PersonalDebt(record: debt))
        context.insert(PersonalDebtEntry(record: repayment))
        context.insert(TransactionClassification(record: TransactionClassificationRecord(transactionId: records[4].id, purpose: .loanRepaymentReceived, personalDebtId: debt.id,
                                                                                         confirmedAt: day)))
        context.insert(AppSettings())
        extra(context)
        try context.save()
        return Written(transactions: records, loan: loan, payment: payment, debt: debt, repayment: repayment, billId: bill.id)
    }

    private func check(_ w: Written, at url: URL, line: UInt = #line) throws {
        let p = try PersistenceService(storeURL: url)
        let liabilities = LiabilityRepository(context: p.context)
        XCTAssertEqual(Set(try TransactionRepository(context: p.context).allRecords()), Set(w.transactions), "Every transaction is exactly as it was", line: line)
        let ledger = try liabilities.ledger()
        XCTAssertEqual(ledger.loans, [w.loan], line: line)
        XCTAssertEqual(ledger.payments.map(\.payment), [w.payment], line: line)
        XCTAssertEqual(ledger.debts, [w.debt], line: line)
        XCTAssertEqual(ledger.debtEntries, [w.repayment], line: line)
        XCTAssertEqual(ledger.balance(of: w.loan, asOf: day.addingTimeInterval(86_400), calendar: .current)?.principalMinorUnits, 943_723, line: line)
        XCTAssertTrue(try liabilities.integrityIssues().isEmpty, line: line)
        let bills = BillRepository(context: p.context)
        let bill = try XCTUnwrap(bills.fetch(id: w.billId), line: line)
        XCTAssertEqual(bill.expectedAmountMinorUnits, 150_000, line: line)
        XCTAssertTrue(bill.isActive, line: line)
        XCTAssertTrue(try bills.terms(billId: bill.id).isDefault, "No terms are made up for an old bill", line: line)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<BillTerms>()), 0, line: line)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<AppSettings>()), 1, line: line)
        // The new table works, and an old bill can be paid.
        let due = bill.nextDueDate
        try bills.markPaid(billId: bill.id, payment: .newTransaction(amountMinorUnits: 150_000, date: due, paymentMethodId: nil), now: due)
        XCTAssertGreaterThan(bill.nextDueDate, due, line: line)
    }

    func testAVersion12StoreOpensWithLoansAndDebts() throws {
        let url = try newStoreURL()
        try check(try write(TallySeamSchemaV12.self, to: url), at: url)
    }

    func testAVersion13StoreOpensWithLoansDebtsAndDrafts() throws {
        let url = try newStoreURL()
        let draftId = UUID()
        let written = try write(TallySeamSchemaV13.self, to: url) { context in
            context.insert(InboxDraft(record: InboxDraftRecord(id: draftId, createdAt: self.day, updatedAt: self.day, type: .expense, amountMinorUnits: 500, currencyCode: "USD",
                                                                title: "Coffee", merchant: "", notes: "", date: nil, categoryId: nil, paymentMethodId: nil,
                                                                isRefund: false, source: .quickCapture)))
        }
        try check(written, at: url)
        let p = try PersistenceService(storeURL: url)
        XCTAssertEqual(try p.context.fetch(FetchDescriptor<InboxDraft>()).map(\.id), [draftId])
    }

    /// Opening it twice changes nothing: the update runs once.
    func testReopeningAfterTheUpdateChangesNothing() throws {
        let url = try newStoreURL()
        let w = try write(TallySeamSchemaV13.self, to: url)
        for _ in 0..<2 {
            let p = try PersistenceService(storeURL: url)
            XCTAssertEqual(Set(try TransactionRepository(context: p.context).allRecords()), Set(w.transactions))
        }
    }

    /// A store that can't be read is reported, never replaced, emptied or deleted.
    func testADamagedStoreIsLeftExactlyAsItWas() throws {
        let url = try newStoreURL()
        let bytes = Data((0..<8_192).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try bytes.write(to: url)
        XCTAssertThrowsError(try PersistenceService(storeURL: url))
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }
}
