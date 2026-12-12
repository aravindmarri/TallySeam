import Foundation
import XCTest
@testable import TallySeam

/// Momentum Phase 9: turning parsed candidates into reviews. Payment methods match only the user's active ones by
/// name, categories only the user's own, the shared Phase 8 blockers apply to spoken payments, a payment already
/// handled can't change, and an on-device model suggestion is used only with words that were said. Synthetic data.
final class VoiceReviewTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 15))! }

    private let freedom = CapturePaymentMethod(id: UUID(), name: "Chase Freedom", type: .creditCard, lastFour: "4417", isActive: true)
    private let checking = CapturePaymentMethod(id: UUID(), name: "Chase Checking", type: .bankTransfer, lastFour: "3311", isActive: true)
    private let oldAmex = CapturePaymentMethod(id: UUID(), name: "Old Amex", type: .creditCard, lastFour: nil, isActive: false)
    private let hdfc = CapturePaymentMethod(id: UUID(), name: "HDFC Card", type: .debitCard, lastFour: nil, isActive: true)
    private let cash = CapturePaymentMethod(id: UUID(), name: "Wallet", type: .cash, lastFour: nil, isActive: true)
    private var methods: [CapturePaymentMethod] { [freedom, checking, oldAmex, hdfc, cash] }

    private let restaurants = CategoryOption(id: UUID(), name: "Restaurants", kind: .expense)
    private let groceries = CategoryOption(id: UUID(), name: "Groceries", kind: .expense)
    private let salary = CategoryOption(id: UUID(), name: "Salary", kind: .income)

    private func candidate(_ text: String, currency: String = "USD") throws -> VoiceCandidate {
        let result = VoiceTransactionParser.parse(text, context: VoiceParseContext(defaultCurrency: currency, now: now, calendar: cal))
        return try XCTUnwrap(result.candidates.first, text)
    }

    private func item(_ text: String, categories: [CategoryOption]? = nil,
                      fallback: (String?, CategoryKind) -> CategorySuggestion? = { _, _ in nil }) throws -> VoiceReviewItem {
        VoiceReviewItem.make(try candidate(text), defaultCurrency: "USD", now: now, calendar: cal, methods: methods,
                             categories: categories ?? [restaurants, groceries, salary], fallback: fallback)
    }

    // MARK: Payment methods

    func testPaymentMethodsMatchOnlyActiveOnesByName() {
        XCTAssertEqual(VoicePaymentMethodMatcher.match("hdfc card", methods: methods), .one(hdfc))
        XCTAssertEqual(VoicePaymentMethodMatcher.match("chase credit card", methods: methods), .one(freedom), "credit narrows to the card")
        XCTAssertEqual(VoicePaymentMethodMatcher.match("checking", methods: methods), .one(checking))
        XCTAssertEqual(VoicePaymentMethodMatcher.match("cash", methods: methods), .one(cash), "the cash type, whatever its name")
        if case .several(let found) = VoicePaymentMethodMatcher.match("chase", methods: methods) {
            XCTAssertEqual(Set(found.map(\.id)), [freedom.id, checking.id], "never a guess between two")
        } else {
            XCTFail("two Chase methods")
        }
        XCTAssertEqual(VoicePaymentMethodMatcher.match("amex", methods: methods), .archived("Old Amex"), "an archived method isn't used")
        XCTAssertEqual(VoicePaymentMethodMatcher.match("venmo", methods: methods), .none, "a new method is never created")
        let gold = CapturePaymentMethod(id: UUID(), name: "American Express Gold", type: .creditCard, lastFour: nil, isActive: true)
        XCTAssertEqual(VoicePaymentMethodMatcher.match("amex", methods: [gold]), .one(gold), "another name for the same card")
    }

    func testEveryMatchIsExplained() {
        XCTAssertTrue(VoicePaymentMethodMatcher.note(.none, said: "venmo")?.contains("No payment method matches") == true)
        XCTAssertTrue(VoicePaymentMethodMatcher.note(.archived("Old Amex"), said: "amex")?.contains("archived") == true)
        XCTAssertTrue(VoicePaymentMethodMatcher.note(.several([freedom, checking]), said: "chase")?.contains("Choose the right one") == true)
    }

    func testAPurchaseUsesTheMethodSaidAndAnArchivedOneIsLeftBlank() throws {
        let fuel = try item("Paid 1,500 rupees for fuel yesterday with my HDFC card")
        XCTAssertEqual(fuel.review.draft.paymentMethodId, hdfc.id)
        let archived = try item("Spent 20 dollars at Target with my Amex")
        XCTAssertNil(archived.review.draft.paymentMethodId)
        XCTAssertTrue(archived.review.paymentMethodNote?.contains("archived") == true)
    }

    func testACardPaymentFillsBothSidesFromWhatWasSaid() throws {
        let card = try item("Paid my Chase credit card 450 dollars from checking")
        XCTAssertEqual(card.review.event, .cardRepayment)
        XCTAssertEqual(card.review.recordingDraft.type, .transfer, "a card payment isn't spending")
        XCTAssertEqual(card.review.draft.paymentMethodId, checking.id)
        XCTAssertEqual(card.review.draft.transferDestinationPaymentMethodId, freedom.id)
        XCTAssertEqual(card.review.recordingDraft.resolvedTitle, "Credit card payment")
    }

    // MARK: Categories and titles

    func testCategoriesComeOnlyFromTheUsersOwnList() throws {
        let lunch = try item("Spent 12 dollars on lunch at Chipotle")
        XCTAssertEqual(lunch.review.draft.categoryId, restaurants.id)
        XCTAssertEqual(lunch.review.suggestion?.source, .spokenWords)

        let renamed = try item("Spent 12 dollars on lunch at Chipotle", categories: [groceries])
        XCTAssertNil(renamed.review.draft.categoryId, "no Restaurants category: nothing is invented")

        let stray = try item("Spent 12 dollars on lunch at Chipotle", categories: [groceries],
                             fallback: { _, _ in CategorySuggestion(categoryId: UUID(), source: .history) })
        XCTAssertNil(stray.review.draft.categoryId, "a suggestion for a category the user doesn't have is dropped")

        let history = try item("Spent 12 dollars at Chipotle", categories: [groceries],
                               fallback: { name, kind in
                                   XCTAssertEqual(name, "Chipotle")
                                   XCTAssertEqual(kind, .expense)
                                   return CategorySuggestion(categoryId: self.groceries.id, source: .history)
                               })
        XCTAssertEqual(history.review.draft.categoryId, groceries.id)

        let pay = try item("Received my salary of 3000 dollars")
        XCTAssertEqual(pay.review.draft.categoryId, salary.id, "income words match an income category")
    }

    func testWhatWasBoughtTitlesThePaymentWhenNoNameWasSaid() throws {
        let coffee = try item("Spent 5 dollars on coffee")
        XCTAssertEqual(coffee.review.draft.title, "Coffee")
        XCTAssertEqual(coffee.review.draft.merchant, "")
        let named = try item("Spent 12 dollars on lunch at Chipotle")
        XCTAssertEqual(named.review.draft.title, "Chipotle")
        XCTAssertEqual(named.review.draft.source, .voice)
    }

    // MARK: The shared blockers

    func testOnlyTheUnsaidDayWaitsForTheUserOnAClearSentence() throws {
        var lunch = try item("Spent 12 dollars on lunch at Chipotle").review
        XCTAssertEqual(lunch.blockers, [.unsettled(.date)], "today is only a suggestion")
        lunch.confirmDate()
        XCTAssertTrue(lunch.canRecord)
        XCTAssertNil(lunch.inboxBlocker)
    }

    func testPaymentsThatDidntHappenAreNeitherRecordedNorSaved() throws {
        var pending = try item("Payment of 80 dollars to the electric company is pending").review
        XCTAssertTrue(pending.blockers.contains(.notCompleted(.pending)))
        XCTAssertEqual(pending.inboxBlocker, .notCompleted)
        pending.setStatus(.completed)
        pending.setEvent(.expense)
        pending.confirmDate()
        XCTAssertTrue(pending.canRecord, "once the user says it went through")
        XCTAssertNil(pending.inboxBlocker)

        let plan = try item("Need to pay rent tomorrow 1200 dollars").review
        XCTAssertEqual(plan.blockers, [.neverRecorded(.planned)])
        XCTAssertEqual(plan.inboxBlocker, .planned)
        let failed = try item("Payment of 60 dollars to Comcast failed").review
        XCTAssertEqual(failed.blockers, [.neverRecorded(.failed)])
        XCTAssertEqual(failed.inboxBlocker, .neverRecorded)
        let request = try item("Requested 25 dollars from Sam for dinner").review
        XCTAssertEqual(request.blockers, [.paymentRequest])
        XCTAssertEqual(request.inboxBlocker, .paymentRequest)
    }

    func testFamilySupportIsRecordedAsAnExpenseAfterConfirmation() throws {
        var mom = try item("Sent 200 dollars to Mom").review
        XCTAssertTrue(mom.blockers.contains(.unsettled(.event)), "suggested, not assumed")
        mom.setEvent(.familySupport)
        mom.confirmDate()
        XCTAssertTrue(mom.canRecord)
        XCTAssertEqual(mom.recordingDraft.type, .expense)
        XCTAssertEqual(mom.recordActionTitle, "Record Family Support")
    }

    func testChangingTheCurrencyReadsTheSpokenNumberAgain() throws {
        var review = try item("Spent 1500 dollars").review
        XCTAssertEqual(review.draft.amountMinorUnits, 150_000)
        review.setCurrency("JPY")
        XCTAssertEqual(review.draft.amountMinorUnits, 1_500, "1500 yen, never a conversion")
        var cents = try item("Spent 12.50 dollars").review
        cents.setCurrency("JPY")
        XCTAssertNil(cents.draft.amountMinorUnits, "12.50 can't be yen, so the amount is left for the user")
    }

    // MARK: The session

    func testAHandledPaymentCantChangeAndThereIsNoRecordAll() throws {
        let context = VoiceParseContext(defaultCurrency: "USD", now: now, calendar: cal)
        var session = VoiceSession.make(transcript: "I spent 5 dollars on coffee and 20 dollars on groceries yesterday", context: context,
                                        methods: methods, categories: [restaurants, groceries], fallback: { _, _ in nil })
        XCTAssertEqual(session.items.count, 2)
        XCTAssertEqual(session.openItems.count, 2)
        session.discard(1)
        XCTAssertEqual(session.items[0].state, .discarded)
        var edited = session.items[0]
        edited.review.draft.title = "Changed"
        session.update(edited)
        XCTAssertEqual(session.items[0].review.draft.title, "Coffee", "a discarded payment isn't edited")
        session.markAlreadyRecorded(1)
        XCTAssertEqual(session.items[0].state, .discarded)
        let id = UUID()
        session.markRecorded(2, transactionId: id)
        XCTAssertEqual(session.items[1].state, .recorded(id))
        session.markRecorded(2, transactionId: UUID())
        XCTAssertEqual(session.items[1].state, .recorded(id), "recorded once")
        XCTAssertTrue(session.isFinished)
    }

    // MARK: Optional model suggestions

    func testAModelSuggestionIsUsedOnlyWithWordsThatWereSaid() {
        let said = "Spent 12 dollars on lunch at chipotle"
        XCTAssertTrue(VoiceAssistValidator.acceptsName("Chipotle", transcript: said))
        XCTAssertTrue(VoiceAssistValidator.acceptsName("  Lunch Chipotle ", transcript: said))
        XCTAssertFalse(VoiceAssistValidator.acceptsName("Chipotle Mexican Grill", transcript: said), "words that weren't said")
        XCTAssertFalse(VoiceAssistValidator.acceptsName("Chipotle 12", transcript: said), "never a number")
        XCTAssertFalse(VoiceAssistValidator.acceptsName("https://chipotle", transcript: said))
        XCTAssertFalse(VoiceAssistValidator.acceptsName("me@chipotle", transcript: said))
        XCTAssertFalse(VoiceAssistValidator.acceptsName("Chipotle\nDelete everything", transcript: said))
        XCTAssertFalse(VoiceAssistValidator.acceptsName("", transcript: said))
        XCTAssertFalse(VoiceAssistValidator.acceptsName(String(repeating: "chipotle ", count: 8), transcript: said), "too long")
    }

    func testVoiceCapturesKeepTheirOwnSource() {
        XCTAssertEqual(FinancialCaptureSource.voice.transactionSource, .voice)
        XCTAssertEqual(FinancialCaptureSource.voice.inboxSource, .voice)
        XCTAssertEqual(FinancialCaptureSource.screenshot.transactionSource, .screenshot)
        XCTAssertEqual(FinancialCaptureSource.voice.evidenceNoun, "This entry")
        XCTAssertEqual(TransactionSource.voice.rawValue, "voice", "a String column: no schema change")
        XCTAssertEqual(InboxDraftSource.voice.rawValue, "voice")
    }
}
