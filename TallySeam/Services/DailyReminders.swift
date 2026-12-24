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
///
/// Smart Check-Ins decides through `EngagementDecisionEngine` what a day's one reminder is about, and may give it a
/// smart time. The reminders stay these ones: the same identifiers, the same limit, the same replacing.
enum DailyReminderPlanner {
    static let idPrefix = "daily-tally."
    /// Days ahead to schedule (today included).
    static let horizonDays = 7
    /// iOS keeps at most 64 pending notifications per app. Bill reminders use at most
    /// `BillReminderPlanner.maxPending`, so the two together stay within the limit. One a day, and one more for a
    /// check-in put off with "Remind Me Later", and the next statements someone asked to be reminded of.
    static let maxPending = horizonDays + 1 + maxStatements
    /// Reminders about statements further ahead than the coming days, the soonest first.
    static let maxStatements = 2
    static let statementHorizonDays = 62

    static let titles = ["Ready for your Daily Tally?", "Your Daily Tally"]
    static let bodies = [
        "Take a moment to review today's records.",
        "A few seconds to check today's records.",
        "Small habits. A clearer financial picture.",
    ]

    /// The reminder on its own: the chosen time on the chosen days.
    static func plan(settings: DailyReminderSettings, reviewedDays: Set<DayKey>, now: Date, calendar: Calendar) -> [PlannedReminder] {
        var engagement = EngagementSettings()
        engagement.daily = settings
        engagement.frequency = .selectedDays
        return plan(engagement, reviewedDays: reviewedDays, now: now, calendar: calendar)
    }

    /// Never contains an amount, account, merchant or description: these show on the Lock Screen.
    ///
    /// - A fixed time is what the person asked for, so it is kept even when a check-in was shown in the app that day. A
    ///   smart reminder isn't sent on such a day: one a day is enough.
    /// - Adaptive leaves more days between reminders after check-ins were closed unused.
    static func plan(_ settings: EngagementSettings, history: EngagementHistory = EngagementHistory(), smartTimes: ReminderTimes? = nil,
                     highlights: ReminderHighlights = ReminderHighlights(), reviewedDays: Set<DayKey>, now: Date, calendar: Calendar) -> [PlannedReminder] {
        guard settings.frequency != .inAppOnly else { return [] }
        let today = DayKey(now, calendar: calendar)
        var result: [PlannedReminder] = []
        let gap = settings.frequency == .adaptive ? history.daysBetweenCheckIns : 1
        // Only a check-in that already happened makes room; the first reminder is never put off.
        var last = gap > 1 ? history.lastShownDay(through: today) : nil
        if settings.timing != .off {
            for offset in 0..<horizonDays {
                let day = today.adding(days: offset)
                guard settings.allowedWeekdays.contains(day.weekday), !reviewedDays.contains(day), !settings.isPaused(on: day) else { continue }
                if gap > 1, let last, last.days(to: day) < gap { continue }
                if settings.timing == .smart, history.wasShown(on: day) { continue }
                guard let kind = EngagementDecisionEngine.reminderKind(on: day, today: today, highlights: highlights, settings: settings),
                      let fire = fireDate(day: day, minuteOfDay: minute(on: day, settings: settings, smartTimes: smartTimes), calendar: calendar),
                      fire > now else { continue }
                result.append(reminder(kind, day: day, fireDate: fire))
                last = day
            }
        }
        result += statements(settings, highlights: highlights, today: today, planned: result, now: now, calendar: calendar)
        if let later = snoozed(settings, history: history, reviewedDays: reviewedDays, today: today, planned: result, now: now, calendar: calendar) {
            result.append(later)
        }
        return Array(result.sorted { $0.fireDate < $1.fireDate }.prefix(maxPending))
    }

    /// Reminders about expected statements on days that have no other: later than the coming week, or with the daily reminder
    /// off, because someone asked for these by themselves. Only a pause holds them back.
    private static func statements(_ settings: EngagementSettings, highlights: ReminderHighlights, today: DayKey, planned: [PlannedReminder],
                                   now: Date, calendar: Calendar) -> [PlannedReminder] {
        guard settings.isOn(.statements) else { return [] }
        let taken = Set(planned.compactMap { day(in: $0.id) })
        return highlights.statementsOn.keys.sorted().filter { !taken.contains($0) && !settings.isPaused(on: $0) && (0...statementHorizonDays).contains(today.days(to: $0)) }
            .compactMap { day -> PlannedReminder? in
                let minute = settings.quietHours.nearestAllowed(settings.daily.minuteOfDay)
                guard let fire = fireDate(day: day, minuteOfDay: minute, calendar: calendar), fire > now else { return nil }
                return reminder(.statement, day: day, fireDate: fire)
            }
            .prefix(maxStatements).map { $0 }
    }

