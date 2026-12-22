import XCTest
import UIKit

/// Where Home's cards go, and one entry carried through Quick Add and the full editor, light and dark, on a Debug build
/// with synthetic demo data (TallySeam/App/ScreenshotDemo.swift). Run by hand through .github/workflows/screenshots.yml
/// (workflow_dispatch). The store is in memory, so nothing outlives the run.
final class NavigationExperienceUITests: XCTestCase {

    override func setUpWithError() throws { continueAfterFailure = true }

    @MainActor func testHomeAndNetWorthLight() throws { homeAndNetWorth(dark: false, prefix: "nh") }
    @MainActor func testHomeAndNetWorthDark() throws { homeAndNetWorth(dark: true, prefix: "nhd") }
    @MainActor func testSubscriptionJourneyLight() throws { subscription(dark: false, prefix: "ns") }
    @MainActor func testSubscriptionJourneyDark() throws { subscription(dark: true, prefix: "nsd") }
    @MainActor func testBillJourneyLight() throws { bill(dark: false, prefix: "nb") }
    @MainActor func testBillJourneyDark() throws { bill(dark: true, prefix: "nbd") }

    // MARK: Journeys

    /// Today is above Net Worth and shown once. Net Worth opens Net Worth, and each part of it its own screen.
    @MainActor
    private func homeAndNetWorth(dark: Bool, prefix: String) {
        let app = launch(dark: dark)
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 90))
        capture("\(prefix)01-home-top")
        let today = app.descendants(matching: .any).matching(identifier: "home.today.rings")
        let card = element("home.netWorth", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        XCTAssertEqual(today.count, 1, "Today is shown once.")
        XCTAssertLessThan(today.firstMatch.frame.minY, card.frame.minY, "Today is above Net Worth.")

        let recent = element("home.recent.row", in: app)
        if reach(recent, in: app) {
            capture("\(prefix)02-home-middle")
            recent.tap()
            XCTAssertTrue(app.staticTexts["Details"].firstMatch.waitForExistence(timeout: 10) || app.staticTexts["DETAILS"].firstMatch.exists,
                          "A recent transaction opens.")
            goBack(to: "Home", in: app)
        }
        guard reach(card, in: app) else { return }
        capture("\(prefix)03-home-net-worth")
        let shown = money(in: card.label)
        XCTAssertNotNil(shown)
        card.tap()
        XCTAssertTrue(app.navigationBars["Net Worth"].waitForExistence(timeout: 10), "The Net Worth card opens Net Worth.")
        let total = element("netWorth.total", in: app)
        XCTAssertTrue(total.waitForExistence(timeout: 5))
        XCTAssertEqual(money(in: total.label), shown, "Home and Net Worth show the same amount.")
        capture("\(prefix)04-net-worth")
        for (row, title) in [("netWorth.investments", "Investments"), ("netWorth.loans", "Loans & Debts")] {
            let part = element(row, in: app)
            guard reach(part, in: app) else { continue }
            part.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "\(row) opens \(title).")
            goBack(to: "Net Worth", in: app)
        }
        app.swipeUp()
        capture("\(prefix)05-net-worth-history")
        app.swipeUp()
        capture("\(prefix)06-net-worth-explained")
        goBack(to: "Home", in: app)
        XCTAssertTrue(card.waitForExistence(timeout: 5), "Back returns to Home.")
    }

    /// One entry: Quick Add, a suggestion taken, the full editor and back in the same sheet, then saved once.
    @MainActor
    private func subscription(dark: Bool, prefix: String) {
        let app = launch(dark: dark)
        guard openQuickAdd(in: app) else { return }
        capture("\(prefix)01-quick-add")
        enter("17.99", into: "quickAdd.amount", in: app)
        enter("Harbor Gym", into: "quickAdd.counterparty", in: app)
        hideKeyboard(in: app)
        let suggestion = element("quickAdd.suggestion", in: app)
        guard reach(suggestion, in: app) else { return }
        capture("\(prefix)02-suggestion")
        suggestion.tap()
        let effect = element("obligation.effect", in: app)
        XCTAssertTrue(effect.waitForExistence(timeout: 5))
        XCTAssertTrue(effect.label.contains("$17.99 will be recorded"), "It says what saving does: \(effect.label)")
        capture("\(prefix)03-subscription-details")
        XCTAssertEqual(element("quickAdd.save", in: app).label, "Save Subscription & Payment")

        app.buttons["Open full editor"].firstMatch.tap()
        let save = element("editor.save", in: app)
        XCTAssertTrue(save.waitForExistence(timeout: 5), "The full editor opens in the same sheet.")
        XCTAssertTrue(app.textFields.matching(NSPredicate(format: "value == %@", "17.99")).firstMatch.exists, "The amount came along.")
        XCTAssertEqual(save.label, "Save Subscription & Payment")
        capture("\(prefix)04-full-editor")
        element("editor.simple", in: app).tap()
        let amount = app.textFields["quickAdd.amount"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 5))
        XCTAssertEqual(element("quickAdd.save", in: app).label, "Save Subscription & Payment", "Nothing was lost on the way back.")
        element("quickAdd.save", in: app).tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Next renewal")).firstMatch.waitForExistence(timeout: 10))
        capture("\(prefix)05-saved")
        app.buttons["Done"].firstMatch.tap()

        app.tabBars.buttons["Settings"].tap()
        let row = app.buttons["Subscriptions"].firstMatch
        guard reach(row, in: app) else { return }
        row.tap()
        XCTAssertTrue(app.navigationBars["Subscriptions"].waitForExistence(timeout: 10))
        capture("\(prefix)06-subscriptions")
        let mine = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Harbor Gym")).firstMatch
        guard reach(mine, in: app) else { return }
        mine.tap()
        XCTAssertTrue(app.navigationBars["Harbor Gym"].waitForExistence(timeout: 10))
        capture("\(prefix)07-subscription-detail")
        let payment = element("bill.payment", in: app)
        guard reach(payment, in: app) else { return }
        payment.tap()
        XCTAssertTrue(element("transaction.obligation", in: app).waitForExistence(timeout: 10), "The payment names its subscription.")
        capture("\(prefix)08-payment-linked")
    }

    /// A bill that isn't paid yet records nothing; a recorded expense becomes a subscription without a second payment.
    @MainActor
    private func bill(dark: Bool, prefix: String) {
        let app = launch(dark: dark)
        guard openQuickAdd(in: app) else { return }
        enter("120", into: "quickAdd.amount", in: app)
        hideKeyboard(in: app)
        element("quickAdd.kind.bill", in: app).tap()
        enter("Water Service", into: "quickAdd.counterparty", in: app)
        hideKeyboard(in: app)
        let later = app.buttons["Not Paid Yet"].firstMatch
        guard reach(later, in: app) else { return }
        later.tap()
        let effect = element("obligation.effect", in: app)
        XCTAssertTrue(effect.waitForExistence(timeout: 5))
        XCTAssertTrue(effect.label.contains("No payment will be recorded today."), effect.label)
        capture("\(prefix)01-scheduled-bill")
        XCTAssertEqual(element("quickAdd.save", in: app).label, "Schedule Bill")
        element("quickAdd.save", in: app).tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "Bill Scheduled")).firstMatch.waitForExistence(timeout: 10))
        capture("\(prefix)02-bill-scheduled")
        app.buttons["Done"].firstMatch.tap()

        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 3) { app.swipeDown() }
        guard search.waitForExistence(timeout: 5) else { return XCTFail("No search field.") }
        search.tap()
        search.typeText("Water Service")
        settle(seconds: 1)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "$120.00")).firstMatch.exists, "Nothing was recorded.")
        search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 13) + "Mobile Plan")
        settle(seconds: 1)
        let expense = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Mobile Plan")).firstMatch
        guard expense.waitForExistence(timeout: 5) else { return XCTFail("No Mobile Plan expense.") }
        expense.tap()
        let convert = element("transaction.convert.subscription", in: app)
        guard reach(convert, in: app) else { return }
        capture("\(prefix)03-convert-choices")
        convert.tap()
        let save = element("convert.save", in: app)
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        capture("\(prefix)04-convert-form")
        save.tap()
        XCTAssertTrue(element("transaction.obligation", in: app).waitForExistence(timeout: 10), "The expense is now the subscription's payment.")
        capture("\(prefix)05-converted")
    }

    // MARK: Steps

    @MainActor
    private func launch(dark: Bool) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--tallyseam-screenshots", "--tallyseam-screenshots-money", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (dark ? ["--tallyseam-screenshots-dark"] : [])
        app.launch()
        let button = app.buttons["Continue"].firstMatch
        if button.waitForExistence(timeout: 4), button.isHittable { button.tap() }
        return app
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Scrolls down, then up, until the element can be tapped.
    @MainActor
    private func reach(_ target: XCUIElement, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        _ = target.waitForExistence(timeout: 5)
        for _ in 0..<8 where !isReachable(target, in: app) { app.swipeUp(velocity: .slow) }
        for _ in 0..<8 where !isReachable(target, in: app) { app.swipeDown(velocity: .slow) }
        guard isReachable(target, in: app) else {
            XCTFail("\(target) can't be reached.", file: file, line: line)
            return false
        }
        return true
    }

    /// On screen and clear of the save bar: XCTest calls a field behind the bar hittable.
    @MainActor
    private func isReachable(_ target: XCUIElement, in app: XCUIApplication) -> Bool {
        guard target.exists, target.isHittable else { return false }
        for identifier in ["quickAdd.save", "editor.save"] where target.identifier != identifier {
            let bar = app.buttons[identifier].firstMatch
            if bar.exists, target.frame.maxY > bar.frame.minY { return false }
        }
        return true
    }

    @MainActor
    private func openQuickAdd(in app: XCUIApplication) -> Bool {
        let tab = app.tabBars.buttons["Transactions"]
        guard tab.waitForExistence(timeout: 90) else { XCTFail("No Transactions tab."); return false }
        tab.tap()
        let add = app.buttons["Add transaction"].firstMatch
        guard add.waitForExistence(timeout: 10) else { XCTFail("No Add transaction button."); return false }
        add.tap()
        let found = app.textFields["quickAdd.amount"].firstMatch.waitForExistence(timeout: 10)
        XCTAssertTrue(found, "Quick Add did not open.")
        settle(seconds: 1)
        return found
    }

    /// Types and checks the result; a first keystroke sent before the field has focus can double the text.
    @MainActor
    private func enter(_ text: String, into identifier: String, in app: XCUIApplication) {
        let field = app.textFields[identifier].firstMatch
        for _ in 0..<2 {
            if app.keyboards.count > 0, !field.isHittable { hideKeyboard(in: app) }
            guard reach(field, in: app) else { return }
            field.tap()
            if let current = field.value as? String, !current.isEmpty, current != field.placeholderValue, current != "No amount" {
                app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
            }
            app.typeText(text)
            if let value = field.value as? String, value.replacingOccurrences(of: "$", with: "").hasPrefix(text) { return }
        }
        XCTFail("\(identifier) holds \(String(describing: field.value)), not \(text).")
    }

    @MainActor
    private func hideKeyboard(in app: XCUIApplication) {
        guard app.keyboards.count > 0 else { return }
        let done = app.buttons["quickAdd.keyboardDone"].firstMatch
        if done.exists, done.isHittable { done.tap() }
        settle(seconds: 1)
    }

    @MainActor
    private func goBack(to title: String, in app: XCUIApplication) {
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 10), "Back returns to \(title).")
        settle(seconds: 1)
    }

    /// The first dollar amount in a label.
    private func money(in label: String) -> String? {
        label.range(of: #"-?\$[0-9,]+\.[0-9]{2}"#, options: .regularExpression).map { String(label[$0]) }
    }

    @MainActor
    private func capture(_ name: String) {
        settle()
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func settle(seconds: TimeInterval = 1.5) {
        let pause = expectation(description: "Wait for animations to finish")
        pause.isInverted = true
        wait(for: [pause], timeout: seconds)
    }
}
