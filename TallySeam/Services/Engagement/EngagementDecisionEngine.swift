import Foundation

// The one place that decides whether to check in, about what, and when. Pure and deterministic: the clock, the calendar,
// the choices and the facts are all passed in. Both the check-ins inside the app and the reminder notifications
// (`DailyReminderPlanner`) follow it, so they never compete. Bill reminders are a separate thing people asked for:
// nothing here reads, moves or cancels them.

// MARK: What is known

/// The previous month or week, as far as an invitation needs it.
struct ReviewPeriodFacts: Equatable, Sendable {
    /// The period's first day.
    var start: DayKey
    /// Enough was recorded for a review to say something true and useful.
    var isMeaningful: Bool

    var monthTopic: String { "month-" + String(start.string.prefix(7)) }
    var weekTopic: String { "week-" + start.string }
}

/// Everything a decision depends on. Counts, days and short tokens: no amounts, names or records.
struct EngagementContext: Equatable, Sendable {
    struct ChangedDay: Equatable, Sendable {
        var day: DayKey
        /// Stands for the day's records as they are now, so a later change is a new thing to ask about.
        var token: String
    }

    struct CatchUp: Equatable, Sendable {
        var openDays: Int
        var firstOpenDay: DayKey
        /// A catch-up session was paused.
        var isUnderWay = false
    }

    var now: Date
    var calendar: Calendar
    var settings = EngagementSettings()
    var history = EngagementHistory()

    var todayState = DailyDayState.notReviewed
    var recordsToday = 0
    /// Something was recorded or reviewed before today. Someone new is asked for a first record on Home instead.
    var hasHistory = true
    /// The most recent day whose records changed after its review.
    var changed: ChangedDay?
    var catchUp: CatchUp?
    /// One token for each Financial Inbox item that has been waiting since before today.
    var inboxTokens: [String] = []
    /// Everything waiting there is a statement.
    var inboxHoldsOnlyStatements = false
    /// Expected statements that aren't here yet, as topics.
    var statementTopics: [String] = []
    var month: ReviewPeriodFacts?
    var week: ReviewPeriodFacts?
    /// The month (yyyymm) whose balance check-in is due, for someone who uses them.
    var balancesDue: Int?
    /// A reminder notification is planned for today, or already went out, and notifications are allowed.
    var hasReminderToday = false
    /// The time or times that suit, when that is clear.
    var suggestedTimes: ReminderTimes?

    var today: DayKey { DayKey(now, calendar: calendar) }
    var minute: Int { RoutineClock.minute(of: now, calendar: calendar) }
}

// MARK: What is decided

/// One check-in to show.
struct CheckIn: Equatable, Sendable, Identifiable {
    var kind: CheckInKind
    /// What it is about, for not asking twice.
    var topics: [String]
    /// The day to review, for a changed day.
    var day: DayKey?
    /// The first day of the month or week to look back on.
    var periodStart: DayKey?
    var recordsToday = 0
    var resumesCatchUp = false
    /// What waits in the inbox are statements, so the words can say so.
    var isAboutStatements = false
    var suggestedTimes: ReminderTimes?

    var id: String { kind.rawValue + (topics.first ?? "") }
}

enum EngagementDecision: Equatable, Sendable {
    /// Why nothing is shown. For tests and for understanding the rules, never for people to read.
    enum Quiet: String, Equatable, Sendable {
        case paused, quietHours, notToday, snoozed, alreadyToday, moreRoom, nothingUseful
    }

    case show(CheckIn)
    case quiet(Quiet)

    var checkIn: CheckIn? { if case .show(let c) = self { c } else { nil } }
}

