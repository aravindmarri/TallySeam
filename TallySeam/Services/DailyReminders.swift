import Foundation

/// Daily Tally reminder choices, kept in UserDefaults like the bill reminder settings. Off by
/// default; notification permission is asked only when the user turns them on.
struct DailyReminderSettings: Equatable, Sendable {
    static let enabledKey = "dailyTally.reminders.enabled"
    static let minuteOfDayKey = "dailyTally.reminders.minuteOfDay"
    static let weekdaysKey = "dailyTally.reminders.weekdays"
    static let pausedUntilKey = "dailyTally.reminders.pausedUntil"
    /// 8:30 PM.
    static let defaultMinuteOfDay = 20 * 60 + 30
    static let allWeekdays: Set<Int> = Set(1...7)

    var isEnabled = false
    /// Minutes after midnight, local time.
    var minuteOfDay = defaultMinuteOfDay
    /// 1 = Sunday … 7 = Saturday.
    var weekdays = allWeekdays
    /// Paused through the end of this day ("YYYY-MM-DD"); nil when not paused.
    var pausedThrough: DayKey?

    static func load(_ defaults: UserDefaults = .standard) -> DailyReminderSettings {
        var s = DailyReminderSettings()
        s.isEnabled = defaults.bool(forKey: enabledKey)
        let minute = defaults.object(forKey: minuteOfDayKey) as? Int ?? defaultMinuteOfDay
        s.minuteOfDay = (0..<(24 * 60)).contains(minute) ? minute : defaultMinuteOfDay
        if let stored = defaults.string(forKey: weekdaysKey) {
            s.weekdays = decodeWeekdays(stored)
        }
        s.pausedThrough = defaults.string(forKey: pausedUntilKey).flatMap(DayKey.init(string:))
        return s
    }

    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(isEnabled, forKey: Self.enabledKey)
        defaults.set(minuteOfDay, forKey: Self.minuteOfDayKey)
        defaults.set(Self.encodeWeekdays(weekdays), forKey: Self.weekdaysKey)
        defaults.set(pausedThrough?.string, forKey: Self.pausedUntilKey)
    }

    /// "1,2,3" (sorted). Kept as text so `@AppStorage` can read it.
    static func encodeWeekdays(_ days: Set<Int>) -> String {
        days.filter { (1...7).contains($0) }.sorted().map(String.init).joined(separator: ",")
    }

    /// Unknown values are dropped. An empty choice stays empty (no reminders), never "every day".
    static func decodeWeekdays(_ text: String) -> Set<Int> {
        Set(text.split(separator: ",").compactMap { Int($0) }.filter { (1...7).contains($0) })
    }
}

/// Pure rules for Daily Tally reminders: which days, when, and what they say.
///
/// iOS runs no app code at reminder time, so whether a day is reviewed can only be known when the
/// plan is made. Reminders are therefore one-off, dated notifications for the next few days,
/// replanned whenever the app becomes active, a day is reviewed, the settings change, or the time
/// zone or clock changes. A day already reviewed gets no reminder. If the app isn't opened for
/// longer than the horizon, reminders simply stop until it is: they never pile up.
enum DailyReminderPlanner {
    static let idPrefix = "daily-tally."
    /// Days ahead to schedule (today included).
    static let horizonDays = 7
    /// iOS keeps at most 64 pending notifications per app. Bill reminders use at most
    /// `BillReminderPlanner.maxPending`, so the two together stay under the limit.
    static let maxPending = horizonDays

    static let titles = ["Ready for your Daily Tally?", "Your Daily Tally"]
    static let bodies = [
        "Take a moment to review today's records.",
        "A few seconds to check today's records.",
        "Small habits. A clearer financial picture.",
    ]

    /// Never contains an amount, account, merchant or description: these show on the Lock Screen.
    static func plan(settings: DailyReminderSettings, reviewedDays: Set<DayKey>, now: Date, calendar: Calendar) -> [PlannedReminder] {
        guard settings.isEnabled, !settings.weekdays.isEmpty else { return [] }
        let today = DayKey(now, calendar: calendar)
        var result: [PlannedReminder] = []
        for offset in 0..<horizonDays {
            let day = today.adding(days: offset)
            guard settings.weekdays.contains(day.weekday), !reviewedDays.contains(day) else { continue }
            if let paused = settings.pausedThrough, day <= paused { continue }
            guard let fire = fireDate(day: day, minuteOfDay: settings.minuteOfDay, calendar: calendar), fire > now else { continue }
            let pick = abs(day.year * 400 + day.month * 31 + day.day)
            result.append(PlannedReminder(id: id(for: day), fireDate: fire, title: titles[pick % titles.count],
                                          body: bodies[pick % bodies.count]))
        }
        return Array(result.prefix(maxPending))
    }

