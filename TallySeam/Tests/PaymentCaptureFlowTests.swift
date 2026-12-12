import AppIntents
import Foundation
import XCTest
@testable import TallySeam

/// Keeps drafts in memory with the repository's own rules, and can be told to fail, to check that nothing is called
/// captured unless its draft was saved and read back.
@MainActor
private final class FakeCaptureStore: PaymentCaptureDraftStore {
    struct Failure: Error, LocalizedError {
        var errorDescription: String? { "Synthetic save failure." }
    }

    var saved: [UUID: InboxDraftRecord] = [:]
    var failWith: Error?
    /// Says it saved, but the draft isn't there when read back.
    var loseOnReadBack = false
    var saveCalls = 0

    func saveDraft(_ draft: TransactionDraft, replacing id: UUID?, source: InboxDraftSource, now: Date) throws -> InboxDraftRecord {
        saveCalls += 1
        if let failWith { throw failWith }
        let existing = id.flatMap { saved[$0] }
        let record = try InboxDraftRules.record(from: draft, id: existing?.id ?? UUID(), createdAt: existing?.createdAt ?? now, now: now,
                                                source: existing?.source ?? source)
        if !loseOnReadBack { saved[record.id] = record }
        return record
    }

    func draft(id: UUID) throws -> InboxDraftRecord? { saved[id] }
}