struct EngagementRules: Equatable, Sendable {
    /// Before this hour a question about the day comes too early.
    var dayCheckInsStart = 11 * 60
    /// From this hour the day is wrapped up.
    var eveningStart = 18 * 60
    /// A weekly review is offered during the first days of the new week.
    var weeklyOfferDays = 3
    /// "Later" brings a daily check-in back after this long.
    var snoozeMinutes = 3 * 60
    /// A snooze shorter than this isn't worth it; tomorrow is soon enough.
    var minimumSnoozeMinutes = 45
    /// A new time is only suggested when it is at least this far from the fixed one.
    var suggestionDistance = 60
    /// After reminders are turned off, no time is suggested for this many days.
    var daysQuietAfterTurningOff = 60
    /// Snoozes needed near one time, within two weeks, before that time is suggested.
    var snoozesForSuggestion = 3
}

enum EngagementDecisionEngine {
    static let smartTimeTopic = "smart-time"

    /// The check-in to show inside the app now, or why there is none.
    ///
    /// Rules that hold for every kind: not while paused, not in quiet hours, only on the chosen days, at most one a day,
    /// and more room after several were closed unused. A smart reminder that came today was that one. A fixed reminder is
    /// the person's own, so it isn't counted; it only covers the question about the day. Then the first kind in order that
    /// has something useful to say.
    static func decide(_ c: EngagementContext, rules: EngagementRules = EngagementRules()) -> EngagementDecision {
        let today = c.today
        if c.settings.isPaused(on: today) { return .quiet(.paused) }
        if c.settings.quietHours.contains(minute: c.minute) { return .quiet(.quietHours) }
        guard c.settings.allowedWeekdays.contains(today.weekday) else { return .quiet(.notToday) }

        if let snooze = c.history.snooze, snooze.day == today {
            guard c.minute >= snooze.minute else { return .quiet(.snoozed) }
            // Asked to come back today, so the one-a-day rule doesn't hold it back; whether it is still useful does.
            return ordinaryDaily(c, rules: rules).map(EngagementDecision.show) ?? .quiet(.nothingUseful)
        }
        if c.history.wasShown(on: today) { return .quiet(.alreadyToday) }

        let gap = c.history.lastShownDay(through: today).map { $0.days(to: today) } ?? .max
        let needsRoom = gap < c.history.daysBetweenCheckIns
        let sent = c.settings.timing == .smart && c.history.lastReminder?.day == today ? c.history.lastReminder : nil
        if sent?.kind == .monthlyReview { return .quiet(.alreadyToday) }
        for candidate in candidates(c, rules: rules) {
            // The monthly review comes once a month, so it isn't held back by check-ins about other things.
            if needsRoom || sent != nil, candidate.kind != .monthlyReview { continue }
            return .show(candidate)
        }
        return .quiet(sent != nil ? .alreadyToday : needsRoom ? .moreRoom : .nothingUseful)
    }

