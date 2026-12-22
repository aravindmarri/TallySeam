import Foundation

enum SubscriptionMath {
    /// Is this the Subscriptions category? Matched by its icon so renaming it keeps working.
    static func isSubscriptionCategory(name: String, symbol: String, kind: CategoryKind) -> Bool {
        kind == .expense && (symbol == "repeat.circle.fill" || MerchantName.normalize(name) == "subscriptions")
    }

    /// Keywords in a merchant or bill name that suggest a subscription type (by default type name).
    static let keywords: [(type: String, words: [String])] = [
        ("Gym & Fitness", ["planet fitness", "la fitness", "anytime fitness", "gold s gym", "24 hour fitness", "crunch", "equinox",
                           "orangetheory", "ymca", "gym", "fitness", "yoga", "peloton", "badminton"]),
        ("Streaming", ["netflix", "spotify", "hulu", "disney", "hbo", "max com", "youtube premium", "youtube tv", "paramount",
                       "peacock", "apple tv", "apple music", "prime video", "crunchyroll", "audible", "sling"]),
        ("Car", ["progressive", "geico", "state farm", "allstate", "car wash", "auto pay", "toyota financial", "honda financial",
                 "ally auto", "tesla", "sirius", "carwash", "parking", "spothero", "toll"]),
        ("Phone & Internet", ["verizon", "t mobile", "tmobile", "at t", "mint mobile", "visible", "xfinity", "comcast", "spectrum",
                              "cox", "google fi", "cricket"]),
        ("Software & Apps", ["openai", "chatgpt", "icloud", "apple com bill", "google storage", "google one", "microsoft", "adobe",
                             "dropbox", "github", "notion", "claude", "anthropic", "canva", "1password"]),
        ("News & Memberships", ["walmart", "costco", "sam s club", "amazon prime", "prime membership", "nytimes", "new york times",
                                "wsj", "medium", "patreon", "linkedin", "membership"]),
    ]

    /// The default type a name suggests, or nil. Whole-word match on the normalized name.
    static func suggestedTypeName(for text: String) -> String? {
        let n = " " + MerchantName.normalize(text.replacingOccurrences(of: "*", with: " ").replacingOccurrences(of: "'", with: " ")) + " "
        for entry in keywords where entry.words.contains(where: { n.contains(" \($0) ") }) { return entry.type }
        return nil
    }

    /// A bill's cost per month in minor units, rounded half away from zero. Nil when the amount varies.
    /// Stops at ±Int64.max instead of wrapping for an out-of-range stored amount.
    static func monthlyAmount(expected: Int64?, rule: RecurrenceRule, customDays: Int?) -> Int64? {
        guard let expected else { return nil }
        let perMonth: Decimal
        switch rule {
        case .once: return nil
        case .monthly: return expected
        case .yearly: perMonth = Decimal(expected) / 12
        case .weekly: perMonth = Decimal(expected) * 52 / 12
        case .custom:
            guard let d = customDays, d > 0 else { return nil }
            perMonth = Decimal(expected) * 365 / Decimal(d) / 12
        }
        var v = perMonth, r = Decimal()
        NSDecimalRound(&r, &v, 0, .plain)
        let n = NSDecimalNumber(decimal: r)
        if n.compare(NSDecimalNumber(value: Int64.max)) == .orderedDescending { return Int64.max }
        if n.compare(NSDecimalNumber(value: -Int64.max)) == .orderedAscending { return -Int64.max }
        return n.int64Value
    }

    /// Twelve months of a monthly amount, stopping at ±Int64.max instead of trapping.
    static func yearly(_ monthly: Int64) -> Int64 { monthly.multipliedClamped(by: 12) }

    /// A bill's cost per year in minor units, worked out from the expected amount and rounded once,
    /// so a yearly bill shows exactly what was entered. Nil when the amount varies.
    /// Stops at ±Int64.max instead of wrapping for an out-of-range stored amount.
    static func yearlyAmount(expected: Int64?, rule: RecurrenceRule, customDays: Int?) -> Int64? {
        guard let expected else { return nil }
        let perYear: Decimal
        switch rule {
        case .once: return nil
        case .yearly: return expected
        case .monthly: return expected.multipliedClamped(by: 12)
        case .weekly: return expected.multipliedClamped(by: 52)
        case .custom:
            guard let d = customDays, d > 0 else { return nil }
            perYear = Decimal(expected) * 365 / Decimal(d)
        }
        var v = perYear, r = Decimal()
        NSDecimalRound(&r, &v, 0, .plain)
        let n = NSDecimalNumber(decimal: r)
        if n.compare(NSDecimalNumber(value: Int64.max)) == .orderedDescending { return Int64.max }
        if n.compare(NSDecimalNumber(value: -Int64.max)) == .orderedAscending { return -Int64.max }
        return n.int64Value
    }
}
