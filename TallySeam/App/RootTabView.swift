import SwiftUI
import SwiftData

struct RootTabView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.launchAnimationVisible) private var launchAnimationVisible
    @Query private var settings: [AppSettings]
    @Query private var bills: [RecurringBill]
    /// The expense editor opened from the guide's last step. Cancelling it saves nothing.
    @State private var editorRoute: TransactionEditorRoute?

    private var colorScheme: ColorScheme? {
        // The guide shows a choice right away, and leaving it without saving puts the old one back.
        let chosen = app.onboarding == nil ? nil : app.setup?.draft.appearance
        return switch chosen ?? settings.first?.preferredAppearance ?? .system {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var body: some View {
        // The guide replaces the tabs instead of covering them, so the lock and privacy screen stay on top of it.
        ZStack {
            if let mode = app.onboarding {
                OnboardingView(mode: mode, onFinish: finishOnboarding)
                    .transition(.opacity)
            } else {
                tabs
                // Phase 7: unlocks waiting to be shown appear over Home once nothing else is on screen.
                if let digest = app.achievements.presented {
                    TallyCelebrationView(digest: digest, haptics: app.achievements.hapticsEnabled,
                                         share: app.achievements.shareRequest(digest.achievements), onSeeAll: {
                        app.achievements.finishCelebration(now: .now)
                        app.selectedTab = .home
                        app.achievements.showGallery = true
                    }, onContinue: { withMotion(.content) { app.achievements.finishCelebration(now: .now) } })
                    .transition(.opacity)
                    .zIndex(1)
                }
            }
        }
        .task(id: celebrationToken) {
            // A short pause lets a closing sheet finish first; then it's checked again.
            guard celebrationIdle, !app.achievements.pending.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(700))
            withMotion(.content) { app.achievements.presentIfReady(isIdle: celebrationIdle) }
        }
        .preferredColorScheme(colorScheme)
        .sheet(item: $editorRoute) { TransactionEditorView(route: $0) }
        .sheet(item: quickCaptureBinding) { route in
            QuickCaptureView(route: route, currencyCode: settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode, app: app)
        }
        .sheet(item: inboxBinding) { FinancialInboxSheet(route: $0) }
        // Closing Catch-Up pauses a session in progress, so Home can offer to pick it up again.
        .sheet(item: catchUpBinding, onDismiss: { app.catchUp.pause(now: .now) }) { CatchUpSheet(route: $0) }
        .sheet(item: dailyReviewBinding) { DailyReviewView(route: $0) }
        // Phase 10: Tally Tap captures are saved here, inside the app lock, and shown once nothing else is on screen.
        .sheet(item: tallyTapBinding, onDismiss: { app.paymentCaptures.markReviewed() }) { TallyTapCapturesSheet(route: $0) }
        .tallyTapCaptureProcessing(mayPresent: sheetsIdle) { sheetsIdle }
        // Files shared from Photos, Files or another app: shown here, inside the app lock, once nothing else is on screen.
        .sharedItemsProcessing(mayPresent: sheetsIdle) { sheetsIdle }
        // Phase 16: payments noted on Apple Watch become inbox drafts here, inside the app lock.
        .watchCaptureProcessing()
        // Phase 12: a screen asked for by Siri, Spotlight, Shortcuts or the Action button opens only once TallySeam is
        // unlocked, active and nothing else is on screen.
        .sheet(item: allowanceBinding) { _ in
            DailyAllowanceSheet(currencyCode: settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode)
        }
        .sheet(item: billsBinding) { BillsSheet(route: $0) }
        .sheet(item: ringsBinding) { _ in TallyRingsSheet() }
        // What was said to Siri, or given by a shortcut: the Tally Voice review, where nothing is saved without the user.
        .sheet(item: siriEntryBinding) { route in
            TallyVoiceSheet(currency: settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode, day: nil, offersQuickAdd: true,
                            request: route.request)
        }
        .task(id: shortcutToken) { await openRequestedShortcut() }
        // Smart Check-Ins: at most one a day, only at the start of a visit, on Home, with nothing else going on.
        .smartCheckIns(isIdle: checkInIdle, isBusy: isBusy, isUsable: isUsable)
        // Bill reminders follow every change to a bill (paid, edited, paused, deleted, restored from a backup)
        // and are replanned when the app comes back, so dates that have passed roll forward.
        .task(id: billsFingerprint) { app.reminders.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { app.reminders.refresh() }
        }
        // Phase 12: the widgets' copy, and Phase 16: the watch's copy, only when the watch app is installed.
        .glanceRefresh()
        // What each account's next statement is waiting for follows every import, review and deletion.
        .statementFollowUpRefresh()
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in app.dailyReminders.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            app.dailyReminders.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            app.diagnostics.log(.memoryWarning)
        }
    }

    /// Something from here is on screen: the guide, a sheet or an editor.
    private var isShowingSheet: Bool {
        app.onboarding != nil || app.quickCapture != nil || app.dailyReview != nil || app.inbox != nil || app.catchUpRoute != nil
            || app.tallyTap != nil || app.allowanceRoute != nil || app.billsRoute != nil || editorRoute != nil || app.storyRoute != nil
            || app.checkInRoute != nil || app.receiptScan != nil || app.ringsRoute != nil || app.sharedItemsRoute != nil
            || app.siriEntryRoute != nil || app.isReadingReceipt
    }

    /// Work on files or data that nothing should cover.
    private var isImporting: Bool { app.isWorkingOnData || app.importCenter.isReading }

    /// Unlocked and in front of the person.
    private var isUsable: Bool { !app.lock.isLocked && !app.lock.isAuthenticating && scenePhase == .active }

    /// Nothing else on screen: no guide, sheet or editor, unlocked, active, and on Home. A celebration
    /// never interrupts saving, authentication or a warning.
    private var celebrationIdle: Bool { !isShowingSheet && !app.engagement.isOnScreen && isUsable && app.selectedTab == .home }

    /// New Tally Tap captures, shared files or a screen asked for from outside may open: no guide, sheet, editor or
    /// celebration from here is showing, TallySeam is unlocked and active, and no backup, restore or file is being worked on.
    /// What such work shows when it ends (where to save the backup, the result) would be dropped behind another sheet.
    private var sheetsIdle: Bool {
        !isShowingSheet && !app.engagement.isOnScreen && isUsable && app.achievements.presented == nil && !isImporting
    }

    /// The person is doing something, or something else is speaking to them.
    private var isBusy: Bool { isShowingSheet || app.achievements.presented != nil }

    /// A check-in comes last: after a celebration, a screen asked for by a reminder or a shortcut, new Tally Tap captures,
    /// and any work on data or files.
    private var checkInIdle: Bool {
        celebrationIdle && !launchAnimationVisible && app.achievements.presented == nil && app.achievements.pending.isEmpty
            && AppShortcutRouter.shared.pending == nil && app.paymentCaptures.waiting.isEmpty && app.sharedItems.unseen.isEmpty && !isImporting
    }

    private var shortcutToken: Int {
        var h = Hasher()
        h.combine(AppShortcutRouter.shared.pending)
        h.combine(AppShortcutRouter.shared.requestedAt)
        h.combine(sheetsIdle)
        return h.finalize()
    }

    private func openRequestedShortcut() async {
        let router = AppShortcutRouter.shared
        guard let wanted = router.pending else { return }
        let isShowing = AppShortcutRouting.isShowing(wanted, in: app)
        if !isShowing {
            // A check-in makes way; the screen opens once it has gone.
            if app.engagement.presented != nil { app.engagement.stepAside() }
            // A screen's own sheet, such as an entry being edited, isn't known here. The request waits for it to close too.
            guard sheetsIdle, await PresentationProbe.uncovered(), sheetsIdle else { return }
        }
        let isDailyReminder = router.isFromDailyReminder
        guard let destination = router.take(now: .now) else { return }
        app.engagement.openedOnRequest(reminder: isDailyReminder, now: .now)
        if !isShowing { AppShortcutRouting.open(destination, in: app) }
    }

    private var celebrationToken: Int {
        var h = Hasher()
        h.combine(celebrationIdle)
        h.combine(app.achievements.pending)
        h.combine(app.achievements.presented?.id)
        return h.finalize()
    }

    private var quickCaptureBinding: Binding<QuickCaptureRoute?> {
        Binding(get: { app.quickCapture }, set: { app.quickCapture = $0 })
    }

    private var dailyReviewBinding: Binding<DailyReviewRoute?> {
        Binding(get: { app.dailyReview }, set: { app.dailyReview = $0 })
    }

    private var inboxBinding: Binding<FinancialInboxRoute?> {
        Binding(get: { app.inbox }, set: { app.inbox = $0 })
    }

    private var allowanceBinding: Binding<DailyAllowanceRoute?> {
        Binding(get: { app.allowanceRoute }, set: { app.allowanceRoute = $0 })
    }

    private var billsBinding: Binding<BillsRoute?> {
        Binding(get: { app.billsRoute }, set: { app.billsRoute = $0 })
    }

    private var ringsBinding: Binding<TallyRingsRoute?> {
        Binding(get: { app.ringsRoute }, set: { app.ringsRoute = $0 })
    }

    private var siriEntryBinding: Binding<SiriEntryRoute?> {
        Binding(get: { app.siriEntryRoute }, set: { app.siriEntryRoute = $0 })
    }

    private var tallyTapBinding: Binding<TallyTapRoute?> {
        Binding(get: { app.tallyTap }, set: { app.tallyTap = $0 })
    }

    private var catchUpBinding: Binding<CatchUpRoute?> {
        Binding(get: { app.catchUpRoute }, set: { app.catchUpRoute = $0 })
    }

    private var billsFingerprint: Int {
        var h = Hasher()
        for b in bills {
            h.combine(b.id); h.combine(b.title); h.combine(b.nextDueDate); h.combine(b.isActive)
            h.combine(b.expectedAmountMinorUnits); h.combine(b.currencyCode); h.combine(b.recurrenceRaw); h.combine(b.customIntervalDays)
        }
        return h.finalize()
    }

    /// Finishing or skipping both mark the guide done, so it never opens by itself again.
    private func finishOnboarding(_ outcome: OnboardingOutcome) {
        app.onboardingStore.markCompleted()
        app.selectedTab = outcome == .importStatement ? .scan : .home
        withMotion(.content) { app.closeSetup() }
        switch outcome {
        case .addExpense: editorRoute = .new(currencyCode: settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode)
        case .addBill: app.billsRoute = BillsRoute(startsNew: true)
        case .dashboard, .importStatement: break
        }
    }

    private var tabs: some View {
        @Bindable var app = app
        return TabView(selection: $app.selectedTab) {
            ReadsAgain { DashboardView() }
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AppTab.home)
            ReadsAgain { TransactionsView() }
                .tabItem { Label("Transactions", systemImage: "list.bullet.rectangle") }
                .tag(AppTab.transactions)
            ReceiptScannerView()
                .tabItem { Label("Import", systemImage: "doc.viewfinder") }
                .tag(AppTab.scan)
            ReadsAgain { ReportsView() }
                .tabItem { Label("Reports", systemImage: "chart.bar.xaxis") }
                .tag(AppTab.reports)
            ReadsAgain { SettingsView() }
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
    }
}

#Preview {
    let app = AppContainer.preview()
    return RootTabView()
        .environment(app)
        .modelContainer(app.persistence.container)
}
