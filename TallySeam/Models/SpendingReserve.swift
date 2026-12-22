import Foundation
import SwiftData

/// Money the user sets aside inside one month's budget for something planned ("Birthday dinner",
/// "Car service"). Added in schema 11.0.0 (Momentum Phase 11, Tally Daily Allowance).
///
/// A reserve is **not** a transaction and never counts as spending: totals, budgets, reports and
/// reconciliation read `MoneyTransaction` only. It only lowers the daily allowance until the user
/// removes it (usually once the planned purchase has been recorded as a normal transaction).
@Model
final class SpendingReserve {
    @Attribute(.unique) var id: UUID
    var title: String
    var amountMinorUnits: Int64
    var currencyCode: String
    /// The month it belongs to, as yyyymm (e.g. 202612).
    var monthKey: Int
    var createdAt: Date
    var updatedAt: Date

    init(record r: SpendingReserveRecord) {
        id = r.id
        title = r.title
        amountMinorUnits = r.amountMinorUnits
        currencyCode = r.currencyCode
        monthKey = r.monthKey
        createdAt = r.createdAt
        updatedAt = r.updatedAt
    }

    var record: SpendingReserveRecord {
        SpendingReserveRecord(id: id, title: title, amountMinorUnits: amountMinorUnits, currencyCode: currencyCode, monthKey: monthKey,
                              createdAt: createdAt, updatedAt: updatedAt)
    }

    func apply(_ r: SpendingReserveRecord) {
        title = r.title
        amountMinorUnits = r.amountMinorUnits
        currencyCode = r.currencyCode
        monthKey = r.monthKey
        updatedAt = r.updatedAt
    }
}

/// Value snapshot of a `SpendingReserve`, also its backup form.
struct SpendingReserveRecord: Codable, Hashable, Sendable, Identifiable {
    static let maximumTitleLength = 60
    /// Across all months. Far more than anyone sets aside, and it keeps a hostile backup small.
    static let maximumReserves = 1_000

    var id: UUID
    var title: String
    var amountMinorUnits: Int64
    var currencyCode: String
    var monthKey: Int
    var createdAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(), title: String, amountMinorUnits: Int64, currencyCode: String, monthKey: Int, createdAt: Date, updatedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.amountMinorUnits = amountMinorUnits
        self.currencyCode = currencyCode
        self.monthKey = monthKey
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    static func monthKey(for date: Date, calendar: Calendar) -> Int {
        let c = calendar.forStoredYears.dateComponents([.year, .month], from: date)
        return (c.year ?? 1970) * 100 + (c.month ?? 1)
    }

    static func isValidMonthKey(_ key: Int) -> Bool {
        (1...12).contains(key % 100) && (190_001...999_912).contains(key)
    }
}

enum SpendingReserveError: Error, Equatable, LocalizedError {
    case missingTitle
    case titleTooLong
    case invalidAmount
    case invalidCurrency
    case invalidMonth
    case tooMany
    case notFound

    var errorDescription: String? {
        switch self {
        case .missingTitle: "Give it a name, such as \u{201C}Birthday dinner\u{201D}."
        case .titleTooLong: "Use a name of up to \(SpendingReserveRecord.maximumTitleLength) characters."
        case .invalidAmount: "Enter an amount greater than zero."
        case .invalidCurrency: "Choose a currency."
        case .invalidMonth: "This month can't be used."
        case .tooMany: "You've reached the most amounts TallySeam keeps set aside. Remove some you no longer need."
        case .notFound: "This amount set aside no longer exists."
        }
    }
}

enum SpendingReserveRules {
    static func validate(_ r: SpendingReserveRecord) throws {
        let title = r.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw SpendingReserveError.missingTitle }
        guard title.count <= SpendingReserveRecord.maximumTitleLength else { throw SpendingReserveError.titleTooLong }
        guard r.amountMinorUnits > 0, r.amountMinorUnits <= CurrencyMath.maximumMinorUnits else { throw SpendingReserveError.invalidAmount }
        guard r.currencyCode.count == 3, r.currencyCode.allSatisfy({ $0.isASCII && $0.isUppercase }) else {
            throw SpendingReserveError.invalidCurrency
        }
        guard SpendingReserveRecord.isValidMonthKey(r.monthKey) else { throw SpendingReserveError.invalidMonth }
    }
}
