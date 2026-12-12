import SwiftUI
import SwiftData

extension TallyAchievementCenter {
    /// Reads the store only when something changed (a save, a new day, a recorded fact, the goal or
    /// week start), never on an ordinary redraw.
    func refresh(app: AppContainer, saveGeneration: Int, transactionCount: Int, firstWeekday: Int, weeklyGoal: Int?) {
        let now = Date.now
        let calendar = app.finance.calendar
        let key = Key(saveGeneration: saveGeneration, factGeneration: factGeneration, day: DayKey(now, calendar: calendar),
                      transactionCount: transactionCount, weeklyGoal: weeklyGoal, firstWeekday: firstWeekday)
        let store = self.store
        refresh(key: key, now: now) {
            try TallyAchievementLoader.load(context: app.persistence.context, dailyReviews: app.dailyReviews, statementRepository: app.statements,
                                            store: store, now: now, calendar: calendar, firstWeekday: firstWeekday, weeklyGoal: weeklyGoal)
        }
    }
}

/// Keeps achievements current on screens that can be opened without Home (Settings).
private struct AchievementRefresher: ViewModifier {
    @Environment(AppContainer.self) private var app
    @AppStorage(TallyRingsPreferences.weeklyGoalKey) private var storedGoal = TallyRingsConfig.defaultWeeklyGoal
    @State private var saveGeneration = 0

    func body(content: Content) -> some View {
        let goal = TallyRingsPreferences.goal(fromStored: storedGoal)
        content
            .task(id: token(goal: goal)) {
                let context = app.persistence.context
                let firstWeekday = (try? context.fetch(FetchDescriptor<AppSettings>()).first?.firstDayOfWeek) ?? app.finance.calendar.firstWeekday
                let count = (try? context.fetchCount(FetchDescriptor<MoneyTransaction>())) ?? 0
                app.achievements.refresh(app: app, saveGeneration: saveGeneration, transactionCount: count, firstWeekday: firstWeekday, weeklyGoal: goal)
            }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in saveGeneration &+= 1 }
    }

    private func token(goal: Int?) -> Int {
        var h = Hasher()
        h.combine(saveGeneration); h.combine(app.achievements.factGeneration); h.combine(goal)
        h.combine(DayKey(.now, calendar: app.finance.calendar))
        return h.finalize()
    }
}

extension View {
    func refreshesAchievements() -> some View { modifier(AchievementRefresher()) }
}

/// The achievements collection: what's earned, what's next, flexible streak figures and every medal
/// by category. Nothing here is shared or compared with anyone, and nothing is earned by opening it.
struct TallyAchievementsView: View {
    @Environment(AppContainer.self) private var app
    @State private var category: TallyAchievementCategory?

