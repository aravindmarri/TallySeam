import SwiftUI

/// One achievement: the medal, what it celebrates, the exact rule, progress, when it was earned, the
/// evidence behind it and a next step. A next step only opens an existing screen; none creates a
/// transaction.
struct TallyAchievementDetailView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    let id: TallyAchievementID
    @State private var replay: TallyCelebrationDigest?
    @State private var sharing: AchievementShareRequest?

    private var progress: TallyAchievementProgress? { app.achievements.snapshot?.progress(id) }
    private var calendar: Calendar { app.finance.calendar }

    var body: some View {
        ScrollView {
            if let p = progress {
                VStack(spacing: Theme.spacing) {
                    header(p)
                    requirement(p)
                    if !p.isEarned, p.availability.isAvailable { progressCard(p) }
                    evidence(p)
                    if p.definition.metric == .qualifyingWeeks { TallyWeeklyGoalPicker() }
                    if let action = p.action { TallyAchievementActionButton(action: action) }
                    if p.isEarned {
                        Button { sharing = app.achievements.shareRequest([p.id]) } label: {
                            Label("Share Achievement", systemImage: "square.and.arrow.up").font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(Theme.onBrand)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.brand)
                        .accessibilityIdentifier("achievement.share")
                        Button { replay = TallyCelebrationDigest(achievements: [p.id], isReplay: true) } label: {
                            Label("Replay Celebration", systemImage: "sparkles").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.quiet)
                        .tint(Theme.brand)
                    }
                    Text("An achievement marks something you did. It doesn't mean your records are complete or accurate today.")
                        .font(.caption).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding()
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            }
        }
        .brandScreen()
        .navigationTitle(TallyAchievementService.definition(id).name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshesAchievements()
        .achievementShare($sharing)
        .overlay {
            if let digest = replay {
                // The list of achievements is the screen this one was opened from.
                TallyCelebrationView(digest: digest, haptics: false, share: app.achievements.shareRequest(digest.achievements),
                                     onSeeAll: { replay = nil; dismiss() }, onContinue: { replay = nil })
            }
        }
    }

    private func header(_ p: TallyAchievementProgress) -> some View {
        VStack(spacing: 10) {
            TallyMedalView(artwork: p.definition.artwork, state: p.medalState, size: 148)
            Text(p.definition.name).font(.title2.weight(.bold)).multilineTextAlignment(.center)
            Text(p.definition.summary).font(.subheadline).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
            Label(statusText(p), systemImage: p.isEarned ? "checkmark.seal.fill" : (p.medalState == .comingLater ? "clock" : "lock"))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(p.isEarned ? Theme.brand : Theme.textSecondary)
            if let origin = TallyAchievementText.originNote(p.origin) {
                Text(origin).font(.caption).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
            }
            Text(p.definition.category.title).font(.caption.weight(.medium)).foregroundStyle(Theme.textSecondary)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(Theme.textSecondary.opacity(0.12)))
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(p.accessibilityLabel). \(statusText(p)). \(p.definition.summary)")
    }

    private func statusText(_ p: TallyAchievementProgress) -> String {
        if p.isEarned {
            guard let date = p.earnedAt else { return "Earned" }
            return "Earned \(TallyAchievementText.date(date, calendar: calendar))"
        }
        if case .comingLater = p.availability { return "Coming later" }
        return "Not earned yet"
    }

    private func requirement(_ p: TallyAchievementProgress) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("How to earn it").font(.headline).accessibilityAddTraits(.isHeader)
            Text(p.definition.requirement).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            if let note = p.availability.note, !p.isEarned {
                Text(note).font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .card()
    }

    private func progressCard(_ p: TallyAchievementProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Progress").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(p.count) of \(p.definition.units(p.target))").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.textSecondary)
            }
            ProgressView(value: p.fraction).tint(Theme.brand)
                .accessibilityLabel("Progress")
                .accessibilityValue("\(p.count) of \(p.definition.units(p.target))")
            Text(p.remaining == 1 ? "1 more \(p.definition.unit) to go." : "\(p.remaining) more \(p.definition.unitPlural) to go.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .card()
    }

    private func evidence(_ p: TallyAchievementProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What counts").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(p.evidence) { line in
                LabeledContent(line.label, value: line.value).font(.subheadline)
            }
            Text(p.definition.evidenceNote).font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }
}

/// The Tally Rings weekly goal, shown with the weekly achievements. The same setting as the ring.
/// A new goal applies from now on; weeks already counted keep the goal they were reached with.
struct TallyWeeklyGoalPicker: View {
    @AppStorage(TallyRingsPreferences.weeklyGoalKey) private var storedGoal = TallyRingsConfig.defaultWeeklyGoal

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Weekly goal", selection: $storedGoal) {
                Text("No goal").tag(TallyRingsPreferences.noGoal)
                ForEach(TallyRingsConfig.goalChoices, id: \.self) { n in Text(n == 1 ? "1 day" : "\(n) days").tag(n) }
            }
            .frame(minHeight: 44)
            Text("Changing the goal never changes which earlier weeks count.").font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .card()
    }
}

/// The next step for an achievement, opening an existing screen.
struct TallyAchievementActionButton: View {
    @Environment(AppContainer.self) private var app
    let action: TallyAchievementAction
    @State private var showCheckIn = false

    var body: some View {
        Group {
            switch action {
            case .reviewToday: Button { app.presentDailyReview() } label: { label }
            case .reviewDay(let day): Button { app.presentDailyReview(day) } label: { label }
            case .openReviewHistory: NavigationLink { DailyCalendarView() } label: { label }
            case .openCatchUp: Button { app.presentCatchUp() } label: { label }
            case .setWeeklyGoal: EmptyView()
            case .reconciliationOverview: NavigationLink { ReconciliationOverviewView() } label: { label }
            case .importStatement: Button { app.selectedTab = .scan } label: { label }
            case .recordCheckIn: Button { showCheckIn = true } label: { label }
            case .exportBackup: NavigationLink { DataManagementView() } label: { label }
            }
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showCheckIn) { MonthlyCheckInView() }
    }

    private var label: some View {
        HStack {
            Text(action.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.brand)
            Spacer()
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
        }
        .padding(12)
        .frame(minHeight: 44)
        .background(Theme.brand.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityHint("Opens the screen for this step.")
    }
}
