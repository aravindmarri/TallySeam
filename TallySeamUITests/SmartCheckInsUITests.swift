import XCTest

/// Smart Check-Ins on a Debug build with synthetic demo data: what appears on Home and when, where each answer leads, the
/// monthly review, the settings, hidden amounts, the app lock and a real iOS notification. Every step also takes its
/// picture (`sc-…`). The states come from TallySeam/App/ScreenshotDemoCheckIns.swift; the day's records and the clock of
/// what is shown are fixed there. Run by hand through .github/workflows/ui-audit.yml (suite: visual).
final class SmartCheckInsUITests: XCTestCase {
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let dark = ["--tallyseam-screenshots-dark"]
    private static let keepPrivacy = ["--tallyseam-screenshots-keep-privacy"]

    override func setUpWithError() throws { continueAfterFailure = true }

    // MARK: Check-ins

    /// Without a reason Home is just Home.
    @MainActor func testHomeStaysQuietWithoutAReason() throws {
        let app = launch(nil)
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 90))
        settle(5)
        XCTAssertFalse(title(in: app).exists, "Nothing to ask, so nothing is asked.")
        capture("sc-02-home", app)
    }

    /// One headline, one sentence, at most three answers of a comfortable size, and never an amount.
    @MainActor func testEachCheckInSaysOneThingAndLeavesWithoutATrace() throws {
        for shown in Self.checkIns {
            let app = launch(shown.state)
            guard appears(shown, in: app) else { continue }
            let screen = app.windows.firstMatch.frame
            let buttons = shown.answers.map { element("checkIn.\($0)", in: app) } + [element("checkIn.close", in: app)]
            for b in buttons {
                XCTAssertTrue(b.exists && b.isHittable, "\(shown.state): \(b)")
                XCTAssertGreaterThanOrEqual(b.frame.height.rounded(), 44, "\(shown.state): \(b.label)")
                XCTAssertGreaterThanOrEqual(b.frame.width.rounded(), 44, "\(shown.state): \(b.label)")
                XCTAssertTrue(screen.contains(b.frame), "\(shown.state): \(b.label) is inside the screen.")
            }
            for (i, b) in buttons.enumerated() {
                for other in buttons[(i + 1)...] { XCTAssertTrue(b.frame.insetBy(dx: 1, dy: 1).intersection(other.frame).isNull, "\(shown.state): they never overlap.") }
            }
            let words = app.staticTexts.allElementsBoundByIndex.filter(\.isHittable).map(\.label).joined(separator: "\n")
            for amount in ["$", "€", ".00"] { XCTAssertFalse(words.contains(amount), "\(shown.state): \(words)") }
            capture("sc-\(shown.picture)", app)
            if shown.state == "dailyEmpty" { captureForTheDevice("daily-check-in", app) }

            element("checkIn.close", in: app).tap()
            XCTAssertTrue(gone(title(in: app)), "\(shown.state): closed.")
            settle(4)
            XCTAssertFalse(title(in: app).exists, "\(shown.state): nothing follows it.")
            XCTAssertTrue(app.navigationBars["Home"].exists, "\(shown.state): still on Home.")
        }
    }

    /// Each main answer opens the screen that was there before, not a copy of it.
    @MainActor func testAnswersOpenTheirScreens() throws {
        let journeys: [(state: String, answer: String, arrives: @MainActor (XCUIApplication) -> XCUIElement, picture: String)] = [
            ("dailyEmpty", "addExpense", { $0.textFields["quickAdd.amount"].firstMatch }, "add-expense"),
            ("dailySome", "reviewToday", { $0.navigationBars["Daily Tally"].firstMatch }, "review-today"),
            ("changed", "reviewChanges", { $0.navigationBars["Daily Tally"].firstMatch }, "review-changes"),
            ("inbox", "reviewInbox", { $0.navigationBars["Financial Inbox"].firstMatch }, "06b-inbox"),
            ("welcomeBack", "catchUp", { $0.navigationBars["Catch Up"].firstMatch }, "08b-catch-up"),
            ("weekly", "viewWeek", { $0.buttons["story.close"].firstMatch }, "09b-weekly-review"),
            ("balances", "updateBalances", { $0.navigationBars.firstMatch }, "update-balances"),
            ("smartTime", "chooseTime", { $0.navigationBars["Reminder Time"].firstMatch }, "choose-time"),
        ]
        for step in journeys {
            let app = launch(step.state)
            let answer = element("checkIn.\(step.answer)", in: app)
            guard answer.waitForExistence(timeout: 90) else { XCTFail("\(step.state): no check-in."); continue }
            settle()
            answer.tap()
            XCTAssertTrue(gone(title(in: app)), "\(step.state): answered.")
            XCTAssertTrue(step.arrives(app).waitForExistence(timeout: 10), "\(step.state): \(step.answer) opens its screen.")
            settle()
            capture("sc-\(step.picture)", app)
        }
    }

    /// "Nothing So Far" is an answer, not a statement about the whole day: today stays open.
    @MainActor func testNothingSoFarIsEnough() throws {
        let app = launch("dailyEmpty")
        let answer = element("checkIn.nothingSoFar", in: app)
        guard answer.waitForExistence(timeout: 90) else { return XCTFail("No check-in.") }
        answer.tap()
        XCTAssertTrue(gone(title(in: app)))
        settle(3)
        XCTAssertFalse(title(in: app).exists)
        XCTAssertTrue(app.navigationBars["Home"].exists)
        capture("sc-nothing-so-far", app)
    }

    /// Several things are waiting; one is asked, and only one.
    @MainActor func testOnlyTheMostUsefulOneIsAsked() throws {
        let app = launch("everything")
        let later = element("checkIn.later", in: app)
        guard later.waitForExistence(timeout: 90) else { return XCTFail("No check-in.") }
        XCTAssertTrue(element("checkIn.viewMonth", in: app).exists, "The finished month comes first.")
        later.tap()
        XCTAssertTrue(gone(title(in: app)))
        for tab in ["Settings", "Home"] { app.tabBars.buttons[tab].firstMatch.tap(); settle(2) }
        settle(3)
        XCTAssertFalse(title(in: app).exists, "The others wait for another day.")
    }

    // MARK: The monthly review

    @MainActor func testTheMonthlyReviewFromInvitationToEnd() throws {
        let app = launch("monthly")
        guard openMonth(app) else { return }
        settle(2)
        XCTAssertTrue(text("Your ", " story", in: app).exists)
        capture("sc-11-monthly-opening", app)
        XCTAssertFalse(text("Recorded expenses", in: app).isHittable, "Nothing turns the page but the reader.")

        guard turn(to: "Recorded income", in: app) else { return }
        settle(1.5)
        XCTAssertNotNil(text("Recorded income", in: app).label.range(of: "$"), "Shown while it isn't hidden.")
        capture("sc-monthly-income", app)
        guard turn(to: "Where it went", in: app) else { return }
        settle(1.5)
        capture("sc-12-monthly-breakdown", app)
        guard turn(to: "Savings goals", in: app) else { return }
        settle(1.5)
        capture("sc-13a-monthly-goals", app)
        guard turn(to: "Your progress", in: app) else { return }
        settle(1.5)
        capture("sc-13-monthly-progress", app)
        guard turn(to: "That was", in: app) else { return }
        settle(1.5)
        let share = element("story.share", in: app)
        XCTAssertTrue(share.isHittable, "Sharing is offered at the end.")
        capture("sc-14-monthly-end", app)

        // Sharing starts with a preview without amounts, and nothing leaves by itself.
        share.tap()
        let amounts = app.switches["Amounts"].firstMatch
        XCTAssertTrue(amounts.waitForExistence(timeout: 10))
        XCTAssertEqual(amounts.value as? String, "0", "Amounts stay off the card unless someone adds them.")
        capture("sc-monthly-share", app)
        let done = app.navigationBars.buttons.matching(NSPredicate(format: "label IN {'Close', 'Cancel', 'Done'}")).firstMatch
        if done.exists { done.tap(); settle() }
        element("story.close", in: app).tap()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 10), "Back on Home.")
        settle(4)
        XCTAssertFalse(title(in: app).exists, "It isn't offered again.")
    }

    // MARK: Settings

    @MainActor func testSettingsShowOnlyWhatMatters() throws {
        // Off: a choice, and no time to set.
        var app = launch(nil)
        guard openCheckInSettings(app) else { return }
        XCTAssertFalse(element("checkIns.time", in: app).exists)
        capture("sc-15-settings", app)
        swipeUp(app)
        capture("sc-15b-settings-lower", app)

        app = launch("fixed")
        guard openCheckInSettings(app) else { return }
        XCTAssertTrue(element("checkIns.time", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(element("checkIns.smartTime", in: app).exists)
        capture("sc-16-settings-fixed", app)

        app = launch("smart")
        guard openCheckInSettings(app) else { return }
        XCTAssertTrue(element("checkIns.smartTime", in: app).waitForExistence(timeout: 5))
        XCTAssertFalse(element("checkIns.time", in: app).exists)
        capture("sc-17-settings-smart", app)
        guard reach(element("checkIns.quietHours", in: app), in: app) else { return }
        element("checkIns.quietHours", in: app).tap()
        XCTAssertTrue(app.switches["quietHours.on"].firstMatch.waitForExistence(timeout: 5))
        settle()
        capture("sc-18-settings-quiet-hours", app)
        app.navigationBars.buttons.firstMatch.tap()
        settle()
        guard reach(element("checkIns.topics", in: app), in: app) else { return }
        element("checkIns.topics", in: app).tap()
        XCTAssertTrue(app.switches["checkIns.topic.daily"].firstMatch.waitForExistence(timeout: 5))
        settle()
        capture("sc-settings-topics", app)

        app = launch("paused")
        guard openCheckInSettings(app) else { return }
        XCTAssertTrue(element("checkIns.paused", in: app).waitForExistence(timeout: 5))
        capture("sc-19-settings-paused", app)
        element("checkIns.resume", in: app).tap()
        XCTAssertTrue(gone(element("checkIns.paused", in: app)), "Resumed at once.")
    }

    /// Choosing Smart Timing says what it does, and going back to a fixed time keeps the time.
    @MainActor func testTimingCanBeChangedAtAnyMoment() throws {
        let app = launch("fixed")
        guard openCheckInSettings(app) else { return }
        choose("Smart Timing", in: app)
        XCTAssertTrue(element("checkIns.smartTime", in: app).waitForExistence(timeout: 5))
        choose("Fixed Time", in: app)
        XCTAssertTrue(element("checkIns.time", in: app).waitForExistence(timeout: 5))
        choose("Off", in: app)
        XCTAssertTrue(gone(element("checkIns.time", in: app)))
        guard reach(element("checkIns.reset", in: app), in: app) else { return }
        element("checkIns.reset", in: app).tap()
        let alert = app.alerts["Reset Personalization?"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "Asks first.")
        capture("sc-settings-reset", app)
        alert.buttons["Cancel"].tap()
    }

    // MARK: Privacy

    /// Income and net worth hidden on Home are hidden in the invitation and on every page of the review, also for VoiceOver.
    @MainActor func testHiddenAmountsStayHidden() throws {
        var app = launch(nil)
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 90))
        settle()
        let income = element("home.hideIncome", in: app), netWorth = element("home.hideNetWorth", in: app)
        guard hide(income, in: app), hide(netWorth, in: app) else { return }
        app.terminate()

        app = launch("dailySome", Self.keepPrivacy)
        XCTAssertTrue(title(in: app).waitForExistence(timeout: 90))
        XCTAssertFalse(element("checkIn.detail", in: app).exists, "Not even how many entries there are.")
        settle()
        capture("sc-20-hidden-check-in", app)
        app.terminate()

        app = launch("monthly", Self.keepPrivacy)
        guard openMonth(app) else { return }
        for page in ["Recorded income", "Net cash flow", "Net worth"] {
            guard turn(to: page, in: app) else { continue }
            settle()
            let read = text(page, in: app).label
            XCTAssertTrue(read.contains("hidden"), read)
            XCTAssertNil(read.range(of: "$"), read)
            capture("sc-20-hidden-\(page.lowercased().replacingOccurrences(of: " ", with: "-"))", app)
        }
        app.terminate()
        // Leave amounts shown for the other tests.
        launch(nil).terminate()
    }

    /// Behind the app lock nothing is asked and nothing is readable; the question comes after unlocking.
    @MainActor func testALockedAppAsksNothing() throws {
        let app = launch("locked")
        let locked = app.staticTexts["TallySeam is Locked"].firstMatch
        XCTAssertTrue(locked.waitForExistence(timeout: 90))
        XCTAssertFalse(title(in: app).exists)
        XCTAssertFalse(app.navigationBars["Home"].exists)
        capture("sc-locked", app)
        XCTAssertTrue(title(in: app).waitForExistence(timeout: 20), "After unlocking, on Home.")
        XCTAssertFalse(locked.exists)
        settle()
        capture("sc-after-unlocking", app)
    }

    /// In the app switcher there is only the cover, whatever was open.
    @MainActor func testTheAppSwitcherShowsNeitherAmountsNorQuestions() throws {
        let app = launch("dailySome")
        XCTAssertTrue(title(in: app).waitForExistence(timeout: 90))
        settle()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if app.windows.firstMatch.frame.height < 700 {
            // An iPhone with a Home button.
            XCUIDevice.shared.press(.home)
            XCUIDevice.shared.press(.home)
        } else {
            let bottom = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.995))
            bottom.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)), withVelocity: .slow, thenHoldForDuration: 1)
        }
        settle(2)
        capture("sc-26-app-switcher", springboard)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        settle(2)
        XCTAssertTrue(title(in: app).exists, "The question is still there after coming back.")
    }

    // MARK: The notification

    /// The real thing: allowed by the person, at the time they chose, without an amount, and opening the day it is about.
    @MainActor func testTheReminderArrivesAndOpensToday() throws {
        let app = launch("notification")
        guard openCheckInSettings(app) else { return }
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        choose("Fixed Time", in: app)
        let allow = springboard.buttons["Allow"].firstMatch
        if allow.waitForExistence(timeout: 8) {
            capture("sc-27a-permission", springboard)
            allow.tap()
        }
        XCTAssertTrue(element("checkIns.time", in: app).waitForExistence(timeout: 10))
        settle()
        XCUIDevice.shared.press(.home)
        // By its words: what kind of element iOS makes of a notification changes between versions. Both daily titles have these.
        let banner = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Daily Tally'")).firstMatch
        guard banner.waitForExistence(timeout: 540) else {
            capture("sc-27-no-notification", springboard)
            return XCTFail("The reminder didn't come.")
        }
        capture("sc-27-notification", springboard)
        XCTAssertNil(banner.label.range(of: "$"), banner.label)
        banner.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(app.navigationBars["Daily Tally"].waitForExistence(timeout: 15), "It opens the day it is about.")
        capture("sc-27b-after-tapping", app)
    }

    // MARK: Appearance and text size

    @MainActor func testDark() throws {
        var app = launch("dailyEmpty", Self.dark)
        XCTAssertTrue(title(in: app).waitForExistence(timeout: 90))
        settle()
        capture("sc-21-dark-daily", app)
        app = launch("monthly", Self.dark)
        XCTAssertTrue(title(in: app).waitForExistence(timeout: 90))
        settle()
        capture("sc-22a-dark-monthly-invitation", app)
        guard openMonth(app) else { return }
        settle(2)
        capture("sc-22-dark-monthly", app)
        app = launch("smart", Self.dark)
        if openCheckInSettings(app) { capture("sc-dark-settings", app) }
    }

    /// At the largest text every word is whole and every answer can be reached by scrolling.
    @MainActor func testTheLargestText() throws {
        for shown in Self.checkIns where ["dailyEmpty", "monthly", "smartTime"].contains(shown.state) {
            let app = launch(shown.state, Self.largest)
            guard title(in: app).waitForExistence(timeout: 90) else { XCTFail("\(shown.state): no check-in."); continue }
            settle()
            capture("sc-23-largest-\(shown.state)", app)
            for answer in shown.answers {
                let b = element("checkIn.\(answer)", in: app)
                guard reach(b, in: app, margin: 8) else { continue }
                XCTAssertGreaterThanOrEqual(b.frame.minX, 0)
                XCTAssertLessThanOrEqual(b.frame.maxX, app.windows.firstMatch.frame.maxX)
            }
            capture("sc-23-largest-\(shown.state)-end", app)
            guard shown.state == "monthly", openMonth(app) else { continue }
            settle(2)
            capture("sc-23-largest-monthly-opening", app)
            guard turn(to: "Where it went", in: app) else { continue }
            settle(1.5)
            capture("sc-23-largest-monthly-breakdown", app)
            XCTAssertTrue(element("story.close", in: app).isHittable, "Closing never scrolls away.")
        }
        let app = launch("fixed", Self.largest)
        guard openCheckInSettings(app) else { return }
        let last = element("checkIns.reset", in: app)
        for page in 0..<40 where !(last.exists && last.isHittable) { capture("sc-23-largest-settings-\(page)", app); swipeUp(app) }
        capture("sc-23-largest-settings-end", app)
        XCTAssertTrue(last.exists && last.isHittable, "The whole page can be reached.")
    }

    /// Apple's own accessibility audit on each new screen. Every finding is written down; none is hidden.
    @MainActor func testAccessibilityAudit() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark)] {
            let a = Auditor(test: self, prefix: "checkins-a11y-\(name)", arguments: [])
            defer { a.attachLog() }
            var app = launch("dailyEmpty", extra)
            if title(in: app).waitForExistence(timeout: 90) { settle(); audit("Check-in", app, a) }
            app = launch("monthly", extra)
            if openMonth(app) {
                settle(2)
                audit("Monthly review, opening", app, a)
                if turn(to: "Where it went", in: app) { settle(1.5); audit("Monthly review, categories", app, a) }
            }
            app = launch("fixed", extra)
            if openCheckInSettings(app) { audit("Smart Check-Ins", app, a) }
        }
    }

    // MARK: For the recording

    /// Unhurried: a check-in comes and goes, the month from first to last page, and the settings.
    @MainActor func testMotion() throws {
        var app = launch("dailyEmpty")
        XCTAssertTrue(title(in: app).waitForExistence(timeout: 90))
        settle(2)
        element("checkIn.nothingSoFar", in: app).tap()
        settle(2)
        app = launch("locked")
        XCTAssertTrue(title(in: app).waitForExistence(timeout: 90))
        settle(2)
        element("checkIn.close", in: app).tap()
        app = launch("monthly")
        if openMonth(app) {
            settle(2)
            for _ in 0..<12 where !element("story.share", in: app).isHittable { app.swipeLeft(); settle(1.8) }
            element("story.close", in: app).tap()
            settle(1.5)
        }
        app = launch("fixed")
        if openCheckInSettings(app) {
            for name in ["Smart Timing", "Fixed Time", "Off"] { choose(name, in: app); settle(1.2) }
        }
    }

    // MARK: Steps

    private struct Shown {
        var state: String
        var title: String
        var answers: [String]
        var picture: String
    }

    private static let checkIns = [
        Shown(state: "smartTime", title: "Make your daily check-in easier", answers: ["enableSmartReminders", "chooseTime", "noThanks"], picture: "03-smart-reminder"),
        Shown(state: "dailyEmpty", title: "How's your day going?", answers: ["addExpense", "nothingSoFar", "remindLater"], picture: "04-daily-nothing-recorded"),
        Shown(state: "dailySome", title: "Let's check in", answers: ["reviewToday", "addTransaction", "later"], picture: "05-daily-with-transactions"),
        Shown(state: "inbox", title: "A few things are waiting", answers: ["reviewInbox", "later"], picture: "06-inbox"),
        Shown(state: "evening", title: "Ready to wrap up your day?", answers: ["reviewToday", "addTransaction", "later"], picture: "07-evening"),
        Shown(state: "welcomeBack", title: "Welcome back", answers: ["catchUp", "importStatement", "later"], picture: "08-welcome-back"),
        Shown(state: "weekly", title: "Your weekly review is ready", answers: ["viewWeek", "later"], picture: "09-weekly-invitation"),
        Shown(state: "monthly", title: "story is ready", answers: ["viewMonth", "later", "dismiss"], picture: "10-monthly-invitation"),
        Shown(state: "changed", title: "One more thing", answers: ["reviewChanges", "later"], picture: "changed-activity"),
        Shown(state: "balances", title: "Time for a quick balance check", answers: ["updateBalances", "later"], picture: "balances"),
    ]

    /// `state` nil: the demo without anything to ask.
    @MainActor
    private func launch(_ state: String?, _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--tallyseam-screenshots", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (state.map { ["--tallyseam-engagement=\($0)"] } ?? []) + extra
        app.launch()
        return app
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    @MainActor
    private func title(in app: XCUIApplication) -> XCUIElement { element("checkIn.title", in: app) }

    @MainActor
    private func appears(_ shown: Shown, in app: XCUIApplication) -> Bool {
        guard title(in: app).waitForExistence(timeout: 90) else { XCTFail("\(shown.state): no check-in."); return false }
        settle()
        XCTAssertTrue(title(in: app).label.contains(shown.title), "\(shown.state): \(title(in: app).label)")
        return true
    }

    @MainActor
    private func gone(_ element: XCUIElement) -> Bool {
        let left = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        // A busy simulator can take eight seconds for the first look alone.
        return XCTWaiter.wait(for: [left], timeout: 25) == .completed
    }

    /// Something that begins with (or contains) these words.
    @MainActor
    private func text(_ start: String, _ later: String = "", in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", start, later.isEmpty ? start : later)).firstMatch
    }

    /// Taps an eye and makes sure the amount is hidden before anything is concluded from it. A busy simulator can miss a tap
    /// altogether, so one that changed nothing is tried once more.
    @MainActor
    private func hide(_ eye: XCUIElement, in app: XCUIApplication) -> Bool {
        guard reach(eye, in: app) else { return false }
        let before = eye.label
        for _ in 0..<2 where eye.label == before {
            eye.tap()
            _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", before), object: eye)], timeout: 6)
        }
        let isHidden = eye.label != before
        XCTAssertTrue(isHidden, "The eye doesn't hide anything: \(before)")
        return isHidden
    }

    @MainActor
    private func openMonth(_ app: XCUIApplication) -> Bool {
        let view = element("checkIn.viewMonth", in: app)
        guard view.waitForExistence(timeout: 90) else { XCTFail("No invitation."); return false }
        settle()
        guard reach(view, in: app, margin: 8) else { return false }
        view.tap()
        let open = element("story.close", in: app).waitForExistence(timeout: 15)
        XCTAssertTrue(open, "The review opens.")
        return open
    }

    /// Turns pages by hand until one says this.
    @MainActor
    private func turn(to words: String, in app: XCUIApplication) -> Bool {
        let page = text(words, in: app)
        for _ in 0..<14 where !(page.exists && page.isHittable) { app.swipeLeft(); settle(0.8) }
        let found = page.exists && page.isHittable
        XCTAssertTrue(found, "No page says \(words).")
        return found
    }

    @MainActor
    private func openCheckInSettings(_ app: XCUIApplication) -> Bool {
        let tab = app.tabBars.buttons["Settings"].firstMatch
        guard tab.waitForExistence(timeout: 90) else { XCTFail("No Settings tab."); return false }
        settle()
        tab.tap()
        settle()
        let row = element("settings.smartCheckIns", in: app)
        guard reach(row, in: app) else { return false }
        row.tap()
        let open = app.navigationBars["Smart Check-Ins"].waitForExistence(timeout: 10)
        XCTAssertTrue(open)
        settle()
        return open
    }

    /// One of the choices for the timing. They are at the top of the page.
    @MainActor
    private func choose(_ name: String, in app: XCUIApplication) {
        let choice = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", name)).firstMatch
        guard reach(choice, in: app, down: true) else { return }
        choice.tap()
        settle()
    }

    /// Scrolls until the element can be tapped clear of the bars.
    @MainActor
    private func reach(_ target: XCUIElement, in app: XCUIApplication, margin: CGFloat = 100, down: Bool = false) -> Bool {
        let height = app.windows.firstMatch.frame.height
        func clear() -> Bool { target.exists && target.isHittable && target.frame.minY > margin && target.frame.maxY < height - margin + 60 }
        for _ in 0..<40 where !clear() {
            let goesDown = target.exists && target.frame.height > 0 ? target.frame.midY < height / 2 : down
            if goesDown { swipeDown(app) } else { swipeUp(app) }
        }
        XCTAssertTrue(target.exists && target.isHittable, "Can't be reached: \(target)")
        return target.exists && target.isHittable
    }

    @MainActor
    private func swipeUp(_ app: XCUIApplication) { drag(app, from: 0.68, to: 0.36) }

    @MainActor
    private func swipeDown(_ app: XCUIApplication) { drag(app, from: 0.4, to: 0.68) }

    /// Along the margin, so no control is touched.
    @MainActor
    private func drag(_ app: XCUIApplication, from: Double, to: Double) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: from)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: to)))
        settle(0.6)
    }

    @MainActor
    private func audit(_ screen: String, _ app: XCUIApplication, _ a: Auditor) {
        do {
            try app.performAccessibilityAudit(for: .all) { issue in
                let who = issue.element.map { "\($0.elementType.rawValue) '\($0.label.prefix(60))' \(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "no element"
                a.log(.note, "\(screen): Apple audit type \(issue.auditType.rawValue): \(issue.compactDescription). \(who)")
                // Written down above; the run goes on so every screen is covered.
                return true
            }
        } catch {
            a.log(.issue, "\(screen): the accessibility audit could not run: \(error.localizedDescription)")
        }
    }

    /// The same moment on the smallest and the largest iPhone.
    @MainActor
    private func captureForTheDevice(_ name: String, _ app: XCUIApplication) {
        let height = app.windows.firstMatch.frame.height
        if height < 700 { capture("sc-24-smallest-iphone-\(name)", app) }
        if height > 920 { capture("sc-25-largest-iphone-\(name)", app) }
    }

    @MainActor
    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func settle(_ seconds: TimeInterval = 1) {
        let wait = XCTestExpectation(description: "settle")
        _ = XCTWaiter.wait(for: [wait], timeout: seconds)
    }
}
