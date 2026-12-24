import Foundation
import SwiftData
#if canImport(WidgetKit)
import WidgetKit
#endif

// Momentum Phase 12: builds what widgets may show (`TallyGlance`, in Shared/) from the app's own figures, and keeps the
// App Group copy up to date. In a build signed without the App Group there is no container and nothing here writes
// anything; Settings > Widgets says so.

/// The widget choice, kept with the other device preferences (UserDefaults, not backed up, reset by Delete All).
struct WidgetPreferences: @unchecked Sendable {
    static let showAmountsKey = "widgets.showAmounts"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Off by default: widgets show states and counts, not money.
    var showAmounts: Bool { defaults.bool(forKey: Self.showAmountsKey) }

    func setShowAmounts(_ on: Bool) { defaults.set(on, forKey: Self.showAmountsKey) }

    func reset() { defaults.removeObject(forKey: Self.showAmountsKey) }
}

/// Whether widgets may show amounts, and whether Apple Watch may, each with its own switch. Turning it on isn't enough:
/// while the person hides amounts in TallySeam itself, neither shows any. Today's allowance is neither income nor net
/// worth, but a Home Screen, a Lock Screen and a watch face are seen by more people than an open app, so the stricter
/// choice wins.
enum WidgetAmounts: Equatable, Sendable {
    /// Off in Settings > Widgets or Settings > Apple Watch, as it is until the person turns it on.
    case off
    case shown
    /// On, but one or more of the choices in Settings > Privacy Options hide amounts now.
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

enum TallyGlanceBuilder {
    /// Applies the privacy rules while building: with the app lock on, nothing but that fact; amounts only when shown.
    static func make(now: Date, calendar: Calendar, appLockOn: Bool, amountsShown: Bool, allowance: DailyAllowanceReport?,
                     rings: TallyRingSnapshot?, inboxCount: Int?, allowanceUnavailable: Bool = false) -> TallyGlance {
        let day = DayKey(now, calendar: calendar).string
        guard !appLockOn else {
            return TallyGlance(generatedAt: now, day: day, appLockOn: true, amountsShown: false, allowance: nil, rings: [], inboxCount: nil)
        }
        let glanceAllowance = allowance.flatMap { r -> TallyGlance.Allowance? in
            guard r.state == .measured else { return nil }
            return TallyGlance.Allowance(currencyCode: r.currencyCode, status: statusName(r.status), daysLeft: r.daysLeft,
                                         leftTodayMinorUnits: amountsShown ? r.leftTodayMinorUnits : nil,
                                         dailyAllowanceMinorUnits: amountsShown ? r.dailyAllowanceMinorUnits : nil)
        }
        let glanceRings = (rings?.rings ?? []).map { ring in
            TallyGlance.Ring(id: ring.kind.rawValue, title: ring.kind.title, symbol: ring.kind.systemImage,
                             completed: ring.availability.isMeasured ? ring.completed : nil,
                             total: ring.availability.isMeasured ? ring.total : nil, isComplete: ring.isComplete)
        }
        return TallyGlance(generatedAt: now, day: day, appLockOn: false, amountsShown: amountsShown, allowance: glanceAllowance,
                           rings: glanceRings, inboxCount: inboxCount.map { max(0, $0) },
                           allowanceUnavailable: allowanceUnavailable ? true : nil).applyingPrivacyRules()
    }

