import Foundation
import XCTest
@testable import TallySeam

/// Smart Check-Ins at work, with made-up facts, a private set of preferences and a stand-in for iOS notifications.
@MainActor
final class EngagementCoordinatorTests: XCTestCase {
    private static let chicago: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private final class Facts: EngagementFacts {
        var change: (inout EngagementContext) -> Void = { _ in }
        var suggestion: ReminderTimes?
        private(set) var looks = 0

        func context(settings: EngagementSettings, history: EngagementHistory, routine: LearnedRoutine, now: Date, calendar: Calendar) -> EngagementContext {
            looks += 1
            var c = EngagementContext(now: now, calendar: calendar)
            c.settings = settings
            c.history = history
            change(&c)
            return c
        }

        func suggestedTimes(settings: EngagementSettings, history: EngagementHistory, routine: LearnedRoutine, now: Date, calendar: Calendar) -> ReminderTimes? { suggestion }
    }

    private actor Scheduler: NotificationScheduling {
        private var status: ReminderAuthorization
        private let grants: Bool
        private(set) var pending: [String: PlannedReminder] = [:]
        private(set) var asked = 0

        init(_ status: ReminderAuthorization, grants: Bool) { self.status = status; self.grants = grants }

        func authorization() async -> ReminderAuthorization { status }
        /// Changed in the iPhone Settings app.
        func set(_ status: ReminderAuthorization) { self.status = status }
        func requestAuthorization() async -> Bool {
            asked += 1
            status = grants ? .allowed : .denied
            return grants
        }
        func pendingIdentifiers() async -> [String] { Array(pending.keys) }
        func removePending(_ identifiers: [String]) async { for id in identifiers { pending[id] = nil } }
        func deliveredIdentifiers() async -> [String] { [] }
        func removeDelivered(_ identifiers: [String]) async {}
        func add(_ reminder: PlannedReminder, calendar: Calendar) async throws { pending[reminder.id] = reminder }

        /// One that something else in TallySeam planned.
        func keep(_ id: String) { pending[id] = PlannedReminder(id: id, fireDate: .distantFuture, title: "", body: "") }
    }

    @MainActor
    private struct World {
        /// Kept for as long as its context is used.
        let persistence: PersistenceService
        let coordinator: EngagementCoordinator
        let facts = Facts()
        let scheduler: Scheduler
        let reminders: DailyReminderService
        let defaults: UserDefaults

        var history: EngagementHistory { EngagementStore(defaults: defaults).history }
        var routine: LearnedRoutine { EngagementStore(defaults: defaults).routine }
        var settings: EngagementSettings { EngagementSettings.load(defaults) }

        /// Opens TallySeam at `now` and lets it look for something to say.
        func open(_ now: Date, isClear: Bool = true) async {
            coordinator.clock = { now }
            coordinator.opened(now: now)
            coordinator.becameUsable(now: now)
            await coordinator.look(now: now.addingTimeInterval(1.5), isClear: { isClear })
        }

        func leave(_ now: Date, isLocked: Bool = false) { coordinator.left(now: now, isLocked: isLocked) }

        func pending(now: Date? = nil) async -> [String: PlannedReminder] {
            await reminders.refresh(now: now ?? coordinator.clock()).value
            return await scheduler.pending
        }
    }

