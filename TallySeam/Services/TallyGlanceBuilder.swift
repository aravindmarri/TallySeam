import Foundation
import SwiftData
#if canImport(WidgetKit)
import WidgetKit
#endif

// Momentum Phase 12: builds what widgets may show (`TallyGlance`, in Shared/) from the app's own figures, and keeps the
// App Group copy up to date. In a build signed without the App Group there is no container and nothing here writes
// anything; Settings > Widgets says so.

/// The widget choices, kept with the other device preferences (UserDefaults, not backed up, reset by Delete All).
struct WidgetPreferences: @unchecked Sendable {
    /// "Show Progress on the Lock Screen". Off by default: Lock Screen widgets offer actions only.
    static let lockScreenProgressKey = "widgets.lockScreenProgress"
    static let quickActionKey = "widgets.quickAction"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var privacy: GlancePrivacyChoice { GlancePrivacyChoice(scope: .widgets, defaults: defaults) }

    /// Off by default: widgets show no money.
    var showAmounts: Bool { privacy.showsAmounts }
    func setShowAmounts(_ on: Bool) { privacy.setShowsAmounts(on) }

    var lockScreenShowsProgress: Bool { defaults.bool(forKey: Self.lockScreenProgressKey) }
    func setLockScreenShowsProgress(_ on: Bool) {
        defaults.set(on, forKey: Self.lockScreenProgressKey)
        GlancePrivacyChoice.changed()
    }

    /// What a Quick Action widget does that isn't set to something of its own.
    var quickAction: WidgetAction { defaults.string(forKey: Self.quickActionKey).flatMap(WidgetAction.init(rawValue:)) ?? .standard }
    func setQuickAction(_ action: WidgetAction) {
        defaults.set(action.rawValue, forKey: Self.quickActionKey)
        GlancePrivacyChoice.changed()
    }

    func reset() {
        for key in [Self.lockScreenProgressKey, Self.quickActionKey] { defaults.removeObject(forKey: key) }
        privacy.reset()
    }
}

/// One day's facts, before anything is taken out of them.
struct GlanceFacts {
    var allowance: DailyAllowanceReport?
    var allowanceUnavailable = false
    var rings: TallyRingSnapshot?
    var review: TallyGlance.Review?
    var outlook: TallyGlance.Outlook?
}

enum TallyGlanceBuilder {
    /// Puts in only what `privacy` allows.
    static func make(now: Date, calendar: Calendar, privacy: GlancePrivacy, facts: GlanceFacts, inboxCount: Int?) -> TallyGlance {
        let day = DayKey(now, calendar: calendar).string
        var glance = TallyGlance(generatedAt: now, day: day, appLockOn: false, amountsShown: privacy.level == .amounts, allowance: nil, rings: [],
                                 inboxCount: nil, privacy: privacy.level)
        guard privacy.level > .maximum else {
            // With the app lock on, or unknown, nothing but that fact.
            glance.appLockOn = privacy.lockIsOn && (privacy.limit == .appLock || privacy.limit == .unreadable)
            return glance
        }
        glance.lockIsOn = privacy.lockIsOn ? true : nil
        glance.hidden = privacy.hidden.isEmpty ? nil : GlanceDetail.allCases.filter(privacy.hidden.contains)
        glance.lockScreen = privacy.lockScreen > .maximum ? privacy.lockScreen : nil
        if privacy.showsCounts { glance.inboxCount = inboxCount.map { max(0, $0) } }
        if privacy.showsProgress {
            glance.rings = (facts.rings?.rings ?? []).map { ring in
                TallyGlance.Ring(id: ring.kind.rawValue, title: ring.kind.title, symbol: ring.kind.systemImage,
                                 completed: ring.availability.isMeasured ? ring.completed : nil,
                                 total: ring.availability.isMeasured ? ring.total : nil, isComplete: ring.isComplete)
            }
            glance.review = facts.review
        }
        if privacy.showsStatus {
            glance.outlook = facts.outlook
            glance.allowanceUnavailable = facts.allowanceUnavailable ? true : nil
            if let r = facts.allowance, r.state == .measured {
                glance.allowance = TallyGlance.Allowance(currencyCode: r.currencyCode, status: statusName(r.status), daysLeft: r.daysLeft,
                                                         leftTodayMinorUnits: privacy.showsAmounts ? r.leftTodayMinorUnits : nil,
                                                         dailyAllowanceMinorUnits: privacy.showsAmounts ? r.dailyAllowanceMinorUnits : nil,
                                                         spentTenths: tenths(r.spentTodayMinorUnits, of: r.dailyAllowanceMinorUnits))
                glance.budget = budget(r, showsAmounts: privacy.showsAmounts)
            }
        }
        return glance.applyingPrivacyRules()
    }

