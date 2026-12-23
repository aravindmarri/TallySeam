import SwiftUI
import SwiftData

/// "Welcome back": what is waiting, why each suggestion appears, and four ways to recover. Opening
/// it only reads. No day is marked reviewed and no record is created from here.
struct CatchUpWelcomeView: View {
    @Environment(AppContainer.self) private var app
    @Query private var settings: [AppSettings]
    let workspace: CatchUpWorkspace
    @Binding var path: [CatchUpScreen]
    @State private var capture = FinancialInboxCapture()
    @State private var confirmFresh = false
    @State private var confirmEnd = false
    @State private var showCheckIn = false
    @State private var showStartDay = false

    private var calendar: Calendar { app.finance.calendar }
    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    private var today: DayKey { DayKey(.now, calendar: calendar) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing) {
                if workspace.loadFailed { failure }
                if let session = app.catchUp.session { resumeCard(session) }
                if let o = workspace.overview {
                    header(o)
                    if o.hasWork { summary(o) }
                    if !o.recommendations.isEmpty { recommendations(o) }
                    paths(o)
                    if !workspace.coverage.isEmpty, app.catchUp.session == nil { CatchUpStatementCoverageCard(coverage: workspace.coverage) }
                    startInfo(o)
                } else if !workspace.loadFailed {
                    ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Reading what's waiting")
                }
            }
            .padding()
        }
        .brandScreen()
        .navigationTitle("Catch Up")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: workspace.token(app)) { workspace.refresh(app: app, currency: currency) }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
            workspace.generation &+= 1
            workspace.inbox.generation &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: FinancialInboxDismissals.didChange)) { _ in workspace.inbox.generation &+= 1 }
        .onReceive(NotificationCenter.default.publisher(for: CatchUpPreferences.didChange)) { _ in workspace.generation &+= 1 }
        .financialInboxCapture($capture, currency: currency)
        .alert("Start fresh from today?", isPresented: $confirmFresh) {
            Button("Start Fresh Today") { app.catchUp.startFresh(today: today) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Catch-up will count from today. Earlier days aren't marked as reviewed and nothing is deleted. They stay in your review history, and you can review them any time.")
        }
        .alert("End this catch-up session?", isPresented: $confirmEnd) {
            Button("End Session") { app.catchUp.end() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Days you reviewed stay reviewed. Days you didn't get to stay open for later.") }
        .sheet(isPresented: $showCheckIn) { MonthlyCheckInView() }
        .sheet(isPresented: $showStartDay) { CatchUpStartDaySheet(workspace: workspace) }
    }

    // MARK: Sections

    private var failure: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Catch-up couldn't be read just now. Nothing was changed.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(Theme.warning)
            Button("Try Again") {
                workspace.invalidate()
                workspace.refresh(app: app, currency: currency)
            }
            .frame(minHeight: 44)
        }
        .card()
    }

    private func resumeCard(_ session: CatchUpSession) -> some View {
        let progress = TallyCatchUpService.progress(session, days: workspace.sessionDays)
        return VStack(alignment: .leading, spacing: 10) {
            Label("Pick up where you left off", systemImage: "play.circle").font(.headline)
            Text(CatchUpText.rangeTitle(session.range, calendar: calendar)).font(.subheadline)
            ProgressView(value: progress.fractionReviewed)
                .tint(Theme.brand)
                .accessibilityLabel("Session progress")
                .accessibilityValue("\(progress.reviewed) of \(progress.selectedDays) days reviewed")
            Text(progress.summary).font(.caption).foregroundStyle(Theme.textSecondary)
            Button {
                app.catchUp.resume()
                path = [.session]
            } label: {
                Text("Resume").font(.headline).frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(Theme.onBrand)
            }
            .buttonStyle(.borderedProminent).tint(Theme.brand)
            Button("End Session") { confirmEnd = true }.font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
        }
        .card()
    }

    private func header(_ o: CatchUpSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(o.headline).font(.largeTitle.weight(.bold))
            Text(o.message).font(.body).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func summary(_ o: CatchUpSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What's waiting").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(o.tasks) { task in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: task.systemImage).foregroundStyle(Theme.brand).frame(minWidth: 24).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(task.title).font(.subheadline.weight(.semibold))
                        Text(task.detail).font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if o.inbox.undated > 0 {
                Text(o.inbox.undated == 1 ? "1 inbox item has no date, so it isn't tied to any day."
                     : "\(o.inbox.undated) inbox items have no date, so they aren't tied to any day.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .card()
    }

    private func recommendations(_ o: CatchUpSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Suggested next steps").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(o.recommendations) { r in
                CatchUpRecommendationRow(recommendation: r, calendar: calendar) { perform($0) }
            }
        }
        .card()
    }

    private func paths(_ o: CatchUpSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ways to catch up").font(.headline).accessibilityAddTraits(.isHeader)
            pathButton("Import a Statement", detail: "Pick a bank or card statement. It's read on this iPhone, and you finish importing it in your Financial Inbox.",
                       systemImage: "doc.badge.plus") { capture.start(.files) }
            if app.importCenter.isReading || o.inbox.files > 0 {
                NavigationLink { FinancialInboxView() } label: {
                    Label(app.importCenter.isReading ? "Reading your file… open the inbox to finish" : "Finish your file in the Financial Inbox",
                          systemImage: "tray.and.arrow.down").font(.caption)
                }
            }
            NavigationLink { FinancialInboxView() } label: {
                pathLabel("Review Your Financial Inbox",
                          detail: o.inbox.total == 0 ? "Nothing is waiting there right now." : (o.inbox.total == 1 ? "1 item is waiting." : "\(o.inbox.total) items are waiting."),
                          systemImage: "tray.full")
            }
            .buttonStyle(.plain)
            pathButton("Review Day by Day", detail: "Choose the days, then go through them one at a time. Nothing is marked reviewed for you.",
                       systemImage: "calendar") { path.append(.ranges) }
            NavigationLink(value: CatchUpScreen.calendar) {
                pathLabel("Open the Catch-Up Calendar", detail: "See every day's review state and jump straight to one.", systemImage: "calendar.badge.clock")
            }
            .buttonStyle(.plain)
            pathButton("Start Fresh Today", detail: "Count from today. Earlier days aren't marked reviewed and stay available.",
                       systemImage: "sunrise") { confirmFresh = true }
        }
        .card()
    }

    private func startInfo(_ o: CatchUpSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let start = o.trackingStart {
                Text("Catch-up starts from \(CatchUpText.dayTitle(start.day, calendar: calendar)).").font(.subheadline)
                Text(start.explanation + " Only the last \(TallyCatchUpConfig().suggestionWindowDays) days are suggested; you can choose older days yourself.")
                    .font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Catch-up starts once you've recorded or reviewed something.").font(.subheadline)
            }
            Button("Change Start Day") { showStartDay = true }.font(.subheadline).frame(minHeight: 44)
        }
        .card()
    }

    private func pathButton(_ title: String, detail: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { pathLabel(title, detail: detail, systemImage: systemImage) }
            .buttonStyle(.plain)
    }

    private func pathLabel(_ title: String, detail: String, systemImage: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage).font(.title3).foregroundStyle(Theme.brand).frame(minWidth: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Actions

    private func perform(_ action: CatchUpAction) {
        switch action {
        case .reviewDays(let range):
            workspace.startSession(range, app: app)
            path = [.session]
        case .importStatement:
            capture.start(.files)
        case .recordCheckIn:
            showCheckIn = true
        case .openInbox, .openStatement:
            break // Navigation links.
        }
    }
}

