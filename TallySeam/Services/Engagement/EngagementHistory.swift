import Foundation

// What Smart Check-Ins remembers, so it doesn't ask twice: which kind of check-in was shown on which day and what the
// person did with it. Days, kinds and quarter hours only: never an amount, a merchant, an account or a record. Kept in
// UserDefaults on this iPhone, a bounded number of short entries, never in backups, and removed by Reset
// Personalization and Delete All Data.

/// The check-ins there are, most important first (see `EngagementDecisionEngine`).
enum CheckInKind: String, CaseIterable, Codable, Sendable {
    /// The day is ending and has records that aren't reviewed.
    case wrapUp
    case monthlyReview
    /// A statement was expected and isn't here yet, for an account whose reminders are on.
    case statement
    case inbox
    /// Records changed after a review.
    case changedActivity
    case catchUp
    case weeklyReview
    case balances
    /// Nothing recorded today.
    case nothingYet
    /// Something is recorded today.
    case anythingElse
    /// A convenient time for the reminder.
    case smartTime

    /// The switch in Settings it belongs to. The suggestion of a time has none: "No Thanks" turns it off.
    var topic: CheckInTopic? {
        switch self {
        case .wrapUp, .nothingYet, .anythingElse, .changedActivity: .daily
        case .monthlyReview: .monthly
        case .weeklyReview: .weekly
        case .inbox: .inbox
        case .catchUp: .catchUp
        case .balances: .balances
        case .statement: .statements
        case .smartTime: nil
        }
    }

    /// Asks about today in general, not about one thing that is waiting.
    var isOrdinaryDaily: Bool { self == .wrapUp || self == .nothingYet || self == .anythingElse }
}

struct EngagementEvent: Equatable, Sendable, Codable {
    enum Outcome: String, Codable, Sendable, CaseIterable {
        case presented
        /// The main action was used.
        case accepted
        /// Another helpful action was used, such as Add Transaction or Nothing So Far.
        case acted
        case dismissed
        case snoozed
        /// A reminder was tapped. One that wasn't says nothing: it may never have been seen.
        case reminderOpened
        case reviewCompleted
        case remindersTurnedOff

        /// The check-in was useful, so earlier dismissals no longer count.
        var isHelpful: Bool { self == .accepted || self == .acted || self == .reminderOpened || self == .reviewCompleted }
    }

    var day: DayKey
    var kind: CheckInKind?
    var outcome: Outcome
    /// For a snooze: the quarter hour it was moved to.
    var minute: Int?
}

/// Something that was asked about once: the month, a day's changes, an inbox item. It isn't asked about again, except
/// once or twice more after "Later".
struct EngagementTopicState: Equatable, Sendable, Codable {
    var lastShown: DayKey
    var timesShown: Int
    /// Used, dismissed or turned down. Never shown again.
    var isSettled: Bool
}

struct CheckInSnooze: Equatable, Sendable, Codable {
    var day: DayKey
    /// Minutes after midnight, local time.
    var minute: Int
    /// Asked for with "Remind Me Later", so a notification is wanted.
    var notifies: Bool
}

/// A reminder that is planned: when it comes and which waiting things it asks about.
struct PlannedCheckInReminder: Equatable, Sendable, Codable {
    var day: DayKey
    /// Minutes after midnight, local time.
    var minute: Int
    /// nil for the ordinary one, about the day itself.
    var kind: CheckInKind?
    var topics: [String]
}

struct EngagementHistory: Equatable, Sendable, Codable {
    static let keptDays = 60
    static let maximumEvents = 160
    static let maximumTopics = 120
    static let keptTopicDays = 400

    private(set) var events: [EngagementEvent] = []
    private(set) var topics: [String: EngagementTopicState] = [:]
    private(set) var snooze: CheckInSnooze?
    /// The coming week's reminders, at most one a day. No app code runs when one appears, so this is how TallySeam knows
    /// afterwards that it did.
    private(set) var planned: [PlannedCheckInReminder]?
    /// The latest one whose time has passed.
    private(set) var lastReminder: PlannedCheckInReminder?

    // MARK: Reading

