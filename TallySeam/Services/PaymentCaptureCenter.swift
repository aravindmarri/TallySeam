import Foundation
import Observation

// Momentum Phase 10: Tally Tap's queue and the step that turns an accepted capture into an unconfirmed inbox draft.
// The Shortcuts action only adds to the queue, in memory. The app saves the queue only inside the app lock (the
// root view isn't on screen while TallySeam is locked), so nothing is written, read or shown before the user
// unlocks TallySeam. If TallySeam is closed before that, waiting captures are lost; that is documented, and no
// background store keeps them (a write-only background inbox needs the maintainer's approval first).

/// What the app knows when it saves a capture: the user's default currency, payment methods, remembered card names
/// and categories. Read inside the app lock only.
struct PaymentCaptureEnvironment {
    var defaultCurrency: String
    var methods: [CapturePaymentMethod]
    var mappings: [PaymentCardMapping]
    var categories: [CategoryOption]
    var categorySuggestion: (String?, CategoryKind) -> CategorySuggestion?
}

/// What the automation sent that the review can explain, kept while TallySeam stays open. Memory only: never stored,
/// backed up or logged. After a restart the review uses general wording instead.
struct PaymentCaptureSessionContext: Equatable, Sendable {
    var capturedAt: Date
    var currencyReason: String
    var cardLabel: String?
    var cardNote: String?
    var notices: [PaymentCaptureNotice]
}

struct ResolvedPaymentCapture: Equatable, Sendable {
    var draft: TransactionDraft
    var context: PaymentCaptureSessionContext
    var suggestion: CategorySuggestion?
}

/// Currency, minor units, payment method and category for one capture. Suggestions only: everything is shown with its
/// reason and confirmed in the review. A category is only ever one the user has; a payment method only an active one.
enum PaymentCaptureResolver {
    static func resolve(_ capture: ValidatedPaymentCapture, in env: PaymentCaptureEnvironment) -> ResolvedPaymentCapture {
        let currency = PaymentCaptureReading.currency(for: capture, defaultCurrency: env.defaultCurrency)
        var d = TransactionDraft(currencyCode: currency.code, date: capture.transactionDate ?? capture.capturedAt)
        d.type = .expense
        d.isRefund = capture.isNegative
        d.source = .shortcutsPayment
        if let minor = PaymentCaptureReading.minorUnits(capture.amount, currency: currency.code) {
            d.amountText = TransactionDraft.editableAmount(minor, currencyCode: currency.code)
        }
        d.merchant = capture.merchant
        d.title = capture.merchant
        let card = PaymentCardMatcher.resolve(label: capture.cardLabel, mappings: env.mappings, methods: env.methods)
        d.paymentMethodId = card.paymentMethodId
        var suggestion: CategorySuggestion?
        let kind = TransactionType.expense.categoryKind
        if !capture.merchant.isEmpty, let kind, let s = env.categorySuggestion(capture.merchant, kind),
           env.categories.contains(where: { $0.id == s.categoryId && $0.kind == kind }) {
            d.categoryId = s.categoryId
            suggestion = s
        }
        var notices = capture.notices
        if capture.amount != nil, d.amountText.isEmpty, !notices.contains(.amountUnreadable) { notices.append(.amountUnreadable) }
        let context = PaymentCaptureSessionContext(capturedAt: capture.capturedAt, currencyReason: currency.reason, cardLabel: capture.cardLabel,
                                                   cardNote: card.note(label: capture.cardLabel), notices: notices)
        return ResolvedPaymentCapture(draft: d, context: context, suggestion: suggestion)
    }
}

/// When waiting captures may be saved and shown: TallySeam is in the foreground, its own app lock is open (an unlocked
/// iPhone isn't enough) and onboarding is finished. Anything else leaves them waiting in memory, untouched.
enum TallyTapGate {
    static func mayProcess(sceneIsActive: Bool, appIsLocked: Bool, onboardingShowing: Bool) -> Bool {
        sceneIsActive && !appIsLocked && !onboardingShowing
    }
}

/// Where captures are saved. `InboxDraftRepository` in the app; a fake in tests to check that nothing claims success
/// when saving fails.
@MainActor
protocol PaymentCaptureDraftStore: AnyObject {
    func saveDraft(_ draft: TransactionDraft, replacing id: UUID?, source: InboxDraftSource, now: Date) throws -> InboxDraftRecord
    func draft(id: UUID) throws -> InboxDraftRecord?
    /// Saves a new draft with this id, or returns the draft that already has it (a capture staged before a restart
    /// whose draft was saved just before TallySeam ended), so one capture never makes two drafts.
    func saveNewDraft(_ draft: TransactionDraft, id: UUID, source: InboxDraftSource, now: Date) throws -> InboxDraftRecord
}

extension PaymentCaptureDraftStore {
    func saveNewDraft(_ draft: TransactionDraft, id: UUID, source: InboxDraftSource, now: Date) throws -> InboxDraftRecord {
        if let existing = try self.draft(id: id) { return existing }
        return try saveDraft(draft, replacing: nil, source: source, now: now)
    }
}

