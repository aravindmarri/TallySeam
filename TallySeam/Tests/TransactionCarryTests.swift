import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// What a transaction was for survives every way of continuing or copying it (Full Editor, Repeat, Duplicate, Finish
/// Later), text typed for one type never lands on another, and the history names purposes. Real in-memory store,
/// synthetic data only. Each test names the defect it guards against.
@MainActor
final class TransactionCarryTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var now: Date { cal.date(from: DateComponents(year: 2027, month: 3, day: 15, hour: 12))! }
    private var roots: [URL] = []

    override func tearDown() {
        for url in roots { try? FileManager.default.removeItem(at: url) }
        roots = []
        super.tearDown()
    }

    private struct Store {
        var persistence: PersistenceService
        var repo: TransactionRepository
        var liabilities: LiabilityRepository
        var movements: MoneyMovementRepository
        var drafts: InboxDraftRepository
        var backup: BackupService
        var checking: UUID
        var kinds: [UUID: CategoryKind]
        @MainActor var context: ModelContext { persistence.context }
    }

    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let checking = PaymentMethod(name: "Synthetic Checking", type: .debitCard)
        p.context.insert(checking)
        try p.context.save()
        let folder = FileManager.default.temporaryDirectory.appending(path: "Carry-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(folder)
        return Store(persistence: p, repo: TransactionRepository(context: p.context), liabilities: LiabilityRepository(context: p.context, calendar: cal),
                     movements: MoneyMovementRepository(context: p.context), drafts: InboxDraftRepository(context: p.context),
                     backup: BackupService(context: p.context, storage: ReceiptStorageService(rootURL: folder)), checking: checking.id,
                     kinds: try ReferenceDataRepository(context: p.context).categoryKinds())
    }

    private func model(_ s: Store, route: QuickCaptureRoute = .new(.expense)) throws -> QuickCaptureModel {
        let m = QuickCaptureModel(route: route, currencyCode: "USD", saver: s.repo, drafts: s.drafts, movements: s.movements, calendar: cal, now: now)
        m.load(try QuickCaptureLoader.load(context: s.context, carryingFor: m.carryLookupIds), now: now)
        return m
    }

    private func type(_ m: QuickCaptureModel, _ keys: String) {
        for ch in keys { m.press(ch == "." ? .decimalPoint : .digit(ch.wholeNumberValue!)) }
    }

    private func saved(_ m: QuickCaptureModel, file: StaticString = #filePath, line: UInt = #line) throws -> TransactionRecord {
        guard case .saved(let r) = m.phase else {
            XCTFail("not saved: \(m.errorMessage ?? "") \(m.issues.map(\.message))", file: file, line: line)
            throw CancellationError()
        }
        return r
    }

    private func loan(_ s: Store) throws -> LoanRecord {
        try s.liabilities.createLoan(LoanRecord(name: "Auto Loan", kind: .auto, lender: "Synthetic Lender", currencyCode: "USD", interestType: .fixed,
                                                rateMilliPercent: 6_000, paymentMinorUnits: 65_000, createdAt: now),
                                     balanceMinorUnits: 1_500_000, asOf: cal.date(byAdding: .day, value: -10, to: now)!, now: now)
    }

    private let breakdown = LoanAllocation(principalMinorUnits: 55_000, interestMinorUnits: 10_000)

    // MARK: 6. Full Editor

    func testOpeningTheFullEditorKeepsTheLoanAndItsBreakdown() throws {
        let s = try makeStore()
        let l = try loan(s)
        let m = try model(s, route: .new(.transfer))
        type(m, "650")
        m.selectMethod(s.checking)
        m.chooseDestination(.loan(l.id))
        m.setBreakdownLater(false)
        m.allocationText = AllocationText(breakdown, currencyCode: "USD")
        // Before: only the plain transaction draft went to the editor; the loan and the breakdown were dropped.
        let carried = try XCTUnwrap(m.carriedPurpose)
        XCTAssertEqual(carried.purpose, .loanPayment)
        XCTAssertEqual(carried.loanId, l.id)
        XCTAssertEqual(carried.allocation, breakdown)

        // The editor saves it the way Quick Add would have: one payment of that loan, with its breakdown.
        let route = TransactionEditorRoute.continued(m.draftForSaving, carried)
        let draft = route.draft
        XCTAssertEqual(draft.type, .expense, "a loan payment is money paid out")
        let record = try draft.makeRecord(categoryKinds: s.kinds, now: now)
        let receipt = try s.movements.record(carried.plan(for: draft, record: record), categoryKinds: s.kinds, now: now)
        let payment = try XCTUnwrap(try s.liabilities.payment(transactionId: receipt.transaction.id))
        XCTAssertEqual(payment.loanId, l.id)
        XCTAssertEqual(payment.allocation, breakdown)
        XCTAssertEqual(try s.liabilities.integrityIssues(), [])
    }

    func testAChangedAmountInTheEditorLeavesOutABreakdownThatNoLongerAddsUp() throws {
        let s = try makeStore()
        let l = try loan(s)
        let carried = CarriedPurpose(purpose: .loanPayment, loanId: l.id, loanPaymentKind: .regular, allocation: breakdown)
        var draft = TransactionDraft(currencyCode: "USD", date: now)
        draft.amountText = "700.00"
        let record = try draft.makeRecord(categoryKinds: s.kinds, now: now)
        guard case .loanPayment(let d) = carried.plan(for: draft, record: record) else { return XCTFail("not a loan payment") }
        XCTAssertNil(d.allocation)
        XCTAssertEqual(d.amountMinorUnits, 70_000)
    }

    func testThePersonAndPurposeGoToTheEditorForMoneyLent() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "40")
        m.choosePurpose(.moneyLent)
        m.setPersonName("Sam")
        let carried = try XCTUnwrap(m.carriedPurpose)
        XCTAssertEqual(carried.purpose, .moneyLent)
        XCTAssertEqual(carried.counterparty, "Sam")
        let draft = m.draftForSaving
        let receipt = try s.movements.record(carried.plan(for: draft, record: try draft.makeRecord(categoryKinds: s.kinds, now: now)),
                                             categoryKinds: s.kinds, now: now)
        XCTAssertEqual(try s.liabilities.classification(transactionId: receipt.transaction.id)?.purpose, .moneyLent)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<PersonalDebt>()), 1)
    }

    // MARK: 7. Repeat, Duplicate and Finish Later

    func testRepeatKeepsTheLoanButAsksForTheBreakdownAgain() throws {
        let s = try makeStore()
        let l = try loan(s)
        let first = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: l.id, amountMinorUnits: 65_000,
                                                                     date: cal.date(byAdding: .month, value: -1, to: now)!,
                                                                     paymentMethodId: s.checking, allocation: breakdown), now: now)
        // Before: Repeat made a plain expense that was not a payment of the loan.
        let m = try model(s, route: .repeating(first.transaction))
        XCTAssertEqual(m.selectedLoan?.id, l.id)
        XCTAssertTrue(m.addsBreakdownLater, "interest differs every month: the old breakdown is not copied")
        m.save(now: now)
        let r = try saved(m)
        XCTAssertEqual(try s.liabilities.payment(transactionId: r.id)?.loanId, l.id)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<LoanPayment>()), 2)
        XCTAssertEqual(try s.liabilities.integrityIssues(), [])
    }

    func testRepeatKeepsAPurpose() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "120")
        m.choosePurpose(.reimbursableExpense)
        m.save(now: now)
        let first = try saved(m)
        let again = try model(s, route: .repeating(first))
        XCTAssertEqual(again.effectivePurpose, .reimbursableExpense)
        again.save(now: now)
        XCTAssertEqual(try s.liabilities.classification(transactionId: try saved(again).id)?.purpose, .reimbursableExpense)
    }

    func testDuplicateCopiesThePurposeButNeverTheLinkToOneExpense() throws {
        let s = try makeStore()
        let dinner = TransactionRecord(transactionDate: now, amountMinorUnits: 10_000, currencyCode: "USD", title: "Dinner", transactionType: .expense)
        let back = TransactionRecord(transactionDate: now, amountMinorUnits: 4_000, currencyCode: "USD", title: "Alex", transactionType: .income)
        s.context.insert(MoneyTransaction(record: dinner)); s.context.insert(MoneyTransaction(record: back))
        try s.context.save()
        let c = try s.liabilities.classify(TransactionClassificationRecord(transactionId: back.id, purpose: .reimbursement, counterparty: "Alex",
                                                                           linkedTransactionId: dinner.id, confirmedAt: now), now: now)
        let copy = try XCTUnwrap(CarriedPurpose.forCopy(of: c, payment: nil))
        XCTAssertEqual(copy.purpose, .reimbursement)
        XCTAssertEqual(copy.counterparty, "Alex")
        XCTAssertNil(copy.linkedTransactionId, "a copy never pays back the same expense twice")
        XCTAssertNil(CarriedPurpose.forCopy(of: TransactionClassificationRecord(transactionId: back.id, purpose: .income, confirmedAt: now), payment: nil))
    }

    func testFinishLaterKeepsThePurposeAndFinishingRecordsItOnce() throws {
        let s = try makeStore()
        let l = try loan(s)
        let m = try model(s, route: .new(.transfer))
        type(m, "650")
        m.selectMethod(s.checking)
        m.chooseDestination(.loan(l.id))
        // Before: Finish Later kept only the amount and text; the loan was gone when the draft was finished.
        m.saveToInbox(now: now)
        guard case .savedToInbox(let record) = m.phase else { return XCTFail("not saved to the inbox") }
        XCTAssertEqual(try s.drafts.carriedPurpose(draftId: record.id)?.loanId, l.id)

        let resume = try model(s, route: .draft(record))
        XCTAssertEqual(resume.selectedLoan?.id, l.id)
        resume.save(now: now)
        let r = try saved(resume)
        XCTAssertEqual(try s.liabilities.payment(transactionId: r.id)?.loanId, l.id)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<InboxDraft>()), 0, "finished in the same save, so never recorded twice")
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<InboxDraftPurpose>()), 0)

        // Undo puts the payment away and the draft back, still for the loan.
        resume.undo(isMatchedToStatement: { _ in false })
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<LoanPayment>()), 0)
        let back = try XCTUnwrap(try s.drafts.drafts().first)
        XCTAssertEqual(try s.drafts.carriedPurpose(draftId: back.id)?.loanId, l.id)
    }

    func testADraftsPurposeRoundTripsThroughABackup() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "25")
        m.choosePurpose(.reimbursableExpense)
        m.saveToInbox(now: now)
        let payload = try s.backup.makePayload(now: now)
        XCTAssertEqual(payload.drafts?.purposes?.count, 1)
        let target = try makeStore()
        _ = try target.backup.restore(try BackupService.decode(try BackupService.encode(payload)))
        let restored = try XCTUnwrap(try target.drafts.drafts().first)
        XCTAssertEqual(try target.drafts.carriedPurpose(draftId: restored.id)?.purpose, .reimbursableExpense)
        // Discarding the draft removes its purpose too.
        try target.drafts.discard(id: restored.id)
        XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<InboxDraftPurpose>()), 0)
    }

    func testABackupLeavesOutAPurposeWhoseDraftIsGone() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "25")
        m.choosePurpose(.reimbursableExpense)
        m.saveToInbox(now: now)
        // A purpose left behind by a draft removed some other way.
        try InboxDraftPurposes.set(CarriedPurpose(purpose: .giftGiven), draftId: UUID(), context: s.context, now: now)
        try s.context.save()
        let payload = try s.backup.makePayload(now: now)
        XCTAssertEqual(payload.drafts?.purposes?.count, 1)
        let target = try makeStore()
        XCTAssertNoThrow(try target.backup.restore(try BackupService.decode(try BackupService.encode(payload))))
        XCTAssertEqual(try target.drafts.drafts().count, 1)
    }

    func testADraftKeptForALoanKeepsItOnANewIPhone() throws {
        let s = try makeStore()
        let l = try loan(s)
        let m = try model(s, route: .new(.transfer))
        type(m, "650")
        m.selectMethod(s.checking)
        m.chooseDestination(.loan(l.id))
        m.saveToInbox(now: now)
        let payload = try s.backup.makePayload(now: now)
        // Before: drafts were restored before loans, so on an iPhone without the loan the draft lost it.
        let target = try makeStore()
        XCTAssertNil(try target.liabilities.loan(id: l.id))
        _ = try target.backup.restore(try BackupService.decode(try BackupService.encode(payload)))
        let restored = try XCTUnwrap(try target.drafts.drafts().first)
        XCTAssertEqual(try target.drafts.carriedPurpose(draftId: restored.id)?.loanId, l.id)
    }

    // MARK: 8. No carry-over between types

    func testAddAnotherStartsWithoutTheLastEntrysText() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "6.75")
        m.setMerchant("Corner Cafe")
        m.setNotes("Paid with the new card")
        m.setType(.income)
        m.setType(.expense)
        m.save(now: now)
        _ = try saved(m)
        m.addAnother()
        // Before: the text kept per type for the saved entry came back after a type switch on the new one.
        m.setType(.income)
        m.setType(.expense)
        XCTAssertEqual(m.draft.merchant, "")
        XCTAssertEqual(m.draft.notes, "")
    }

    func testTextTypedForOneTypeNeverLandsOnAnother() throws {
        let s = try makeStore()
        let m = try model(s)
        m.setMerchant("Corner Cafe")
        m.setDescription("Morning coffee")
        m.setNotes("Paid with the new card")
        m.choosePurpose(.reimbursableExpense)
        // Before: switching to Income kept "Corner Cafe" as the payer and the note, and the expense's purpose.
        m.setType(.income)
        XCTAssertEqual(m.draft.merchant, "")
        XCTAssertEqual(m.draft.title, "")
        XCTAssertEqual(m.draft.notes, "")
        XCTAssertNil(m.effectivePurpose)
        m.setMerchant("Synthetic Employer")
        // Switching back brings back what was typed for the expense, and keeps the income's text with the income.
        m.setType(.expense)
        XCTAssertEqual(m.draft.merchant, "Corner Cafe")
        XCTAssertEqual(m.draft.title, "Morning coffee")
        XCTAssertEqual(m.draft.notes, "Paid with the new card")
        m.setType(.income)
        XCTAssertEqual(m.draft.merchant, "Synthetic Employer")
    }

    // MARK: 9. Purposes in the history

    func testTheHistoryNamesThePurposeInsteadOfExpenseOrIncome() {
        XCTAssertEqual(TransactionRow.kindLine(category: nil, purpose: .loanPayment, type: .expense), TransactionPurpose.loanPayment.title)
        XCTAssertEqual(TransactionRow.kindLine(category: nil, purpose: .moneyLent, type: .expense), TransactionPurpose.moneyLent.title)
        XCTAssertEqual(TransactionRow.kindLine(category: "Dining", purpose: .reimbursableExpense, type: .expense),
                       "Dining · \(TransactionPurpose.reimbursableExpense.title)")
        XCTAssertEqual(TransactionRow.kindLine(category: "Dining", purpose: nil, type: .expense), "Dining")
        XCTAssertEqual(TransactionRow.kindLine(category: nil, purpose: .expense, type: .expense), TransactionType.expense.displayName)
        XCTAssertEqual(TransactionRow.kindLine(category: nil, purpose: nil, type: .income), TransactionType.income.displayName)
    }
}
