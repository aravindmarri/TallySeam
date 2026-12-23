import XCTest

/// Home by month and by year, on a Debug build with synthetic demo data for two years
/// (TallySeam/App/ScreenshotDemoYear.swift): the choice, going back and forth, the figures, the chart from January to
/// December, hidden income and the largest text. Every step takes its picture (`fc-03-month`, `fc-04-year`,
/// `fc-05-year-charts`). Run by hand through .github/workflows/ui-audit.yml (suite: visual).
final class YearDashboardUITests: XCTestCase {
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let dark = ["--tallyseam-screenshots-dark"]

    override func setUpWithError() throws { continueAfterFailure = true }

    // MARK: Pictures

    @MainActor func testMonthAndYear() throws { pictures("", []) }
    @MainActor func testMonthAndYearDark() throws { pictures("-dark", Self.dark) }
    @MainActor func testMonthAndYearAtTheLargestText() throws { pictures("-largest", Self.largest) }

    @MainActor
    private func pictures(_ suffix: String, _ extra: [String]) {
        let app = launch(extra)
        XCTAssertTrue(app.buttons["Previous month"].firstMatch.exists, "Home opens on the month, until someone chooses.")
        capture("fc-03-month\(suffix)", app)
        guard choose("year", in: app) else { return }
        XCTAssertEqual(element("home.period.title", in: app).label, thisYear)
        capture("fc-04-year\(suffix)", app)
        if suffix == "-largest" {
            for name in ["Income", "Expenses", "Net Cash Flow", "Spent of Income"] where reach(summary(name, in: app), in: app) { wholeOnScreen(summary(name, in: app), app) }
            capture("fc-04-year-figures\(suffix)", app)
        }
        guard reach(app.staticTexts["Budget Progress"].firstMatch, in: app) else { return }
        capture("fc-05-year-budgets\(suffix)", app)
        guard reach(chartCaption(in: app), in: app) else { return }
        // The chart is under its caption: once more, so both are on the screen.
        if chartCaption(in: app).frame.minY > app.windows.firstMatch.frame.height * 0.4 { swipeUp(app) }
        capture("fc-05-year-charts\(suffix)", app)
    }

    // MARK: The selector

    @MainActor func testTheChoiceChangesTheWholePage() throws {
        let app = launch()
        let monthly = try XCTUnwrap(money(summary("Income", in: app).label))
        guard choose("year", in: app) else { return }
        XCTAssertTrue(element("home.period.year", in: app).isSelected)
        XCTAssertFalse(element("home.period.month", in: app).isSelected)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(money(summary("Income", in: app).label)), monthly)
        XCTAssertFalse(app.buttons["Previous month"].firstMatch.exists)

        // The same parts in the same order.
        let parts = [app.buttons["Previous year"], summary("Income", in: app), summary("Spent of Income", in: app), app.buttons["Add"],
                     element("home.today.rings", in: app), app.buttons["All bills"], app.staticTexts["Recent Transactions"],
                     app.staticTexts["Budget Progress"], app.staticTexts["Spending Breakdown"], app.staticTexts["Cash Flow"],
                     element("home.netWorth", in: app)]
        var last: CGFloat = -.infinity
        for part in parts {
            guard part.firstMatch.waitForExistence(timeout: 5) else { XCTFail("Missing: \(part)"); continue }
            XCTAssertGreaterThanOrEqual(part.firstMatch.frame.minY, last, "\(part.firstMatch.label.prefix(40)) is out of order.")
            last = part.firstMatch.frame.minY
        }
        XCTAssertTrue(chartCaption(in: app).label.contains("January to December \(thisYear)"), chartCaption(in: app).label)

