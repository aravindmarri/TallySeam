import SwiftUI
import SwiftData

/// The guided session: the chosen days, one at a time. Each day is closed with Tally Daily's own
/// rules and repository, and new transactions go through Quick Capture. Nothing is marked reviewed
/// for the user, and skipping a day leaves it open.
struct CatchUpSessionView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query private var settings: [AppSettings]
    let workspace: CatchUpWorkspace
    @Binding var path: [CatchUpScreen]
    @State private var showDays = false
    @State private var confirmEnd = false
    @State private var endedEarly = false
    @State private var completion: CatchUpCompletion?

    private var calendar: Calendar { app.finance.calendar }
    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        Group {
            if let session = app.catchUp.session, workspace.sessionSnapshot?.range == session.range {
                let days = workspace.sessionDays
                let progress = TallyCatchUpService.progress(session, days: days)
                if progress.isFinished || endedEarly {
                    finished(session: session, days: days)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Theme.spacing) {
                            progressHeader(session, progress)
                            if let day = session.currentDay ?? TallyCatchUpService.openDays(session, days: days).first {
                                CatchUpDayContent(day: day, workspace: workspace, session: sessionActions(session, days: days, day: day))
                                    .id(day)
                            }
                        }
                        .padding()
                    }
                }
            } else if app.catchUp.session == nil {
                ContentUnavailableView {
                    Label("No catch-up session", systemImage: "calendar")
                } description: {
                    Text("Choose some days to go through, or open the calendar.")
                } actions: {
                    Button("Choose Days") { path = [.ranges] }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).accessibilityLabel("Reading the session")
            }
        }
        .brandScreen()
        .navigationTitle("Catch Up")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .task(id: workspace.token(app)) { workspace.refresh(app: app, currency: currency) }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
            workspace.generation &+= 1
            workspace.inbox.generation &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: FinancialInboxDismissals.didChange)) { _ in workspace.inbox.generation &+= 1 }
        .sheet(isPresented: $showDays) { daysSheet }
        .confirmationDialog("End this catch-up session?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End and See Summary") { endedEarly = true }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Days you reviewed stay reviewed. Days you didn't get to stay open for later.") }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if app.catchUp.session != nil && !endedEarly {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { showDays = true } label: { Label("Days in This Session", systemImage: "list.bullet") }
                    Button { path.append(.calendar) } label: { Label("Calendar", systemImage: "calendar") }
                    Button { pause() } label: { Label("Pause Session", systemImage: "pause.circle") }
                    Button(role: .destructive) { confirmEnd = true } label: { Label("End Session", systemImage: "stop.circle") }
                } label: {
                    Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("Session options")
            }
        }
    }

    private func progressHeader(_ session: CatchUpSession, _ p: CatchUpSessionProgress) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(CatchUpText.rangeTitle(session.range, calendar: calendar)).font(.subheadline.weight(.semibold))
            ProgressView(value: p.fractionReviewed).tint(Theme.brand)
            HStack {
                Text(p.summary).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text("\(p.reviewed) of \(p.selectedDays) reviewed").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Session progress")
        .accessibilityValue("\(p.reviewed) of \(p.selectedDays) days reviewed. \(p.summary).")
        .card()
    }

    private func sessionActions(_ session: CatchUpSession, days: [CatchUpDay], day: DayKey) -> CatchUpDaySessionActions {
        let next = TallyCatchUpService.nextDay(after: day, session: session, days: days)
        return CatchUpDaySessionActions(
            nextDay: next,
            isSkipped: session.isSkipped(day),
            skip: { app.catchUp.skip(day, days: workspace.sessionDays) },
            next: { app.catchUp.next(days: workspace.sessionDays) },
            pause: { pause() })
    }

    private func pause() {
        app.catchUp.pause(now: .now)
        app.catchUpRoute = nil
    }

    // MARK: Days list

    private var daysSheet: some View {
        NavigationStack {
            List {
                if let session = app.catchUp.session {
                    ForEach(workspace.sessionDays.filter { $0.state != .future }) { d in
                        Button {
                            app.catchUp.select(d.day)
                            showDays = false
                        } label: {
                            HStack(spacing: 12) {
                                DailyDayMark(state: d.state, isToday: false, size: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(DailyTallyWording.longDate(d.day, calendar: calendar)).font(.subheadline)
                                    Text(session.isSkipped(d.day) && d.state.isOutstanding ? "Skipped for now" : d.state.title)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if d.day == session.currentDay { Image(systemName: "location.fill").foregroundStyle(Theme.brand).accessibilityHidden(true) }
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(DailyTallyWording.longDate(d.day, calendar: calendar)): \(session.isSkipped(d.day) && d.state.isOutstanding ? "Skipped for now" : d.state.title)")
                        .accessibilityHint("Goes to this day.")
                    }
                }
            }
            .navigationTitle("Days in This Session")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showDays = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Completion

    @ViewBuilder
    private func finished(session: CatchUpSession, days: [CatchUpDay]) -> some View {
        if let summary = completion {
            completionView(summary)
        } else {
            // Worked out once, when the session ends (a few counts read from the store).
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                .task {
                    let summary = makeCompletion(session: session, days: days)
                    completion = summary
                    // A finished session with enough days reviewed counts once toward The Comeback.
                    app.achievements.didFinishCatchUp(sessionId: session.id,
                                                      events: TallyCatchUpService.completionEvents(summary, daysAway: nil, inboxBefore: nil, inboxAfter: 0),
                                                      now: .now)
                }
        }
    }

    private func completionView(_ summary: CatchUpCompletion) -> some View {
        CatchUpCompletionView(completion: summary, onDone: {
            app.catchUp.end()
            completion = nil
            endedEarly = false
            path = []
        }, onReviewSkipped: summary.skippedDays > 0 ? {
            app.catchUp.clearSkipped(days: workspace.sessionDays)
            endedEarly = false
            completion = nil
        } : nil)
    }

    private func makeCompletion(session: CatchUpSession, days: [CatchUpDay]) -> CatchUpCompletion {
        let context = app.persistence.context
        let added = (try? TallyCatchUpLoader.recordsAdded(context: context, since: session.startedAt, range: session.range, calendar: calendar)) ?? 0
        var attribution: CatchUpAttribution?
        if let baseline = app.catchUp.baseline, baseline.sessionId == session.id {
            attribution = try? TallyCatchUpLoader.attribution(context: context, baseline: baseline, finishedDrafts: app.inboxDrafts.finishedDrafts,
                                                              since: session.startedAt)
        }
        return TallyCatchUpService.completion(session: session, days: days, recordsAdded: added, attribution: attribution,
                                              remainingTasks: workspace.overview?.tasks ?? [])
    }
}

/// What a day in a session can do besides closing the day.
struct CatchUpDaySessionActions {
    var nextDay: DayKey?
    var isSkipped: Bool
    var skip: () -> Void
    var next: () -> Void
    var pause: () -> Void
}

/// One day outside a session (from the calendar).
struct CatchUpStandaloneDayView: View {
    @Environment(AppContainer.self) private var app
    @Query private var settings: [AppSettings]
    let day: DayKey
    let workspace: CatchUpWorkspace

    var body: some View {
        ScrollView {
            CatchUpDayContent(day: day, workspace: workspace, session: nil).padding()
        }
        .brandScreen()
        .navigationTitle("Review a Day")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: workspace.token(app)) { workspace.refresh(app: app, currency: settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode) }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
            workspace.generation &+= 1
            workspace.inbox.generation &+= 1
        }
    }
}

/// A day's review inside Catch-Up: its records by currency, waiting inbox items with a known date on
/// this day, statement lines dated this day, and Tally Daily's own ways to close it. Reuses
/// `DailyReviewModel`, `DailyReviewRules` and the repository, so the rules are the same everywhere.
struct CatchUpDayContent: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var settings: [AppSettings]
    let day: DayKey
    let workspace: CatchUpWorkspace
    let session: CatchUpDaySessionActions?
    @State private var model: DailyReviewModel
    @State private var quickCapture: QuickCaptureRoute?
    @State private var editorRoute: TransactionEditorRoute?
    @State private var pendingDeclaration: DailyDeclaration?
    @State private var capture = FinancialInboxCapture()
    @State private var lines: CatchUpDayStatementLines?
    @State private var generation = 0

    init(day: DayKey, workspace: CatchUpWorkspace, session: CatchUpDaySessionActions?) {
        self.day = day
        self.workspace = workspace
        self.session = session
        _model = State(initialValue: DailyReviewModel(day: day, today: DayKey(.now, calendar: .current)))
    }

    private var calendar: Calendar { app.finance.calendar }
    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    private var inboxItems: [FinancialInboxItem] { workspace.inbox.snapshot?.items(on: day) ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.spacing) {
            header
            if let s = model.summary {
                if case .needsAnotherReview(_, let change) = s.state { changeNotice(change, review: s.review) }
                if let d = model.justConfirmed { confirmedCard(d) }
                if model.isFuture {
                    Text("This day hasn't started yet, so there's nothing to review.").font(.subheadline).foregroundStyle(.secondary).card()
                } else {
                    DailyTotalsCard(activity: s.activity)
                    if !s.records.isEmpty { DailyRecordsCard(records: s.records) { editorRoute = .edit($0) } }
                    inboxSection
                    statementSection
                    missingDetails(s)
                    addActions
                    if model.justConfirmed == nil { closeActions }
                    sessionButtons
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.justConfirmed)
        .sensoryFeedback(.success, trigger: model.confirmCount)
        .task(id: "\(generation)-\(workspace.statements.count)") { load() }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in generation &+= 1 }
        .financialInboxCapture($capture, currency: currency, day: day)
        .sheet(item: $quickCapture, onDismiss: afterQuickCapture) { route in
            QuickCaptureView(route: route, currencyCode: currency, saver: app.transactions, drafts: app.inboxDrafts, movements: app.movements)
        }
        .sheet(item: $editorRoute) { TransactionEditorView(route: $0) }
        .confirmationDialog(pendingDeclaration == .noActivity ? "No financial activity on this day?" : "No spending on this day?",
                            isPresented: Binding(get: { pendingDeclaration != nil }, set: { if !$0 { pendingDeclaration = nil } }),
                            titleVisibility: .visible) {
            if let d = pendingDeclaration {
                Button(d == .noActivity ? "No Financial Activity" : "No Spending") { confirm(d) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This is your own note for the day. TallySeam doesn't check it against your bank, and you can change it later.")
        }
        .alert("Can't Save", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
    }

    private func load() {
        model.load(repository: app.dailyReviews, calendar: calendar, now: .now)
        if let range = CatchUpRange(first: day, last: day) {
            lines = try? TallyCatchUpLoader.statementCoverage(context: app.persistence.context, statements: workspace.statements, range: range,
                                                              calendar: calendar).byDay[day]
        }
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(DailyTallyWording.dayTitle(day, today: model.today, calendar: calendar)).font(.title.weight(.bold))
            Text(DailyTallyWording.longDate(day, calendar: calendar)).font(.subheadline).foregroundStyle(.secondary)
            if let s = model.summary {
                let style = DailyDayStyle(s.state)
                Label(session?.isSkipped == true && s.state.isOutstanding ? "Skipped for now" : s.state.title,
                      systemImage: style.systemImage.isEmpty ? "circle.dashed" : style.systemImage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(style.tint)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28)
                    .background(style.tint.opacity(0.12), in: Capsule())
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func changeNotice(_ change: DailyChange, review: DailyReviewRecord?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Worth another look", systemImage: "arrow.triangle.2.circlepath").font(.headline).foregroundStyle(Theme.warning)
            Text(change.explanation).font(.subheadline)
            if let at = review?.reviewedAt {
                Text("Your earlier review from \(at.formatted(date: .abbreviated, time: .shortened)) is kept. Confirm the day again when it looks right.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    private func confirmedCard(_ d: DailyDeclaration) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(d == .noActivity ? "No activity noted for this day." : "This day is reviewed.",
                  systemImage: d == .noActivity ? "moon.stars.fill" : "checkmark.circle.fill")
                .font(.headline).foregroundStyle(Theme.brand)
            if let session, let next = session.nextDay {
                Button { session.next() } label: {
                    Text("Review Next Day · \(CatchUpText.dayTitle(next, calendar: calendar))").font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(Theme.onBrand)
                }
                .buttonStyle(.borderedProminent).tint(Theme.brand)
            }
            Button("Review Again") { model.reviewAgain() }.font(.subheadline).frame(minHeight: 44)
        }
        .card()
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var inboxSection: some View {
        let items = inboxItems
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(items.count == 1 ? "1 inbox item from this day" : "\(items.count) inbox items from this day").font(.headline)
                ForEach(items.prefix(4)) { item in
                    NavigationLink { FinancialInboxDetailView(itemId: item.id, model: workspace.inbox, order: items) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.source.systemImage).foregroundStyle(Theme.brand).frame(width: 24).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.subheadline).lineLimit(1)
                                Label(item.status.title, systemImage: item.status.systemImage).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let amount = item.amountMinorUnits, let code = item.currencyCode {
                                Text(CurrencyMath.format(amount, currencyCode: code)).font(.subheadline.monospacedDigit())
                            }
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                    }
                    .buttonStyle(.plain)
                }
                if items.count > 4 {
                    NavigationLink("Show all \(items.count)") { FinancialInboxView(day: day) }.font(.subheadline).frame(minHeight: 44)
                }
                Text("Only items whose payment date is known are shown here. A file imported today isn't assumed to be from today.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .card()
        }
    }

    @ViewBuilder
    private var statementSection: some View {
        if let l = lines, l.total > 0 {
            VStack(alignment: .leading, spacing: 8) {
                Text("On your imported statements").font(.headline)
                Text(CatchUpText.lines(l)).font(.subheadline)
                ForEach(workspace.statements.filter { l.statementIds.contains($0.id) }) { st in
                    NavigationLink { StatementDetailView(statementId: st.id) } label: {
                        Label(st.displayName, systemImage: FinancialInboxSource.statement.systemImage).font(.subheadline).frame(minHeight: 44)
                    }
                }
                Text("Lines are placed by their transaction date. A statement covers one account, so cash and other cards may be missing.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .card()
        }
    }

    @ViewBuilder
    private func missingDetails(_ s: DailyDaySummary) -> some View {
        let n = s.records.filter { !TallyConfidenceService.missingDetails($0).isEmpty }.count
        if n > 0 {
            Label(n == 1 ? "1 record is missing a category" : "\(n) records are missing a category", systemImage: "tag")
                .font(.subheadline).card()
        }
    }

    private var addActions: some View {
        VStack(spacing: 10) {
            actionButton("Add Missing Transaction", systemImage: "plus.circle.fill") { quickCapture = .newOnDay(.expense, day) }
                .accessibilityHint("Opens Quick Add dated \(DailyTallyWording.longDate(day, calendar: calendar)).")
            // Momentum Phase 9: say it instead; dated this day unless another day is said.
            actionButton("Speak an Entry", systemImage: "mic.fill") { capture.start(.voice) }
                .accessibilityHint("Say or type what you paid. You review it before anything is saved.")
            HStack(spacing: 10) {
                Menu {
                    if capture.cameraAvailable {
                        Button { capture.start(.camera) } label: { Label(FinancialInboxCaptureMethod.camera.title, systemImage: "camera") }
                    }
                    Button { capture.start(.photoLibrary) } label: { Label(FinancialInboxCaptureMethod.photoLibrary.title, systemImage: "photo") }
                    // Momentum Phase 8: several payment screenshots at once, each reviewed on its own.
                    Button { capture.start(.bankingScreenshot) } label: {
                        Label(FinancialInboxCaptureMethod.bankingScreenshot.title, systemImage: FinancialInboxCaptureMethod.bankingScreenshot.systemImage)
                    }
                } label: {
                    Label("Scan or Import", systemImage: "doc.viewfinder").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered).tint(Theme.brand)
                NavigationLink { FinancialInboxView(day: day) } label: {
                    Label("Inbox Items", systemImage: "tray").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered).tint(Theme.brand)
            }
        }
    }

    private func actionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .tint(Theme.brand)
    }

    private var closeActions: some View {
        let allowed = model.allowedDeclarations
        return VStack(spacing: 10) {
            if allowed.contains(.allRecorded) {
                Button { confirm(.allRecorded) } label: {
                    Text("Everything Is Recorded").font(.headline).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(Theme.onBrand)
                }
                .buttonStyle(.borderedProminent).tint(Theme.brand)
            }
            if allowed.contains(.noSpending) {
                Button { pendingDeclaration = .noSpending } label: {
                    Text("No Spending").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered).tint(Theme.brand)
            }
            if allowed.contains(.noActivity) {
                Button { pendingDeclaration = .noActivity } label: {
                    Text("No Financial Activity").font(.headline).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(Theme.onBrand)
                }
                .buttonStyle(.borderedProminent).tint(Theme.brand)
            }
            Text("Closing a day is your own confirmation. It doesn't verify anything with your bank, and you can still change records afterwards.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    @ViewBuilder
    private var sessionButtons: some View {
        if let session {
            HStack(spacing: 10) {
                if model.summary?.state.isOutstanding == true {
                    Button { session.skip() } label: {
                        Text(session.isSkipped ? "Keep Skipped" : "Skip for Now").font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint("Leaves this day open and moves on. You can come back to it.")
                }
                if model.justConfirmed == nil, session.nextDay != nil {
                    Button { session.next() } label: {
                        Text("Next Day").font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint("Moves to the next day without changing this one.")
                }
            }
            Button("Pause Session") { session.pause() }.font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    // MARK: Actions

    private func confirm(_ d: DailyDeclaration) {
        if let confirmation = model.confirm(d, repository: app.dailyReviews, calendar: calendar, now: .now) {
            app.achievements.didConfirmReview(confirmation, now: .now)
        }
        app.dailyReminders.refresh()
    }

    /// Quick Capture's hand-offs ("Open Full Editor", "Review") continue here; the session stays.
    private func afterQuickCapture() {
        if let route = app.pendingEditorRoute {
            app.pendingEditorRoute = nil
            editorRoute = route
        }
        generation &+= 1
    }
}

/// The end of a session: what was done (only what can be attributed to it), what is left (all
/// optional), and never a claim that records are complete.
struct CatchUpCompletionView: View {
    let completion: CatchUpCompletion
    let onDone: () -> Void
    let onReviewSkipped: (() -> Void)?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing) {
                VStack(spacing: 10) {
                    Image(systemName: completion.isFullyReviewed ? "checkmark.seal.fill" : "flag.checkered")
                        .font(.system(size: 52)).foregroundStyle(Theme.brand)
                        .accessibilityHidden(true)
                    Text(completion.headline).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                    Text(completion.message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)

                VStack(alignment: .leading, spacing: 8) {
                    Text("During this session").font(.headline)
                    row("Days reviewed", completion.daysReviewed)
                    row("Records looked over on those days", completion.recordsLookedOver)
                    row("Records added for these days", completion.recordsAdded)
                    if let a = completion.attribution {
                        row("Receipts recorded or attached", a.receiptsRecorded)
                        row("Unfinished entries finished", a.draftsFinished)
                        row("Statement lines resolved", a.statementLinesResolved)
                    } else {
                        Text("Receipts, entries and statement lines handled before TallySeam last closed aren't counted here.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if completion.skippedDays > 0 { row("Days skipped for now", completion.skippedDays) }
                    if completion.remainingDays > 0 { row("Days not reached", completion.remainingDays) }
                }
                .card()

                if !completion.optionalTasks.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Still waiting, whenever you like").font(.headline)
                        ForEach(completion.optionalTasks) { t in
                            Label(t.title, systemImage: t.systemImage).font(.subheadline)
                        }
                    }
                    .card()
                }

                if let onReviewSkipped {
                    Button(action: onReviewSkipped) {
                        Text("Review Skipped Days").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered).tint(Theme.brand)
                }
                Button(action: onDone) {
                    Text("Done").font(.headline).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(Theme.onBrand)
                }
                .buttonStyle(.borderedProminent).tint(Theme.brand)
            }
            .padding()
        }
    }

    private func row(_ title: String, _ value: Int) -> some View {
        LabeledContent(title) { Text("\(value)").monospacedDigit() }.font(.subheadline)
    }
}