    /// The chosen time on `day`, in `calendar`'s time zone. On a daylight-saving day where that time
    /// doesn't exist (for example 2:30 AM when clocks go forward), the next time that exists.
    static func fireDate(day: DayKey, minuteOfDay: Int, calendar: Calendar) -> Date? {
        let start = day.range(in: calendar).start
        let g = DailyDayCalendar.gregorian(in: calendar.timeZone)
        return g.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: start, matchingPolicy: .nextTime)
    }

    /// One identifier per day, so a replan replaces a reminder instead of adding a second one.
    static func id(for day: DayKey) -> String { idPrefix + day.string }

    /// Delivered reminders to take away: all of them when reminders are off, otherwise those for days
    /// now reviewed. Other notifications (bill reminders, other apps) are never touched.
    static func staleDelivered(_ delivered: [String], settings: DailyReminderSettings, reviewedDays: Set<DayKey>) -> [String] {
        delivered.filter { id in
            guard id.hasPrefix(idPrefix) else { return false }
            guard settings.isEnabled else { return true }
            guard let day = DayKey(string: String(id.dropFirst(idPrefix.count))) else { return true }
            return reviewedDays.contains(day)
        }
    }
}

/// Keeps Daily Tally reminders in step with the settings and the review history. Every refresh
/// replaces all of them, so there are never duplicates or reminders for reviewed days.
@MainActor
final class DailyReminderService {
    private let reviews: DailyReviewRepository
    private let scheduler: any NotificationScheduling
    private let defaults: UserDefaults
    private let calendar: () -> Calendar
    private var current: Task<Void, Never>?

    init(reviews: DailyReviewRepository, scheduler: any NotificationScheduling = SystemNotificationScheduler(),
         defaults: UserDefaults = .standard, calendar: @escaping () -> Calendar = { .current }) {
        self.reviews = reviews; self.scheduler = scheduler; self.defaults = defaults; self.calendar = calendar
    }

    func authorization() async -> ReminderAuthorization { await scheduler.authorization() }
    func requestAuthorization() async -> Bool { await scheduler.requestAuthorization() }

    @discardableResult
    func refresh(now: Date = .now) -> Task<Void, Never> {
        let settings = DailyReminderSettings.load(defaults)
        let cal = calendar()
        let today = DayKey(now, calendar: cal)
        // Yesterday is included so a delivered reminder for a day reviewed late is cleared too.
        let reviewed = settings.isEnabled
            ? reviews.currentlyReviewedDays(from: today.adding(days: -1), through: today.adding(days: DailyReminderPlanner.horizonDays),
                                            today: today, calendar: cal)
            : []
        let plan = DailyReminderPlanner.plan(settings: settings, reviewedDays: reviewed, now: now, calendar: cal)
        let previous = current
        previous?.cancel()
        let scheduler = scheduler
        let task = Task {
            await previous?.value
            await Self.apply(plan, scheduler: scheduler, calendar: cal, settings: settings, reviewedDays: reviewed)
        }
        current = task
        return task
    }

    nonisolated static func apply(_ plan: [PlannedReminder], scheduler: any NotificationScheduling, calendar: Calendar,
                                  settings: DailyReminderSettings, reviewedDays: Set<DayKey>) async {
        let delivered = await scheduler.deliveredIdentifiers()
        let stale = DailyReminderPlanner.staleDelivered(delivered, settings: settings, reviewedDays: reviewedDays)
        if !stale.isEmpty { await scheduler.removeDelivered(stale) }
        let old = await scheduler.pendingIdentifiers().filter { $0.hasPrefix(DailyReminderPlanner.idPrefix) }
        if !old.isEmpty { await scheduler.removePending(old) }
        // Never asks for permission here: only the settings switch does, when the user turns reminders on.
        guard !plan.isEmpty, !Task.isCancelled, await scheduler.authorization() == .allowed else { return }
        for reminder in plan {
            if Task.isCancelled { return }
            try? await scheduler.add(reminder, calendar: calendar)
        }
    }
}
