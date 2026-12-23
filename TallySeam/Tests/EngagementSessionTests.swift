import Foundation
import XCTest
@testable import TallySeam

/// When a check-in may appear at all, what counts as using TallySeam by choice, and which times of day are learned from.
final class EngagementSessionTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private let start = Date(timeIntervalSince1970: 1_797_451_200)
    private func after(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private func opened() -> EngagementSession {
        var s = EngagementSession()
        s.opened(now: start)
        s.becameUsable(now: start)
        return s
    }

    // MARK: One look at the start

    func testNothingAppearsBeforeUnlocking() {
        var s = EngagementSession()
        s.opened(now: start)
        XCTAssertFalse(s.mayLook(now: after(2)), "locked")
        s.becameUsable(now: after(30))
        XCTAssertTrue(s.mayLook(now: after(32)), "the time counts from unlocking")
    }

    func testOnlyAtTheStartAndOnlyOnce() {
        var s = opened()
        XCTAssertTrue(s.mayLook(now: after(2)))
        XCTAssertFalse(s.mayLook(now: after(21)), "settled into something by now")
        XCTAssertFalse(s.mayLook(now: after(-5)), "the clock was set back")
        s.looked()
        XCTAssertFalse(s.mayLook(now: after(3)))
    }

    func testStartingSomethingKeepsItQuiet() {
        var s = opened()
        s.startedSomething()
        XCTAssertFalse(s.mayLook(now: after(2)))
    }

    func testSwitchingAppsIsTheSameSession() {
        var s = opened()
        s.looked()
        s.left(now: after(60))
        XCTAssertFalse(s.mayLook(now: after(61)))
        s.opened(now: after(300))
        s.becameUsable(now: after(301))
        XCTAssertFalse(s.mayLook(now: after(302)), "back within ten minutes")
        s.left(now: after(400))
        s.opened(now: after(400 + EngagementSession.gap))
        s.becameUsable(now: after(400 + EngagementSession.gap))
        XCTAssertTrue(s.mayLook(now: after(402 + EngagementSession.gap)), "away long enough")
    }

    func testBecomingActiveAgainWithoutLeavingChangesNothing() {
        var s = opened()
        s.startedSomething()
        s.opened(now: after(5_000))
        XCTAssertTrue(s.isQuiet, "a call or Control Center isn't a new session")
    }

    func testAClockSetBackStartsANewSession() {
        var s = opened()
        s.looked()
        s.left(now: after(100))
        s.opened(now: after(-10_000))
        s.becameUsable(now: after(-10_000))
        XCTAssertTrue(s.mayLook(now: after(-9_999)))
    }

    // MARK: A visit worth learning from

    func testAVisitIsNotedOnceAfterTwentySeconds() {
        var s = opened()
        XCTAssertFalse(s.noteVisit(now: after(19)), "a glance or an accident")
        XCTAssertTrue(s.noteVisit(now: after(20)))
        XCTAssertFalse(s.noteVisit(now: after(200)))
        s.left(now: after(210))
        s.opened(now: after(220))
        s.becameUsable(now: after(220))
        XCTAssertFalse(s.noteVisit(now: after(300)), "still the same session")
    }

    func testAnUnlockThatNeverSucceedsIsNoVisit() {
        var s = EngagementSession()
        s.opened(now: start)
        XCTAssertFalse(s.noteVisit(now: after(120)))
        s.left(now: after(130))
        XCTAssertFalse(s.noteVisit(now: after(140)))
    }

    func testALaunchFromAReminderIsNoVisitAndBringsNoCheckIn() {
        var s = opened()
        s.openedOnRequest()
        XCTAssertFalse(s.mayLook(now: after(2)))
        XCTAssertFalse(s.noteVisit(now: after(60)))
    }

    // MARK: Evidence

    private func at(_ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0, zone: String = "America/Chicago") -> Date {
        var c = calendar
        c.timeZone = TimeZone(identifier: zone)!
        return c.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    private func key(_ month: Int, _ day: Int) -> DayKey { DayKey(year: 2026, month: month, day: day)! }

    private func review(_ month: Int, _ day: Int, at date: Date, zone: String = "America/Chicago") -> DailyReviewRecord {
        DailyReviewRecord(id: UUID(), dayKey: key(month, day), status: .reviewed, declaration: nil, timeZoneIdentifier: zone, firstReviewedAt: date, reviewedAt: date,
                          updatedAt: date, revision: 1, activityFingerprint: "x", reviewedRecordCount: 1)
    }

    private func observations(reviews: [DailyReviewRecord] = [], recordedAt: [Date] = [], routine: LearnedRoutine = LearnedRoutine(),
                              reminded: Set<DayKey> = [], learns: Bool = false) -> [RoutineObservation] {
        RoutineEvidence.observations(reviews: reviews, recordedAt: recordedAt, routine: routine, remindedDays: reminded, learns: learns, calendar: calendar)
    }

    func testVisitsCountOnlyWhileLearning() {
        let visit = RoutineObservation(day: key(12, 15), minute: 720, kind: .opened)
        let routine = LearnedRoutine(visits: [visit])
        XCTAssertEqual(observations(routine: routine), [])
        XCTAssertEqual(observations(routine: routine, learns: true), [visit])
    }

    func testReviewsAndRecordsAreUsedWithTheTimeTheyWereMade() {
        let found = observations(reviews: [review(12, 14, at: at(12, 14, 20, 32))], recordedAt: [at(12, 15, 12, 4), at(12, 15, 12, 5)])
        XCTAssertEqual(found, [RoutineObservation(day: key(12, 14), minute: 20 * 60 + 30, kind: .reviewed),
                               RoutineObservation(day: key(12, 15), minute: 720, kind: .recorded)])
    }

    func testAReviewKeepsTheWallClockOfWhereItWasDone() {
        let found = observations(reviews: [review(12, 14, at: at(12, 14, 12, 0, zone: "Asia/Tokyo"), zone: "Asia/Tokyo")])
        XCTAssertEqual(found.map(\.minute), [720], "noon in Tokyo is noon")
    }

    func testDaysWithATappedReminderAndDaysBeforeAResetAreLeftOut() {
        let times = [at(12, 13, 12), at(12, 14, 12), at(12, 15, 12)]
        XCTAssertEqual(observations(recordedAt: times, reminded: [key(12, 14)]).map(\.day), [key(12, 13), key(12, 15)])
        XCTAssertEqual(observations(recordedAt: times, routine: LearnedRoutine(since: key(12, 14))).map(\.day), [key(12, 14), key(12, 15)])
    }
}