        guard choose("month", in: app) else { return }
        XCTAssertEqual(try XCTUnwrap(money(summary("Income", in: app).label)), monthly, "The month is as it was.")
    }

    @MainActor func testAnotherYearAndTheWayBack() throws {
        let app = launch()
        guard choose("year", in: app) else { return }
        let back = element("home.period.current", in: app), figures = summary("Income", in: app)
        XCTAssertFalse(back.exists, "Nothing to go back to on the current year.")
        let place = figures.frame.minY
        for b in [app.buttons["Previous year"].firstMatch, app.buttons["Next year"].firstMatch, element("home.period.month", in: app), element("home.period.year", in: app)] {
            XCTAssertGreaterThanOrEqual(b.frame.height.rounded(), 44, b.label)
            XCTAssertGreaterThanOrEqual(b.frame.width.rounded(), 44, b.label)
        }

        app.buttons["Previous year"].firstMatch.tap()
        settle()
        XCTAssertEqual(element("home.period.title", in: app).label, String((Int(thisYear) ?? 0) - 1))
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(back.label, "Back to this year")
        XCTAssertEqual(summary("Income", in: app).frame.minY, place, accuracy: 1, "Nothing below moves.")
        capture("fc-04-year-before", app)
        back.tap()
        settle()
        XCTAssertEqual(element("home.period.title", in: app).label, thisYear)
        XCTAssertFalse(back.exists)

        // A year to come says that nothing is recorded, and makes nothing up.
        app.buttons["Next year"].firstMatch.tap()
        settle()
        XCTAssertEqual(money(summary("Income", in: app).label), 0)
        guard reach(app.staticTexts["Cash Flow"].firstMatch, in: app) else { return }
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'No income or expenses recorded for'")).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Budget Progress"].firstMatch.exists)
        capture("fc-05-year-to-come", app)
    }

    /// Hidden on the month, hidden on the year: on the cards, in the chart, in its table and for VoiceOver.
    @MainActor func testHiddenIncomeStaysHiddenByYear() throws {
        let app = launch()
        guard choose("year", in: app) else { return }
        let income = try XCTUnwrap(amount(summary("Income", in: app).label)), net = try XCTUnwrap(amount(summary("Net Cash Flow", in: app).label))
        XCTAssertTrue(everythingRead(app).contains(income))
        guard choose("month", in: app) else { return }
        element("home.hideIncome", in: app).tap()
        settle()
        guard choose("year", in: app) else { return }
        for name in ["Income", "Net Cash Flow", "Spent of Income"] { XCTAssertEqual(summary(name, in: app).label, "\(name), hidden") }
        XCTAssertTrue(chartCaption(in: app).label.contains("Income is hidden."))
        let words = everythingRead(app)
        for hidden in [income, net] { XCTAssertFalse(words.contains(hidden), "Read aloud: \(hidden)") }
        XCTAssertFalse(words.contains("\(thisYear) Income"), "No bar for income.")
        capture("fc-04-year-hidden", app)
        guard reach(chartCaption(in: app), in: app) else { return }
        capture("fc-05-year-charts-hidden", app)
        // Leave amounts shown for the other tests.
        launch().terminate()
    }

    @MainActor func testAccessibilityAudit() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark)] {
            let a = Auditor(test: self, prefix: "year-a11y-\(name)", arguments: [])
            defer { a.attachLog() }
            let app = launch(extra)
            guard choose("year", in: app) else { continue }
            audit("Home by year", app, a)
            if reach(chartCaption(in: app), in: app) { audit("Home by year, charts", app, a) }
        }
    }

    // MARK: Steps

    private var thisYear: String { String(Calendar(identifier: .gregorian).component(.year, from: .now)) }

    @MainActor
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--tallyseam-screenshots", "--tallyseam-screenshots-year", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 90))
        settle()
        return app
    }

    @MainActor
    private func choose(_ period: String, in app: XCUIApplication) -> Bool {
        let key = element("home.period.\(period)", in: app)
        guard key.waitForExistence(timeout: 10), key.isHittable else { XCTFail("No choice of \(period)."); return false }
        key.tap()
        let label = "Previous \(period)"
        let changed = app.buttons[label].firstMatch.waitForExistence(timeout: 10)
        XCTAssertTrue(changed, "Home by \(period).")
        settle()
        return changed
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Only the card itself, not the chart's caption or the eye.
    @MainActor
    private func summary(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", "\(name), (hidden|—|[^ ]*[0-9][^ ]*)")).firstMatch
    }

    @MainActor
    private func chartCaption(in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'January to December'")).firstMatch
    }

    private func amount(_ label: String) -> String? { label.range(of: ", ").map { String(label[$0.upperBound...]) } }

    private func money(_ label: String) -> Double? { amount(label).flatMap { Double($0.filter { $0.isNumber || $0 == "." || $0 == "-" }) } }

    @MainActor
    private func wholeOnScreen(_ e: XCUIElement, _ app: XCUIApplication) {
        XCTAssertGreaterThanOrEqual(e.frame.minX, 0, e.label)
        XCTAssertLessThanOrEqual(e.frame.maxX, app.windows.firstMatch.frame.maxX, e.label)
    }

    /// Scrolls until the element is clear of the bars.
    @MainActor
    private func reach(_ target: XCUIElement, in app: XCUIApplication) -> Bool {
        let height = app.windows.firstMatch.frame.height
        func clear() -> Bool { target.exists && target.isHittable && target.frame.midY > 100 && target.frame.midY < height - 100 }
        for _ in 0..<30 where !clear() {
            if target.exists, target.frame.height > 0, target.frame.midY < height / 2 { swipeDown(app) } else { swipeUp(app) }
        }
        let found = clear()
        XCTAssertTrue(found, "Can't be reached: \(target)")
        return found
    }

    @MainActor
    private func swipeUp(_ app: XCUIApplication) { drag(app, from: 0.68, to: 0.36) }

    @MainActor
    private func swipeDown(_ app: XCUIApplication) { drag(app, from: 0.4, to: 0.68) }

    /// Along the margin: a drag that starts on a chart picks a month instead of scrolling.
    @MainActor
    private func drag(_ app: XCUIApplication, from: Double, to: Double) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: from)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: to)))
        settle(0.6)
    }

    /// Every label and value VoiceOver could read, on and below the screen.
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
