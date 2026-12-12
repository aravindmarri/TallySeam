import Foundation

// Flexible streaks (Momentum Phase 7). Pure and deterministic, like the rest of Momentum.
//
// Three different things are kept apart:
//   - reviewed calendar days: days the user closed with Daily Tally (catch-up reviews count, because
//     they improve coverage);
//   - review activity days: the days the user actually did reviews on (a catch-up session of twenty
//     days is one activity day, so catch-up never inflates "days of use");
//   - weekly consistency: the Tally Rings weekly goal.
//
// The current streak uses Tally Daily's own rules: only days whose review is current count, so a day
// that changed after its review is a gap until the user looks at it again, and today never breaks a
// streak while it is still open. Missing a day only ends the current streak: the longest streak,
// lifetime counts and achievements are never reduced by it. There are no streak freezes, repairs or
// paid recovery, and nothing here looks at amounts.

/// Why the current streak starts where it does.
enum TallyStreakGap: Equatable, Sendable {
    /// The day before the streak isn't reviewed. It can still be reviewed at any time.
    case notReviewed(DayKey)
    /// The day before the streak changed after its review. Looking at it again reconnects the streak.
    case needsAnotherLook(DayKey)
    /// The streak reaches back to the first day the user reviewed.
    case trackingStart
}

/// Days reviewed in one month (each day confirmed at least once counts, even if it changed later).
struct TallyMonthReviewCount: Equatable, Sendable, Identifiable {
    /// The first day of the month.
    var month: DayKey
    var reviewedDays: Int
    /// Days of the month from the tracking start through today. Never days before the user began.
    var trackedDays: Int
    var id: DayKey { month }
    var fraction: Double { trackedDays == 0 ? 0 : Double(min(reviewedDays, trackedDays)) / Double(trackedDays) }
}

struct TallyStreakInput: Sendable {
    var today: DayKey
    /// The first day with a review (Tally Daily); days before it never count against the user.
    var trackingStart: DayKey?
    var reviews: [AchievementReviewFact]
    /// Current Tally Daily states for today and for the run of confirmed days ending today or
    /// yesterday (`TallyStreakService.candidateRun`). Other days aren't needed.
    var states: [DayKey: DailyDayState]
    /// This month's states, from the tracking start (or the 1st) through today.
    var monthStates: [DayKey: DailyDayState]
    /// The Daily Review ring for this week (Tally Rings), for the weekly goal.
    var weekRing: TallyRingProgress?
    /// nil when weeks can't be recorded yet.
    var qualifyingWeeks: Int?
    /// nil when catch-up sessions can't be recorded yet.
    var comebacks: Int?
    var historyMonths = 12
}

struct TallyStreakSummary: Equatable, Sendable {
    var currentStreak: Int
    var currentStreakStart: DayKey?
    var currentStreakEnd: DayKey?
    /// Today isn't reviewed yet; the streak counts up to yesterday and reviewing today adds to it.
    var todayStillOpen: Bool
    var gap: TallyStreakGap?
    var longestStreak: Int
    var longestStreakEnd: DayKey?
    /// Calendar days confirmed at least once.
    var lifetimeReviewedDays: Int
    /// Days on which reviews were done (first and latest confirmations), never more than reviewed days' worth of use.
    var reviewActivityDays: Int
    var firstReviewedDay: DayKey?
    /// This month, by Tally Daily's current states.
    var monthCoverage: DailyReviewCoverage
    var weekReviewed: Int?
    var weekEligible: Int?
    var weekGoal: TallyRingGoal?
    var qualifyingWeeks: Int?
    var comebacks: Int?
    /// Oldest first; only months since the user began.
    var monthHistory: [TallyMonthReviewCount]

    var hasHistory: Bool { lifetimeReviewedDays > 0 }

    var currentStreakText: String {
        currentStreak == 0 ? "No current streak" : "\(currentStreak)-day streak"
    }

    /// One calm sentence about the current streak. Never framed as a loss.
    var streakMessage: String {
        guard hasHistory else { return "Review a day to start." }
        if currentStreak == 0 {
            if case .needsAnotherLook = gap { return "A recent day changed after its review. Have another look to pick your streak up again." }
            return todayStillOpen ? "Review today to start a new streak. Everything you've done before still counts." : "Start a new streak whenever suits you."
        }
        if todayStillOpen { return "Today is still open. Reviewing it adds to your streak." }
        return "Today is reviewed."
    }
}

enum TallyStreakService {
    /// Days confirmed at least once.
    static func confirmedDays(_ reviews: [AchievementReviewFact]) -> Set<DayKey> {
        Set(reviews.filter(\.wasConfirmed).map(\.day))
    }