    func wasShown(on day: DayKey) -> Bool { events.contains { $0.outcome == .presented && $0.day == day } }

    /// The latest day up to `today` on which a check-in was shown. Days after it come from a clock that was set ahead, and
    /// would keep check-ins quiet until then.
    func lastShownDay(through today: DayKey, where matches: (CheckInKind) -> Bool = { _ in true }) -> DayKey? {
        events.last { $0.outcome == .presented && $0.day <= today && $0.kind.map(matches) == true }?.day
    }

    /// Check-ins closed in a row without being useful. Anything helpful starts it again from zero; a snooze doesn't count.
    var dismissalsInARow: Int {
        var n = 0
        for e in events.reversed() {
            if e.outcome.isHelpful { break }
            if e.outcome == .dismissed { n += 1 }
        }
        return n
    }

    /// Days from one check-in to the next. One dismissal changes nothing; more of them give more room, up to two weeks.
    var daysBetweenCheckIns: Int {
        switch dismissalsInARow {
        case ...1: 1
        case 2: 2
        case 3: 4
        case 4...5: 7
        default: 14
        }
    }

    func isSnoozed(on day: DayKey) -> Bool { snooze?.day == day }

    /// The times snoozed to lately, for suggesting a better one.
    func snoozeMinutes(since day: DayKey) -> [(day: DayKey, minute: Int)] {
        events.compactMap { e in e.outcome == .snoozed && e.day >= day ? e.minute.map { (e.day, $0) } : nil }
    }

    /// Whether this was asked about already. After "Later" it may come back `againAfter` days later, at most
    /// `maximumTimes` in all.
    func isAvailable(_ topic: String, on day: DayKey, againAfter days: Int = 2, maximumTimes: Int = 2) -> Bool {
        guard let state = topics[topic] else { return true }
        let since = state.lastShown.days(to: day)
        return !state.isSettled && state.timesShown < maximumTimes && (since >= days || since < 0)
    }

    // MARK: Writing

    mutating func record(_ outcome: EngagementEvent.Outcome, kind: CheckInKind? = nil, minute: Int? = nil, on day: DayKey) {
        // The same review or reminder tap twice in a day is one event.
        if outcome == .reviewCompleted || outcome == .reminderOpened, events.contains(where: { $0.outcome == outcome && $0.day == day }) { return }
        events.append(EngagementEvent(day: day, kind: kind, outcome: outcome, minute: minute))
        prune(today: day)
    }

    mutating func showed(_ kind: CheckInKind, topics keys: [String], on day: DayKey) {
        record(.presented, kind: kind, on: day)
        asked(about: keys, on: day)
        snooze = nil
    }

    private mutating func asked(about keys: [String], on day: DayKey) {
        for key in keys {
            topics[key] = EngagementTopicState(lastShown: day, timesShown: (topics[key]?.timesShown ?? 0) + 1, isSettled: topics[key]?.isSettled ?? false)
        }
    }

    mutating func plan(_ reminders: [PlannedCheckInReminder]) { planned = reminders.isEmpty ? nil : reminders }

    /// Reminders whose time has passed have asked about what they were about, so the next one doesn't ask again right away.
    /// It says nothing about the answer: a reminder may never have been seen.
    mutating func noteSentReminders(today: DayKey, minute: Int) {
        let passed = (planned ?? []).filter { $0.day < today || ($0.day == today && $0.minute <= minute) }
        guard let latest = passed.max(by: { ($0.day, $0.minute) < ($1.day, $1.minute) }) else { return }
        plan((planned ?? []).filter { !passed.contains($0) })
        for reminder in passed { asked(about: reminder.topics, on: reminder.day) }
        lastReminder = latest
        prune(today: today)
    }

    mutating func settle(_ keys: [String], on day: DayKey) {
        for key in keys {
            topics[key] = EngagementTopicState(lastShown: topics[key]?.lastShown ?? day, timesShown: max(1, topics[key]?.timesShown ?? 1), isSettled: true)
        }
        prune(today: day)
    }

    mutating func snooze(until minute: Int, notifies: Bool, kind: CheckInKind, on day: DayKey) {
        snooze = CheckInSnooze(day: day, minute: minute, notifies: notifies)
        record(.snoozed, kind: kind, minute: RoutineClock.bucket(minute: minute), on: day)
    }

