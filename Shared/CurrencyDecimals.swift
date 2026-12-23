import Foundation

/// How many decimals each currency's minor unit has (ISO 4217). One table for the app, the widgets and Apple Watch, so an
/// amount means the same everywhere: iOS's own number of decimals for showing a currency isn't always the same (for the
/// Iraqi dinar it is 0, not 3).
enum CurrencyDecimals {
    /// The currencies that don't have 2.
    private static let others: [String: Int] = [
        "JPY": 0, "KRW": 0, "VND": 0, "CLP": 0, "ISK": 0, "UGX": 0,
        "BHD": 3, "KWD": 3, "OMR": 3, "JOD": 3, "TND": 3, "LYD": 3, "IQD": 3,
    ]

    static func count(for code: String) -> Int { others[code.uppercased()] ?? 2 }
}
