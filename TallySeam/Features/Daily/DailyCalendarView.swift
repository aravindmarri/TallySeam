import SwiftUI
import SwiftData

/// Month-by-month review history. Any day that has started can be opened and reviewed; future days
/// can't. Days not reviewed are shown in quiet grey, never as failures.
struct DailyCalendarView: View {
    @Environment(AppContainer.self) private var app
    @Query private var settings: [AppSettings]
    @State private var month = DayKey(.now, calendar: .current).firstOfMonth
    @State private var summaries: [DayKey: DailyDaySummary] = [:]
    @State private var today = DayKey(.now, calendar: .current)
    @State private var generation = 0

    private var calendar: Calendar { app.finance.calendar }
    private var firstWeekday: Int { settings.first?.firstDayOfWeek ?? calendar.firstWeekday }
    private var weeks: [[DayKey?]] { DailyCalendarGrid.month(containing: month, firstWeekday: firstWeekday) }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.spacing) {
                monthHeader
                grid.card()
                summary.card()
                legend.card()
                Button { app.presentCatchUp() } label: {
                    Label("Catch Up on Several Days", systemImage: "arrow.uturn.backward.circle")
                        .font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered).tint(Theme.brand)
                Text("Or open any past day to review it on its own.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding()
        }
        .brandScreen()
        .navigationTitle("Review History")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(month.string)-\(generation)") { load() }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in generation &+= 1 }
    }

    private func load() {
        today = DayKey(.now, calendar: calendar)
        let first = month.firstOfMonth
        let last = month.addingMonths(1).adding(days: -1)
        summaries = (try? app.dailyReviews.summaries(from: first, through: last, today: today, calendar: calendar)) ?? [:]
    }

    private var monthHeader: some View {
        HStack {
            Button { month = month.addingMonths(-1) } label: {
                Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Previous month")
            Spacer()
            Text(monthTitle).font(.headline)
            Spacer()
            Button { month = month.addingMonths(1) } label: {
                Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Next month")
            .disabled(month >= today.firstOfMonth)
        }
        .hero()
    }

    private var monthTitle: String {
        var style = Date.FormatStyle.dateTime.month(.wide).year()
        style.timeZone = calendar.timeZone
        return month.noon(in: calendar).formatted(style)
    }

    private var grid: some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(weekdaySymbol(i)).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                        if let day { cell(day) } else { Color.clear.frame(maxWidth: .infinity, minHeight: 48) }
                    }
                }
            }
        }
    }

    private func cell(_ day: DayKey) -> some View {
        let state = summaries[day]?.state ?? (day > today ? .future : .notReviewed)
        return Button { app.presentDailyReview(day) } label: {
            VStack(spacing: 2) {
                Text("\(day.day)").font(.caption.monospacedDigit()).foregroundStyle(day > today ? .tertiary : .primary)
                DailyDayMark(state: state, isToday: day == today, size: 22)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(day > today)
        .accessibilityLabel("\(DailyTallyWording.longDate(day, calendar: calendar)): \(state.title)")
    }

    private func weekdaySymbol(_ column: Int) -> String {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let index = (min(max(firstWeekday, 1), 7) - 1 + column) % 7
        return symbols.indices.contains(index) ? symbols[index] : ""
    }

    private var summary: some View {
        let coverage = DailyReviewCoverage(states: Array(summaries.values.map(\.state)))
        return VStack(alignment: .leading, spacing: 6) {
            Text("This month").font(.headline)
            if coverage.eligibleDays == 0 {
                Text("No days to review yet.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("You reviewed \(coverage.reviewedDays) of \(coverage.eligibleDays) days.").font(.subheadline)
                if coverage.noActivityDays > 0 {
                    Text("\(coverage.noActivityDays) with no financial activity declared.").font(.caption).foregroundStyle(.secondary)
                }
                if coverage.needsAnotherReviewDays > 0 {
                    Text("\(coverage.needsAnotherReviewDays) changed after review and could use another look.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("A review is your own confirmation that the day's records are complete. It isn't checked against a bank statement.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 8) {
            legendRow(.reviewed(.allRecorded), "Reviewed")
            legendRow(.reviewed(.noSpending), "Reviewed, no spending declared")
            legendRow(.reviewed(.noActivity), "No financial activity declared")
            legendRow(.needsAnotherReview(.allRecorded, .changed), "Changed after review")
            legendRow(.inProgress, "Started")
            legendRow(.notReviewed, "Not reviewed")
        }
        .font(.caption)
    }

    private func legendRow(_ state: DailyDayState, _ title: String) -> some View {
        HStack(spacing: 8) {
            DailyDayMark(state: state, isToday: false, size: 18)
            Text(title)
        }
        .accessibilityElement(children: .combine)
    }
}
