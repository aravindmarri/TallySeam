import Foundation

// Money Wrapped (Momentum Phase 17): a short story of a week, a month or the year so far, told only from the user's
// own records. Every figure is a count or a sum of recorded entries in one currency; nothing is estimated, scored or
// written by a model. The share card leaves out amounts, categories and merchants unless the user adds them.

enum WrappedPeriod: String, CaseIterable, Identifiable, Sendable {
    case week, month, year

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week: "Last Week"
        case .month: "Last Month"
        case .year: "This Year"
        }
    }
}

struct WrappedInput: Sendable {
    var records: [TransactionRecord]
    var categoryNames: [UUID: String]
    /// Days reviewed at least once in Daily Tally.
    var reviewedDays: Set<DayKey>
    var contributions: [GoalContributionRecord]
    var goalCurrencies: [UUID: String]
    var currencyCode: String
    var now: Date
    var calendar: Calendar
}

struct WrappedCategory: Equatable, Sendable {
    var name: String
    var amountMinorUnits: Int64
    /// Whole percent of the period's spending, rounded down.
    var sharePercent: Int
}

struct WrappedDay: Equatable, Sendable {
    var date: Date
    var amountMinorUnits: Int64
}

struct WrappedMerchant: Equatable, Sendable {
    var name: String
    var count: Int
}

struct WrappedStory: Equatable, Sendable {
    var period: WrappedPeriod
    var range: DateRange
    /// False for "this year", which is still going.
    var isComplete: Bool
    var currencyCode: String
    /// Income and expenses recorded in the period, in every currency.
    var entryCount = 0
    /// Days in the period (up to today) with at least one entry.
    var activeDays = 0
    /// Days in the period up to today.
    var elapsedDays = 0
    var spentMinorUnits: Int64 = 0
    var incomeMinorUnits: Int64 = 0
    /// Spending in the period before, when it had any.
    var previousSpentMinorUnits: Int64?
    /// Whole percent change in spending from the period before, rounded toward zero. nil without a period before.
    var spendingChangePercent: Int?
    var topCategory: WrappedCategory?
    var categoriesUsed = 0
    var biggestDay: WrappedDay?
    /// Elapsed days without an expense in this currency.
    var noSpendDays = 0
    /// The merchant recorded most often (at least twice). Shown in the story only, never on the share card.
    var topMerchant: WrappedMerchant?
    var reviewedDays = 0
    var longestReviewRun = 0
    /// Net amount put toward savings goals in this currency.
    var savedTowardGoalsMinorUnits: Int64 = 0
    /// Entries in other currencies: counted, never added to the amounts.
    var otherCurrencyEntries = 0

    var hasData: Bool { entryCount > 0 || reviewedDays > 0 }
    var netMinorUnits: Int64 { incomeMinorUnits.subtractingClamped(spentMinorUnits) }
}

enum MoneyWrappedService {
    /// The period's dates: the last full week or month, or this year from January 1 to the end of today.
    static func range(_ period: WrappedPeriod, now: Date, calendar: Calendar) -> DateRange {
        switch period {
        case .week:
            let thisWeek = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? calendar.startOfDay(for: now)
            let start = calendar.date(byAdding: .day, value: -7, to: thisWeek) ?? thisWeek
            return DateRange(start: start, end: thisWeek)
        case .month:
            let thisMonth = calendar.monthRange(containing: now).start
            let start = calendar.date(byAdding: .month, value: -1, to: thisMonth) ?? thisMonth
            return DateRange(start: start, end: thisMonth)
        case .year:
            let start = calendar.dateInterval(of: .year, for: now)?.start ?? calendar.startOfDay(for: now)
            return DateRange(start: start, end: calendar.dayRange(containing: now).end)
        }
    }

