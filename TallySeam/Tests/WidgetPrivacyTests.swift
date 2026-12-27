import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// The rules of Settings > Widgets > Widget Privacy, without records: which level counts, what a glance may hold then, and
/// what the widgets say with it. Synthetic data only.
final class WidgetPrivacyRulesTests: XCTestCase {
    private var suites: [String] = []

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        suites = []
        super.tearDown()
    }

    private func defaults() throws -> UserDefaults {
        let name = "widget-privacy-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))!
    }

    /// Everything there is, for Wednesday, March 10.
    private func full(_ level: WidgetPrivacyLevel = .amounts, status: String = "onTrack", tenths: Int = 3) -> TallyGlance {
        var g = TallyGlance(generatedAt: at(3, 10), day: "2027-03-10", appLockOn: false, amountsShown: level == .amounts,
                            allowance: .init(currencyCode: "USD", status: status, daysLeft: 22, leftTodayMinorUnits: 98_765, dailyAllowanceMinorUnits: 123_457,
                                             spentTenths: tenths),
                            rings: RingsFace.sampleRings, inboxCount: 3, privacy: level)
        g.lockScreen = .progress
        g.review = .init(state: .open, streak: 6)
        g.outlook = .init(billsDue: 2, billsLate: 1, nextDueInDays: 3, renewals: 1, statementExpected: true)
        g.budget = .init(spentTenths: 4, isOver: false, leftMinorUnits: 765_432, currencyCode: "USD")
        g.upcoming = [TallyGlance.Day(day: "2027-03-11", allowance: g.allowance, rings: g.rings, review: g.review, outlook: g.outlook, budget: g.budget)]
        return g
    }

    private func resolve(_ lock: AppLockPreference, _ level: WidgetPrivacyLevel, locked: WidgetPrivacyLevel? = nil, hides: Bool = false,
                         hidden: Set<GlanceDetail> = [], lockScreen: Bool = false) -> GlancePrivacy {
        .resolve(lock: lock, level: level, levelWithLock: locked, hidesAmountsInApp: hides, hidden: hidden, lockScreenShowsProgress: lockScreen)
    }

    // MARK: Which level counts

    func testEveryLevelWithTheAppLockOffIsWhatWasChosen() {
        for level in WidgetPrivacyLevel.allCases {
            let p = resolve(.off, level)
            XCTAssertEqual(p.level, level)
            XCTAssertNil(p.limit)
            XCTAssertFalse(p.lockIsOn)
            XCTAssertEqual(p.lockScreen, .maximum, "the Lock Screen is a choice of its own")
        }
    }

    func testTheAppLockTakesEverythingAwayUntilItIsChosenAgain() {
        for level in WidgetPrivacyLevel.allCases {
            let p = resolve(.on, level, lockScreen: true)
            XCTAssertEqual(p.level, .maximum, "\(level)")
            XCTAssertEqual(p.limit, .appLock)
            XCTAssertEqual(p.lockScreen, .maximum)
            XCTAssertFalse(p.showsProgress || p.showsCounts || p.showsStatus || p.showsAmounts)
        }
    }

    func testNoAmountIsEverShownWithTheAppLockOn() {
        for level in WidgetPrivacyLevel.allCases {
            for locked in WidgetPrivacyLevel.allCases {
                let p = resolve(.on, level, locked: locked)
                XCTAssertEqual(p.level, min(locked, .status))
                XCTAssertFalse(p.showsAmounts)
                XCTAssertEqual(p.limit == .amountsNeedNoLock, level == .amounts)
            }
        }
    }

    func testSettingsThatCannotBeReadMeanActionsOnly() {
        for level in WidgetPrivacyLevel.allCases {
            for locked in [nil] + WidgetPrivacyLevel.allCases.map(Optional.some) {
                let p = resolve(.unreadable, level, locked: locked, lockScreen: true)
                XCTAssertEqual(p.level, .maximum)
                XCTAssertEqual(p.limit, .unreadable)
                XCTAssertEqual(p.lockScreen, .maximum)
            }
        }
    }

    func testAmountsHiddenInTheAppLeaveTheStatus() {
        for level in WidgetPrivacyLevel.allCases {
            let p = resolve(.off, level, hides: true)
            XCTAssertEqual(p.level, min(level, .status))
            XCTAssertEqual(p.limit, level == .amounts ? .amountsHiddenInApp : nil)
        }
    }

    func testTheLockScreenNeverShowsMoreThanProgress() {
        for level in WidgetPrivacyLevel.allCases {
            XCTAssertEqual(resolve(.off, level, lockScreen: true).lockScreen, min(level, .progress))
            XCTAssertEqual(resolve(.on, level, locked: level, lockScreen: true).lockScreen, min(level, .progress))
        }
    }

    // MARK: The choice itself

    func testANewIPhoneStartsWithoutMoney() throws {
        for scope in GlancePrivacyChoice.Scope.allCases {
            let choice = GlancePrivacyChoice(scope: scope, defaults: try defaults())
            XCTAssertEqual(choice.level, .progress)
            XCTAssertNil(choice.levelWithLock)
            XCTAssertTrue(choice.hidden.isEmpty)
        }
    }

    func testAChoiceMadeWithoutTheLockNeverCountsWithIt() throws {
        let choice = GlancePrivacyChoice(scope: .widgets, defaults: try defaults())
        for level in WidgetPrivacyLevel.allCases {
            choice.choose(level, lockIsOn: false)
            XCTAssertEqual(choice.level, level)
            XCTAssertNil(choice.levelWithLock)
            XCTAssertEqual(GlancePrivacy.resolve(lock: .on, choice: choice, display: DisplayPrivacy(defaults: choice.defaults)).level, .maximum)
        }
    }

    func testALaterChoiceWithoutTheLockCanOnlyMakeTheOtherStricter() throws {
        let choice = GlancePrivacyChoice(scope: .widgets, defaults: try defaults())
        choice.choose(.status, lockIsOn: true)
        XCTAssertEqual(choice.level, .status)
        choice.choose(.amounts, lockIsOn: false)
        XCTAssertEqual(choice.levelWithLock, .status, "not amounts")
        choice.choose(.progress, lockIsOn: false)
        XCTAssertEqual(choice.levelWithLock, .progress)
        choice.choose(.amounts, lockIsOn: false)
        XCTAssertEqual(choice.levelWithLock, .progress, "and never back up")
    }

    func testAmountsAskedForWithTheLockOnBecomeTheStatus() throws {
        let choice = GlancePrivacyChoice(scope: .widgets, defaults: try defaults())
        choice.choose(.amounts, lockIsOn: true)
        XCTAssertEqual(choice.level, .status)
        XCTAssertEqual(choice.levelWithLock, .status)
    }

    func testTheEarlierSwitchIsStillFollowed() throws {
        for scope in GlancePrivacyChoice.Scope.allCases {
            let d = try defaults()
            d.set(true, forKey: "\(scope.rawValue).showAmounts")
            let choice = GlancePrivacyChoice(scope: scope, defaults: d)
            XCTAssertEqual(choice.level, .amounts, "chosen in an earlier version")
            XCTAssertNil(choice.levelWithLock, "but never with the app lock")
            choice.choose(.progress, lockIsOn: false)
            XCTAssertEqual(choice.level, .progress, "and forgotten with the first new choice")
        }
    }

    func testADamagedChoiceIsTheStrictest() throws {
        for value in [9, -1, "amounts", Data([1])] as [Any] {
            let d = try defaults()
            d.set(value, forKey: GlancePrivacyChoice.levelKey(.widgets))
            d.set(value, forKey: GlancePrivacyChoice.lockedLevelKey(.widgets))
            XCTAssertEqual(GlancePrivacyChoice(scope: .widgets, defaults: d).level, .maximum, "\(value)")
            XCTAssertEqual(GlancePrivacyChoice(scope: .widgets, defaults: d).levelWithLock, .maximum, "\(value)")
        }
        let unknown = try JSONDecoder().decode([WidgetPrivacyLevel].self, from: Data("[7]".utf8))
        XCTAssertEqual(unknown, [.maximum])
    }

    func testTheWatchAndTheWidgetsAreChosenApart() throws {
        let d = try defaults()
        let widgets = GlancePrivacyChoice(scope: .widgets, defaults: d), watch = GlancePrivacyChoice(scope: .watch, defaults: d)
        widgets.choose(.amounts, lockIsOn: false)
        widgets.set(.counts, hidden: true)
        XCTAssertEqual(watch.level, .progress)
        XCTAssertFalse(watch.hides(.counts))
        watch.choose(.maximum, lockIsOn: true)
        XCTAssertEqual(widgets.level, .amounts)
        XCTAssertNil(widgets.levelWithLock)
        watch.reset()
        XCTAssertEqual(widgets.level, .amounts)
        XCTAssertTrue(widgets.hides(.counts))
    }

    func testEveryChoiceIsAnnouncedAndResetStartsOver() throws {
        let preferences = WidgetPreferences(defaults: try defaults())
        for change in [{ preferences.privacy.choose(.status, lockIsOn: true) }, { preferences.privacy.set(.messages, hidden: true) },
                       { preferences.setLockScreenShowsProgress(true) }, { preferences.setQuickAction(.scanReceipt) }, { preferences.reset() }] {
            let told = expectation(forNotification: GlancePrivacyChoice.didChange, object: nil)
            change()
            wait(for: [told], timeout: 1)
        }
        XCTAssertEqual(preferences.privacy.level, .progress)
        XCTAssertNil(preferences.privacy.levelWithLock)
        XCTAssertTrue(preferences.privacy.hidden.isEmpty)
        XCTAssertFalse(preferences.lockScreenShowsProgress)
        XCTAssertEqual(preferences.quickAction, .addExpense)
    }

    // MARK: What a glance holds

    private static let amountKeys = ["leftTodayMinorUnits", "dailyAllowanceMinorUnits", "leftMinorUnits", "98765", "123457", "765432"]
    private static let statusKeys = ["\"allowance\"", "\"budget\"", "\"outlook\"", "onTrack", "spentTenths", "daysLeft", "USD"]
    private static let progressKeys = ["\"review\"", "dailyReview", "streak", "completed"]

    private func json(_ glance: TallyGlance) throws -> String { String(decoding: try JSONEncoder().encode(glance), as: UTF8.self) }

    func testWhatALevelDoesNotAllowIsNotWritten() throws {
        for level in WidgetPrivacyLevel.allCases {
            let text = try json(full().limited(to: level))
            func check(_ keys: [String], from needed: WidgetPrivacyLevel) {
                for key in keys { XCTAssertEqual(text.contains(key), level >= needed, "\(key) at \(level)") }
            }
            check(Self.progressKeys + ["\"inboxCount\"", "\"upcoming\""], from: .progress)
            check(Self.statusKeys, from: .status)
            check(Self.amountKeys, from: .amounts)
        }
    }

    func testActionsOnlyHoldsNothingAboutThePerson() throws {
        var g = full()
        g.quickAction = "scanReceipt"
        let kept = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(g.limited(to: .maximum))) as? [String: Any])
        XCTAssertEqual(Set(kept.keys), ["version", "generatedAt", "day", "appLockOn", "amountsShown", "rings", "privacy", "quickAction"])
        XCTAssertEqual((kept["rings"] as? [Any])?.count, 0)
        XCTAssertEqual(kept["privacy"] as? Int, 0)
        XCTAssertEqual(kept["appLockOn"] as? Bool, false, "it isn't said that there is a lock either")
    }

    func testALimitOnlyEverTakesAway() {
        for level in WidgetPrivacyLevel.allCases {
            for cap in WidgetPrivacyLevel.allCases {
                XCTAssertEqual(full(level).limited(to: cap).level, min(level, cap))
                XCTAssertEqual(full(level).limited(to: cap).limited(to: .amounts), full(level).limited(to: cap), "nothing comes back")
            }
        }
    }

    func testAFileThatContradictsItselfIsReadTheStrictWay() {
        var g = full()
        g.lockIsOn = true
        XCTAssertEqual(g.applyingPrivacyRules().level, .status, "never an amount with the app lock on")
        XCTAssertNil(g.applyingPrivacyRules().allowance?.leftTodayMinorUnits)
        g = full()
        g.amountsShown = false
        XCTAssertNil(g.applyingPrivacyRules().budget?.leftMinorUnits)
        g = full(.progress)
        g.amountsShown = true
        XCTAssertNil(g.applyingPrivacyRules().allowance)
        g = full()
        g.appLockOn = true
        XCTAssertEqual(g.applyingPrivacyRules().level, .maximum)
        XCTAssertNil(g.applyingPrivacyRules().upcoming)
        g = full()
        g.lockScreen = .amounts
        XCTAssertEqual(g.applyingPrivacyRules().lockScreen, .progress)
    }

    func testWhatIsSwitchedOffIsNotWrittenEither() throws {
        for (detail, keys) in [(GlanceDetail.progress, Self.progressKeys), (.status, Self.statusKeys + Self.amountKeys), (.counts, ["\"inboxCount\""])] {
            var g = full()
            g.hidden = [detail]
            let text = try json(g.applyingPrivacyRules())
            for key in keys { XCTAssertFalse(text.contains(key), "\(key) without \(detail)") }
        }
        var g = full()
        g.hidden = GlanceDetail.allCases
        XCTAssertEqual(AllowanceFace(.ready(g.applyingPrivacyRules())).headline, "See today's allowance")
        XCTAssertEqual(RingsFace(.ready(g.applyingPrivacyRules())).headline, "Open Tally Rings")
        XCTAssertEqual(ActionFace.inbox(.ready(g.applyingPrivacyRules())).headline, "Open Inbox")
    }

    func testAWidgetOnTheLockScreenGetsOnlyWhatWasAllowedThere() {
        XCTAssertEqual(full().forWidget(onLockScreen: true).level, .progress)
        XCTAssertEqual(full().forWidget(onLockScreen: false).level, .amounts)
        var g = full()
        g.lockScreen = nil
        XCTAssertEqual(g.forWidget(onLockScreen: true).level, .maximum)
        XCTAssertEqual(full().forWidget(limitedTo: .progress, onLockScreen: false).level, .progress, "a single widget can be stricter")
        XCTAssertEqual(full(.progress).forWidget(limitedTo: .amounts, onLockScreen: false).level, .progress, "and never looser")
        XCTAssertEqual(full().forWidget(limitedTo: .maximum, onLockScreen: true).level, .maximum)
    }

    // MARK: What is said, seen and read aloud

    private func words(_ state: GlanceState, at date: Date) -> [String] {
        let a = AllowanceFace(state), r = RingsFace(state)
        let faces = [ActionFace.today(state, at: date, calendar: calendar), .upcoming(state), .inbox(state)]
        return [a.headline, a.short, a.detail, a.amount, a.perDay, a.spoken, a.spokenWithBudget, a.budget?.headline, a.budget?.amount,
                r.headline, r.short, r.detail, r.spoken].compactMap { $0 }
            + faces.flatMap { f in [f.headline, f.detail, f.short, f.spoken, f.action].compactMap { $0 } + f.lines.map(\.text) }
    }

    private func hours() -> [Date] { [at(3, 10, 8), at(3, 10, 14), at(3, 10, 20)] }

    func testActionsOnlySaysNothingAnywhere() {
        for state in [GlanceState.actionsOnly, .at(at(3, 10), glance: full().limited(to: .maximum), isAvailable: true, calendar: calendar)] {
            XCTAssertEqual(state, .actionsOnly)
            for text in hours().flatMap({ words(state, at: $0) }) + WidgetAction.allCases.flatMap({ [$0.title, $0.sentence, $0.hint] }) {
                XCTAssertNil(text.rangeOfCharacter(from: .decimalDigits), text)
                XCTAssertNil(text.range(of: "%|\\$|on track|over|used|waiting|due|caught up|locked", options: [.regularExpression, .caseInsensitive]), text)
            }
        }
    }

    func testProgressSaysNothingAboutMoney() {
        for status in ["onTrack", "overToday", "budgetUsedUp"] {
            let state = GlanceState.ready(full(status: status, tenths: 10).limited(to: .progress))
            for text in hours().flatMap({ words(state, at: $0) }) {
                XCTAssertNil(text.range(of: "%|\\$|on track|over today|used up|limit|reached|budget|bills? (is|are|coming)|renew", options: [.regularExpression, .caseInsensitive]), text)
            }
        }
        let face = AllowanceFace(.ready(full().limited(to: .progress)))
        XCTAssertEqual(face.daysLeft, 22)
        XCTAssertNil(face.barShare)
        XCTAssertNil(face.budget)
        XCTAssertEqual(face.tone, .quiet, "no colour gives it away")
    }

    func testTheStatusHasNoAmount() {
        for status in ["onTrack", "overToday", "budgetUsedUp"] {
            let state = GlanceState.ready(full(status: status).limited(to: .status))
            for text in hours().flatMap({ words(state, at: $0) }) {
                XCTAssertNil(text.range(of: "\\$|USD|987|1,234|7,654", options: .regularExpression), text)
            }
            XCTAssertNil(AllowanceFace(state).spentShare, "a precise bar could be turned back into an amount")
        }
    }

    func testTheStatusWordsAreHonest() {
        func headline(_ status: String, _ tenths: Int) -> String { AllowanceFace(.ready(full(.status, status: status, tenths: tenths))).headline }
        XCTAssertEqual(headline("onTrack", 0), "On track today")
        XCTAssertEqual(headline("onTrack", 7), "On track today")
        XCTAssertEqual(headline("onTrack", 8), "Getting close to today's limit")
        XCTAssertEqual(headline("onTrack", 10), "Today's allowance has been reached")
        XCTAssertEqual(headline("overToday", 10), "Over today's allowance")
        XCTAssertEqual(headline("budgetUsedUp", 0), "Budget used up")
        var g = full(.status)
        g.allowanceUnavailable = true
        XCTAssertEqual(AllowanceFace(.ready(g.applyingPrivacyRules())).headline, GlanceMessage.allowanceUnavailable, "never on track without knowing it")
        XCTAssertNil(g.applyingPrivacyRules().budget)
    }

    func testAmountsAreTheThreeThatWereChosen() {
        let face = AllowanceFace(.ready(full()))
        XCTAssertEqual(face.amount, GlanceMoney.text(98_765, "USD"))
        XCTAssertEqual(face.perDay, "\(GlanceMoney.text(123_457, "USD")) a day")
        XCTAssertEqual(face.budget?.amount, GlanceMoney.text(765_432, "USD"))
        let covered = AllowanceFace(.ready(full()), isCovered: true)
        XCTAssertNil(covered.amount)
        XCTAssertNil(covered.budget)
        XCTAssertFalse(covered.spokenWithBudget.contains("$"))
    }

    // MARK: The words of the day

    private func today(_ date: Date, _ change: (inout TallyGlance) -> Void = { _ in }) -> ActionFace {
        var g = full(.progress).applyingPrivacyRules()
        g.day = TallyGlance.dayString(for: date, calendar: calendar)
        change(&g)
        return .today(.ready(g), at: date, calendar: calendar)
    }

    func testTheWordsFollowTheTimeOfDay() {
        XCTAssertEqual(today(at(3, 10, 8)).headline, "Good morning")
        XCTAssertEqual(today(at(3, 13, 8)).headline, "Enjoy your weekend", "a Saturday")
        XCTAssertEqual(today(at(3, 10, 12)).headline, "Anything to add so far?")
        XCTAssertEqual(today(at(3, 10, 18)).headline, "Ready to review today?")
        XCTAssertEqual(today(at(3, 30, 9)).headline, "2 days left this month")
        XCTAssertEqual(today(at(3, 31, 9)).headline, "Last day of the month")
        XCTAssertEqual(today(at(3, 10, 8)) { $0.hidden = [.messages] }.headline, "Review today")
    }

    func testWhatIsKnownComesBeforeAGreeting() {
        XCTAssertEqual(today(at(3, 10, 8)) { $0.review?.state = .changed }.headline, "Today changed since your review")
        let month = today(at(3, 1, 8)) { $0.review?.ready = .month }
        XCTAssertEqual(month.headline, "Your monthly review is ready")
        XCTAssertEqual(month.link, .monthlyReview)
        XCTAssertEqual(today(at(3, 10, 8)) { $0.review?.ready = .week }.link, .weeklyReview)
        let done = today(at(3, 10, 20)) { $0.review?.state = .reviewed; $0.inboxCount = 0 }
        XCTAssertEqual(done.headline, "Today's review is complete")
        XCTAssertEqual(done.detail, "All caught up.")
        XCTAssertNil(today(at(3, 10, 20)) { $0.review?.state = .reviewed; $0.inboxCount = nil }.detail, "not known, so not said")
        XCTAssertEqual(today(at(3, 10, 20)) { $0.review?.state = .reviewed; $0.inboxCount = 1 }.detail, "1 item waiting for review")
        XCTAssertTrue(today(at(3, 10, 8)).lines.contains { $0.text == "6 days reviewed in a row" })
        XCTAssertFalse(today(at(3, 10, 8)) { $0.review?.streak = 1 }.lines.contains { $0.symbol == "flame.fill" })
    }

    func testUpcomingCountsAndNeverNames() {
        func face(_ o: TallyGlance.Outlook) -> ActionFace {
            var g = full(.status)
            g.outlook = o
            return .upcoming(.ready(g.applyingPrivacyRules()))
        }
        XCTAssertEqual(face(.init(billsDue: 0, billsLate: 0, renewals: 0, statementExpected: false)).headline, "Nothing due in the next 7 days")
        let two = face(.init(billsDue: 2, billsLate: 0, nextDueInDays: 1, renewals: 1, statementExpected: false))
        XCTAssertEqual(two.headline, "2 bills coming up")
        XCTAssertEqual(two.detail, "The next one is due tomorrow")
        XCTAssertEqual(two.lines.map(\.text), ["1 subscription renews soon"])
        XCTAssertEqual(face(.init(billsDue: 0, billsLate: 1, renewals: 0, statementExpected: false)).headline, "1 bill is past the due date")
        let statement = face(.init(billsDue: 0, billsLate: 0, renewals: 0, statementExpected: true))
        XCTAssertEqual(statement.headline, "You may have a statement to import", "TallySeam can't know what the bank did")
        XCTAssertEqual(statement.link, .importStatement)
    }

    func testTheInboxSaysAllCaughtUpOnlyWhenItKnows() {
        func face(_ count: Int?, _ level: WidgetPrivacyLevel = .progress) -> ActionFace {
            var g = full(level)
            g.inboxCount = count
            return .inbox(.at(at(3, 10), glance: g, isAvailable: true, calendar: calendar))
        }
        XCTAssertEqual(face(0).headline, "All caught up")
        XCTAssertEqual(face(1).headline, "1 item waiting")
        XCTAssertEqual(face(3).headline, "3 items waiting")
        XCTAssertEqual(face(nil).headline, "Open Inbox")
        XCTAssertEqual(face(3, .maximum).headline, "Open Inbox")
        for count in [nil, 0, 3] { XCTAssertEqual(face(count).link, .inbox) }
    }

    // MARK: Moments

    func testTheTodayWidgetChangesWithTheDayAndTheOthersOnlyAtMidnight() {
        let g = full(.status)
        let quiet = GlanceTimeline.plan(glance: g, isAvailable: true, now: at(3, 10, 9), calendar: calendar)
        XCTAssertEqual(quiet.moments.map(\.date), [at(3, 10, 9), at(3, 11, 0), at(3, 12, 0)])
        let lively = GlanceTimeline.plan(glance: g, isAvailable: true, now: at(3, 10, 13), calendar: calendar, followsTheDay: true)
        XCTAssertEqual(lively.moments.map(\.date), [at(3, 10, 13), at(3, 10, 18), at(3, 11, 0), at(3, 11, 12), at(3, 11, 18), at(3, 12, 0)])
        XCTAssertEqual(lively.moments.last?.state, .outOfDate)
        XCTAssertEqual(GlanceTimeline.plan(glance: g.limited(to: .maximum), isAvailable: true, now: at(3, 10, 9), calendar: calendar, followsTheDay: true).moments.count, 1,
                       "buttons never change")
    }

    func testDaysLeftComeFromTheCalendar() {
        for (day, left) in [("2027-02-28", 1), ("2028-02-28", 2), ("2027-03-01", 31), ("2027-04-30", 1)] {
            var g = full()
            g.day = day
            XCTAssertEqual(g.daysLeftInMonth, left, day)
        }
        for day in ["", "2027-02-30", "2027-13-01", "x"] {
            var g = full()
            g.day = day
            XCTAssertNil(g.daysLeftInMonth, day)
        }
    }

    // MARK: Actions

    @MainActor
    func testEveryActionOpensItsScreenAndRecordsNothing() {
        let expected: [WidgetAction: AppShortcutDestination] = [.addExpense: .addExpense, .addIncome: .addIncome, .scanReceipt: .scanReceipt, .reviewToday: .dailyTally,
                                                                .openInbox: .inbox, .openAllowance: .allowance, .openRings: .rings]
        for action in WidgetAction.allCases {
            let router = AppShortcutRouter()
            XCTAssertTrue(ScreenEntryPoints.open(action.link.url, router: router))
            XCTAssertEqual(router.pending, expected[action], "\(action): it waits there until TallySeam is unlocked")
        }
        XCTAssertNil(expected[.openApp])
        XCTAssertEqual(WidgetAction.four, [.addExpense, .addIncome, .scanReceipt, .reviewToday])
    }

    @MainActor
    func testEveryLinkOfAFaceLeadsSomewhere() {
        for link in WidgetLink.allCases {
            let router = AppShortcutRouter()
            XCTAssertTrue(ScreenEntryPoints.open(link.url, router: router))
            XCTAssertEqual(router.pending == nil, link == .app, link.rawValue)
        }
    }

    func testTheQuickActionFollowsSettingsAtEveryLevel() {
        for level in WidgetPrivacyLevel.allCases {
            var g = full()
            g.quickAction = "openRings"
            XCTAssertEqual(WidgetAction.chosen(in: g.limited(to: level)), .openRings)
        }
        var g = full()
        g.quickAction = "eraseEverything"
        XCTAssertEqual(WidgetAction.chosen(in: g), .addExpense)
        XCTAssertEqual(WidgetAction.chosen(in: nil), .addExpense)
    }

    // MARK: Apple Watch

    func testTheWatchShowsOnlyWhatItsLevelAllows() {
        XCTAssertEqual(WatchHome.current(full().limited(to: .maximum), today: "2027-03-10"), .actionsOnly)
        XCTAssertEqual(WatchHome.current(full().limited(to: .maximum), today: "2030-01-01"), .actionsOnly, "on any day")
        guard case .today(let progress) = WatchHome.current(full().limited(to: .progress), today: "2027-03-10") else { return XCTFail("today") }
        XCTAssertNil(progress.allowance)
        XCTAssertFalse(progress.showsStatus)
        XCTAssertEqual(WatchHome.current(full(), today: "2027-03-14"), .outOfDate)
        XCTAssertEqual(WatchHome.current(nil, today: "2027-03-10"), .empty)
    }

    func testAStricterCopyReplacesTheOneOnTheWatch() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "WidgetPrivacy-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TallyGlanceStore(folder: folder)
        var keeper = WatchGlanceKeeper(store: store)
        XCTAssertTrue(keeper.receive(full()))
        XCTAssertTrue(try String(contentsOf: folder.appending(path: TallyGlanceStore.fileName), encoding: .utf8).contains("98765"))
        for level in [WidgetPrivacyLevel.status, .progress, .maximum] {
            XCTAssertTrue(keeper.receive(full().limited(to: level)), "the complications are drawn again")
            XCTAssertFalse(try String(contentsOf: folder.appending(path: TallyGlanceStore.fileName), encoding: .utf8).contains("98765"))
            XCTAssertEqual(WatchGlanceKeeper(store: store).glance?.level, level, "also after a restart")
        }
    }

    // MARK: Examples

    @MainActor
    func testTheExamplesAreWhatTheirLevelShows() {
        for level in WidgetPrivacyLevel.allCases {
            let g = TallyGlance.example(of: level, now: at(3, 10), calendar: calendar)
            XCTAssertEqual(g.level, level)
            XCTAssertEqual(AllowanceFace(.ready(g)).amount != nil, level == .amounts)
        }
    }

    func testAFullFileIsStillSmall() throws {
        var g = full()
        g.upcoming = Array(repeating: g.upcoming![0], count: TallyGlance.upcomingDays)
        XCTAssertLessThan(try JSONEncoder().encode(g).count, TallyGlanceStore.maximumBytes / 2)
    }
}