    /// Everything worth asking about now, most important first.
    static func candidates(_ c: EngagementContext, rules: EngagementRules = EngagementRules()) -> [CheckIn] {
        let today = c.today
        let on = c.settings.isOn
        var result: [CheckIn] = []
        let daily = ordinaryDaily(c, rules: rules)

        if let daily, daily.kind == .wrapUp, c.recordsToday > 0, !c.hasReminderToday { result.append(daily) }
        if on(.monthly), let month = c.month, let offer = monthly(month, today: today, history: c.history) { result.append(offer) }
        if on(.statements), c.statementTopics.contains(where: { c.history.isAvailable($0, on: today) }) {
            result.append(CheckIn(kind: .statement, topics: c.statementTopics))
        }
        if on(.inbox), !c.inboxTokens.isEmpty {
            let topics = c.inboxTokens.map { "inbox-" + $0 }
            // The same items aren't brought up again; one that is new is.
            if topics.contains(where: { c.history.isAvailable($0, on: today) }) { result.append(CheckIn(kind: .inbox, topics: topics, isAboutStatements: c.inboxHoldsOnlyStatements)) }
        }
        if on(.daily), let changed = c.changed {
            let topic = "changed-\(changed.day)-\(changed.token)"
            if c.history.isAvailable(topic, on: today) { result.append(CheckIn(kind: .changedActivity, topics: [topic], day: changed.day)) }
        }
        if on(.catchUp), let catchUp = c.catchUp {
            let topic = "catch-up-\(catchUp.firstOpenDay)"
            // The first open day moves along with the 30-day window, so a week also has to pass.
            let last = c.history.lastShownDay(through: today) { $0 == .catchUp }
            if c.history.isAvailable(topic, on: today), last.map({ $0.days(to: today) >= 7 }) ?? true {
                result.append(CheckIn(kind: .catchUp, topics: [topic], resumesCatchUp: catchUp.isUnderWay))
            }
        }
        if on(.weekly), let week = c.week, let offer = weekly(week, today: today, history: c.history, rules: rules) { result.append(offer) }
        if on(.balances), let month = c.balancesDue, c.history.isAvailable("balances-\(month)", on: today) {
            result.append(CheckIn(kind: .balances, topics: ["balances-\(month)"]))
        }

        // A reminder today already asks about the day, at the time the person wants it.
        let isCovered = c.hasReminderToday || result.contains(where: { $0.kind.isOrdinaryDaily })
        let ordinary = isCovered ? nil : daily
        let suggestion = smartTime(c, rules: rules)
        // An ordinary check-in is there most days, so after one of them the suggestion gets its turn, or it never would.
        let ordinaryLately = c.history.lastShownDay(through: today, where: \.isOrdinaryDaily).map { $0.days(to: today) <= 3 } ?? false
        result += (ordinaryLately ? [suggestion, ordinary] : [ordinary, suggestion]).compactMap { $0 }
        return result
    }

    /// The question about today itself, while the day is still open.
    static func ordinaryDaily(_ c: EngagementContext, rules: EngagementRules = EngagementRules()) -> CheckIn? {
        guard c.settings.isOn(.daily), c.hasHistory, !c.todayState.isReviewed, !c.todayState.needsAnotherReview,
              c.minute >= rules.dayCheckInsStart else { return nil }
        let kind: CheckInKind = c.minute >= rules.eveningStart ? .wrapUp : c.recordsToday > 0 ? .anythingElse : .nothingYet
        return CheckIn(kind: kind, topics: [], recordsToday: c.recordsToday)
    }

    static func monthly(_ month: ReviewPeriodFacts, today: DayKey, history: EngagementHistory) -> CheckIn? {
        guard month.isMeaningful, month.start == today.addingMonths(-1), history.isAvailable(month.monthTopic, on: today) else { return nil }
        return CheckIn(kind: .monthlyReview, topics: [month.monthTopic], periodStart: month.start)
    }

    static func weekly(_ week: ReviewPeriodFacts, today: DayKey, history: EngagementHistory, rules: EngagementRules = EngagementRules()) -> CheckIn? {
        let sinceEnd = week.start.adding(days: 7).days(to: today)
        guard week.isMeaningful, (0..<rules.weeklyOfferDays).contains(sinceEnd), history.isAvailable(week.weekTopic, on: today) else { return nil }
        return CheckIn(kind: .weeklyReview, topics: [week.weekTopic], periodStart: week.start)
    }

    /// "Would you like a reminder around 12:00 PM?" Only offered, never applied, and only once unless "Later" was
    /// the answer.
    static func smartTime(_ c: EngagementContext, rules: EngagementRules = EngagementRules()) -> CheckIn? {
        guard c.settings.timing != .smart, c.history.isAvailable(smartTimeTopic, on: c.today, againAfter: 14), let times = c.suggestedTimes else { return nil }
        if c.settings.timing == .fixed, RoutineClock.distance(times.weekday, c.settings.daily.minuteOfDay) < rules.suggestionDistance { return nil }
        if let off = c.history.events.last(where: { $0.outcome == .remindersTurnedOff })?.day, off.days(to: c.today) < rules.daysQuietAfterTurningOff { return nil }
        return CheckIn(kind: .smartTime, topics: [smartTimeTopic], suggestedTimes: times)
    }

