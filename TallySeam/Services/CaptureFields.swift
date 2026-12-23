import Foundation

// Momentum Phase 8: the evidence model for captured financial details. Screenshots are the first
// source; voice entry, Apple Pay Shortcuts, Siri, App Intents, the Share Sheet and Apple Watch can
// produce the same `FinancialCaptureProposal` later without a new review flow. A proposal never saves
// anything: it becomes an editable draft, and only the user's confirmation records a transaction.

// MARK: Field evidence

/// How sure the reading is, in words. There are no percentages: each state comes with concrete reasons.
enum CaptureFieldState: String, CaseIterable, Equatable, Sendable {
    case clearlyDetected, multiplePossibleValues, needsConfirmation, notFound, conflicting

    var title: String {
        switch self {
        case .clearlyDetected: "Clearly detected"
        case .multiplePossibleValues: "Multiple possible values"
        case .needsConfirmation: "Needs confirmation"
        case .notFound: "Not found"
        case .conflicting: "Conflicting"
        }
    }

    var systemImage: String {
        switch self {
        case .clearlyDetected: "checkmark.circle"
        case .multiplePossibleValues: "list.bullet.circle"
        case .needsConfirmation: "questionmark.circle"
        case .notFound: "circle.dashed"
        case .conflicting: "exclamationmark.triangle"
        }
    }

    /// Anything but "clearly detected" waits for the user before a high-impact field can be recorded.
    var needsUser: Bool { self != .clearlyDetected }
}

/// One extracted field: the value (nil when none was chosen), its state, other values the screenshot
/// also shows, and the evidence behind it. Contradictory values are never chosen automatically: the
/// value stays nil and the options are offered.
struct CaptureField<Value: Equatable & Sendable>: Equatable, Sendable {
    var value: Value?
    var state: CaptureFieldState
    var options: [Value] = []
    var reasons: [String] = []

    static func detected(_ value: Value, reasons: [String], options: [Value] = []) -> CaptureField {
        CaptureField(value: value, state: .clearlyDetected, options: options, reasons: reasons)
    }

    static func confirm(_ value: Value, reasons: [String], options: [Value] = []) -> CaptureField {
        CaptureField(value: value, state: .needsConfirmation, options: options, reasons: reasons)
    }

    static func multiple(_ options: [Value], reasons: [String]) -> CaptureField {
        CaptureField(value: nil, state: .multiplePossibleValues, options: options, reasons: reasons)
    }

    static func conflicting(_ options: [Value], reasons: [String]) -> CaptureField {
        CaptureField(value: nil, state: .conflicting, options: options, reasons: reasons)
    }

    static func notFound(_ reason: String) -> CaptureField {
        CaptureField(value: nil, state: .notFound, options: [], reasons: [reason])
    }
}

/// The fields whose mistakes change totals. Each must be clearly detected or confirmed by the user
/// before anything is recorded.
enum CaptureFieldKey: String, CaseIterable, Hashable, Sendable {
    case amount, currency, date, status, event

    var title: String {
        switch self {
        case .amount: "Amount"
        case .currency: "Currency"
        case .date: "Date"
        case .status: "Status"
        case .event: "Type"
        }
    }
}

// MARK: Status

/// What the capture says happened to the payment.
enum CapturePaymentStatus: String, CaseIterable, Codable, Sendable {
    case completed, successful, pending, processing, scheduled, failed, declined, cancelled, reversed, refunded, requested, unknown
    /// Something still to pay or buy ("need to pay rent tomorrow"): an intention, never a payment (Phase 9).
    case planned

    var title: String {
        switch self {
        case .completed: "Completed"
        case .successful: "Successful"
        case .pending: "Pending"
        case .processing: "Processing"
        case .scheduled: "Scheduled"
        case .failed: "Failed"
        case .declined: "Declined"
        case .cancelled: "Cancelled"
        case .reversed: "Reversed"
        case .refunded: "Refunded"
        case .requested: "Requested"
        case .unknown: "Unknown"
        case .planned: "Planned, not paid"
        }
    }

    var systemImage: String {
        switch self {
        case .completed, .successful: "checkmark.circle"
        case .pending, .processing: "clock"
        case .scheduled: "calendar.badge.clock"
        case .failed, .declined: "xmark.octagon"
        case .cancelled: "xmark.circle"
        case .reversed: "arrow.uturn.backward.circle"
        case .refunded: "arrow.uturn.left.circle"
        case .requested: "hand.raised"
        case .unknown: "questionmark.circle"
        case .planned: "lightbulb"
        }
    }

