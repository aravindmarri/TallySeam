import Foundation

// Smart Timing: which time of day suits someone for a daily check-in.
//
// Everything here is pure and deterministic, worked out on the iPhone from a few times of day: no exact times, no
// amounts, no merchants, no model. A time is only suggested when it is seen on enough different days and most days
// agree on it, and once someone has chosen Smart Timing it moves in small steps, never in one jump.

// MARK: Time of day

/// Local wall-clock time in quarter hours. Wall-clock time is what a routine follows, so noon stays noon after a flight or
/// a daylight-saving change.
enum RoutineClock {
    static let minutesPerDay = 24 * 60
    static let bucketMinutes = 15
    /// Until this hour the evening before is still going on: something done at 12:20 AM belongs to that evening.
    static let dayStartsAt = 4 * 60

    /// The nearest quarter hour, 0…1425. 11:58 PM is the bucket of midnight.
    static func bucket(minute: Int) -> Int {
        ((minute + bucketMinutes / 2) / bucketMinutes * bucketMinutes) % minutesPerDay
    }

    /// Minutes between two times of day the short way round the clock: 11:45 PM and 12:15 AM are 30 minutes apart.
    static func distance(_ a: Int, _ b: Int) -> Int { abs(offset(from: a, to: b)) }

    /// Signed minutes from `a` to `b` the short way round, -720…719.
    static func offset(from a: Int, to b: Int) -> Int {
        let d = ((b - a) % minutesPerDay + minutesPerDay) % minutesPerDay
        return d >= minutesPerDay / 2 ? d - minutesPerDay : d
    }

    /// Midnight to 4 AM, when a reminder about the day helps nobody.
    static func isNight(_ minute: Int) -> Bool { minute < dayStartsAt }

    static func adding(_ minutes: Int, to minute: Int) -> Int { ((minute + minutes) % minutesPerDay + minutesPerDay) % minutesPerDay }

    static func minute(of date: Date, calendar: Calendar) -> Int {
        let c = DailyDayCalendar.gregorian(in: calendar.timeZone).dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
}

/// One use of TallySeam at a time of day. The quarter hour and the day only.
struct RoutineObservation: Hashable, Sendable, Codable {
    enum Kind: String, Codable, Sendable, CaseIterable {
        /// TallySeam was opened and used for a little while.
        case opened
        /// Something was recorded.
        case recorded
        /// A day was reviewed.
        case reviewed

        /// How much it says about a good moment for a check-in.
        var weight: Double {
            switch self {
            case .opened: 1
            case .recorded: 1.5
            case .reviewed: 2.5
            }
        }
    }

    /// The day of the routine: until 4 AM, the evening before.
    var day: DayKey
    /// Minutes after midnight, in quarter hours.
    var minute: Int
    var kind: Kind

    init(day: DayKey, minute: Int, kind: Kind) {
        self.day = day; self.minute = RoutineClock.bucket(minute: minute); self.kind = kind
    }

    /// `date` seen in `calendar`'s time zone.
    init(_ date: Date, kind: Kind, calendar: Calendar) {
        let minute = RoutineClock.minute(of: date, calendar: calendar)
        let day = DayKey(date, calendar: calendar)
        self.init(day: minute < RoutineClock.dayStartsAt ? day.adding(days: -1) : day, minute: minute, kind: kind)
    }

    var isWeekend: Bool { day.weekday == 1 || day.weekday == 7 }

