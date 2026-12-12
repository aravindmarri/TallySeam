import Foundation

// Momentum Phase 10: the review of one payment draft a Shortcuts automation captured. It reuses the shared capture
// review (Phase 8 and 9): every value is a suggestion with its reason, and the high-impact fields must be settled by
// the user. A captured payment's status is always unknown, because the automation runs when the card is tapped,
// before the payment is final, and it can run for a declined payment too. So nothing is recorded until the user
// confirms, in one step, that it went through and that the amount, currency, type and day shown are final.
//
// Storage stays schema 10.0.0: the draft's validated source column (`shortcutsPayment`) is what says "not
// confirmed". No status is written into notes or any hidden field, and keeping a draft never stores a confirmation.

/// The states a captured payment goes through. Derived from the draft and what the review found; never stored.
enum TallyTapCaptureState: String, CaseIterable, Equatable, Sendable {
    case captured, needsConfirmation, missingInformation, possibleMatch, readyForReview, recorded, dismissed

    var title: String {
        switch self {
        case .captured: "Captured"
        case .needsConfirmation: "Needs confirmation"
        case .missingInformation: "Missing information"
        case .possibleMatch: "Possible match"
        case .readyForReview: "Ready for review"
        case .recorded: "Recorded"
        case .dismissed: "Dismissed"
        }
    }

    var explanation: String {
        switch self {
        case .captured: "Received from your automation. It becomes a draft once TallySeam is unlocked."
        case .needsConfirmation: "Choose the payment method, then confirm the payment went through."
        case .missingInformation: "No amount was captured. Enter it before recording."
        case .possibleMatch: "This may already be recorded, or captured twice. Compare before recording."
        case .readyForReview: "Check the details, then confirm the payment went through."
        case .recorded: "Recorded as a transaction after you confirmed it."
        case .dismissed: "Discarded. Nothing was recorded."
        }
    }

    var systemImage: String { inboxStatus.systemImage }

    /// How the Financial Inbox shows it.
    var inboxStatus: FinancialInboxStatus {
        switch self {
        case .captured: .captured
        case .needsConfirmation: .needsConfirmation
        case .missingInformation: .missingInformation
        case .possibleMatch: .possibleMatch
        case .readyForReview: .readyForReview
        case .recorded: .recorded
        case .dismissed: .dismissed
        }
    }

    /// A saved draft's state from its stored values alone (the inbox list doesn't look for matches).
    static func forDraft(amountMinorUnits: Int64?, hasPaymentMethod: Bool, possibleMatch: Bool = false) -> TallyTapCaptureState {
        if amountMinorUnits == nil { return .missingInformation }
        if possibleMatch { return .possibleMatch }
        return hasPaymentMethod ? .readyForReview : .needsConfirmation
    }
}

/// The repository's proof that the user confirmed, in the Tally Tap review, that this payment went through and that its
/// amount, currency, type and day are final. It can only be made from a review in exactly that state.
struct PaymentCaptureConfirmation: Equatable, Sendable {
    init?(review: CaptureReview) {
        guard review.extraction.source == .shortcutsPayment, review.status.allowsRecording,
              [CaptureFieldKey.status, .amount, .currency, .date, .event].allSatisfy({ review.isSettled($0) }),
              review.blockers.isEmpty else { return nil }
    }
}

struct TallyTapReview: Equatable, Sendable {
    enum Outcome: Equatable, Sendable {
        case open
        case recorded(UUID)
        /// Saved back to the inbox, still unconfirmed.
        case kept
        case discarded
    }

    /// What the user can say happened. "Unknown" is never a choice, and nothing is taken as completed without them.
    static let statusChoices: [CapturePaymentStatus] = [.completed, .pending, .declined, .cancelled]
    static let statusReason = "Payment automations run when you tap, before the payment is final, and can run for a declined payment too."

    var draftId: UUID
    /// When the automation ran (the draft's creation time), kept apart from the payment's day.
    var capturedAt: Date
    var review: CaptureReview
    var context: PaymentCaptureSessionContext?
    var outcome: Outcome = .open

