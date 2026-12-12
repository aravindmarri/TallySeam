import SwiftUI
import SwiftData

/// Home's "Your Daily Tally" card, which also carries Tally Rings. The two are combined so Home gains
/// no extra card: the week strip is the Daily Review ring's breakdown, and each statistic appears
/// once. Refreshes on any save. Shown inside the app lock like the rest of Home.
struct DailyTallySection: View {
    @Environment(AppContainer.self) private var app
    /// Home's transaction count, so an insert or delete refreshes even before the save notification arrives.
    let transactionCount: Int
    @Query private var settings: [AppSettings]
    @AppStorage(TallyRingsPreferences.weeklyGoalKey) private var storedGoal = TallyRingsConfig.defaultWeeklyGoal
    @State private var model = DailyTallyModel()
    @State private var rings = TallyRingsModel()
    @State private var inbox = FinancialInboxModel()
    @State private var catchUp = TallyCatchUpModel()

    private var firstWeekday: Int { settings.first?.firstDayOfWeek ?? app.finance.calendar.firstWeekday }
    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    private var weeklyGoal: Int? { TallyRingsPreferences.goal(fromStored: storedGoal) }
    private var today: DayKey { DayKey(.now, calendar: app.finance.calendar) }

    private var key: DailyTallyModel.Key {
        DailyTallyModel.Key(generation: model.generation, day: today, transactionCount: transactionCount, firstWeekday: firstWeekday)
    }

    private var ringsKey: TallyRingsModel.Key {
        TallyRingsModel.Key(generation: rings.generation, day: today, transactionCount: transactionCount, weeklyGoal: weeklyGoal,
                            firstWeekday: firstWeekday, preferredCurrency: currency)
    }