    mutating func clearSnooze() { snooze = nil }

    /// Entries from a clock that was set ahead are dropped too.
    private mutating func prune(today: DayKey) {
        events.removeAll { $0.day < today.adding(days: -Self.keptDays) || $0.day > today.adding(days: 1) }
        if events.count > Self.maximumEvents { events.removeFirst(events.count - Self.maximumEvents) }
        topics = topics.filter { $0.value.lastShown >= today.adding(days: -Self.keptTopicDays) }
        if topics.count > Self.maximumTopics {
            let oldest = topics.sorted { ($0.value.lastShown, $0.key) < ($1.value.lastShown, $1.key) }.prefix(topics.count - Self.maximumTopics)
            for (key, _) in oldest { topics[key] = nil }
        }
        if let s = snooze, s.day != today { snooze = nil }
    }
}

/// What Learn My Routine keeps: the quarter hours TallySeam was opened in over the last four weeks, and the smart time.
/// Exists only while the person has it turned on.
struct LearnedRoutine: Equatable, Sendable, Codable {
    static let maximumPerDay = 4

    /// Nothing from before this day counts: set by Reset Learned Routine.
    var since: DayKey?
    private(set) var visits: [RoutineObservation] = []
    var smartTime: SmartTimeState?

    init(since: DayKey? = nil, visits: [RoutineObservation] = [], smartTime: SmartTimeState? = nil) {
        self.since = since; self.visits = visits; self.smartTime = smartTime
    }

    mutating func add(_ observation: RoutineObservation, config: AdaptiveReminderConfig = AdaptiveReminderConfig()) {
        let first = observation.day.adding(days: -(config.windowDays - 1))
        visits.removeAll { $0.day < first || $0.day > observation.day.adding(days: 1) }
        guard !visits.contains(where: { $0.day == observation.day && $0.minute == observation.minute }),
              visits.filter({ $0.day == observation.day }).count < Self.maximumPerDay else { return }
        visits.append(observation)
    }

    func usable(_ observations: [RoutineObservation]) -> [RoutineObservation] {
        guard let since else { return observations }
        return observations.filter { $0.day >= since }
    }
}

/// A short stable stand-in for an identifier, so the memory of what was asked about holds no record ids.
enum EngagementToken {
    /// FNV-1a, 32 bits. The same on every launch, unlike `Hasher`.
    static func make(_ text: String) -> String {
        var h: UInt32 = 2_166_136_261
        for byte in text.utf8 { h = (h ^ UInt32(byte)) &* 16_777_619 }
        return String(h, radix: 16)
    }
}

/// Reads and writes both. Damaged data is dropped, never trusted: the worst case is one more check-in.
struct EngagementStore: @unchecked Sendable {
    static let historyKey = "smartCheckIns.history"
    static let routineKey = "smartCheckIns.routine"

    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var history: EngagementHistory {
        get { read(Self.historyKey) ?? EngagementHistory() }
        nonmutating set { write(newValue, Self.historyKey, isEmpty: newValue == EngagementHistory()) }
    }

    var routine: LearnedRoutine {
        get { read(Self.routineKey) ?? LearnedRoutine() }
        nonmutating set { write(newValue, Self.routineKey, isEmpty: newValue == LearnedRoutine()) }
    }

    /// Delete All Data and Reset Personalization.
    func removeAll() {
        defaults.removeObject(forKey: Self.historyKey)
        defaults.removeObject(forKey: Self.routineKey)
    }

    private func read<T: Decodable>(_ key: String) -> T? {
        guard let data = defaults.data(forKey: key) else { return nil }
        guard let value = try? JSONDecoder().decode(T.self, from: data) else {
            defaults.removeObject(forKey: key)
            return nil
        }
        return value
    }

    private func write<T: Encodable>(_ value: T, _ key: String, isEmpty: Bool) {
        guard !isEmpty, let data = try? JSONEncoder().encode(value) else { return defaults.removeObject(forKey: key) }
        defaults.set(data, forKey: key)
    }
}
