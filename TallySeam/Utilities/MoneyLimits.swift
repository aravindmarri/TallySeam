import Foundation

// Amount limits and arithmetic that never traps.
//
// New amounts are capped where they enter the app (typing, CSV, statements, receipts, backups),
// so one amount is at most `maximumMinorUnits`. Totals over many rows, and rows stored before the
// cap existed, use the clamped helpers below: a sum that would overflow stops at ±Int64.max
// instead of crashing the app. They never return Int64.min, so negating or taking the magnitude
// of a result is always safe.

extension CurrencyMath {
    /// The largest amount the app accepts: 10^13 minor units (100 billion in a two-decimal
    /// currency). It is below 2^53, so chart values and Decimal conversions stay exact.
    static let maximumMinorUnits: Int64 = 10_000_000_000_000

    /// True when `minor` is within ±`maximumMinorUnits`.
    static func isWithinLimit(_ minor: Int64) -> Bool {
        minor >= -maximumMinorUnits && minor <= maximumMinorUnits
    }

    /// For amounts that are never negative: clamps a stored value into 0...maximumMinorUnits.
    static func clampedAmount(_ minor: Int64) -> Int64 {
        Swift.min(Swift.max(minor, 0), maximumMinorUnits)
    }
}

extension Int64 {
    /// `self + other`, stopping at ±Int64.max instead of trapping.
    func addingClamped(_ other: Int64) -> Int64 {
        let (result, overflow) = addingReportingOverflow(other)
        if overflow { return other < 0 ? -Int64.max : Int64.max }
        return result == Int64.min ? -Int64.max : result
    }

    /// `self - other`, stopping at ±Int64.max instead of trapping.
    func subtractingClamped(_ other: Int64) -> Int64 {
        let (result, overflow) = subtractingReportingOverflow(other)
        if overflow { return other > 0 ? -Int64.max : Int64.max }
        return result == Int64.min ? -Int64.max : result
    }

    /// `self * other`, stopping at ±Int64.max instead of trapping.
    func multipliedClamped(by other: Int64) -> Int64 {
        let (result, overflow) = multipliedReportingOverflow(by: other)
        if overflow { return (self < 0) != (other < 0) ? -Int64.max : Int64.max }
        return result == Int64.min ? -Int64.max : result
    }

    /// The magnitude as Int64; Int64.min gives Int64.max instead of trapping like `abs`.
    var magnitudeClamped: Int64 {
        self == Int64.min ? Int64.max : (self < 0 ? -self : self)
    }
}

extension Sequence where Element == Int64 {
    /// The sum, stopping at ±Int64.max instead of trapping.
    func clampedSum() -> Int64 { reduce(0) { $0.addingClamped($1) } }
}
