import Foundation

// Momentum Phase 8: what was read from one screenshot. Pure values: no SwiftData, no clock (callers
// pass `now`), no network. Built by `ScreenshotExtractor` from positioned OCR lines.

/// Apps and services whose screenshot layouts the rules were written against, using synthetic
/// examples only. These are formats, not integrations: TallySeam never connects to any of them, and a
/// format that isn't listed may still read correctly, or may not. Support is never claimed as universal.
enum ScreenshotFormat: String, CaseIterable, Sendable {
    case zelle, venmo, cashApp, payPal, wise, remitly, phonePe, googlePay, paytm, appleWallet, amazon, walmart
    case chase, capitalOne, wellsFargo, bankOfAmerica, discover, americanExpress

    enum Kind: String, Sendable { case peerToPeer, remittance, upi, wallet, shopping, bank, card }

    var displayName: String {
        switch self {
        case .zelle: "Zelle"
        case .venmo: "Venmo"
        case .cashApp: "Cash App"
        case .payPal: "PayPal"
        case .wise: "Wise"
        case .remitly: "Remitly"
        case .phonePe: "PhonePe"
        case .googlePay: "Google Pay"
        case .paytm: "Paytm"
        case .appleWallet: "Apple Wallet"
        case .amazon: "Amazon"
        case .walmart: "Walmart"
        case .chase: "Chase"
        case .capitalOne: "Capital One"
        case .wellsFargo: "Wells Fargo"
        case .bankOfAmerica: "Bank of America"
        case .discover: "Discover"
        case .americanExpress: "American Express"
        }
    }

    var kind: Kind {
        switch self {
        case .zelle, .venmo, .cashApp, .payPal: .peerToPeer
        case .wise, .remitly: .remittance
        case .phonePe, .googlePay, .paytm: .upi
        case .appleWallet: .wallet
        case .amazon, .walmart: .shopping
        case .chase, .wellsFargo, .bankOfAmerica: .bank
        case .capitalOne, .discover, .americanExpress: .card
        }
    }

    /// Services that only handle US dollars, so a bare "$" from them is probably USD. Still a
    /// suggestion the user confirms.
    var isUSDollarOnly: Bool {
        switch self {
        case .zelle, .venmo, .chase, .wellsFargo, .bankOfAmerica, .discover: true
        default: false
        }
    }

    /// Indian UPI apps: amounts are rupees unless the screenshot says otherwise.
    var isIndianUPI: Bool { kind == .upi && self != .googlePay }

    /// Whole-word phrases (normalized) that name the service on a screenshot.
    var phrases: [String] {
        switch self {
        case .zelle: ["zelle"]
        case .venmo: ["venmo"]
        case .cashApp: ["cash app", "cashapp"]
        case .payPal: ["paypal"]
        case .wise: ["wise"]
        case .remitly: ["remitly"]
        case .phonePe: ["phonepe"]
        case .googlePay: ["google pay", "gpay"]
        case .paytm: ["paytm"]
        case .appleWallet: ["apple pay", "apple cash", "apple card"]
        case .amazon: ["amazon", "amazon com"]
        case .walmart: ["walmart"]
        case .chase: ["chase"]
        case .capitalOne: ["capital one"]
        case .wellsFargo: ["wells fargo"]
        case .bankOfAmerica: ["bank of america", "bofa"]
        case .discover: ["discover card", "discover"]
        case .americanExpress: ["american express", "amex"]
        }
    }
}

/// What an amount on the screen is, from the words around it.
enum ScreenshotAmountRole: String, CaseIterable, Sendable {
    case transaction, total, subtotal, tax, tip, discount, fee, shipping, balance, amountDue, rewards, exchangeRate, recipientGets, unlabeled

    var label: String {
        switch self {
        case .transaction: "Payment amount"
        case .total: "Total"
        case .subtotal: "Subtotal"
        case .tax: "Tax"
        case .tip: "Tip"
        case .discount: "Discount"
        case .fee: "Fee"
        case .shipping: "Shipping"
        case .balance: "Balance or limit"
        case .amountDue: "Amount due"
        case .rewards: "Points or rewards"
        case .exchangeRate: "Exchange rate"
        case .recipientGets: "Recipient gets"
        case .unlabeled: "Amount without a label"
        }
    }

    /// Parts of a total: never the payment amount on their own.
    var isComponent: Bool { [.subtotal, .tax, .tip, .discount, .fee, .shipping].contains(self) }

    /// Never the payment amount: a balance, limit, available credit, points, a rate, or what the other
    /// side receives in another currency.
    var isNeverTheAmount: Bool { [.balance, .rewards, .exchangeRate, .recipientGets].contains(self) }
}

/// One amount found on the screen, before its currency is settled.
struct ScreenshotAmountCandidate: Equatable, Hashable, Sendable {
    var number: ScreenshotNumber
    var marker: ScreenshotCurrencyMarker?
    var sign: ScreenshotMoneyToken.Sign
    var role: ScreenshotAmountRole
    var lineIndex: Int
    /// Shown much larger than the rest of the screen, as payment apps show the amount.
    var isHero: Bool
    var printed: String
}

