import Foundation

// The one place that decides what a widget, a Lock Screen widget or the watch may show. Everything that has a say goes in:
// the app lock, the level the person chose, what they hide inside TallySeam, and what they switched off within the level.
// What comes out is a level and what is left out of it (`GlancePrivacy`), and the glance is built from that alone.
//
// Two places apply it again: the glance itself, when it is written and when it is read (`TallyGlance.applyingPrivacyRules`),
// and each widget, for the place it is in (`TallyGlance.limited(to:)`). Both can only make it stricter.

/// The level chosen for the widgets or for the watch, and what is switched off within it. Kept with the other device
/// preferences (UserDefaults, not backed up, reset by Delete All Data).
///
/// There are two choices: one for the time the app lock is off, and one for the time it is on. A choice made without the
/// lock never carries over to it, so turning the lock on always takes everything away until the person decides again.
struct GlancePrivacyChoice: @unchecked Sendable {
    enum Scope: String, CaseIterable, Sendable { case widgets, watch }

    /// Something here, or another choice of Settings > Widgets, was changed. `GlanceRefresh` then writes both copies again.
    static let didChange = Notification.Name("GlancePrivacyChoiceDidChange")
    static func changed() { NotificationCenter.default.post(name: didChange, object: nil) }

    let scope: Scope
    let defaults: UserDefaults

    init(scope: Scope, defaults: UserDefaults = .standard) {
        self.scope = scope
        self.defaults = defaults
    }

    static func levelKey(_ scope: Scope) -> String { "\(scope.rawValue).privacyLevel" }
    static func lockedLevelKey(_ scope: Scope) -> String { "\(scope.rawValue).privacyLevelWithLock" }
    /// The switch of version 2.4 and earlier, "Show Amounts in Widgets" and "Show Amounts on Apple Watch".
    static func earlierAmountsKey(_ scope: Scope) -> String { "\(scope.rawValue).showAmounts" }
    static func hiddenKey(_ detail: GlanceDetail, _ scope: Scope) -> String { "\(scope.rawValue).hides.\(detail.rawValue)" }

    private func saved(_ key: String) -> WidgetPrivacyLevel? {
        guard defaults.object(forKey: key) != nil else { return nil }
        // Something that isn't a level counts as the strictest one.
        return WidgetPrivacyLevel(rawValue: (defaults.object(forKey: key) as? NSNumber)?.intValue ?? 0) ?? .maximum
    }

    /// For the time the app lock is off. Before anything is chosen: progress without anything about money, or amounts when
    /// those were turned on in an earlier version.
    var level: WidgetPrivacyLevel {
        saved(Self.levelKey(scope)) ?? (defaults.bool(forKey: Self.earlierAmountsKey(scope)) ? .amounts : .progress)
    }

    /// For the time it is on. nil until the person chooses while it is on.
    var levelWithLock: WidgetPrivacyLevel? { saved(Self.lockedLevelKey(scope)).map { min($0, .status) } }

    /// A choice made on the screen. One made while the lock is on counts for both times. One made while it is off can make
    /// the other stricter, never looser.
    func choose(_ level: WidgetPrivacyLevel, lockIsOn: Bool) {
        if lockIsOn {
            let level = min(level, .status)
            defaults.set(level.rawValue, forKey: Self.lockedLevelKey(scope))
            defaults.set(level.rawValue, forKey: Self.levelKey(scope))
        } else {
            if let locked = levelWithLock { defaults.set(min(locked, level).rawValue, forKey: Self.lockedLevelKey(scope)) }
            defaults.set(level.rawValue, forKey: Self.levelKey(scope))
        }
        defaults.removeObject(forKey: Self.earlierAmountsKey(scope))
        Self.changed()
    }

    func hides(_ detail: GlanceDetail) -> Bool { defaults.bool(forKey: Self.hiddenKey(detail, scope)) }
    func set(_ detail: GlanceDetail, hidden: Bool) {
        defaults.set(hidden, forKey: Self.hiddenKey(detail, scope))
        Self.changed()
    }
    var hidden: Set<GlanceDetail> { Set(GlanceDetail.allCases.filter(hides)) }

    var showsAmounts: Bool { level == .amounts }

    /// "Hide Amounts" in Getting Started.
    func setShowsAmounts(_ on: Bool) {
        if on { choose(.amounts, lockIsOn: false) } else if showsAmounts { choose(.progress, lockIsOn: false) }
    }

    func reset() {
        for key in [Self.levelKey(scope), Self.lockedLevelKey(scope), Self.earlierAmountsKey(scope)] + GlanceDetail.allCases.map({ Self.hiddenKey($0, scope) }) {
            defaults.removeObject(forKey: key)
        }
        Self.changed()
    }
}

