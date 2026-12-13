import SwiftUI
import SwiftData

/// A compact month calendar of review states, from Tally Daily's own grid, marks and day states (one
/// date engine everywhere). Days not reviewed are quiet grey, never red. A tap jumps to that day: in
/// a session when the day is part of it, otherwise on its own.
struct CatchUpCalendarView: View {
    @Environment(AppContainer.self) private var app
    @Query private var settings: [AppSettings]
    let workspace: CatchUpWorkspace
    @Binding var path: [CatchUpScreen]
    @State private var month = DayKey(.now, calendar: .current).firstOfMonth
    @State private var summaries: [DayKey: DailyDaySummary] = [:]
    @State private var today = DayKey(.now, calendar: .current)
    @State private var generation = 0
    @State private var didPickMonth = false

    private var calendar: Calendar { app.finance.calendar }
    private var firstWeekday: Int { settings.first?.firstDayOfWeek ?? calendar.firstWeekday }
    private var session: CatchUpSession? { app.catchUp.session }

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.spacing) {
                monthHeader
                grid.card()
                legend.card()
                Text(session == nil ? "Tap a day to review it." : "Tap a day in this session to go to it. Other days open on their own.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding()
        }
        .brandScreen()
        .navigationTitle("Catch-Up Calendar")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(month.string)-\(generation)") { load() }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in generation &+= 1 }
    }

    private func load() {
        today = DayKey(.now, calendar: calendar)
        if !didPickMonth {
            didPickMonth = true
            // Open on the session's (or the suggestion's) first month.
            if let first = session?.range.first ?? workspace.overview?.openDayKeys.first { month = first.firstOfMonth }
        }
        summaries = (try? app.dailyReviews.summaries(from: month, through: month.addingMonths(1).adding(days: -1), today: today, calendar: calendar)) ?? [:]
    }

    private var monthHeader: some View {
        HStack {
            Button { month = month.addingMonths(-1) } label: {
                Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("Previous month")
            Spacer()
            Text(monthTitle).font(.headline).lineLimit(1).minimumScaleFactor(0.5)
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
            ForEach(Array(DailyCalendarGrid.month(containing: month, firstWeekday: firstWeekday).enumerated()), id: \.offset) { _, week in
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
        let inSession = session?.range.contains(day) ?? false
        let skipped = inSession && (session?.isSkipped(day) ?? false) && state.isOutstanding
        return Button { open(day) } label: {
            VStack(spacing: 2) {
                Text("\(day.day)").font(.caption.monospacedDigit()).foregroundStyle(day > today ? .tertiary : .primary)
                DailyDayMark(state: state, isToday: day == today, size: 22)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(inSession ? Theme.brand.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(day > today)
        .accessibilityLabel("\(DailyTallyWording.longDate(day, calendar: calendar)): \(skipped ? "Skipped for now" : state.title)\(day == today ? ", today" : "")\(inSession ? ", in this session" : "")")
        .accessibilityHint(day > today ? "" : "Opens this day.")
    }

    private func open(_ day: DayKey) {
        guard day <= today else { return }
        if let session, session.range.contains(day) {
            app.catchUp.select(day)
            path = [.session]
        } else {
            path.append(.day(day))
        }
    }

    private func weekdaySymbol(_ column: Int) -> String {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let index = (min(max(firstWeekday, 1), 7) - 1 + column) % 7
        return symbols.indices.contains(index) ? symbols[index] : ""
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 8) {
            legendRow(.reviewed(.allRecorded), "Reviewed")
            legendRow(.reviewed(.noSpending), "Reviewed, no spending declared")
            legendRow(.reviewed(.noActivity), "No financial activity declared")
            legendRow(.needsAnotherReview(.allRecorded, .changed), "Changed after review, needs another look")
            legendRow(.inProgress, "Started")
            legendRow(.notReviewed, "Not reviewed")
            HStack(spacing: 8) {
                DailyDayMark(state: .notReviewed, isToday: true, size: 18)
                Text("Today")
            }
            .accessibilityElement(children: .combine)
            legendRow(.future, "Still to come")
            if session != nil {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.brand.opacity(0.12)).frame(width: 24, height: 24)
                    Text("In this session")
                }
                .accessibilityElement(children: .combine)
            }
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
