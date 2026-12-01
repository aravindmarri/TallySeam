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
            }
        }
        .preferredColorScheme(colorScheme)
        .sheet(item: $editorRoute) { TransactionEditorView(route: $0) }
        // Bill reminders follow every change to a bill (paid, edited, paused, deleted, restored from a backup)
        // and are replanned when the app comes back, so dates that have passed roll forward.
        .task(id: billsFingerprint) { app.reminders.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { app.reminders.refresh() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            app.diagnostics.log(.memoryWarning)
        }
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
