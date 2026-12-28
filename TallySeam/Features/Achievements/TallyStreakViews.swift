import SwiftUI

/// Streak figures for the achievements screen. Tapping opens the full overview.
struct TallyStreakCompactCard: View {
    let streaks: TallyStreakSummary

    var body: some View {
        NavigationLink { TallyStreakOverviewView() } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Consistency", systemImage: "flame").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
                }
                HStack(alignment: .top, spacing: 12) {
                    TallyStreakFigure(value: streaks.currentStreak, title: "Current streak", unit: "days")
                    TallyStreakFigure(value: streaks.longestStreak, title: "Longest streak", unit: "days")
                    TallyStreakFigure(value: streaks.lifetimeReviewedDays, title: "Days reviewed", unit: "in all")
                }
                Text(streaks.streakMessage).font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens streaks and long-term progress.")
        .card()
    }
}

struct TallyStreakFigure: View {
    let value: Int
    let title: String
    let unit: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(.title2.weight(.bold)).monospacedDigit()
            Text(title).font(.caption.weight(.medium))
            Text(unit).font(.caption2).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(value) \(unit)")
    }
}

/// Streaks, weekly consistency, this month and comebacks, each with what it counts. Missing a day
/// only ends the current streak; nothing else goes down because of it.
struct TallyStreakOverviewView: View {
    @Environment(AppContainer.self) private var app
    @State private var sharing: AchievementShareRequest?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing) {
                if let s = app.achievements.streaks {
                    current(s)
                    lifetime(s)
                    week(s)
                    month(s)
                    recovery(s)
                    NavigationLink { TallyLongTermProgressView() } label: {
                        HStack {
                            Label("Long-term progress", systemImage: "chart.bar.xaxis").font(.subheadline.weight(.semibold))
                            Spacer()
                            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .card()
                    Text("There are no streak freezes or repairs. Any earlier day can still be reviewed, and it joins your streak again once it is.")
                        .font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding()
        }
        .readableWidth()
        .brandScreen()
        .navigationTitle("Streaks")
        .achievementShare($sharing)
        .refreshesAchievements()
    }

    private func current(_ s: TallyStreakSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "flame.fill").foregroundStyle(Theme.coral).accessibilityHidden(true)
                Text(s.currentStreakText).font(.title2.weight(.bold))
            }
            Text(s.streakMessage).font(.subheadline).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            if let start = s.currentStreakStart, let end = s.currentStreakEnd {
                LabeledContent("Days", value: "\(TallyAchievementText.day(start, calendar: app.finance.calendar)) – \(TallyAchievementText.day(end, calendar: app.finance.calendar))")
                    .font(.subheadline)
            }
            if case .needsAnotherLook(let day) = s.gap {
                Button { app.presentDailyReview(day) } label: {
                    Label("Have another look at \(TallyAchievementText.day(day, calendar: app.finance.calendar))", systemImage: "arrow.triangle.2.circlepath")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
                .tint(Theme.warning)
            }
            if let request = app.achievements.streakShareRequest, let milestone = request.contents.first {
                Button { sharing = request } label: {
                    Label("Share \(milestone.title)", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
                .tint(Theme.brand)
                .accessibilityIdentifier("streak.share")
            }
            Text("Counts days in a row whose review is current. A day that changed after its review counts again once you look at it. Today never ends a streak while it's still open.")
                .font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .card()
    }

    private func lifetime(_ s: TallyStreakSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("All time").font(.headline).accessibilityAddTraits(.isHeader)
            LabeledContent("Longest streak", value: s.longestStreak == 1 ? "1 day" : "\(s.longestStreak) days")
            LabeledContent("Calendar days reviewed", value: "\(s.lifetimeReviewedDays)")
            LabeledContent("Days you did reviews on", value: "\(s.reviewActivityDays)")
            if let first = s.firstReviewedDay {
                LabeledContent("Reviewing since", value: TallyAchievementText.day(first, calendar: app.finance.calendar))
            }
            Text("Calendar days reviewed include days you caught up on later. Days you did reviews on count each day you opened Daily Tally and confirmed something, so a long catch-up counts once.")
                .font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .card()
    }

    private func week(_ s: TallyStreakSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("This week").font(.headline).accessibilityAddTraits(.isHeader)
            if let reviewed = s.weekReviewed, let eligible = s.weekEligible {
                LabeledContent("Days reviewed", value: "\(reviewed) of \(eligible) so far")
                if let g = s.weekGoal {
                    LabeledContent("Weekly goal", value: g.effectiveTarget < g.target ? "\(g.effectiveTarget) days (first week)" : "\(g.target) days")
                    LabeledContent("Goal", value: g.achieved ? "Reached" : (g.canStillBeMet ? "\(g.remainingNeeded) more to go" : "Not this week"))
                    if !g.achieved { LabeledContent("Days left to review", value: "\(g.remainingDays)") }
                } else {
                    LabeledContent("Weekly goal", value: "None")
                }
            } else {
                Text("Review a day to start.").foregroundStyle(Theme.textSecondary)
            }
            if let weeks = s.qualifyingWeeks {
                LabeledContent("Weeks with the goal reached", value: "\(weeks)")
            }
            Text("Uses your Tally Rings weekly goal. Days before you started and days still to come are never counted against you.")
                .font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .font(.subheadline)
        .card()
    }

    private func month(_ s: TallyStreakSummary) -> some View {
        let c = s.monthCoverage
        return VStack(alignment: .leading, spacing: 8) {
            Text("This month").font(.headline).accessibilityAddTraits(.isHeader)
            LabeledContent("Days reviewed", value: "\(c.reviewedDays) of \(c.eligibleDays)")
            if c.needsAnotherReviewDays > 0 { LabeledContent("Need another look", value: "\(c.needsAnotherReviewDays)") }
            if c.noSpendingDays > 0 { LabeledContent("No-spending days declared", value: "\(c.noSpendingDays)") }
            Text("Days reviewed out of days since the month began (or since you started).")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .font(.subheadline)
        .card()
    }

    private func recovery(_ s: TallyStreakSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Comebacks").font(.headline).accessibilityAddTraits(.isHeader)
            if let comebacks = s.comebacks {
                LabeledContent("Catch-up sessions counted", value: "\(comebacks)")
            } else {
                Text("Counting comebacks needs achievement history, which this version doesn't keep yet.").foregroundStyle(Theme.textSecondary)
            }
            Button { app.presentCatchUp() } label: {
                Label("Open Catch-Up", systemImage: "calendar.badge.clock").font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .tint(Theme.brand)
        }
        .font(.subheadline)
        .card()
    }
}

/// Months of reviewing and the day milestones, for the long view.
struct TallyLongTermProgressView: View {
    @Environment(AppContainer.self) private var app
    @State private var sharing: AchievementShareRequest?

    private let milestones: [TallyAchievementID] = [.firstStitch, .gettingStarted, .momentum, .steadySteps, .centuryClub, .halfwayThere, .yearOfClarity]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing) {
                if let s = app.achievements.streaks, let snapshot = app.achievements.snapshot {
                    path(s, snapshot)
                    months(s)
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 200)
                }
            }
            .padding()
        }
        .readableWidth()
        .brandScreen()
        .screenTitle("Long-Term Progress")
        .achievementShare($sharing)
        .refreshesAchievements()
    }

    private func path(_ s: TallyStreakSummary, _ snapshot: TallyAchievementSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reviewed days").font(.headline).accessibilityAddTraits(.isHeader)
            Text(s.lifetimeReviewedDays == 1 ? "1 calendar day reviewed so far." : "\(s.lifetimeReviewedDays) calendar days reviewed so far.")
                .font(.subheadline).foregroundStyle(Theme.textSecondary)
            ForEach(milestones, id: \.self) { id in
                if let p = snapshot.progress(id) {
                    HStack(spacing: 4) {
                        HStack(spacing: 12) {
                            TallyMedalView(artwork: p.definition.artwork, state: p.medalState, size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.definition.name).font(.subheadline.weight(.semibold))
                                Text(p.isEarned ? "Earned" : "\(p.count) of \(p.definition.units(p.target))").font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            if p.isEarned { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.brand).accessibilityHidden(true) }
                        }
                        .frame(minHeight: 44)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(p.accessibilityLabel)
                        .accessibilityValue(p.isEarned ? "Earned" : "\(p.count) of \(p.definition.units(p.target))")
                        if p.isEarned {
                            AchievementShareIconButton(name: p.definition.name) { sharing = app.achievements.shareRequest([p.id]) }
                        }
                    }
                }
            }
        }
        .card()
    }

    private func months(_ s: TallyStreakSummary) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("By month").font(.headline).accessibilityAddTraits(.isHeader)
            if s.monthHistory.isEmpty {
                Text("Review a day to start.").font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            ForEach(s.monthHistory.reversed()) { m in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(TallyAchievementText.month(m.month, calendar: app.finance.calendar)).font(.subheadline)
                        Spacer()
                        Text("\(m.reviewedDays) of \(m.trackedDays)").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                    }
                    ProgressView(value: m.fraction).tint(Theme.brand)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(TallyAchievementText.month(m.month, calendar: app.finance.calendar))
                .accessibilityValue("\(m.reviewedDays) of \(m.trackedDays) days reviewed")
            }
            Text("Counts each day you reviewed at least once, even if a record changed afterwards. Days before you started aren't included.")
                .font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }
}

