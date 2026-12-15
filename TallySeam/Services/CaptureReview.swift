import Foundation

// Momentum Phase 8: the user's review of one capture (a screenshot; from Phase 9 also one payment from a
// spoken or typed sentence). Every value read starts as a suggestion; the high-impact fields (amount,
// currency, date, status, type) must be clearly detected or settled by the user before anything is
// recorded. Only a completed, eligible payment can be recorded, and only through the existing
// transaction validation and repositories.

/// A payment method as capture matching needs it: never a full number, only the last four digits the
/// user stored themselves.
struct CapturePaymentMethod: Equatable, Hashable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var type: PaymentMethodType
    var lastFour: String?
    var isActive: Bool
}

/// Why a review can't be recorded yet, in plain words.
enum CaptureRecordingBlocker: Equatable, Hashable, Sendable {
    case neverRecorded(CapturePaymentStatus)
    case paymentRequest
    case notCompleted(CapturePaymentStatus)
    case chooseType
    case unsettled(CaptureFieldKey)
    case invalid(String)
    case possibleDuplicate

    var message: String {
        switch self {
        case .neverRecorded(let s): s.explanation ?? "This payment can't be recorded."
        case .paymentRequest: CapturePaymentStatus.requested.explanation ?? "A request isn't a payment."
        case .notCompleted(let s): s.explanation ?? "Confirm that the payment completed."
        case .chooseType: "Choose how to record it: an expense, income, or a transfer between your accounts."
        case .unsettled(let key):
            switch key {
            case .amount: "Choose or confirm the amount."
            case .currency: "Confirm the currency."
            case .date: "Choose or confirm the date."
            case .status: "Confirm that the payment completed."
            case .event: "Confirm the type."
            }
        case .invalid(let message): message
        case .possibleDuplicate: "This may already be recorded. Compare it with the possible match, then choose what to do."
        }
    }
}

/// Why a review can't wait in the Financial Inbox as an unfinished entry.
///
/// Phase 9 safety follow-up: an inbox draft has no stored payment status (schema 10.0.0), so only a
/// payment known to have gone through may wait there. A pending, processing or scheduled payment, or one
/// whose status is unclear, stays in the session list until the user says it went through. Nothing in a
/// draft's notes is ever read back as a status.
enum CaptureInboxBlocker: Equatable, Sendable {
    case neverRecorded, paymentRequest, notCompleted, statusUnconfirmed, transfer, chooseType, nothingToSave, invalidAmount, planned

    var message: String {
        switch self {
        case .neverRecorded: "A failed or cancelled payment isn't kept: no money moved."
        case .paymentRequest: "A request isn't a payment, so it isn't saved as an entry. Record the payment once it's paid."
        case .planned: "A plan isn't a payment, so it isn't saved. Record it once it's paid."
        case .notCompleted: "A payment that hasn't gone through can't wait in the inbox. Once it has, choose \u{201C}It Went Through\u{201D} and save or record it."
        case .statusUnconfirmed: "Confirm that the payment went through before saving it to the inbox."
        case .transfer: "Transfers and card payments can't wait in the inbox. Record it now, or leave it in this session's list."
        case .chooseType: "Choose expense or income first. Other payments can't wait in the inbox."
        case .nothingToSave: "Enter an amount or a name before saving it to the inbox."
        case .invalidAmount: "Enter a valid amount, or clear it, before saving it to the inbox."
        }
    }
}

struct CaptureReview: Equatable, Sendable {
    var extraction: CaptureExtraction
    /// The editable values. `source` follows the capture (screenshot or voice).
    var draft: TransactionDraft
    /// The amount evidence for the current currency (it changes if the user corrects the currency).
    var amountField: CaptureField<CaptureAmountChoice>
    /// High-impact fields the user confirmed, chose or typed.
    var settled: Set<CaptureFieldKey> = []
    var status: CapturePaymentStatus
    /// nil until the kind is known. A payment to or from someone, or an unclear one, waits for the user.
    var event: CaptureEventKind?
    /// The row picked from a screenshot that lists several transactions.
    var selectedRow: Int?
    /// Keep the screenshot (re-encoded, no metadata, protected) with the transaction. Off unless chosen.
    var keepImage = false
    var duplicates = CaptureDuplicateReport()
    /// The user compared the possible matches and said this is a different payment.
    var duplicatesReviewed = false
    var suggestion: CategorySuggestion?
    /// Why the payment method was suggested ("Card ending 4821 matches …"). Shown, never stored.
    var paymentMethodNote: String?
    var amountTypedByUser = false
    /// Rows of a multi-transaction screenshot already recorded or saved, one at a time, by the user.
    var finishedRows: Set<Int> = []

