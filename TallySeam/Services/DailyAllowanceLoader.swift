import Foundation
import SwiftData

/// Daily allowance choices, kept in UserDefaults like other device preferences. They hold choices
/// only (no amounts) and, like all preferences, are not part of backups. Delete All Data resets them.
struct AllowancePreferences: @unchecked Sendable {
    static let rolloverKey = "dailyAllowance.rollover"
    static let includeBillsKey = "dailyAllowance.includeBills"
    static let showOnHomeKey = "dailyAllowance.showOnHome"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var rollover: AllowanceRolloverMode {
        defaults.string(forKey: Self.rolloverKey).flatMap(AllowanceRolloverMode.init(rawValue:)) ?? .off
    }

    func setRollover(_ mode: AllowanceRolloverMode) { defaults.set(mode.rawValue, forKey: Self.rolloverKey) }

    /// Bills still due this month are set aside by default.
    var includeBills: Bool { defaults.object(forKey: Self.includeBillsKey) as? Bool ?? true }

    func setIncludeBills(_ on: Bool) { defaults.set(on, forKey: Self.includeBillsKey) }

    /// Shown on Home by default once there's an overall budget.
    var showOnHome: Bool { defaults.object(forKey: Self.showOnHomeKey) as? Bool ?? true }

    func setShowOnHome(_ on: Bool) { defaults.set(on, forKey: Self.showOnHomeKey) }

    func reset() {
        for key in [Self.rolloverKey, Self.includeBillsKey, Self.showOnHomeKey] { defaults.removeObject(forKey: key) }
    }
}

/// Reads what the allowance needs: budgets, active bills and this month's reserves. Transactions come
/// from the caller (Home already holds them, with split expenses counted as the user's share only).
@MainActor
enum DailyAllowanceLoader {
    static func reports(context: ModelContext, records: [TransactionRecord], preferredCurrency: String, now: Date, calendar: Calendar,
                        preferences: AllowancePreferences) throws -> [DailyAllowanceReport] {
        let budgets = try context.fetch(FetchDescriptor<Budget>()).map(\.record)
        let bills = try context.fetch(FetchDescriptor<RecurringBill>(predicate: #Predicate { $0.isActive })).map(\.allowanceInput)
        let monthKey = SpendingReserveRecord.monthKey(for: now, calendar: calendar)
        let reserves = try SpendingReserveRepository(context: context).reserves(monthKey: monthKey)
        return DailyAllowanceService.reports(records: records, budgets: budgets, bills: bills, reserves: reserves,
                                             preferredCurrency: preferredCurrency, now: now, calendar: calendar,
                                             rollover: preferences.rollover, includeBills: preferences.includeBills)
    }

    /// Every transaction as the user's own share: split expenses count only their part, and money paid
    /// back to them is never income. Confirmed purposes apply as they do for budgets: money moved between the
    /// person's own accounts, lent or invested is not spending, and a loan payment counts in full because it has left
    /// the spending plan (so paying a loan never makes the allowance grow).
    static func personalRecords(context: ModelContext) throws -> [TransactionRecord] {
        let all = try context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record)
        let splits = try context.fetch(FetchDescriptor<TransactionSplit>()).map(\.value)
        let ledger = try context.fetch(FetchDescriptor<SplitLedgerEntry>()).map(\.value)
        return LedgerReporting.reportingRecords(SplitMath.personalRecords(all, splits: splits, ledger: ledger),
                                                ledger: try LiabilityRepository.reportingLedger(context: context), mode: .cashPlan)
    }
}
