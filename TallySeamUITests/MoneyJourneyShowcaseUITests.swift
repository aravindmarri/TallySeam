import XCTest
import UIKit

/// Loan and investment journeys, light and dark, on a Debug build filled with synthetic demo data plus one loan and two
/// holdings (`--tallyseam-screenshots-money`, TallySeam/App/ScreenshotDemo.swift). Run by hand through
/// .github/workflows/screenshots.yml (workflow_dispatch). The store is in memory, so nothing outlives the run.
final class MoneyJourneyShowcaseUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor
    func testLoanJourneyLight() throws {
        try loanJourney(dark: false, prefix: "lj")
    }

    @MainActor
    func testLoanJourneyDark() throws {
        try loanJourney(dark: true, prefix: "ljd")
    }

    @MainActor
    func testInvestmentJourneyLight() throws {
        try investmentJourney(dark: false, prefix: "ij")
    }

    @MainActor
    func testInvestmentJourneyDark() throws {
        try investmentJourney(dark: true, prefix: "ijd")
    }

    // MARK: Journeys

    /// Loans & Debts, the loan, one payment recorded, then the same payment again: the app asks before recording a
    /// second payment of the same amount on the same day. Then Quick Add with the loan as the destination.
    @MainActor
    private func loanJourney(dark: Bool, prefix: String) throws {
        let app = launch(dark: dark)
        guard openSettingsRow("settings.loans", in: app) else { return }
        settle(seconds: 1)
        capture("\(prefix)01-loans-dashboard")

        // The loan's own row (its label starts with the name and kind); the upcoming payment row records a payment.
        let loan = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Car loan, Auto loan")).firstMatch
        guard loan.waitForExistence(timeout: 10) else { return XCTFail("No Car loan row.") }
        for _ in 0..<4 where !loan.isHittable { app.swipeUp() }
        loan.tap()
        let record = app.descendants(matching: .any)["loan.recordPayment"].firstMatch
        guard record.waitForExistence(timeout: 10) else { return XCTFail("No Record Payment button.") }
        capture("\(prefix)02-loan-detail")

        // First payment: recorded once, as cash paid (no breakdown is guessed).
        guard recordPayment("662.77", using: record, in: app) else { return }
        XCTAssertTrue(app.staticTexts["Payment recorded"].waitForExistence(timeout: 10), "The payment was recorded.")
        capture("\(prefix)03-payment-recorded")
        app.buttons["loanPayment.done"].firstMatch.tap()
        settle(seconds: 1)
        capture("\(prefix)04-loan-after-payment")

        // The same payment again: the store finds it and the person decides.
        guard recordPayment("662.77", using: record, in: app) else { return }
        let alert = app.alerts["Record Another Payment?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10), "A second payment of the same amount on the same day asks first.")
        capture("\(prefix)05-duplicate-payment-question")
        if alert.buttons["Cancel"].exists { alert.buttons["Cancel"].tap() }
        settle(seconds: 1)
        let cancel = app.navigationBars.buttons["Cancel"].firstMatch
        if cancel.exists, cancel.isHittable { cancel.tap() }
        settle(seconds: 1)

        // Quick Add: a transfer to the loan is a loan payment.
        guard openQuickAdd(in: app) else { return }
        type("662.77", into: "quickAdd.amount", in: app)
        selectType("Transfer", in: app)
        guard chooseDestination(startingWith: "Car loan", in: app) else { return }
        let chosen = app.descendants(matching: .any)["quickAdd.destination"].firstMatch
        XCTAssertTrue(chosen.waitForExistence(timeout: 5))
        XCTAssertTrue(chosen.label.contains("Car loan"), "The loan is the chosen destination.")
        capture("\(prefix)06-quick-add-loan-payment")
    }

    /// Investments, then a trade from Quick Add: a price typed for a US dollar holding is cleared, with a note, when
    /// the euro holding is chosen, so no amount is read in the wrong currency.
    @MainActor
    private func investmentJourney(dark: Bool, prefix: String) throws {
        let app = launch(dark: dark)
        guard openSettingsRow("Investments", in: app) else { return }
        XCTAssertTrue(app.staticTexts["TOTL"].firstMatch.waitForExistence(timeout: 10) ||
                      app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "TOTL")).firstMatch.exists,
                      "The demo holding is listed.")
        settle(seconds: 1)
        capture("\(prefix)01-investments")

        guard openQuickAdd(in: app) else { return }
        selectType("Transfer", in: app)
        guard chooseDestination(startingWith: "Buy or sell an investment", in: app) else { return }
        guard tapButton("Continue to Trade", in: app) else { return }
        let title = app.navigationBars["Record a Purchase"].firstMatch
        guard title.waitForExistence(timeout: 10) else { return XCTFail("The trade form did not open.") }

        // A US dollar holding first, with a price typed.
        guard pickHolding(startingWith: "TOTL", in: app) else { return }
        // The trade form's fields, not Quick Add's amount field under the sheet (its placeholder is also 0).
        let shares = app.textFields.matching(NSPredicate(format: "placeholderValue == %@ AND identifier != %@", "0", "quickAdd.amount")).firstMatch
        if shares.waitForExistence(timeout: 5) { enter("2", into: shares, in: app) } else { XCTFail("No Shares field.") }
        // Price per share comes before Fees; both show 0.00 when empty.
        let price = app.textFields.matching(NSPredicate(format: "placeholderValue == %@ AND identifier != %@", "0.00", "quickAdd.amount")).firstMatch
        if price.exists { enter("250.00", into: price, in: app) } else { XCTFail("No price field.") }
        settle(seconds: 1)
        capture("\(prefix)02-trade-in-usd")

        // Then the euro holding: the typed price is cleared and the note says why.
        guard pickHolding(startingWith: "WRLD", in: app) else { return }
        let note = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Price and fees were cleared")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5), "Changing to a euro holding clears the US dollar price.")
        XCTAssertFalse(app.textFields.matching(NSPredicate(format: "value == %@", "250.00")).firstMatch.exists,
                       "The old price is gone.")
        capture("\(prefix)03-trade-price-cleared-for-eur")
        let cancel = app.navigationBars.buttons["Cancel"].firstMatch
        if cancel.exists, cancel.isHittable { cancel.tap() }
    }

    // MARK: Steps

    @MainActor
    private func launch(dark: Bool) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        var arguments = ["--tallyseam-screenshots", "--tallyseam-screenshots-money", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        if dark { arguments.append("--tallyseam-screenshots-dark") }
        app.launchArguments = arguments
        app.launch()
        let button = app.buttons["Continue"].firstMatch
        if button.waitForExistence(timeout: 4), button.isHittable { button.tap() }
        return app
    }

    /// Opens a row of the Settings tab, by accessibility identifier or title.
    @MainActor
    private func openSettingsRow(_ key: String, in app: XCUIApplication) -> Bool {
        let tab = app.tabBars.buttons["Settings"]
        guard tab.waitForExistence(timeout: 90) else {
            XCTFail("No Settings tab.")
            return false
        }
        tab.tap()
        var row = app.descendants(matching: .any)[key].firstMatch
        if !row.waitForExistence(timeout: 5) { row = app.buttons.matching(NSPredicate(format: "label == %@", key)).firstMatch }
        for _ in 0..<4 where !(row.exists && row.isHittable) { app.swipeUp() }
        guard row.exists, row.isHittable else {
            XCTFail("No \(key) row in Settings.")
            return false
        }
        row.tap()
        return true
    }

    @MainActor
    private func recordPayment(_ amount: String, using button: XCUIElement, in app: XCUIApplication) -> Bool {
        guard button.exists, button.isHittable else {
            XCTFail("Record Payment is not reachable.")
            return false
        }
        button.tap()
        let field = app.textFields["loanPayment.amount"].firstMatch
        guard field.waitForExistence(timeout: 10) else {
            XCTFail("The payment form did not open.")
            return false
        }
        enter(amount, into: field, in: app)
        let save = app.buttons["loanPayment.save"].firstMatch
        guard save.exists else {
            XCTFail("No Save button.")
            return false
        }
        save.tap()
        return true
    }

    /// Types into a field and checks what it holds. A first keystroke that arrives before the field has focus can be
    /// sent again by XCUITest, doubling the text, so the field is cleared and typed once more when it doesn't match.
    @MainActor
    private func enter(_ text: String, into field: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<2 {
            field.tap()
            if let current = field.value as? String, !current.isEmpty, current != field.placeholderValue {
                app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
            }
            app.typeText(text)
            if (field.value as? String) == text { return }
        }
        XCTFail("The field holds \(field.value as? String ?? "nothing"), not \(text).")
    }

    @MainActor
    private func openQuickAdd(in app: XCUIApplication) -> Bool {
        let tab = app.tabBars.buttons["Transactions"]
        guard tab.waitForExistence(timeout: 20) else {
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
    private func chooseDestination(startingWith title: String, in app: XCUIApplication) -> Bool {
        guard tap("quickAdd.destination", in: app) else { return false }
        settle(seconds: 1)
        let row = app.collectionViews.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.collectionViews.firstMatch.swipeUp() }
        guard row.exists, row.isHittable else {
            XCTFail("No \(title) destination.")
            return false
        }
        row.tap()
        settle(seconds: 1)
        return true
    }

    @MainActor
    private func tapButton(_ label: String, in app: XCUIApplication) -> Bool {
        dismissKeyboard(in: app)
        let button = app.buttons[label].firstMatch
        for _ in 0..<5 where !(button.exists && button.isHittable) { app.scrollViews.firstMatch.swipeUp() }
        guard button.exists, button.isHittable else {
            XCTFail("No \(label) button.")
            return false
        }
        button.tap()
        return true
    }

    @MainActor
    private func pickHolding(startingWith ticker: String, in app: XCUIApplication) -> Bool {
        // The trade form's picker ("Holding, New holding" or "Holding, TOTL, …"), not Quick Add's destination row
        // ("Holding, Buy or sell an investment") under the sheet.
        let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ AND NOT (label CONTAINS %@)",
                                                      "Holding, ", "Buy or sell")).firstMatch
        guard picker.waitForExistence(timeout: 5) else {
            XCTFail("No Holding picker.")
            return false
        }
        picker.tap()
        let option = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", ticker)).firstMatch
        guard option.waitForExistence(timeout: 5) else {
            XCTFail("No \(ticker) holding.")
            return false
        }
        option.tap()
        settle(seconds: 1)
        return true
    }

    @MainActor
    private func tap(_ identifier: String, in app: XCUIApplication) -> Bool {
        dismissKeyboard(in: app)
        let element = app.descendants(matching: .any)[identifier].firstMatch
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<5 where !(element.exists && element.isHittable) { scroll.swipeUp() }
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
        for _ in 0..<5 where !(segment.exists && segment.isHittable) { app.scrollViews.firstMatch.swipeDown() }
        if segment.exists, segment.isHittable { segment.tap() } else { XCTFail("No \(title) segment.") }
    }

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
