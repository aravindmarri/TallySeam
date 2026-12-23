import SwiftUI
import SwiftData

/// Home's "Today" card (Momentum Phase 19). Your Daily Tally, Tally Rings and Tally Confidence used to be two tall
/// cards with three different to-do counts; they are now one compact card: the rings with one status line, at most
/// one to-do row, one button and one Confidence line. Legends, the week, Confidence's indicators and next steps are
/// a tap away. Refreshes on any save. Shown inside the app lock like the rest of Home.
struct HomeTodaySection: View {
    @Environment(AppContainer.self) private var app
    /// Home's query counts, so an insert or delete refreshes even before the save notification arrives.
    let transactionCount: Int
    let statementLineCount: Int
    /// The month or the year chosen on Home, for Tally Confidence. Everything else here is about today.
    let period: DateRange
    let periodTitle: String
    @Query private var settings: [AppSettings]
    @AppStorage(TallyRingsPreferences.weeklyGoalKey) private var storedGoal = TallyRingsConfig.defaultWeeklyGoal
    @State private var model = DailyTallyModel()
    @State private var rings = TallyRingsModel()
    @State private var inbox = FinancialInboxModel()
    @State private var catchUp = TallyCatchUpModel()
    @State private var confidence = TallyConfidenceModel()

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

    private var confidenceKey: TallyConfidenceModel.Key {
        TallyConfidenceModel.Key(generation: confidence.generation, period: period, currencyCode: currency,
                                 day: app.finance.calendar.startOfDay(for: .now), transactionCount: transactionCount,
                                 lineCount: statementLineCount)
    }

    var body: some View {
        HomeTodayCard(model: model, rings: rings, inbox: inbox, catchUp: catchUp, confidence: confidence.report,
                      periodTitle: periodTitle, hasRecords: transactionCount > 0 || statementLineCount > 0)
            .task(id: key) { refresh() }
            .task(id: ringsKey) { refreshRings(ringsKey) }
            .task(id: confidenceKey) { refreshConfidence(confidenceKey) }
            .task(id: inbox.key(app)) { inbox.refresh(app: app) }
            // Catch-up follows the inbox, saves, the day and its own preferences.
            .task(id: catchUpToken) { catchUp.refresh(app: app, inbox: inbox.snapshot, currency: currency) }
            // Achievements follow saves, the day, recorded facts and the goal (never an ordinary redraw).
            .task(id: achievementsToken) {
                app.achievements.refresh(app: app, saveGeneration: model.generation, transactionCount: transactionCount,
                                         firstWeekday: firstWeekday, weeklyGoal: weeklyGoal)
            }
            .navigationDestination(isPresented: galleryBinding) { TallyAchievementsView() }
            // Any save (Quick Capture, Undo, an edit, an import, a review, a restore) refreshes everything here.
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
                model.generation &+= 1
                rings.generation &+= 1
                inbox.generation &+= 1
                catchUp.generation &+= 1
                confidence.generation &+= 1
            }
            // A "Not a duplicate" decision changes both the inbox and Confidence's outstanding count.
            .onReceive(NotificationCenter.default.publisher(for: FinancialInboxDismissals.didChange)) { _ in
                inbox.generation &+= 1
                confidence.generation &+= 1
            }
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

    /// Built from a fresh fetch of the main context rather than Home's query results, so it never reads an object
    /// that a save has just deleted.
    private func refreshConfidence(_ key: TallyConfidenceModel.Key) {
        let context = app.persistence.context
        let calendar = app.finance.calendar
        let dismissed = app.inboxDismissals.all
        let period = key.period
        let currency = key.currencyCode
        confidence.refresh(key: key) {
            try? TallyConfidenceLoader.input(context: context, period: period, today: .now, calendar: calendar, currencyCode: currency,
                                             dismissedDuplicatePairs: dismissed)
        }
    }
}