    private func world(_ status: ReminderAuthorization = .notDetermined, grants: Bool = true) throws -> World {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "EngagementCoordinatorTests-\(UUID().uuidString)"))
        let scheduler = Scheduler(status, grants: grants)
        let persistence = try PersistenceService(inMemory: true)
        let reviews = DailyReviewRepository(context: persistence.context)
        let reminders = DailyReminderService(reviews: reviews, scheduler: scheduler, defaults: defaults, calendar: { Self.chicago })
        let coordinator = EngagementCoordinator(defaults: defaults, reminders: reminders, calendar: { Self.chicago })
        let w = World(persistence: persistence, coordinator: coordinator, scheduler: scheduler, reminders: reminders, defaults: defaults)
        coordinator.facts = w.facts
        let start = at(16)
        coordinator.clock = { start }
        return w
    }

    private func at(_ day: Int, _ hour: Int = 14, _ minute: Int = 0) -> Date {
        Self.chicago.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func key(_ day: Int) -> DayKey { DayKey(year: 2026, month: 12, day: day)! }

    /// Lets work started by an answer finish.
    private func settle(_ w: World) async {
        for _ in 0..<200 where w.coordinator.isAsking || w.coordinator.presented != nil && w.coordinator.notice == nil { await Task.yield() }
    }

    // MARK: Showing

    func testACheckInAppearsOnceInASession() async throws {
        let w = try world()
        await w.open(at(16))
        XCTAssertEqual(w.coordinator.presented?.kind, .nothingYet)
        XCTAssertTrue(w.coordinator.isOnScreen)
        w.coordinator.respond(.nothingSoFar)
        XCTAssertNil(w.coordinator.didLeaveScreen())
        await w.coordinator.look(now: at(16).addingTimeInterval(5), isClear: { true })
        XCTAssertNil(w.coordinator.presented)
        w.leave(at(16, 14, 1))
        await w.open(at(16, 16))
        XCTAssertNil(w.coordinator.presented, "one a day, also in a new session")
        XCTAssertEqual(w.facts.looks, 2)
    }

    func testNothingAppearsWhileSomethingElseIsOpen() async throws {
        let w = try world()
        await w.open(at(16), isClear: false)
        XCTAssertNil(w.coordinator.presented)
        XCTAssertEqual(w.facts.looks, 0, "nothing is even looked up")
        XCTAssertFalse(w.history.wasShown(on: key(16)))
    }

    func testSomethingThatOpensWhileLookingWins() async throws {
        let w = try world()
        var answers = [true, false]
        w.coordinator.clock = { self.at(16) }
        w.coordinator.opened(now: at(16))
        w.coordinator.becameUsable(now: at(16))
        await w.coordinator.look(now: at(16).addingTimeInterval(1.5)) { answers.removeFirst() }
        XCTAssertNil(w.coordinator.presented)
        XCTAssertEqual(w.history, EngagementHistory(), "it wasn't shown, so it doesn't count")
    }

    func testATappedReminderBringsNothingOnTop() async throws {
        let w = try world()
        w.coordinator.opened(now: at(16))
        w.coordinator.openedOnRequest(reminder: true, now: at(16))
        w.coordinator.becameUsable(now: at(16))
        await w.coordinator.look(now: at(16).addingTimeInterval(1.5), isClear: { true })
        XCTAssertNil(w.coordinator.presented)
        XCTAssertEqual(w.history.events.map(\.outcome), [.reminderOpened])
        w.coordinator.noteVisit(now: at(16, 15))
        XCTAssertEqual(w.routine.visits, [], "the reminder chose the time, not the person")
    }

    func testAShortcutSaysNothingAboutReminders() async throws {
        let w = try world()
        w.coordinator.opened(now: at(16))
        w.coordinator.openedOnRequest(reminder: false, now: at(16))
        XCTAssertEqual(w.history, EngagementHistory())
    }

    func testLockingTakesAnUnansweredCheckInAwayWithoutCountingIt() async throws {
        let w = try world()
        await w.open(at(16))
        w.leave(at(16, 14, 1), isLocked: true)
        XCTAssertNil(w.coordinator.presented)
        XCTAssertFalse(w.coordinator.isOnScreen)
        XCTAssertEqual(w.history.dismissalsInARow, 0)
    }

    // MARK: Answers

    private func answer(_ action: CheckInAction, _ change: @escaping (inout EngagementContext) -> Void = { _ in }, hour: Int = 14) async throws -> (World, CheckInFollowUp?) {
        let w = try world()
        w.facts.change = change
        await w.open(at(16, hour))
        XCTAssertNotNil(w.coordinator.presented)
        w.coordinator.respond(action)
        await settle(w)
        return (w, w.coordinator.didLeaveScreen())
    }

    func testAnswersOpenTheExistingScreens() async throws {
        let changed = EngagementContext.ChangedDay(day: key(14), token: "a")
        let open = EngagementContext.CatchUp(openDays: 6, firstOpenDay: key(9), isUnderWay: true)
        let month = ReviewPeriodFacts(start: DayKey(year: 2026, month: 11, day: 1)!, isMeaningful: true)
        let week = ReviewPeriodFacts(start: key(8), isMeaningful: true)
        let cases: [(CheckInAction, CheckInFollowUp?, (inout EngagementContext) -> Void)] = [
            (.addExpense, .addExpense, { _ in }),
            (.nothingSoFar, nil, { _ in }),
            (.reviewToday, .review(nil), { $0.recordsToday = 2 }),
            (.addTransaction, .addExpense, { $0.recordsToday = 2 }),
            (.reviewInbox, .inbox, { $0.inboxTokens = ["a"] }),
            (.reviewChanges, .review(key(14)), { $0.changed = changed }),
            (.catchUp, .catchUp(resume: true), { $0.catchUp = open }),
            (.importStatement, .importStatement, { $0.catchUp = open }),
            (.viewMonth, .monthlyReview, { $0.month = month }),
            (.viewWeek, .weeklyReview, { $0.week = week }),
            (.updateBalances, .balances, { $0.balancesDue = 202_612 }),
        ]
        for (action, expected, change) in cases {
            let (w, next) = try await answer(action, change)
            XCTAssertEqual(next, expected, "\(action)")
            XCTAssertNil(w.coordinator.presented)
            XCTAssertEqual(w.history.dismissalsInARow, 0, "\(action) is an answer, not a dismissal")
        }
    }

    func testAnAnsweredInboxItemIsNotBroughtUpAgain() async throws {
        let (w, _) = try await answer(.reviewInbox) { $0.inboxTokens = ["a"]; $0.recordsToday = 1 }
        w.leave(at(16, 15))
        await w.open(at(17))
        XCTAssertEqual(w.coordinator.presented?.kind, .anythingElse, "the item is still there, the question isn't")
    }

    func testClosingCountsAsADismissalAndGivesRoom() async throws {
        let w = try world()
        for day in 14...16 {
            await w.open(at(day))
            if day == 16 { XCTAssertNil(w.coordinator.presented, "two dismissals: a day in between") } else {
                XCTAssertNotNil(w.coordinator.presented)
                w.coordinator.closed()
                XCTAssertNil(w.coordinator.didLeaveScreen())
            }
            w.leave(at(day, 15))
        }
        XCTAssertEqual(w.history.dismissalsInARow, 2)
        w.coordinator.didCompleteReview(of: key(16), now: at(16, 16))
        XCTAssertEqual(w.history.dismissalsInARow, 0)
    }

    func testLaterComesBackTheSameDayInsideTheApp() async throws {
        let (w, next) = try await answer(.later) { $0.recordsToday = 2 }
        XCTAssertNil(next)
        XCTAssertEqual(w.history.snooze, CheckInSnooze(day: key(16), minute: 17 * 60, notifies: false))
        w.leave(at(16, 14, 5))
        await w.open(at(16, 16))
        XCTAssertNil(w.coordinator.presented, "not before the time")
        w.leave(at(16, 16, 5))
        await w.open(at(16, 17, 5))
        XCTAssertEqual(w.coordinator.presented?.kind, .anythingElse)
        let pending = await w.pending()
        XCTAssertTrue(pending.isEmpty, "no notification was asked for")
    }

    func testRemindMeLaterAsksForPermissionAndPlansOneNotification() async throws {
        let (w, _) = try await answer(.remindLater)
        let asked = await w.scheduler.asked
        XCTAssertEqual(asked, 1, "asked for now, because a reminder was wanted")
        let pending = await w.pending()
        XCTAssertEqual(Array(pending.keys), ["daily-tally.2026-12-16.later"])
        XCTAssertEqual(pending.values.first?.fireDate, at(16, 17))
        XCTAssertFalse(w.settings.daily.isEnabled, "one reminder, not a daily one")
        w.coordinator.didCompleteReview(of: key(16), now: at(16, 15))
        let after = await w.pending()
        XCTAssertTrue(after.isEmpty, "a reviewed day needs no reminder")
    }

    func testATappedLaterReminderDoesNotAlsoAskInTheApp() async throws {
        let w = try world(.allowed)
        await w.open(at(16))
        w.coordinator.respond(.remindLater)
        await settle(w)
        XCTAssertEqual(w.history.snooze?.minute, 17 * 60)
        w.leave(at(16, 14, 5))
        w.coordinator.opened(now: at(16, 17, 2))
        w.coordinator.openedOnRequest(reminder: true, now: at(16, 17, 2))
        w.leave(at(16, 17, 5))
        await w.open(at(16, 20))
        XCTAssertNil(w.coordinator.presented, "asked at 2 PM, reminded at 5 PM, and that is enough")
    }

    func testReviewingAnotherDayKeepsTheReminderForToday() async throws {
        let (w, _) = try await answer(.remindLater)
        w.coordinator.didCompleteReview(of: key(15), now: at(16, 15))
        let pending = await w.pending()
        XCTAssertEqual(pending.count, 1)
    }

    func testRemindMeLaterWithoutPermissionStillComesBackInTheApp() async throws {
        let w = try world(.denied)
        await w.open(at(16))
        w.coordinator.respond(.remindLater)
        await settle(w)
        XCTAssertEqual(w.history.snooze?.notifies, false)
        let asked = await w.scheduler.asked
        XCTAssertEqual(asked, 0, "a no is respected")
        w.leave(at(16, 14, 5))
        await w.open(at(16, 17))
        XCTAssertNotNil(w.coordinator.presented)
    }

    // MARK: A convenient time

    private let noon = ReminderTimes(weekday: 720)

    /// A check-in on the day before, so the suggestion gets its turn.
    private func suggestion(_ status: ReminderAuthorization = .notDetermined, grants: Bool = true) async throws -> World {
        let w = try world(status, grants: grants)
        let times = noon
        w.facts.suggestion = times
        w.facts.change = { $0.suggestedTimes = times }
        await w.open(at(15))
        w.coordinator.respond(.nothingSoFar)
        _ = w.coordinator.didLeaveScreen()
        w.leave(at(15, 15))
        await w.open(at(16))
        XCTAssertEqual(w.coordinator.presented?.kind, .smartTime)
        return w
    }

    func testEnablingSmartRemindersAsksThenPlansThem() async throws {
        let w = try await suggestion()
        let before = await w.pending()
        XCTAssertTrue(before.isEmpty)
        XCTAssertFalse(w.settings.daily.isEnabled, "a suggestion turns nothing on")
        w.coordinator.respond(.enableSmartReminders)
        await settle(w)
        XCTAssertNil(w.coordinator.presented)
        XCTAssertEqual(w.settings.timing, .smart)
        XCTAssertTrue(w.settings.learnsRoutine)
        XCTAssertEqual(w.routine.smartTime?.times, noon)
        let pending = await w.pending()
        XCTAssertNil(pending["daily-tally.2026-12-16"], "today had its check-in")
        XCTAssertEqual(pending["daily-tally.2026-12-17"]?.fireDate, at(17, 12))
    }

    func testARefusedPermissionIsExplainedAndNothingIsTurnedOn() async throws {
        let w = try await suggestion(grants: false)
        w.coordinator.respond(.enableSmartReminders)
        await settle(w)
        XCTAssertEqual(w.coordinator.notice, EngagementCoordinator.notificationsOff)
        XCTAssertNotNil(w.coordinator.presented, "it stays, to say why")
        XCTAssertEqual(w.settings.timing, .off)
        w.coordinator.closed()
        XCTAssertNil(w.coordinator.didLeaveScreen())
        XCTAssertEqual(w.history.dismissalsInARow, 0, "closing the explanation isn't a no")
    }

    func testNoThanksIsFinal() async throws {
        let w = try await suggestion()
        w.coordinator.respond(.noThanks)
        _ = w.coordinator.didLeaveScreen()
        XCTAssertFalse(w.history.isAvailable(EngagementDecisionEngine.smartTimeTopic, on: key(16).adding(days: 90)))
        XCTAssertEqual(w.settings.timing, .off)
    }

    func testAChosenTimeIsNeverMoved() async throws {
        let w = try world(.allowed)
        w.facts.suggestion = noon
        await w.coordinator.setTiming(.fixed, now: at(16))
        w.coordinator.setTime(19 * 60, weekend: nil, now: at(16))
        for day in 17...30 { w.coordinator.refreshReminders(now: at(day)) }
        XCTAssertEqual(w.settings.daily.minuteOfDay, 19 * 60)
        XCTAssertNil(w.routine.smartTime)
    }

    func testTheSmartTimeFollowsAChangedRoutineInSmallSteps() async throws {
        let w = try world(.allowed)
        w.facts.suggestion = noon
        await w.coordinator.setTiming(.smart, now: at(10))
        XCTAssertEqual(w.routine.smartTime?.times.weekday, 720, "the first one comes straight from what suits")
        w.facts.suggestion = ReminderTimes(weekday: 18 * 60)
        w.coordinator.refreshReminders(now: at(11))
        XCTAssertEqual(w.routine.smartTime?.times.weekday, 720)
        w.coordinator.refreshReminders(now: at(13))
        XCTAssertEqual(w.routine.smartTime?.times.weekday, 780)
    }

    // MARK: Planning

    func testPlanningAgainAndAgainLeavesOneReminderADay() async throws {
        let w = try world(.allowed)
        await w.coordinator.setTiming(.fixed, now: at(16))
        let first = await w.pending()
        XCTAssertEqual(first.count, 7)
        // Coming to the front many times in a row, with changes in between and nobody waiting for the one before.
        for minute in 0..<12 {
            w.coordinator.refreshReminders(now: at(16, 14, minute))
            w.coordinator.change(now: at(16, 14, minute)) { $0.daily.minuteOfDay = 19 * 60 + minute % 2 * 30 }
        }
        let last = await w.pending()
        XCTAssertEqual(Set(last.keys), Set(first.keys), "the same seven, never a second one for a day")
        XCTAssertEqual(last["daily-tally.2026-12-17"]?.fireDate, at(17, 19, 30))
    }

    func testBillRemindersAreNeverTouched() async throws {
        let w = try world(.allowed)
        let bill = BillReminderPlanner.idPrefix + "synthetic"
        await w.scheduler.keep(bill)
        await w.coordinator.setTiming(.smart, now: at(16))
        await w.open(at(16))
        w.coordinator.respond(.nothingSoFar)
        w.coordinator.pauseForAWeek(now: at(16))
        w.coordinator.resetPersonalization(now: at(16))
        w.coordinator.eraseEverything(now: at(16))
        let pending = await w.pending()
        XCTAssertNotNil(pending[bill])
    }

    func testTheSmartReminderOfADayMakesWayForItsCheckIn() async throws {
        let w = try world(.allowed)
        await w.coordinator.setTiming(.smart, now: at(16))
        let before = await w.pending()
        XCTAssertNotNil(before["daily-tally.2026-12-16"])
        w.facts.change = { $0.inboxTokens = ["a"] }
        await w.open(at(16))
        XCTAssertEqual(w.coordinator.presented?.kind, .inbox)
        let after = await w.pending()
        XCTAssertNil(after["daily-tally.2026-12-16"], "one a day")
        XCTAssertNotNil(after["daily-tally.2026-12-17"])
    }

    func testASmartReminderThatCameIsTheCheckInOfThatDay() async throws {
        let w = try world(.allowed)
        w.facts.suggestion = noon
        await w.coordinator.setTiming(.smart, now: at(16, 9))
        _ = await w.pending(now: at(16, 9))
        w.facts.change = { $0.inboxTokens = ["a"]; $0.month = ReviewPeriodFacts(start: DayKey(year: 2026, month: 11, day: 1)!, isMeaningful: false) }
        w.coordinator.refreshReminders(now: at(16, 13))
        await w.open(at(16, 13))
        XCTAssertNil(w.coordinator.presented, "one a day, and the reminder at noon was it")
        w.leave(at(16, 13, 5))
        // The month is offered once a month, so it doesn't wait for a day without a reminder.
        w.facts.change = { $0.inboxTokens = ["a"]; $0.month = ReviewPeriodFacts(start: DayKey(year: 2026, month: 11, day: 1)!, isMeaningful: true) }
        await w.open(at(16, 15))
        XCTAssertEqual(w.coordinator.presented?.kind, .monthlyReview)
    }

    func testAFixedReminderThatCameLeavesRoomForSomethingElse() async throws {
        let w = try world(.allowed)
        await w.coordinator.setTiming(.fixed, now: at(16, 9))
        w.coordinator.setTime(720, weekend: nil, now: at(16, 9))
        _ = await w.pending(now: at(16, 9))
        w.facts.change = { $0.hasReminderToday = true }
        w.coordinator.refreshReminders(now: at(16, 13))
        await w.open(at(16, 13))
        XCTAssertNil(w.coordinator.presented, "it already asked about the day")
        w.leave(at(16, 13, 5))
        w.facts.change = { $0.hasReminderToday = true; $0.inboxTokens = ["a"] }
        await w.open(at(16, 15))
        XCTAssertEqual(w.coordinator.presented?.kind, .inbox)
    }

    func testTheSameWaitingThingsAreNotInOneReminderAfterAnother() async throws {
        let w = try world(.allowed)
        w.reminders.highlights = { [defaults = w.defaults] now, _ in
            let topic = "inbox-a"
            let isNew = EngagementStore(defaults: defaults).history.isAvailable(topic, on: DayKey(now, calendar: Self.chicago))
            return ReminderHighlights(today: isNew ? .inbox : nil, todayTopics: isNew ? [topic] : [])
        }
        await w.coordinator.setTiming(.fixed, now: at(16, 9))
        var kinds: [CheckInKind?] = []
        for day in 16...20 {
            let pending = await w.pending(now: at(day, 9))
            kinds.append(pending.keys.first { DailyReminderPlanner.day(in: $0) == key(day) }.flatMap(DailyReminderPlanner.kind(in:)))
        }
        XCTAssertEqual(kinds, [.inbox, nil, .inbox, nil, nil], "twice at most, never two days in a row")
    }

    func testAReminderThatCannotAppearDoesNotReplaceTheCheckIn() async throws {
        for (status, expected) in [(ReminderAuthorization.denied, CheckInKind.nothingYet as CheckInKind?), (.allowed, nil)] {
            let w = try world(status)
            w.facts.change = { $0.hasReminderToday = true }
            await w.open(at(16))
            XCTAssertEqual(w.coordinator.presented?.kind, expected, "\(status)")
        }
    }

    func testRemindersThatCannotAppearAreNotCounted() async throws {
        let w = try world(.allowed)
        await w.coordinator.setTiming(.smart, now: at(16, 9))
        _ = await w.pending(now: at(16, 9))
        XCTAssertEqual(w.history.planned?.count, 7)
        await w.scheduler.set(.denied)
        _ = await w.pending(now: at(16, 10))
        XCTAssertNil(w.history.planned)
        _ = await w.pending(now: at(18, 10))
        XCTAssertNil(w.history.lastReminder)
    }

    // MARK: Choices

    func testTurningRemindersOnNeedsPermission() async throws {
        let w = try world(grants: false)
        let isOn = await w.coordinator.setTiming(.fixed, now: at(16))
        XCTAssertFalse(isOn)
        XCTAssertEqual(w.settings.timing, .off)
        await w.open(at(16))
        XCTAssertNotNil(w.coordinator.presented, "check-ins inside the app don't depend on it")
    }

    func testLearningOffKeepsTheReminderWhereItIs() async throws {
        let w = try world(.allowed)
        w.facts.suggestion = noon
        await w.coordinator.setTiming(.smart, now: at(16))
        w.coordinator.opened(now: at(16))
        w.coordinator.becameUsable(now: at(16))
        w.coordinator.noteVisit(now: at(16, 14, 1))
        XCTAssertEqual(w.routine.visits, [RoutineObservation(day: key(16), minute: 14 * 60, kind: .opened)])
        w.coordinator.change(now: at(16)) { $0.learnsRoutine = false }
        XCTAssertEqual(w.settings.timing, .fixed)
        XCTAssertEqual(w.settings.daily.minuteOfDay, 720)
        XCTAssertEqual(w.routine, LearnedRoutine(since: key(16)), "what was learned is gone")
    }

    func testNothingAboutOpeningIsKeptWithoutLearning() async throws {
        let w = try world()
        w.coordinator.opened(now: at(16))
        w.coordinator.becameUsable(now: at(16))
        w.coordinator.noteVisit(now: at(16, 14, 1))
        XCTAssertEqual(w.routine, LearnedRoutine())
    }

    func testInAppOnlyAndAReminderReplaceEachOther() async throws {
        let w = try world(.allowed)
        await w.coordinator.setTiming(.fixed, now: at(16))
        w.coordinator.change(now: at(16)) { $0.frequency = .inAppOnly }
        XCTAssertEqual(w.settings.timing, .off)
        await w.coordinator.setTiming(.fixed, now: at(16))
        XCTAssertEqual(w.settings.timing, .fixed)
        XCTAssertEqual(w.settings.frequency, .adaptive)
    }

    func testPausingAndResuming() async throws {
        let w = try world(.allowed)
        await w.coordinator.setTiming(.fixed, now: at(16))
        w.coordinator.pauseForAWeek(now: at(16))
        XCTAssertEqual(w.settings.daily.pausedThrough, key(22), "seven days with today")
        await w.open(at(16))
        XCTAssertNil(w.coordinator.presented)
        let paused = await w.pending()
        XCTAssertTrue(paused.isEmpty)
        w.coordinator.resume(now: at(16))
        let resumed = await w.pending()
        XCTAssertEqual(resumed.count, 7)
    }

    func testResetsAndDeleteAllDataLeaveNothingBehind() async throws {
        let w = try await suggestion()
        w.coordinator.respond(.enableSmartReminders)
        await settle(w)
        w.coordinator.resetRoutine(now: at(16))
        XCTAssertEqual(w.routine, LearnedRoutine(since: key(16)))
        XCTAssertEqual(w.settings.timing, .smart, "the choice stays, the times are learned again")
        w.coordinator.resetPersonalization(now: at(16))
        XCTAssertEqual(w.history, EngagementHistory())
        XCTAssertEqual(w.settings.timing, .fixed, "the reminder's own switch stays")
        w.coordinator.eraseEverything(now: at(16))
        let keys = EngagementSettings.keys + [EngagementStore.historyKey, EngagementStore.routineKey]
        for key in keys { XCTAssertNil(w.defaults.object(forKey: key), key) }
        // A reminder that is on is planned again. Its coming times are all there is.
        _ = await w.pending()
        var expected = EngagementHistory()
        expected.plan(w.history.planned ?? [])
        XCTAssertEqual(w.history, expected)
        XCTAssertEqual(w.history.planned?.contains { $0.kind != nil || !$0.topics.isEmpty }, false)
    }

    func testAnOpenedStoryIsNotOfferedAgain() async throws {
        let w = try world()
        let november = ReviewPeriodFacts(start: DayKey(year: 2026, month: 11, day: 1)!, isMeaningful: true)
        w.facts.change = { $0.month = november }
        w.coordinator.didOpenStory(.month, start: november.start, now: at(1))
        await w.open(at(2))
        XCTAssertEqual(w.coordinator.presented?.kind, .nothingYet)
    }
}
