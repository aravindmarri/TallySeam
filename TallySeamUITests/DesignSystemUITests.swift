import XCTest

/// The design system and the privacy of coming and going, on a Debug build with synthetic demo data: buttons that are twins,
/// the stitched panel, the component gallery, and what can be seen when TallySeam leaves the screen, returns, or can't read
/// what it needs. Run by hand through .github/workflows/ui-audit.yml (suite: visual).
final class DesignSystemUITests: XCTestCase {
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let dark = ["--tallyseam-screenshots-dark"]

    override func setUpWithError() throws { continueAfterFailure = true }

    // MARK: Onboarding buttons

    /// Same width, same height, same edges, 12 points apart, and both within reach, at every text size.
    @MainActor func testTheWelcomeButtonsAreTwins() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark), ("largest", Self.largest), ("dark-largest", Self.dark + Self.largest)] {
            let app = launch(extra)
            guard openGuide(app) else { continue }
            twins(app, name)
            capture("ds-welcome-\(name)")
            element("onboarding.primary", in: app).tap()
            XCTAssertTrue(app.staticTexts["Let's make TallySeam yours."].firstMatch.waitForExistence(timeout: 10), name)
            settle()
            twins(app, "\(name), choosing")
            capture("ds-choose-step-\(name)")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.staticTexts["Welcome to TallySeam"].firstMatch.waitForExistence(timeout: 10), "Back returns, \(name)")
            settle()
            element("onboarding.secondary", in: app).tap()
            XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10), "Not now closes the guide, \(name)")
        }
    }

    @MainActor
    private func twins(_ app: XCUIApplication, _ name: String) {
        let first = element("onboarding.primary", in: app), second = element("onboarding.secondary", in: app)
        XCTAssertTrue(first.isHittable && second.isHittable, name)
        let a = first.frame, b = second.frame
        XCTAssertEqual(a.width, b.width, accuracy: 0.5, name)
        XCTAssertEqual(a.minX, b.minX, accuracy: 0.5, name)
        XCTAssertGreaterThanOrEqual(min(a.height, b.height), 52, name)
        // One line of text each: exactly as high. A name that wraps makes its own button higher.
        if !name.contains("largest") { XCTAssertEqual(a.height, b.height, accuracy: 0.5, name) }
        XCTAssertEqual(b.minY - a.maxY, 12, accuracy: 0.5, name)
        XCTAssertLessThanOrEqual(b.maxY, app.windows.firstMatch.frame.maxY, name)
    }

    // MARK: The stitched panel

    @MainActor func testTheMonthAndYearKeysShareTheirTrack() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark), ("largest", Self.largest)] {
            let app = launch(extra)
            let month = element("home.period.month", in: app), year = element("home.period.year", in: app)
            XCTAssertTrue(month.isSelected, name)
            XCTAssertEqual(month.frame.width, year.frame.width, accuracy: 0.5, name)
            XCTAssertEqual(month.frame.minY, year.frame.minY, accuracy: 0.5, name)
            XCTAssertGreaterThanOrEqual(month.frame.height, 44, name)
            capture("ds-panel-month-\(name)")
            year.tap()
            settle()
            XCTAssertTrue(year.isSelected, name)
            capture("ds-panel-year-\(name)")
        }
    }

    @MainActor func testTheComponentGallery() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark), ("largest", Self.largest)] {
            let app = XCUIApplication()
            app.launchArguments = Self.demo + ["--tallyseam-gallery"] + extra
            app.launch()
            XCTAssertTrue(app.navigationBars["Components"].waitForExistence(timeout: 90), name)
            settle()
            for page in 0..<(name == "largest" ? 14 : 7) {
                capture("ds-gallery-\(name)-\(page)")
                swipeUp(app)
            }
        }
    }

    // MARK: Coming and going

    /// Leaves and returns in every way a test can: at once, slowly, through Control Center, and with a sheet open. What was
    /// hidden stays hidden, and what was being typed is still there. Recorded in the visual suite, to look at frame by frame.
    @MainActor func testLeavingAndReturningNeverShowsAHiddenAmount() throws {
        let app = launch()
        guard hideInBackground(app) else { return }
        app.tabBars.buttons["Home"].tap()
        settle()
        for round in 0..<4 {
            // Shown again each time, so there is something to hide.
            show("home.hideIncome", "Income, hidden. Show income.", in: app)
            XCTAssertTrue(summary("Income", in: app).label.contains("$"), "Shown before leaving, round \(round).")
            XCUIDevice.shared.press(.home)
            if round > 1 {
                guard app.wait(for: .runningBackground, timeout: 15) else { return XCTFail("TallySeam didn't go to the background.") }
            }
            if round == 3 { settle(3) }
            let wentAway = app.state == .runningBackground || app.state == .runningBackgroundSuspended
            app.activate()
            capture("ds-returning-\(round)")
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            settle()
            // A return before iOS moved TallySeam to the background isn't one: then nothing was to be hidden.
            if wentAway || round > 1 { XCTAssertEqual(summary("Income", in: app).label, "Income, hidden", "Round \(round).") }
        }

        // With a sheet open: it is covered too, and nothing typed is lost.
        app.buttons["Add"].firstMatch.tap()
        let amount = app.textFields["quickAdd.amount"].firstMatch
        guard amount.waitForExistence(timeout: 10) else { return XCTFail("Quick Add did not open.") }
        settle()
        amount.typeText("12.50")
        XCUIDevice.shared.press(.home)
        guard app.wait(for: .runningBackground, timeout: 15) else { return XCTFail("TallySeam didn't go to the background.") }
        app.activate()
        capture("ds-returning-to-a-sheet")
        XCTAssertTrue(amount.waitForExistence(timeout: 10), "The sheet is still open.")
        XCTAssertTrue((amount.value as? String ?? "").contains("12.50"), "And what was typed is still there.")
    }

    /// Control Center only covers TallySeam. Behind it the privacy cover is up, and on the way back nothing has changed.
    @MainActor func testControlCenterSeesTheCover() throws {
        let app = launch()
        let before = summary("Income", in: app).label
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let height = app.windows.firstMatch.frame.height
        let hasHomeButton = height < 700
        let from = CGVector(dx: hasHomeButton ? 0.5 : 0.95, dy: hasHomeButton ? 0.999 : 0.005)
        let to = CGVector(dx: hasHomeButton ? 0.5 : 0.95, dy: hasHomeButton ? 0.4 : 0.6)
        springboard.coordinate(withNormalizedOffset: from).press(forDuration: 0.05, thenDragTo: springboard.coordinate(withNormalizedOffset: to))
        settle(2)
        capture("ds-control-center")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.97)).tap()
        settle(1)
        app.activate()
        settle(2)
        XCTAssertEqual(summary("Income", in: app).label, before, "Control Center hides nothing for good.")
        capture("ds-after-control-center")
    }

    // MARK: What can't be read

    /// No total, no allowance, no list that looks empty: the screen says that it can't read, and offers to try again.
    @MainActor func testUnreadableRecordsAreNeverShownAsZero() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark), ("largest", Self.largest)] {
            let app = launch(["--tallyseam-unreadable-records"] + extra)
            XCTAssertTrue(app.staticTexts["Your Records Can't Be Read Right Now"].firstMatch.exists
                          || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Can't Be Read Right Now")).firstMatch.exists, name)
            let read = everythingRead(app)
            XCTAssertNil(read.range(of: "$"), "No amount at all, \(name): \(read.prefix(600))")
            XCTAssertFalse(read.contains("Daily Allowance,"), name)
            capture("ds-unreadable-records-\(name)")
            let retry = element("records.retry", in: app)
            XCTAssertTrue(retry.exists, name)
            if retry.isHittable { retry.tap(); settle() }
            XCTAssertTrue(app.navigationBars["Home"].exists, name)
            app.tabBars.buttons["Transactions"].tap()
            settle()
            XCTAssertTrue(element("records.retry", in: app).exists, name)
            XCTAssertFalse(app.staticTexts["No Transactions"].exists, name)
        }
    }

    @MainActor func testUnreadableSettingsKeepEverythingClosed() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark), ("largest", Self.largest)] {
            let app = XCUIApplication()
            app.launchArguments = Self.demo + ["--tallyseam-unreadable-settings"] + extra
            app.launch()
            let retry = element("lock.retry", in: app)
            XCTAssertTrue(retry.waitForExistence(timeout: 90), name)
            settle(2)
            XCTAssertFalse(app.tabBars.firstMatch.exists, name)
            XCTAssertNil(everythingRead(app).range(of: "$"), name)
            capture("ds-unreadable-settings-\(name)")
            retry.tap()
            settle()
            XCTAssertTrue(retry.exists, "Still closed while it can't be read, \(name).")
            XCTAssertFalse(app.tabBars.firstMatch.exists, name)
        }
    }

    // MARK: Steps

    private static let demo = ["--tallyseam-screenshots", "--tallyseam-screenshots-money", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]

    @MainActor
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = Self.demo + extra
        app.launch()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 90))
        settle()
        return app
    }

    @MainActor
    private func openGuide(_ app: XCUIApplication) -> Bool {
        app.tabBars.buttons["Settings"].tap()
        settle()
        let row = app.buttons["Getting Started"].firstMatch
        for _ in 0..<40 where !(row.exists && row.isHittable && row.frame.midY < app.windows.firstMatch.frame.height - 120) { swipeUp(app) }
        guard row.exists, row.isHittable else { XCTFail("Getting Started can't be reached."); return false }
        row.tap()
        let isOpen = element("onboarding.primary", in: app).waitForExistence(timeout: 10)
        XCTAssertTrue(isOpen, "The guide did not open.")
        settle()
        return isOpen
    }

    /// Turns on "hide when TallySeam goes to the background", and makes sure that it is on.
    @MainActor
    private func hideInBackground(_ app: XCUIApplication) -> Bool {
        app.tabBars.buttons["Settings"].tap()
        settle()
        let option = app.switches["settings.hideInBackground"].firstMatch
        for _ in 0..<20 where !(option.exists && option.isHittable && option.frame.midY < app.windows.firstMatch.frame.height - 120) { swipeUp(app) }
        for _ in 0..<2 where option.exists && option.value as? String != "1" {
            option.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            settle()
        }
        let isOn = option.value as? String == "1"
        XCTAssertTrue(isOn, "The option can't be turned on.")
        return isOn
    }

    @MainActor
    private func show(_ eye: String, _ hiddenLabel: String, in app: XCUIApplication) {
        let button = element(eye, in: app)
        if button.label == hiddenLabel { button.tap(); settle() }
    }

    @MainActor
    private func summary(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", "\(name), (hidden|—|[^ ]*[0-9][^ ]*)")).firstMatch
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)[identifier].firstMatch }

    @MainActor
    private func swipeUp(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.72))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.3)))
        settle(0.6)
    }

    @MainActor
    private func everythingRead(_ app: XCUIApplication) -> String {
        guard let root = try? app.snapshot() else { XCTFail("No accessibility snapshot."); return "" }
        var out: [String] = []
        func walk(_ s: XCUIElementSnapshot) {
            out += [s.label, s.title, "\(s.value ?? "")"]
            for child in s.children { walk(child) }
        }
        walk(root)
        return out.joined(separator: "\n")
    }

    @MainActor
    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func settle(_ seconds: TimeInterval = 1) {
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "settle")], timeout: seconds)
    }
}
