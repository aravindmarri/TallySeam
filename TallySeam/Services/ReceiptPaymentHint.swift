import Foundation

/// The payment method a receipt was probably paid with, and why. Offered in the receipt review and never applied
/// without a tap, because a receipt can show another person's card.
struct ReceiptPaymentHint: Equatable, Sendable {
    var methodId: UUID
    var text: String

    /// In order: the one active method whose last four digits are printed on the receipt, then the method the person
    /// uses most with this merchant (`usual`). Digits that match two methods, or that belong to a card that isn't here,
    /// never lead to a guess.
    static func make(recognizedText: String?, usual: UUID?, methods: [CapturePaymentMethod], chosen: UUID?) -> ReceiptPaymentHint? {
        let active = methods.filter(\.isActive)
        let printed = ScreenshotExtractor.lastFour(in: (recognizedText ?? "").components(separatedBy: "\n"))
        var found: ReceiptPaymentHint?
        let matching = active.filter { m in m.lastFour.map(printed.contains) ?? false }
        if matching.count == 1, let digits = matching[0].lastFour {
            found = ReceiptPaymentHint(methodId: matching[0].id, text: "The receipt shows a card ending \(digits), like \(matching[0].name). Use it?")
        } else if matching.isEmpty, let m = active.first(where: { $0.id == usual }), printed.isEmpty || m.lastFour == nil {
            found = ReceiptPaymentHint(methodId: m.id, text: "Usually paid with \(m.name). Use it?")
        }
        return found?.methodId == chosen ? nil : found
    }
}
