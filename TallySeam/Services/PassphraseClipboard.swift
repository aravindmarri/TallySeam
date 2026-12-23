import UIKit
import UniformTypeIdentifiers

/// Copies a family snapshot's passphrase, only when the user taps Copy Passphrase. It stays on this iPhone (never sent to
/// the user's other devices) and iOS removes it from the clipboard after a minute.
enum PassphraseClipboard {
    static let lifetime: TimeInterval = 60

    static func options(now: Date) -> [UIPasteboard.OptionsKey: Any] {
        [.localOnly: true, .expirationDate: now.addingTimeInterval(lifetime)]
    }

    @MainActor
    static func copy(_ passphrase: String, to pasteboard: UIPasteboard = .general, now: Date = .now) {
        pasteboard.setItems([[UTType.utf8PlainText.identifier: passphrase]], options: options(now: now))
    }
}
