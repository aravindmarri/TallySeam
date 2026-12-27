import XCTest

/// Settings > Apple Watch on a Debug build with synthetic demo data: it's always there, says what is missing, keeps both
/// choices, and the Financial Inbox leads to it. A simulator has no paired watch, so the state shown comes from
/// `--tallyseam-screenshots-watch=…` (TallySeam/Features/Watch/WatchPhoneViews.swift); each picture's name says which.
final class WatchSettingsUITests: XCTestCase {
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let dark = ["--tallyseam-screenshots-dark"]

    override func setUpWithError() throws { continueAfterFailure = true }

    @MainActor func testTheScreenIsThereWithoutAWatch() throws {
        let app = launch("notPaired")
        guard openWatchSettings(app) else { return }
        XCTAssertTrue(status(in: app).label.contains("No Apple Watch paired"), status(in: app).label)
        XCTAssertTrue(text("Pair your watch", in: app).exists, "It says how to begin.")
        capture("fc-19b-watch-settings-no-watch", app)
    }

    @MainActor func testAPairedWatchWithoutTheApp() throws {
        let app = launch("notInstalled")
        guard openWatchSettings(app) else { return }
        XCTAssertTrue(status(in: app).label.contains("isn't on your watch yet"), status(in: app).label)
        XCTAssertFalse(text("Pair your watch", in: app).exists)
        XCTAssertTrue(text("Install TallySeam", in: app).exists)
        capture("fc-19c-watch-settings-not-installed", app)
    }

    @MainActor func testConnectedWithBothChoices() throws {
        let app = launch("connected")
        guard openWatchSettings(app) else { return }
        XCTAssertTrue(status(in: app).label.contains("Connected"), status(in: app).label)
        XCTAssertFalse(text("Install TallySeam", in: app).exists, "Nothing to set up any more.")
        let share = app.switches["watch.share"].firstMatch
        let amounts = app.descendants(matching: .any)["watch.level.amounts"].firstMatch
        let progress = app.descendants(matching: .any)["watch.level.progress"].firstMatch
        XCTAssertEqual(share.value as? String, "1")
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertTrue(progress.isSelected, "Nothing about money until the person chooses it.")
        capture("fc-19-watch-settings", app)

        flip(share)
        XCTAssertFalse(progress.exists, "Nothing is shared, so there is nothing to choose.")
        flip(share)
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        for _ in 0..<4 where !(amounts.exists && amounts.isHittable) { app.swipeUp(velocity: .slow); settle(0.6) }
        amounts.tap()
        app.alerts.buttons["Use Show Amounts"].firstMatch.tap()
        settle()
        XCTAssertTrue(amounts.isSelected)
        capture("wpl-watch-levels", app)
        for _ in 0..<4 where !(progress.exists && progress.isHittable) { app.swipeDown(velocity: .slow); settle(0.6) }
        // Showing less needs no question.
        progress.tap()
        settle()
        XCTAssertFalse(app.alerts.firstMatch.exists)
        XCTAssertTrue(progress.isSelected)

        for _ in 0..<4 { app.swipeUp() }
        XCTAssertTrue(text("Straight to your watch", in: app).exists)
        XCTAssertTrue(text("With app lock on", in: app).exists)
        capture("fc-19d-watch-settings-privacy", app)
    }

    @MainActor func testDarkAndLargestText() throws {
        var app = launch("connected", Self.dark)
        if openWatchSettings(app) { capture("fc-19e-watch-settings-dark", app) }
        app = launch("connected", Self.largest)
        if openWatchSettings(app) { capture("fc-19f-watch-settings-largest-text", app) }
    }

    // MARK: Helpers

    @MainActor
    private func launch(_ state: String, _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--tallyseam-screenshots", "--tallyseam-screenshots-watch=\(state)", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
        return app
    }

    @MainActor
    private func openWatchSettings(_ app: XCUIApplication) -> Bool {
        let tab = app.tabBars.buttons["Settings"].firstMatch
        guard tab.waitForExistence(timeout: 90) else { XCTFail("No Settings tab."); return false }
        settle()
        tab.tap()
        settle()
        let row = app.descendants(matching: .any)["settings.appleWatch"].firstMatch
        let height = app.windows.firstMatch.frame.height
        // Settings is more than 18 screens long at the largest text.
        for _ in 0..<40 where !(row.exists && row.isHittable && row.frame.maxY < height - 40) { app.swipeUp(velocity: .slow); settle(0.6) }
        guard row.exists, row.isHittable else { XCTFail("Apple Watch isn't in Settings."); return false }
        row.tap()
        let open = app.navigationBars["Apple Watch"].waitForExistence(timeout: 10)
        XCTAssertTrue(open)
        settle()
        return open
    }

    @MainActor
    private func status(in app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["watch.status"].firstMatch }

    @MainActor
    private func text(_ words: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    /// The switch itself is at the trailing end of its row.
    @MainActor
    private func flip(_ toggle: XCUIElement) {
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        settle()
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
        _ = XCTWaiter.wait(for: [XCTestExpectation(description: "settle")], timeout: seconds)
    }
}
