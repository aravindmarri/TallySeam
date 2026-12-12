import SwiftUI

// Momentum Phase 16: the iPhone side of TallySeam on Apple Watch. Captures from the watch become drafts only here,
// inside the app lock; the Settings section appears only once the watch app is installed.

extension View {
    /// Saves payments noted on Apple Watch as unfinished Financial Inbox drafts while TallySeam is unlocked and active.
    func watchCaptureProcessing() -> some View { modifier(WatchCaptureProcessor()) }
}

struct WatchCaptureProcessor: ViewModifier {
    @Environment(AppContainer.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content.task(id: token) { process() }
    }

    private var token: Int {
        var h = Hasher()
        h.combine(WatchCaptureCenter.shared.waiting.count)
        h.combine(scenePhase == .active)
        h.combine(app.lock.isLocked)
        h.combine(app.onboarding == nil)
        return h.finalize()
    }

    private func process() {
        guard TallyTapGate.mayProcess(sceneIsActive: scenePhase == .active, appIsLocked: app.lock.isLocked,
                                      onboardingShowing: app.onboarding != nil) else { return }
        let center = WatchCaptureCenter.shared
        guard !center.waiting.isEmpty else { return }
        if center.process(into: app.inboxDrafts, now: .now).saved > 0 {
            // The watch's inbox count follows.
            TallyGlanceWriter.refresh(app: app)
        }
    }
}

/// Shown in Settings only when TallySeam's watch app is installed on a paired Apple Watch.
struct WatchSettingsSection: View {
    @Environment(AppContainer.self) private var app
    @AppStorage(WatchPreferences.pausedKey) private var paused = false
    @AppStorage(WatchPreferences.showAmountsKey) private var showAmounts = false

    var body: some View {
        if WatchBridge.shared.isWatchAppInstalled {
            Section {
                Toggle("Share with Apple Watch", isOn: Binding(get: { !paused }, set: { paused = !$0 }))
                if !paused {
                    Toggle("Show Amounts on Apple Watch", isOn: $showAmounts)
                }
            } header: {
                Text("Apple Watch")
            } footer: {
                Text(paused
                     ? "Your watch has forgotten what TallySeam sent it. Payments you note on the watch still arrive in the Financial Inbox."
                     : "Your watch shows today's allowance status, your rings and how many entries wait in the inbox\(showAmounts ? ", with amounts" : ", without amounts"). With app lock on, it shows only that TallySeam is locked. Payments you note on the watch wait in the Financial Inbox for you to finish.")
            }
            .onChange(of: paused) { _, _ in TallyGlanceWriter.refresh(app: app) }
            .onChange(of: showAmounts) { _, _ in TallyGlanceWriter.refresh(app: app) }
        }
    }
}
