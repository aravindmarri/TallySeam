import Foundation

// Smart Check-Ins: what the person chose. These add to the Daily Tally reminder choices
// (`DailyReminderSettings`: on or off, time, weekdays, pause), which keep their keys and their meaning, so a reminder
// set up before Smart Check-Ins existed works exactly as before.

/// When reminder notifications are sent. Check-ins inside the app don't depend on it.
enum ReminderTiming: String, CaseIterable, Identifiable, Sendable {
    case off, fixed, smart

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .fixed: "Fixed Time"
        case .smart: "Smart Timing"
        }
    }
}

enum EngagementFrequency: String, CaseIterable, Identifiable, Sendable {
    /// The chosen days, with more room between them after check-ins are dismissed.
    case adaptive
    case daily
    case selectedDays
    /// No notifications: check-ins wait until TallySeam is open.
    case inAppOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .adaptive: "Adaptive"
        case .daily: "Daily"
        case .selectedDays: "Selected Days"
        case .inAppOnly: "In-App Only"
        }
    }

    var explanation: String {
        switch self {
        case .adaptive: "On the days you choose, and less often after you close several check-ins without using them."
        case .daily: "A reminder on every day that isn't reviewed yet. Check-ins inside TallySeam may come less often."
        case .selectedDays: "Only on the days you choose. Check-ins inside TallySeam may come less often."
        case .inAppOnly: "No notifications. Check-ins wait until you open TallySeam."
        }
    }
}

/// What a check-in can be about, as the person can switch it on and off.
enum CheckInTopic: String, CaseIterable, Identifiable, Sendable {
    case daily, weekly, monthly, catchUp, inbox, balances, statements

    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily: "Daily Check-In"
        case .weekly: "Weekly Review"
        case .monthly: "Monthly Review"
        case .catchUp: "Catch-Up Suggestions"
        case .inbox: "Financial Inbox Reminders"
        case .balances: "Monthly Balance Check-In"
        case .statements: "Statement Reminders"
        }
    }

    var systemImage: String {
        switch self {
        case .daily: "sun.horizon"
        case .weekly: "calendar"
        case .monthly: "sparkles.rectangle.stack"
        case .catchUp: "arrow.counterclockwise.circle"
        case .inbox: "tray"
        case .balances: "scalemass"
        case .statements: "doc.text.magnifyingglass"
        }
    }
}

/// Hours in which TallySeam starts nothing by itself: no invitation, no smart reminder, no snoozed one. A time the
/// person picks for a reminder is their own decision and is kept, even inside these hours.
struct QuietHours: Equatable, Sendable {
    static let defaultStart = 22 * 60
    static let defaultEnd = 7 * 60

    var isEnabled = true
    /// Minutes after midnight, local time.
    var start = defaultStart
    var end = defaultEnd

    /// Start included, end not. The same start and end means no quiet hours.
    func contains(minute: Int) -> Bool {
        guard isEnabled, start != end else { return false }
        return start < end ? (minute >= start && minute < end) : (minute >= start || minute < end)
    }

    /// `minute`, or the nearest quarter hour outside the quiet hours. Never in the small hours when the other side of the
    /// quiet hours is in the daytime: quiet from 8 PM to 2 AM doesn't mean a reminder at 2 AM is welcome.
    func nearestAllowed(_ minute: Int) -> Int {
        guard contains(minute: minute) else { return minute }
        let before = RoutineClock.adding(-RoutineClock.bucketMinutes, to: start)
        let sides = [before, end]
        let awake = sides.filter { !RoutineClock.isNight($0) }
        return (awake.isEmpty ? sides : awake).min { RoutineClock.distance(minute, $0) < RoutineClock.distance(minute, $1) } ?? minute
    }
}

/// Everything Smart Check-Ins adds to `DailyReminderSettings`, in the same UserDefaults. None of it is in backups, like
/// the other reminder choices, and Delete All Data removes it.
struct EngagementSettings: Equatable, Sendable {
    static let smartTimingKey = "smartCheckIns.smartTiming"
    static let learnsRoutineKey = "smartCheckIns.learnsRoutine"
    static let frequencyKey = "smartCheckIns.frequency"
    static let weekendMinuteKey = "smartCheckIns.weekendMinute"
    static let quietEnabledKey = "smartCheckIns.quietHours.enabled"
    static let quietStartKey = "smartCheckIns.quietHours.start"
    static let quietEndKey = "smartCheckIns.quietHours.end"
    static let topicsOffKey = "smartCheckIns.topicsOff"
    static let keys = [smartTimingKey, learnsRoutineKey, frequencyKey, weekendMinuteKey, quietEnabledKey, quietStartKey, quietEndKey, topicsOffKey]

