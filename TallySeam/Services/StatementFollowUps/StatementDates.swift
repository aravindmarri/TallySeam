import Foundation

// Statement follow-ups: when the next statement of an account may be ready. Worked out on this iPhone from the dates of the
// statements someone imported. TallySeam has no connection to any bank, so until a statement is here everything is
// "expected around", never "ready".

/// Where a date comes from. Shown with it, and only the first and the last kind count as facts.
enum StatementDateSource: String, Codable, Sendable {
    /// Printed on the statement.
    case extracted
    /// Worked out.
    case estimated
    /// Typed or confirmed by the person.
    case entered
}

struct StatementDate: Codable, Equatable, Sendable {
    var day: DayKey
    var source: StatementDateSource
}

/// What is remembered about one imported statement that its record has no place for: the day it was issued, when its file
/// was shared, and when its review was finished. The end of the period, the payment's due date and the import are four
/// other dates, and stay apart.
struct StatementTimes: Codable, Equatable, Sendable {
    var statementId: UUID
    var accountId: UUID
    var issued: StatementDate?
    var periodEndSource: StatementDateSource?
    /// When the file was shared with TallySeam, for one that came through the share sheet.
    var sharedAt: Date?
    var importedAt: Date
    var reviewedAt: Date?
    var reconciledAt: Date?
}

/// What someone chose for one account.
struct StatementSchedule: Codable, Equatable, Sendable {
    static let defaultDelay = 2
    static let delayChoices = [0, 1, 2, 3, 5, 7, 10]

    /// Reminders for this account are wanted. Never on by itself.
    var isOn = false
    /// They answered the question, so it isn't asked again.
    var isAnswered = false
    /// Days from the statement to the reminder; nil follows how long they usually take.
    var delay: Int?
    /// The next statement's day, as they chose it. Used once.
    var chosenDay: DayKey?
    /// They agreed to "about a month after the last one" before there was enough history to know better.
    var assumesMonthly = false
    var snoozedUntil: DayKey?
    /// The expected day of the statement they skipped.
    var skipped: DayKey?
}

struct StatementFollowUpState: Codable, Equatable, Sendable {
    var statements: [StatementTimes] = []
    var schedules: [UUID: StatementSchedule] = [:]
    /// Statement reminders were chosen in Getting Started, so each account only confirms its date.
    var isWanted = false
}

/// Kept in UserDefaults on this iPhone: dates, identifiers and switches, never an amount, a bank or a file. Not in backups, so
/// a restored backup starts learning afresh, and removed by Delete All Data. Damaged data is dropped, never trusted.
struct StatementFollowUpStore: @unchecked Sendable {
    static let key = "statementFollowUps.v1"
    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var state: StatementFollowUpState {
        get {
            guard let data = defaults.data(forKey: Self.key) else { return StatementFollowUpState() }
            guard let state = try? JSONDecoder().decode(StatementFollowUpState.self, from: data) else {
                defaults.removeObject(forKey: Self.key)
                return StatementFollowUpState()
            }
            return state
        }
        nonmutating set {
            guard newValue != StatementFollowUpState(), let data = try? JSONEncoder().encode(newValue) else { return removeAll() }
            defaults.set(data, forKey: Self.key)
        }
    }

    func removeAll() { defaults.removeObject(forKey: Self.key) }
}

// MARK: Prediction

/// One statement as the prediction sees it.
struct StatementHistoryItem: Equatable, Sendable {
    var id = UUID()
    /// Printed on the statement or corrected by the person; nil when only guessed.
    var issued: DayKey?
    var closed: DayKey?
    /// nil when TallySeam didn't see the import itself, as after restoring a backup.
    var imported: DayKey?
    var sharedOn: DayKey?

    /// The best day there is for it. The day it came here stands in when no date could be read.
    var day: DayKey? { issued ?? closed ?? imported }
}

struct StatementPrediction: Equatable, Sendable {
    enum Basis: Sendable { case issued, closed }
    enum Cycle: Equatable, Sendable {
        /// Around this day, every so many months. 31 means the last day of a shorter month.
        case months(Int, day: Int)
        case days(Int)
    }

    var next: DayKey
    var basis: Basis
    var cycle: Cycle
}

/// Works out the next statement day. Deterministic, and silent rather than wrong: without at least three statements that agree
/// it says nothing.
enum StatementPredictor {
    static let minimumStatements = 3
    /// Only the latest ones, so an old habit of a bank doesn't count for ever.
    static let maximumStatements = 6
    /// Banks move a date off a weekend or a holiday by this much.
    static let toleranceDays = 3
    static let longestDelay = 21
    static let minimumDelays = 2

    static func predict(_ history: [StatementHistoryItem]) -> StatementPrediction? {
        // One kind of date throughout: a closing date and the day of issue can be days apart.
        for basis in [StatementPrediction.Basis.issued, .closed] {
            let days = recentDays(history, basis)
            guard days.count >= minimumStatements, let cycle = cycle(of: days) else { continue }
            // Statements that only have the other date could be newer: then this one would predict the past.
            guard let last = days.last, history.compactMap(\.day).max().map({ last.days(to: $0) <= toleranceDays * 5 }) ?? false else { continue }
            return StatementPrediction(next: next(after: last, cycle), basis: basis, cycle: cycle)
        }
        return nil
    }