extension InboxDraftRepository: PaymentCaptureDraftStore {}

@MainActor
@Observable
final class PaymentCaptureCenter {
    /// The one the Shortcuts action reaches. The app's container holds the same instance.
    static let shared = PaymentCaptureCenter()

    struct Waiting: Identifiable, Equatable, Sendable {
        var capture: ValidatedPaymentCapture
        /// Why saving failed last time, in plain words. It stays waiting until saved or removed by the user.
        var failure: String?
        var id: UUID { capture.id }
    }

    struct ProcessingResult: Equatable, Sendable {
        var saved: [UUID] = []
        /// Couldn't be saved this time; still waiting.
        var failed = 0
        /// Nothing in it could be kept (no amount and no name once read): dropped.
        var unreadable = 0
    }

    /// Accepted captures not saved yet. Memory only, at most `PaymentCaptureLimits.queue`.
    private(set) var waiting: [Waiting] = []
    /// Drafts saved from captures that the user hasn't been shown yet, oldest first.
    private(set) var toReview: [UUID] = []
    private(set) var contexts: [UUID: PaymentCaptureSessionContext] = [:]
    /// A plain sentence about the last save, shown in the Tally Tap list. No merchant, amount or card.
    private(set) var lastProblem: String?
    /// Event ids seen recently, memory only. Only a real id from the source is used; never merchant plus amount.
    private var eventIds: [String: Date] = [:]
    static let contextLimit = 100
    /// Where the action also keeps each accepted capture until it's saved (`TallyTapStaging`).
    let staging: TallyTapStaging

    init(staging: TallyTapStaging = TallyTapStaging()) { self.staging = staging }

    // MARK: The action

    /// Called by the Shortcuts action. Validates and queues, nothing else: no store, no account list, no settings
    /// other than the on/off switch. The answer is one of the fixed generic sentences.
    func receive(_ input: PaymentCaptureInput, settings: TallyTapSettings, now: Date, id: UUID = UUID(),
                 calendar: Calendar = .current) -> PaymentCaptureResponse {
        guard settings.isEnabled else { return .disabled }
        let capture: ValidatedPaymentCapture
        switch PaymentCaptureValidator.validate(input, now: now, id: id, calendar: calendar) {
        case .failure: return .needsMoreInformation
        case .success(let accepted): capture = accepted
        }
        if let event = capture.eventId {
            eventIds = eventIds.filter { now.timeIntervalSince($0.value) < PaymentCaptureLimits.eventIdMemory }
            if eventIds[event] != nil { return .alreadyReceived }
        }
        guard waiting.count < PaymentCaptureLimits.queue else { return .notSaved }
        if let event = capture.eventId {
            eventIds[event] = now
            if eventIds.count > PaymentCaptureLimits.rememberedEventIds, let oldest = eventIds.min(by: { $0.value < $1.value })?.key {
                eventIds[oldest] = nil
            }
        }
        waiting.append(Waiting(capture: capture))
        return .queued
    }

    // MARK: Inside the app lock

    /// Saves every waiting capture as an unconfirmed inbox draft (source `shortcutsPayment`, schema 10.0.0). A capture
    /// leaves the queue only once its draft is read back. One that can't be saved stays waiting, with the reason, and
    /// is tried again next time; nothing says it was captured until then.
    @discardableResult
    func processWaiting(in env: PaymentCaptureEnvironment, drafts: any PaymentCaptureDraftStore) -> ProcessingResult {
        guard !waiting.isEmpty else { return ProcessingResult() }
        var result = ProcessingResult()
        var remaining: [Waiting] = []
        for var item in waiting {
            let resolved = PaymentCaptureResolver.resolve(item.capture, in: env)
            do {
                // The capture's id becomes the draft's id, so a capture also staged on disk can't make a second draft.
                let record = try drafts.saveNewDraft(resolved.draft, id: item.capture.id, source: .shortcutsPayment, now: item.capture.capturedAt)
                guard try drafts.draft(id: record.id) != nil else { throw CaptureActionError.notSaved }
                contexts[record.id] = resolved.context
                toReview.append(record.id)
                result.saved.append(record.id)
            } catch InboxDraftError.nothingToSave {
                result.unreadable += 1
            } catch {
                item.failure = (error as? LocalizedError)?.errorDescription ?? "It couldn't be saved. Nothing was recorded."
                remaining.append(item)
                result.failed += 1
            }
        }
        waiting = remaining
        if result.failed > 0 {
            lastProblem = result.failed == 1 ? "1 payment capture couldn't be saved yet. It will be tried again."
                                             : "\(result.failed) payment captures couldn't be saved yet. They will be tried again."
        } else if result.unreadable > 0 {
            lastProblem = result.unreadable == 1 ? "1 payment capture had nothing TallySeam could read, so it wasn't kept."
                                                 : "\(result.unreadable) payment captures had nothing TallySeam could read, so they weren't kept."
        } else {
            lastProblem = nil
        }
        trimContexts()
        return result
    }

    func context(for draftId: UUID) -> PaymentCaptureSessionContext? { contexts[draftId] }