    /// The existing reminder choices.
    var daily = DailyReminderSettings()
    var usesSmartTiming = false
    /// Off until the person turns it on. While off, nothing about when TallySeam is opened is kept.
    var learnsRoutine = false
    var frequency = EngagementFrequency.adaptive
    /// A different time on Saturday and Sunday; nil for the same time every day.
    var weekendMinute: Int?
    var quietHours = QuietHours()
    var topicsOff: Set<CheckInTopic> = []

    /// Smart Timing is a way of choosing the time of a reminder that is on, so an old "on" stays a fixed time.
    var timing: ReminderTiming {
        guard daily.isEnabled else { return .off }
        return usesSmartTiming ? .smart : .fixed
    }

    /// Days on which TallySeam may start a check-in, 1 = Sunday … 7 = Saturday.
    var allowedWeekdays: Set<Int> { frequency == .daily ? DailyReminderSettings.allWeekdays : daily.weekdays }

    func isOn(_ topic: CheckInTopic) -> Bool { !topicsOff.contains(topic) }
    mutating func set(_ topic: CheckInTopic, on: Bool) { if on { topicsOff.remove(topic) } else { topicsOff.insert(topic) } }

    func isPaused(on day: DayKey) -> Bool { daily.pausedThrough.map { day <= $0 } ?? false }

    static func load(_ defaults: UserDefaults = .standard) -> EngagementSettings {
        var s = EngagementSettings()
        s.daily = DailyReminderSettings.load(defaults)
        s.usesSmartTiming = defaults.bool(forKey: smartTimingKey)
        s.learnsRoutine = defaults.bool(forKey: learnsRoutineKey)
        s.frequency = defaults.string(forKey: frequencyKey).flatMap(EngagementFrequency.init(rawValue:)) ?? defaultFrequency(defaults, daily: s.daily)
        s.weekendMinute = minute(defaults, weekendMinuteKey)
        s.quietHours.isEnabled = defaults.object(forKey: quietEnabledKey) as? Bool ?? true
        s.quietHours.start = minute(defaults, quietStartKey) ?? QuietHours.defaultStart
        s.quietHours.end = minute(defaults, quietEndKey) ?? QuietHours.defaultEnd
        s.topicsOff = decodeTopics(defaults.string(forKey: topicsOffKey) ?? "")
        return s
    }

    /// Someone who already had reminders keeps exactly the days they had. Everyone else starts with Adaptive.
    static func defaultFrequency(_ defaults: UserDefaults, daily: DailyReminderSettings) -> EngagementFrequency {
        guard defaults.object(forKey: DailyReminderSettings.enabledKey) != nil else { return .adaptive }
        return daily.weekdays == DailyReminderSettings.allWeekdays ? .daily : .selectedDays
    }

    private static func minute(_ defaults: UserDefaults, _ key: String) -> Int? {
        guard let m = defaults.object(forKey: key) as? Int, (0..<RoutineClock.minutesPerDay).contains(m) else { return nil }
        return m
    }

    static func encodeTopics(_ topics: Set<CheckInTopic>) -> String { topics.map(\.rawValue).sorted().joined(separator: ",") }

    /// Unknown names are dropped, so a topic removed later never switches another one off.
    static func decodeTopics(_ text: String) -> Set<CheckInTopic> {
        Set(text.split(separator: ",").compactMap { CheckInTopic(rawValue: String($0)) })
    }

    // MARK: Changes

    /// Every choice is written out, so a default that is worked out from older choices is worked out only once.
    func save(_ defaults: UserDefaults = .standard) {
        daily.save(defaults)
        defaults.set(usesSmartTiming, forKey: Self.smartTimingKey)
        defaults.set(learnsRoutine, forKey: Self.learnsRoutineKey)
        defaults.set(frequency.rawValue, forKey: Self.frequencyKey)
        defaults.set(weekendMinute, forKey: Self.weekendMinuteKey)
        defaults.set(quietHours.isEnabled, forKey: Self.quietEnabledKey)
        defaults.set(quietHours.start, forKey: Self.quietStartKey)
        defaults.set(quietHours.end, forKey: Self.quietEndKey)
        defaults.set(Self.encodeTopics(topicsOff), forKey: Self.topicsOffKey)
    }

    /// Reset Personalization and Delete All Data: Smart Check-Ins' own choices go back to how they started. The
    /// reminder's switch, time, weekdays and pause stay as they are, so a smart reminder becomes one at a fixed time.
    static func reset(_ defaults: UserDefaults = .standard) {
        for key in keys { defaults.removeObject(forKey: key) }
    }
}
