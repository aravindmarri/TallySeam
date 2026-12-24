import XCTest
import UIKit

/// Screenshots of the Momentum screens from a Debug build filled with synthetic demo data
/// (TallySeam/App/ScreenshotDemo.swift), in light and dark mode. Run by hand through
/// .github/workflows/screenshots.yml (workflow_dispatch). The images are compiled-app simulator
/// screenshots for review; they are not App Store screenshots and are never captioned.
final class MomentumShowcaseUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor
    func testCaptureMomentumScreensLight() throws {
        let app = launch(dark: false)

        waitForTitle("Home", in: app, timeout: 90)
        capture("m01-home-top")
        app.swipeUp()
        capture("m02-home-today")
        if tapIdentifier("home.today.rings", in: app) {
            waitForTitle("Tally Rings", in: app)
            capture("m03-tally-rings")
            goBack(in: app)
        }
        if tapIdentifier("home.today.confidence", in: app) {
            waitForTitle("Tally Confidence", in: app)
            capture("m04-tally-confidence")
            goBack(in: app)
        }
        app.swipeDown()
        app.swipeDown()

        openTab("Settings", in: app)
        waitForTitle("Settings", in: app)
        if openRow("Budgets", in: app) {
            waitForTitle("Budgets", in: app)
            for (row, title, name) in [("Daily Allowance", "Daily Allowance", "m05-daily-allowance"),
                                       ("Savings Goals", "Savings Goals", "m06-savings-goals"),
                                       ("Cash-Flow Forecast", "Cash-Flow Forecast", "m07-cash-flow-forecast")] where openRow(row, in: app) {
                waitForTitle(title, in: app)
                capture(name)
                goBack(in: app)
            }
            goBack(in: app)
        }
        if openRow("Family Sharing", in: app) {
            waitForTitle("Family Sharing", in: app)
            capture("m08-family-sharing")
            goBack(in: app)
        }

        openTab("Reports", in: app)
        waitForTitle("Reports", in: app)
        capture("m09-reports")
        for (start, title, name) in [("Tally Insights", "Tally Insights", "m10-insights"),
                                     ("Tally Global", "Tally Global", "m11-tally-global"),
                                     ("Money Wrapped", "Money Wrapped", "m12-money-wrapped")] where openButton(startingWith: start, in: app) {
            waitForTitle(title, in: app)
            capture(name)
            if name == "m12-money-wrapped", openButton(startingWith: "Monthly Review", in: app) {
                settle(seconds: 3)
                capture("m13-wrapped-story")
                app.swipeLeft()
                settle(seconds: 3)
                capture("m14-wrapped-story-next")
                let close = app.buttons["Close"].firstMatch
                if close.waitForExistence(timeout: 5) { close.tap() }
            }
            goBack(in: app)
        }
    }

    @MainActor
    func testCaptureMomentumScreensDark() throws {
        let app = launch(dark: true)

        waitForTitle("Home", in: app, timeout: 90)
        capture("m21-home-top-dark")
        app.swipeUp()
        capture("m22-home-today-dark")
        app.swipeDown()

        openTab("Reports", in: app)
        waitForTitle("Reports", in: app)
        if openButton(startingWith: "Tally Insights", in: app) {
            waitForTitle("Tally Insights", in: app)
            capture("m23-insights-dark")
            goBack(in: app)
        }
        openTab("Settings", in: app)
        waitForTitle("Settings", in: app)
        if openRow("Budgets", in: app) {
            waitForTitle("Budgets", in: app)
        }
        if openRow("Savings Goals", in: app) {
            waitForTitle("Savings Goals", in: app)
            capture("m24-savings-goals-dark")
        }
    }

    // MARK: Launch and navigation

    @MainActor
    private func launch(dark: Bool) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        var arguments = ["--tallyseam-screenshots", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if dark { arguments.append("--tallyseam-screenshots-dark") }
        app.launchArguments = arguments
        app.launch()
        dismissCelebration(in: app)
        return app
    }

    /// Demo mode turns unlock celebrations off; this only guards against an older build showing one.
    @MainActor
    private func dismissCelebration(in app: XCUIApplication) {
        let button = app.buttons["Continue"].firstMatch
        if button.waitForExistence(timeout: 4), button.isHittable { button.tap() }
    }

    @MainActor
    private func waitForTitle(_ title: String, in app: XCUIApplication, timeout: TimeInterval = 10) {
        let found = app.navigationBars[title].firstMatch.waitForExistence(timeout: timeout)
            || app.staticTexts[title].firstMatch.waitForExistence(timeout: 2)
        if !found { XCTFail("The \(title) screen did not appear.") }
    }

    @MainActor
    private func openTab(_ name: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons[name]
        if tab.waitForExistence(timeout: 5) { tab.tap() } else { XCTFail("No \(name) tab.") }
    }

    @MainActor
    private func tapIdentifier(_ identifier: String, in app: XCUIApplication) -> Bool {
        let element = app.descendants(matching: .any)[identifier].firstMatch
        for _ in 0..<4 where !(element.exists && element.isHittable) { app.swipeUp() }
        // Today is near the top of Home, so one swipe can already have passed it.
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeDown() }
        guard element.exists, element.isHittable else {
            XCTFail("\(identifier) was not found.")
            return false
        }
        element.tap()
        return true
    }

    /// A row in a list by its visible label, scrolling down to find it.
    @MainActor
    private func openRow(_ label: String, in app: XCUIApplication) -> Bool {
        let candidates = [app.buttons[label].firstMatch, app.staticTexts[label].firstMatch]
        for _ in 0..<8 {
            if let hit = candidates.first(where: { $0.exists && $0.isHittable }) {
                hit.tap()
                return true
            }
            app.swipeUp()
        }
        XCTFail("No \(label) row.")
        return false
    }

    /// A card whose combined accessibility label starts with the given title, scrolling down to find it.
    @MainActor
    private func openButton(startingWith title: String, in app: XCUIApplication) -> Bool {
        let match = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        for _ in 0..<6 {
            if match.exists && match.isHittable {
                match.tap()
                return true
            }
            app.swipeUp()
        }
        XCTFail("No button starting with \(title).")
        return false
    }

    @MainActor
    private func goBack(in app: XCUIApplication) {
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists && back.isHittable {
            back.tap()
        } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5)))
        }
        settle(seconds: 1)
    }

    // MARK: Capture

    @MainActor
    private func capture(_ name: String) {
        settle()
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func settle(seconds: TimeInterval = 2) {
        let pause = expectation(description: "Wait for animations to finish")
        pause.isInverted = true
        wait(for: [pause], timeout: seconds)
    }
}