    /// Whether `day` has a reminder of its own, still to come or already sent. The time of day doesn't matter here.
    static func hasReminder(on day: DayKey, settings: EngagementSettings, history: EngagementHistory, isReviewed: Bool, calendar: Calendar) -> Bool {
        guard settings.timing != .off else { return false }
        return plan(settings, history: history, reviewedDays: isReviewed ? [day] : [], now: day.range(in: calendar).start.addingTimeInterval(-1), calendar: calendar)
            .contains { self.day(in: $0.id) == day && !$0.id.hasSuffix(laterSuffix) }
    }

    /// The day's own reminders in a plan, for knowing later which of them have come. One asked for with "Remind Me Later"
    /// isn't among them: it is an answer, not another question.
    static func planned(_ plan: [PlannedReminder], highlights: ReminderHighlights, today: DayKey, calendar: Calendar) -> [PlannedCheckInReminder] {
        plan.compactMap { reminder in
            guard !reminder.id.hasSuffix(laterSuffix), let day = day(in: reminder.id) else { return nil }
            let kind = kind(in: reminder.id)
            return PlannedCheckInReminder(day: day, minute: RoutineClock.minute(of: reminder.fireDate, calendar: calendar), kind: kind,
                                          topics: highlights.topics(of: kind, on: day, today: today))
        }
    }

    /// The time of a reminder on `day`. Smart Timing uses the time worked out for it and, until there is one, the chosen
    /// time. A smart time keeps out of quiet hours; a chosen one is kept as it is.
    static func minute(on day: DayKey, settings: EngagementSettings, smartTimes: ReminderTimes?) -> Int {
        if settings.timing == .smart, let smartTimes { return settings.quietHours.nearestAllowed(smartTimes.minute(on: day)) }
        return ReminderTimes(weekday: settings.daily.minuteOfDay, weekend: settings.weekendMinute).minute(on: day)
    }

    /// "Remind Me Later": one more reminder today, unless the day's own reminder comes at about that time or earlier.
    private static func snoozed(_ settings: EngagementSettings, history: EngagementHistory, reviewedDays: Set<DayKey>, today: DayKey,
                                planned: [PlannedReminder], now: Date, calendar: Calendar) -> PlannedReminder? {
        guard let snooze = history.snooze, snooze.day == today, snooze.notifies, !reviewedDays.contains(today), !settings.isPaused(on: today),
              let fire = fireDate(day: today, minuteOfDay: snooze.minute, calendar: calendar), fire > now,
              !planned.contains(where: { self.day(in: $0.id) == today && $0.fireDate <= fire.addingTimeInterval(3_600) }) else { return nil }
        var later = reminder(.nothingYet, day: today, fireDate: fire)
        later.id += laterSuffix
        return later
    }