    // One short line each: "2026-12-21 720 opened".
    private enum CodingKeys: String, CodingKey { case day = "d", minute = "m", kind = "k" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let minute = try c.decode(Int.self, forKey: .minute)
        guard (0..<RoutineClock.minutesPerDay).contains(minute) else {
            throw DecodingError.dataCorruptedError(forKey: .minute, in: c, debugDescription: "Not a time of day")
        }
        self.init(day: try c.decode(DayKey.self, forKey: .day), minute: minute, kind: try c.decode(Kind.self, forKey: .kind))
    }
}

// MARK: The time that suits

struct AdaptiveReminderConfig: Equatable, Sendable {
    /// Only the last four weeks count.
    var windowDays = 28
    /// Different days needed near one time before it is suggested.
    var minimumDays = 5
    /// Times this close together are the same routine.
    var spreadMinutes = 60
    /// The part of the days that has to agree. Below it nothing is suggested.
    var minimumAgreement = 0.6
    /// A day this long ago counts half as much as today.
    var halfLifeDays = 10.0
    /// Weekends get their own time only when it is at least this far from the weekday one.
    var separateWeekendMinutes = 60
    /// A smart time that is this close to what suits stays where it is.
    var settledMinutes = 30
    /// The most a smart time moves at once, and the days between two moves.
    var stepMinutes = 60
    var daysBetweenSteps = 3
}

/// A time of day that enough days agree on.
struct RoutineEstimate: Equatable, Sendable {
    /// Minutes after midnight, in quarter hours.
    var minute: Int
    /// Different days near that time.
    var days: Int
    /// The recency-weighted part of all days that is near it, 0…1.
    var agreement: Double
}

struct RoutineProfile: Equatable, Sendable {
    /// The one time for every day, when most days agree.
    var everyDay: RoutineEstimate?
    var weekdays: RoutineEstimate?
    var weekends: RoutineEstimate?
}

/// The time or times a reminder would be sent at.
struct ReminderTimes: Equatable, Sendable, Codable {
    var weekday: Int
    /// nil when Saturday and Sunday follow the same time.
    var weekend: Int?

    func minute(on day: DayKey) -> Int { day.weekday == 1 || day.weekday == 7 ? weekend ?? weekday : weekday }
}

enum AdaptiveReminderPlanner {
    static func profile(_ observations: [RoutineObservation], today: DayKey, config: AdaptiveReminderConfig = AdaptiveReminderConfig()) -> RoutineProfile {
        let first = today.adding(days: -(config.windowDays - 1))
        // After midnight the routine's day is still the one before, so nothing is ever later than today.
        let recent = observations.filter { $0.day >= first && $0.day <= today }
        return RoutineProfile(everyDay: estimate(recent, today: today, config: config),
                              weekdays: estimate(recent.filter { !$0.isWeekend }, today: today, config: config),
                              weekends: estimate(recent.filter(\.isWeekend), today: today, config: config))
    }

    /// The time most days gather around, or nil when there are too few days or they don't agree.
    ///
    /// Each day has one vote, shared by its different times, so a day with many visits counts no more than a day with one.
    /// The hour with the most votes on either side of it wins, and the answer is the weighted middle of the times near it:
    /// a single unusual day lands outside that hour and changes nothing.
    static func estimate(_ observations: [RoutineObservation], today: DayKey, config: AdaptiveReminderConfig = AdaptiveReminderConfig()) -> RoutineEstimate? {
        let byDay = Dictionary(grouping: observations, by: \.day)
        guard byDay.count >= config.minimumDays else { return nil }
        var votes: [(day: DayKey, minute: Int, weight: Double)] = []
        var total = 0.0
        for day in byDay.keys.sorted() {
            // The same quarter hour twice is one visit; the most telling thing done in it counts.
            var strongest: [Int: Double] = [:]
            for o in byDay[day] ?? [] { strongest[o.minute] = max(strongest[o.minute] ?? 0, o.kind.weight) }
            let sum = strongest.values.reduce(0, +)
            let recency = pow(0.5, Double(max(0, day.days(to: today))) / config.halfLifeDays)
            for minute in strongest.keys.sorted() { votes.append((day, minute, recency * (strongest[minute] ?? 0) / sum)) }
            total += recency
        }
        guard total > 0 else { return nil }

        func near(_ minute: Int) -> [(day: DayKey, minute: Int, weight: Double)] {
            votes.filter { RoutineClock.distance($0.minute, minute) <= config.spreadMinutes }
        }
        var best: (minute: Int, weight: Double, spread: Double)?
        for candidate in Set(votes.map(\.minute)).sorted() {
            let group = near(candidate)
            let weight = group.map(\.weight).reduce(0, +)
            let spread = group.map { $0.weight * Double(RoutineClock.distance($0.minute, candidate)) }.reduce(0, +)
            // The heaviest; then the one its neighbours are closest to; then the earliest.
            if let b = best, weight < b.weight - 1e-9 || (abs(weight - b.weight) <= 1e-9 && spread >= b.spread - 1e-9) { continue }
            best = (candidate, weight, spread)
        }
        guard let best else { return nil }
        let group = near(best.minute)
        let days = Set(group.map(\.day)).count
        let agreement = min(1, best.weight / total)
        guard days >= config.minimumDays, agreement >= config.minimumAgreement else { return nil }

        // The weighted middle, measured as offsets from the winner so midnight is nothing special.
        let ordered = group.map { (offset: RoutineClock.offset(from: best.minute, to: $0.minute), weight: $0.weight) }.sorted { $0.offset < $1.offset }
        var running = 0.0
        var middle = 0
        for item in ordered {
            running += item.weight
            middle = item.offset
            if running >= best.weight / 2 { break }
        }
        return RoutineEstimate(minute: RoutineClock.bucket(minute: RoutineClock.adding(middle, to: best.minute)), days: days, agreement: agreement)
    }

