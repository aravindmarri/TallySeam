import SwiftUI

/// Words for a currency's totals. Each currency on its own line; never added together.
enum DailyTotalsText {
    /// `hidesIncome` leaves the income out: Home shows this line, and income can be hidden there.
    static func compact(_ t: DailyCurrencyTotals, hidesIncome: Bool = false) -> String {
        var parts: [String] = []
        if t.spentMinorUnits > 0 || t.refundMinorUnits > 0 {
            parts.append("Spent " + CurrencyMath.format(t.netSpentMinorUnits, currencyCode: t.currencyCode))
        }
        if t.incomeMinorUnits > 0 || t.reversalMinorUnits > 0 {
            let income = CurrencyMath.format(t.netIncomeMinorUnits, currencyCode: t.currencyCode)
            parts.append("Income " + (hidesIncome ? DisplayPrivacy.spokenMask : income))
        }
        if t.transferMinorUnits > 0 {
            parts.append("Moved " + CurrencyMath.format(t.transferMinorUnits, currencyCode: t.currencyCode))
        }
        return parts.joined(separator: " · ")
    }
}

/// This week's days as tappable circles (the Daily Review ring's breakdown). Days still to come can't be opened.
struct DailyWeekStrip: View {
    let days: [DailyDaySummary]
    let today: DayKey
    let open: (DayKey) -> Void
    @Environment(AppContainer.self) private var app

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days) { s in
                Button { if s.day <= today { open(s.day) } } label: {
                    VStack(spacing: 4) {
                        Text(weekdayLetter(s.day)).font(.caption2.weight(.medium)).foregroundStyle(Theme.textSecondary)
                        DailyDayMark(state: s.state, isToday: s.day == today, size: 26)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(DailyTallyWording.dayTitle(s.day, today: today, calendar: app.finance.calendar)): \(s.state.title)")
                .accessibilityHint(s.day <= today ? "Opens the review for this day." : "")
            }
        }
    }

    private func weekdayLetter(_ day: DayKey) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.narrow)
        style.timeZone = app.finance.calendar.timeZone
        return day.noon(in: app.finance.calendar).formatted(style)
    }
}