/// One suggested step with its reason. Inbox and statement steps open the existing screens.
struct CatchUpRecommendationRow: View {
    let recommendation: CatchUpRecommendation
    let calendar: Calendar
    let perform: (CatchUpAction) -> Void

    var body: some View {
        switch recommendation.action {
        case .openInbox(let filter):
            NavigationLink { FinancialInboxView(filter: filter) } label: { label }.buttonStyle(.plain)
        case .openStatement(let id):
            NavigationLink { StatementDetailView(statementId: id) } label: { label }.buttonStyle(.plain)
        case .reviewDays, .importStatement, .recordCheckIn:
            Button { perform(recommendation.action) } label: { label }.buttonStyle(.plain)
        }
    }

    private var label: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: recommendation.systemImage).foregroundStyle(Theme.brand).frame(minWidth: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(recommendation.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.brand)
                if case .reviewDays(let range) = recommendation.action {
                    Text(CatchUpText.rangeTitle(range, calendar: calendar)).font(.caption.weight(.medium))
                }
                Text(recommendation.reason).font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
        }
        .padding(10)
        .frame(minHeight: 44)
        .background(Theme.brand.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows why, then opens this step.")
    }
}

/// Statements that touch the chosen days: what was read, matched and still open. A statement covers
/// one account, so a day on it isn't complete because of it.
struct CatchUpStatementCoverageCard: View {
    let coverage: [CatchUpStatementCoverage]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Imported statements for these days").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(coverage) { c in
                NavigationLink { StatementDetailView(statementId: c.statement.id) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: FinancialInboxSource.statement.systemImage).foregroundStyle(Theme.brand).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.statement.displayName).font(.subheadline.weight(.semibold))
                            Text(CatchUpText.lines(c.lines)).font(.caption).foregroundStyle(Theme.textSecondary)
                            Text(c.statement.hasOpenWork ? "Still needs a look before it's reconciled." : "Nothing left to decide on it.")
                                .font(.caption).foregroundStyle(c.statement.hasOpenWork ? Theme.warning : Theme.textSecondary)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
            }
            Text("A statement covers one account. Cash, other cards and pending payments may not be on it, so a day isn't complete just because it appears here.")
                .font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .card()
    }
}