    private static func recentDays(_ history: [StatementHistoryItem], _ basis: StatementPrediction.Basis) -> [DayKey] {
        // The same statement saved twice from two files is one day.
        Array(Set(history.compactMap { basis == .issued ? $0.issued : $0.closed }).sorted().suffix(maximumStatements))
    }

    static func cycle(of days: [DayKey]) -> StatementPrediction.Cycle? {
        guard days.count >= minimumStatements else { return nil }
        let monthly = monthly(days, tolerance: toleranceDays)
        let fixed = interval(days)
        if let monthly, let fixed {
            // Every 28 days stays near one day of the month for a while. Whichever fits exactly wins.
            return monthly.misfit > fixed.spread && fixed.spread <= 1 && monthly.misfit > 2 ? .days(fixed.days) : monthly.cycle
        }
        if let monthly { return monthly.cycle }
        if let fixed { return .days(fixed.days) }
        // The bank moved the date: two statements that agree on the new one are enough when there is a longer history.
        if days.count > minimumStatements, let moved = Self.monthly(Array(days.suffix(2)), tolerance: 1) { return moved.cycle }
        return nil
    }

    private static func monthly(_ days: [DayKey], tolerance: Int) -> (cycle: StatementPrediction.Cycle, misfit: Int)? {
        var best: (day: Int, misfit: Int, months: [Int])?
        for anchor in 1...31 {
            let near = days.map { nearest($0, anchor) }
            guard near.allSatisfy({ abs($0.distance) <= tolerance }) else { continue }
            let misfit = near.reduce(0) { $0 + abs($1.distance) }
            if misfit < best?.misfit ?? .max { best = (anchor, misfit, near.map(\.month)) }
        }
        guard let best else { return nil }
        let steps = zip(best.months.dropFirst(), best.months).map { $0 - $1 }
        // Two in one month isn't a monthly statement.
        guard steps.allSatisfy({ $0 > 0 }) else { return nil }
        // A month that was never imported leaves a gap; quarterly statements have only gaps.
        let step = steps.reduce(0, gcd)
        guard (1...12).contains(step) else { return nil }
        return (.months(step, day: best.day), best.misfit)
    }

    /// The occurrence of `anchor` closest to `day`: its month (counted from year 0) and how many days away it is.
    private static func nearest(_ day: DayKey, _ anchor: Int) -> (month: Int, distance: Int) {
        (-1...1).map { offset in
            let month = day.addingMonths(offset)
            return (month: month.year * 12 + month.month, distance: Self.day(anchor, in: month).days(to: day))
        }.min { abs($0.distance) < abs($1.distance) } ?? (0, .max)
    }

    private static func interval(_ days: [DayKey]) -> (days: Int, spread: Int)? {
        let gaps = zip(days, days.dropFirst()).map { $0.days(to: $1) }.sorted()
        guard let low = gaps.first, let high = gaps.last, low >= 6, high - low <= toleranceDays, high <= 100 else { return nil }
        return (gaps[gaps.count / 2], high - low)
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }

    /// That day of the month, or the last one of a shorter month: 31 is 28 or 29 in February.
    static func day(_ day: Int, in month: DayKey) -> DayKey {
        for d in stride(from: day, through: 28, by: -1) { if let key = DayKey(year: month.year, month: month.month, day: d) { return key } }
        return DayKey(year: month.year, month: month.month, day: min(day, 28)) ?? month
    }

    static func next(after last: DayKey, _ cycle: StatementPrediction.Cycle) -> DayKey {
        switch cycle {
        case .days(let n): return last.adding(days: max(1, n))
        case .months(let step, let anchor):
            let current = nearest(last, anchor).month
            let index = current + step
            let month = DayKey(year: (index - 1) / 12, month: (index - 1) % 12 + 1, day: 1) ?? last
            return day(anchor, in: month)
        }
    }

    /// How many days someone usually takes to import a statement, from imports made as the statements came. Old ones that were
    /// imported together, duplicates and restored ones say nothing about that.
    static func usualDelay(_ history: [StatementHistoryItem]) -> Int? {
        let perDay = Dictionary(grouping: history.compactMap(\.imported), by: { $0 }).mapValues(\.count)
        var seen = Set<DayKey>()
        let delays = history.sorted { ($0.imported ?? $0.day ?? .first) < ($1.imported ?? $1.day ?? .first) }.compactMap { item -> Int? in
            guard let start = item.issued ?? item.closed, let imported = item.imported, perDay[imported] == 1, seen.insert(start).inserted else { return nil }
            // Sharing it was the moment they had it; opening it in TallySeam may have come later.
            let delay = start.days(to: min(item.sharedOn ?? imported, imported))
            return (0...longestDelay).contains(delay) ? delay : nil
        }.suffix(maximumStatements).sorted()
        return delays.count >= minimumDelays ? delays[(delays.count - 1) / 2] : nil
    }
}
