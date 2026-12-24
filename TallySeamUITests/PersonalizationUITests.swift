import XCTest

/// Getting Started, Personal Profile, statement cards, named sharing and Home for someone's own goals (`ps-…`), with synthetic
/// demo data. The states come from TallySeam/App/ScreenshotDemoSetup.swift.
final class PersonalizationUITests: EntryUITestCase {
    private static let looks: [(String, [String])] = [("light", []), ("dark", dark), ("largest", largest)]

    @MainActor
    private func launchSetup(_ state: String, _ extra: [String] = []) -> XCUIApplication {
        let app = launch(nil, ["--tallyseam-setup=\(state)", "--tallyseam-intelligence=ready"] + extra)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 60))
        settle(2)
        return app
    }

    // MARK: The guide

    /// Every page: its question is there, both buttons can be tapped, and nothing is wider than the screen.
    @MainActor func testEveryPageOfTheGuide() throws {
        let pages = [("welcome", "Welcome to TallySeam"), ("choose", "Let's make TallySeam yours."), ("personal", "What should we call you?"),
                     ("goals", "What would you like help with?"), ("payment", "How do you usually pay?"), ("budget", "How much would you like to spend each month?"),
                     ("intelligence", "Would you like a little extra help?"), ("reminders", "When would you like TallySeam to check in?"),
                     ("privacy", "How private would you like your finances to be?"), ("appearance", "How should TallySeam look?"), ("finish", "You're all set, Sam.")]
        for (look, extra) in Self.looks {
            for (page, title) in pages {
                let app = launchSetup(page, extra)
                XCTAssertTrue(text(title, in: app).waitForExistence(timeout: 20), "\(page), \(look)")
                let primary = element("onboarding.primary", in: app)
                XCTAssertTrue(primary.isHittable, "\(page), \(look)")
                XCTAssertGreaterThanOrEqual(primary.frame.height, 52, "\(page), \(look)")
                let screen = app.windows.firstMatch.frame
                for button in app.buttons.allElementsBoundByIndex.prefix(30) where button.exists && button.frame.width > 0 {
                    XCTAssertTrue(button.frame.minX >= -1 && button.frame.maxX <= screen.maxX + 1, "\(button.label), \(page), \(look)")
                }
                capture("ps-guide-\(page)-\(look)")
            }
        }
    }

    @MainActor func testABudgetShowsItsDailyAllowance() throws {
        let app = launchSetup("budget")
        let monthly = element("setup.budget.monthly", in: app)
        guard reach(monthly, in: app) else { return }
        monthly.tap()
        let amount = element("setup.budget.amount", in: app)
        guard amount.waitForExistence(timeout: 5) else { return XCTFail("No amount to type.") }
        guard replaceText(in: amount, with: "2500", app: app) else { return }
        app.buttons["Done"].firstMatch.tap()
        let preview = element("setup.budget.preview", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        // By the real length of this month: $80.64, $83.33, $86.20 or $89.28.
        XCTAssertEqual(amount.value as? String, "2500", "The budget is what was typed.")
        let days = Calendar.current.range(of: .day, in: .month, for: .now)?.count ?? 0
        let cents = 250_000 / max(1, days)
        XCTAssertTrue(preview.label.contains("$\(cents / 100).\(String(format: "%02d", cents % 100))"), preview.label)
        capture("ps-budget-preview")
    }

    /// Back keeps what was typed, the summary leads back to each answer, and leaving saves the name.
    @MainActor func testBackEditAndFinish() throws {
        let app = launchSetup("personal")
        let name = element("profile.name", in: app)
        guard name.waitForExistence(timeout: 10) else { return XCTFail("No name field.") }
        // At the end of the name, which is on the right: a tap in the middle puts the cursor before it.
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)).tap()
        name.typeText(" Jr\n")
        settle()
        element("onboarding.primary", in: app).tap()
        settle()
        app.navigationBars.buttons.firstMatch.tap()
        settle()
        XCTAssertTrue((name.value as? String)?.hasSuffix("Jr") == true, "Kept while going back.")
        for _ in 0..<10 where !element("setup.done", in: app).exists { element("onboarding.primary", in: app).tap(); settle() }
        XCTAssertTrue(element("setup.done", in: app).exists)
        let line = element("setup.summary.goals", in: app)
        guard reach(line, in: app) else { return }
        line.tap()
        let goal = element("focus.billsAndSubscriptions", in: app)
        guard reach(goal, in: app) else { return }
        goal.tap()
        element("onboarding.primary", in: app).tap()
        settle()
        XCTAssertTrue(element("setup.summary.goals", in: app).label.contains("1 chosen"))
        app.buttons["Explore Home"].firstMatch.tap()
        XCTAssertTrue(element("home.greeting", in: app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("home.greeting", in: app).label.contains("Sam"))
        capture("ps-home-after-the-guide")
    }

    @MainActor func testAppleIntelligenceIsOfferedOnlyWhereItWorks() throws {
        for state in ["ready", "unsupportedDevice", "unsupportedSystem", "turnedOff", "gettingReady", "unavailable"] {
            let app = launch(nil, ["--tallyseam-setup=intelligence", "--tallyseam-intelligence=\(state)"])
            XCTAssertTrue(text("Would you like a little extra help?", in: app).waitForExistence(timeout: 60))
            settle()
            XCTAssertEqual(app.buttons["Enable Apple Intelligence"].exists, state == "ready", state)
            XCTAssertEqual(element("setup.intelligence.unavailable", in: app).exists, state != "ready", state)
            capture("ps-intelligence-\(state)")
        }
    }

    // MARK: Home and statements

    @MainActor func testHomeForSomeonesGoals() throws {
        for (look, extra) in Self.looks {
            let app = launchSetup("home", extra)
            XCTAssertTrue(element("home.greeting", in: app).waitForExistence(timeout: 20), look)
            capture("ps-home-top-\(look)")
            guard reach(element("home.focus.edit", in: app), in: app) else { continue }
            capture("ps-home-for-you-\(look)")
        }
        let app = launchSetup("home")
        let hide = element("home.setup.hide", in: app)
        guard reach(hide, in: app) else { return }
        hide.tap()
        app.alerts.buttons["Hide"].firstMatch.tap()
        XCTAssertTrue(gone(hide), "The list goes for good.")
    }

    @MainActor func testStatementCards() throws {
        for state in ["statementSoon", "statementLate"] {
            let app = launchSetup(state)
            let card = element("home.statement.import", in: app)
            guard reach(card, in: app) else { continue }
            XCTAssertGreaterThanOrEqual(card.frame.height, 44)
            capture("ps-home-\(state)")
            let later = element("home.statement.later", in: app)
            if state == "statementLate" {
                later.tap()
                XCTAssertTrue(gone(card), "Later puts it away.")
            }
        }
        let app = launchSetup("statementSoon")
        guard openSettings(element("settings.statementReminders", in: app), in: app, page: "Statement Reminders") else { return }
        capture("ps-statement-reminders")
        element("statements.account", in: app).tap()
        settle()
        capture("ps-statement-account")
    }

    // MARK: Profile and sharing

    @MainActor func testProfileAndNamedSharing() throws {
        for (look, extra) in Self.looks {
            let app = launchSetup("home", extra)
            guard openSettings(element("settings.profile", in: app), in: app, page: "Personal Profile") else { continue }
            capture("ps-profile-\(look)")
            let include = app.switches["profile.includeName"].firstMatch
            guard reach(include, in: app) else { continue }
            // A busy simulator can miss a tap, so the switch itself has to say that it is on.
            for _ in 0..<3 where include.value as? String != "1" {
                include.switches.firstMatch.exists ? include.switches.firstMatch.tap() : include.tap()
                settle()
            }
            XCTAssertEqual(include.value as? String, "1", "Include My Name When Sharing is on, \(look)")
            app.navigationBars.buttons.firstMatch.tap()
            settle()
            guard openSettings(app.buttons["Family Sharing"].firstMatch, in: app, page: "Family Sharing") else { continue }
            app.buttons["Share a Family Snapshot"].firstMatch.tap()
            let preview = element("family.preview", in: app)
            guard reach(preview, in: app) else { continue }
            capture("ps-share-composer-\(look)")
            preview.tap()
            XCTAssertTrue(text("Shared by Sam Rivera", in: app).waitForExistence(timeout: 10), look)
            XCTAssertTrue(text("Monthly Financial Snapshot", in: app).exists, look)
            capture("ps-share-preview-\(look)")
        }
    }
}
