import SwiftUI

/// Shows the app only when unlocked, and covers it with a privacy screen whenever the app isn't active
/// (app switcher, Control Center, incoming calls), so balances never appear in the app snapshot.
/// `PrivacyShield` covers sheets and full-screen covers too; the cover below is kept as a fallback.
struct LockGate<Content: View>: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.launchAnimationVisible) private var launchAnimationVisible
    let content: Content
    /// Prompt automatically only after returning from the background. The Face ID sheet itself makes the
    /// app inactive, so prompting on every return to active would repeat after the user cancels.
    @State private var promptOnActive = false

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        ZStack {
            if app.lock.isPreferenceUnreadable {
                SettingsUnreadableView()
            } else if app.lock.isLocked {
                LockScreenView()
            } else {
                content
            }
            if scenePhase != .active {
                PrivacyCoverView().transition(.opacity)
            }
        }
        .onChange(of: scenePhase) { _, phase in
            PrivacyShield.shared.update(for: phase)
            if phase == .background { leave() }
            if phase == .active { app.engagement.opened(now: .now) }
            if phase == .active, promptOnActive || app.lock.isPreferenceUnreadable {
                promptOnActive = false
                Task { await app.unlock() }
            }
        }
        // Nothing behind this gate runs while it is closed, so the widgets and the watch are told from here. They then
        // offer actions only, instead of keeping figures that may have been meant to stay hidden.
        .onChange(of: WatchState(isUnreadable: app.lock.isPreferenceUnreadable, canSend: WatchBridge.shared.canSend), initial: true) { _, now in
            if now.isUnreadable { TallyGlanceWriter.refresh(app: app) }
        }
        // UIKit's own word for it. A quick trip to the background can be over before this view is updated, and the scene
        // phase then reads inactive before and after, as if TallySeam had never left. Doing it twice changes nothing.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in leave() }
        // The first automatic prompt waits until the launch animation has gone (under a second), so the
        // privacy cover the Face ID sheet brings up never cuts into it. The app stays locked, with the lock
        // screen shown underneath, until Face ID or the passcode succeeds. Without the animation (on return
        // from the background, or when it doesn't play) the value is false and the prompt comes at once.
        .task(id: launchAnimationVisible) {
            guard LaunchSplashRules.mayPromptForUnlock(launchAnimationVisible: launchAnimationVisible,
                                                       isLocked: app.lock.isLocked) else { return }
            await app.unlock()
        }
    }

    private func leave() {
        DisplayPrivacy().appDidEnterBackground()
        // Asked of the store itself. When it can't answer, TallySeam closes: the lock may well be on.
        app.followLockPreference()
        promptOnActive = app.lock.isLocked
        app.engagement.left(now: .now, isLocked: app.lock.isLocked)
    }
}

private struct WatchState: Equatable {
    var isUnreadable: Bool
    var canSend: Bool
}

struct PrivacyCoverView: View {
    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            Label("TallySeam", systemImage: "lock.shield.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(Theme.textSecondary)
        }
        .accessibilityHidden(true)
    }
}

struct LockScreenView: View {
    @Environment(AppContainer.self) private var app

    var body: some View {
        FullScreenMessage(symbol: "lock.fill", title: "TallySeam is Locked") {
            Button {
                Task { await app.unlock() }
            } label: {
                Label("Unlock with \(app.lock.biometryName)", systemImage: Self.symbol(app.lock.biometryName))
            }
            .buttonStyle(.tally(.primary))
            .disabled(app.lock.isAuthenticating)
            .accessibilityIdentifier("lock.unlock")
        }
    }

    /// The symbol of what will be asked for, not always a face.
    static func symbol(_ biometryName: String) -> String {
        switch biometryName {
        case "Face ID": "faceid"
        case "Touch ID": "touchid"
        case "Optic ID": "opticid"
        default: "lock.open.fill"
        }
    }
}

/// Shown when TallySeam can't read whether its app lock is on. Nothing about money is behind it, and nothing is changed or
/// reset: it only tries again.
struct SettingsUnreadableView: View {
    @Environment(AppContainer.self) private var app
    @State private var tries = 0

    var body: some View {
        FullScreenMessage(symbol: "exclamationmark.lock.fill", title: "Your Privacy Settings Can't Be Read",
                          text: "TallySeam can't tell whether your app lock is on, so it stays closed. Your records weren't changed.") {
            Button {
                tries += 1
                Task {
                    await app.unlock()
                    // VoiceOver stays on the button, so it says that nothing happened.
                    if app.lock.isPreferenceUnreadable { AccessibilityNotification.Announcement("Still can't be read").post() }
                }
            } label: {
                Label("Try Again", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.tally(.primary))
            .accessibilityIdentifier("lock.retry")
            if tries > 0 {
                Text("If this stays, restart your iPhone, then open TallySeam again. Don't delete the app: that would delete your records.")
                    .font(Typography.helper).foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
    }
}
