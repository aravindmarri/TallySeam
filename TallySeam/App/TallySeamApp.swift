import SwiftUI
import SwiftData

@main
struct TallySeamApp: App {
    @State private var launch: Result<AppContainer, Error>
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Diagnostics start first and don't need the database. They do nothing unless the user enabled them.
        let diagnostics = DiagnosticsService.shared
        CrashDiagnosticsService.shared.refresh()
        // Deletes expired diagnostic records even when diagnostics are off. Off the main thread.
        Task.detached(priority: .utility) { DiagnosticsService.shared.performLaunchMaintenance() }
        let token = diagnostics.begin(.startup)
        let result = Result { try Self.makeContainer() }
        switch result {
        case .success:
            diagnostics.end(token)
            diagnostics.log(.appLaunched)
        case .failure(let error):
            diagnostics.end(token, error: error)
        }
        _launch = State(initialValue: result)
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

    var body: some Scene {
        WindowGroup {
            switch launch {
            case .success(let container):
                LockGate { RootTabView() }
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
        .onChange(of: scenePhase) { _, phase in
            guard phase == .background else { return }
            DiagnosticsService.shared.flushMetrics()
        }
    }
}
