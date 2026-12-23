import Foundation

/// What Home says about a month or a year. No sentence here holds an amount, and none tells more than the screen
/// does while income is hidden.
struct DashboardPeriodText {
    var period: DashboardPeriod
    /// "December 2026", or "2026".
    var title: String
    var isCurrent: Bool
    var hidesIncome = false
    var calendar: Calendar = .current

    // MARK: The selector

    var previous: String { period == .month ? "Previous month" : "Previous year" }
    var next: String { period == .month ? "Next month" : "Next year" }
    var back: String { period == .month ? "This Month" : "This Year" }

    // MARK: Cash flow

    /// Which months the chart holds, and what the empty ones at its end are.
    func cashFlowCaption(_ flows: [MonthlyFlow], notYet: Set<Date>) -> String {
        var parts = ["\(hidesIncome ? "Expenses" : "Income and expenses"), \(months(flows))."]
        if hidesIncome { parts.append("Income is hidden.") }
        if !notYet.isEmpty { parts.append("Months still to come stay empty until something is recorded in them.") }
        // A single short phrase stands without its full stop.
        return parts.count == 1 ? String(parts[0].dropLast()) : parts.joined(separator: " ")
    }

    /// Whether there is something to draw. Hidden income doesn't count, and `noCashFlow` doesn't mention it.
    func showsCashFlow(_ flows: [MonthlyFlow]) -> Bool {
        flows.contains { $0.expenseMinorUnits != 0 || (!hidesIncome && $0.incomeMinorUnits != 0) }
    }

    func noCashFlow(_ flows: [MonthlyFlow]) -> String {
        let nothing = hidesIncome ? "No expenses" : "No income or expenses"
        guard period == .month else { return "\(nothing) recorded for \(title)." }
        return isCurrent ? "\(nothing) in the last \(flows.count) months." : "\(nothing) in the \(months(flows))."
    }

    private func months(_ flows: [MonthlyFlow]) -> String {
        guard period == .year, let first = flows.first, let last = flows.last else {
            return isCurrent ? "last \(flows.count) months" : "\(flows.count) months to \(title)"
        }
        return "\(name(first.monthStart)) to \(name(last.monthStart)) \(title)"
    }

    private func name(_ month: Date) -> String {
        month.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.wide))
    }

    /// The months at the end of the chart that haven't started and have nothing to show. A month to come that already
    /// has something recorded is a month like the others. While income is hidden only expenses count, or a month would
    /// tell that income is planned in it.
    static func notYet(_ flows: [MonthlyFlow], now: Date, hidesIncome: Bool) -> Set<Date> {
        Set(flows.filter { $0.monthStart > now && $0.expenseMinorUnits == 0 && (hidesIncome || $0.incomeMinorUnits == 0) }.map(\.monthStart))
    }

    // MARK: Budgets

    /// How a year's budgets are worked out. A month's need no explanation.
    func budgetNote(now: Date) -> String? {
        guard period == .year else { return nil }
        return isCurrent ? "Monthly limits added up through \(name(now)), from the month each budget began."
                         : "Monthly limits added up, from the month each budget began."
    }

    // MARK: Other currencies

    static func otherCurrencies(_ count: Int) -> String {
        count == 1 ? "1 transaction in another currency is not included." : "\(count) transactions in other currencies are not included."
    }
}
