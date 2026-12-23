import Foundation

/// What a typed price would do to one holding, before it is saved. Pure: the same text and holding always give the same
/// answer, and nothing is stored.
struct PriceUpdatePreview: Equatable, Sendable {
    let holding: InvestmentHolding
    let newPriceMinorUnits: Int64

    /// Value and gain at the price stored now.
    var before: InvestmentValuation { InvestmentMath.valuation(holding) }
    /// Value and gain at the typed price. Shares and purchase price are the holding's own.
    var after: InvestmentValuation {
        var h = holding
        h.currentPriceMinorUnits = newPriceMinorUnits
        return InvestmentMath.valuation(h)
    }
    var changeMinorUnits: Int64 { after.currentValueMinorUnits.subtractingClamped(before.currentValueMinorUnits) }
    var isSamePrice: Bool { newPriceMinorUnits == holding.currentPriceMinorUnits }

    /// Ten times the last price or more, or a tenth of it or less: more often a slipped decimal point than the market.
    /// It is only pointed out, never refused.
    var isFarFromLastPrice: Bool {
        let old = holding.currentPriceMinorUnits, new = newPriceMinorUnits
        guard old > 0, new > 0 else { return false }
        return new / 10 >= old || old / 10 >= new
    }
}

/// The price field: empty, not a price yet, or a price with its preview.
enum PriceEntry: Equatable, Sendable {
    case empty
    case invalid(String)
    case price(PriceUpdatePreview)

    static func read(_ text: String, for holding: InvestmentHolding, locale: Locale = .current) -> PriceEntry {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .empty }
        guard let price = CurrencyMath.parseTyped(text, currencyCode: holding.currencyCode, locale: locale), price >= 0 else {
            return .invalid(hint(for: holding.currencyCode))
        }
        return .price(PriceUpdatePreview(holding: holding, newPriceMinorUnits: price))
    }

    var preview: PriceUpdatePreview? {
        if case .price(let p) = self { p } else { nil }
    }

    /// Says how many decimals the holding's currency has.
    static func hint(for currencyCode: String) -> String {
        switch CurrencyMath.exponent(for: currencyCode) {
        case 0: "Enter a price of zero or more, without decimals."
        case let digits: "Enter a price of zero or more, with up to \(digits) decimals."
        }
    }
}