    /// Inside the app lock: captures staged on disk by the action (see `TallyTapStaging`) join the queue after the same
    /// validation as a new capture, dated when they were captured. Returns the ids of staged files to delete now:
    /// invalid ones, and ones already saved in this session.
    func adopt(_ staged: [StagedPaymentCapture], calendar: Calendar = .current) -> [UUID] {
        var done: [UUID] = []
        for s in staged {
            if waiting.contains(where: { $0.id == s.id }) { continue }
            if contexts[s.id] != nil { done.append(s.id); continue }
            guard waiting.count < PaymentCaptureLimits.queue,
                  case .success(let capture) = PaymentCaptureValidator.validate(s.input, now: s.capturedAt, id: s.id, calendar: calendar) else {
                done.append(s.id)
                continue
            }
            waiting.append(Waiting(capture: capture))
        }
        return done
    }

    /// The list of new captures was shown.
    func markReviewed() { toReview = [] }

    /// Recorded or discarded: nothing about it is kept any longer.
    func forget(draftId: UUID) {
        contexts[draftId] = nil
        toReview.removeAll { $0 == draftId }
    }

    /// The user removed a capture that couldn't be saved. Nothing was ever written for it.
    func removeWaiting(_ id: UUID) {
        waiting.removeAll { $0.id == id }
        staging.remove(id: id)
        if waiting.isEmpty { lastProblem = nil }
    }

    /// Delete All: everything waiting or remembered in memory is forgotten.
    func reset() {
        staging.removeAll()
        waiting = []
        toReview = []
        contexts = [:]
        eventIds = [:]
        lastProblem = nil
    }

    private func trimContexts() {
        guard contexts.count > Self.contextLimit else { return }
        let keep = contexts.sorted { $0.value.capturedAt > $1.value.capturedAt }.prefix(Self.contextLimit).map(\.key)
        contexts = contexts.filter { keep.contains($0.key) }
    }
}

// MARK: Test capture

/// Settings > Tally Tap > Test Capture: runs a made-up payment through the same validation and suggestions as a real
/// capture, in memory only. Nothing is saved, queued or recorded, so nothing can reach a total.
enum TallyTapTestCapture {
    static let merchant = "Synthetic Coffee"
    static let amountText = "5.49"
    static let currencyCode = "USD"
    static var input: PaymentCaptureInput { PaymentCaptureInput(amountText: amountText, merchant: merchant, currencyCode: currencyCode) }

    struct Result: Equatable, Sendable {
        /// What a real automation would be told.
        var response: PaymentCaptureResponse
        var amountMinorUnits: Int64?
        var currencyCode: String?
        var merchant: String?
        var paymentMethodName: String?
        var state: TallyTapCaptureState?
        var steps: [String]
    }

    /// - Parameter paymentMethodId: the method the user picked for the test; used only if it is active.
    static func run(isEnabled: Bool, paymentMethodId: UUID?, methods: [CapturePaymentMethod], defaultCurrency: String,
                    now: Date, calendar: Calendar = .current) -> Result {
        guard isEnabled else {
            return Result(response: .disabled, steps: [
                "Tally Tap is off, so your automation would get \u{201C}\(PaymentCaptureResponse.disabled.message)\u{201D} and nothing would be captured.",
                "Turn on Tally Tap above to capture payments. This test saved nothing.",
            ])
        }
        guard case .success(let capture) = PaymentCaptureValidator.validate(input, now: now, calendar: calendar) else {
            return Result(response: .needsMoreInformation, steps: ["The test payment wasn't accepted. This test saved nothing."])
        }
        let env = PaymentCaptureEnvironment(defaultCurrency: defaultCurrency, methods: methods, mappings: [], categories: [],
                                            categorySuggestion: { _, _ in nil })
        var resolved = PaymentCaptureResolver.resolve(capture, in: env)
        let method = methods.first { $0.id == paymentMethodId && $0.isActive }
        resolved.draft.paymentMethodId = method?.id
        let amount = resolved.draft.amountMinorUnits
        let state = TallyTapCaptureState.forDraft(amountMinorUnits: amount, hasPaymentMethod: method != nil)
        var steps = ["The test payment passed the same checks as a real capture."]
        if let amount {
            steps.append("Amount read as \(CurrencyMath.format(amount, currencyCode: resolved.draft.currencyCode)), in whole cents with nothing rounded.")
        }
        steps.append(resolved.context.currencyReason)
        steps.append(method.map { "Paid with: \($0.name), as you chose for this test." } ?? "No payment method chosen: a real review would ask for one.")
        steps.append("Your automation would get \u{201C}\(PaymentCaptureResponse.queued.message)\u{201D}")
        steps.append("A real capture becomes an unconfirmed draft once TallySeam is unlocked, then waits for you to confirm it went through. This test saved nothing and isn't in any total.")
        return Result(response: .queued, amountMinorUnits: amount, currencyCode: resolved.draft.currencyCode, merchant: resolved.draft.merchant,
                      paymentMethodName: method?.name, state: state, steps: steps)
    }
}