    /// The review for a saved captured-payment draft. The draft's own values win (the user may have changed them before
    /// keeping it); a payment method is used only while it exists and is active; a category only if the user still has it.
    static func make(draft: InboxDraftRecord, context: PaymentCaptureSessionContext?, methods: [CapturePaymentMethod],
                     categories: [CategoryOption], suggestion: (String?, CategoryKind) -> CategorySuggestion?,
                     now: Date, calendar: Calendar) -> TallyTapReview {
        let printed = draft.amountMinorUnits.map { TransactionDraft.editableAmount($0, currencyCode: draft.currencyCode) }
        let number = printed.flatMap { ScreenshotNumber(printed: $0) }
        let day = draft.date ?? draft.createdAt
        let name = draft.merchant.isEmpty ? draft.title : draft.merchant
        let ran = draft.createdAt.formatted(date: .abbreviated, time: .shortened)
        let currencyReason = context?.currencyReason ?? "Payment automations don't say the currency for certain. Confirm it."
        let event: CaptureField<CaptureEventKind> = draft.isRefund
            ? .confirm(.refund, reasons: ["The amount came as negative, so it's suggested as a refund. Confirm or change it."])
            : .detected(.expense, reasons: ["Captured by your payment automation, so it's taken as a purchase."])
        let extraction = CaptureExtraction(
            amount: PaymentCaptureReading.amountField(number, currency: draft.currencyCode), amountCandidates: [], components: [],
            currency: .confirm(draft.currencyCode, reasons: [currencyReason]),
            date: .confirm(day, reasons: ["Your automation ran \(ran). A payment can post on a later day."]),
            time: .notFound("No separate time was sent."),
            status: CaptureField(value: .unknown, state: .needsConfirmation, reasons: [statusReason]),
            event: event, direction: draft.isRefund ? .moneyIn : .moneyOut,
            counterparty: name.isEmpty ? .notFound("No merchant name was captured.") : .detected(name, reasons: ["Sent by your automation"]),
            counterpartyRole: name.isEmpty ? nil : .merchant, accountLastFour: [],
            paymentMethodHint: .notFound("No card or pass name is kept with a draft."), reference: nil, formats: [], rows: [],
            notices: context?.notices.map(\.message) ?? [], lineCount: 0, source: .shortcutsPayment, tappedAmount: number)
        var review = CaptureReview.make(extraction, defaultCurrency: draft.currencyCode, now: now, calendar: calendar)
        review.draft.title = draft.title
        review.draft.merchant = draft.merchant
        review.draft.notes = draft.notes
        review.draft.date = day
        if let amount = draft.amountMinorUnits { review.draft.amountText = TransactionDraft.editableAmount(amount, currencyCode: draft.currencyCode) }

        if let m = draft.paymentMethodId {
            if methods.contains(where: { $0.id == m && $0.isActive }) {
                review.draft.paymentMethodId = m
                review.paymentMethodNote = context?.cardNote
            } else {
                review.paymentMethodNote = "The payment method saved with this draft is paused or no longer exists. Choose one."
            }
        } else {
            review.paymentMethodNote = context?.cardNote
        }

        if let kind = review.recordingDraft.type.categoryKind {
            if let c = draft.categoryId, categories.contains(where: { $0.id == c && $0.kind == kind }) { review.draft.categoryId = c }
            if let s = suggestion(name.isEmpty ? nil : name, kind), categories.contains(where: { $0.id == s.categoryId && $0.kind == kind }) {
                review.suggestion = s
                if draft.categoryId == nil { review.draft.categoryId = s.categoryId }
            }
        }
        return TallyTapReview(draftId: draft.id, capturedAt: draft.createdAt, review: review, context: context)
    }

    var isHandled: Bool {
        switch outcome {
        case .recorded, .discarded: true
        case .open, .kept: false
        }
    }

    var state: TallyTapCaptureState {
        switch outcome {
        case .recorded: return .recorded
        case .discarded: return .dismissed
        case .open, .kept: break
        }
        return TallyTapCaptureState.forDraft(amountMinorUnits: review.draft.amountMinorUnits, hasPaymentMethod: review.draft.paymentMethodId != nil,
                                             possibleMatch: review.hasUnreviewedDuplicate)
    }

    // MARK: Confirming

    /// What "Confirm and Record" settles in one step, exactly as its dialog shows it: the payment went through, and the
    /// amount, currency, type and day are final.
    var confirmedReview: CaptureReview {
        var r = review
        r.setStatus(.completed)
        r.confirmAmount()
        r.confirmCurrency()
        r.setDate(r.draft.date)
        if let event = r.event { r.setEvent(event) }
        return r
    }

    /// What stops asking for that confirmation: no amount yet, a possible match not compared, invalid values, or a payment
    /// the user said was declined or cancelled.
    var confirmationBlockers: [CaptureRecordingBlocker] {
        if review.status.neverRecorded { return [.neverRecorded(review.status)] }
        return confirmedReview.blockers
    }

    var canConfirm: Bool { !isHandled && confirmationBlockers.isEmpty }

    /// The full editor opens only after the same confirmation; its own checks cover the amount, type and accounts.
    var editorBlockers: [CaptureRecordingBlocker] {
        if review.status.neverRecorded { return [.neverRecorded(review.status)] }
        return confirmedReview.editorBlockers
    }

    mutating func confirmWentThrough() {
        guard !review.status.neverRecorded else { return }
        review = confirmedReview
    }

    // MARK: Keeping it for later

    /// Why it can't go back to the inbox: a declined or cancelled payment (nothing to keep), or values a draft can't hold.
    /// A kept draft is still unconfirmed: confirming is asked again when it is finished.
    var keepBlocker: String? {
        if review.status.neverRecorded { return "A declined or cancelled payment isn't kept: no money moved. Discard it instead." }
        guard InboxDraftRecord.allowedTypes.contains(review.recordingDraft.type) else { return CaptureInboxBlocker.chooseType.message }
        let text = review.draft.amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty && review.draft.amountMinorUnits == nil { return CaptureInboxBlocker.invalidAmount.message }
        if text.isEmpty && review.draft.resolvedTitle.isEmpty { return CaptureInboxBlocker.nothingToSave.message }
        return nil
    }