    private static func reminder(_ kind: CheckInKind, day: DayKey, fireDate: Date) -> PlannedReminder {
        let pick = abs(day.year * 400 + day.month * 31 + day.day)
        let text = switch kind {
        case .monthlyReview: (title: "Your monthly review is ready", body: "Take a look whenever it suits you.")
        case .weeklyReview: (title: "Your weekly review is ready", body: "See how your week went.")
        case .catchUp: (title: "Welcome back", body: "Let's get everything up to date.")
        case .inbox: (title: "A few things are waiting", body: "Ready to finish reviewing your entries?")
        // No bank, account or amount: this shows on the Lock Screen.
        case .statement: (title: "Statement check-in", body: "A statement you were expecting may be ready to import.")
        case .changedActivity: (title: "One more thing", body: "There's new activity to review.")
        default: (title: titles[pick % titles.count], body: bodies[pick % bodies.count])
        }
        return PlannedReminder(id: id(for: day, kind: kind), fireDate: fireDate, title: text.title, body: text.body)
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

    static let laterSuffix = ".later"

    /// The same, with what the reminder is about when that isn't the day itself, so a tap opens the right screen.
    static func id(for day: DayKey, kind: CheckInKind) -> String {
        [.monthlyReview, .weeklyReview, .catchUp, .inbox, .changedActivity, .statement].contains(kind) ? id(for: day) + "." + kind.rawValue : id(for: day)
    }

    /// The day in an identifier, or nil when it isn't one of these reminders.
    static func day(in identifier: String) -> DayKey? {
        guard identifier.hasPrefix(idPrefix) else { return nil }
        return DayKey(string: String(identifier.dropFirst(idPrefix.count).prefix(10)))
    }

    /// What a reminder is about; nil for the ordinary daily one.
    static func kind(in identifier: String) -> CheckInKind? {
        guard identifier.hasPrefix(idPrefix) else { return nil }
        let parts = identifier.dropFirst(idPrefix.count).split(separator: ".")
        return parts.count == 2 ? CheckInKind(rawValue: String(parts[1])) : nil
    }

    /// Delivered reminders to take away: all of them when reminders are off, otherwise those for days
    /// now reviewed. Other notifications (bill reminders, other apps) are never touched.
    static func staleDelivered(_ delivered: [String], settings: DailyReminderSettings, reviewedDays: Set<DayKey>, isWaitingForStatement: Bool = false) -> [String] {
        delivered.filter { id in
            guard id.hasPrefix(idPrefix) else { return false }
            // About a statement, not about the day: gone once the statement is here.
            if kind(in: id) == .statement { return !isWaitingForStatement }
            // One asked for with "Remind Me Later" doesn't need the daily reminder to be on.
            guard settings.isEnabled || id.hasSuffix(laterSuffix) else { return true }
            guard let day = day(in: id) else { return true }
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
    /// What the coming days bring, read when a plan is made. Without it reminders are about the day only.
    var highlights: (@MainActor (_ now: Date, _ calendar: Calendar) -> ReminderHighlights)?

    init(reviews: DailyReviewRepository, scheduler: any NotificationScheduling = SystemNotificationScheduler(),
         defaults: UserDefaults = .standard, calendar: @escaping () -> Calendar = { .current }) {
        self.reviews = reviews; self.scheduler = scheduler; self.defaults = defaults; self.calendar = calendar
    }

    func authorization() async -> ReminderAuthorization { await scheduler.authorization() }
    func requestAuthorization() async -> Bool { await scheduler.requestAuthorization() }

    @discardableResult
    func refresh(now: Date = .now) -> Task<Void, Never> {
        let settings = EngagementSettings.load(defaults)
        let store = EngagementStore(defaults: defaults)
        let cal = calendar()
        let today = DayKey(now, calendar: cal)
        var history = store.history
        history.noteSentReminders(today: today, minute: RoutineClock.minute(of: now, calendar: cal))
        if history != store.history { store.history = history }
        let highlights = highlights?(now, cal) ?? ReminderHighlights()
        let isUsed = settings.timing != .off || history.isSnoozed(on: today) || !highlights.statementsOn.isEmpty
        // Yesterday is included so a delivered reminder for a day reviewed late is cleared too.
        let reviewed = isUsed
            ? reviews.currentlyReviewedDays(from: today.adding(days: -1), through: today.adding(days: DailyReminderPlanner.horizonDays),
                                            today: today, calendar: cal)
            : []
        let plan = isUsed
            ? DailyReminderPlanner.plan(settings, history: history, smartTimes: settings.timing == .smart ? store.routine.smartTime?.times : nil,
                                        highlights: highlights, reviewedDays: reviewed, now: now, calendar: cal)
            : []
        let expected = DailyReminderPlanner.planned(plan, highlights: highlights, today: today, calendar: cal)
        let previous = current
        previous?.cancel()
        let scheduler = scheduler
        let daily = settings.daily
        let task = Task {
            await previous?.value
            await Self.apply(plan, scheduler: scheduler, calendar: cal, settings: daily, reviewedDays: reviewed,
                             isWaitingForStatement: highlights.isWaitingForStatement)
            let isAllowed = expected.isEmpty ? false : await scheduler.authorization() == .allowed
            guard !Task.isCancelled else { return }
            // Without permission none will appear, so none is waited for.
            var history = store.history
            history.plan(isAllowed ? expected : [])
            if history != store.history { store.history = history }
        }
        current = task
        return task
    }

    nonisolated static func apply(_ plan: [PlannedReminder], scheduler: any NotificationScheduling, calendar: Calendar,
                                  settings: DailyReminderSettings, reviewedDays: Set<DayKey>, isWaitingForStatement: Bool = false) async {
        let delivered = await scheduler.deliveredIdentifiers()
        let stale = DailyReminderPlanner.staleDelivered(delivered, settings: settings, reviewedDays: reviewedDays, isWaitingForStatement: isWaitingForStatement)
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