    static func statusName(_ status: AllowanceStatus) -> String {
        switch status {
        case .onTrack: "onTrack"
        case .overToday: "overToday"
        case .budgetUsedUp: "budgetUsedUp"
        }
    }

    /// Whole tenths, rounded down, so "nearly all" is never said to be all. 0 with nothing to divide by.
    static func tenths(_ part: Int64, of whole: Int64) -> Int {
        guard whole > 0, part > 0 else { return 0 }
        if part >= whole { return 10 }
        return min(9, Int(Double(part) / Double(whole) * 10))
    }

    /// The month's budget with what was carried over, less everything recorded for the month: the figures of the Daily
    /// Allowance's own screen. Bills still to come are part of the allowance, not of this.
    private static func budget(_ r: DailyAllowanceReport, showsAmounts: Bool) -> TallyGlance.BudgetState {
        let whole = r.budgetMinorUnits.addingClamped(r.rolloverMinorUnits)
        let left = whole.subtractingClamped(r.spentThisMonthMinorUnits)
        return TallyGlance.BudgetState(spentTenths: whole > 0 ? tenths(r.spentThisMonthMinorUnits, of: whole) : 10, isOver: left < 0,
                                       leftMinorUnits: showsAmounts ? left : nil, currencyCode: r.currencyCode)
    }
}

/// Keeps the widgets' copy current. `GlanceRefresh` (App/) decides when.
@MainActor
enum TallyGlanceWriter {
    enum Outcome: Equatable {
        /// No App Group in this build: there is nowhere to write.
        case unavailable
        /// The widgets already say this, so nothing was written and nothing was redrawn.
        case unchanged
        case written
        /// It couldn't be written. The old copy was removed, so a widget never keeps saying something that may no longer
        /// be shown (such as an amount after the app lock was turned on).
        case failed
        /// As `failed`, and the old copy couldn't be removed either. It has to be tried again soon.
        case stillThere
    }

    /// True after a glance that couldn't say everything: the settings or the allowance's records couldn't be read, or it
    /// couldn't be written. `GlanceRefresh` then tries again by itself.
    private(set) static var needsAnotherTry = false

    @discardableResult
    static func refresh(app: AppContainer, store: TallyGlanceStore = TallyGlanceStore(), preferences: WidgetPreferences = WidgetPreferences(),
                        privacy: DisplayPrivacy = DisplayPrivacy(), watch: WatchBridge = .shared,
                        watchPreferences: WatchPreferences = WatchPreferences(), now: Date = .now, timeZone: TimeZone = .current,
                        redraw: () -> Void = redrawWidgets) -> Outcome {
        var outcome = Outcome.unavailable
        let lock = AppLockPreference(reading: app.reads.settings)
        // Everything then offers actions only, which may be less than what was chosen.
        var isIncomplete = lock == .unreadable
        // Read once for both, whatever either of them may show.
        let facts = GlanceFactsReader(app: app, now: now, timeZone: timeZone)
        if store.isAvailable {
            let allowed = GlancePrivacy.resolve(lock: lock, choice: preferences.privacy, display: privacy,
                                                lockScreenShowsProgress: preferences.lockScreenShowsProgress)
            var glance = current(facts, privacy: allowed)
            glance.quickAction = preferences.quickAction == .standard ? nil : preferences.quickAction.rawValue
            outcome = write(glance, to: store, redraw: redraw)
            if glance.allowanceUnavailable == true || outcome == .failed || outcome == .stillThere { isIncomplete = true }
        }
        // Phase 16: the watch gets its own copy, with a level of its own. Nothing is built without a watch app.
        if watch.canSend {
            let glance = watchGlance(facts, lock: lock, preferences: watchPreferences, privacy: privacy)
            let isSent = watch.send(glance, currencyCode: (try? app.reads.settings())?.preferredCurrencyCode, preferences: watchPreferences, now: now)
            if !isSent || glance?.allowanceUnavailable == true { isIncomplete = true }
        }
        needsAnotherTry = isIncomplete
        return outcome
    }