    var keptDraft: TransactionDraft { review.recordingDraft }
}

@MainActor
enum TallyTapActions {
    static let alreadyHandled = "This payment capture was already recorded or discarded."

    /// Records the confirmed payment: one transaction (source `shortcutsPayment`) and the draft removed, in one save.
    /// Refused while anything blocks it. Success only once the transaction is read back.
    @discardableResult
    static func record(_ t: inout TallyTapReview, drafts: InboxDraftRepository, transactions: TransactionRepository,
                       categoryKinds: [UUID: CategoryKind], now: Date = .now) throws -> TransactionRecord {
        guard !t.isHandled else { throw CaptureActionError.notReady(alreadyHandled) }
        if let blocker = t.review.blockers.first { throw CaptureActionError.notReady(blocker.message) }
        guard let confirmation = PaymentCaptureConfirmation(review: t.review) else {
            throw CaptureActionError.notReady(CaptureRecordingBlocker.unsettled(.status).message)
        }
        let saved: TransactionRecord
        do {
            saved = try drafts.confirmCapturedPayment(id: t.draftId, as: t.review.recordingDraft, confirmation: confirmation,
                                                      categoryKinds: categoryKinds, now: now)
        } catch RepositoryError.notFound {
            throw CaptureActionError.notReady(alreadyHandled)
        }
        guard let stored = try transactions.fetch(id: saved.id), stored.record.amountMinorUnits == saved.amountMinorUnits else {
            throw CaptureActionError.notSaved
        }
        t.outcome = .recorded(saved.id)
        return saved
    }

    /// Saves the edited values back to the same draft. It stays unconfirmed and isn't counted anywhere.
    @discardableResult
    static func keep(_ t: inout TallyTapReview, drafts: InboxDraftRepository, now: Date = .now) throws -> InboxDraftRecord {
        guard !t.isHandled else { throw CaptureActionError.notReady(alreadyHandled) }
        if let reason = t.keepBlocker { throw CaptureActionError.notReady(reason) }
        // Never brings back a draft that was finished or discarded elsewhere.
        guard try drafts.draft(id: t.draftId) != nil else { throw CaptureActionError.notReady(alreadyHandled) }
        let record = try drafts.saveDraft(t.keptDraft, replacing: t.draftId, source: .shortcutsPayment, now: now)
        guard let back = try drafts.draft(id: record.id), back.source == .shortcutsPayment else { throw CaptureActionError.notSaved }
        t.outcome = .kept
        return record
    }

    /// Removes the draft. No transaction is touched. The user confirms first.
    static func discard(_ t: inout TallyTapReview, drafts: InboxDraftRepository) throws {
        guard !t.isHandled else { throw CaptureActionError.notReady(alreadyHandled) }
        do {
            try drafts.discard(id: t.draftId)
        } catch RepositoryError.notFound {
            throw CaptureActionError.notReady(alreadyHandled)
        }
        t.outcome = .discarded
    }

    /// The user said a recorded transaction is this same payment: the draft goes, and that transaction stays as it is.
    static func discardAsAlreadyRecorded(_ t: inout TallyTapReview, drafts: InboxDraftRepository) throws {
        try discard(&t, drafts: drafts)
    }

    /// After the full editor saved its own transaction (source `shortcutsPayment`) for this confirmed payment: the draft goes,
    /// so the payment doesn't wait twice. If removing it fails, the transaction stays recorded and the draft is left for
    /// the user to discard (it then shows the transaction as a possible match).
    static func finishedInEditor(_ t: inout TallyTapReview, transactionId: UUID, drafts: InboxDraftRepository) throws {
        t.outcome = .recorded(transactionId)
        do {
            try drafts.discard(id: t.draftId)
        } catch RepositoryError.notFound {
            return
        } catch {
            throw CaptureActionError.notReady("The transaction was saved, but the draft couldn't be removed. Discard it from the Financial Inbox.")
        }
    }

    /// Possible matches: recorded transactions near the day (statement reconciliation scoring) and other unfinished
    /// entries with the same amount, currency and day. The draft itself is never its own match. Evidence only.
    static func duplicates(for t: TallyTapReview, lookup: any CaptureLookup, calendar: Calendar) -> CaptureDuplicateReport {
        let day = t.review.isSettled(.date) ? t.review.draft.date : (t.review.extraction.date.value ?? t.review.draft.date)
        let transactions = (try? lookup.transactions(around: day, radiusDays: CaptureDuplicateFinder.searchRadiusDays(), calendar: calendar)) ?? []
        let drafts = ((try? lookup.drafts()) ?? []).filter { $0.id != t.draftId }
        return CaptureDuplicateFinder.report(for: t.review, itemId: t.draftId, fileHash: nil, fingerprint: nil, seenFiles: [:], session: [],
                                             receipts: [], transactions: transactions, drafts: drafts, calendar: calendar)
    }
}
