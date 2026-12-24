import SwiftData
import XCTest
@testable import TallySeam

/// Quick Add and the full editor as one entry (2.2): what an expense is for, bills and subscriptions while recording,
/// moving between the two forms without losing anything, and the full editor's saves. Synthetic data only.
@MainActor
final class QuickAddObligationTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 12))! }

    @MainActor
    private struct Store {
        let persistence: PersistenceService
        let transactions: TransactionRepository
        let obligations: ObligationRepository
        let liabilities: LiabilityRepository
        let drafts: InboxDraftRepository
        let movements: MoneyMovementRepository
        let checking: UUID, card: UUID
        let kinds: [UUID: CategoryKind]
        var context: ModelContext { persistence.context }
        var composer: TransactionComposer { TransactionComposer(transactions: transactions, movements: movements, obligations: obligations, drafts: drafts) }

        func bills() throws -> [RecurringBill] { try context.fetch(FetchDescriptor<RecurringBill>()) }
        func category(_ name: String) throws -> UUID {
            try XCTUnwrap(context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.name == name }).id
        }
    }

    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let checking = PaymentMethod(name: "Synthetic Checking", type: .debitCard), card = PaymentMethod(name: "Synthetic Card", type: .creditCard)
        [checking, card].forEach { p.context.insert($0) }
        try p.context.save()
        let categories = try p.context.fetch(FetchDescriptor<SpendingCategory>())
        return Store(persistence: p, transactions: TransactionRepository(context: p.context),
                     obligations: ObligationRepository(context: p.context, calendar: calendar),
                     liabilities: LiabilityRepository(context: p.context, calendar: calendar), drafts: InboxDraftRepository(context: p.context),
                     movements: MoneyMovementRepository(context: p.context), checking: checking.id, card: card.id,
                     kinds: Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.kind) }))
    }

    private func model(_ s: Store, _ route: QuickCaptureRoute = .new(.expense)) throws -> QuickCaptureModel {
        let m = QuickCaptureModel(route: route, currencyCode: "USD", saver: s.transactions, drafts: s.drafts, movements: s.movements,
                                  obligations: s.obligations, calendar: calendar, now: now)
        m.load(try QuickCaptureLoader.load(context: s.context, carryingFor: m.carryLookupIds), now: now)
        return m
    }

    private func amount(_ m: QuickCaptureModel, _ text: String) { XCTAssertTrue(m.setAmountInput(text, decimalSeparator: ".")) }

    private func bill(_ s: Store, _ name: String, _ amount: String, kind: ObligationKind = .bill, dueInDays: Int = 3) throws -> UUID {
        var d = TransactionDraft(currencyCode: "USD", date: now)
        d.amountText = amount
        d.merchant = name
        var setup = ObligationSetup(kind: kind, isPaid: false)
        setup.dueDate = calendar.date(byAdding: .day, value: dueInDays, to: now)
        return try s.obligations.record(TransactionComposition(draft: d, obligation: .create(setup)), categoryKinds: s.kinds, now: now).billId
    }

    // MARK: Quick Add

    func testAnOrdinaryExpenseIsUnchanged() throws {
        let s = try makeStore(), m = try model(s)
        XCTAssertEqual(m.expenseKind, .regular)
        XCTAssertEqual(m.composition.saveTitle, "Save Expense")
        amount(m, "6.75")
        m.save(now: now)
        guard case .saved(let r) = m.phase else { return XCTFail(m.errorMessage ?? "not saved") }
        XCTAssertNil(r.recurringBillId)
        XCTAssertTrue(try s.bills().isEmpty)
    }

    func testAPaidSubscriptionFromQuickAddAndUndo() throws {
        let s = try makeStore(), m = try model(s)
        amount(m, "17.99")
        m.setMerchant("Netflix")
        XCTAssertEqual(m.obligationSuggestion, .setUp(.subscription))
        XCTAssertEqual(m.obligation, .none, "a suggestion changes nothing by itself")
        m.acceptSuggestion()
        XCTAssertEqual(m.expenseKind, .subscription)
        XCTAssertEqual(m.draft.categoryId, try s.category("Subscriptions"))
        XCTAssertEqual(m.subscriptionTypes.first { $0.id == m.obligation.setup?.typeId }?.name, "Streaming")
        XCTAssertEqual(m.composition.saveTitle, "Save Subscription & Payment")
        m.save(now: now)
        guard case .saved(let r) = m.phase else { return XCTFail(m.errorMessage ?? "not saved") }
        XCTAssertEqual(try s.transactions.allRecords(), [r])
        XCTAssertEqual(try s.bills().map(\.id), [r.recurringBillId])
        // A second tap does nothing.
        m.save(now: now)
        XCTAssertEqual(try s.transactions.allRecords().count, 1)

        m.undo { _ in false }
        XCTAssertTrue(m.isEditing)
        XCTAssertTrue(try s.transactions.allRecords().isEmpty)
        XCTAssertTrue(try s.bills().isEmpty)
        XCTAssertEqual(m.expenseKind, .subscription, "the form comes back as it was")
        XCTAssertEqual(m.entry.minorUnits, 1_799)
    }

    /// Repeating a euro expense after looking at a euro bill put Quick Add back to dollars and dropped the amount.
    func testRepeatingAfterABillInAnotherCurrencyKeepsTheRepeatedOne() throws {
        let s = try makeStore()
        var d = TransactionDraft(currencyCode: "EUR", date: now)
        d.amountText = "40"
        d.merchant = "Synthetic Rent"
        let rent = try s.obligations.record(TransactionComposition(draft: d, obligation: .create(ObligationSetup(kind: .bill, isPaid: false))),
                                            categoryKinds: s.kinds, now: now).billId
        let bakery = TransactionRecord(transactionDate: now, createdAt: now, updatedAt: now, amountMinorUnits: 1_250, currencyCode: "EUR",
                                       title: "Synthetic Bakery", transactionType: .expense)
        for favorite in [false, true] {
            let m = try model(s)
            m.payObligation(rent)
            XCTAssertEqual(m.draft.currencyCode, "EUR")
            XCTAssertNotNil(m.currencyNotice)
            if favorite {
                m.applyFavorite(QuickCaptureFavorite(id: "bakery", type: .expense, title: "Synthetic Bakery", merchant: nil, categoryId: nil, paymentMethodId: nil,
                                                     currencyCode: "USD", lastAmountMinorUnits: 1_250, count: 3, lastDate: now, looksMonthly: false), now: now)
                XCTAssertEqual(m.draft.currencyCode, "USD")
            } else {
                m.applyRepeat(bakery, now: now)
                XCTAssertEqual(m.draft.currencyCode, "EUR")
                XCTAssertEqual(m.entry.minorUnits, 1_250)
            }
            XCTAssertNil(m.currencyNotice, "nothing is said about the bill that was left")
            XCTAssertEqual(m.obligation, .none)
        }
    }

    func testASchedulingEntryRecordsNoTransaction() throws {
        let s = try makeStore(), m = try model(s, .newObligation(.bill))
        XCTAssertEqual(m.composition.saveTitle, "Schedule Bill")
        XCTAssertFalse(m.canSave)
        XCTAssertEqual(m.obligationIssues.first, .missingName(.bill), "a name is never made up from the category")
        m.setMerchant("Electricity")
        m.updateSetup { $0.amountVaries = true }
        XCTAssertTrue(m.canSave, "an amount that changes isn't asked for")
        m.save(now: now)
        XCTAssertEqual(m.phase, .scheduled(title: "Electricity", kind: .bill))
        XCTAssertTrue(try s.transactions.allRecords().isEmpty)
        XCTAssertEqual(try s.bills().map(\.title), ["Electricity"])
        m.undo { _ in false }
        XCTAssertTrue(try s.bills().isEmpty)
        XCTAssertTrue(m.isEditing)
    }

    func testPayingAnExistingBillFillsOnlyWhatIsBlank() throws {
        let s = try makeStore()
        let id = try bill(s, "Electricity", "120")
        let m = try model(s, .payObligation(id))
        XCTAssertEqual(m.entry.minorUnits, 12_000)
        XCTAssertEqual(m.draft.merchant, "Electricity")
        amount(m, "131.40")
        m.payObligation(id)
        XCTAssertEqual(m.entry.minorUnits, 13_140, "what was typed stays")
        XCTAssertEqual(m.composition.saveTitle, "Record Payment")
        let due = try XCTUnwrap(try s.bills().first).nextDueDate
        m.save(now: now)
        guard case .saved = m.phase else { return XCTFail(m.errorMessage ?? "not saved") }
        XCTAssertGreaterThan(try XCTUnwrap(try s.bills().first).nextDueDate, due)
        XCTAssertEqual(try s.transactions.allRecords().map(\.amountMinorUnits), [13_140])
    }

    func testANameAlreadyInUseIsAskedAboutAndCanBecomeItsPayment() throws {
        let s = try makeStore()
        let id = try bill(s, "Rent", "900"), m = try model(s)
        amount(m, "900")
        m.setMerchant("Rent")
        if case .payExisting(let o)? = m.obligationSuggestion { XCTAssertEqual(o.id, id) } else { XCTFail("the saved bill is offered") }
        m.chooseKind(.bill)
        m.save(now: now)
        XCTAssertTrue(m.isEditing)
        guard let asked = m.pendingDuplicate, case .nameAlreadyUsed(let existing, _, _) = asked else { return XCTFail("not asked") }
        XCTAssertEqual(existing, id)
        XCTAssertTrue(try s.transactions.allRecords().isEmpty)
        m.payInstead(asked)
        m.save(now: now)
        XCTAssertEqual(try s.bills().count, 1)
        XCTAssertEqual(try s.transactions.allRecords().map(\.recurringBillId), [id])
    }

    func testKindsChangeOnlyWhatTheyMust() throws {
        let s = try makeStore(), m = try model(s)
        amount(m, "50")
        m.setMerchant("Synthetic Shop")
        m.setNotes("Note")
        m.chooseKind(.subscription)
        m.updateSetup { $0.rule = .yearly }
        m.chooseKind(.bill)
        XCTAssertEqual(m.obligation.setup?.rule, .yearly)
        XCTAssertNil(m.draft.categoryId, "in the Subscriptions category a bill would be a subscription")
        m.chooseKind(.cardPayment)
        XCTAssertEqual(m.draft.type, .transfer)
        XCTAssertEqual(m.destination, .card(s.card), "the only card is already chosen")
        XCTAssertEqual(m.draft.notes, "Note")
        XCTAssertEqual(m.obligation, .none)
        XCTAssertEqual(m.expenseKind, .cardPayment)
        m.chooseKind(.moneyLent)
        XCTAssertEqual(m.draft.type, .expense)
        XCTAssertEqual(m.effectivePurpose, .moneyLent)
        m.chooseKind(.regular)
        XCTAssertNil(m.chosenPurpose)
        XCTAssertEqual(m.draft.merchant, "Synthetic Shop")
        XCTAssertEqual(m.entry.minorUnits, 5_000)
    }

    func testACardPaymentIsNotSpending() throws {
        let s = try makeStore(), m = try model(s)
        amount(m, "500")
        m.chooseKind(.cardPayment)
        m.selectMethod(s.checking)
        m.save(now: now)
        guard case .saved(let r) = m.phase else { return XCTFail(m.errorMessage ?? "\(m.issues)") }
        XCTAssertEqual(r.transactionType, .transfer)
        let month = calendar.monthRange(containing: now)
        XCTAssertEqual(FinanceCalculationService(calendar: calendar).summary(of: [r], in: month, currencyCode: "USD").expenseMinorUnits, 0)
    }

    func testFinishLaterKeepsTheBill() throws {
        let s = try makeStore(), m = try model(s)
        amount(m, "17.99")
        m.setMerchant("Netflix")
        m.chooseKind(.subscription)
        m.updateSetup { $0.rule = .yearly }
        m.saveToInbox(now: now)
        guard case .savedToInbox(let d) = m.phase else { return XCTFail(m.errorMessage ?? "not kept") }
        XCTAssertTrue(try s.bills().isEmpty)
        let again = try model(s, .draft(d))
        XCTAssertEqual(again.obligation, m.obligation)
        again.save(now: now)
        guard case .saved = again.phase else { return XCTFail(again.errorMessage ?? "not saved") }
        XCTAssertEqual(try s.drafts.count(), 0)
        XCTAssertEqual(try s.bills().map(\.recurrenceRule), [.yearly])
        again.undo { _ in false }
        XCTAssertEqual(try s.drafts.drafts().map(\.id), [d.id])
        XCTAssertEqual(try s.drafts.carriedPurpose(draftId: d.id)?.obligation, m.obligation)
    }

    // MARK: Quick Add to the full editor and back

    func testEverythingSurvivesTheFullEditorAndBack() throws {
        let s = try makeStore(), m = try model(s)
        amount(m, "17.99")
        m.setMerchant("Netflix")
        m.setNotes("Family plan")
        m.selectMethod(s.card)
        m.chooseKind(.subscription)
        m.updateSetup { $0.remindersOn = false; $0.paysAutomatically = true }
        var c = m.composition
        XCTAssertEqual(TransactionEditorRoute.composed(c).draft, c.draft)
        // Typed in the full editor, including a detail Quick Add doesn't show.
        c.draft.title = "Movies"
        c.draft.countedMonthOffset = 1
        c.draft.amountText = "18.99"
        m.adopt(c)
        XCTAssertEqual(m.entry.minorUnits, 1_899)
        XCTAssertEqual(m.draft.title, "Movies")
        XCTAssertEqual(m.draft.notes, "Family plan")
        XCTAssertEqual(m.draft.paymentMethodId, s.card)
        XCTAssertEqual(m.obligation, c.obligation)
        XCTAssertEqual(m.composition, c, "nothing was lost, and it is still the same entry")
    }

    func testMoneyLentAndALoanPaymentSurviveTheRoundTrip() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(LoanRecord(name: "Auto Loan", kind: .auto, lender: "Synthetic Lender", currencyCode: "USD",
                                                           interestType: .fixed, rateMilliPercent: 6_000, paymentMinorUnits: 65_000, createdAt: now),
                                                balanceMinorUnits: 1_500_000, asOf: calendar.date(byAdding: .day, value: -10, to: now)!, now: now)
        let m = try model(s)
        amount(m, "650")
        m.chooseKind(.loanPayment)
        XCTAssertEqual(m.destination, .loan(loan.id))
        let c = m.composition
        XCTAssertEqual(c.draft.type, .expense, "a loan payment is money paid out")
        XCTAssertEqual(c.carried?.loanId, loan.id)
        m.adopt(c)
        XCTAssertEqual(m.destination, .loan(loan.id))
        XCTAssertEqual(m.entry.minorUnits, 65_000)
        XCTAssertEqual(m.composition, c)

        let lent = try model(s)
        amount(lent, "40")
        lent.chooseKind(.moneyLent)
        lent.setPersonName("Sam")
        let kept = lent.composition
        lent.adopt(kept)
        XCTAssertEqual(lent.personName, "Sam")
        XCTAssertEqual(lent.expenseKind, .moneyLent)
        XCTAssertEqual(lent.composition, kept)
    }

    // MARK: The full editor's saves

    func testTheEditorFinishesAnInboxDraftOnlyOnce() throws {
        let s = try makeStore()
        var d = TransactionDraft(currencyCode: "USD", date: now)
        d.amountText = "12.00"
        d.merchant = "Synthetic Shop"
        let draft = try s.drafts.saveDraft(d, replacing: nil, now: now)
        let c = TransactionComposition(draft: d, inboxDraftId: draft.id)
        try s.composer.save(c, categoryKinds: s.kinds, fallbackTitle: nil, now: now)
        XCTAssertEqual(try s.drafts.count(), 0)
        XCTAssertThrowsError(try s.composer.save(c, categoryKinds: s.kinds, fallbackTitle: nil, now: now))
        XCTAssertEqual(try s.transactions.allRecords().count, 1)
    }

    func testTheEditorNeverSavesTheSameNewEntryTwice() throws {
        let s = try makeStore()
        var d = TransactionDraft(currencyCode: "USD", date: now)
        d.amountText = "12.00"
        let c = TransactionComposition(draft: d)
        try s.composer.save(c, categoryKinds: s.kinds, fallbackTitle: nil, now: now)
        XCTAssertThrowsError(try s.composer.save(c, categoryKinds: s.kinds, fallbackTitle: nil, now: now)) {
            XCTAssertEqual($0 as? RepositoryError, .alreadyRecorded)
        }
        XCTAssertEqual(try s.transactions.allRecords().count, 1)
    }

    func testTheEditorSavesBillsLoansAndMoneyLentLikeQuickAdd() throws {
        let s = try makeStore()
        var d = TransactionDraft(currencyCode: "USD", date: now)
        d.amountText = "40.00"
        let person = CarriedPurpose(purpose: .moneyLent, counterparty: "Sam", debtDirection: .lent)
        let lent = try XCTUnwrap(try s.composer.save(TransactionComposition(draft: d, carried: person), categoryKinds: s.kinds, fallbackTitle: nil, now: now))
        XCTAssertEqual(try s.liabilities.classification(transactionId: lent.id)?.purpose, .moneyLent)
        d.merchant = "Rent"
        let none = try s.composer.save(TransactionComposition(draft: d, obligation: .create(ObligationSetup(kind: .bill, isPaid: false))),
                                       categoryKinds: s.kinds, fallbackTitle: nil, now: now)
        XCTAssertNil(none, "a scheduled bill has no transaction")
        XCTAssertEqual(try s.bills().map(\.title), ["Rent"])
        XCTAssertEqual(try s.transactions.allRecords().count, 1)
    }

    func testHomeBillsTitleSaysWhatIsLate() {
        let day = { (n: Int) in self.calendar.date(byAdding: .day, value: n, to: self.now)! }
        func title(_ d: [Int]) -> String { BillSchedule.homeTitle(dueDates: d.map(day), now: now, calendar: calendar) }
        XCTAssertEqual(title([]), "Upcoming Bills")
        XCTAssertEqual(title([0, 4]), "Upcoming Bills", "due today isn't late")
        XCTAssertEqual(title([-1, 4]), "Overdue and Upcoming Bills")
        XCTAssertEqual(title([-9]), "Overdue Bills")
    }
}
