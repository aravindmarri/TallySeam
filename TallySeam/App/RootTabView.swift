import SwiftUI
import SwiftData

struct RootTabView: View {
    @Environment(AppContainer.self) private var app
    @Query private var settings: [AppSettings]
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
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            app.diagnostics.log(.memoryWarning)
        }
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
