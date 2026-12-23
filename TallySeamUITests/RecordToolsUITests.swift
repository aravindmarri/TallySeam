import XCTest

/// Check Records (Settings › Loans & Debts) and Update Price (Settings › Investments) on a Debug build with synthetic demo
/// data. Every step also takes its picture (`fc-20` to `fc-23`). The states of Check Records, with links broken on purpose,
/// come from TallySeam/App/ScreenshotDemoRecords.swift and exist only in Debug builds.
final class RecordToolsUITests: XCTestCase {
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let dark = ["--tallyseam-screenshots-dark"]
    private static let holdings = ["--tallyseam-screenshots-money"]

    override func setUpWithError() throws { continueAfterFailure = true }

    // MARK: Check Records

    @MainActor func testRecordsThatAgree() throws {
        let app = launch(["--tallyseam-records=agreeing"])
        guard openCheck(app) else { return }
        let result = element("checkRecords.result", in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        XCTAssertTrue(result.label.contains("Everything agrees"), result.label)
        XCTAssertFalse(issues(in: app).firstMatch.exists)
        capture("fc-20-loan-check", app)

        let again = element("checkRecords.runAgain", in: app)
        XCTAssertGreaterThanOrEqual(again.frame.height.rounded(), 44)
        again.tap()
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        XCTAssertTrue(result.label.contains("Everything agrees"), "Checking again finds the same.")
        swipeUp(app)
        capture("fc-20b-loan-check-lower", app)
    }

    @MainActor func testWhatDoesNotAgreeIsExplainedAndOpensItsRecords() throws {
        let app = launch(["--tallyseam-records=broken"])
        guard openCheck(app) else { return }
        let result = element("checkRecords.result", in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        XCTAssertTrue(result.label.contains("5 things to correct"), result.label)
        capture("fc-21-loan-check-issues", app)
        XCTAssertFalse(words(app).contains("$"), "Findings never state an amount.")

        // A payment for a loan that isn't there: the transaction opens, the loan says why it can't.
        let stray = element("checkRecords.issue.paymentLoanMissing", in: app)
        guard reach(stray, in: app) else { return }
        stray.tap()
        XCTAssertTrue(element("recordIssue.gone", in: app).waitForExistence(timeout: 10))
        settle()
        capture("fc-21b-loan-check-explained", app)
        let open = element("recordIssue.open", in: app)
        guard reach(open, in: app) else { return }
        open.tap()
        XCTAssertTrue(app.navigationBars["Riverside Lending"].waitForExistence(timeout: 10), "It opens the transaction itself.")

        // Corrected by the person, on the transaction's own screen, with the words the explanation used.
        let remove = app.buttons["Remove From Loan"].firstMatch
        guard reach(remove, in: app) else { return }
        remove.tap()
        settle()
        back(app)
        XCTAssertTrue(element("recordIssue.settled", in: app).waitForExistence(timeout: 10), "Coming back checks again.")
        XCTAssertFalse(app.staticTexts["What You Can Do"].exists, "Nothing is left to do.")
        capture("fc-21c-loan-check-corrected", app)
        back(app)
        XCTAssertTrue(result.waitForExistence(timeout: 10))
        let fewer = NSPredicate(format: "label CONTAINS %@", "4 things to correct")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: fewer, object: result)], timeout: 10), .completed, result.label)

        // A loan opens its own screen too.
        let loan = element("checkRecords.issue.noReportedBalance", in: app)
        guard reach(loan, in: app) else { return }
        loan.tap()
        guard reach(element("recordIssue.open", in: app), in: app) else { return }
        element("recordIssue.open", in: app).tap()
        XCTAssertTrue(app.navigationBars["Furniture plan"].waitForExistence(timeout: 10))
    }

    @MainActor func testCheckingAndFailing() throws {
        var app = launch(["--tallyseam-records=checking"])
        guard openCheck(app) else { return }
        XCTAssertTrue(element("checkRecords.progress", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(element("checkRecords.result", in: app).exists, "There is no result before there is one.")
        capture("fc-20c-loan-check-running", app)

        app = launch(["--tallyseam-records=unreadable"])
        guard openCheck(app) else { return }
        let result = element("checkRecords.result", in: app)
        XCTAssertTrue(result.waitForExistence(timeout: 15))
        XCTAssertTrue(result.label.contains("couldn't be checked"), result.label)
        XCTAssertTrue(app.buttons["Try Again"].firstMatch.isHittable)
        capture("fc-20d-loan-check-failed", app)
    }

    // MARK: Update Price

    @MainActor func testUpdatingAPrice() throws {
        let app = launch(Self.holdings)
        guard openInvestments(app) else { return }
        for ticker in ["TOTL", "WRLD"] {
            let button = element("holding.updatePrice.\(ticker)", in: app)
            guard reach(button, in: app) else { continue }
            XCTAssertGreaterThanOrEqual(button.frame.height.rounded(), 44)
            XCTAssertTrue(button.label.contains("Update price of"), button.label)
        }
        let button = element("holding.updatePrice.TOTL", in: app)
        guard reach(button, in: app) else { return }
        button.tap()
        let field = element("updatePrice.field", in: app), save = saveButton(app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertFalse(save.isEnabled, "Nothing to save yet.")

        field.typeText("12.3456")
        XCTAssertTrue(element("updatePrice.invalid", in: app).waitForExistence(timeout: 5))
        XCTAssertLessThan(element("updatePrice.invalid", in: app).frame.maxY, app.keyboards.firstMatch.frame.minY, "The reason isn't behind the number pad.")
        XCTAssertFalse(save.isEnabled)
        capture("fc-22b-price-update-refused", app)
        clear(field, "12.3456")

        field.typeText("255.00")
        settle()
        XCTAssertTrue(save.isEnabled)
        capture("fc-22-price-update", app)
        swipeUp(app)
        XCTAssertTrue(words(app).contains("$3,060.00"), "Twelve shares at the typed price.")
        capture("fc-22c-price-update-lower", app)
        save.tap()

        XCTAssertTrue(app.navigationBars["Investments"].waitForExistence(timeout: 10))
        settle()
        for _ in 0..<4 { swipeDown(app) }
        let shown = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "$3,060.00")).firstMatch
        XCTAssertTrue(shown.waitForExistence(timeout: 10), "The portfolio follows.")
        capture("fc-23-portfolio-updated", app)
    }

    /// The same price can be confirmed without typing it.
    @MainActor func testConfirmingAPrice() throws {
        let app = launch(Self.holdings)
        guard openInvestments(app) else { return }
        let button = element("holding.updatePrice.WRLD", in: app)
        guard reach(button, in: app) else { return }
        button.tap()
        let same = element("updatePrice.same", in: app)
        guard same.waitForExistence(timeout: 10) else { return XCTFail("No sheet.") }
        same.tap()
        settle()
        XCTAssertEqual(element("updatePrice.field", in: app).value as? String, "96.40")
        XCTAssertTrue(words(app).contains("This is the price you already have."))
        capture("fc-22d-price-confirm", app)
        saveButton(app).tap()
        XCTAssertTrue(app.navigationBars["Investments"].waitForExistence(timeout: 10))
    }

    // MARK: Dark mode and the largest text

    @MainActor func testDarkAndTheLargestText() throws {
        for (name, extra) in [("dark", Self.dark), ("largest", Self.largest)] {
            var app = launch(["--tallyseam-records=agreeing"] + extra)
            if openCheck(app) {
                XCTAssertTrue(element("checkRecords.result", in: app).waitForExistence(timeout: 15), name)
                capture("fc-20-loan-check-\(name)", app)
            }
            app = launch(["--tallyseam-records=broken"] + extra)
            if openCheck(app) {
                XCTAssertTrue(element("checkRecords.result", in: app).waitForExistence(timeout: 15), name)
                capture("fc-21-loan-check-issues-\(name)", app)
                let stray = element("checkRecords.issue.paymentLoanMissing", in: app)
                if reach(stray, in: app) {
                    stray.tap()
                    settle(2)
                    capture("fc-21b-loan-check-explained-\(name)", app)
                }
            }
            app = launch(Self.holdings + extra)
            guard openInvestments(app) else { continue }
            let button = element("holding.updatePrice.TOTL", in: app)
            guard reach(button, in: app) else { continue }
            button.tap()
            let field = element("updatePrice.field", in: app), save = saveButton(app)
            // The largest text pushes the field below the screen, and a list only makes what is near the screen.
            guard app.navigationBars["Update Price"].waitForExistence(timeout: 10), reach(field, in: app) else { XCTFail("\(name): no field."); continue }
            field.tap()
            field.typeText("255.00")
            settle()
            XCTAssertTrue(save.isHittable && save.isEnabled, "\(name): Save stays in reach above the keyboard.")
            capture("fc-22-price-update-\(name)", app)
            save.tap()
            XCTAssertTrue(app.navigationBars["Investments"].waitForExistence(timeout: 10), name)
            settle()
            capture("fc-23-portfolio-updated-\(name)", app)
        }
    }

    // MARK: Helpers

    @MainActor
    private func launch(_ extra: [String]) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--tallyseam-screenshots", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
        return app
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// The button itself: what the bar puts around it has the same identifier and is never disabled.
    @MainActor
    private func saveButton(_ app: XCUIApplication) -> XCUIElement { app.buttons["updatePrice.save"].firstMatch }

    @MainActor
    private func issues(in app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "checkRecords.issue."))
    }

    @MainActor
    private func words(_ app: XCUIApplication) -> String {
        app.staticTexts.allElementsBoundByIndex.filter(\.exists).map(\.label).joined(separator: "\n")
    }

    @MainActor
    private func openFromSettings(_ row: XCUIElement, title: String, in app: XCUIApplication) -> Bool {
        let tab = app.tabBars.buttons["Settings"].firstMatch
        guard tab.waitForExistence(timeout: 90) else { XCTFail("No Settings tab."); return false }
        settle()
        tab.tap()
        settle()
        guard reach(row, in: app) else { return false }
        row.tap()
        let open = app.navigationBars[title].waitForExistence(timeout: 10)
        XCTAssertTrue(open, "\(title) opens.")
        settle()
        return open
    }

    @MainActor
    private func openCheck(_ app: XCUIApplication) -> Bool {
        guard openFromSettings(element("settings.loans", in: app), title: "Loans & Debts", in: app) else { return false }
        let row = element("loans.checkRecords", in: app)
        guard reach(row, in: app) else { return false }
        row.tap()
        let open = app.navigationBars["Check Records"].waitForExistence(timeout: 10)
        XCTAssertTrue(open, "Check Records opens.")
        return open
    }

    @MainActor
    private func openInvestments(_ app: XCUIApplication) -> Bool {
        openFromSettings(app.buttons["Investments"].firstMatch, title: "Investments", in: app)
    }

    @MainActor
    private func back(_ app: XCUIApplication) {
        app.navigationBars.buttons.element(boundBy: 0).tap()
        settle()
    }

    @MainActor
    private func clear(_ field: XCUIElement, _ typed: String) {
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count))
    }

    /// Scrolls until the element can be tapped clear of the bars.
    @MainActor
    private func reach(_ target: XCUIElement, in app: XCUIApplication, margin: CGFloat = 100) -> Bool {
        let height = app.windows.firstMatch.frame.height
        func isClear() -> Bool { target.exists && target.isHittable && target.frame.minY > margin && target.frame.maxY < height - margin + 60 }
        for _ in 0..<22 where !isClear() {
            let isAbove = target.exists && target.frame.height > 0 && target.frame.midY < height / 2
            if isAbove { swipeDown(app) } else { swipeUp(app) }
        }
        XCTAssertTrue(target.exists && target.isHittable, "Can't be reached: \(target)")
        return target.exists && target.isHittable
    }

    @MainActor
    private func swipeUp(_ app: XCUIApplication) { drag(app, from: 0.62, to: 0.34) }

    @MainActor
    private func swipeDown(_ app: XCUIApplication) { drag(app, from: 0.34, to: 0.62) }

    /// Along the margin, so no control is touched.
    @MainActor
    private func drag(_ app: XCUIApplication, from: Double, to: Double) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: from)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: to)))
        settle(0.6)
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