/// A choosable amount: minor units in the settled currency, with where it came from.
struct CaptureAmountChoice: Equatable, Hashable, Sendable {
    var minorUnits: Int64
    var label: String
    var printed: String
}

/// A part of a total (subtotal, tax, tip, discount, fee, shipping), in the settled currency.
struct ScreenshotComponent: Equatable, Hashable, Sendable {
    var role: ScreenshotAmountRole
    var minorUnits: Int64
}

struct ScreenshotTime: Equatable, Hashable, Sendable {
    var hour: Int
    var minute: Int

    var display: String { String(format: "%02d:%02d", hour, minute) }
}

/// The day a row of a list belongs to, from the date printed on it, just under it, or above its group.
struct ScreenshotRowDay: Equatable, Hashable, Sendable {
    /// One day, or two when the printed date can be read both ways (03/04/2026).
    var options: [Date]
    var printed: String
    /// A year is printed and it isn't "Today" or "Yesterday".
    var isExact: Bool
}

/// One transaction in a screenshot that lists several (an activity feed or statement view). Rows are
/// never added together and never saved automatically: the user reviews them, then records the ones they chose.
struct ScreenshotRowCandidate: Equatable, Hashable, Sendable, Identifiable {
    var id: Int { lineIndex }
    var lineIndex: Int
    var name: String
    var amount: ScreenshotAmountCandidate
    var direction: CaptureDirection
    /// nil when no date can be tied to this row. It is never filled in from another row or from today.
    var day: ScreenshotRowDay? = nil
    /// Pending, declined and the like, when the list says so for this row. nil when it says nothing.
    var status: CapturePaymentStatus? = nil
    /// At the bottom edge of the image, where a tab bar often covers part of the row.
    var isNearEdge = false
}

/// Everything read from one capture, with evidence for each field: a screenshot (Phase 8) or one payment
/// in a spoken or typed sentence (Phase 9). Raw OCR text and transcripts aren't kept here: only the
/// values, the reasons and what is needed to re-read the amount if the user changes the currency.
struct CaptureExtraction: Equatable, Sendable {
    var amount: CaptureField<CaptureAmountChoice>
    var amountCandidates: [ScreenshotAmountCandidate]
    var components: [ScreenshotComponent]
    var currency: CaptureField<String>
    var date: CaptureField<Date>
    var time: CaptureField<ScreenshotTime>
    var status: CaptureField<CapturePaymentStatus>
    var event: CaptureField<CaptureEventKind>
    var direction: CaptureDirection
    var counterparty: CaptureField<String>
    var counterpartyRole: CaptureCounterpartyRole?
    /// Last four digits of each masked card or account number shown, in order. Never a full number.
    var accountLastFour: [String]
    var paymentMethodHint: CaptureField<String>
    /// A reference or confirmation number, held for this session only and never saved unless the user
    /// copies it into the notes.
    var reference: String?
    var formats: [ScreenshotFormat]
    var rows: [ScreenshotRowCandidate]
    /// Plain notes for the user: lines that were ignored, and why.
    var notices: [String]
    var lineCount: Int
    /// Where it came from. Recording and inbox drafts take their stored source from it.
    var source: FinancialCaptureSource = .screenshot
    /// For voice: the amounts as said, re-read (never converted) if the user changes the currency.
    var spokenAmounts: [VoiceSpokenAmount] = []
    /// For a Shortcuts payment capture (Phase 10): the amount as the automation sent it, re-read (never
    /// converted) if the user changes the currency.
    var tappedAmount: ScreenshotNumber? = nil

    var isMultiTransaction: Bool { rows.count >= ScreenshotExtractor.minimumRowsForList }
    var primaryFormat: ScreenshotFormat? { formats.first }
    var classification: CaptureClassification { CaptureClassification(event: event.value, status: status.value) }
    var fees: [ScreenshotComponent] { components.filter { $0.role == .fee } }

    /// The amount field again for another currency (the user corrected it): the same printed numbers,
    /// read with that currency's decimals. Nothing is converted.
    func amount(inCurrency code: String) -> CaptureField<CaptureAmountChoice> {
        if source.isSentence { return VoiceTransactionParser.amountField(spokenAmounts, currency: code) }
        if source == .shortcutsPayment { return PaymentCaptureReading.amountField(tappedAmount, currency: code) }
        return ScreenshotExtractor.selectAmount(amountCandidates, currency: code, event: event.value, rows: rows).field
    }

    /// The same values as a source-independent proposal.
    func proposal(capturedAt: Date) -> FinancialCaptureProposal {
        let amountField = CaptureField<Int64>(value: amount.value?.minorUnits, state: amount.state,
                                              options: amount.options.map(\.minorUnits), reasons: amount.reasons)
        return FinancialCaptureProposal(source: source, capturedAt: capturedAt, amount: amountField, currency: currency, date: date,
                                        status: status, event: event, counterparty: counterparty, counterpartyRole: counterpartyRole,
                                        direction: direction, accountLastFour: accountLastFour, notes: notices)
    }
}