    /// The time someone keeps putting check-ins off to, or else the one their routine points to.
    static func suggestedTimes(profile: RoutineProfile, history: EngagementHistory, today: DayKey, quietHours: QuietHours,
                               rules: EngagementRules = EngagementRules()) -> ReminderTimes? {
        let snoozes = history.snoozeMinutes(since: today.adding(days: -13))
        let config = AdaptiveReminderConfig(windowDays: 14, minimumDays: rules.snoozesForSuggestion)
        let observations = snoozes.map { RoutineObservation(day: $0.day, minute: $0.minute, kind: .opened) }
        if let later = AdaptiveReminderPlanner.estimate(observations, today: today, config: config) {
            return AdaptiveReminderPlanner.times(for: RoutineProfile(everyDay: later), quietHours: quietHours)
        }
        return AdaptiveReminderPlanner.times(for: profile, quietHours: quietHours)
    }

    /// When "Later" brings today's check-in back: in three hours, earlier when quiet hours or the end of the day come
    /// first, and not at all when that is almost now.
    static func snoozeMinute(from minute: Int, quietHours: QuietHours, rules: EngagementRules = EngagementRules()) -> Int? {
        var target = (minute + rules.snoozeMinutes + RoutineClock.bucketMinutes - 1) / RoutineClock.bucketMinutes * RoutineClock.bucketMinutes
        target = min(target, RoutineClock.minutesPerDay - 2 * RoutineClock.bucketMinutes)
        while target > minute, quietHours.contains(minute: target) { target -= RoutineClock.bucketMinutes }
        return target - minute >= rules.minimumSnoozeMinutes ? target : nil
    }
}

// MARK: Reminder notifications

/// What the coming days bring, so a day's one reminder can say the most useful thing.
struct ReminderHighlights: Equatable, Sendable {
    /// Days on which a monthly or weekly review becomes ready.
    var monthlyOn: DayKey?
    var weeklyOn: Set<DayKey> = []
    /// Today only: tomorrow it may already be done, and no app code runs then to check.
    var today: CheckInKind?
    /// What today's is about, for not asking twice.
    var todayTopics: [String] = []
    /// The days of reminders about expected statements, with what each is about.
    var statementsOn: [DayKey: [String]] = [:]
    /// An expected statement still isn't here, so a reminder that was delivered isn't out of date.
    var isWaitingForStatement = false

    /// The topics of a reminder about `kind` on `day`. The monthly review has none here: its invitation inside the app is
    /// worth seeing once, also after a reminder that may have gone unseen.
    func topics(of kind: CheckInKind?, on day: DayKey, today: DayKey) -> [String] {
        if kind == .statement { return statementsOn[day] ?? [] }
        if kind == .weeklyReview { return [ReviewPeriodFacts(start: day.adding(days: -7), isMeaningful: true).weekTopic] }
        return day == today && kind != nil && kind == self.today ? todayTopics : []
    }
}

extension EngagementDecisionEngine {
    /// What a reminder on `day` is about: the same order as inside the app.
    static func reminderKind(on day: DayKey, today: DayKey, highlights: ReminderHighlights, settings: EngagementSettings) -> CheckInKind? {
        if highlights.monthlyOn == day, settings.isOn(.monthly) { return .monthlyReview }
        // Asked for by the person for this very day.
        if highlights.statementsOn[day] != nil, settings.isOn(.statements) { return .statement }
        if day == today, let kind = highlights.today, kind.topic.map(settings.isOn) ?? false { return kind }
        if highlights.weeklyOn.contains(day), settings.isOn(.weekly) { return .weeklyReview }
        return settings.isOn(.daily) ? .nothingYet : nil
    }

    /// The most pressing thing about today that isn't the day itself, for today's reminder.
    static func todayHighlight(_ c: EngagementContext) -> CheckIn? {
        candidates(c).first { [.inbox, .changedActivity, .catchUp].contains($0.kind) }
    }
}