    /// The money moved (or came back), so it can be recorded once every field is settled.
    var allowsRecording: Bool { self == .completed || self == .successful || self == .refunded }

    /// Not finished yet. Kept as a labelled draft at most, never counted.
    var isWaiting: Bool { self == .pending || self == .processing || self == .scheduled || self == .requested }

    /// Never recorded: no money moved, it was undone, or it is only a plan.
    var neverRecorded: Bool { self == .failed || self == .declined || self == .cancelled || self == .reversed || self == .planned }

    /// Why it can't be recorded, in plain words.
    var explanation: String? {
        switch self {
        case .failed, .declined:
            "This payment didn't go through, so no money moved. It isn't recorded. If you tried again and that worked, record that payment instead."
        case .cancelled:
            "This payment was cancelled, so no money moved. It isn't recorded."
        case .reversed:
            "This payment was reversed. If the original payment is in TallySeam, open it there to delete it or record the refund."
        case .requested:
            "This is a request for money, not a payment. Record it once it has been paid."
        case .pending, .processing:
            "This payment hasn't finished yet. It isn't recorded or saved until you confirm it went through."
        case .scheduled:
            "This payment is scheduled for later. It isn't counted until it has happened."
        case .unknown:
            "Nothing shows whether the payment went through. Unknown is never treated as completed: confirm it yourself."
        case .planned:
            "This is something to pay or buy later, not a payment. Nothing is recorded or saved, and TallySeam never makes payments. Record it once it's paid."
        case .completed, .successful, .refunded:
            nil
        }
    }
}

// MARK: Event

/// What kind of money movement the capture shows. Decided by fixed rules, never by a model.
enum CaptureEventKind: String, CaseIterable, Codable, Sendable {
    case expense, income, internalTransfer, externalTransfer, refund, cardRepayment, paymentRequest, unknown
    /// Money sent to family (Phase 9). Recorded as an expense; never a transfer between the user's own accounts.
    case familySupport

    var title: String {
        switch self {
        case .expense: "Expense"
        case .income: "Income"
        case .internalTransfer: "Transfer between your accounts"
        case .externalTransfer: "Payment to or from someone"
        case .refund: "Refund"
        case .cardRepayment: "Credit card payment"
        case .paymentRequest: "Payment request"
        case .unknown: "Not clear"
        case .familySupport: "Family support"
        }
    }

    var systemImage: String {
        switch self {
        case .expense: "cart"
        case .income: "arrow.down.circle"
        case .internalTransfer: "arrow.left.arrow.right"
        case .externalTransfer: "person.2"
        case .refund: "arrow.uturn.left.circle"
        case .cardRepayment: "creditcard"
        case .paymentRequest: "hand.raised"
        case .unknown: "questionmark.circle"
        case .familySupport: "figure.2.and.child.holdinghands"
        }
    }

    /// How it is recorded. nil when the user has to choose: a payment to or from someone may be a
    /// purchase, income or money moved between their own accounts; a request isn't a payment.
    /// A transfer between own accounts and a card repayment are transfers: never spending.
    var transactionType: TransactionType? {
        switch self {
        case .expense, .refund, .familySupport: .expense
        case .income: .income
        case .internalTransfer, .cardRepayment: .transfer
        case .externalTransfer, .paymentRequest, .unknown: nil
        }
    }

    /// A refund is an expense that gives money back (it lowers spending), never income.
    var isRefund: Bool { self == .refund }
}

/// The single label the review shows: the payment state when it decides the outcome (pending,
/// failed, cancelled), otherwise the kind of event.
enum CaptureClassification: String, CaseIterable, Sendable {
    case expense, income, internalTransfer, externalTransfer, refund, cardRepayment, paymentRequest, pending, failed, cancelled, unknown
    case familySupport, planned