    /// The watch's copy, or nil while "Share with Apple Watch" is off.
    static func watchGlance(app: AppContainer, preferences: WatchPreferences, privacy: DisplayPrivacy, now: Date = .now,
                            timeZone: TimeZone = .current) -> TallyGlance? {
        watchGlance(GlanceFactsReader(app: app, now: now, timeZone: timeZone), lock: AppLockPreference(reading: app.reads.settings),
                    preferences: preferences, privacy: privacy)
    }

    private static func watchGlance(_ facts: GlanceFactsReader, lock: AppLockPreference, preferences: WatchPreferences, privacy: DisplayPrivacy) -> TallyGlance? {
        guard !preferences.isPaused else { return nil }
        return current(facts, privacy: .resolve(lock: lock, choice: preferences.privacy, display: privacy))
    }

    /// Writes only what is new, and asks iOS to redraw the widgets only then: iOS allows a widget so many redraws a day.
    static func write(_ glance: TallyGlance, to store: TallyGlanceStore, redraw: () -> Void = redrawWidgets) -> Outcome {
        guard store.isAvailable else { return .unavailable }
        if glance.saysTheSame(as: store.read()) { return .unchanged }
        do {
            try store.write(glance)
            redraw()
            return .written
        } catch {
            let isGone = store.delete()
            redraw()
            return isGone ? .failed : .stillThere
        }
    }

    nonisolated static func redrawWidgets() {
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }

    /// The glance for now and the next days, holding only what `privacy` allows. What isn't allowed isn't even read.
    static func current(app: AppContainer, privacy: GlancePrivacy, now: Date = .now, timeZone: TimeZone = .current) -> TallyGlance {
        // Whatever was asked for, the lock is looked at again here.
        let allowed = switch AppLockPreference(reading: app.reads.settings) {
        case .off: privacy
        case .on: privacy.lockIsOn ? privacy : GlancePrivacy(level: .maximum, limit: .appLock, lockIsOn: true)
        case .unreadable: GlancePrivacy(level: .maximum, limit: .unreadable, lockIsOn: true)
        }
        return current(GlanceFactsReader(app: app, now: now, timeZone: timeZone), privacy: allowed)
    }

    private static func current(_ facts: GlanceFactsReader, privacy: GlancePrivacy) -> TallyGlance {
        let calendar = facts.calendar, now = facts.now
        guard privacy.level > .maximum else {
            return TallyGlanceBuilder.make(now: now, calendar: calendar, privacy: privacy, facts: GlanceFacts(), inboxCount: nil)
        }
        let inboxCount = privacy.showsCounts ? facts.inboxCount : nil
        func glance(at date: Date) -> TallyGlance {
            TallyGlanceBuilder.make(now: date, calendar: calendar, privacy: privacy, facts: facts.facts(at: date, for: privacy), inboxCount: inboxCount)
        }
        // The coming mornings come from the same services as today, asked for that day. A new month brings its own budget,
        // days and bills with it.
        var days: [TallyGlance.Day] = []
        var midnight = now
        for _ in 0..<TallyGlance.upcomingDays {
            midnight = GlanceTimeline.nextMidnight(after: midnight, calendar: calendar)
            let g = glance(at: midnight)
            days.append(TallyGlance.Day(day: g.day, allowance: g.allowance, rings: g.rings, allowanceUnavailable: g.allowanceUnavailable, review: g.review,
                                        outlook: g.outlook, budget: g.budget))
        }
        var today = glance(at: now)
        today.upcoming = days
        return today
    }

    /// Delete All Data: the widgets' copy goes too. False when it can still be read.
    @discardableResult
    static func erase(store: TallyGlanceStore = TallyGlanceStore(), watch: WatchBridge = .shared, redraw: () -> Void = redrawWidgets) -> Bool {
        let isGone = store.delete()
        watch.erase()
        if store.isAvailable { redraw() }
        return isGone
    }
}
