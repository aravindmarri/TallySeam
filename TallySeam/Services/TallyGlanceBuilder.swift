import Foundation
import SwiftData
#if canImport(WidgetKit)
import WidgetKit
#endif

// Momentum Phase 12: builds what widgets may show (`TallyGlance`, in Shared/) from the app's own figures, and keeps the
// App Group copy up to date. Until the widget extension and its App Group are set up, the container doesn't exist and
// nothing here writes anything.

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

enum TallyGlanceBuilder {
    /// Applies the privacy rules while building: with the app lock on, nothing but that fact; amounts only when shown.
    static func make(now: Date, calendar: Calendar, appLockOn: Bool, amountsShown: Bool, allowance: DailyAllowanceReport?,
                     rings: TallyRingSnapshot?, inboxCount: Int?) -> TallyGlance {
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
                           rings: glanceRings, inboxCount: inboxCount.map { max(0, $0) }).applyingPrivacyRules()
    }

    static func statusName(_ status: AllowanceStatus) -> String {
        switch status {
        case .onTrack: "onTrack"
        case .overToday: "overToday"
        case .budgetUsedUp: "budgetUsedUp"
        }
    }
}

/// Keeps the widgets' copy current. Called when TallySeam goes to the background and when it comes back.
@MainActor
enum TallyGlanceWriter {
    static func refresh(app: AppContainer, store: TallyGlanceStore = TallyGlanceStore(), preferences: WidgetPreferences = WidgetPreferences(),
                        watch: WatchBridge = .shared, watchPreferences: WatchPreferences = WatchPreferences(), now: Date = .now) {
        if store.isAvailable {
            try? store.write(current(app: app, amountsShown: preferences.showAmounts, now: now))
            #if canImport(WidgetKit)
            WidgetCenter.shared.reloadAllTimelines()
            #endif
        }
        // Phase 16: the watch gets its own copy, with its own amounts choice. Nothing is built without a watch app.
        if watch.canSend {
            watch.send(watchPreferences.isPaused ? nil : current(app: app, amountsShown: watchPreferences.showAmounts, now: now),
                       preferences: watchPreferences)
        }
    }

    /// The glance for now, with the privacy rules applied.
    static func current(app: AppContainer, amountsShown: Bool, now: Date = .now) -> TallyGlance {
        let calendar = app.finance.calendar
        let context = app.persistence.context
        let settings = try? context.fetch(FetchDescriptor<AppSettings>()).first
        let currency = settings?.preferredCurrencyCode ?? CurrencyMath.defaultCode
        // With the app lock on, widgets and the watch get nothing but that fact.
        let appLockOn = settings?.requireBiometricUnlock ?? false
        guard !appLockOn else {
            return TallyGlanceBuilder.make(now: now, calendar: calendar, appLockOn: true, amountsShown: false, allowance: nil, rings: nil,
                                           inboxCount: nil)
        }
        let records = (try? DailyAllowanceLoader.personalRecords(context: context)) ?? []
        let allowance = (try? DailyAllowanceLoader.reports(context: context, records: records, preferredCurrency: currency, now: now,
                                                           calendar: calendar, preferences: AllowancePreferences()))?
            .first { $0.currencyCode == currency }
        let rings = (try? TallyRingsLoader.input(context: context, dailyReviews: app.dailyReviews, statementRepository: app.statements,
                                                 now: now, calendar: calendar, firstWeekday: calendar.firstWeekday,
                                                 weeklyGoal: TallyRingsPreferences.weeklyGoal(), preferredCurrency: currency))
            .map { TallyRingsService.snapshot($0) }
        let inboxCount = try? app.inboxDrafts.drafts().count
        return TallyGlanceBuilder.make(now: now, calendar: calendar, appLockOn: false, amountsShown: amountsShown, allowance: allowance,
                                       rings: rings, inboxCount: inboxCount)
    }

    /// Delete All Data: the widgets' copy goes too.
    static func erase(store: TallyGlanceStore = TallyGlanceStore(), watch: WatchBridge = .shared) {
        store.delete()
        watch.erase()
        #if canImport(WidgetKit)
        if store.isAvailable { WidgetCenter.shared.reloadAllTimelines() }
        #endif
    }
}
