import Foundation
import Observation

/// Which month or year Home shows. Whether it is a month or a year is the person's own setting
/// (`AppSettings.selectedDashboardPeriod`) and is passed in, so there is one place that decides it.
///
/// A year is shown through the month that was chosen in it: going to Year and back lands on the same month.
@MainActor
@Observable
final class DashboardViewModel {
    var selectedMonth: Date
    private let calendar: Calendar
    private var currentMonth: Date

    init(now: Date = .now, calendar: Calendar = .current) {
        self.calendar = calendar
        self.selectedMonth = calendar.monthRange(containing: now).start
        self.currentMonth = calendar.monthRange(containing: now).start
    }

    var range: DateRange { calendar.monthRange(containing: selectedMonth) }

    var monthTitle: String { title(.month) }

    var isCurrentMonth: Bool { range.contains(.now) }

    func range(_ period: DashboardPeriod) -> DateRange {
        switch period {
        case .month: range
        case .year: calendar.yearRange(containing: selectedMonth)
        }
    }

    /// "December 2026", or "2026".
    func title(_ period: DashboardPeriod) -> String {
        switch period {
        case .month: selectedMonth.formatted(style.month(.wide).year())
        case .year: selectedMonth.formatted(style.year())
        }
    }

    /// The titles name the period in the calendar and time zone it was worked out in.
    private var style: Date.FormatStyle { Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone) }

    func isCurrent(_ period: DashboardPeriod, now: Date = .now) -> Bool { range(period).contains(now) }

    /// On Home at midnight on the last day: the new month or year is shown, unless another one was chosen.
    func followToday(_ period: DashboardPeriod = .month, now: Date = .now) {
        let today = calendar.monthRange(containing: now).start
        switch period {
        case .month:
            selectedMonth = calendar.monthFollowing(selectedMonth, from: currentMonth, now: now)
        case .year:
            // The current year with any of its months chosen: at New Year it is the new year. Within the year only a
            // month that was the current one moves on.
            let wasCurrent = range(.year) == calendar.yearRange(containing: currentMonth)
            let isStillCurrent = isCurrent(.year, now: now)
            selectedMonth = wasCurrent && !isStillCurrent ? today : calendar.monthFollowing(selectedMonth, from: currentMonth, now: now)
        }
        currentMonth = today
    }

    func moveMonth(by delta: Int) {
        selectedMonth = calendar.addingMonths(delta, to: range.start)
    }

    /// The period before (-1) or after (1). The same month of another year when a year is shown.
    func move(_ period: DashboardPeriod, by delta: Int) {
        switch period {
        case .month: moveMonth(by: delta)
        case .year:
            let moved = calendar.date(byAdding: .year, value: delta, to: range.start) ?? range.start
            selectedMonth = calendar.monthRange(containing: moved).start
        }
    }

    /// Back to the month, and with it the year, of today.
    func showCurrentPeriod(now: Date = .now) {
        currentMonth = calendar.monthRange(containing: now).start
        selectedMonth = currentMonth
    }

    func summary(records: [TransactionRecord], currencyCode: String, finance: FinanceCalculationService,
                 period: DashboardPeriod = .month) -> PeriodSummary {
        DiagnosticsService.shared.measure(.dashboardLoad) {
            finance.summary(of: records, in: range(period), currencyCode: currencyCode)
        }
    }

    /// The months of the cash flow chart: the six that end with the month shown, or the whole year, first month to last.
    func cashFlow(records: [TransactionRecord], currencyCode: String, finance: FinanceCalculationService,
                  period: DashboardPeriod) -> [MonthlyFlow] {
        switch period {
        case .month: finance.monthlyFlows(records, endingWith: selectedMonth, count: Self.monthsBeforeAMonth, currencyCode: currencyCode)
        case .year: finance.monthlyFlows(records, in: range(.year), currencyCode: currencyCode)
        }
    }

    static let monthsBeforeAMonth = 6

    /// A month's own limits, or a year's limits added up month by month.
    func budgetProgress(budgets: [BudgetRecord], records: [TransactionRecord], calculator: BudgetCalculationService,
                        period: DashboardPeriod, now: Date = .now) -> [BudgetProgress] {
        switch period {
        case .month: calculator.progress(budgets: budgets, records: records, month: range.start)
        case .year: calculator.progress(budgets: budgets, records: records, year: range(.year), now: now)
        }
    }

    /// The first of `items`, newest first, that count in the period. `records` are theirs, in the same order.
    func recent<Item>(_ items: [Item], records: [TransactionRecord], period: DashboardPeriod, limit: Int = 5) -> [Item] {
        let shown = range(period)
        var found: [Item] = []
        for (item, record) in zip(items, records) where shown.contains(record.reportingDate(in: calendar)) {
            guard found.count < limit else { break }
            found.append(item)
        }
        return found
    }
}