/// Words and dates for the Catch-Up screens, formatted in the user's locale and time zone.
enum CatchUpText {
    static func dayTitle(_ day: DayKey, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        style.timeZone = calendar.timeZone
        return day.noon(in: calendar).formatted(style)
    }

    static func rangeTitle(_ range: CatchUpRange, calendar: Calendar) -> String {
        let days = range.dayCount == 1 ? "1 day" : "\(range.dayCount) days"
        if range.first == range.last { return "\(dayTitle(range.first, calendar: calendar)) · \(days)" }
        return "\(dayTitle(range.first, calendar: calendar)) – \(dayTitle(range.last, calendar: calendar)) · \(days)"
    }

    static func lines(_ l: CatchUpDayStatementLines) -> String {
        guard l.total > 0 else { return "No lines dated in these days." }
        var parts = [l.total == 1 ? "1 line" : "\(l.total) lines"]
        if l.confirmed > 0 { parts.append("\(l.confirmed) matched or added") }
        if l.open > 0 { parts.append("\(l.open) to decide") }
        if l.skipped > 0 { parts.append("\(l.skipped) skipped") }
        return parts.joined(separator: " · ")
    }
}

// MARK: Choosing days

/// Choose which days to go through. Nothing is marked reviewed; the session only visits open days.
struct CatchUpRangePicker: View {
    @Environment(AppContainer.self) private var app
    let workspace: CatchUpWorkspace
    @Binding var path: [CatchUpScreen]
    @State private var presetDays: [CatchUpDay] = []
    @State private var customFrom = Date.now
    @State private var customThrough = Date.now
    @State private var customOpen: Int?
    @State private var didSetDefaults = false

    private var calendar: Calendar { app.finance.calendar }
    private var today: DayKey { DayKey(.now, calendar: calendar) }
    /// Quick ranges never reach back before the tracking start (a custom range can).
    private var presets: [CatchUpPreset] {
        TallyCatchUpService.presetRanges(today: today, start: workspace.overview?.trackingStart?.day)
    }
    private var customRange: CatchUpRange? {
        TallyCatchUpService.customRange(from: DayKey(customFrom, calendar: calendar), through: DayKey(customThrough, calendar: calendar), today: today)
    }

