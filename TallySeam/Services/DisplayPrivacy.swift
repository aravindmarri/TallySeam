import Foundation

/// Amounts the person chose not to show on screen. Display only: nothing stored, worked out, reported or backed up
/// changes, and it is not a lock (Face ID and the passcode are). Kept in UserDefaults like the app's other device
/// preferences, so it isn't in backups and Delete All Data resets it.
struct DisplayPrivacy: @unchecked Sendable {
    static let hideIncomeKey = "privacy.hideIncome"
    static let hideNetWorthKey = "privacy.hideNetWorth"
    static let hideInBackgroundKey = "privacy.hideWhenInBackground"

    /// What stands in for a hidden amount. Always the same, so it says nothing about the length, sign or currency.
    static let mask = "••••••"
    /// What VoiceOver says in its place.
    static let spokenMask = "hidden"

    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var hidesIncome: Bool { defaults.bool(forKey: Self.hideIncomeKey) }
    var hidesNetWorth: Bool { defaults.bool(forKey: Self.hideNetWorthKey) }
    var hidesInBackground: Bool { defaults.bool(forKey: Self.hideInBackgroundKey) }

    /// Called as the app leaves the screen. With the option on, both amounts are hidden, so they are still hidden when
    /// the app comes back. The cover over the app switcher is separate and always on.
    func appDidEnterBackground() {
        guard hidesInBackground else { return }
        defaults.set(true, forKey: Self.hideIncomeKey)
        defaults.set(true, forKey: Self.hideNetWorthKey)
    }

    func reset() {
        for key in [Self.hideIncomeKey, Self.hideNetWorthKey, Self.hideInBackgroundKey] { defaults.removeObject(forKey: key) }
    }

    /// The amount, or the mask. The amount isn't even worked out while it is hidden.
    static func text(_ amount: @autoclosure () -> String, hidden: Bool) -> String { hidden ? mask : amount() }
    /// The same for VoiceOver.
    static func spoken(_ amount: @autoclosure () -> String, hidden: Bool) -> String { hidden ? spokenMask : amount() }
}
