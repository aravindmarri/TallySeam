import Foundation
import XCTest
@testable import TallySeam

/// Smart Check-Ins' reminder notifications: the same planner, identifiers and limits as the Daily Tally reminder, and the
/// choices an existing reminder keeps.
final class EngagementReminderPlanTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 9, _ minute: Int = 0, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func key(_ month: Int, _ day: Int, year: Int = 2026) -> DayKey { DayKey(year: year, month: month, day: day)! }

    private func settings(_ timing: ReminderTiming = .fixed, minute: Int = 1230, _ change: (inout EngagementSettings) -> Void = { _ in }) -> EngagementSettings {
        var s = EngagementSettings()
        s.daily = DailyReminderSettings(isEnabled: timing != .off, minuteOfDay: minute)
        s.usesSmartTiming = timing == .smart
        s.frequency = .daily
        change(&s)
        return s
    }

    private func plan(_ s: EngagementSettings, history: EngagementHistory = EngagementHistory(), smart: ReminderTimes? = nil,
                      highlights: ReminderHighlights = ReminderHighlights(), reviewed: Set<DayKey> = [], now: Date? = nil) -> [PlannedReminder] {
        DailyReminderPlanner.plan(s, history: history, smartTimes: smart, highlights: highlights, reviewedDays: reviewed, now: now ?? at(12, 16), calendar: calendar)
    }

    private func clock(_ r: PlannedReminder) -> DateComponents { calendar.dateComponents([.hour, .minute], from: r.fireDate) }

    private func defaults() -> UserDefaults { UserDefaults(suiteName: "EngagementReminderPlanTests-\(UUID().uuidString)")! }

    // MARK: An existing reminder

    func testAnExistingReminderIsPlannedExactlyAsBefore() {
        let old = DailyReminderSettings(isEnabled: true, minuteOfDay: 7 * 60 + 40, weekdays: [2, 4, 6], pausedThrough: key(12, 17))
        let store = defaults()
        old.save(store)
        let loaded = EngagementSettings.load(store)
        XCTAssertEqual(loaded.daily, old)
        XCTAssertEqual(loaded.timing, .fixed)
        XCTAssertEqual(loaded.frequency, .selectedDays)
        XCTAssertFalse(loaded.learnsRoutine, "learning is always asked for")
        XCTAssertEqual(plan(loaded), DailyReminderPlanner.plan(settings: old, reviewedDays: [], now: at(12, 16), calendar: calendar))
        XCTAssertEqual(plan(loaded).map(\.id), ["daily-tally.2026-12-18", "daily-tally.2026-12-21"])
    }

    func testDefaultsForSomeoneNew() {
        let s = EngagementSettings.load(defaults())
        XCTAssertEqual(s, EngagementSettings())
        XCTAssertEqual(s.timing, .off)
        XCTAssertEqual(s.frequency, .adaptive)
        XCTAssertTrue(plan(s).isEmpty)
        XCTAssertTrue(CheckInTopic.allCases.allSatisfy(s.isOn))
    }

    func testChoicesAreKeptAndReset() {
        let store = defaults()
        var s = settings(.smart, minute: 700)
        s.learnsRoutine = true
        s.frequency = .adaptive
        s.weekendMinute = 900
        s.quietHours = QuietHours(isEnabled: false, start: 60, end: 120)
        s.topicsOff = [.weekly, .inbox]
        s.save(store)
        XCTAssertEqual(EngagementSettings.load(store), s, "an adaptive reminder that is on stays adaptive")
        EngagementSettings.reset(store)
        let after = EngagementSettings.load(store)
        XCTAssertEqual(after.daily, s.daily, "the reminder's own switch, time and days stay")
        XCTAssertEqual(after.timing, .fixed)
        XCTAssertFalse(after.learnsRoutine)
        XCTAssertEqual(after.topicsOff, [])
        store.set("nonsense", forKey: EngagementSettings.frequencyKey)
        store.set(-5, forKey: EngagementSettings.weekendMinuteKey)
        store.set("weekly,unknown", forKey: EngagementSettings.topicsOffKey)
        let damaged = EngagementSettings.load(store)
        XCTAssertEqual(damaged.frequency, .daily)
        XCTAssertNil(damaged.weekendMinute)
        XCTAssertEqual(damaged.topicsOff, [.weekly])
    }

    // MARK: Times

    func testSmartTimesAndQuietHours() {
        let smart = plan(settings(.smart), smart: ReminderTimes(weekday: 720, weekend: 1020))
        XCTAssertEqual(smart.count, 7)
        for r in smart {
            let weekend = [1, 7].contains(DayKey(r.fireDate, calendar: calendar).weekday)
            XCTAssertEqual(clock(r), DateComponents(hour: weekend ? 17 : 12, minute: 0))
        }
        XCTAssertEqual(clock(plan(settings(.smart))[0]), DateComponents(hour: 20, minute: 30), "the chosen time until there is a smart one")
        XCTAssertEqual(clock(plan(settings(.smart), smart: ReminderTimes(weekday: 23 * 60))[0]), DateComponents(hour: 21, minute: 45))
        XCTAssertEqual(clock(plan(settings(minute: 23 * 60))[0]), DateComponents(hour: 23, minute: 0), "a time someone picked is theirs")
        XCTAssertEqual(clock(plan(settings(minute: 600) { $0.weekendMinute = 660 }, now: at(12, 19))[0]), DateComponents(hour: 11, minute: 0))
    }

    func testASmartTimeDoesNotTouchAFixedOne() {
        XCTAssertEqual(clock(plan(settings(), smart: ReminderTimes(weekday: 720))[0]), DateComponents(hour: 20, minute: 30))
    }

    // MARK: When none is sent

    func testNoneWhileOffPausedInAppOnlyOrReviewed() {
        XCTAssertTrue(plan(settings(.off)).isEmpty)
        XCTAssertTrue(plan(settings { $0.frequency = .inAppOnly }).isEmpty)
        XCTAssertEqual(plan(settings { $0.daily.pausedThrough = self.key(12, 20) }).first?.id, "daily-tally.2026-12-21")
        XCTAssertFalse(plan(settings(), reviewed: [key(12, 16)]).contains { $0.id == "daily-tally.2026-12-16" })
        XCTAssertTrue(plan(settings { $0.topicsOff = [.daily] }).isEmpty, "nothing else to say this week")
    }

    func testACheckInShownInTheAppTakesTheSmartReminderOfThatDay() {
        var h = EngagementHistory()
        h.showed(.nothingYet, topics: [], on: key(12, 16))
        XCTAssertEqual(plan(settings(.smart), history: h).first?.id, "daily-tally.2026-12-17")
        XCTAssertEqual(plan(settings(), history: h).first?.id, "daily-tally.2026-12-16", "a fixed reminder was asked for, so it stays")
    }

    func testAdaptiveLeavesDaysBetweenAfterDismissals() {
        var h = EngagementHistory()
        for day in 14...16 { h.showed(.nothingYet, topics: [], on: key(12, day)); h.record(.dismissed, kind: .nothingYet, on: key(12, day)) }
        let adaptive = settings { $0.frequency = .adaptive }
        XCTAssertEqual(plan(adaptive, history: h).map(\.id), ["daily-tally.2026-12-20"], "four days between them")
        XCTAssertEqual(plan(settings(), history: h).count, 7, "Daily is what was asked for")
        h.record(.reviewCompleted, on: key(12, 16))
        XCTAssertEqual(plan(adaptive, history: h).count, 7)
    }

    // MARK: What a reminder is about

    func testTheMonthIsAnnouncedOnceOnTheFirst() {
        let days = plan(settings(), highlights: ReminderHighlights(monthlyOn: key(1, 1, year: 2027), weeklyOn: [key(1, 3, year: 2027)]), now: at(12, 29))
        XCTAssertEqual(days.map(\.id), ["daily-tally.2026-12-29", "daily-tally.2026-12-30", "daily-tally.2026-12-31", "daily-tally.2027-01-01.monthlyReview",
                                        "daily-tally.2027-01-02", "daily-tally.2027-01-03.weeklyReview", "daily-tally.2027-01-04"])
        XCTAssertEqual(days[3].title, "Your monthly review is ready")
        let off = plan(settings { $0.topicsOff = [.monthly, .weekly] }, highlights: ReminderHighlights(monthlyOn: key(1, 1, year: 2027)), now: at(12, 29))
        XCTAssertTrue(off.allSatisfy { DailyReminderPlanner.kind(in: $0.id) == nil })
    }

    func testTodaysReminderCanBeAboutWhatIsWaiting() {
        let days = plan(settings(), highlights: ReminderHighlights(today: .catchUp))
        XCTAssertEqual(DailyReminderPlanner.kind(in: days[0].id), .catchUp)
        XCTAssertTrue(days.dropFirst().allSatisfy { DailyReminderPlanner.kind(in: $0.id) == nil }, "tomorrow it may be done")
    }

    func testAReminderThatCameHasAsked() {
        var h = EngagementHistory()
        let highlights = ReminderHighlights(monthlyOn: key(1, 1, year: 2027), weeklyOn: [key(1, 3, year: 2027)], today: .inbox, todayTopics: ["inbox-a", "inbox-b"])
        let week = plan(settings(), highlights: highlights, now: at(12, 29))
        h.plan(DailyReminderPlanner.planned(week, highlights: highlights, today: key(12, 29), calendar: calendar))
        XCTAssertEqual(h.planned?.map(\.topics), [["inbox-a", "inbox-b"], [], [], [], [], ["week-2026-12-27"], []])
        XCTAssertEqual(h.planned?.map(\.minute), Array(repeating: 1230, count: 7))

        h.noteSentReminders(today: key(12, 29), minute: 1229)
        XCTAssertNil(h.lastReminder, "not yet")
        XCTAssertTrue(h.isAvailable("inbox-a", on: key(12, 29)))
        h.noteSentReminders(today: key(12, 29), minute: 1230)
        XCTAssertEqual(h.lastReminder?.day, key(12, 29))
        XCTAssertFalse(h.isAvailable("inbox-a", on: key(12, 30)), "the same things aren't brought up again right away")
        XCTAssertTrue(h.isAvailable("inbox-a", on: key(12, 31)), "a reminder may never have been seen, so once more is fine")
        XCTAssertEqual(h.dismissalsInARow, 0)
        XCTAssertFalse(h.wasShown(on: key(12, 29)))

        h.noteSentReminders(today: key(1, 5, year: 2027), minute: 540)
        XCTAssertNil(h.planned)
        XCTAssertEqual(h.lastReminder?.day, key(1, 4, year: 2027))
        XCTAssertFalse(h.isAvailable("week-2026-12-27", on: key(1, 4, year: 2027)))
        XCTAssertTrue(h.isAvailable("month-2026-12", on: key(1, 2, year: 2027)), "the invitation in the app is worth seeing once")
    }

    func testRemindMeLaterIsAnAnswerNotAnotherQuestion() {
        var h = EngagementHistory()
        h.showed(.nothingYet, topics: [], on: key(12, 16))
        h.snooze(until: 15 * 60, notifies: true, kind: .nothingYet, on: key(12, 16))
        let later = plan(settings(.off), history: h)
        XCTAssertEqual(later.count, 1)
        XCTAssertTrue(DailyReminderPlanner.planned(later, highlights: ReminderHighlights(), today: key(12, 16), calendar: calendar).isEmpty)
    }

    func testIdentifiersCarryADayAndASubject() {
        let day = key(12, 16)
        XCTAssertEqual(DailyReminderPlanner.id(for: day, kind: .nothingYet), DailyReminderPlanner.id(for: day))
        for kind in [CheckInKind.monthlyReview, .weeklyReview, .catchUp, .inbox, .changedActivity] {
            let id = DailyReminderPlanner.id(for: day, kind: kind)
            XCTAssertEqual(DailyReminderPlanner.day(in: id), day)
            XCTAssertEqual(DailyReminderPlanner.kind(in: id), kind)
        }
        XCTAssertNil(DailyReminderPlanner.day(in: "bill-reminder.day.202612160900"))
        XCTAssertNil(DailyReminderPlanner.kind(in: "bill-reminder.x.inbox"))
        XCTAssertEqual(DailyReminderPlanner.staleDelivered(["daily-tally.2026-12-16.inbox", "daily-tally.2026-12-16.later", "daily-tally.2026-12-15"],
                                                           settings: DailyReminderSettings(isEnabled: true), reviewedDays: [day]),
                       ["daily-tally.2026-12-16.inbox", "daily-tally.2026-12-16.later"])
    }

    func testReminderWordsArePrivate() {
        let highlights = [CheckInKind.inbox, .changedActivity, .catchUp].map { ReminderHighlights(monthlyOn: self.key(12, 17), weeklyOn: [self.key(12, 18)], today: $0) }
        for text in highlights.flatMap({ plan(settings(), highlights: $0) }).flatMap({ [$0.title, $0.body] }) {
            XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits), text)
            XCTAssertNil(text.rangeOfCharacter(from: CharacterSet(charactersIn: "$€£¥₹%")), text)
            XCTAssertFalse(DailyTallyLanguage.containsShame(text), text)
        }
    }

    // MARK: Remind Me Later

    func testRemindMeLaterAddsOneReminderToday() {
        var h = EngagementHistory()
        h.showed(.nothingYet, topics: [], on: key(12, 16))
        h.snooze(until: 15 * 60, notifies: true, kind: .nothingYet, on: key(12, 16))
        let off = plan(settings(.off), history: h)
        XCTAssertEqual(off.map(\.id), ["daily-tally.2026-12-16.later"], "asked for, so also with daily reminders off")
        XCTAssertEqual(clock(off[0]), DateComponents(hour: 15, minute: 0))
        XCTAssertEqual(plan(settings(.smart), history: h).filter { DailyReminderPlanner.day(in: $0.id) == key(12, 16) }.map(\.id), ["daily-tally.2026-12-16.later"])
        XCTAssertEqual(plan(settings(), history: h).count, 8, "today's own reminder at 8:30 PM is still wanted")
        XCTAssertLessThanOrEqual(plan(settings(), history: h).count + BillReminderPlanner.maxPending, 64)
        XCTAssertEqual(plan(settings(minute: 15 * 60 + 30), history: h).count, 7, "the day's own reminder comes at about that time")
        XCTAssertTrue(plan(settings(.off), history: h, reviewed: [key(12, 16)]).isEmpty)
        XCTAssertTrue(plan(settings(.off), history: h, now: at(12, 16, 16)).isEmpty, "it has passed")
        XCTAssertTrue(plan(settings(.off) { $0.frequency = .inAppOnly }, history: h).isEmpty)
        h.snooze(until: 17 * 60, notifies: false, kind: .anythingElse, on: key(12, 16))
        XCTAssertTrue(plan(settings(.off), history: h).isEmpty, "plain Later waits inside the app")
    }

    func testPlanningAgainGivesTheSamePlan() {
        var h = EngagementHistory()
        h.showed(.nothingYet, topics: [], on: key(12, 16))
        h.snooze(until: 15 * 60, notifies: true, kind: .nothingYet, on: key(12, 16))
        let highlights = ReminderHighlights(monthlyOn: key(1, 1, year: 2027), today: .inbox)
        let first = plan(settings(), history: h, highlights: highlights)
        for _ in 0..<20 { XCTAssertEqual(plan(settings(), history: h, highlights: highlights), first) }
        XCTAssertEqual(Set(first.map(\.id)).count, first.count)
    }

    func testALongAbsenceBringsNoBacklog() {
        let months = plan(settings(), now: at(12, 16))
        XCTAssertLessThanOrEqual(months.count, 7)
        XCTAssertTrue(months.allSatisfy { $0.fireDate < at(12, 23) }, "after a week without opening TallySeam it goes quiet")
        XCTAssertTrue(plan(settings(), now: at(3, 1, year: 2027)).allSatisfy { $0.fireDate > at(3, 1, year: 2027) })
    }
}