    static func make(_ extraction: CaptureExtraction, defaultCurrency: String, now: Date, calendar: Calendar) -> CaptureReview {
        let currency = extraction.currency.value ?? defaultCurrency
        var draft = TransactionDraft(currencyCode: currency, date: extraction.date.value ?? now)
        if let day = extraction.date.value, extraction.date.state == .clearlyDetected, let time = extraction.time.value,
           extraction.time.state == .clearlyDetected,
           let withTime = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day) {
            draft.date = withTime
        }
        let amountField = extraction.currency.value == nil ? extraction.amount(inCurrency: currency) : extraction.amount
        if let choice = amountField.value {
            draft.amountText = TransactionDraft.editableAmount(choice.minorUnits, currencyCode: currency)
        }
        let event = extraction.event.value
        draft.type = event?.transactionType ?? .expense
        draft.isRefund = event == .refund
        if let name = extraction.counterparty.value {
            draft.merchant = name
            draft.title = name
        }
        draft.source = extraction.source.transactionSource ?? .screenshot
        return CaptureReview(extraction: extraction, draft: draft, amountField: amountField,
                                status: extraction.status.value ?? .unknown, event: event)
    }

    // MARK: State

    var classification: CaptureClassification { CaptureClassification(event: event, status: status) }

    /// Clearly detected on the screenshot, or settled by the user, and holding a usable value.
    func isSettled(_ key: CaptureFieldKey) -> Bool {
        switch key {
        case .amount:
            guard let amount = draft.amountMinorUnits, amount > 0 else { return false }
            return settled.contains(.amount) || (amountField.state == .clearlyDetected && selectedRow == nil && !amountTypedByUser)
        case .currency:
            return settled.contains(.currency) || extraction.currency.state == .clearlyDetected
        case .date:
            return settled.contains(.date) || extraction.date.state == .clearlyDetected
        case .status:
            return settled.contains(.status) || extraction.status.state == .clearlyDetected
        case .event:
            guard event?.transactionType != nil else { return false }
            return settled.contains(.event) || extraction.event.state == .clearlyDetected
        }
    }

    /// The fields that still wait for the user, in review order.
    var fieldsNeedingAttention: [CaptureFieldKey] {
        [.amount, .currency, .date, .status, .event].filter { !isSettled($0) }
    }

    var hasUnreviewedDuplicate: Bool { duplicates.needsDecision && !duplicatesReviewed }

    /// Everything that stops recording. Empty means the user may record it.
    var blockers: [CaptureRecordingBlocker] {
        if status.neverRecorded { return [.neverRecorded(status)] }
        if status == .requested || event == .paymentRequest { return [.paymentRequest] }
        var result: [CaptureRecordingBlocker] = []
        if !status.allowsRecording {
            result.append(.notCompleted(status))
        } else if !isSettled(.status) {
            result.append(.unsettled(.status))
        }
        if event?.transactionType == nil {
            result.append(.chooseType)
        } else if !isSettled(.event) {
            result.append(.unsettled(.event))
        }
        for key in [CaptureFieldKey.amount, .currency, .date] where !isSettled(key) {
            result.append(.unsettled(key))
        }
        if result.isEmpty {
            let draft = recordingDraft
            let errors = draft.validationErrors(categoryKinds: [:])
            if let first = errors.first, let message = first.errorDescription {
                result.append(.invalid(message))
            } else if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && draft.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // Typed entries may leave the name blank and get a generic title. A capture is read from a picture
                // or speech, so a missing name means the reading found none: the user confirms one before recording.
                result.append(.invalid("Enter a title or merchant."))
            }
        }
        if hasUnreviewedDuplicate { result.append(.possibleDuplicate) }
        return result
    }

    var canRecord: Bool { blockers.isEmpty }

    /// What stops continuing in the full editor. The editor's own validation covers the amount, date,
    /// type and accounts, but the payment must still have gone through, a request is still not a
    /// payment, and possible matches are still compared first.
    var editorBlockers: [CaptureRecordingBlocker] {
        blockers.filter { blocker in
            switch blocker {
            case .neverRecorded, .paymentRequest, .notCompleted, .possibleDuplicate: true
            case .unsettled(let key): key == .status
            case .chooseType, .invalid: false
            }
        }
    }

    /// Rows of a multi-transaction screenshot that are still open.
    var openRows: [ScreenshotRowCandidate] { extraction.rows.filter { !finishedRows.contains($0.lineIndex) } }

    /// After one row was recorded or saved: the next row starts from nothing chosen, so its amount is
    /// never carried over. Returns false when no row is left.
    mutating func finishSelectedRow() -> Bool {
        guard let row = selectedRow else { return false }
        finishedRows.insert(row)
        selectedRow = nil
        draft.amountText = ""
        draft.merchant = ""
        draft.title = ""
        draft.notes = ""
        amountTypedByUser = false
        settled.remove(.amount)
        duplicatesReviewed = false
        return !openRows.isEmpty
    }

    /// The draft that is validated and saved: type and refund from the settled event, source from the
    /// capture, never an edit of an existing transaction, never a receipt or bill link (the repository sets those).
    var recordingDraft: TransactionDraft {
        var d = draft
        d.editingId = nil
        d.createdAt = nil
        d.receiptId = nil
        d.recurringBillId = nil
        d.transferGroupId = nil
        d.source = extraction.source.transactionSource ?? .screenshot
        if let type = event?.transactionType { d.type = type }
        d.isRefund = event == .refund
        if d.type != .transfer { d.transferDestinationPaymentMethodId = nil }
        // A transfer screen often names no one: it is titled by what it is, never by a guessed name.
        if d.resolvedTitle.isEmpty {
            if event == .cardRepayment { d.title = "Credit card payment" }
            if event == .internalTransfer { d.title = "Transfer between accounts" }
            if event == .familySupport { d.title = "Family support" }
        }
        return d
    }

    /// Whether it can wait in the Financial Inbox as an unfinished entry (schema 9 `InboxDraft`):
    /// expenses, refunds and income only, never a failed payment or a request, and only once the payment
    /// is known to have gone through (clearly shown as completed, or confirmed by the user).
    var inboxBlocker: CaptureInboxBlocker? {
        if status == .planned { return .planned }
        if status.neverRecorded { return .neverRecorded }
        if status == .requested || event == .paymentRequest { return .paymentRequest }
        if status.isWaiting { return .notCompleted }
        if !status.allowsRecording || !isSettled(.status) { return .statusUnconfirmed }
        guard let type = event?.transactionType else { return .chooseType }
        guard InboxDraftRecord.allowedTypes.contains(type) else { return .transfer }
        let text = draft.amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty && draft.amountMinorUnits == nil { return .invalidAmount }
        if text.isEmpty && draft.resolvedTitle.isEmpty { return .nothingToSave }
        return nil
    }

    /// The draft saved to the inbox: the same values as the recording draft. No status is written into
    /// its notes, because notes are the user's free text and are never trusted as financial state.
    var inboxDraft: TransactionDraft { recordingDraft }

    // MARK: Edits (each one is the user's decision)

    mutating func chooseAmount(_ choice: CaptureAmountChoice) {
        draft.amountText = TransactionDraft.editableAmount(choice.minorUnits, currencyCode: draft.currencyCode)
        amountTypedByUser = false
        settled.insert(.amount)
    }

    mutating func typeAmount(_ text: String) {
        draft.amountText = text
        amountTypedByUser = true
        settled.insert(.amount)
    }

    /// The same printed numbers are read again with the new currency's decimals. Nothing is converted.
    mutating func setCurrency(_ code: String) {
        draft.currencyCode = code
        settled.insert(.currency)
        guard !amountTypedByUser else { return }
        if let row = selectedRow.flatMap({ index in extraction.rows.first { $0.lineIndex == index } }) {
            let values = row.amount.number.minorUnits(currencyCode: code).values
            draft.amountText = values.count == 1 ? TransactionDraft.editableAmount(values[0], currencyCode: code) : ""
            return
        }
        amountField = extraction.amount(inCurrency: code)
        draft.amountText = amountField.value.map { TransactionDraft.editableAmount($0.minorUnits, currencyCode: code) } ?? ""
        settled.remove(.amount)
    }

    mutating func confirmCurrency() { settled.insert(.currency) }

    mutating func confirmAmount() {
        guard draft.amountMinorUnits != nil else { return }
        settled.insert(.amount)
    }

    mutating func setDate(_ date: Date) {
        draft.date = date
        settled.insert(.date)
    }

    mutating func confirmDate() {
        guard extraction.date.value != nil || settled.contains(.date) else { return }
        settled.insert(.date)
    }

    /// "It went through" (completed) or another status the user knows. A payment is never marked
    /// completed without this.
    mutating func setStatus(_ newStatus: CapturePaymentStatus) {
        status = newStatus
        settled.insert(.status)
    }

    mutating func setEvent(_ newEvent: CaptureEventKind) {
        event = newEvent
        if let type = newEvent.transactionType { draft.type = type }
        draft.isRefund = newEvent == .refund
        if draft.type != .transfer { draft.transferDestinationPaymentMethodId = nil }
        settled.insert(.event)
    }

    /// Picks one transaction from a screenshot that lists several. Its amount and name fill the draft;
    /// the other rows stay untouched and are never added together.
    mutating func selectRow(_ row: ScreenshotRowCandidate) {
        selectedRow = row.lineIndex
        let values = row.amount.number.minorUnits(currencyCode: draft.currencyCode).values
        draft.amountText = values.count == 1 ? TransactionDraft.editableAmount(values[0], currencyCode: draft.currencyCode) : ""
        draft.merchant = row.name
        draft.title = row.name
        amountTypedByUser = false
        if values.count == 1 { settled.insert(.amount) } else { settled.remove(.amount) }
    }

    mutating func markDifferentPayment() { duplicatesReviewed = true }

    // MARK: Suggestions

    /// Suggests the payment method from the last four digits on the screenshot, and for a card payment
    /// or a transfer between own accounts, the accounts on each side. Suggestions only: shown with the
    /// reason, changeable, and never a reason to match a different known account.
    mutating func suggestPaymentMethods(_ methods: [CapturePaymentMethod]) {
        let active = methods.filter(\.isActive)
        func matches(_ lastFour: String) -> [CapturePaymentMethod] { active.filter { $0.lastFour == lastFour } }
        let found = extraction.accountLastFour.map { (lastFour: $0, methods: matches($0)) }
        switch event {
        case .cardRepayment?:
            if let card = found.lazy.compactMap({ entry in entry.methods.first { $0.type == .creditCard } }).first {
                draft.transferDestinationPaymentMethodId = card.id
                paymentMethodNote = "Card ending \(card.lastFour ?? "") matches \(card.name)."
            }
        case .internalTransfer?:
            let unique = found.compactMap { $0.methods.count == 1 ? $0.methods[0] : nil }
            if unique.count >= 2 {
                draft.paymentMethodId = unique[0].id
                draft.transferDestinationPaymentMethodId = unique[1].id
                paymentMethodNote = "Accounts ending \(unique[0].lastFour ?? "") and \(unique[1].lastFour ?? "") match \(unique[0].name) and \(unique[1].name)."
            } else if let only = unique.first {
                draft.paymentMethodId = only.id
                paymentMethodNote = "Account ending \(only.lastFour ?? "") matches \(only.name)."
            }
        default:
            if let first = found.first, first.methods.count == 1 {
                draft.paymentMethodId = first.methods[0].id
                paymentMethodNote = "Card or account ending \(first.lastFour) matches \(first.methods[0].name)."
            } else if let first = found.first, first.methods.count > 1 {
                paymentMethodNote = "More than one payment method ends in \(first.lastFour). Choose the right one."
            }
        }
    }

    /// The account the payment came from or went to, for duplicate checks. nil when unknown.
    var knownAccountId: UUID? {
        if event == .cardRepayment { return draft.transferDestinationPaymentMethodId }
        return draft.paymentMethodId
    }
}
