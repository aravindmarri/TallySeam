import Foundation
import XCTest
@testable import TallySeam

/// Which check-in is shown, when nothing is, and what a reminder is about. Every rule is tested with an injected clock and
/// made-up facts.
final class EngagementDecisionTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 14, _ minute: Int = 0, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private func key(_ month: Int, _ day: Int, year: Int = 2026) -> DayKey { DayKey(year: year, month: month, day: day)! }

    /// Wednesday, December 16, 2026, 2 PM. Nothing recorded, nothing waiting.
    private func context(_ now: Date? = nil, _ change: (inout EngagementContext) -> Void = { _ in }) -> EngagementContext {
        var c = EngagementContext(now: now ?? at(12, 16), calendar: calendar)
        change(&c)
        return c
    }

    private func decide(_ c: EngagementContext) -> EngagementDecision { EngagementDecisionEngine.decide(c) }
    private func kind(_ c: EngagementContext) -> CheckInKind? { decide(c).checkIn?.kind }

    private let december = ReviewPeriodFacts(start: DayKey(year: 2026, month: 12, day: 1)!, isMeaningful: true)

    // MARK: The day itself

    func testNothingRecordedAsksAboutTheDay() {
        XCTAssertEqual(kind(context()), .nothingYet)
        let words = CheckInContent(decide(context()).checkIn!, calendar: calendar)
        XCTAssertEqual(words.title, "How's your day going?")
        XCTAssertEqual(words.message, "Have you spent anything today?")
        XCTAssertEqual([words.primary.title] + words.secondary.map(\.title), ["Add an Expense", "Nothing So Far", "Remind Me Later"])
        XCTAssertNil(words.detail)
    }

    func testRecordsTodayAskForAnythingElse() {
        let c = context { $0.recordsToday = 3 }
        XCTAssertEqual(kind(c), .anythingElse)
        let words = CheckInContent(decide(c).checkIn!, calendar: calendar)
        XCTAssertEqual(words.detail, "3 transactions recorded today")
        XCTAssertEqual([words.primary.title] + words.secondary.map(\.title), ["Review Activity", "Add Transaction", "Later"])
        XCTAssertNil(CheckInContent(decide(c).checkIn!, calendar: calendar, showsCounts: false).detail, "not while amounts are hidden")
    }

    func testTheEveningWrapsUpTheDay() {
        XCTAssertEqual(kind(context(at(12, 16, 17, 59)) { $0.recordsToday = 2 }), .anythingElse)
        XCTAssertEqual(kind(context(at(12, 16, 18)) { $0.recordsToday = 2 }), .wrapUp)
        XCTAssertEqual(kind(context(at(12, 16, 20))), .wrapUp, "with nothing recorded too: the review can say so")
    }

    func testTheMorningIsTooEarlyToAsk() {
        XCTAssertEqual(decide(context(at(12, 16, 8))), .quiet(.nothingUseful))
        XCTAssertEqual(kind(context(at(12, 16, 11))), .nothingYet)
    }

    func testAReviewedDayIsLeftAlone() {
        for declaration in DailyDeclaration.allCases {
            XCTAssertEqual(decide(context(at(12, 16, 20)) { $0.todayState = .reviewed(declaration); $0.recordsToday = 4 }), .quiet(.nothingUseful))
        }
    }

    func testSomeoneNewIsNotAskedAboutTheirDay() {
        XCTAssertEqual(decide(context { $0.hasHistory = false }), .quiet(.nothingUseful))
    }

    func testAReminderTodayReplacesTheQuestionAboutTheDay() {
        XCTAssertEqual(decide(context { $0.hasReminderToday = true }), .quiet(.nothingUseful), "it is coming, or already came")
        XCTAssertEqual(decide(context(at(12, 16, 19)) { $0.hasReminderToday = true; $0.recordsToday = 2 }), .quiet(.nothingUseful))
        XCTAssertEqual(kind(context { $0.hasReminderToday = true; $0.inboxTokens = ["a"] }), .inbox, "something else can still be useful")
    }

    // MARK: Changes, inbox, missed days, balances

    func testChangedActivityOpensThatDay() {
        let c = context { $0.changed = .init(day: self.key(12, 15), token: "abc") }
        let checkIn = decide(c).checkIn
        XCTAssertEqual(checkIn?.kind, .changedActivity)
        XCTAssertEqual(checkIn?.day, key(12, 15))
        XCTAssertEqual(CheckInContent(checkIn!, calendar: calendar).primary.action, .reviewChanges)
    }

    func testAChangedTodayIsAskedAboutAsAChange() {
        let c = context { $0.todayState = .needsAnotherReview(.allRecorded, .added(1)); $0.changed = .init(day: self.key(12, 16), token: "abc") }
        XCTAssertEqual(EngagementDecisionEngine.candidates(c).map(\.kind), [.changedActivity], "once, not as an open day as well")
    }

    func testTheSameItemsAreNotBroughtUpTwice() {
        var c = context { $0.inboxTokens = ["a", "b"] }
        let checkIn = decide(c).checkIn!
        XCTAssertEqual(checkIn.kind, .inbox)
        c.history.showed(.inbox, topics: checkIn.topics, on: key(12, 16))
        c.history.settle(checkIn.topics, on: key(12, 16))
        c.history.record(.accepted, kind: .inbox, on: key(12, 16))
        c.now = at(12, 17, 9)
        XCTAssertNil(kind(c), "still there, already asked about")
        c.inboxTokens = ["b"]
        XCTAssertNil(kind(c), "one of them was finished")
        c.inboxTokens = ["b", "c"]
        XCTAssertEqual(kind(c), .inbox, "something new arrived")
    }

    func testLaterComesBackOnceAnotherDay() {
        var c = context(at(12, 14, 9)) { $0.inboxTokens = ["a"] }
        var shown: [Int] = []
        for day in 14...28 {
            c.now = at(12, day, 9)
            guard let checkIn = decide(c).checkIn else { continue }
            shown.append(day)
            c.history.showed(checkIn.kind, topics: checkIn.topics, on: key(12, day))
        }
        XCTAssertEqual(shown, [14, 16], "never a daily repeat of the same unresolved thing")
    }

    func testMissedDaysWelcomeBackWithoutARush() {
        var c = context(at(12, 16, 9)) { $0.catchUp = .init(openDays: 5, firstOpenDay: self.key(12, 11)) }
        let checkIn = decide(c).checkIn!
        XCTAssertEqual(checkIn.kind, .catchUp)
        let words = CheckInContent(checkIn, calendar: calendar)
        XCTAssertEqual(words.title, "Welcome back")
        XCTAssertEqual([words.primary.title] + words.secondary.map(\.title), ["Catch Up", "Import Statement", "Maybe Later"])
        c.history.showed(.catchUp, topics: checkIn.topics, on: key(12, 16))
        // The window moved on, so the first open day is another one; it's still the same thing.
        c.now = at(12, 18, 9)
        c.catchUp = .init(openDays: 7, firstOpenDay: key(12, 13))
        XCTAssertNil(kind(c))
        c.now = at(12, 23, 9)
        XCTAssertEqual(kind(c), .catchUp)
    }

    func testBalancesAreAskedAboutOnceAMonth() {
        var c = context(at(12, 2, 9)) { $0.balancesDue = 202_612 }
        let checkIn = decide(c).checkIn!
        XCTAssertEqual(CheckInContent(checkIn, calendar: calendar).primary.action, .updateBalances)
        c.history.settle(checkIn.topics, on: key(12, 2))
        c.now = at(12, 20, 9)
        XCTAssertNil(kind(c))
        c.balancesDue = 202_701
        c.now = at(1, 2, 9, year: 2027)
        XCTAssertEqual(kind(c), .balances)
    }

    // MARK: Months and weeks

    func testDecembersStoryIsOfferedInJanuary() {
        for day in [1, 2, 9, 28] {
            let c = context(at(1, day, 9, year: 2027)) { $0.month = self.december }
            let checkIn = decide(c).checkIn
            XCTAssertEqual(checkIn?.kind, .monthlyReview, "January \(day), whenever TallySeam is next opened")
            let words = CheckInContent(checkIn!, calendar: calendar, locale: Locale(identifier: "en_US"))
            XCTAssertEqual(words.title, "Your December story is ready")
            XCTAssertEqual([words.primary.title] + words.secondary.map(\.title), ["View My Monthly Review", "Maybe Later", "Dismiss"])
        }
        XCTAssertNil(kind(context(at(2, 1, 9, year: 2027)) { $0.month = self.december }), "only the month that just ended")
        XCTAssertNil(kind(context(at(12, 31, 9)) { $0.month = self.december }), "never before it has ended")
    }

    func testAMonthWithTooLittleInItIsNotOffered() {
        XCTAssertNil(kind(context(at(1, 1, 9, year: 2027)) { $0.month = ReviewPeriodFacts(start: self.key(12, 1), isMeaningful: false) }))
    }

    func testAMonthThatWasViewedOrDismissedIsNotOfferedAgain() {
        var c = context(at(1, 1, 9, year: 2027)) { $0.month = self.december }
        let checkIn = decide(c).checkIn!
        c.history.showed(checkIn.kind, topics: checkIn.topics, on: key(1, 1, year: 2027))
        c.history.settle(checkIn.topics, on: key(1, 1, year: 2027))
        for day in 2...31 {
            c.now = at(1, day, 9, year: 2027)
            XCTAssertNil(kind(c), "January \(day)")
        }
        c.month = ReviewPeriodFacts(start: key(1, 1, year: 2027), isMeaningful: true)
        c.now = at(2, 1, 9, year: 2027)
        XCTAssertEqual(kind(c), .monthlyReview, "January's own story")
    }

    func testMaybeLaterOffersTheMonthOnceMore() {
        var c = context(at(1, 1, 9, year: 2027)) { $0.month = self.december }
        var shown: [Int] = []
        for day in 1...31 {
            c.now = at(1, day, 9, year: 2027)
            guard let checkIn = decide(c).checkIn else { continue }
            shown.append(day)
            c.history.showed(checkIn.kind, topics: checkIn.topics, on: key(1, day, year: 2027))
        }
        XCTAssertEqual(shown, [1, 3])
    }

    func testAWeekIsOfferedDuringItsFirstDaysAfter() {
        // The week of Sunday, December 6 ended on Saturday the 12th.
        let week = ReviewPeriodFacts(start: key(12, 6), isMeaningful: true)
        XCTAssertNil(kind(context(at(12, 12, 9)) { $0.week = week }))
        for day in 13...15 { XCTAssertEqual(kind(context(at(12, day, 9)) { $0.week = week }), .weeklyReview, "December \(day)") }
        XCTAssertNil(kind(context(at(12, 16, 9)) { $0.week = week }), "old news by then")
    }

    // MARK: One at a time

    func testTheOrderOfEverythingAtOnce() {
        let c = context(at(1, 3, 19, year: 2027)) {
            $0.recordsToday = 2
            $0.month = self.december
            $0.week = ReviewPeriodFacts(start: self.key(12, 27), isMeaningful: true)
            $0.inboxTokens = ["a"]
            $0.changed = .init(day: self.key(1, 2, year: 2027), token: "x")
            $0.catchUp = .init(openDays: 3, firstOpenDay: self.key(12, 30))
            $0.balancesDue = 202_701
            $0.suggestedTimes = ReminderTimes(weekday: 720)
        }
        XCTAssertEqual(EngagementDecisionEngine.candidates(c).map(\.kind),
                       [.wrapUp, .monthlyReview, .inbox, .changedActivity, .catchUp, .weeklyReview, .balances, .smartTime])
        XCTAssertEqual(kind(c), .wrapUp, "today's open records first, the evening being the time for them")
        var noon = c
        noon.now = at(1, 3, 13, year: 2027)
        XCTAssertEqual(EngagementDecisionEngine.candidates(noon).map(\.kind),
                       [.monthlyReview, .inbox, .changedActivity, .catchUp, .weeklyReview, .balances, .anythingElse, .smartTime])
    }

    func testMonthlyComesBeforeDailyAndWeekly() {
        let c = context(at(1, 3, 13, year: 2027)) { $0.month = self.december; $0.week = ReviewPeriodFacts(start: self.key(12, 27), isMeaningful: true) }
        XCTAssertEqual(kind(c), .monthlyReview)
    }

    func testAtMostOneADay() {
        var c = context { $0.inboxTokens = ["a"]; $0.month = ReviewPeriodFacts(start: self.key(11, 1), isMeaningful: true) }
        c.history.showed(.nothingYet, topics: [], on: key(12, 16))
        XCTAssertEqual(decide(c), .quiet(.alreadyToday))
        c.now = at(12, 16, 21)
        XCTAssertEqual(decide(c), .quiet(.alreadyToday), "however many hours later, and however many things are waiting")
        c.now = at(12, 17, 9)
        XCTAssertEqual(kind(c), .monthlyReview)
    }

    // MARK: Snooze and dismissals

    func testASnoozeIsKeptAndComesBackTheSameDay() {
        var c = context()
        c.history.showed(.nothingYet, topics: [], on: key(12, 16))
        c.history.snooze(until: 17 * 60, notifies: true, kind: .nothingYet, on: key(12, 16))
        c.now = at(12, 16, 16, 59)
        XCTAssertEqual(decide(c), .quiet(.snoozed))
        c.now = at(12, 16, 17)
        XCTAssertEqual(kind(c), .nothingYet)
        c.todayState = .reviewed(.noSpending)
        XCTAssertEqual(decide(c), .quiet(.nothingUseful), "no longer needed")
        c.todayState = .notReviewed
        c.history.showed(.nothingYet, topics: [], on: key(12, 16))
        XCTAssertEqual(decide(c), .quiet(.alreadyToday), "asked for once, shown once")
        c.now = at(12, 17, 12)
        XCTAssertNotNil(kind(c), "a new day")
    }

    func testAnOldSnoozeIsForgotten() {
        var c = context(at(12, 17, 13))
        c.history.snooze(until: 23 * 60, notifies: true, kind: .nothingYet, on: key(12, 16))
        XCTAssertEqual(kind(c), .nothingYet)
    }

    func testHowLongLaterIs() {
        let quiet = QuietHours()
        XCTAssertEqual(EngagementDecisionEngine.snoozeMinute(from: 12 * 60 + 5, quietHours: quiet), 15 * 60 + 15)
        XCTAssertEqual(EngagementDecisionEngine.snoozeMinute(from: 20 * 60, quietHours: quiet), 21 * 60 + 45, "before quiet hours")
        XCTAssertNil(EngagementDecisionEngine.snoozeMinute(from: 21 * 60 + 30, quietHours: quiet), "tomorrow, then")
        XCTAssertEqual(EngagementDecisionEngine.snoozeMinute(from: 22 * 60, quietHours: QuietHours(isEnabled: false)), 23 * 60 + 30, "still today")
        XCTAssertNil(EngagementDecisionEngine.snoozeMinute(from: 23 * 60 + 40, quietHours: QuietHours(isEnabled: false)))
    }

    func testRepeatedDismissalsLeaveMoreRoom() {
        var c = context()
        var shown: [Int] = []
        for offset in 0..<40 {
            let day = key(11, 1).adding(days: offset)
            c.now = day.noon(in: calendar)
            guard let checkIn = decide(c).checkIn else { continue }
            shown.append(offset)
            c.history.showed(checkIn.kind, topics: checkIn.topics, on: day)
            c.history.record(.dismissed, kind: checkIn.kind, on: day)
        }
        XCTAssertEqual(shown, [0, 1, 3, 7, 14, 21, 35])
    }

    func testSomethingHelpfulEndsTheCooldown() {
        var h = EngagementHistory()
        for day in 1...4 { h.record(.dismissed, kind: .nothingYet, on: key(12, day)) }
        XCTAssertEqual(h.daysBetweenCheckIns, 7)
        h.record(.snoozed, kind: .nothingYet, minute: 900, on: key(12, 5))
        XCTAssertEqual(h.dismissalsInARow, 4, "a snooze is neither")
        h.record(.reviewCompleted, on: key(12, 5))
        XCTAssertEqual(h.daysBetweenCheckIns, 1, "someone who reviews keeps their routine")
    }

    func testAClockThatWasSetAheadDoesNotKeepItQuiet() {
        var h = EngagementHistory()
        h.showed(.catchUp, topics: ["catch-up-2026-12-10", "inbox-a"], on: key(3, 1, year: 2027))
        for _ in 0..<3 { h.record(.dismissed, kind: .catchUp, on: key(3, 1, year: 2027)) }
        let c = context { $0.history = h; $0.inboxTokens = ["a"]; $0.catchUp = .init(openDays: 4, firstOpenDay: self.key(12, 10)) }
        XCTAssertEqual(decide(c).checkIn?.kind, .inbox)
        XCTAssertTrue(EngagementDecisionEngine.candidates(c).contains { $0.kind == .catchUp })
        h.record(.reviewCompleted, on: key(12, 16))
        XCTAssertEqual(h.events.map(\.day), [key(12, 16)], "and it is forgotten as soon as something happens on the right day")
    }

    func testAReminderThatWasntOpenedSaysNothing() {
        // There is no outcome for it: it may never have been seen.
        XCTAssertEqual(Set(EngagementEvent.Outcome.allCases), [.presented, .accepted, .acted, .dismissed, .snoozed, .reminderOpened, .reviewCompleted, .remindersTurnedOff])
        var h = EngagementHistory()
        for day in 1...10 { h.record(.presented, kind: .nothingYet, on: key(12, day)) }
        XCTAssertEqual(h.dismissalsInARow, 0, "closing the app without answering isn't a no either")
    }

    func testTheMonthlyReviewIsNotHeldBackByOtherDismissals() {
        var c = context(at(1, 2, 13, year: 2027)) { $0.month = self.december; $0.inboxTokens = ["a"] }
        for day in 28...31 { c.history.showed(.nothingYet, topics: [], on: key(12, day)); c.history.record(.dismissed, kind: .nothingYet, on: key(12, day)) }
        XCTAssertEqual(kind(c), .monthlyReview)
        c.month = nil
        XCTAssertEqual(decide(c), .quiet(.moreRoom))
    }

    // MARK: The person's choices

    func testQuietHoursDaysAndPauses() {
        XCTAssertEqual(decide(context(at(12, 16, 23)) { $0.recordsToday = 1 }), .quiet(.quietHours))
        XCTAssertEqual(decide(context(at(12, 16, 6)) { $0.inboxTokens = ["a"] }), .quiet(.quietHours))
        XCTAssertEqual(kind(context(at(12, 16, 23)) { $0.recordsToday = 1; $0.settings.quietHours.isEnabled = false }), .wrapUp)
        XCTAssertEqual(decide(context { $0.settings.daily.weekdays = [2, 6] }), .quiet(.notToday), "Wednesday")
        XCTAssertEqual(kind(context { $0.settings.daily.weekdays = [2, 6]; $0.settings.frequency = .daily }), .nothingYet, "Daily is every day")
        XCTAssertEqual(decide(context { $0.settings.daily.pausedThrough = self.key(12, 16) }), .quiet(.paused))
        XCTAssertEqual(kind(context { $0.settings.daily.pausedThrough = self.key(12, 15) }), .nothingYet, "over")
    }

    func testEachTopicCanBeTurnedOff() {
        let all = context(at(1, 3, 13, year: 2027)) {
            $0.month = self.december
            $0.week = ReviewPeriodFacts(start: self.key(12, 27), isMeaningful: true)
            $0.inboxTokens = ["a"]
            $0.changed = .init(day: self.key(1, 2, year: 2027), token: "x")
            $0.catchUp = .init(openDays: 3, firstOpenDay: self.key(12, 30))
            $0.balancesDue = 202_701
        }
        for topic in CheckInTopic.allCases {
            var c = all
            c.settings.topicsOff = [topic]
            XCTAssertFalse(EngagementDecisionEngine.candidates(c).contains { $0.kind.topic == topic }, topic.title)
            XCTAssertFalse(EngagementDecisionEngine.candidates(c).isEmpty)
        }
        var none = all
        none.settings.topicsOff = Set(CheckInTopic.allCases)
        XCTAssertEqual(decide(none), .quiet(.nothingUseful))
    }

    func testCheckInsInTheAppDontNeedNotifications() {
        for timing in [false, true] {
            XCTAssertEqual(kind(context { $0.settings.daily.isEnabled = timing }), .nothingYet, "reminders off, or permission denied")
        }
        XCTAssertEqual(kind(context { $0.settings.daily.isEnabled = true; $0.settings.frequency = .inAppOnly }), .nothingYet)
    }

    // MARK: Suggesting a time

    func testATimeIsSuggestedInTheWordsOfAnOffer() {
        let c = context(at(12, 16, 9)) { $0.suggestedTimes = ReminderTimes(weekday: 12 * 60) }
        let checkIn = decide(c).checkIn!
        XCTAssertEqual(checkIn.kind, .smartTime)
        let words = CheckInContent(checkIn, calendar: calendar, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(words.title, "Make your daily check-in easier")
        XCTAssertEqual(words.message.replacingOccurrences(of: "\u{202F}", with: " "), "Would you like a reminder around 12:00 PM?")
        XCTAssertEqual([words.primary.title] + words.secondary.map(\.title), ["Enable Smart Reminders", "Choose Another Time", "No Thanks"])
        for secret in ["open", "usual", "notice", "learn", "habit", "track"] { XCTAssertFalse((words.title + words.message).lowercased().contains(secret), secret) }
    }

    func testNoThanksIsFinal() {
        var c = context(at(12, 16, 9)) { $0.suggestedTimes = ReminderTimes(weekday: 720) }
        c.history.settle([EngagementDecisionEngine.smartTimeTopic], on: key(12, 16))
        c.now = at(6, 1, 9, year: 2027)
        XCTAssertNil(kind(c))
    }

    func testNoTimeIsSuggestedToSomeoneWhoHasASuitableOne() {
        let suggested = ReminderTimes(weekday: 720)
        XCTAssertNil(kind(context(at(12, 16, 9)) { $0.suggestedTimes = suggested; $0.settings.daily.isEnabled = true; $0.settings.usesSmartTiming = true }))
        XCTAssertNil(kind(context(at(12, 16, 9)) { $0.suggestedTimes = suggested; $0.settings.daily = DailyReminderSettings(isEnabled: true, minuteOfDay: 750) }))
        XCTAssertEqual(kind(context(at(12, 16, 9)) { $0.suggestedTimes = suggested; $0.settings.daily = DailyReminderSettings(isEnabled: true, minuteOfDay: 1230) }), .smartTime,
                       "a fixed time far from it: offered, and only changed with a yes")
        var c = context(at(12, 16, 9)) { $0.suggestedTimes = suggested }
        c.history.record(.remindersTurnedOff, on: key(12, 1))
        XCTAssertNil(kind(c), "turned off on purpose a little while ago")
    }

    func testTheSuggestionGetsItsTurnAfterAnOrdinaryCheckIn() {
        var c = context { $0.suggestedTimes = ReminderTimes(weekday: 720) }
        XCTAssertEqual(kind(c), .nothingYet, "the day comes first")
        c.history.showed(.nothingYet, topics: [], on: key(12, 16))
        c.now = at(12, 17)
        XCTAssertEqual(kind(c), .smartTime)
    }

    func testATimeSomeoneKeepsSnoozingToIsSuggested() {
        var h = EngagementHistory()
        for (day, minute) in [(14, 1080), (15, 1095)] { h.snooze(until: minute, notifies: true, kind: .nothingYet, on: key(12, day)) }
        let morning = RoutineProfile(everyDay: RoutineEstimate(minute: 540, days: 9, agreement: 0.9))
        func suggestion() -> ReminderTimes? {
            EngagementDecisionEngine.suggestedTimes(profile: morning, history: h, today: key(12, 16), quietHours: QuietHours())
        }
        XCTAssertEqual(suggestion()?.weekday, 540, "twice isn't a pattern")
        h.snooze(until: 1080, notifies: false, kind: .nothingYet, on: key(12, 16))
        XCTAssertEqual(suggestion()?.weekday, 1080)
    }

    // MARK: Words

    func testNoCheckInMentionsMoneyOrMakesAnyoneFeelBehind() {
        for kind in CheckInKind.allCases {
            let c = CheckIn(kind: kind, topics: [], day: key(12, 15), periodStart: key(12, 1), recordsToday: 2, suggestedTimes: ReminderTimes(weekday: 720, weekend: 1020))
            let words = CheckInContent(c, calendar: calendar)
            let all = [words.title, words.message, words.detail ?? "", words.primary.title] + words.secondary.map(\.title)
            for text in all {
                XCTAssertFalse(DailyTallyLanguage.containsShame(text), text)
                XCTAssertNil(text.rangeOfCharacter(from: CharacterSet(charactersIn: "$€£¥₹%!")), text)
            }
            XCTAssertFalse(words.secondary.isEmpty, "there is always a way out")
            XCTAssertEqual(Set(all.dropFirst(3)).count, all.count - 3, "no two buttons read the same")
        }
    }

    // MARK: Memory

    func testTheHistoryStaysSmallAndHoldsNoDetails() throws {
        var h = EngagementHistory()
        for offset in 0..<800 {
            let day = key(1, 1, year: 2025).adding(days: offset)
            h.showed(.inbox, topics: ["inbox-" + EngagementToken.make("draft-\(offset)")], on: day)
            h.record(.dismissed, kind: .inbox, on: day)
        }
        XCTAssertLessThanOrEqual(h.events.count, EngagementHistory.maximumEvents)
        XCTAssertLessThanOrEqual(h.topics.count, EngagementHistory.maximumTopics)
        XCTAssertLessThan(try JSONEncoder().encode(h).count, 32_000)
    }

    func testTokensAreStableAndSayNothing() {
        XCTAssertEqual(EngagementToken.make("receipt-1"), EngagementToken.make("receipt-1"))
        XCTAssertNotEqual(EngagementToken.make("receipt-1"), EngagementToken.make("receipt-2"))
        XCTAssertEqual(EngagementToken.make(""), "811c9dc5", "the same on every launch and every version")
        XCTAssertLessThanOrEqual(EngagementToken.make("Synthetic Market $12.34").count, 8)
    }

    func testDamagedMemoryIsDropped() {
        let defaults = UserDefaults(suiteName: "EngagementDecisionTests-\(UUID().uuidString)")!
        let store = EngagementStore(defaults: defaults)
        var h = EngagementHistory()
        h.showed(.inbox, topics: ["a"], on: key(12, 16))
        store.history = h
        store.routine = LearnedRoutine(since: key(12, 1))
        XCTAssertEqual(store.history, h)
        XCTAssertEqual(store.routine.since, key(12, 1))
        defaults.set(Data("not json".utf8), forKey: EngagementStore.historyKey)
        XCTAssertEqual(store.history, EngagementHistory())
        store.removeAll()
        XCTAssertNil(defaults.object(forKey: EngagementStore.historyKey))
        XCTAssertNil(defaults.object(forKey: EngagementStore.routineKey))
    }
}
