import Foundation

/// Money helpers. Stored amounts are Int64 minor units; Decimal is used for any conversion.
/// Binary floating point is never used for money.
enum CurrencyMath {
    static let defaultCode = "USD"
    static let supportedCodes = ["USD", "EUR", "GBP", "CAD", "AUD", "INR", "JPY"]

    /// The currency of the iPhone's region, when TallySeam has it.
    static func regionCode(_ locale: Locale = .current) -> String? {
        locale.currency.map(\.identifier).flatMap { supportedCodes.contains($0) ? $0 : nil }
    }

    /// What a new installation starts with: the region's currency, and US dollars only when TallySeam doesn't have it.
    static func startingCode(_ locale: Locale = .current) -> String { regionCode(locale) ?? defaultCode }

    /// The picker list, plus `code` when it isn't one of them (a KWD amount read from a screenshot, for
    /// example), so an entry never shows a blank currency or loses it.
    static func choices(including code: String) -> [String] {
        supportedCodes.contains(code) || code.isEmpty ? supportedCodes : supportedCodes + [code]
    }

    /// ISO 4217 minor-unit exponents (Shared/CurrencyDecimals.swift, the same table the widgets use).
    static func exponent(for code: String) -> Int { CurrencyDecimals.count(for: code) }

    static func decimal(fromMinorUnits minor: Int64, currencyCode: String) -> Decimal {
        Decimal(minor) / pow(Decimal(10), exponent(for: currencyCode))
    }

    /// Converts a decimal amount to minor units, rounding half away from zero.
    /// Returns nil if the magnitude is above `maximumMinorUnits`, so every typed, imported or
    /// parsed amount stays far from the Int64 limits.
    static func minorUnits(from value: Decimal, currencyCode: String) -> Int64? {
        guard !value.isNaN else { return nil }
        var scaled = value * pow(Decimal(10), exponent(for: currencyCode))
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        let n = NSDecimalNumber(decimal: rounded)
        guard n.compare(NSDecimalNumber(value: maximumMinorUnits)) != .orderedDescending,
              n.compare(NSDecimalNumber(value: -maximumMinorUnits)) != .orderedAscending else { return nil }
        return n.int64Value
    }

    /// Parses user-typed amounts such as "12.50", "1,234.56", "1.234,56" or "12,5".
    /// Returns nil for empty input, negative signs, non-numeric text, or more fraction
    /// digits than the currency allows. One separator followed by exactly 3 digits is grouping only
    /// when 1 to 3 digits without a leading zero come before it: "1.234" for USD is 1234.00, but
    /// "0.125", ".125" and "1234.567" are rejected.
    static func parse(_ text: String, currencyCode: String) -> Int64? {
        // "١٢٣٤٫٥٦" is 1234.56. Digits of another script used to be dropped, or refused as if nothing was typed.
        guard let trimmed = NumberText.western(text, fractionDigits: exponent(for: currencyCode))?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        // Any minus sign, including the typographic ones that Numbers, Notes and bank apps paste ("−5.00"),
        // makes the amount negative, which an amount field never takes. They were dropped, so "−5" read as 5.00.
        guard !trimmed.contains(where: { minusSigns.contains($0) }) else { return nil }
        let s = trimmed.filter { ($0.isASCII && $0.isNumber) || $0 == "." || $0 == "," }
        guard s.contains(where: { $0.isNumber }) else { return nil }
        let exp = exponent(for: currencyCode)

        var decimalSeparator: Character?
        let lastDot = s.lastIndex(of: "."), lastComma = s.lastIndex(of: ",")
        if let d = lastDot, let c = lastComma {
            decimalSeparator = d > c ? "." : ","
        } else if let sep = lastDot ?? lastComma {
            let sepChar = s[sep]
            let occurrences = s.filter { $0 == sepChar }.count
            let fractionDigits = s.distance(from: s.index(after: sep), to: s.endIndex)
            if occurrences == 1 {
                // "0.125" or "1234.567" can't be thousands grouping, so keep the separator as decimal.
                let integerDigits = s[s.startIndex..<sep]
                let looksGrouped = fractionDigits == 3 && exp != 3
                    && (1...3).contains(integerDigits.count) && integerDigits.first != "0"
                if !looksGrouped { decimalSeparator = sepChar }
            }
        }

        // Keep digits; convert only the final decimal separator to "."; drop grouping separators.
        var normalized = ""
        let decimalIndex = decimalSeparator.flatMap { s.lastIndex(of: $0) }
        // Separators before the decimal point must be real digit grouping ("1,234,567" or the Indian
        // "1,23,456"), so a slip such as "6.1.0" is rejected instead of being read as 610.00.
        let integerPart = decimalIndex.map { s[s.startIndex..<$0] } ?? s[...]
        if integerPart.contains(where: { $0 == "." || $0 == "," }) && !isWellFormedGrouping(integerPart) { return nil }
        for i in s.indices {
            if i == decimalIndex { normalized.append(".") }
            else if s[i].isNumber { normalized.append(s[i]) }
        }
        if let dot = normalized.firstIndex(of: ".") {
            let frac = normalized.distance(from: normalized.index(after: dot), to: normalized.endIndex)
            if frac > exp { return nil }
        }
        if normalized.hasSuffix(".") { normalized.removeLast() }
        guard !normalized.isEmpty,
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return minorUnits(from: value, currencyCode: currencyCode)
    }