extension TallyAchievementText {
    static func day(_ day: DayKey, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.timeZone = calendar.timeZone
        return day.noon(in: calendar).formatted(style)
    }

    static func month(_ day: DayKey, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.month(.wide).year()
        style.timeZone = calendar.timeZone
        return day.noon(in: calendar).formatted(style)
    }
}

/// Home's small achievement line inside Your Daily Tally: the current streak and the latest medal
/// (or the next one). Shown only once the user has reviewed a day, and never more than one locked medal.
struct TallyAchievementHomeRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let snapshot: TallyAchievementSnapshot
    let streaks: TallyStreakSummary

    private var featured: TallyAchievementProgress? { snapshot.recent.first ?? snapshot.upcoming.first }

    var body: some View {
        NavigationLink { TallyAchievementsView() } label: {
            let isLarge = dynamicTypeSize.isAccessibilitySize
            let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                if let f = featured {
                    TallyMedalView(artwork: f.definition.artwork, state: f.medalState, size: isLarge ? 56 : 32)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(streaks.currentStreak > 0 ? streaks.currentStreakText : "Achievements").font(.subheadline.weight(.semibold))
                    Text(detail).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(isLarge ? nil : 2)
                }
                if !isLarge {
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Achievements")
        .accessibilityValue("\(streaks.currentStreakText). \(detail)")
        .accessibilityHint("Opens achievements and streaks.")
    }

    private var detail: String {
        let earned = "\(snapshot.earnedCount) of \(snapshot.total) earned"
        if let r = snapshot.recent.first { return "\(r.definition.name) · \(earned)" }
        if let u = snapshot.upcoming.first { return "Next: \(u.definition.name), \(u.count) of \(u.target)" }
        return earned
    }
}
