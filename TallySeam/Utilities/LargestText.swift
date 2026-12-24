import Foundation

// What changes at the largest text sizes, apart from the views that draw it.

enum ScreenTitleRules {
    /// About as many letters as a large title holds on the narrowest iPhone at the largest text.
    static let longestLargeTitle = 11

    static func fitsLarge(_ title: String, isAccessibilitySize: Bool) -> Bool { !isAccessibilitySize || title.count <= longestLargeTitle }
}

enum ChartMonthWords {
    static func range(_ first: Date, _ last: Date) -> String {
        let a = first.formatted(.dateTime.month(.abbreviated).year()), b = last.formatted(.dateTime.month(.abbreviated).year())
        return a == b ? a : "\(a) to \(b)"
    }
}

/// The size of the amount a person types in Quick Add.
enum AmountTextSize {
    static let usual: CGFloat = 52
    /// The room the type switch, the choices and the keyboard need above and below it.
    static let largest: CGFloat = 88

    /// The usual size, smaller for a long amount, times the text size of the iPhone, and never wider than the row: an amount
    /// that is cut off is worse than a smaller one. `width` is 0 until it is measured.
    static func points(characters: Int, symbol: Int, scale: CGFloat, width: CGFloat) -> CGFloat {
        let base: CGFloat = characters <= 8 ? usual : (characters <= 11 ? 42 : 34)
        // Below the usual text size the amount stays as it is.
        let wanted = min(largest, base * max(1, scale))
        guard scale > 1, width > 0 else { return min(wanted, base) }
        // A digit is about 0.64 of the height wide; the caret and the gap take a little more.
        return max(min(base, 34), min(wanted, (width - 16) / (0.64 * CGFloat(max(1, characters) + symbol))))
    }
}