    /// The same span just before: the week or month before, or last year up to the same day.
    static func previousRange(_ period: WrappedPeriod, range: DateRange, calendar: Calendar) -> DateRange {
        switch period {
        case .week:
            return DateRange(start: calendar.date(byAdding: .day, value: -7, to: range.start) ?? range.start, end: range.start)
        case .month:
            return DateRange(start: calendar.date(byAdding: .month, value: -1, to: range.start) ?? range.start, end: range.start)
        case .year:
            return DateRange(start: calendar.date(byAdding: .year, value: -1, to: range.start) ?? range.start,
                             end: sameDayLastYear(range.end, calendar: calendar) ?? range.start)
        }
    }

    /// The end of the same calendar day a year earlier. `end` is the start of the day after it, so February 28 of a leap
    /// year (end February 29) compares through February 28, not 27.
    private static func sameDayLastYear(_ end: Date, calendar: Calendar) -> Date? {
        guard let lastDay = calendar.date(byAdding: .day, value: -1, to: end), let earlier = calendar.date(byAdding: .year, value: -1, to: lastDay) else { return nil }
        return calendar.dayRange(containing: earlier).end
    }

    static func story(_ period: WrappedPeriod, input: WrappedInput) -> WrappedStory {
        let calendar = input.calendar
        let range = Self.range(period, now: input.now, calendar: calendar)
        let code = input.currencyCode
        var s = WrappedStory(period: period, range: range, isComplete: period != .year, currencyCode: code)

        let elapsedEnd = min(range.end, calendar.dayRange(containing: input.now).end)
        let firstDay = DayKey(range.start, calendar: calendar)
        let lastDay = DayKey(elapsedEnd.addingTimeInterval(-1), calendar: calendar)
        s.elapsedDays = max(0, firstDay.days(to: lastDay) + 1)

        var activeDays = Set<DayKey>()
        var spendDays = Set<DayKey>()
        var byDay: [DayKey: (Date, Int64)] = [:]
        var byCategory: [UUID: Int64] = [:]
        var merchants: [String: (name: String, count: Int)] = [:]
        for r in input.records where r.transactionType == .income || r.transactionType == .expense {
            let date = r.reportingDate(in: calendar)
            guard range.contains(date) else { continue }
            s.entryCount += 1
            let day = DayKey(r.transactionDate, calendar: calendar)
            activeDays.insert(day)
            guard r.currencyCode == code else { s.otherCurrencyEntries += 1; continue }
            let signed = r.clampedSignedMinorUnits
            if r.transactionType == .income {
                s.incomeMinorUnits = s.incomeMinorUnits.addingClamped(signed)
                continue
            }
            s.spentMinorUnits = s.spentMinorUnits.addingClamped(signed)
            if !r.isRefund { spendDays.insert(day) }
            let current = byDay[day]?.1 ?? 0
            byDay[day] = (calendar.startOfDay(for: r.transactionDate), current.addingClamped(signed))
            if let c = r.categoryId { byCategory[c] = (byCategory[c] ?? 0).addingClamped(signed) }
            if let m = r.merchant?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty, !r.isRefund {
                let key = m.lowercased()
                merchants[key] = (merchants[key]?.name ?? m, (merchants[key]?.count ?? 0) + 1)
            }
        }
        s.activeDays = activeDays.filter { $0 >= firstDay && $0 <= lastDay }.count
        s.noSpendDays = max(0, s.elapsedDays - spendDays.filter { $0 >= firstDay && $0 <= lastDay }.count)

        // Top category: the largest positive total with a known name; ties by name.
        let named = byCategory.compactMap { id, total -> (String, Int64)? in
            guard total > 0, let name = input.categoryNames[id] else { return nil }
            return (name, total)
        }
        s.categoriesUsed = named.count
        if let top = named.max(by: { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 > $1.0 }), s.spentMinorUnits > 0 {
            let share = Int((Decimal(top.1) / Decimal(s.spentMinorUnits) * 100 as NSDecimalNumber).doubleValue.rounded(.down))
            s.topCategory = WrappedCategory(name: top.0, amountMinorUnits: top.1, sharePercent: min(100, max(0, share)))
        }
        if let big = byDay.max(by: { $0.value.1 != $1.value.1 ? $0.value.1 < $1.value.1 : $0.key > $1.key }), big.value.1 > 0 {
            s.biggestDay = WrappedDay(date: big.value.0, amountMinorUnits: big.value.1)
        }
        if let m = merchants.values.max(by: { $0.count != $1.count ? $0.count < $1.count : $0.name > $1.name }), m.count >= 2 {
            s.topMerchant = WrappedMerchant(name: m.name, count: m.count)
        }

        // The period before, for a comparison only when it has spending.
        let before = Self.previousRange(period, range: range, calendar: calendar)
        let previous = input.records.filter {
            $0.transactionType == .expense && $0.currencyCode == code && before.contains($0.reportingDate(in: calendar))
        }
        if !previous.isEmpty {
            let total = previous.map(\.clampedSignedMinorUnits).clampedSum()
            s.previousSpentMinorUnits = total
            if total > 0 {
                let change = (Decimal(s.spentMinorUnits) - Decimal(total)) / Decimal(total) * 100
                s.spendingChangePercent = Int((change as NSDecimalNumber).doubleValue.rounded(.towardZero))
            }
        }

        // Daily Tally: days reviewed and the longest run of reviewed days in a row.
        let reviewed = input.reviewedDays.filter { $0 >= firstDay && $0 <= lastDay }.sorted()
        s.reviewedDays = reviewed.count
        var run = 0
        var previousDay: DayKey?
        for d in reviewed {
            run = previousDay.map { $0.adding(days: 1) == d } == true ? run + 1 : 1
            s.longestReviewRun = max(s.longestReviewRun, run)
            previousDay = d
        }

        s.savedTowardGoalsMinorUnits = input.contributions
            .filter { input.goalCurrencies[$0.goalId] == code && range.contains($0.date) }
            .map(\.amountMinorUnits).clampedSum()
        return s
    }