/// Momentum Phase 10 (Tally Tap): the path from the Shortcuts action to an unconfirmed inbox draft. The action only
/// queues in memory; saving happens inside the app lock; a capture that can't be saved stays waiting and is never
/// announced as captured; repeats are recognised only by a real payment reference; and the test capture saves
/// nothing. Synthetic values and a fake store only: this proves the logic, not delivery by a real automation.
@MainActor
final class PaymentCaptureFlowTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    /// Friday 11 December 2026, 3 PM in Chicago.
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 15))! }
    private var suites: [String] = []

    private let visa = CapturePaymentMethod(id: UUID(), name: "Synthetic Visa", type: .creditCard, lastFour: "4821", isActive: true)
    private let paused = CapturePaymentMethod(id: UUID(), name: "Northwind Savings", type: .debitCard, lastFour: nil, isActive: false)
    private let restaurants = CategoryOption(id: UUID(), name: "Restaurants", kind: .expense)
    private let salary = CategoryOption(id: UUID(), name: "Salary", kind: .income)

    override func tearDown() async throws {
        for name in suites { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        suites = []
    }

    private func settings(enabled: Bool = true) -> TallyTapSettings {
        let name = "TallyTapFlowTests-\(UUID().uuidString)"
        suites.append(name)
        let s = TallyTapSettings(defaults: UserDefaults(suiteName: name)!)
        s.setEnabled(enabled)
        return s
    }

    private var coffee: PaymentCaptureInput { PaymentCaptureInput(amountText: "$5.49", merchant: "Synthetic Coffee", cardLabel: "Synthetic Visa") }

    private func environment(currency: String = "USD", mappings: [PaymentCardMapping] = [],
                             suggestion: @escaping (String?, CategoryKind) -> CategorySuggestion? = { _, _ in nil }) -> PaymentCaptureEnvironment {
        PaymentCaptureEnvironment(defaultCurrency: currency, methods: [visa, paused], mappings: mappings, categories: [restaurants, salary],
                                  categorySuggestion: suggestion)
    }

    /// Receives one input and saves it, returning the stored draft.
    private func captureAndSave(_ input: PaymentCaptureInput, env: PaymentCaptureEnvironment? = nil, center: PaymentCaptureCenter? = nil,
                                store: FakeCaptureStore? = nil, file: StaticString = #filePath, line: UInt = #line) throws -> InboxDraftRecord {
        let center = center ?? PaymentCaptureCenter()
        let store = store ?? FakeCaptureStore()
        XCTAssertEqual(center.receive(input, settings: settings(), now: now, calendar: cal), .queued, file: file, line: line)
        let result = center.processWaiting(in: env ?? environment(), drafts: store)
        let id = try XCTUnwrap(result.saved.first, file: file, line: line)
        return try XCTUnwrap(store.saved[id], file: file, line: line)
    }

    // MARK: The action

    func testTheActionIsTitledPlainlyAndAsksForDeviceAuthentication() {
        XCTAssertEqual(CapturePaymentIntent.title.key, "Capture Payment to TallySeam", "no merchant, amount or account in the title")
        if case .requiresLocalDeviceAuthentication = CapturePaymentIntent.authenticationPolicy {} else {
            XCTFail("the action must not run with the default policy, which allows a locked device")
        }
    }

    func testNothingIsCapturedWhileTallyTapIsOff() {
        let center = PaymentCaptureCenter()
        XCTAssertEqual(center.receive(coffee, settings: settings(enabled: false), now: now, calendar: cal), .disabled)
        XCTAssertTrue(center.waiting.isEmpty)
        XCTAssertTrue(center.toReview.isEmpty)
    }

    func testAnAcceptedCaptureOnlyWaitsUntilTheAppIsUnlocked() {
        let center = PaymentCaptureCenter()
        let response = center.receive(coffee, settings: settings(), now: now, calendar: cal)
        XCTAssertEqual(response, .queued)
        XCTAssertEqual(response.message, "Open TallySeam to review.", "nothing says captured before a draft is saved")
        XCTAssertEqual(center.waiting.count, 1)
        XCTAssertTrue(center.toReview.isEmpty, "no draft exists yet")
        XCTAssertNil(center.waiting.first?.failure)
    }

    func testInputThatCantBeUsedIsTurnedAway() {
        let center = PaymentCaptureCenter()
        let s = settings()
        XCTAssertEqual(center.receive(PaymentCaptureInput(), settings: s, now: now, calendar: cal), .needsMoreInformation)
        XCTAssertEqual(center.receive(PaymentCaptureInput(amountText: "€5.49", merchant: "A", currencyCode: "USD"), settings: s, now: now, calendar: cal),
                       .needsMoreInformation, "a currency that disagrees with the amount")
        XCTAssertEqual(center.receive(PaymentCaptureInput(amountText: String(repeating: "9", count: 2_000)), settings: s, now: now, calendar: cal),
                       .needsMoreInformation)
        XCTAssertTrue(center.waiting.isEmpty)
    }

    func testTheQueueIsBounded() {
        let center = PaymentCaptureCenter()
        let s = settings()
        let responses = (0..<25).map { i in
            center.receive(PaymentCaptureInput(amountText: "\(i + 1).25", merchant: "Synthetic Shop"), settings: s, now: now, calendar: cal)
        }
        XCTAssertEqual(responses.filter { $0 == .queued }.count, PaymentCaptureLimits.queue)
        XCTAssertEqual(responses.filter { $0 == .notSaved }.count, 25 - PaymentCaptureLimits.queue)
        XCTAssertEqual(center.waiting.count, PaymentCaptureLimits.queue)
    }

    func testCapturesArrivingTogetherAreAllAnswered() async throws {
        let center = PaymentCaptureCenter()
        let s = settings()
        let when = now
        let calendar = cal
        let responses = await withTaskGroup(of: PaymentCaptureResponse.self) { group in
            for i in 0..<30 {
                group.addTask { @MainActor in
                    center.receive(PaymentCaptureInput(amountText: "\(i + 1).25", merchant: "Synthetic Shop \(i)"), settings: s, now: when, calendar: calendar)
                }
            }
            var all: [PaymentCaptureResponse] = []
            for await r in group { all.append(r) }
            return all
        }
        XCTAssertEqual(responses.count, 30, "every automation got an answer")
        XCTAssertEqual(responses.filter { $0 == .queued }.count, PaymentCaptureLimits.queue)
        XCTAssertEqual(responses.filter { $0 == .notSaved }.count, 30 - PaymentCaptureLimits.queue)
        XCTAssertEqual(Set(center.waiting.map(\.id)).count, PaymentCaptureLimits.queue, "no capture is queued twice")

        let store = FakeCaptureStore()
        let result = center.processWaiting(in: environment(), drafts: store)
        XCTAssertEqual(result.saved.count, PaymentCaptureLimits.queue)
        XCTAssertEqual(Set(result.saved).count, PaymentCaptureLimits.queue)
        XCTAssertEqual(store.saved.count, PaymentCaptureLimits.queue)
        XCTAssertTrue(center.waiting.isEmpty)
    }

    func testCapturesAreSavedOnlyInsideTheAppLock() {
        XCTAssertTrue(TallyTapGate.mayProcess(sceneIsActive: true, appIsLocked: false, onboardingShowing: false))
        XCTAssertFalse(TallyTapGate.mayProcess(sceneIsActive: true, appIsLocked: true, onboardingShowing: false),
                       "an unlocked iPhone isn't an unlocked TallySeam")
        XCTAssertFalse(TallyTapGate.mayProcess(sceneIsActive: false, appIsLocked: false, onboardingShowing: false),
                       "not while TallySeam is in the background or the device is locked")
        XCTAssertFalse(TallyTapGate.mayProcess(sceneIsActive: true, appIsLocked: false, onboardingShowing: true))
        // While the gate is closed, a capture only waits: nothing touches the store.
        let center = PaymentCaptureCenter()
        XCTAssertEqual(center.receive(coffee, settings: settings(), now: now, calendar: cal), .queued)
        XCTAssertEqual(center.waiting.count, 1)
        XCTAssertTrue(center.toReview.isEmpty)
    }

    // MARK: Repeats

    func testAPaymentReferenceIsUsedOnceAndOnlyForADay() {
        let center = PaymentCaptureCenter()
        let s = settings()
        var input = coffee
        input.eventId = "synthetic-event-1"
        XCTAssertEqual(center.receive(input, settings: s, now: now, calendar: cal), .queued)
        XCTAssertEqual(center.receive(input, settings: s, now: now.addingTimeInterval(60), calendar: cal), .alreadyReceived)
        XCTAssertEqual(center.waiting.count, 1, "the same reference isn't queued twice")
        var other = coffee
        other.eventId = "synthetic-event-2"
        XCTAssertEqual(center.receive(other, settings: s, now: now, calendar: cal), .queued)
        XCTAssertEqual(center.receive(input, settings: s, now: now.addingTimeInterval(25 * 60 * 60), calendar: cal), .queued,
                       "references are kept in memory for a day only")
        XCTAssertEqual(center.waiting.count, 3)
    }

    func testAReferenceIsRememberedOnlyForACaptureThatWasKept() {
        let center = PaymentCaptureCenter()
        let s = settings()
        for i in 0..<PaymentCaptureLimits.queue {
            _ = center.receive(PaymentCaptureInput(amountText: "\(i + 1).00", merchant: "Synthetic Shop"), settings: s, now: now, calendar: cal)
        }
        var input = coffee
        input.eventId = "synthetic-event-9"
        XCTAssertEqual(center.receive(input, settings: s, now: now, calendar: cal), .notSaved)
        center.processWaiting(in: environment(), drafts: FakeCaptureStore())
        XCTAssertEqual(center.receive(input, settings: s, now: now, calendar: cal), .queued, "the refused capture wasn't taken as received")
    }

    func testRepeatsWithoutAReferenceAreAllKept() throws {
        let center = PaymentCaptureCenter()
        let s = settings()
        XCTAssertEqual(center.receive(coffee, settings: s, now: now, calendar: cal), .queued)
        XCTAssertEqual(center.receive(coffee, settings: s, now: now, calendar: cal), .queued,
                       "merchant and amount never make a payment unique: two coffees are possible")
        let store = FakeCaptureStore()
        XCTAssertEqual(center.processWaiting(in: environment(), drafts: store).saved.count, 2)
        XCTAssertEqual(store.saved.count, 2, "the review compares them; nothing is merged or dropped")
    }

    // MARK: Saving inside the app lock

    func testASavedCaptureIsAnUnconfirmedShortcutsDraft() throws {
        let center = PaymentCaptureCenter()
        let store = FakeCaptureStore()
        XCTAssertEqual(center.receive(coffee, settings: settings(), now: now, calendar: cal), .queued)
        let result = center.processWaiting(in: environment(), drafts: store)
        XCTAssertEqual(result, PaymentCaptureCenter.ProcessingResult(saved: result.saved, failed: 0, unreadable: 0))
        let id = try XCTUnwrap(result.saved.first)
        let draft = try XCTUnwrap(store.saved[id])
        XCTAssertEqual(draft.source, .shortcutsPayment)
        XCTAssertTrue(draft.source.needsPaymentConfirmation)
        XCTAssertEqual(draft.type, .expense)
        XCTAssertFalse(draft.isRefund)
        XCTAssertEqual(draft.amountMinorUnits, 549, "integer cents, nothing rounded")
        XCTAssertEqual(draft.currencyCode, "USD")
        XCTAssertEqual(draft.merchant, "Synthetic Coffee")
        XCTAssertEqual(draft.title, "Synthetic Coffee")
        XCTAssertEqual(draft.createdAt, now, "when the automation ran")
        XCTAssertEqual(draft.date, now, "suggested only: the review asks to confirm the day")
        XCTAssertEqual(draft.paymentMethodId, visa.id, "the card name matched one active method")
        XCTAssertEqual(draft.notes, "", "nothing is written into notes")
        XCTAssertEqual(center.toReview, [id])
        XCTAssertTrue(center.waiting.isEmpty)
        XCTAssertNil(center.lastProblem)

        let context = try XCTUnwrap(center.context(for: id))
        XCTAssertEqual(context.capturedAt, now)
        XCTAssertTrue(context.currencyReason.contains("USD (your default)"), context.currencyReason)
        XCTAssertEqual(context.cardLabel, "Synthetic Visa")
        XCTAssertNotNil(context.cardNote)
        center.forget(draftId: id)
        XCTAssertNil(center.context(for: id))
        XCTAssertTrue(center.toReview.isEmpty)
    }

    func testTheCaptureTimeIsKeptWhenTheAppIsUnlockedLater() throws {
        let center = PaymentCaptureCenter()
        let store = FakeCaptureStore()
        XCTAssertEqual(center.receive(coffee, settings: settings(), now: now, calendar: cal), .queued)
        // Saving happens whenever the user next unlocks TallySeam; the draft still says when the automation ran.
        let id = try XCTUnwrap(center.processWaiting(in: environment(), drafts: store).saved.first)
        XCTAssertEqual(store.saved[id]?.createdAt, now)
    }

    func testACaptureThatCantBeSavedKeepsWaitingAndClaimsNothing() throws {
        let center = PaymentCaptureCenter()
        let store = FakeCaptureStore()
        store.failWith = FakeCaptureStore.Failure()
        XCTAssertEqual(center.receive(coffee, settings: settings(), now: now, calendar: cal), .queued)
        let failed = center.processWaiting(in: environment(), drafts: store)
        XCTAssertEqual(failed.failed, 1)
        XCTAssertTrue(failed.saved.isEmpty)
        XCTAssertEqual(center.waiting.count, 1, "still waiting, to be tried again")
        XCTAssertEqual(center.waiting.first?.failure, "Synthetic save failure.")
        XCTAssertTrue(center.toReview.isEmpty, "nothing is shown as captured")
        XCTAssertEqual(center.lastProblem, "1 payment capture couldn't be saved yet. It will be tried again.")
        for word in ["Synthetic Coffee", "5.49", "Visa"] { XCTAssertFalse(center.lastProblem?.contains(word) ?? false, word) }

        store.failWith = nil
        let retried = center.processWaiting(in: environment(), drafts: store)
        XCTAssertEqual(retried.saved.count, 1)
        XCTAssertTrue(center.waiting.isEmpty)
        XCTAssertNil(center.lastProblem)
    }

    func testADraftThatCantBeReadBackIsNotASuccess() {
        let center = PaymentCaptureCenter()
        let store = FakeCaptureStore()
        store.loseOnReadBack = true
        XCTAssertEqual(center.receive(coffee, settings: settings(), now: now, calendar: cal), .queued)
        let result = center.processWaiting(in: environment(), drafts: store)
        XCTAssertEqual(result.failed, 1)
        XCTAssertTrue(result.saved.isEmpty)
        XCTAssertEqual(center.waiting.count, 1)
        XCTAssertNotNil(center.waiting.first?.failure)
        XCTAssertTrue(center.toReview.isEmpty)
    }

    func testTheUserCanRemoveACaptureThatCouldntBeSaved() throws {
        let center = PaymentCaptureCenter()
        let store = FakeCaptureStore()
        store.failWith = FakeCaptureStore.Failure()
        XCTAssertEqual(center.receive(coffee, settings: settings(), now: now, calendar: cal), .queued)
        center.processWaiting(in: environment(), drafts: store)
        let id = try XCTUnwrap(center.waiting.first?.id)
        center.removeWaiting(id)
        XCTAssertTrue(center.waiting.isEmpty)
        XCTAssertNil(center.lastProblem)
        XCTAssertTrue(store.saved.isEmpty, "nothing was ever written for it")
    }

    func testACaptureWithNothingReadableIsDroppedNotStuck() {
        let center = PaymentCaptureCenter()
        let store = FakeCaptureStore()
        // Yen has no decimals, so "¥5.49" isn't an amount, and no merchant came with it.
        XCTAssertEqual(center.receive(PaymentCaptureInput(amountText: "¥5.49"), settings: settings(), now: now, calendar: cal), .queued)
        let result = center.processWaiting(in: environment(), drafts: store)
        XCTAssertEqual(result.unreadable, 1)
        XCTAssertEqual(result.failed, 0)
        XCTAssertTrue(result.saved.isEmpty)
        XCTAssertTrue(center.waiting.isEmpty, "it isn't retried forever")
        XCTAssertTrue(store.saved.isEmpty)
        XCTAssertEqual(center.lastProblem, "1 payment capture had nothing TallySeam could read, so it wasn't kept.")
    }

    func testAnAmountThatCantBeReadExactlyIsLeftForTheUser() throws {
        let draft = try captureAndSave(PaymentCaptureInput(amountText: "¥5.49", merchant: "Synthetic Ramen"))
        XCTAssertNil(draft.amountMinorUnits, "never rounded to 5 yen")
        XCTAssertEqual(draft.currencyCode, "JPY")
        XCTAssertEqual(draft.merchant, "Synthetic Ramen")
    }

    // MARK: Suggestions

    func testTheDefaultCurrencyAndRememberedCardNamesAreSuggestions() throws {
        let mappings = [PaymentCardMapping(label: "Work Card", paymentMethodId: visa.id),
                        PaymentCardMapping(label: "Old Card", paymentMethodId: paused.id)]
        let center = PaymentCaptureCenter()
        let euro = try captureAndSave(PaymentCaptureInput(amountText: "5.49", merchant: "Synthetic Bakery", cardLabel: "Work Card"),
                                      env: environment(currency: "EUR", mappings: mappings), center: center)
        XCTAssertEqual(euro.currencyCode, "EUR")
        XCTAssertEqual(euro.amountMinorUnits, 549)
        XCTAssertEqual(euro.paymentMethodId, visa.id)
        XCTAssertTrue(try XCTUnwrap(center.context(for: euro.id)).currencyReason.contains("your default (EUR)"))

        let old = try captureAndSave(PaymentCaptureInput(amountText: "5.49", merchant: "Synthetic Bakery", cardLabel: "Old Card"),
                                     env: environment(mappings: mappings), center: center)
        XCTAssertNil(old.paymentMethodId, "a paused method is never used")
        XCTAssertTrue(try XCTUnwrap(center.context(for: old.id)?.cardNote).contains("paused"))

        let archived = try captureAndSave(PaymentCaptureInput(amountText: "5.49", merchant: "Synthetic Bakery", cardLabel: "Northwind Savings"))
        XCTAssertNil(archived.paymentMethodId)
        let unknown = try captureAndSave(PaymentCaptureInput(amountText: "5.49", merchant: "Synthetic Bakery", cardLabel: "Unknown Card"))
        XCTAssertNil(unknown.paymentMethodId, "never chosen silently")
    }

    func testOnlyAnExistingExpenseCategoryIsApplied() throws {
        var kinds: [CategoryKind] = []
        let known = try captureAndSave(coffee, env: environment(suggestion: { _, kind in
            kinds.append(kind)
            return CategorySuggestion(categoryId: self.restaurants.id, source: .merchantDirectory)
        }))
        XCTAssertEqual(known.categoryId, restaurants.id)
        XCTAssertEqual(kinds, [.expense])

        let deleted = try captureAndSave(coffee, env: environment(suggestion: { _, _ in CategorySuggestion(categoryId: UUID(), source: .history) }))
        XCTAssertNil(deleted.categoryId, "a category the user doesn't have is never used or created")
        let income = try captureAndSave(coffee, env: environment(suggestion: { _, _ in CategorySuggestion(categoryId: self.salary.id, source: .history) }))
        XCTAssertNil(income.categoryId, "an income category never goes on a purchase")
    }

    func testANegativeAmountIsOnlyARefundSuggestion() throws {
        let refund = try captureAndSave(PaymentCaptureInput(amountText: "-$5.49", merchant: "Synthetic Coffee"))
        XCTAssertTrue(refund.isRefund)
        XCTAssertEqual(refund.type, .expense)
        XCTAssertEqual(refund.amountMinorUnits, 549)
        XCTAssertEqual(refund.source, .shortcutsPayment, "still unconfirmed: the review asks")
    }

    // MARK: Memory only

    func testResetForgetsEverything() {
        let center = PaymentCaptureCenter()
        let s = settings()
        var input = coffee
        input.eventId = "synthetic-event-3"
        XCTAssertEqual(center.receive(input, settings: s, now: now, calendar: cal), .queued)
        center.processWaiting(in: environment(), drafts: FakeCaptureStore())
        XCTAssertEqual(center.receive(coffee, settings: s, now: now, calendar: cal), .queued)
        center.reset()
        XCTAssertTrue(center.waiting.isEmpty)
        XCTAssertTrue(center.toReview.isEmpty)
        XCTAssertTrue(center.contexts.isEmpty)
        XCTAssertNil(center.lastProblem)
        XCTAssertEqual(center.receive(input, settings: s, now: now, calendar: cal), .queued, "references are forgotten too")
    }

    func testSessionContextsAreBounded() {
        let center = PaymentCaptureCenter()
        let s = settings()
        let store = FakeCaptureStore()
        var saved: [UUID] = []
        for batch in 0..<6 {
            for i in 0..<PaymentCaptureLimits.queue {
                let at = now.addingTimeInterval(TimeInterval(batch * 100 + i))
                _ = center.receive(PaymentCaptureInput(amountText: "\(i + 1).10", merchant: "Synthetic Shop"), settings: s, now: at, calendar: cal)
            }
            saved += center.processWaiting(in: environment(), drafts: store).saved
        }
        XCTAssertEqual(saved.count, 120)
        XCTAssertEqual(center.contexts.count, PaymentCaptureCenter.contextLimit)
        XCTAssertNil(center.context(for: saved[0]), "the oldest explanations go first")
        XCTAssertNotNil(center.context(for: saved[119]))
        center.markReviewed()
        XCTAssertTrue(center.toReview.isEmpty)
    }

    // MARK: Test capture

    func testTheTestCaptureSavesNothing() {
        let result = TallyTapTestCapture.run(isEnabled: true, paymentMethodId: visa.id, methods: [visa, paused], defaultCurrency: "USD",
                                             now: now, calendar: cal)
        XCTAssertEqual(result.response, .queued)
        XCTAssertEqual(result.amountMinorUnits, 549)
        XCTAssertEqual(result.currencyCode, "USD")
        XCTAssertEqual(result.merchant, "Synthetic Coffee")
        XCTAssertEqual(result.paymentMethodName, "Synthetic Visa")
        XCTAssertEqual(result.state, .readyForReview)
        XCTAssertTrue(result.steps.last?.contains("This test saved nothing") ?? false)

        let pausedChoice = TallyTapTestCapture.run(isEnabled: true, paymentMethodId: paused.id, methods: [visa, paused], defaultCurrency: "USD",
                                                   now: now, calendar: cal)
        XCTAssertNil(pausedChoice.paymentMethodName, "a paused method isn't used, even for a test")
        XCTAssertEqual(pausedChoice.state, .needsConfirmation)

        let off = TallyTapTestCapture.run(isEnabled: false, paymentMethodId: visa.id, methods: [visa], defaultCurrency: "USD", now: now, calendar: cal)
        XCTAssertEqual(off.response, .disabled)
        XCTAssertNil(off.amountMinorUnits)
        XCTAssertTrue(off.steps.contains { $0.contains("saved nothing") })
    }
}