    init(event: CaptureEventKind?, status: CapturePaymentStatus?) {
        switch status {
        case .failed?, .declined?: self = .failed
        case .cancelled?, .reversed?: self = .cancelled
        case .planned?: self = .planned
        case .pending?, .processing?, .scheduled?: self = .pending
        default:
            switch event {
            case .expense?: self = .expense
            case .income?: self = .income
            case .internalTransfer?: self = .internalTransfer
            case .externalTransfer?: self = .externalTransfer
            case .refund?: self = .refund
            case .cardRepayment?: self = .cardRepayment
            case .paymentRequest?: self = .paymentRequest
            case .familySupport?: self = .familySupport
            case .unknown?, nil: self = status == .requested ? .paymentRequest : .unknown
            }
        }
    }

    var title: String {
        switch self {
        case .expense: "Purchase"
        case .income: "Income"
        case .internalTransfer: "Transfer between your accounts"
        case .externalTransfer: "Payment to or from someone"
        case .refund: "Refund"
        case .cardRepayment: "Credit card payment"
        case .paymentRequest: "Payment request"
        case .pending: "Pending payment"
        case .failed: "Failed payment"
        case .cancelled: "Cancelled payment"
        case .unknown: "Needs your decision"
        case .familySupport: "Family support"
        case .planned: "A plan, not a payment"
        }
    }
}

/// Which way money moved, from the user's side.
enum CaptureDirection: String, Equatable, Sendable { case moneyOut, moneyIn, unknown }

/// Whether the name on the screenshot paid the user or was paid.
enum CaptureCounterpartyRole: String, Equatable, Sendable {
    case merchant, recipient, sender

    var title: String {
        switch self {
        case .merchant: "Merchant"
        case .recipient: "Recipient"
        case .sender: "Sender"
        }
    }
}

// MARK: Capture sources (reusable interface)

/// Where a capture came from. Screenshots (Phase 8), voice or typed sentences (Phase 9) and Shortcuts
/// payment automations (Phase 10, Tally Tap) and the "Add an Entry" action for Siri and Shortcuts exist; the rest are declared so later phases plug into the
/// same proposal and review without a new flow. They are never offered as working.
enum FinancialCaptureSource: String, CaseIterable, Codable, Sendable {
    case screenshot, voice, shortcutsPayment, siri, appIntent, shareSheet, watch

    var isAvailable: Bool { self == .screenshot || self == .voice || self == .shortcutsPayment || self == .siri }

    /// Said or typed by the user, so its amount is kept as it was said.
    var isSentence: Bool { self == .voice || self == .siri }

    /// The stored source of a transaction recorded from this capture. nil for sources not built yet.
    var transactionSource: TransactionSource? {
        switch self {
        case .screenshot: .screenshot
        case .voice: .voice
        case .shortcutsPayment: .shortcutsPayment
        case .siri: .siri
        case .appIntent, .shareSheet, .watch: nil
        }
    }

    /// The stored source of an unfinished inbox entry saved from this capture.
    var inboxSource: InboxDraftSource? {
        switch self {
        case .screenshot: .screenshot
        case .voice: .voice
        case .shortcutsPayment: .shortcutsPayment
        case .siri: .siri
        case .appIntent, .shareSheet, .watch: nil
        }
    }

    /// How review wording names the capture ("The screenshot is a day later").
    var evidenceNoun: String {
        switch self {
        case .voice, .siri: "This entry"
        case .shortcutsPayment: "This capture"
        default: "The screenshot"
        }
    }

    var title: String {
        switch self {
        case .screenshot: "Screenshot"
        case .voice: "Voice"
        case .shortcutsPayment: "Shortcuts payment capture"
        case .siri: "Siri or Shortcuts"
        case .appIntent: "App Intent"
        case .shareSheet: "Share Sheet"
        case .watch: "Apple Watch"
        }
    }
}

/// A proposed transaction from any capture source, with evidence for every field. Amounts are integer
/// minor units for `currency`. It is a proposal only: it never saves anything, and everything in it is
/// validated again before a transaction is made.
struct FinancialCaptureProposal: Equatable, Sendable {
    var source: FinancialCaptureSource
    var capturedAt: Date
    var amount: CaptureField<Int64>
    var currency: CaptureField<String>
    var date: CaptureField<Date>
    var status: CaptureField<CapturePaymentStatus>
    var event: CaptureField<CaptureEventKind>
    var counterparty: CaptureField<String>
    var counterpartyRole: CaptureCounterpartyRole?
    var direction: CaptureDirection
    /// Last four digits only, never a full number.
    var accountLastFour: [String]
    var notes: [String]

    var classification: CaptureClassification { CaptureClassification(event: event.value, status: status.value) }
}
