import XCTest
import UIKit

/// Simulator screenshots of the delete confirmations fixed for issue #18, from a Debug build filled with synthetic
/// demo data (TallySeam/App/ScreenshotDemo.swift). Run by hand through .github/workflows/screenshots.yml
/// (workflow_dispatch). Nothing is deleted: every confirmation is cancelled, and the test checks the row is still there.
final class ReleaseFindingsShowcaseUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor
    func testDeleteConfirmationsLight() throws {
        let app = launch(dark: false)
        guard openTransactions(in: app) else { return }
        swipeDeleteLowerRow(in: app, capturing: "rf01-swipe-delete-alert")
        detailDelete(in: app, capturing: "rf02-detail-delete-alert")
    }

    @MainActor
    func testDeleteConfirmationsDark() throws {
        let app = launch(dark: true)
        guard openTransactions(in: app) else { return }
        swipeDeleteLowerRow(in: app, capturing: "rf11-swipe-delete-alert-dark")
        confirmDeleteLowerRow(in: app, capturing: "rf12-after-confirmed-delete-dark")
    }

    // MARK: Steps

    /// Swipes a row in the lower half of the list, as in issue #18, and checks the confirmation is an alert with
    /// Delete and Cancel. Cancel keeps the row.
    @MainActor
    private func swipeDeleteLowerRow(in app: XCUIApplication, capturing name: String) {
        let cells = app.collectionViews.firstMatch.cells
        guard cells.firstMatch.waitForExistence(timeout: 10), cells.count > 3 else {
            XCTFail("The demo data has too few transactions.")
            return
        }
        let screenHeight = app.frame.height
        let row = (0..<cells.count).map { cells.element(boundBy: $0) }
            .last { Self.isTransactionRow($0) && $0.isHittable && $0.frame.midY > screenHeight / 2 && $0.frame.midY < screenHeight * 0.85 }
            ?? cells.element(boundBy: min(3, cells.count - 1))
        let before = cells.count
        let rowFrame = row.frame
        // The rows under the swiped one. With the 2.1 swipe button they slid up while the confirmation was open.
        let below = (0..<cells.count).map { cells.element(boundBy: $0) }
            .filter { $0.exists && $0.frame.minY > rowFrame.maxY && $0.frame.maxY < screenHeight }
        let belowFrames = below.map(\.frame)
        row.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        guard delete.waitForExistence(timeout: 5) else {
            XCTFail("No Delete swipe action.")
            return
        }
        delete.tap()
        let alert = app.alerts["Delete Transaction?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "The confirmation is an alert.")
        XCTAssertTrue(alert.buttons["Delete"].exists)
        XCTAssertTrue(alert.buttons["Cancel"].exists, "The confirmation has a Cancel button.")
        settle(seconds: 1)
        assertListIsStill(row: row, at: rowFrame, below: below, at: belowFrames, "while the confirmation is open")
        capture(name)
        if alert.buttons["Cancel"].exists { alert.buttons["Cancel"].tap() }
        settle(seconds: 1)
        XCTAssertFalse(alert.exists)
        XCTAssertEqual(cells.count, before, "Cancel deleted nothing.")
        assertListIsStill(row: row, at: rowFrame, below: below, at: belowFrames, "after Cancel")
    }

    /// Deletes a lower row for real: the row is gone after Delete in the alert, and only that one row.
    @MainActor
    private func confirmDeleteLowerRow(in app: XCUIApplication, capturing name: String) {
        let cells = app.collectionViews.firstMatch.cells
        let screenHeight = app.frame.height
        guard let row = (0..<cells.count).map({ cells.element(boundBy: $0) })
            .last(where: { Self.isTransactionRow($0) && $0.isHittable && $0.frame.midY > screenHeight / 2 && $0.frame.midY < screenHeight * 0.85 }) else {
            XCTFail("No lower row to delete.")
            return
        }
        // The name and amount the row shows. Depending on how the row is exposed, they are the cell's own label or
        // texts inside it, so both are read.
        let texts = Self.texts(in: row)
        guard let label = texts.first(where: { !$0.contains("$") }), let amount = texts.first(where: { $0.contains("$") }) else {
            XCTFail("The row shows no name and amount.")
            return
        }
        let sameRows = { cells.containing(NSPredicate(format: "label CONTAINS %@", label))
                              .containing(NSPredicate(format: "label CONTAINS %@", amount)).count }
        let sameLabelBefore = sameRows()
        row.swipeLeft()
        let delete = app.buttons["Delete"].firstMatch
        guard delete.waitForExistence(timeout: 5) else {
            XCTFail("No Delete swipe action.")
            return
        }
        delete.tap()
        let alert = app.alerts["Delete Transaction?"]
        guard alert.waitForExistence(timeout: 5) else {
            XCTFail("No confirmation.")
            return
        }
        XCTAssertTrue(alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", label)).firstMatch.exists,
                      "The question names the row that was swiped (\(label)).")
        alert.buttons["Delete"].tap()
        settle(seconds: 2)
        XCTAssertFalse(app.alerts.firstMatch.exists, "No error after a delete that saved.")
        XCTAssertEqual(sameRows(), sameLabelBefore - 1, "Exactly the swiped transaction is gone.")
        capture(name)
    }

    /// A transaction row, not a date header: it shows an amount.
    private static func isTransactionRow(_ cell: XCUIElement) -> Bool {
        texts(in: cell).contains { $0.contains("$") }
    }

    /// The words a row shows: its own label split at commas, then the labels of the texts inside it.
    private static func texts(in cell: XCUIElement) -> [String] {
        let own = cell.label.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let inner = cell.staticTexts.allElementsBoundByIndex.map(\.label)
        return (own + inner).filter { !$0.isEmpty }
    }

    /// The swiped row and the rows under it are where they were: nothing closed up and came back.
    @MainActor
    private func assertListIsStill(row: XCUIElement, at rowFrame: CGRect, below: [XCUIElement], at belowFrames: [CGRect],
                                   _ moment: String) {
        XCTAssertTrue(row.exists, "The swiped row is still in the list \(moment).")
        XCTAssertEqual(row.frame.minY, rowFrame.minY, accuracy: 1, "The swiped row did not move \(moment).")
        for (element, frame) in zip(below, belowFrames) where element.exists {
            XCTAssertEqual(element.frame.minY, frame.minY, accuracy: 1, "A row under it did not move \(moment).")
        }
    }

    /// Opens the first transaction and asks to delete it from its own screen, then cancels.
    @MainActor
    private func detailDelete(in app: XCUIApplication, capturing name: String) {
        // A row of the demo data, found by its merchant (the list's first cell can be a header).
        let row = app.staticTexts["Fresh Mart"].firstMatch
        guard row.waitForExistence(timeout: 5), row.isHittable else {
            XCTFail("No Fresh Mart row.")
            return
        }
        row.tap()
        let delete = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Delete Transaction")).firstMatch
        _ = delete.waitForExistence(timeout: 5)
        for _ in 0..<6 where !(delete.exists && delete.isHittable) { app.swipeUp() }
        guard delete.exists, delete.isHittable else {
            XCTFail("No Delete Transaction button.")
            return
        }
        delete.tap()
        let alert = app.alerts["Delete Transaction?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "The confirmation is an alert.")
        XCTAssertTrue(alert.buttons["Cancel"].exists, "The confirmation has a Cancel button.")
        capture(name)
        if alert.buttons["Cancel"].exists { alert.buttons["Cancel"].tap() }
        settle(seconds: 1)
        XCTAssertTrue(delete.exists, "Cancel kept the transaction open.")
    }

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
    private func openTransactions(in app: XCUIApplication) -> Bool {
        let tab = app.tabBars.buttons["Transactions"]
        guard tab.waitForExistence(timeout: 90) else {
            XCTFail("No Transactions tab.")
            return false
        }
        tab.tap()
        settle(seconds: 2)
        return true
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
