import XCTest
import UIKit

/// Simulator screenshots of Quick Add from a Debug build filled with synthetic demo data
/// (TallySeam/App/ScreenshotDemo.swift). Run by hand through .github/workflows/screenshots.yml
/// (workflow_dispatch). Nothing is saved: every sheet is cancelled. The demo data has no loans or
/// investment accounts, so those destinations are not shown here.
final class QuickAddShowcaseUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor
    func testCaptureQuickAddLight() throws {
        let app = launch(dark: false)
        guard openQuickAdd(in: app) else { return }
        capture("qa01-expense-empty")

        type("6.75", into: "quickAdd.amount", in: app)
        type("Corner Cafe", into: "quickAdd.counterparty", in: app)
        dismissKeyboard(in: app)
        capture("qa02-expense-merchant")

        if tap("quickAdd.addDescription", in: app) { app.typeText("Morning coffee") }
        if tap("quickAdd.addNote", in: app) { app.typeText("Paid with the new card") }
        dismissKeyboard(in: app)
        capture("qa03-description-note")

        selectType("Income", in: app)
        capture("qa04-income")

        selectType("Transfer", in: app)
        capture("qa05-transfer-empty")
        if tap("quickAdd.destination", in: app) {
            settle(seconds: 1)
            capture("qa06-destinations")
            // The row in the "Where did it go?" list, not the card's chip under the sheet.
            let card = app.collectionViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Rewards Credit Card")).firstMatch
            if card.waitForExistence(timeout: 5), card.isHittable {
                card.tap()
                let chosen = app.descendants(matching: .any)["quickAdd.destination"].firstMatch
                XCTAssertTrue(chosen.waitForExistence(timeout: 5))
                XCTAssertTrue(chosen.label.contains("Rewards Credit Card"), "The card is the chosen destination.")
                capture("qa07-card-repayment")
            } else {
                XCTFail("No Rewards Credit Card destination.")
            }
        }
    }

    @MainActor
    func testCaptureQuickAddDark() throws {
        let app = launch(dark: true)
        guard openQuickAdd(in: app) else { return }
        type("6.75", into: "quickAdd.amount", in: app)
        type("Corner Cafe", into: "quickAdd.counterparty", in: app)
        dismissKeyboard(in: app)
        capture("qa21-expense-dark")
        selectType("Transfer", in: app)
        capture("qa22-transfer-dark")
    }

    // MARK: Steps

    @MainActor
    private func launch(dark: Bool) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        var arguments = ["--tallyseam-screenshots", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if dark { arguments.append("--tallyseam-screenshots-dark") }
        app.launchArguments = arguments
        app.launch()
        let button = app.buttons["Continue"].firstMatch
        if button.waitForExistence(timeout: 4), button.isHittable { button.tap() }
        return app
    }

    @MainActor
    private func openQuickAdd(in app: XCUIApplication) -> Bool {
        let tab = app.tabBars.buttons["Transactions"]
        guard tab.waitForExistence(timeout: 90) else {
            XCTFail("No Transactions tab.")
            return false
        }
        tab.tap()
        let add = app.buttons["Add transaction"].firstMatch
        guard add.waitForExistence(timeout: 10) else {
            XCTFail("No Add transaction button.")
            return false
        }
        add.tap()
        let found = app.descendants(matching: .any)["quickAdd.amount"].firstMatch.waitForExistence(timeout: 10)
        if !found { XCTFail("Quick Add did not open.") }
        return found
    }

    @MainActor
    private func tap(_ identifier: String, in app: XCUIApplication) -> Bool {
        dismissKeyboard(in: app)
        let element = app.descendants(matching: .any)[identifier].firstMatch
        let scroll = app.scrollViews.firstMatch
        // A field behind the save bar counts as hittable, so it is scrolled clear of the bar first.
        let bar = app.buttons["quickAdd.save"].firstMatch
        for _ in 0..<5 where !(element.exists && element.isHittable) || (bar.exists && element.frame.maxY > bar.frame.minY) { scroll.swipeUp() }
        guard element.exists, element.isHittable else {
            XCTFail("\(identifier) was not found.")
            return false
        }
        element.tap()
        return true
    }

    @MainActor
    private func type(_ text: String, into identifier: String, in app: XCUIApplication) {
        if tap(identifier, in: app) { app.typeText(text) }
    }

    @MainActor
    private func selectType(_ title: String, in app: XCUIApplication) {
        dismissKeyboard(in: app)
        let segment = app.segmentedControls.buttons[title].firstMatch
        // Scrolls back to the top. Only while the picker is hidden, so a swipe never pulls the sheet down. A picker
        // half under the navigation bar counts as hittable, but the bar takes the tap.
        let bar = app.navigationBars["Quick Add"].firstMatch
        for _ in 0..<5 where !(segment.exists && segment.isHittable) || (bar.exists && segment.frame.minY < bar.frame.maxY) { app.scrollViews.firstMatch.swipeDown() }
        if segment.exists, segment.isHittable { segment.tap() } else { XCTFail("No \(title) segment.") }
    }

    /// Uses Quick Add's Done button in its bottom bar; tapping elsewhere or swiping could dismiss the sheet.
    @MainActor
    private func dismissKeyboard(in app: XCUIApplication) {
        guard app.keyboards.count > 0 else { return }
        let done = app.buttons["quickAdd.keyboardDone"].firstMatch
        if done.exists && done.isHittable {
            done.tap()
        } else {
            let any = app.buttons["Done"].firstMatch
            if any.exists && any.isHittable { any.tap() }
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
