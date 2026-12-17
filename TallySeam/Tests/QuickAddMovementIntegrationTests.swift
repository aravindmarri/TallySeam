import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Quick Add 3.0 against a real in-memory store (schema 12.0.0): ordinary entries with blank optional fields, the
/// preferred currency, transfers between accounts, card repayments, loan payments with and without a breakdown,
/// investment contributions, withdrawals and trades, personal lending and borrowing, reimbursements, undo, atomic
/// failures, reports, backup and restore, and a large history. Synthetic data only.
@MainActor
final class QuickAddMovementIntegrationTests: XCTestCase {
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
        var investments: InvestmentRepository
        var backup: BackupService
        var checking: UUID, savings: UUID, card: UUID, brokerage: UUID, cash: UUID
        var groceries: UUID, salary: UUID
        @MainActor var context: ModelContext { persistence.context }
    }

    /// Keep the returned store for the whole test: a context traps once its container is released.
    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let checking = PaymentMethod(name: "Synthetic Checking", type: .debitCard)
        let savings = PaymentMethod(name: "Synthetic Savings", type: .bankTransfer)
        let card = PaymentMethod(name: "Synthetic Card", type: .creditCard)
        let brokerage = PaymentMethod(name: "Synthetic Brokerage", type: .investment)
        let cash = PaymentMethod(name: "Wallet", type: .cash)
        [checking, savings, card, brokerage, cash].forEach { p.context.insert($0) }
        try p.context.save()
        let cats = try p.context.fetch(FetchDescriptor<SpendingCategory>())
        func id(_ name: String) throws -> UUID { try XCTUnwrap(cats.first { $0.name == name }?.id) }
        let folder = FileManager.default.temporaryDirectory.appending(path: "QuickAdd3-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(folder)
        return Store(persistence: p, repo: TransactionRepository(context: p.context),
                     liabilities: LiabilityRepository(context: p.context, calendar: cal), movements: MoneyMovementRepository(context: p.context),
                     investments: InvestmentRepository(context: p.context),
                     backup: BackupService(context: p.context, storage: ReceiptStorageService(rootURL: folder)),
                     checking: checking.id, savings: savings.id, card: card.id, brokerage: brokerage.id, cash: cash.id,
                     groceries: try id("Groceries"), salary: try id("Salary"))
    }

    private func model(_ s: Store, route: QuickCaptureRoute = .new(.expense), currency: String = "USD",
                       movements: (any MoneyMovementSaving)? = nil) throws -> QuickCaptureModel {
        let m = QuickCaptureModel(route: route, currencyCode: currency, saver: s.repo, movements: movements ?? s.movements, calendar: cal, now: now)
        m.load(try QuickCaptureLoader.load(context: s.context), now: now)
        return m
    }

    private func type(_ m: QuickCaptureModel, _ keys: String) {
        for ch in keys { m.press(ch == "." ? .decimalPoint : .digit(ch.wholeNumberValue!)) }
    }

    private func all(_ s: Store) throws -> [TransactionRecord] { try s.repo.allRecords() }
    private func count<T: PersistentModel>(_ t: T.Type, _ s: Store) throws -> Int { try s.context.fetchCount(FetchDescriptor<T>()) }

    private func saved(_ m: QuickCaptureModel, file: StaticString = #filePath, line: UInt = #line) throws -> TransactionRecord {
        guard case .saved(let r) = m.phase else {
            XCTFail("not saved: \(m.errorMessage ?? "") \(m.issues.map(\.message))", file: file, line: line)
            throw CancellationError()
        }
        return r
    }

    private func loan(_ s: Store, _ name: String, kind: LoanKind, currency: String = "USD", balance: Int64 = 1_500_000) throws -> LoanRecord {
        try s.liabilities.createLoan(LoanRecord(name: name, kind: kind, lender: "Synthetic Lender", currencyCode: currency, interestType: .fixed,
                                                rateMilliPercent: 6_000, paymentMinorUnits: 65_000, createdAt: now),
                                     balanceMinorUnits: balance, asOf: cal.date(byAdding: .day, value: -10, to: now)!, now: now)
    }

    private func principal(_ l: LoanRecord, _ s: Store) throws -> Int64? {
        try s.liabilities.ledger().balance(of: l, asOf: now, calendar: cal)?.principalMinorUnits
    }

    private func spending(_ s: Store) throws -> (expense: Int64, income: Int64) {
        let ledger = try s.liabilities.ledger()
        let counted = LedgerReporting.reportingRecords(try all(s), ledger: ledger)
        let summary = FinanceCalculationService(calendar: cal).summary(of: counted, in: cal.monthRange(containing: now), currencyCode: "USD")
        return (summary.expenseMinorUnits, summary.incomeMinorUnits)
    }

    // MARK: - Ordinary entries and optional fields

    func testBlankMerchantDescriptionAndNotesSaveWithTheCategoryName() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "23.10")
        m.selectCategory(s.groceries)
        XCTAssertTrue(m.issues.isEmpty)
        XCTAssertTrue(m.canSave)
        m.save(now: now)
        let r = try saved(m)
        XCTAssertEqual(r.title, "Groceries")
        XCTAssertNil(r.merchant, "A merchant is never made up.")
        XCTAssertNil(r.notes)
    }

    func testNothingButAnAmountSaves() throws {
        let s = try makeStore()
        for type in [TransactionType.expense, .income] {
            let m = try model(s, route: .new(type))
            self.type(m, "7")
            m.save(now: now)
            XCTAssertEqual(try saved(m).title, type == .income ? "Income" : "Expense")
        }
    }

    /// The reported bug: with Merchant and Description left blank and no category, Open Full Editor carried an empty
    /// title and the editor's Save refused it ("Enter a title or merchant."). Every path now saves it.
    func testBlankDraftHandedToTheFullEditorSaves() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "9.99")
        let handed = m.draftForSaving
        XCTAssertEqual(handed.resolvedTitle, "", "Quick Add hands over what was typed, without inventing anything.")
        let r = try s.repo.save(handed, categoryKinds: m.categoryKinds, now: now)
        XCTAssertEqual(r.title, "Expense")
        XCTAssertNil(r.merchant)
        var withCategory = handed
        withCategory.categoryId = s.groceries
        XCTAssertEqual(try s.repo.save(withCategory, categoryKinds: m.categoryKinds, now: now).title, "Groceries")
    }

    func testMerchantDescriptionAndNoteStayInTheirOwnFields() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "42")
        m.setMerchant("Synthetic Market")
        m.setDescription("Weekly shop")
        m.setNotes("Bring bags")
        m.save(now: now)
        let r = try saved(m)
        XCTAssertEqual(r.merchant, "Synthetic Market")
        XCTAssertEqual(r.title, "Weekly shop")
        XCTAssertEqual(r.notes, "Bring bags")
    }

    // MARK: - Currency

    func testNewEntriesUseThePreferredCurrencyAndHistoryKeepsItsOwn() throws {
        let s = try makeStore()
        let eur = TransactionRecord(transactionDate: now, createdAt: now, updatedAt: now, amountMinorUnits: 1_250, currencyCode: "EUR",
                                    title: "Synthetic Bakery", transactionType: .expense)
        s.context.insert(MoneyTransaction(record: eur))
        try s.context.save()
        let m = try model(s, currency: "GBP")
        XCTAssertEqual(m.draft.currencyCode, "GBP", "A new entry inherits Settings' currency.")
        m.applyRepeat(eur, now: now)
        XCTAssertEqual(m.draft.currencyCode, "EUR", "A repeated transaction keeps its own currency.")
        XCTAssertEqual(m.entry.minorUnits, 1_250)
        // Changing the preferred currency later changes no stored record.
        let again = try model(s, currency: "JPY")
        XCTAssertEqual(again.draft.currencyCode, "JPY")
        XCTAssertEqual(try all(s).first { $0.id == eur.id }?.currencyCode, "EUR")
        XCTAssertEqual(try all(s).first { $0.id == eur.id }?.amountMinorUnits, 1_250)
    }

    func testALoanInAnotherCurrencyIsSaidAndNeverConverted() throws {
        let s = try makeStore()
        let euro = try loan(s, "Euro Loan", kind: .personal, currency: "EUR")
        let m = try model(s, route: .new(.transfer))
        type(m, "650")
        m.selectMethod(s.checking)
        m.chooseDestination(.loan(euro.id))
        XCTAssertEqual(m.draft.currencyCode, "EUR")
        XCTAssertTrue(m.entry.isEmpty, "The amount is cleared, never reinterpreted as euros.")
        XCTAssertNotNil(m.currencyNotice)
        m.chooseDestination(.account(s.savings))
        XCTAssertEqual(m.draft.currencyCode, "USD", "Choosing another destination puts the original currency back.")
    }

    // MARK: - Transfers

    func testBankToBankTransferIsNeitherSpendingNorIncome() throws {
        let s = try makeStore()
        let m = try model(s, route: .new(.transfer))
        type(m, "300")
        m.selectMethod(s.checking)
        m.chooseDestination(.account(s.savings))
        XCTAssertEqual(m.effectivePurpose, .internalTransfer)
        XCTAssertEqual(m.labels.source, "From")
        m.save(now: now)
        let r = try saved(m)
        XCTAssertEqual(r.transactionType, .transfer)
        XCTAssertEqual(r.transferDestinationPaymentMethodId, s.savings)
        XCTAssertEqual(r.title, "Transfer")
        XCTAssertEqual(try count(TransactionClassification.self, s), 0, "A plain transfer needs no extra row.")
        XCTAssertEqual(try spending(s).expense, 0)
        XCTAssertEqual(try spending(s).income, 0)
    }

    func testAnAccountCantTransferToItself() throws {
        let s = try makeStore()
        let m = try model(s, route: .new(.transfer))
        type(m, "10")
        m.selectMethod(s.checking)
        m.chooseDestination(.account(s.checking))
        XCTAssertNil(m.destination)
        XCTAssertFalse(m.canSave)
        XCTAssertEqual(m.issues.map(\.field), [.destination])
        m.chooseDestination(.account(s.savings))
        m.selectMethod(s.savings)
        XCTAssertNil(m.destination, "Choosing the destination as the source clears the destination.")
        XCTAssertFalse(m.destinationGroups.flatMap(\.options).map(\.destination).contains(.account(s.savings)))
    }

    func testCreditCardRepaymentIsOneTransferMarkedAsRepayment() throws {
        let s = try makeStore()
        let m = try model(s, route: .new(.transfer))
        type(m, "480")
        m.selectMethod(s.checking)
        XCTAssertTrue(m.impact.isEmpty, "No effect is described before the destination is chosen.")
        m.chooseDestination(.card(s.card))
        XCTAssertEqual(m.activity, .cardRepayment)
        XCTAssertEqual(m.impact.last?.detail, "Not counted as another purchase")
        m.save(now: now)
        let r = try saved(m)
        XCTAssertEqual(r.transactionType, .transfer)
        XCTAssertEqual(try s.liabilities.classification(transactionId: r.id)?.purpose, .creditCardRepayment)
        XCTAssertEqual(try all(s).count, 1)
        XCTAssertEqual(try spending(s).expense, 0)
    }

    func testExternalPaymentIsNeverAnInternalTransfer() throws {
        let s = try makeStore()
        let m = try model(s, route: .new(.transfer))
        type(m, "60")
        m.selectMethod(s.checking)
        m.chooseDestination(.external)
        m.choosePurpose(.giftGiven)
        m.setPersonName("Riley")
        m.save(now: now)
        let r = try saved(m)
        XCTAssertEqual(r.transactionType, .expense, "Money that left the person's accounts is recorded as money out.")
        XCTAssertNil(r.transferDestinationPaymentMethodId)
        XCTAssertEqual(r.title, "Gift to Riley")
        XCTAssertNil(r.merchant, "A person isn't saved as a merchant.")
        let c = try XCTUnwrap(s.liabilities.classification(transactionId: r.id))
        XCTAssertEqual(c.purpose, .giftGiven)
        XCTAssertEqual(c.counterparty, "Riley")
    }

    // MARK: - Loans

    func testStudentAndAutoLoanPaymentsWithoutBreakdownRecordCashOnly() throws {
        let s = try makeStore()
        for (name, kind) in [("Student Loan", LoanKind.student), ("Auto Loan", .auto)] {
            let l = try loan(s, name, kind: kind)
            let before = try principal(l, s)
            let m = try model(s, route: .new(.transfer))
            type(m, "650")
            m.selectMethod(s.checking)
            m.chooseDestination(.loan(l.id))
            XCTAssertEqual(m.labels.source, "Pay from")
            XCTAssertEqual(m.labels.destination, "Loan")
            XCTAssertTrue(m.addsBreakdownLater)
            XCTAssertNil(m.impact[1].amountMinorUnits, "No principal reduction is claimed.")
            m.save(now: now)
            let r = try saved(m)
            XCTAssertEqual(r.amountMinorUnits, 65_000)
            XCTAssertEqual(r.title, "\(name) payment")
            XCTAssertEqual(r.paymentMethodId, s.checking)
            let payment = try XCTUnwrap(s.liabilities.payment(transactionId: r.id))
            XCTAssertNil(payment.allocation, "Principal and interest are never invented.")
            XCTAssertEqual(try principal(l, s), before, "Unallocated cash never reduces confirmed principal.")
        }
        XCTAssertEqual(try all(s).count, 2, "One payment is one transaction; no extra transfer.")
        XCTAssertTrue(try s.liabilities.integrityIssues().isEmpty)
    }

    func testLoanPaymentWithPrincipalAndInterest() throws {
        let s = try makeStore()
        let l = try loan(s, "Auto Loan", kind: .auto)
        let m = try model(s, route: .new(.transfer))
        type(m, "650")
        m.selectMethod(s.checking)
        m.chooseDestination(.loan(l.id))
        m.setLoanPaymentKind(.extra)
        m.setBreakdownLater(false)
        m.allocationText.principal = "500"
        XCTAssertEqual(m.issues.map(\.field), [.breakdown], "Short of the payment: shown before Save.")
        XCTAssertFalse(m.canSave)
        m.allocationText.interest = "140"
        m.allocationText.fees = "10"
        XCTAssertTrue(m.canSave)
        XCTAssertEqual(m.impact.map(\.amountMinorUnits), [65_000, 50_000, 15_000])
        m.setDescription("March statement")
        m.setNotes("Synthetic note")
        m.save(now: now)
        let r = try saved(m)
        XCTAssertEqual(r.title, "March statement")
        XCTAssertEqual(r.notes, "Synthetic note")
        let payment = try XCTUnwrap(s.liabilities.payment(transactionId: r.id))
        XCTAssertEqual(payment.kind, .extra)
        XCTAssertEqual(payment.allocation, LoanAllocation(principalMinorUnits: 50_000, interestMinorUnits: 14_000, feesMinorUnits: 1_000))
        XCTAssertEqual(try principal(l, s), 1_450_000)
        XCTAssertEqual(try spending(s).expense, 15_000, "Only interest and fees are spending.")
    }

    func testLoanPaymentUndoAndDelete() throws {
        let s = try makeStore()
        let l = try loan(s, "Auto Loan", kind: .auto)
        let m = try model(s, route: .new(.transfer))
        type(m, "650")
        m.chooseDestination(.loan(l.id))
        m.save(now: now)
        _ = try saved(m)
        m.undo { _ in false }
        XCTAssertEqual(m.phase, .editing)
        XCTAssertEqual(try all(s).count, 0)
        XCTAssertEqual(try count(LoanPayment.self, s), 0)
        XCTAssertEqual(try count(TransactionClassification.self, s), 0)
        m.save(now: now)
        let r = try saved(m)
        try s.repo.delete(id: r.id)
        XCTAssertEqual(try count(LoanPayment.self, s), 0, "Deleting the transaction removes the payment with it.")
        XCTAssertTrue(try s.liabilities.integrityIssues().isEmpty)
    }

    // MARK: - Investments

    func testInvestmentContributionThenPurchaseCountsCashOnce() throws {
        let s = try makeStore()
        let m = try model(s, route: .new(.transfer))
        type(m, "100")
        m.selectMethod(s.checking)
        m.chooseDestination(.investmentAccount(s.brokerage))
        XCTAssertEqual(m.activity, .investmentContribution)
        XCTAssertEqual(m.labels.destination, "Investment account")
        m.save(now: now)
        let r = try saved(m)
        XCTAssertEqual(try s.liabilities.classification(transactionId: r.id)?.purpose, .investmentContribution)
        XCTAssertEqual(try count(Investment.self, s), 0, "Moving money to a brokerage never creates a holding.")
        // The purchase uses money already in the brokerage: holdings change, no second cash outflow.
        let trade = InvestmentTrade(side: .buy, ticker: "SYNTH", quantityMicros: 4_000_000, priceMinorUnits: 2_500, currencyCode: "USD")
        let holding = try XCTUnwrap(try s.investments.recordTrade(trade, holding: nil, name: "Synthetic Index", kind: .etf, now: now))
        XCTAssertEqual(holding.shareMicros, 4_000_000)
        XCTAssertEqual(holding.purchasePriceMinorUnits, 2_500)
        XCTAssertEqual(try all(s).count, 1, "Still one transaction for one cash movement.")
        XCTAssertEqual(try spending(s).expense, 0)
        XCTAssertEqual(try spending(s).income, 0)
        // Selling every share removes the holding; still no transaction.
        let sell = InvestmentTrade(side: .sell, ticker: "SYNTH", quantityMicros: 4_000_000, priceMinorUnits: 2_600, currencyCode: "USD")
        XCTAssertNil(try s.investments.recordTrade(sell, holding: holding, name: "", kind: .etf, now: now))
        XCTAssertEqual(try count(Investment.self, s), 0)
        XCTAssertEqual(try all(s).count, 1)
    }

    func testInvestmentWithdrawalIsNotIncome() throws {
        let s = try makeStore()
        let m = try model(s, route: .new(.transfer))
        type(m, "250")
        m.selectMethod(s.brokerage)
        m.chooseDestination(.account(s.checking))
        XCTAssertEqual(m.effectivePurpose, .investmentWithdrawal)
        m.save(now: now)
        let r = try saved(m)
        XCTAssertEqual(try s.liabilities.classification(transactionId: r.id)?.purpose, .investmentWithdrawal)
        XCTAssertEqual(try spending(s).income, 0)
    }

    func testDividendIsIncomeAndFeeIsSpending() throws {
        let s = try makeStore()
        let d = try model(s, route: .new(.income))
        type(d, "12.40")
        d.choosePurpose(.dividend)
        d.save(now: now)
        XCTAssertEqual(try s.liabilities.classification(transactionId: try saved(d).id)?.purpose, .dividend)
        XCTAssertEqual(try saved(d).title, "Dividend")
        let f = try model(s)
        type(f, "1.50")
        f.choosePurpose(.investmentFee)
        f.save(now: now)
        XCTAssertEqual(try s.liabilities.classification(transactionId: try saved(f).id)?.purpose, .investmentFee)
        XCTAssertEqual(try spending(s).income, 1_240)
        XCTAssertEqual(try spending(s).expense, 150)
    }

    // MARK: - People

    func testLendingThenRepaymentReceived() throws {
        let s = try makeStore()
        let lend = try model(s, route: .new(.transfer))
        type(lend, "200")
        lend.selectMethod(s.checking)
        lend.chooseDestination(.lendTo)
        XCTAssertEqual(lend.issues.map(\.field), [.person])
        lend.setPersonName("Alex")
        lend.save(now: now)
        let out = try saved(lend)
        XCTAssertEqual(out.transactionType, .expense)
        XCTAssertEqual(out.title, "Lent to Alex")
        let debts = try s.liabilities.ledger().debts
        XCTAssertEqual(debts.count, 1)
        XCTAssertEqual(debts[0].direction, .lent)
        XCTAssertEqual(debts[0].originalMinorUnits, 20_000)
        XCTAssertEqual(debts[0].transactionId, out.id)

        let back = try model(s, route: .new(.income))
        type(back, "50")
        back.choosePurpose(.loanRepaymentReceived)
        XCTAssertEqual(back.issues.map(\.field), [.debt])
        XCTAssertEqual(back.debtChoices.map(\.id), [debts[0].id])
        back.selectDebt(debts[0].id)
        XCTAssertEqual(back.impact.first?.amountMinorUnits, 15_000)
        back.save(now: now)
        let received = try saved(back)
        let ledger = try s.liabilities.ledger()
        XCTAssertEqual(PersonalDebtMath.balance(ledger.debts[0], entries: ledger.debtEntries).remainingMinorUnits, 15_000)
        XCTAssertEqual(try s.liabilities.classification(transactionId: received.id)?.purpose, .loanRepaymentReceived)
        XCTAssertEqual(try spending(s).expense, 0, "Lending is not spending.")
        XCTAssertEqual(try spending(s).income, 0, "A repayment is not income.")
        XCTAssertEqual(try s.liabilities.ledger().debts.count, 1, "No duplicate debt is created.")
        XCTAssertTrue(try s.liabilities.integrityIssues().isEmpty)
    }

    func testBorrowingThenRepayingFromTransfer() throws {
        let s = try makeStore()
        let borrow = try model(s, route: .new(.income))
        type(borrow, "300")
        borrow.choosePurpose(.moneyBorrowed)
        borrow.setPersonName("Sam")
        borrow.save(now: now)
        _ = try saved(borrow)
        let debt = try XCTUnwrap(s.liabilities.ledger().debts.first)
        XCTAssertEqual(debt.direction, .borrowed)

        let repay = try model(s, route: .new(.transfer))
        type(repay, "100")
        repay.selectMethod(s.checking)
        XCTAssertTrue(repay.destinationGroups.flatMap(\.options).map(\.destination).contains(.borrowedFrom(debt.id)))
        repay.chooseDestination(.borrowedFrom(debt.id))
        XCTAssertEqual(repay.activity, .personal(.borrowedMoneyRepaid))
        repay.save(now: now)
        let r = try saved(repay)
        XCTAssertEqual(r.transactionType, .expense)
        XCTAssertEqual(try s.liabilities.classification(transactionId: r.id)?.purpose, .borrowedMoneyRepaid)
        let ledger = try s.liabilities.ledger()
        XCTAssertEqual(PersonalDebtMath.balance(ledger.debts[0], entries: ledger.debtEntries).remainingMinorUnits, 20_000)
        XCTAssertEqual(try spending(s).expense, 0)
        XCTAssertEqual(try spending(s).income, 0)
    }

    func testUndoingANewLoanToAFriendRemovesTheDebtToo() throws {
        let s = try makeStore()
        let m = try model(s, route: .new(.transfer))
        type(m, "75")
        m.chooseDestination(.lendTo)
        m.setPersonName("Jordan")
        m.save(now: now)
        _ = try saved(m)
        XCTAssertEqual(try count(PersonalDebt.self, s), 1)
        m.undo { _ in false }
        XCTAssertEqual(try count(PersonalDebt.self, s), 0)
        XCTAssertEqual(try count(TransactionClassification.self, s), 0)
        XCTAssertEqual(try all(s).count, 0)
    }

    func testReimbursementLinksTheExpenseWithoutDuplicatingIt() throws {
        let s = try makeStore()
        let dinner = try s.repo.save({ () -> TransactionDraft in
            var d = TransactionDraft(currencyCode: "USD", date: now)
            d.amountText = "90"; d.title = "Team dinner"
            return d
        }(), categoryKinds: [:], now: now)
        let m = try model(s, route: .new(.income))
        type(m, "60")
        m.choosePurpose(.reimbursement)
        XCTAssertEqual(m.reimbursableExpenses.map(\.id), [dinner.id])
        m.selectLinkedExpense(dinner.id)
        m.setPersonName("Synthetic Employer")
        m.save(now: now)
        let r = try saved(m)
        let c = try XCTUnwrap(s.liabilities.classification(transactionId: r.id))
        XCTAssertEqual(c.purpose, .reimbursement)
        XCTAssertEqual(c.linkedTransactionId, dinner.id)
        XCTAssertEqual(try all(s).count, 2, "No expense is created for the reimbursement.")
        XCTAssertEqual(try spending(s).income, 0, "A reimbursement is not income.")
    }

    // MARK: - Atomic saves

    /// A purpose that the repository refuses leaves nothing behind: not the transaction, not the purpose.
    func testARefusedPurposeKeepsNothing() throws {
        let s = try makeStore()
        let draft: TransactionDraft = {
            var d = TransactionDraft(currencyCode: "USD", date: now)
            d.type = .income; d.amountText = "10"
            return d
        }()
        let wrongWay = TransactionClassificationRecord(transactionId: UUID(), purpose: .giftGiven, confirmedAt: now)
        XCTAssertThrowsError(try s.movements.record(.entry(draft, purpose: wrongWay, fallbackTitle: nil), categoryKinds: [:], now: now))
        XCTAssertEqual(try all(s).count, 0)
        XCTAssertEqual(try count(TransactionClassification.self, s), 0)
        // A repayment larger than what is owed is refused as a whole too.
        let debt = try s.liabilities.createDebt(PersonalDebtRecord(direction: .lent, counterparty: "Alex", originalMinorUnits: 1_000,
                                                                   currencyCode: "USD", date: now, createdAt: now), now: now)
        var big = draft
        big.amountText = "50"
        XCTAssertThrowsError(try s.movements.record(.debtEntry(big, debtId: debt.id, kind: .repayment, fallbackTitle: nil), categoryKinds: [:], now: now))
        XCTAssertEqual(try all(s).count, 0)
        XCTAssertEqual(try count(PersonalDebtEntry.self, s), 0)
    }

    func testFailedSaveKeepsTheFormAndShowsTheReason() throws {
        @MainActor final class Refusing: MoneyMovementSaving {
            func record(_ plan: MovementPlan, categoryKinds: [UUID: CategoryKind], now: Date) throws -> MovementReceipt {
                throw LiabilityError.loanClosed
            }
            func undo(_ receipt: MovementReceipt) throws {}
            func undo(_ receipt: MovementReceipt, restoringDraft draft: InboxDraftRecord, carrying carried: CarriedPurpose?) throws {}
        }
        let s = try makeStore()
        let l = try loan(s, "Auto Loan", kind: .auto)
        let refusing = Refusing()
        let m = try model(s, route: .new(.transfer), movements: refusing)
        type(m, "650")
        m.chooseDestination(.loan(l.id))
        m.save(now: now)
        XCTAssertEqual(m.phase, .editing)
        XCTAssertNotNil(m.errorMessage)
        XCTAssertEqual(m.entry.minorUnits, 65_000, "The form stays as it was.")
        XCTAssertEqual(try all(s).count, 0)
    }

    func testUndoIsRefusedOnceMatchedToAStatement() throws {
        let s = try makeStore()
        let m = try model(s, route: .new(.transfer))
        type(m, "480")
        m.chooseDestination(.card(s.card))
        m.save(now: now)
        _ = try saved(m)
        m.undo { _ in true }
        XCTAssertNotNil(m.errorMessage)
        XCTAssertEqual(try all(s).count, 1)
    }

    // MARK: - Finishing inbox drafts

    func testFinishingAnInboxDraftOffersPurposesAndAPlainOneFinishesAsBefore() throws {
        let s = try makeStore()
        let inbox = InboxDraftRepository(context: s.context)
        var d = QuickCaptureDrafts.new(currencyCode: "USD", now: now)
        d.amountText = "15"
        let saved = try inbox.saveDraft(d, replacing: nil, now: now)
        let m = QuickCaptureModel(route: .draft(saved), currencyCode: "USD", saver: s.repo, drafts: inbox, movements: s.movements,
                                  calendar: cal, now: now)
        m.load(try QuickCaptureLoader.load(context: s.context), now: now)
        // Before: finishing a draft offered only transfers between own accounts, so a loan payment or purpose kept
        // with Finish Later was lost. Now the same choices as a new entry are offered.
        XCTAssertTrue(m.allowsAdvanced)
        XCTAssertFalse(m.purposeChoices.isEmpty)
        m.save(now: now)
        let r = try self.saved(m)
        XCTAssertEqual(r.title, "Expense")
        XCTAssertEqual(try inbox.drafts().count, 0)
        XCTAssertNotNil(inbox.finishedDrafts[saved.id], "Catch-Up still counts it as finished")
        XCTAssertNil(try LiabilityRepository(context: s.context).classification(transactionId: r.id))
    }

    func testFinishingAnInboxDraftWithAPurposeRecordsItOnceAndUndoPutsItBack() throws {
        let s = try makeStore()
        let inbox = InboxDraftRepository(context: s.context)
        var d = QuickCaptureDrafts.new(currencyCode: "USD", now: now)
        d.amountText = "15"
        let saved = try inbox.saveDraft(d, replacing: nil, now: now)
        let m = QuickCaptureModel(route: .draft(saved), currencyCode: "USD", saver: s.repo, drafts: inbox, movements: s.movements,
                                  calendar: cal, now: now)
        m.load(try QuickCaptureLoader.load(context: s.context), now: now)
        m.choosePurpose(.reimbursableExpense)
        m.save(now: now)
        let r = try self.saved(m)
        XCTAssertEqual(try LiabilityRepository(context: s.context).classification(transactionId: r.id)?.purpose, .reimbursableExpense)
        XCTAssertEqual(try inbox.drafts().count, 0)
        XCTAssertEqual(try all(s).count, 1)
        XCTAssertNotNil(inbox.finishedDrafts[saved.id])

        m.undo { _ in false }
        XCTAssertEqual(try all(s).count, 0)
        XCTAssertNil(inbox.finishedDrafts[saved.id], "an undone finish is not counted")
        let back = try XCTUnwrap(try inbox.drafts().first)
        XCTAssertEqual(back.id, saved.id, "the same draft comes back, not a copy")
        XCTAssertEqual(try inbox.carriedPurpose(draftId: back.id)?.purpose, .reimbursableExpense)
    }

    func testUndoOfAFinishedDraftIsOneSave() throws {
        let s = try makeStore()
        let inbox = InboxDraftRepository(context: s.context)
        var d = QuickCaptureDrafts.new(currencyCode: "USD", now: now)
        d.amountText = "15"
        let saved = try inbox.saveDraft(d, replacing: nil, now: now)
        var entry = d
        entry.amountText = "15"
        let plan = MovementPlan.entry(entry, purpose: TransactionClassificationRecord(transactionId: UUID(), purpose: .reimbursableExpense,
                                                                                    confirmedAt: now), fallbackTitle: nil)
        let receipt = try s.movements.record(plan, finishingDraft: saved.id, categoryKinds: [:], now: now)
        XCTAssertEqual(try inbox.drafts().count, 0)
        // A receipt for a transaction that is already gone: nothing is put back, the draft stays away and nothing is half-done.
        var gone = receipt
        gone.transaction.id = UUID()
        XCTAssertThrowsError(try s.movements.undo(gone, restoringDraft: saved, carrying: nil))
        XCTAssertEqual(try inbox.drafts().count, 0)
        XCTAssertEqual(try all(s).count, 1)
        // The real undo removes the transaction and brings the same draft back with its purpose.
        try s.movements.undo(receipt, restoringDraft: saved, carrying: CarriedPurpose(purpose: .reimbursableExpense))
        XCTAssertEqual(try all(s).count, 0)
        XCTAssertEqual(try inbox.drafts().map(\.id), [saved.id])
        XCTAssertEqual(try inbox.carriedPurpose(draftId: saved.id)?.purpose, .reimbursableExpense)
    }

    func testACapturedPaymentIsNeverFinishedThroughAMovement() throws {
        let s = try makeStore()
        let inbox = InboxDraftRepository(context: s.context)
        var d = QuickCaptureDrafts.new(currencyCode: "USD", now: now)
        d.amountText = "15"
        let saved = try inbox.saveDraft(d, replacing: nil, source: .shortcutsPayment, now: now)
        var entry = d
        entry.amountText = "15"
        let plan = MovementPlan.entry(entry, purpose: TransactionClassificationRecord(transactionId: UUID(), purpose: .reimbursableExpense,
                                                                                    confirmedAt: now), fallbackTitle: nil)
        XCTAssertThrowsError(try s.movements.record(plan, finishingDraft: saved.id, categoryKinds: [:], now: now)) {
            XCTAssertEqual($0 as? InboxDraftError, .paymentNotConfirmed)
        }
        XCTAssertEqual(try inbox.drafts().count, 1)
        XCTAssertEqual(try all(s).count, 0)
    }

    // MARK: - Backup and restore

    func testMovementsRoundTripThroughABackup() throws {
        let source = try makeStore()
        let l = try loan(source, "Auto Loan", kind: .auto)
        let pay = try model(source, route: .new(.transfer))
        type(pay, "650")
        pay.chooseDestination(.loan(l.id))
        pay.save(now: now)
        let lend = try model(source, route: .new(.transfer))
        type(lend, "40")
        lend.chooseDestination(.lendTo)
        lend.setPersonName("Alex")
        lend.save(now: now)
        let card = try model(source, route: .new(.transfer))
        type(card, "80")
        card.chooseDestination(.card(source.card))
        card.save(now: now)
        let data = try BackupService.encode(try source.backup.makePayload(now: now))
        let target = try makeStore()
        let summary = try target.backup.restore(try BackupService.decode(data))
        XCTAssertEqual(summary.loanPaymentsAdded, 1)
        XCTAssertEqual(summary.personalDebtsAdded, 1)
        XCTAssertEqual(summary.purposesAdded, 3)
        XCTAssertTrue(try target.liabilities.integrityIssues().isEmpty)
        XCTAssertEqual(try spending(target).expense, try spending(source).expense)
    }

    // MARK: - Large histories

    func testLargeHistoryStaysQuick() throws {
        let s = try makeStore()
        for i in 0..<5_000 {
            let date = cal.date(byAdding: .hour, value: -i, to: now)!
            s.context.insert(MoneyTransaction(record: TransactionRecord(transactionDate: date, createdAt: date, updatedAt: date,
                                                                        amountMinorUnits: Int64(100 + i % 900), title: "Synthetic \(i % 40)",
                                                                        transactionType: .expense, categoryId: s.groceries,
                                                                        paymentMethodId: s.checking)))
        }
        try s.context.save()
        for i in 0..<30 { _ = try loan(s, "Loan \(i)", kind: .personal) }
        let start = Date()
        let m = try model(s, route: .new(.transfer))
        _ = m.destinationGroups
        _ = m.issues
        _ = m.impact
        let elapsed = Date().timeIntervalSince(start)
        print("QuickAdd3 open with 5k history + 30 loans: \(Int(elapsed * 1000)) ms")
        XCTAssertLessThan(elapsed, 5, "Opening Quick Add with a large history stays quick on a CI simulator.")
        XCTAssertEqual(m.destinationGroups.first { $0.group == .loansAndDebts }?.options.count, 30)
    }
}
