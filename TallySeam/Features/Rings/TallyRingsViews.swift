import SwiftUI
import SwiftData

/// Opens the existing screen for a ring's next step. No parallel workflows: Daily Tally, statement
/// review, the Import tab and the monthly check-in are all reused.
struct TallyRingActionButton: View {
    @Environment(AppContainer.self) private var app
    let recommendation: TallyRingRecommendation
    let tint: Color
    @State private var showCheckIn = false

    var body: some View {
        Group {
            switch recommendation.action {
            case .reviewDay(let day):
                Button { app.presentDailyReview(day) } label: { label }
            case .openStatement(let id):
                NavigationLink { StatementDetailView(statementId: id) } label: { label }
            case .reconciliationOverview:
                NavigationLink { ReconciliationOverviewView() } label: { label }
            case .importStatement:
                Button { app.selectedTab = .scan } label: { label }
            case .recordBalanceCheckIn:
                Button { showCheckIn = true } label: { label }
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showCheckIn) { MonthlyCheckInView() }
    }

    private var label: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(recommendation.title).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
                Text(recommendation.detail).font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
        }
        .padding(12)
        .frame(minHeight: 44)
        .background(tint.opacity(0.10), in: .tally(Radius.field))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the screen for this step.")
    }
}

/// All three rings, their periods and exact counts, plus daily review history.
struct TallyRingsDetailView: View {
    @Environment(AppContainer.self) private var app
    let model: TallyRingsModel
    /// This week's days, when opened from Home's Today card (Phase 19 moved the week strip here).
    var week: [DailyDaySummary] = []
    var today: DayKey?
    @State private var showInfo = false
    @State private var history: [TallyRingsWeekHistory] = []
    @Query private var settings: [AppSettings]

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.spacing) {
                if let snapshot = model.snapshot {
                    VStack(spacing: 16) {
                        TallyRingsGraphic(snapshot: snapshot, size: 180)
                        Text("Progress on recurring reviews, not a score. The three rings are never added together.")
                            .font(.caption).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .card()
                    if let today, !week.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("This week").font(.headline).accessibilityAddTraits(.isHeader)
                            DailyWeekStrip(days: week, today: today) { app.presentDailyReview($0) }
                        }
                        .card()
                    }
                    VStack(spacing: 8) {
                        ForEach(snapshot.rings) { ring in
                            NavigationLink { TallyRingDetailView(kind: ring.kind, model: model) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    TallyRingLegendRow(progress: ring, showsChevron: true)
                                    Text(TallyRingsText.period(ring.period, calendar: app.finance.calendar))
                                        .font(.caption2).foregroundStyle(Theme.textSecondary).padding(.leading, 32)
                                }
                            }
                            .buttonStyle(.plain)
                            if ring.kind != TallyRingKind.allCases.last { Divider() }
                        }
                    }
                    .card()
                    historySection
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .padding()
        }
        .readableWidth()
        .brandScreen()
        .navigationTitle("Tally Rings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showInfo = true } label: { Label("How Tally Rings Work", systemImage: "info.circle") }.accessibilityLabel("How Tally Rings work")
            }
        }
        .sheet(isPresented: $showInfo) { TallyRingsInfoSheet() }
        .task(id: model.generation) { loadHistory() }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Daily review, recent weeks").font(.headline).accessibilityAddTraits(.isHeader)
            if history.isEmpty {
                Text("Weeks appear here once you've reviewed a day.").font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            ForEach(history) { week in
                HStack {
                    Text(TallyRingsText.period(TallyRingPeriod(kind: .week, start: week.start, end: week.start.adding(days: 6)), calendar: app.finance.calendar))
                        .font(.subheadline)
                    Spacer()
                    Text(week.countedDays == 0 ? "Before you started" : "\(week.reviewedDays) of \(week.countedDays) days")
                        .font(.subheadline.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            Text("Only Daily Tally reviews have a history. Statement and balance rings show where things stand today, because past states aren't stored.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .card()
    }

    private func loadHistory() {
        let calendar = app.finance.calendar
        let today = DayKey(.now, calendar: calendar)
        let firstWeekday = settings.first?.firstDayOfWeek ?? calendar.firstWeekday
        history = (try? TallyRingsWeekHistory.load(weeks: 8, today: today, firstWeekday: firstWeekday,
                                                   repository: app.dailyReviews, calendar: calendar)) ?? []
    }
}

/// One past or current week of daily review coverage, from Tally Daily's history only.
struct TallyRingsWeekHistory: Identifiable, Equatable {
    var start: DayKey
    var reviewedDays: Int
    /// Days that had started and weren't before the user began.
    var countedDays: Int
    var id: DayKey { start }

    @MainActor
    static func load(weeks: Int, today: DayKey, firstWeekday: Int, repository: DailyReviewRepository, calendar: Calendar) throws -> [TallyRingsWeekHistory] {
        guard let started = try repository.firstReviewDay().map({ min($0, today) }) else { return [] }
        let current = TallyRingsService.week(containing: today, firstWeekday: firstWeekday).start
        let count = min(max(weeks, 1), DailyReviewRepository.maximumDays / 7)
        let first = current.adding(days: -7 * (count - 1))
        let summaries = try repository.summaries(from: first, through: current.adding(days: 6), today: today, calendar: calendar)
        return (0..<count).reversed().compactMap { i -> TallyRingsWeekHistory? in
            let start = first.adding(days: 7 * i)
            let days = (0..<7).map { start.adding(days: $0) }.filter { $0 >= started && $0 <= today }
            guard start.adding(days: 6) >= started else { return nil }
            return TallyRingsWeekHistory(start: start, reviewedDays: days.filter { summaries[$0]?.state.isReviewed ?? false }.count,
                                         countedDays: days.count)
        }
    }
}

/// One ring in detail: exact numbers, period, explanation, evidence and the next step.
struct TallyRingDetailView: View {
    @Environment(AppContainer.self) private var app
    let kind: TallyRingKind
    let model: TallyRingsModel
    @AppStorage(TallyRingsPreferences.weeklyGoalKey) private var storedGoal = TallyRingsConfig.defaultWeeklyGoal

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.spacing) {
                if let ring = model.snapshot?.ring(kind) {
                    header(ring)
                    if kind == .dailyReview { goalPicker(ring) }
                    if let r = ring.recommendation { TallyRingActionButton(recommendation: r, tint: kind.tint) }
                    if !ring.evidence.isEmpty { evidence(ring) }
                    if kind == .statementReconciliation, let input = model.input { statementList(input) }
                    explanation(ring)
                }
            }
            .padding()
        }
        .readableWidth()
        .brandScreen()
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func header(_ ring: TallyRingProgress) -> some View {
        VStack(spacing: 12) {
            TallySingleRing(progress: ring)
            Text(ring.availability.reason ?? ring.summary).font(.headline).multilineTextAlignment(.center)
            Text(TallyRingsText.period(ring.period, calendar: app.finance.calendar)).font(.caption).foregroundStyle(Theme.textSecondary)
            if ring.isComplete {
                Label(kind.completionMessage, systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(kind.tint)
            } else if let reason = ring.reopenedReason {
                Label(reason, systemImage: "arrow.triangle.2.circlepath").font(.subheadline).foregroundStyle(Theme.warning)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .card()
    }

    private func goalPicker(_ ring: TallyRingProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Weekly goal", selection: $storedGoal) {
                Text("No goal").tag(TallyRingsPreferences.noGoal)
                ForEach(TallyRingsConfig.goalChoices, id: \.self) { Text($0 == 7 ? "Every day" : "\($0) days").tag($0) }
            }
            .tint(Theme.brand)
            .onChange(of: storedGoal) { model.updateGoal(TallyRingsPreferences.goal(fromStored: storedGoal)) }
            Text("Your own target. Reaching it fills the ring, but the count above always shows exactly which days were reviewed.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .card()
    }

    private func evidence(_ ring: TallyRingProgress) -> some View {
        VStack(spacing: 8) {
            ForEach(ring.evidence) { e in
                LabeledContent(e.label, value: e.value).font(.subheadline)
            }
        }
        .card()
    }

    private func statementList(_ input: TallyRingsInput) -> some View {
        let items = TallyRingsLoader.statementStatuses(input)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Recent statements").font(.headline).accessibilityAddTraits(.isHeader)
            if items.isEmpty { Text("None from the last 90 days.").font(.subheadline).foregroundStyle(Theme.textSecondary) }
            ForEach(items) { row in
                NavigationLink { StatementDetailView(statementId: row.statement.id) } label: {
                    HStack {
                        Image(systemName: row.status == .reconciled ? "checkmark.seal.fill" : "circle.dashed")
                            .foregroundStyle(row.status == .reconciled ? kind.tint : Theme.textSecondary).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.statement.displayName).font(.subheadline)
                            Text(row.status.title).font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
            }
        }
        .card()
    }

    private func explanation(_ ring: TallyRingProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("How it's counted").font(.headline).accessibilityAddTraits(.isHeader)
            Text(ring.explanation).font(.subheadline)
            Text("Rings show progress on reviews you choose to do. They don't measure your finances, aren't a credit score, and can only see what's in TallySeam.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .card()
    }
}

/// The explanation behind the info button.
struct TallyRingsInfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Tally Rings show progress on three recurring reviews that keep your records accurate.")
                    item(.dailyReview, "Days this week you closed with Daily Tally. Days before you started and days still to come aren't counted. You can set a personal weekly goal; the count of reviewed days is always shown as it is.")
                    item(.statementReconciliation, "Recent imported statements that are fully reconciled: every line decided, at least one tied to your records, nothing linked to a deleted transaction, and the balance proven. If you don't import statements, this ring is simply not used.")
                    item(.balanceReview, "Whether this month's balance check-in is recorded for each currency you track. It's the total you enter yourself, not a balance per account.")
                    Text("Rings don't look at how much you earn, spend, owe or save, so spending more or less never changes them. They aren't a score, aren't added together, and are separate from Tally Confidence. Everything is worked out on this iPhone.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                .padding()
            }
            .readableWidth()
            .brandScreen()
            .navigationTitle("Tally Rings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func item(_ kind: TallyRingKind, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: kind.systemImage).foregroundStyle(kind.tint).frame(minWidth: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

enum TallyRingsText {
    static func period(_ p: TallyRingPeriod, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = calendar.timeZone
        let start = p.start.noon(in: calendar).formatted(style)
        let end = p.end.noon(in: calendar).formatted(style)
        switch p.kind {
        case .week: return "This week · \(start) – \(end)"
        case .recentWindow: return "Last 90 days · \(start) – \(end)"
        case .month:
            var m = Date.FormatStyle.dateTime.month(.wide).year()
            m.timeZone = calendar.timeZone
            return p.start.noon(in: calendar).formatted(m)
        }
    }
}