    private var center: TallyAchievementCenter { app.achievements }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing) {
                if let snapshot = center.snapshot {
                    if snapshot.isEmpty && !(center.streaks?.hasHistory ?? false) {
                        TallyAchievementsEmptyState(snapshot: snapshot)
                    } else {
                        summary(snapshot)
                        if let streaks = center.streaks, streaks.hasHistory { TallyStreakCompactCard(streaks: streaks) }
                        if !snapshot.upcoming.isEmpty { upcoming(snapshot) }
                    }
                    collection(snapshot)
                    preferencesLink
                    footnote
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200).accessibilityLabel("Loading achievements")
                }
            }
            .padding()
        }
        .brandScreen()
        .navigationTitle("Achievements")
        .refreshesAchievements()
    }

    private func summary(_ snapshot: TallyAchievementSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(snapshot.earnedCount) of \(snapshot.total)").font(.title.weight(.bold)).monospacedDigit()
                Text("earned").font(.headline).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(snapshot.earnedCount), total: Double(max(snapshot.total, 1))).tint(Theme.brand)
            if !snapshot.recent.isEmpty {
                Text("Recently earned").font(.subheadline.weight(.semibold))
                ForEach(snapshot.recent) { p in
                    NavigationLink { TallyAchievementDetailView(id: p.id) } label: { TallyAchievementRow(progress: p) }
                        .buttonStyle(.plain)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .card()
    }

    private func upcoming(_ snapshot: TallyAchievementSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Up next").font(.headline)
            ForEach(snapshot.upcoming) { p in
                NavigationLink { TallyAchievementDetailView(id: p.id) } label: { TallyAchievementRow(progress: p) }
                    .buttonStyle(.plain)
            }
        }
        .card()
    }

    private func collection(_ snapshot: TallyAchievementSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Collection").font(.headline)
            TallyCategoryFilter(selection: $category)
            let items = snapshot.filtered(category)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 12, alignment: .top)], spacing: 16) {
                ForEach(items) { p in
                    NavigationLink { TallyAchievementDetailView(id: p.id) } label: { TallyAchievementCell(progress: p) }
                        .buttonStyle(.plain)
                }
            }
        }
        .card()
    }

    private var preferencesLink: some View {
        NavigationLink { TallyCelebrationSettingsView() } label: {
            HStack {
                Label("Celebrations", systemImage: "sparkles").font(.subheadline)
                Spacer()
                Text(center.celebrationsEnabled ? "On" : "Off").font(.subheadline).foregroundStyle(.secondary)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .card()
    }

    private var footnote: some View {
        Text("Achievements mark habits you kept. They aren't proof that your records are complete or accurate today. They stay on this iPhone and are never shared or compared with anyone.")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// All, or one category. Large enough to tap, and the selection is announced.
struct TallyCategoryFilter: View {
    @Binding var selection: TallyAchievementCategory?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "All", systemImage: "square.grid.2x2", value: nil)
                ForEach(TallyAchievementCategory.allCases) { chip(title: $0.title, systemImage: $0.systemImage, value: $0) }
            }
        }
    }

    private func chip(title: String, systemImage: String, value: TallyAchievementCategory?) -> some View {
        let selected = selection == value
        return Button { selection = value } label: {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .foregroundStyle(selected ? Theme.onBrand : Color.primary)
                .background(Capsule().fill(selected ? Theme.brand : Color.secondary.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// One medal in the collection grid.
struct TallyAchievementCell: View {
    let progress: TallyAchievementProgress

    var body: some View {
        VStack(spacing: 6) {
            TallyMedalView(artwork: progress.definition.artwork, state: progress.medalState, size: 64)
            Text(progress.definition.name).font(.caption.weight(.semibold)).multilineTextAlignment(.center).lineLimit(2)
            Text(progress.progressText).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if !progress.isEarned && progress.availability.isAvailable {
                ProgressView(value: progress.fraction).tint(Theme.brand).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progress.accessibilityLabel)
        .accessibilityValue(progress.accessibilityValue)
        .accessibilityHint("Shows how to earn it.")
    }
}

/// A medal with its name, requirement or earned date, and progress.
struct TallyAchievementRow: View {
    @Environment(AppContainer.self) private var app
    let progress: TallyAchievementProgress

    var body: some View {
        HStack(spacing: 12) {
            TallyMedalView(artwork: progress.definition.artwork, state: progress.medalState, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(progress.definition.name).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !progress.isEarned && progress.availability.isAvailable {
                    ProgressView(value: progress.fraction).tint(Theme.brand).accessibilityHidden(true)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progress.accessibilityLabel)
        .accessibilityValue(detail)
    }

    private var detail: String {
        if progress.isEarned {
            guard let date = progress.earnedAt else { return "Earned" }
            return "Earned \(TallyAchievementText.date(date, calendar: app.finance.calendar))"
        }
        if let note = progress.availability.note { return note }
        let left = progress.remaining
        return "\(progress.count) of \(progress.definition.units(progress.target)) · \(left) to go"
    }
}

enum TallyAchievementText {
    static func date(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static func originNote(_ origin: TallyAchievementOrigin?) -> String? {
        switch origin {
        case .existingHistory: "Earned from history you had before achievements arrived."
        case .restored: "Earned from a restored backup."
        case .live, nil: nil
        }
    }
}

/// For someone who hasn't reviewed a day yet: one clear first step and no wall of locked medals.
struct TallyAchievementsEmptyState: View {
    @Environment(AppContainer.self) private var app
    let snapshot: TallyAchievementSnapshot

    var body: some View {
        VStack(spacing: 14) {
            TallyMedalView(artwork: TallyAchievementService.definition(.firstStitch).artwork, state: .locked, size: 96)
            Text("Your first achievement is one review away").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Text("Review today with Daily Tally to earn First Stitch. Achievements celebrate looking after your records, never how much you spend or save.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button { app.presentDailyReview() } label: {
                Text("Review Today").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brand)
            .foregroundStyle(Theme.onBrand)
        }
        .frame(maxWidth: .infinity)
        .card()
    }
}
