import SwiftUI
import SwiftData

struct RootTabView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Query private var settings: [AppSettings]
    @Query private var bills: [RecurringBill]
    /// The expense editor opened from the guide's last step. Cancelling it saves nothing.
    @State private var editorRoute: TransactionEditorRoute?

    private var colorScheme: ColorScheme? {
        switch settings.first?.preferredAppearance ?? .system {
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
                    TallyCelebrationView(digest: digest, haptics: app.achievements.hapticsEnabled, onSeeAll: {
                        app.achievements.finishCelebration(now: .now)
                        app.selectedTab = .home
                        app.achievements.showGallery = true
                    }, onContinue: { app.achievements.finishCelebration(now: .now) })
                    .transition(.opacity)
                    .zIndex(1)
                }
            }
        }
        .task(id: celebrationToken) {
            // A short pause lets a closing sheet finish first; then it's checked again.
            guard celebrationIdle, !app.achievements.pending.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(700))
            app.achievements.presentIfReady(isIdle: celebrationIdle)
        }
        .preferredColorScheme(colorScheme)
        .sheet(item: $editorRoute) { TransactionEditorView(route: $0) }
        .sheet(item: quickCaptureBinding, onDismiss: openPendingEditor) { route in
            QuickCaptureView(route: route, currencyCode: settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode,
                             saver: app.transactions, drafts: app.inboxDrafts, movements: app.movements)
        }
        .sheet(item: inboxBinding) { FinancialInboxSheet(route: $0) }
        // Closing Catch-Up pauses a session in progress, so Home can offer to pick it up again.
        .sheet(item: catchUpBinding, onDismiss: { app.catchUp.pause(now: .now) }) { CatchUpSheet(route: $0) }
        .sheet(item: dailyReviewBinding) { DailyReviewView(route: $0) }
        // Phase 10: Tally Tap captures are saved here, inside the app lock, and shown once nothing else is on screen.
        .sheet(item: tallyTapBinding, onDismiss: { app.paymentCaptures.markReviewed() }) { TallyTapCapturesSheet(route: $0) }
        .tallyTapCaptureProcessing(mayPresent: sheetsIdle)
        // Phase 16: payments noted on Apple Watch become inbox drafts here, inside the app lock.
        .watchCaptureProcessing()
        .task { WatchBridge.shared.start() }
        // Phase 12: a screen asked for by Siri, Spotlight, Shortcuts or the Action button opens only once TallySeam is
        // unlocked, active and nothing else is on screen.
        .sheet(item: allowanceBinding) { _ in
            DailyAllowanceSheet(currencyCode: settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode)
        }
        .task(id: shortcutToken) { openRequestedShortcut() }
        // Bill reminders follow every change to a bill (paid, edited, paused, deleted, restored from a backup)
        // and are replanned when the app comes back, so dates that have passed roll forward.
        .task(id: billsFingerprint) { app.reminders.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                app.reminders.refresh()
                // Daily reminders are one-off and dated, so they are replanned whenever the app comes back
                // (after an update too), skipping days already reviewed.
                app.dailyReminders.refresh()
            }
            // Phase 12: the widgets' copy (only once the widget App Group exists; otherwise nothing is written). Phase 16:
            // the watch's copy too, only when the watch app is installed.
            if phase == .background || phase == .active { TallyGlanceWriter.refresh(app: app) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in app.dailyReminders.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            app.dailyReminders.refresh()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            app.diagnostics.log(.memoryWarning)
        }
    }

    /// Nothing else on screen: no guide, sheet or editor, unlocked, active, and on Home. A celebration
    /// never interrupts saving, authentication or a warning.
    private var celebrationIdle: Bool {
        app.onboarding == nil && app.quickCapture == nil && app.dailyReview == nil && app.inbox == nil && app.catchUpRoute == nil
            && app.tallyTap == nil && app.allowanceRoute == nil && editorRoute == nil && app.pendingEditorRoute == nil && !app.lock.isLocked
            && !app.lock.isAuthenticating && scenePhase == .active && app.selectedTab == .home
    }

    /// Tally Tap (Phase 10) may show new captures: no guide, sheet, editor or celebration from here is showing, and
    /// TallySeam is unlocked and active.
    private var sheetsIdle: Bool {
        app.onboarding == nil && app.quickCapture == nil && app.dailyReview == nil && app.inbox == nil && app.catchUpRoute == nil
            && app.tallyTap == nil && app.allowanceRoute == nil && editorRoute == nil && app.pendingEditorRoute == nil && !app.lock.isLocked
            && !app.lock.isAuthenticating && scenePhase == .active && app.achievements.presented == nil
    }

    private var shortcutToken: Int {
        var h = Hasher()
        h.combine(AppShortcutRouter.shared.pending)
        h.combine(AppShortcutRouter.shared.requestedAt)
        h.combine(sheetsIdle)
        return h.finalize()
    }

    private func openRequestedShortcut() {
        guard sheetsIdle, AppShortcutRouter.shared.pending != nil,
              let destination = AppShortcutRouter.shared.take(now: .now) else { return }
        AppShortcutRouting.open(destination, in: app)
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

    private var tallyTapBinding: Binding<TallyTapRoute?> {
        Binding(get: { app.tallyTap }, set: { app.tallyTap = $0 })
    }

    private var catchUpBinding: Binding<CatchUpRoute?> {
        Binding(get: { app.catchUpRoute }, set: { app.catchUpRoute = $0 })
    }

    /// "Open Full Editor" and "Review" in Quick Capture continue in the editor once the sheet has gone.
    private func openPendingEditor() {
        guard let route = app.pendingEditorRoute else { return }
        app.pendingEditorRoute = nil
        editorRoute = route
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
        app.selectedTab = .home
        withAnimation { app.onboarding = nil }
        if outcome == .addExpense {
            editorRoute = .new(currencyCode: settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode)
        }
    }

    private var tabs: some View {
        @Bindable var app = app
        return TabView(selection: $app.selectedTab) {
            DashboardView()
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AppTab.home)
            TransactionsView()
                .tabItem { Label("Transactions", systemImage: "list.bullet.rectangle") }
                .tag(AppTab.transactions)
            ReceiptScannerView()
                .tabItem { Label("Import", systemImage: "doc.viewfinder") }
                .tag(AppTab.scan)
            ReportsView()
                .tabItem { Label("Reports", systemImage: "chart.bar.xaxis") }
                .tag(AppTab.reports)
            SettingsView()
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
