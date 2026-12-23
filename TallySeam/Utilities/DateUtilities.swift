import Foundation

/// Start-inclusive, end-exclusive date range. (Foundation's DateInterval.contains is end-inclusive,
/// which would double-count midnight on month boundaries, so it is deliberately not used.)
struct DateRange: Hashable, Sendable {
    let start: Date
    let end: Date
    func contains(_ date: Date) -> Bool { date >= start && date < end }
}

extension Calendar {
    /// The month a screen shows after the day may have changed: the new month when it was on the one that was
    /// current, or the same one when the person had chosen another.
    func monthFollowing(_ shown: Date, from current: Date, now: Date) -> Date {
        monthRange(containing: shown).start == monthRange(containing: current).start ? monthRange(containing: now).start : shown
    }

    /// The Gregorian calendar in this calendar's time zone, for year and month numbers that are stored, exported or
    /// read from text. An iPhone can be set to the Buddhist or Japanese calendar, whose year for 2026 is 2569 or 8.
    var forStoredYears: Calendar {
        guard identifier != .gregorian else { return self }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.locale = locale
        return c
    }

    func monthRange(containing date: Date) -> DateRange {
        // The interval's own end: where clocks change at midnight, a month added to the start is an hour off.
        if let i = dateInterval(of: .month, for: date) { return DateRange(start: i.start, end: i.end) }
        let start = startOfDay(for: date)
        let end = self.date(byAdding: .month, value: 1, to: start) ?? start
        return DateRange(start: start, end: end)
    }

    /// The year holding `date`, January to December. Calendars whose months are the Gregorian ones (Buddhist, Japanese)
    /// use the Gregorian year, so a year is never cut short where an era begins; others use their own.
    func yearRange(containing date: Date) -> DateRange {
        let gregorian = forStoredYears
        let years = gregorian.monthRange(containing: date) == monthRange(containing: date) ? gregorian : self
        if let i = years.dateInterval(of: .year, for: date) { return DateRange(start: i.start, end: i.end) }
        let start = startOfDay(for: date)
        return DateRange(start: start, end: self.date(byAdding: .year, value: 1, to: start) ?? start)
    }

    /// The calendar months a range touches, first to last.
    func months(in range: DateRange) -> [DateRange] {
        var months: [DateRange] = []
        var month = monthRange(containing: range.start)
        while month.start < range.end {
            months.append(month)
            guard month.end > month.start else { break }
            month = monthRange(containing: month.end)
        }
        return months
    }

    func dayRange(containing date: Date) -> DateRange {
        if let i = dateInterval(of: .day, for: date) { return DateRange(start: i.start, end: i.end) }
        let start = startOfDay(for: date)
        return DateRange(start: start, end: self.date(byAdding: .day, value: 1, to: start) ?? start)
    }

    /// From January 1 of the current year through the end of today.
    func yearToDateRange(now: Date) -> DateRange {
        let start = dateInterval(of: .year, for: now)?.start ?? startOfDay(for: now)
        return DateRange(start: start, end: dayRange(containing: now).end)
    }

    /// Whole days from `from` through `through` (inclusive), normalized so start ≤ end.
    func range(fromDay from: Date, throughDay through: Date) -> DateRange {
        let a = startOfDay(for: min(from, through))
        return DateRange(start: a, end: dayRange(containing: max(from, through)).end)
    }

    func addingMonths(_ months: Int, to date: Date) -> Date {
        self.date(byAdding: .month, value: months, to: date) ?? date
    }
}
