import SwiftUI
import SwiftData

/// Shows the app only when unlocked, and covers it with a privacy screen whenever the app isn't active
/// (app switcher, Control Center, incoming calls), so balances never appear in the app snapshot.
/// `PrivacyShield` covers sheets and full-screen covers too; the cover below is kept as a fallback.
struct LockGate<Content: View>: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.launchAnimationVisible) private var launchAnimationVisible
    @Query private var settings: [AppSettings]
    let content: Content
    /// Prompt automatically only after returning from the background. The Face ID sheet itself makes the
    /// app inactive, so prompting on every return to active would repeat after the user cancels.
    @State private var promptOnActive = false

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    private var lockEnabled: Bool { settings.first?.requireBiometricUnlock ?? false }

    var body: some View {
        ZStack {
            if app.lock.isLocked {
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
            if phase == .active, promptOnActive {
                promptOnActive = false
                Task { await app.lock.unlock() }
            }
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
            await app.lock.unlock()
        }
    }

    private func leave() {
        DisplayPrivacy().appDidEnterBackground()
        app.lockIfEnabled(lockEnabled)
        promptOnActive = app.lock.isLocked
        app.engagement.left(now: .now, isLocked: app.lock.isLocked)
    }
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
        VStack(spacing: 24) {
            Image(systemName: "lock.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            Text("TallySeam is Locked").font(.title2.weight(.semibold))
            Button {
                Task { await app.lock.unlock() }
            } label: {
                Label("Unlock with \(app.lock.biometryName)", systemImage: "faceid")
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(Theme.onBrand)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(app.lock.isAuthenticating)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}