    var body: some View {
        DailyTallyCard(model: model, rings: rings, inbox: inbox, catchUp: catchUp)
            .task(id: key) { refresh() }
            .task(id: ringsKey) { refreshRings(ringsKey) }
            .task(id: inbox.key(app)) { inbox.refresh(app: app) }
            // Catch-up follows the inbox, saves, the day and its own preferences.
            .task(id: catchUpToken) { catchUp.refresh(app: app, inbox: inbox.snapshot, currency: currency) }
            // Achievements follow saves, the day, recorded facts and the goal (never an ordinary redraw).
            .task(id: achievementsToken) {
                app.achievements.refresh(app: app, saveGeneration: model.generation, transactionCount: transactionCount,
                                         firstWeekday: firstWeekday, weeklyGoal: weeklyGoal)
            }
            .navigationDestination(isPresented: galleryBinding) { TallyAchievementsView() }
            // Any save (Quick Capture, Undo, an edit, an import, a review, a restore) refreshes all three.
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
                model.generation &+= 1
                rings.generation &+= 1
                inbox.generation &+= 1
                catchUp.generation &+= 1
            }
            .onReceive(NotificationCenter.default.publisher(for: FinancialInboxDismissals.didChange)) { _ in inbox.generation &+= 1 }
            .onReceive(NotificationCenter.default.publisher(for: CatchUpPreferences.didChange)) { _ in catchUp.generation &+= 1 }
    }

    private var achievementsToken: Int {
        var h = Hasher()
        h.combine(model.generation)
        h.combine(app.achievements.factGeneration)
        h.combine(today)
        h.combine(transactionCount)
        h.combine(weeklyGoal)
        h.combine(firstWeekday)
        return h.finalize()
    }

    private var galleryBinding: Binding<Bool> {
        Binding(get: { app.achievements.showGallery }, set: { app.achievements.showGallery = $0 })
    }

    private var catchUpToken: Int {
        var h = Hasher()
        h.combine(catchUp.generation)
        h.combine(inbox.lastKey)
        h.combine(today)
        h.combine(app.catchUp.version)
        return h.finalize()
    }

    private func refresh() {
        let pending = ReceiptReviewStatus.pending.rawValue
        let receipts = (try? app.persistence.context.fetchCount(FetchDescriptor<Receipt>(predicate: #Predicate { $0.reviewStatusRaw == pending }))) ?? 0
        model.refresh(repository: app.dailyReviews, calendar: app.finance.calendar, now: .now, pendingReceiptCount: receipts,
                      firstWeekday: firstWeekday)
    }

    private func refreshRings(_ key: TallyRingsModel.Key) {
        let context = app.persistence.context
        rings.refresh(key: key) {
            try? TallyRingsLoader.input(context: context, dailyReviews: app.dailyReviews, statementRepository: app.statements, now: .now,
                                        calendar: app.finance.calendar, firstWeekday: key.firstWeekday, weeklyGoal: key.weeklyGoal,
                                        preferredCurrency: key.preferredCurrency)
        }
    }
}

struct DailyTallyCard: View {
    @Environment(AppContainer.self) private var app
    let model: DailyTallyModel
    let rings: TallyRingsModel
    let inbox: FinancialInboxModel
    let catchUp: TallyCatchUpModel
    @State private var showInfo = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let snapshot = rings.snapshot { ringsSummary(snapshot) }
            statusRow
            if let s = model.todaySummary { activity(s) }
            // Phase 5: waiting receipts, files, drafts and duplicates are counted once, in the inbox row.
            // Phase 6: while catch-up is offered, its row carries those counts instead, so none appears twice.
            if let suggestion = catchUp.suggestion {
                CatchUpHomeRow(suggestion: suggestion)
            } else if let summary = inbox.snapshot?.summary {
                FinancialInboxHomeRow(summary: summary) { app.presentInbox() }
            }
            if model.outstanding.recordsMissingDetails > 0 {
                let n = model.outstanding.recordsMissingDetails
                Label(n == 1 ? "1 record today is missing details" : "\(n) records today are missing details", systemImage: "tag")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if let today = model.today, !model.week.isEmpty {
                DailyWeekStrip(days: model.week, today: today) { app.presentDailyReview($0) }
            }
            Button { app.presentDailyReview() } label: {
                Text(buttonTitle).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brand)
            .foregroundStyle(Theme.onBrand)
            if let next = otherRingAction { TallyRingActionButton(recommendation: next.1, tint: next.0.tint) }
            // Phase 7: one small line (streak and latest medal), only once a day has been reviewed.
            if let snapshot = app.achievements.snapshot, let streaks = app.achievements.streaks, streaks.hasHistory {
                TallyAchievementHomeRow(snapshot: snapshot, streaks: streaks)
            }
            HStack {
                NavigationLink { TallyRingsDetailView(model: rings) } label: { footerLink("Tally Rings") }
                Spacer()
                NavigationLink { DailyCalendarView() } label: { footerLink("Review history") }
            }
            .buttonStyle(.plain)
        }
        .animation(.default, value: model.status)
        .sensoryFeedback(.success, trigger: rings.milestoneCount)
        .card()
        .sheet(isPresented: $showInfo) { TallyRingsInfoSheet() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Label("Your Daily Tally", systemImage: "sun.horizon").font(.headline)
            Spacer()
            Text(Date.now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                .font(.caption).foregroundStyle(.secondary)
            Button { showInfo = true } label: {
                Image(systemName: "info.circle").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("How Tally Rings work")
        }
    }

    @ViewBuilder
    private func ringsSummary(_ snapshot: TallyRingSnapshot) -> some View {
        let legend = VStack(alignment: .leading, spacing: 4) {
            ForEach(snapshot.rings) { TallyRingLegendRow(progress: $0) }
        }
        NavigationLink { TallyRingsDetailView(model: rings) } label: {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 10) { TallyRingsGraphic(snapshot: snapshot, size: 96); legend }
                } else {
                    HStack(spacing: 14) { TallyRingsGraphic(snapshot: snapshot, size: 92); legend }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens Tally Rings.")
        if let m = rings.lastMilestone, snapshot.ring(m)?.isComplete == true {
            Label(m.completionMessage, systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(m.tint)
        }
    }

    /// When today is already reviewed, the most useful step from the other rings (one at most).
    private var otherRingAction: (TallyRingKind, TallyRingRecommendation)? {
        guard model.todaySummary?.state.isReviewed == true, let snapshot = rings.snapshot else { return nil }
        for kind in [TallyRingKind.statementReconciliation, .balanceReview] {
            if let r = snapshot.ring(kind)?.recommendation, snapshot.ring(kind)?.availability.isMeasured == true { return (kind, r) }
        }
        return nil
    }

    private func footerLink(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.subheadline)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var statusRow: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: model.status.systemImage)
                .font(.title2)
                .foregroundStyle(model.status == .needsAnotherReview ? Theme.warning : Theme.brand)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.status.title).font(.subheadline.weight(.semibold))
                Text(model.status.message).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func activity(_ s: DailyDaySummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(DailyTallyWording.recordCount(s.activity.recordCount)).font(.subheadline)
            ForEach(s.activity.totals) { t in
                let parts = DailyTotalsText.compact(t)
                if !parts.isEmpty {
                    Text(parts).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var buttonTitle: String {
        switch model.status {
        case .reviewed, .noActivityDeclared: "Review Again"
        case .inProgress: "Continue Review"
        case .needsAnotherReview: "Review Changes"
        case .notStarted, .previousDayNotReviewed: "Review Today"
        }
    }
}

/// Words for a currency's totals. Each currency on its own line; never added together.
enum DailyTotalsText {
    static func compact(_ t: DailyCurrencyTotals) -> String {
        var parts: [String] = []
        if t.spentMinorUnits > 0 || t.refundMinorUnits > 0 {
            parts.append("Spent " + CurrencyMath.format(t.netSpentMinorUnits, currencyCode: t.currencyCode))
        }
        if t.incomeMinorUnits > 0 || t.reversalMinorUnits > 0 {
            parts.append("Income " + CurrencyMath.format(t.netIncomeMinorUnits, currencyCode: t.currencyCode))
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
                        Text(weekdayLetter(s.day)).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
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
