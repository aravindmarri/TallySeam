import SwiftUI
import UIKit

/// Covers the whole app, including sheets, full-screen covers and alerts, whenever the scene isn't active,
/// so the app switcher snapshot never shows amounts or receipt images. The cover is a separate window above
/// the alert level. It is never made key, so focus, sheets and drafts underneath are kept.
@MainActor
final class PrivacyShield {
    static let shared = PrivacyShield()

    /// Held strongly: a window that isn't retained is released and never appears.
    private var window: UIWindow?
    private var isCovering = false

    private init() {}

    /// Covers at UIKit's word, which comes before a view is told of the new scene phase, so nothing is seen in between.
    /// Called once, at launch.
    static func followApp(_ center: NotificationCenter = .default) {
        for name in [UIApplication.willResignActiveNotification, UIApplication.didEnterBackgroundNotification] {
            center.addObserver(forName: name, object: nil, queue: nil) { _ in MainActor.assumeIsolated { shared.cover() } }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { shared.uncover() }
        }
    }

    /// Hides the amounts as TallySeam goes to the background, for someone who chose that. Said by UIKit while the app is
    /// still running, so it doesn't depend on a view being updated in time. Called once, at launch.
    static func hideAmountsInBackground(_ center: NotificationCenter = .default, privacy: DisplayPrivacy = DisplayPrivacy()) {
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { _ in privacy.appDidEnterBackground() }
    }

    nonisolated static func shouldCover(_ phase: ScenePhase) -> Bool { phase != .active }

    /// Shows the cover for every phase other than active, and hides it again when the app is active.
    func update(for phase: ScenePhase) { if Self.shouldCover(phase) { cover() } else { uncover() } }

    private func cover() {
        isCovering = true
        if window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            let cover = UIWindow(windowScene: scene)
            cover.windowLevel = .alert + 1
            cover.rootViewController = UIHostingController(rootView: PrivacyCoverView())
            window = cover
        }
        window?.isHidden = false
    }

    /// Not before the screen underneath has been drawn again. As TallySeam left, amounts may have been hidden or the lock
    /// closed, and the picture from before that must not be seen for even a moment.
    private func uncover() {
        isCovering = false
        DispatchQueue.main.async {
            guard !self.isCovering else { return }
            self.window?.windowScene?.windows.forEach { if $0 !== self.window { $0.layoutIfNeeded() } }
            CATransaction.flush()
            self.window?.isHidden = true
        }
    }
}
