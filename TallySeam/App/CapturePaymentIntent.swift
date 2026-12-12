import AppIntents
import Foundation

/// Momentum Phase 10 (Tally Tap): the action a user adds to their own Shortcuts automation, such as Apple's Wallet
/// "Transaction" trigger, to prepare a payment draft. It lives in the app target: no extension, App Group or new
/// entitlement. Siri phrases, widgets and App Shortcuts come in a later phase; this action is not donated.
///
/// What it does: checks that Tally Tap is on, validates what the automation sent, and adds it to TallySeam's
/// in-memory queue. It never reads the user's data, never writes the store, never records a transaction, and its
/// reply is one of a few fixed sentences with no merchant, amount or account in it. The draft is saved only once
/// TallySeam is open and its app lock (if on) is unlocked, and recorded only after the user confirms it.
///
/// Authentication: the default policy would let it run with the iPhone locked, so it asks for this iPhone to be
/// unlocked first. It then opens TallySeam, whose own app lock still applies on top of that.
struct CapturePaymentIntent: AppIntent {
    static let title: LocalizedStringResource = "Capture Payment to TallySeam"
    static let description = IntentDescription("Prepares an unconfirmed payment draft in TallySeam's Financial Inbox. Nothing is recorded until you review and confirm it in TallySeam.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @Parameter(title: "Amount", description: "The payment amount as text, for example from the automation's Shortcut Input.")
    var amount: String?

    @Parameter(title: "Merchant", description: "Where you paid.")
    var merchant: String?

    @Parameter(title: "Card or Pass", description: "The card's name, used only to suggest a payment method. Never a card number.")
    var card: String?

    @Parameter(title: "Currency Code", description: "Optional, for example USD. Without it, your default currency is suggested.")
    var currency: String?

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let input = PaymentCaptureInput(amountText: amount, merchant: merchant, cardLabel: card, currencyCode: currency)
        let id = UUID()
        let now = Date.now
        let response = PaymentCaptureCenter.shared.receive(input, settings: TallyTapSettings(), now: now, id: id)
        if response == .queued {
            // Also kept in a write-only protected file, so it survives TallySeam being closed before it's unlocked.
            try? PaymentCaptureCenter.shared.staging.stage(input, id: id, capturedAt: now)
        }
        // Fixed sentences only, matching `PaymentCaptureResponse.message`.
        switch response {
        case .queued, .alreadyReceived: return .result(dialog: "Open TallySeam to review.")
        case .captured: return .result(dialog: "Payment draft captured.")
        case .needsMoreInformation: return .result(dialog: "Payment capture needs more information.")
        case .disabled: return .result(dialog: "Tally Tap is disabled.")
        case .notSaved: return .result(dialog: "Payment capture couldn't be saved. Open TallySeam.")
        }
    }
}

/// Opens TallySeam when the action runs, so the capture is handled in the foreground, inside the app lock. Declared in a
/// deprecated extension because iOS 26 deprecates `openAppWhenRun` in favour of `supportedModes`; that newer API is
/// adopted after it has been compiled and tested (Phase 12).
@available(*, deprecated, message: "Kept until supportedModes is adopted and tested.")
extension CapturePaymentIntent {
    static var openAppWhenRun: Bool { true }
}