    static func statusName(_ status: AllowanceStatus) -> String {
        switch status {
        case .onTrack: "onTrack"
        case .overToday: "overToday"
        case .budgetUsedUp: "budgetUsedUp"
        }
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
        // Everything then says "Locked", which may not be so.
        var isIncomplete = AppLockPreference(reading: app.reads.settings) == .unreadable
        if store.isAvailable {
            let amounts = WidgetAmounts(preferences: preferences, privacy: privacy)
            let glance = current(app: app, amountsShown: amounts == .shown, now: now, timeZone: timeZone)
            outcome = write(glance, to: store, redraw: redraw)
            if glance.allowanceUnavailable == true || outcome == .failed || outcome == .stillThere { isIncomplete = true }
        }
        // Phase 16: the watch gets its own copy, with its own amounts choice. Nothing is built without a watch app.
        if watch.canSend {
            let glance = watchGlance(app: app, preferences: watchPreferences, privacy: privacy, now: now, timeZone: timeZone)
            let isSent = watch.send(glance, currencyCode: (try? app.reads.settings())?.preferredCurrencyCode, preferences: watchPreferences, now: now)
            if !isSent || glance?.allowanceUnavailable == true { isIncomplete = true }
        }
        needsAnotherTry = isIncomplete
        return outcome
    }

    /// The watch's copy, or nil while "Share with Apple Watch" is off.
    static func watchGlance(app: AppContainer, preferences: WatchPreferences, privacy: DisplayPrivacy, now: Date = .now,
                            timeZone: TimeZone = .current) -> TallyGlance? {
        guard !preferences.isPaused else { return nil }
        let amounts = WidgetAmounts(showAmounts: preferences.showAmounts, privacy: privacy)
        return current(app: app, amountsShown: amounts == .shown, now: now, timeZone: timeZone)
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

    /// The glance for now and the next days, with the privacy rules applied.
    static func current(app: AppContainer, amountsShown: Bool, now: Date = .now, timeZone: TimeZone = .current) -> TallyGlance {
        // Today is the day it is where the iPhone is now, as it is for the widget, even if TallySeam was opened in another
        // time zone.
        var calendar = app.finance.calendar
        calendar.timeZone = timeZone
        let context = app.persistence.context
        // With the app lock on, widgets and the watch get nothing but that fact. The same when TallySeam can't tell.
        let read = Result { try app.reads.settings() }
        guard case .success(let settings) = read, AppLockPreference(reading: read.get) == .off else {
            return TallyGlanceBuilder.make(now: now, calendar: calendar, appLockOn: true, amountsShown: false, allowance: nil, rings: nil,
                                           inboxCount: nil)
        }
        let currency = settings?.preferredCurrencyCode ?? CurrencyMath.defaultCode
        // The first day of the week chosen in TallySeam, so the rings match Home.
        let firstWeekday = WrappedLoader.weekCalendar(calendar, settings: settings).firstWeekday
        // nil when they can't be read, which is not the same as none: without them today's allowance would look untouched.
        let records = try? DailyAllowanceLoader.personalRecords(app.reads)
        let inboxCount = try? app.inboxDrafts.drafts().count
        func glance(at date: Date) -> TallyGlance {
            let reports = records.flatMap {
                try? DailyAllowanceLoader.reports(context: context, records: $0, preferredCurrency: currency, now: date, calendar: calendar,
                                                  preferences: AllowancePreferences())
            }
            let allowance = reports?.first { $0.currencyCode == currency }
            let rings = (try? TallyRingsLoader.input(context: context, dailyReviews: app.dailyReviews, statementRepository: app.statements,
                                                     now: date, calendar: calendar, firstWeekday: firstWeekday,
                                                     weeklyGoal: TallyRingsPreferences.weeklyGoal(), preferredCurrency: currency))
                .map { TallyRingsService.snapshot($0) }
            return TallyGlanceBuilder.make(now: date, calendar: calendar, appLockOn: false, amountsShown: amountsShown, allowance: allowance,
                                           rings: rings, inboxCount: inboxCount, allowanceUnavailable: reports == nil)
        }
        // The coming mornings come from the same services as today, asked for that day. A new month brings its own budget,
        // days and bills with it.
        var days: [TallyGlance.Day] = []
        var midnight = now
        for _ in 0..<TallyGlance.upcomingDays {
            midnight = GlanceTimeline.nextMidnight(after: midnight, calendar: calendar)
            let g = glance(at: midnight)
            days.append(TallyGlance.Day(day: g.day, allowance: g.allowance, rings: g.rings, allowanceUnavailable: g.allowanceUnavailable))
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