    /// Parses an amount a person typed into an amount field. Stricter than `parse`, which also reads imported
    /// text: any letter is refused (so "1e5" is never read as 15), and one separator followed by exactly three
    /// digits is refused when that separator is the locale's decimal separator, because it is a typing slip
    /// as likely as digit grouping ("12.345" in the US is never saved as 12,345.00). In a locale whose decimal
    /// separator is a comma, "1.234" is still 1,234. Currencies with three decimals (KWD) read it as decimals.
    static func parseTyped(_ text: String, currencyCode: String, locale: Locale = .current) -> Int64? {
        // Letters, and brackets (accounting notation for a negative amount), are refused.
        guard !text.contains(where: { $0.isLetter || $0 == "(" || $0 == ")" }) else { return nil }
        if isAmbiguousThreeDigitDecimal(text, currencyCode: currencyCode, locale: locale) { return nil }
        return parse(text, currencyCode: currencyCode)
    }

    /// True for typed text such as "12.345" (US) or "12,345" (Germany): a single separator that is the locale's
    /// decimal separator, followed by exactly three digits, in a currency without three decimals.
    static func isAmbiguousThreeDigitDecimal(_ text: String, currencyCode: String, locale: Locale = .current) -> Bool {
        guard exponent(for: currencyCode) != 3, var decimal = locale.decimalSeparator?.first else { return false }
        // "٫" can't mean anything else. Where it is the separator, a point typed instead of it is meant as one.
        guard !text.contains(NumberText.decimalSeparator), let text = NumberText.western(text, fractionDigits: 3) else { return false }
        if decimal == NumberText.decimalSeparator { decimal = "." }
        let s = text.filter { ($0.isASCII && $0.isNumber) || $0 == "." || $0 == "," }
        let separators = s.filter { $0 == "." || $0 == "," }
        guard separators.count == 1, separators.first == decimal, let index = s.firstIndex(of: decimal) else { return false }
        let fraction = s[s.index(after: index)...]
        let whole = s[..<index]
        return fraction.count == 3 && (1...3).contains(whole.count) && whole.first != "0"
    }

    /// "-" and the other dashes and minus signs a pasted amount can carry.
    static let minusSigns: Set<Character> = ["-", "\u{2212}", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{FE63}", "\u{FF0D}"]

    /// Digit groups split by one kind of separator: a first group of 1 to 3 digits, then groups of exactly
    /// 3 ("12,345,678"), or the Indian form with groups of 2 and a final group of 3 ("1,23,45,678").
    private static func isWellFormedGrouping(_ part: Substring) -> Bool {
        let separators = Set(part.filter { $0 == "." || $0 == "," })
        guard separators.count == 1, let separator = separators.first else { return false }
        let groups = part.split(separator: separator, omittingEmptySubsequences: false).map(\.count)
        guard groups.count > 1, let first = groups.first, (1...3).contains(first) else { return false }
        let rest = groups.dropFirst()
        if rest.allSatisfy({ $0 == 3 }) { return true }
        return first <= 2 && rest.last == 3 && rest.dropLast().allSatisfy { $0 == 2 }
    }

    /// Double for chart plotting ONLY. Never use for arithmetic or stored values.
    static func plotValue(_ minor: Int64, currencyCode: String) -> Double {
        NSDecimalNumber(decimal: decimal(fromMinorUnits: minor, currencyCode: currencyCode)).doubleValue
    }

    static func format(_ minor: Int64, currencyCode: String, locale: Locale = .current) -> String {
        decimal(fromMinorUnits: minor, currencyCode: currencyCode)
            .formatted(.currency(code: currencyCode).locale(locale))
    }
}