    var body: some View {
        BrandList {
            Section {
                Text("TallySeam shows each day's records and you decide. Days aren't marked reviewed for you, and an empty day is never counted as a day without spending.")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            Section {
                ForEach(presets) { preset in
                    Button { start(preset.range) } label: {
                        LabeledContent(presetTitle(preset)) {
                            Text(openText(open(in: preset.range))).font(.subheadline)
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityHint("Starts a catch-up session for these days.")
                }
            } header: {
                Text("Quick ranges")
            } footer: {
                if presets.isEmpty { Text("Catch-up counts from today, so there are no earlier days in a quick range. Choose a custom range below.") }
            }
            Section {
                DateRow("From", date: $customFrom, in: ...Date.now)
                DateRow("Through", date: $customThrough, in: ...Date.now)
                if let range = customRange {
                    LabeledContent(CatchUpText.rangeTitle(range, calendar: calendar)) {
                        Text(customOpen.map(openText) ?? "…")
                    }
                    .font(.footnote)
                    Button("Start with These Days") { start(range) }.frame(minHeight: 44)
                }
            } header: {
                Text("Custom range")
            } footer: {
                Text("Up to \(TallyCatchUpConfig.maximumRangeDays) days. Days before you started using TallySeam can be chosen too; they're never counted as missed on their own.")
            }
        }
        .brandScreen()
        .navigationTitle("Choose Days")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: presets.last?.range) { loadPresets() }
        .task(id: customRange) { loadCustom() }
    }

    private func loadPresets() {
        if !didSetDefaults {
            didSetDefaults = true
            customFrom = calendar.date(byAdding: .day, value: -7, to: .now) ?? .now
            customThrough = calendar.date(byAdding: .day, value: -1, to: .now) ?? .now
        }
        guard let widest = presets.last?.range else { presetDays = []; return }
        presetDays = (try? TallyCatchUpLoader.days(in: widest, dailyReviews: app.dailyReviews, today: today, calendar: calendar)) ?? []
    }

    private func loadCustom() {
        guard let range = customRange else { customOpen = nil; return }
        let days = (try? TallyCatchUpLoader.days(in: range, dailyReviews: app.dailyReviews, today: today, calendar: calendar)) ?? []
        customOpen = days.filter { $0.state.isOutstanding }.count
    }

    private func open(in range: CatchUpRange) -> Int {
        presetDays.filter { range.contains($0.day) && $0.state.isOutstanding }.count
    }

    private func presetTitle(_ preset: CatchUpPreset) -> String {
        !preset.isShortened ? "Previous \(preset.days) days"
            : "Since \(CatchUpText.dayTitle(preset.range.first, calendar: calendar)) (\(preset.range.dayCount) days)"
    }

    private func openText(_ n: Int) -> String {
        n == 0 ? "All reviewed" : (n == 1 ? "1 to look at" : "\(n) to look at")
    }

    private func start(_ range: CatchUpRange) {
        workspace.startSession(range, app: app)
        path = [.session]
    }
}

/// The day catch-up counts from. Changing it never marks a day reviewed or removes a review.
struct CatchUpStartDaySheet: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    let workspace: CatchUpWorkspace
    @State private var chosen = Date.now

    private var calendar: Calendar { app.finance.calendar }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    DateRow("Start from", date: $chosen, in: ...Date.now)
                } footer: {
                    Text("Days before this aren't suggested for catch-up. They aren't marked reviewed, nothing is deleted, and you can still review them any time.")
                }
                Section {
                    Button("Use This Day") {
                        app.catchUp.preferences.setChosenStartDay(DayKey(chosen, calendar: calendar))
                        dismiss()
                    }
                    Button("Use Automatic Start") {
                        app.catchUp.preferences.setChosenStartDay(nil)
                        dismiss()
                    }
                } footer: {
                    Text("Automatic: the earlier of the first day you reviewed and the day you started recording in TallySeam. Older records imported later don't move it back.")
                }
            }
            .navigationTitle("Catch-Up Start")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                if let day = workspace.overview?.trackingStart?.day { chosen = day.noon(in: calendar) }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