    // MARK: Share card

    struct ShareOptions: Equatable, Sendable {
        var includeAmounts = false
        var includeTopCategory = false
        /// "Shared by …" at the foot of the card.
        var name: String?
    }

    /// The lines on the share card. Without the options: habits only (entries, active days, reviewed days, no-spend
    /// days). Never a merchant, a note, an account or a transaction.
    static func shareLines(_ s: WrappedStory, options: ShareOptions, format: (Int64, String) -> String) -> [String] {
        var lines: [String] = []
        lines.append(s.entryCount == 1 ? "1 entry recorded" : "\(s.entryCount) entries recorded")
        lines.append("Recorded something on \(s.activeDays) of \(s.elapsedDays) days")
        if s.reviewedDays > 0 {
            lines.append(s.reviewedDays == 1 ? "1 day reviewed" : "\(s.reviewedDays) days reviewed")
        }
        if s.noSpendDays > 0 {
            lines.append(s.noSpendDays == 1 ? "1 no-spend day" : "\(s.noSpendDays) no-spend days")
        }
        if options.includeTopCategory, let top = s.topCategory {
            lines.append("Most spent on \(top.name)")
        }
        if options.includeAmounts {
            lines.append("Spent \(format(s.spentMinorUnits, s.currencyCode))")
            if s.savedTowardGoalsMinorUnits > 0 {
                lines.append("Put \(format(s.savedTowardGoalsMinorUnits, s.currencyCode)) toward goals")
            }
        }
        return lines
    }

    static func title(_ s: WrappedStory, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        switch s.period {
        case .week:
            let last = s.range.end.addingTimeInterval(-1)
            return "Week of \(s.range.start.formatted(style.month(.abbreviated).day())) to \(last.formatted(style.month(.abbreviated).day()))"
        case .month:
            return s.range.start.formatted(style.month(.wide).year())
        case .year:
            return "\(s.range.start.formatted(style.year())) so far"
        }
    }
}