    /// The day a current streak runs up to: today once it is reviewed, otherwise yesterday.
    static func streakEnd(today: DayKey, todayState: DailyDayState?) -> DayKey {
        todayState?.isReviewed == true ? today : today.adding(days: -1)
    }

    /// The run of confirmed days ending on `end`, oldest first: the most the current streak can be.
    /// The loader reads Tally Daily states for these days only, in bounded batches.
    static func candidateRun(confirmed: Set<DayKey>, end: DayKey, limit: Int = 4_000) -> (start: DayKey, length: Int)? {
        guard confirmed.contains(end) else { return nil }
        var start = end
        var length = 1
        while length < limit, confirmed.contains(start.adding(days: -1)) {
            start = start.adding(days: -1)
            length += 1
        }
        return (start, length)
    }

    /// The longest run of confirmed days ever, and the day it ended.
    static func longestRun(confirmed: Set<DayKey>) -> (length: Int, end: DayKey?) {
        let days = confirmed.sorted()
        var best = 0, bestEnd: DayKey?
        var run = 0
        var previous: DayKey?
        for d in days {
            run = (previous.map { $0.adding(days: 1) == d } ?? false) ? run + 1 : 1
            if run > best { best = run; bestEnd = d }
            previous = d
        }
        return (best, bestEnd)
    }

    static func summary(_ input: TallyStreakInput) -> TallyStreakSummary {
        let confirmed = confirmedDays(input.reviews)
        let today = input.today
        let todayState = input.states[today]
        let end = streakEnd(today: today, todayState: todayState)
        func state(_ d: DayKey) -> DailyDayState { input.states[d] ?? .notReviewed }

        var current = 0
        var day = end
        while state(day).isReviewed, current < 100_000 {
            current += 1
            day = day.adding(days: -1)
        }
        let start: DayKey? = current > 0 ? day.adding(days: 1) : nil
        let gap: TallyStreakGap?
        if !confirmed.isEmpty {
            if case .needsAnotherReview = state(day) { gap = .needsAnotherLook(day) }
            else if let first = input.trackingStart, day < first { gap = .trackingStart }
            else { gap = .notReviewed(day) }
        } else {
            gap = nil
        }

        let longest = longestRun(confirmed: confirmed)
        var activity = Set<DayKey>()
        for r in input.reviews where r.wasConfirmed {
            if let d = r.firstConfirmedOn { activity.insert(d) }
            if let d = r.lastConfirmedOn { activity.insert(d) }
        }

        let tracked = input.monthStates.filter { d, _ in d <= today && d >= today.firstOfMonth && (input.trackingStart.map { d >= $0 } ?? false) }
        let coverage = DailyReviewCoverage(states: tracked.keys.sorted().compactMap { tracked[$0] })

        var weekReviewed: Int?, weekEligible: Int?, weekGoal: TallyRingGoal?
        if let ring = input.weekRing, ring.availability.isMeasured {
            weekReviewed = ring.completed
            weekEligible = ring.total
            weekGoal = ring.goal
        }

        return TallyStreakSummary(
            currentStreak: current, currentStreakStart: start, currentStreakEnd: current > 0 ? end : nil,
            todayStillOpen: !(todayState?.isReviewed ?? false), gap: gap,
            longestStreak: max(longest.length, current), longestStreakEnd: longest.length >= current ? longest.end : end,
            lifetimeReviewedDays: confirmed.count, reviewActivityDays: activity.count, firstReviewedDay: confirmed.min(),
            monthCoverage: coverage, weekReviewed: weekReviewed, weekEligible: weekEligible, weekGoal: weekGoal,
            qualifyingWeeks: input.qualifyingWeeks, comebacks: input.comebacks,
            monthHistory: monthHistory(confirmed: confirmed, trackingStart: input.trackingStart, today: today, months: input.historyMonths))
    }

    /// Days reviewed per month for the last `months` months (oldest first), from review history.
    static func monthHistory(confirmed: Set<DayKey>, trackingStart: DayKey?, today: DayKey, months: Int) -> [TallyMonthReviewCount] {
        guard let start = trackingStart.map({ min($0, today) }) else { return [] }
        let count = min(max(months, 1), 120)
        var byMonth: [DayKey: Int] = [:]
        for d in confirmed where d >= start && d <= today { byMonth[d.firstOfMonth, default: 0] += 1 }
        return (0..<count).reversed().compactMap { back -> TallyMonthReviewCount? in
            let first = today.firstOfMonth.addingMonths(-back)
            let last = first.addingMonths(1).adding(days: -1)
            let from = max(first, start), through = min(last, today)
            guard from <= through else { return nil }
            return TallyMonthReviewCount(month: first, reviewedDays: byMonth[first] ?? 0, trackedDays: from.days(to: through) + 1)
        }
    }
}