/// Whether amounts may be shown where they were asked for. Asking isn't enough: while the person hides amounts in TallySeam
/// itself, neither the widgets nor the watch show any. Today's allowance is neither income nor net worth, but a Home Screen,
/// a Lock Screen and a watch face are seen by more people than an open app, so the stricter choice wins.
enum WidgetAmounts: Equatable, Sendable {
    case off
    case shown
    /// Asked for, but one or more of the choices in Settings > Privacy Options hide amounts now.
    case hiddenByPrivacyOptions

    init(preferences: WidgetPreferences, privacy: DisplayPrivacy) {
        self.init(showAmounts: preferences.showAmounts, privacy: privacy)
    }

    init(showAmounts: Bool, privacy: DisplayPrivacy) {
        self.init(showAmounts: showAmounts, hidesIncome: privacy.hidesIncome, hidesNetWorth: privacy.hidesNetWorth,
                  hidesInBackground: privacy.hidesInBackground)
    }

    init(showAmounts: Bool, hidesIncome: Bool, hidesNetWorth: Bool, hidesInBackground: Bool) {
        if !showAmounts { self = .off } else { self = hidesIncome || hidesNetWorth || hidesInBackground ? .hiddenByPrivacyOptions : .shown }
    }
}

/// What may be shown now.
struct GlancePrivacy: Hashable, Sendable {
    /// Why it isn't what was chosen, or why nothing was chosen yet.
    enum Limit: Hashable, Sendable {
        /// The app lock is on and nothing was chosen for that time.
        case appLock
        /// Amounts were chosen, and the app lock is on.
        case amountsNeedNoLock
        /// Amounts were chosen, and they are hidden in Settings > Privacy Options.
        case amountsHiddenInApp
        /// TallySeam can't read whether the app lock is on.
        case unreadable
    }

    var level: WidgetPrivacyLevel
    var limit: Limit?
    var lockIsOn = false
    /// Switched off within the level.
    var hidden: Set<GlanceDetail> = []
    /// What the Lock Screen may show.
    var lockScreen = WidgetPrivacyLevel.maximum

    static let actionsOnly = GlancePrivacy(level: .maximum)

    /// The rules, in order. The first that applies decides.
    static func resolve(lock: AppLockPreference, choice: GlancePrivacyChoice, display: DisplayPrivacy, lockScreenShowsProgress: Bool = false) -> GlancePrivacy {
        resolve(lock: lock, level: choice.level, levelWithLock: choice.levelWithLock,
                hidesAmountsInApp: WidgetAmounts(showAmounts: true, privacy: display) != .shown, hidden: choice.hidden,
                lockScreenShowsProgress: lockScreenShowsProgress)
    }

    static func resolve(lock: AppLockPreference, level: WidgetPrivacyLevel, levelWithLock: WidgetPrivacyLevel?, hidesAmountsInApp: Bool,
                        hidden: Set<GlanceDetail> = [], lockScreenShowsProgress: Bool = false) -> GlancePrivacy {
        var result: GlancePrivacy
        switch lock {
        case .unreadable: return GlancePrivacy(level: .maximum, limit: .unreadable, lockIsOn: true)
        case .on:
            guard let chosen = levelWithLock else { return GlancePrivacy(level: .maximum, limit: .appLock, lockIsOn: true) }
            result = GlancePrivacy(level: min(chosen, .status), lockIsOn: true)
            if level == .amounts { result.limit = .amountsNeedNoLock }
        case .off:
            result = GlancePrivacy(level: level)
            if level == .amounts, hidesAmountsInApp {
                result.level = .status
                result.limit = .amountsHiddenInApp
            }
        }
        result.hidden = result.level == .maximum ? [] : hidden
        result.lockScreen = lockScreenShowsProgress ? min(result.level, .progress) : .maximum
        return result
    }

    func allows(_ needed: WidgetPrivacyLevel, _ detail: GlanceDetail) -> Bool { level >= needed && !hidden.contains(detail) }
    var showsProgress: Bool { allows(.progress, .progress) }
    var showsCounts: Bool { allows(.progress, .counts) }
    var showsStatus: Bool { allows(.status, .status) }
    var showsAmounts: Bool { allows(.amounts, .status) }
}

extension TallyGlance {
    /// The widget gallery's example as `level` would show it. Its amounts are made up.
    static func example(of level: WidgetPrivacyLevel, now: Date = .now, calendar: Calendar = .current) -> TallyGlance {
        var glance = sample(now: now, calendar: calendar)
        glance.privacy = level
        glance.amountsShown = level == .amounts
        glance.allowance?.leftTodayMinorUnits = 24_00
        glance.allowance?.dailyAllowanceMinorUnits = 40_00
        glance.budget?.leftMinorUnits = 480_00
        return glance.applyingPrivacyRules()
    }
}
