import Foundation
import XCTest
@testable import TallySeam

/// Smart Timing: which times count, when there is enough to suggest one, and how it follows a changing routine. Synthetic
/// times and an injected calendar only; nothing here waits for a real day.
final class AdaptiveReminderTests: XCTestCase {
    private let chicago = AdaptiveReminderTests.calendar("America/Chicago")
    private let tokyo = AdaptiveReminderTests.calendar("Asia/Tokyo")

    private static func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026, in calendar: Calendar? = nil) -> Date {
        let c = calendar ?? chicago
        return c.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func key(_ month: Int, _ day: Int, year: Int = 2026) -> DayKey { DayKey(year: year, month: month, day: day)! }

    private func opened(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> RoutineObservation {
        RoutineObservation(at(month, day, hour, minute), kind: .opened, calendar: chicago)
    }

    private func times(_ observations: [RoutineObservation], today: DayKey, quiet: QuietHours = QuietHours()) -> ReminderTimes? {
        AdaptiveReminderPlanner.times(for: AdaptiveReminderPlanner.profile(observations, today: today), quietHours: quiet)
    }

    /// Monday, December 14 to Friday, December 18, 2026.
    private var noonWeek: [RoutineObservation] {
        [opened(12, 14, 12, 5), opened(12, 15, 11, 58), opened(12, 16, 12, 12), opened(12, 17, 12, 3), opened(12, 18, 12, 8)]
    }

    // MARK: Enough, and consistent

    func testFiveNoonVisitsPointToNoon() {
        XCTAssertEqual(times(noonWeek, today: key(12, 18)), ReminderTimes(weekday: 12 * 60, weekend: nil))
    }

    func testFourDaysAreNotEnough() {
        XCTAssertNil(times(Array(noonWeek.prefix(4)), today: key(12, 18)))
    }

    func testManyVisitsOnOneDayAreStillOneDay() {
        let busy = (0..<12).map { opened(12, 18, 12, $0 * 5) }
        XCTAssertNil(times(busy + Array(noonWeek.prefix(3)), today: key(12, 18)), "four different days, however often one of them was used")
    }

    func testIrregularUseSuggestsNothing() {
        let scattered = [opened(12, 14, 7), opened(12, 15, 21), opened(12, 16, 13), opened(12, 17, 17), opened(12, 18, 10), opened(12, 19, 23), opened(12, 20, 15)]
        XCTAssertNil(times(scattered, today: key(12, 20)))
        XCTAssertNil(times([], today: key(12, 20)))
    }

    /// Enough days at noon, but more of them somewhere else: that isn't a routine.
    func testFiveDaysThatMostOthersDisagreeWithSuggestNothing() {
        let noon = (7...11).map { opened(12, $0, 12) }
        let since = [opened(12, 14, 7), opened(12, 15, 20), opened(12, 16, 17), opened(12, 17, 9), opened(12, 18, 21), opened(12, 19, 15), opened(12, 20, 18)]
        XCTAssertEqual(times(noon, today: key(12, 20)), ReminderTimes(weekday: 720))
        XCTAssertNil(times(noon + since, today: key(12, 20)))
    }

    func testSeveralVisitsInADayShareItsVote() {
        // Noon every day, and a different second time on each: noon still has the most to show for it.
        let second = [opened(12, 14, 7), opened(12, 15, 21), opened(12, 16, 16), opened(12, 17, 18), opened(12, 18, 9)]
        let estimate = AdaptiveReminderPlanner.estimate(noonWeek + second, today: key(12, 18), config: AdaptiveReminderConfig(minimumAgreement: 0.45))
        XCTAssertEqual(estimate?.minute, 12 * 60)
        XCTAssertEqual(estimate?.agreement ?? 0, 0.5, accuracy: 0.001, "two times a day share each day's one vote")
    }

    func testTheSameQuarterHourTwiceIsOneVisit() {
        XCTAssertEqual(times(noonWeek + noonWeek, today: key(12, 18)), times(noonWeek, today: key(12, 18)))
    }

    func testReviewingSaysMoreThanOpening() {
        // Every day opened in the morning and reviewed in the evening.
        let days = (14...18).flatMap { [opened(12, $0, 8), RoutineObservation(at(12, $0, 20), kind: .reviewed, calendar: chicago)] }
        XCTAssertEqual(times(days, today: key(12, 18))?.weekday, 20 * 60)
    }

    func testOneUnusualDayChangesNothing() {
        let odd = noonWeek + [opened(12, 21, 12), opened(12, 22, 6)]
        XCTAssertEqual(times(odd, today: key(12, 22))?.weekday, 12 * 60)
    }

    func testOnlyTheLastFourWeeksCount() {
        XCTAssertNil(times(noonWeek, today: key(1, 13, year: 2027)), "the first of the five days is 30 days ago, so only two still count")
        XCTAssertNotNil(times(noonWeek, today: key(1, 10, year: 2027)))
    }

    func testObservationsFromTheFutureAreIgnored() {
        XCTAssertNil(times(noonWeek, today: key(12, 10)), "a clock that was set wrong")
    }

    // MARK: Weekdays and weekends

    private var twoWeeksWithLateWeekends: [RoutineObservation] {
        (1...20).map { day in
            let weekday = key(12, day).weekday
            return opened(12, day, weekday == 1 || weekday == 7 ? 17 : 12)
        }
    }

    func testWeekendsGetTheirOwnTimeOnlyWithEnoughOfThem() {
        XCTAssertEqual(times(twoWeeksWithLateWeekends, today: key(12, 20)), ReminderTimes(weekday: 12 * 60, weekend: 17 * 60), "six weekend days")
        let oneWeekend = noonWeek + [opened(12, 19, 17), opened(12, 20, 17)]
        XCTAssertEqual(times(oneWeekend, today: key(12, 20)), ReminderTimes(weekday: 12 * 60, weekend: nil), "two weekend days say too little")
    }

    func testAWeekendTimeCloseToTheWeekdayOneIsTheSameTime() {
        let days = (1...20).map { opened(12, $0, 12, [1, 7].contains(key(12, $0).weekday) ? 30 : 0) }
        XCTAssertEqual(times(days, today: key(12, 20)), ReminderTimes(weekday: 12 * 60, weekend: nil))
    }

    func testTheReminderUsesTheTimeOfItsDay() {
        let t = ReminderTimes(weekday: 720, weekend: 1020)
        XCTAssertEqual(t.minute(on: key(12, 18)), 720, "Friday")
        XCTAssertEqual(t.minute(on: key(12, 19)), 1020, "Saturday")
        XCTAssertEqual(t.minute(on: key(12, 20)), 1020, "Sunday")
        XCTAssertEqual(ReminderTimes(weekday: 720).minute(on: key(12, 20)), 720)
    }

    // MARK: Midnight

    func testTimesAroundMidnightBelongTogether() {
        let late = [opened(12, 14, 23, 50), opened(12, 16, 0, 10), opened(12, 16, 23, 40), opened(12, 18, 0, 20), opened(12, 18, 23, 55)]
        XCTAssertEqual(late.map(\.day), [14, 15, 16, 17, 18].map { key(12, $0) }, "after midnight it is still that evening")
        let estimate = AdaptiveReminderPlanner.estimate(late, today: key(12, 18))
        XCTAssertEqual(estimate.map { RoutineClock.distance($0.minute, 0) }, 0, "not noon, the average of 11:50 PM and 12:10 AM")
        XCTAssertEqual(times(late, today: key(12, 18), quiet: QuietHours(isEnabled: false))?.weekday, 23 * 60 + 45, "before the day is over")
        XCTAssertEqual(times(late, today: key(12, 18))?.weekday, 21 * 60 + 45, "and before quiet hours begin")
    }

    func testClockDistanceGoesTheShortWayRound() {
        XCTAssertEqual(RoutineClock.distance(23 * 60 + 45, 15), 30)
        XCTAssertEqual(RoutineClock.offset(from: 15, to: 23 * 60 + 45), -30)
        XCTAssertEqual(RoutineClock.bucket(minute: 23 * 60 + 58), 0)
        XCTAssertEqual(RoutineClock.bucket(minute: 12 * 60 + 7), 12 * 60)
        XCTAssertEqual(RoutineClock.bucket(minute: 12 * 60 + 8), 12 * 60 + 15)
        XCTAssertEqual(RoutineClock.adding(60, to: 23 * 60 + 30), 30)
    }

    // MARK: Clock changes and travel

    func testNoonStaysNoonWhenClocksChange() {
        // Clocks go forward on Sunday, March 8, 2026 in Chicago.
        let across = [5, 6, 9, 10, 11].map { opened(3, $0, 12) }
        XCTAssertEqual(times(across, today: key(3, 11))?.weekday, 12 * 60)
        XCTAssertEqual(opened(3, 8, 3, 30).minute, 3 * 60 + 30)
        // Clocks go back on Sunday, November 1: 1:30 AM happens twice and is one time of day.
        let first = at(11, 1, 0).addingTimeInterval(90 * 60), second = first.addingTimeInterval(3_600)
        XCTAssertEqual(RoutineObservation(first, kind: .opened, calendar: chicago), RoutineObservation(second, kind: .opened, calendar: chicago))
    }

    func testTravelKeepsTheLocalTimeOfDay() {
        // Three days at noon in Chicago, then three at noon in Tokyo: noon, wherever that is.
        let home = [14, 15, 16].map { opened(12, $0, 12) }
        let away = [18, 21, 22].map { RoutineObservation(at(12, $0, 12, in: tokyo), kind: .opened, calendar: tokyo) }
        XCTAssertEqual(times(home + away, today: key(12, 22))?.weekday, 12 * 60)
        let fire = DailyReminderPlanner.fireDate(day: key(12, 23), minuteOfDay: 12 * 60, calendar: tokyo)
        XCTAssertEqual(fire, at(12, 23, 12, in: tokyo), "and the reminder follows the clock on the wall")
    }

    // MARK: Following a change

    func testARecentRoutineWinsOverAnOlderOne() {
        let before = (1...10).map { opened(12, $0, 12) }
        let after = (11...24).map { opened(12, $0, 19) }
        XCTAssertEqual(times(before + after, today: key(12, 24))?.weekday, 19 * 60)
        XCTAssertNotEqual(times(before + Array(after.prefix(2)), today: key(12, 12))?.weekday, 19 * 60, "two days aren't a new routine")
    }

    func testASmartTimeMovesInSmallStepsWithDaysBetween() {
        var state = SmartTimeState(times: ReminderTimes(weekday: 12 * 60), movedOn: key(12, 1))
        let evening = ReminderTimes(weekday: 15 * 60)
        XCTAssertEqual(state.adapted(to: evening, today: key(12, 2)), state, "too soon")
        state = state.adapted(to: evening, today: key(12, 4))
        XCTAssertEqual(state.times.weekday, 13 * 60)
        XCTAssertEqual(state.adapted(to: evening, today: key(12, 4)), state, "once, however often it is worked out that day")
        state = state.adapted(to: evening, today: key(12, 7)).adapted(to: evening, today: key(12, 10))
        XCTAssertEqual(state.times.weekday, 15 * 60)
        XCTAssertEqual(state.adapted(to: evening, today: key(12, 20)), state, "and there it stays")
    }

    func testASmartTimeStaysWhenNothingIsClearOrTheChangeIsSmall() {
        let state = SmartTimeState(times: ReminderTimes(weekday: 12 * 60), movedOn: key(12, 1))
        XCTAssertEqual(state.adapted(to: nil, today: key(12, 20)), state)
        XCTAssertEqual(state.adapted(to: ReminderTimes(weekday: 12 * 60 + 15), today: key(12, 20)), state)
    }

    func testASmartTimeCrossesMidnightTheShortWay() {
        XCTAssertEqual(AdaptiveReminderPlanner.step(from: 23 * 60, toward: 30), 0)
        XCTAssertEqual(AdaptiveReminderPlanner.step(from: 30, toward: 23 * 60 + 30), 23 * 60 + 30)
    }

    /// Without quiet hours nothing else keeps it from asking about the day at 1 AM on the way.
    func testASmartTimeNeverStopsInTheSmallHours() {
        for (start, target) in [(23 * 60 + 30, 7 * 60), (5 * 60, 22 * 60 + 30), (22 * 60, 4 * 60 + 30)] {
            var state = SmartTimeState(times: ReminderTimes(weekday: start), movedOn: key(1, 1))
            for move in 1...12 {
                state = state.adapted(to: ReminderTimes(weekday: target), today: key(1, 1).adding(days: move * 3))
                XCTAssertFalse(RoutineClock.isNight(state.times.weekday), "\(start) to \(target), move \(move)")
            }
            XCTAssertEqual(state.times.weekday, target)
        }
    }

    func testWeekendTimesComeAndGoGradually() {
        var state = SmartTimeState(times: ReminderTimes(weekday: 720), movedOn: key(12, 1))
        state = state.adapted(to: ReminderTimes(weekday: 720, weekend: 1020), today: key(12, 5))
        XCTAssertEqual(state.times, ReminderTimes(weekday: 720, weekend: 780))
        state = state.adapted(to: ReminderTimes(weekday: 720), today: key(12, 9))
        XCTAssertEqual(state.times, ReminderTimes(weekday: 720), "back to one time for every day")
    }

    // MARK: Quiet hours

    func testQuietHoursAcrossMidnightAndWithinADay() {
        let night = QuietHours(start: 22 * 60, end: 7 * 60)
        XCTAssertTrue(night.contains(minute: 22 * 60))
        XCTAssertTrue(night.contains(minute: 3 * 60))
        XCTAssertFalse(night.contains(minute: 7 * 60))
        XCTAssertFalse(night.contains(minute: 21 * 60 + 59))
        let work = QuietHours(start: 9 * 60, end: 17 * 60)
        XCTAssertTrue(work.contains(minute: 12 * 60))
        XCTAssertFalse(work.contains(minute: 20 * 60))
        XCTAssertFalse(QuietHours(isEnabled: false).contains(minute: 23 * 60))
        XCTAssertFalse(QuietHours(start: 60, end: 60).contains(minute: 60), "the same start and end is no quiet time, not all day")
        XCTAssertEqual(work.nearestAllowed(10 * 60), 8 * 60 + 45)
        XCTAssertEqual(work.nearestAllowed(16 * 60), 17 * 60)
        XCTAssertEqual(work.nearestAllowed(18 * 60), 18 * 60)
        XCTAssertEqual(QuietHours(start: 20 * 60, end: 2 * 60).nearestAllowed(23 * 60 + 45), 19 * 60 + 45, "not at 2 AM, though that is nearer")
        XCTAssertEqual(QuietHours(start: 60, end: 7 * 60).nearestAllowed(90), 7 * 60)
    }

    // MARK: What is kept

    func testOnlyAFewQuarterHoursAreKept() throws {
        var routine = LearnedRoutine()
        for day in 0..<60 {
            for hour in [8, 9, 12, 15, 18, 21] {
                routine.add(RoutineObservation(day: key(10, 1).adding(days: day), minute: hour * 60, kind: .opened))
            }
        }
        XCTAssertLessThanOrEqual(routine.visits.count, 28 * LearnedRoutine.maximumPerDay)
        XCTAssertEqual(Set(routine.visits.map(\.day)).count, 28)
        routine.add(routine.visits[0])
        XCTAssertLessThanOrEqual(routine.visits.count, 28 * LearnedRoutine.maximumPerDay)

        let stored = String(decoding: try JSONEncoder().encode(LearnedRoutine(visits: noonWeek)), as: UTF8.self)
        XCTAssertTrue(stored.contains("\"m\":720"))
        XCTAssertFalse(stored.contains("725"), "12:05 PM is kept as noon, not as the minute it was")
        XCTAssertEqual(Set(stored.components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }), ["visits", "d", "m", "k", "opened"],
                       "a day, a quarter hour and a kind; nothing about money")
    }

    func testDamagedTimesAreRefused() {
        let bad = Data(#"{"visits":[{"d":"2026-12-14","m":99999,"k":"opened"}]}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(LearnedRoutine.self, from: bad))
    }

    func testNothingFromBeforeAResetCounts() {
        var routine = LearnedRoutine()
        routine.since = key(12, 17)
        XCTAssertEqual(routine.usable(noonWeek).map(\.day), [key(12, 17), key(12, 18)])
        XCTAssertNil(times(routine.usable(noonWeek), today: key(12, 18)))
    }
}