    /// The reminder time or times that suit, or nil while it isn't clear. Kept out of quiet hours and of the small hours,
    /// where a reminder about the day would come after the day is over.
    static func times(for profile: RoutineProfile, quietHours: QuietHours, config: AdaptiveReminderConfig = AdaptiveReminderConfig()) -> ReminderTimes? {
        func usable(_ e: RoutineEstimate) -> Int {
            let minute = RoutineClock.isNight(e.minute) ? RoutineClock.minutesPerDay - RoutineClock.bucketMinutes : e.minute
            return quietHours.nearestAllowed(minute)
        }
        guard let main = profile.weekdays ?? profile.everyDay else { return nil }
        let weekday = usable(main)
        guard let weekend = profile.weekends.map(usable), RoutineClock.distance(weekday, weekend) >= config.separateWeekendMinutes else {
            return ReminderTimes(weekday: weekday, weekend: nil)
        }
        return ReminderTimes(weekday: weekday, weekend: weekend)
    }

    /// The next smart time on the way from `current` to what suits now. Close enough stays put, and a move is one small
    /// step, so a changed routine is followed over days, not after one of them. The small hours are stepped over: between
    /// a late evening and an early morning there is no time that suits.
    static func step(from current: Int, toward target: Int, config: AdaptiveReminderConfig = AdaptiveReminderConfig()) -> Int {
        let offset = RoutineClock.offset(from: current, to: target)
        guard abs(offset) >= config.settledMinutes else { return current }
        let next = RoutineClock.adding(max(-config.stepMinutes, min(config.stepMinutes, offset)), to: current)
        return RoutineClock.isNight(next) && !RoutineClock.isNight(target) ? target : next
    }
}

/// The smart time in use and when it last moved. Kept so the time doesn't depend on when the plan is made.
struct SmartTimeState: Equatable, Sendable, Codable {
    var times: ReminderTimes
    var movedOn: DayKey

    /// Moves toward what suits when it's time to; otherwise unchanged.
    func adapted(to target: ReminderTimes?, today: DayKey, config: AdaptiveReminderConfig = AdaptiveReminderConfig()) -> SmartTimeState {
        guard let target, movedOn.days(to: today) >= config.daysBetweenSteps else { return self }
        var next = times
        next.weekday = AdaptiveReminderPlanner.step(from: times.weekday, toward: target.weekday, config: config)
        if let weekend = target.weekend {
            next.weekend = AdaptiveReminderPlanner.step(from: times.weekend ?? times.weekday, toward: weekend, config: config)
        } else if let weekend = times.weekend {
            // Weekends no longer differ: they come back to the weekday time the same gradual way.
            let back = AdaptiveReminderPlanner.step(from: weekend, toward: next.weekday, config: config)
            next.weekend = RoutineClock.distance(back, next.weekday) < config.settledMinutes ? nil : back
        }
        return next == times ? self : SmartTimeState(times: next, movedOn: today)
    }
}
