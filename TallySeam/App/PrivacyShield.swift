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

    private init() {}

    nonisolated static func shouldCover(_ phase: ScenePhase) -> Bool { phase != .active }

    /// Shows the cover for every phase other than active, and hides it again when the app is active.
    func update(for phase: ScenePhase) {
        guard Self.shouldCover(phase) else {
            window?.isHidden = true
            return
        }
        if window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            let cover = UIWindow(windowScene: scene)
            cover.windowLevel = .alert + 1
            cover.rootViewController = UIHostingController(rootView: PrivacyCoverView())
            window = cover
        }
        window?.isHidden = false
    }
}
