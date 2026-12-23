import SwiftUI
import SwiftData

@main
struct TallySeamApp: App {
    @State private var launch: Result<AppContainer, Error>
    /// The launch animation (LaunchAnimation.swift). Decided once per process, so it plays on a cold launch only.
    @State private var showsLaunchAnimation: Bool
    /// Opening the data kept the user on the launch screen for a while, so the logo is shown finished, not drawn.
    private let slowStart: Bool
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Diagnostics start first and don't need the database. They do nothing unless the user enabled them.
        let diagnostics = DiagnosticsService.shared
        CrashDiagnosticsService.shared.refresh()
        ReminderTapHandler.install()
        // Before any screen: iOS may start TallySeam in the background only to hand over a payment noted on Apple Watch.
        Self.startWatchLink()
        PrivacyShield.hideAmountsInBackground()
        PrivacyShield.followApp()
        ScreenEntryPoints.install()
        // Deletes expired diagnostic records even when diagnostics are off. Off the main thread.
        Task.detached(priority: .utility) { DiagnosticsService.shared.performLaunchMaintenance() }
        let token = diagnostics.begin(.startup)
        let clock = ContinuousClock()
        let opening = clock.now
        let result = Result { try Self.makeContainer() }
        slowStart = LaunchSplashRules.isSlowStart(clock.now - opening)
        switch result {
        case .success:
            diagnostics.end(token)
            diagnostics.log(.appLaunched)
        case .failure(let error):
            diagnostics.end(token, error: error)
        }
        _launch = State(initialValue: result)
        // Never over the startup error screen, so a problem opening the data is shown straight away.
        var opened = false
        if case .success = result { opened = true }
        _showsLaunchAnimation = State(initialValue: LaunchSplashRules.plays(claimed: LaunchSplashGate.shared.claim(), opened: opened))
    }

    /// Not with demo data: that must never reach a real watch, nor take what one sends.
    @MainActor
    private static func startWatchLink() {
        #if DEBUG
        if ScreenshotDemo.isRequested { return }
        #endif
        WatchBridge.shared.start()
    }

    /// The app's container. A Debug build launched for the App Store screenshots gets an in-memory
    /// container with synthetic data instead (ScreenshotDemo.swift); Release builds always open the real store.
    @MainActor
    private static func makeContainer() throws -> AppContainer {
        #if DEBUG
        if ScreenshotDemo.isRequested { return try ScreenshotDemo.makeContainer() }
        #endif
        return try AppContainer.live()
    }

    @ViewBuilder
    private var root: some View {
        #if DEBUG
        if ComponentGallery.isRequested, ScreenshotDemo.isRequested {
            NavigationStack { ComponentGallery() }
                .preferredColorScheme(ProcessInfo.processInfo.arguments.contains(ScreenshotDemo.darkArgument) ? .dark : .light)
        } else {
            RootTabView()
        }
        #else
        RootTabView()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            // The animation only covers the app: everything below is created and shown at once, inside
            // the lock as before, and the privacy cover stays above it all.
            LaunchSplashHost(isPresented: $showsLaunchAnimation, slowStart: slowStart) {
                switch launch {
                case .success(let container):
                    LockGate { root }
                        .tint(Theme.brand)
                        .environment(container)
                        .modelContainer(container.persistence.container)
                case .failure(let error):
                    ContentUnavailableView {
                        Label("Unable to Open Data", systemImage: "exclamationmark.triangle")
                    } description: {
                        // Never delete or reset the store automatically.
                        Text("Your data was not changed. Restart the app; if this persists, contact support.\n\n\(error.localizedDescription)")
                    } actions: {
                        StartupDiagnosticsButton()
                    }
                }
            }
            // A tap on a widget. Out here so it is heard while TallySeam is locked too; the screen waits for the lock.
            .onOpenURL { ScreenEntryPoints.open($0) }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            DiagnosticsService.shared.flushMetrics()
        }
    }
}