struct HomeTodayCard: View {
    @Environment(AppContainer.self) private var app
    let model: DailyTallyModel
    let rings: TallyRingsModel
    let inbox: FinancialInboxModel
    let catchUp: TallyCatchUpModel
    let confidence: TallyConfidenceReport?
    let periodTitle: String
    /// False for someone who hasn't recorded or imported anything yet: the card then asks for a first record.
    let hasRecords: Bool
    @State private var showInfo = false
    @AppStorage(DisplayPrivacy.hideIncomeKey) private var hidesIncome = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// A medal earned this recently is shown on the card; older ones live in Achievements.
    static let recentAchievementDays = 3

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if hasRecords || model.todaySummary?.state.isReviewed == true {
                summary
                todo
                reviewButton
                confidenceLine
                if let row = recentAchievement { row }
                footer
            } else {
                firstRecord
            }
        }
        .motion(.content, value: model.status)
        .sensoryFeedback(.success, trigger: rings.milestoneCount)
        .card()
        .sheet(isPresented: $showInfo) { TallyRingsInfoSheet() }
    }

    // MARK: Parts

    /// The title and the date on one line while both fit; the date goes under the title at large text sizes, where it
    /// used to be squeezed to one letter per line.
    private var header: some View {
        HStack(alignment: .top) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) {
                    title
                    Spacer(minLength: 12)
                    date
                }
                VStack(alignment: .leading, spacing: 2) { title; date }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: Theme.minTapTarget)
            Button { showInfo = true } label: {
                Image(systemName: "info.circle").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("How Your Daily Tally and Tally Rings work")
        }
    }

    private var title: some View {
        Label("Today", systemImage: "sun.horizon").font(.headline).lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }

    private var date: some View {
        Text(Date.now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
            .font(.caption).foregroundStyle(Theme.textSecondary)
    }

    /// Nothing recorded yet: recording comes before reviewing.
    private var firstRecord: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Record your first transaction. Your Daily Tally, rings and Tally Confidence start from there.")
                .font(.subheadline).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button { app.presentQuickCapture() } label: {
                Label("Add Your First Transaction", systemImage: "plus.circle.fill")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brand)
            .foregroundStyle(Theme.onBrand)
            Button { app.presentDailyReview() } label: {
                Text("Nothing to record today? Review today").font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.brand)
        }
    }

    /// The rings beside one status line. Tapping the rings opens their detail, with the legend and the week.
    @ViewBuilder
    private var summary: some View {
        let status = VStack(alignment: .leading, spacing: 3) {
            Label {
                Text(model.status.title).font(.subheadline.weight(.semibold))
            } icon: {
                Image(systemName: model.status.systemImage)
                    .foregroundStyle(model.status == .needsAnotherReview ? Theme.warning : Theme.brand)
            }
            Text(statusDetail).font(.caption).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        if let snapshot = rings.snapshot {
            NavigationLink { TallyRingsDetailView(model: rings, week: model.week, today: model.today) } label: {
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 10) { TallyRingsGraphic(snapshot: snapshot, size: 72); status }
                    } else {
                        HStack(spacing: 14) {
                            TallyRingsGraphic(snapshot: snapshot, size: 64)
                            status
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Tally Rings and this week.")
            .accessibilityIdentifier("home.today.rings")
            if let m = rings.lastMilestone, snapshot.ring(m)?.isComplete == true {
                Label(m.completionMessage, systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(m.tint)
            }
        } else {
            status
        }
    }

    /// The status message, and today's records in one line (each currency apart, never added together).
    private var statusDetail: String {
        guard let s = model.todaySummary, s.activity.recordCount > 0 else { return model.status.message }
        let totals = s.activity.totals.map { DailyTotalsText.compact($0, hidesIncome: hidesIncome) }.filter { !$0.isEmpty }
        return ([DailyTallyWording.recordCount(s.activity.recordCount)] + totals).joined(separator: " · ")
    }

    /// One to-do row at most. Catch-up, when offered, carries the inbox's counts; otherwise the inbox when something
    /// is waiting; otherwise records missing details. Confidence's own count lives on its detail screen.
    @ViewBuilder
    private var todo: some View {
        if let suggestion = catchUp.suggestion {
            CatchUpHomeRow(suggestion: suggestion)
        } else if let summary = inbox.snapshot?.summary, !summary.isCaughtUp {
            FinancialInboxHomeRow(summary: summary) { app.presentInbox() }
        } else if model.outstanding.recordsMissingDetails > 0 {
            let n = model.outstanding.recordsMissingDetails
            Label(n == 1 ? "1 record today is missing details" : "\(n) records today are missing details", systemImage: "tag")
                .font(.subheadline).foregroundStyle(Theme.textSecondary)
        }
    }

    private var reviewButton: some View {
        Button { app.presentDailyReview() } label: {
            Text(buttonTitle).font(.headline).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.brand)
        .foregroundStyle(Theme.onBrand)
    }

    /// Tally Confidence for the month or the year chosen on Home, as one line. Its indicators, next steps and how it's worked
    /// out are on the detail screen.
    @ViewBuilder
    private var confidenceLine: some View {
        if let r = confidence, r.state != .newUser {
            NavigationLink { TallyConfidenceDetailView(report: r, periodTitle: periodTitle) } label: {
                confidenceRow(r)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tally Confidence, \(periodTitle)")
            .accessibilityValue(r.aggregate.map { "\($0.percent) percent. " + confidenceDetail(r) } ?? confidenceDetail(r))
            .accessibilityHint("Opens how it's worked out and what to look at next.")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("home.today.confidence")
        }
    }

    /// Side by side, or the percentage under the name at the accessibility text sizes.
    @ViewBuilder
    private func confidenceRow(_ r: TallyConfidenceReport) -> some View {
        let name = VStack(alignment: .leading, spacing: 1) {
            Text("Tally Confidence").font(.subheadline)
            Text(confidenceDetail(r)).font(.caption).foregroundStyle(Theme.textSecondary)
        }
        let percent = Text(r.aggregate.map { "\($0.percent)%" } ?? "—").font(.subheadline.weight(.semibold).monospacedDigit()).lineLimit(1)
        let chevron = Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                name
                HStack(spacing: 8) { percent; chevron }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(spacing: 10) {
                Image(systemName: "checkmark.seal").foregroundStyle(Theme.brand).frame(width: 24).accessibilityHidden(true)
                name
                Spacer(minLength: 8)
                percent
                chevron
            }
        }
    }

    private func confidenceDetail(_ r: TallyConfidenceReport) -> String {
        switch r.state {
        case .allReviewed: return "\(periodTitle) · everything has its details"
        case .notEnoughData: return "\(periodTitle) · not enough recorded yet"
        default:
            if r.recommendations.isEmpty { return periodTitle }
            return r.recommendations.count == 1 ? "\(periodTitle) · 1 next step" : "\(periodTitle) · \(r.recommendations.count) next steps"
        }
    }

    /// The streak and medal line, only for a few days after a medal is earned.
    private var recentAchievement: TallyAchievementHomeRow? {
        guard let snapshot = app.achievements.snapshot, let streaks = app.achievements.streaks, streaks.hasHistory,
              let earned = snapshot.recent.first?.earnedAt,
              let since = app.finance.calendar.date(byAdding: .day, value: -Self.recentAchievementDays, to: .now),
              earned >= since else { return nil }
        return TallyAchievementHomeRow(snapshot: snapshot, streaks: streaks)
    }

    private var footer: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { footerLinks }
            VStack(alignment: .leading, spacing: 0) { footerLinks }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var footerLinks: some View {
        NavigationLink { DailyCalendarView() } label: { footerLink("Review history") }
        if app.achievements.streaks?.hasHistory == true {
            NavigationLink { TallyAchievementsView() } label: { footerLink("Achievements") }
        }
        Button { app.presentInbox() } label: { footerLink("Inbox") }
            .accessibilityLabel("Financial Inbox")
    }

    private func footerLink(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(title).font(.subheadline)
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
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
