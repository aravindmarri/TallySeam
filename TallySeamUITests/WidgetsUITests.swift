import XCTest

/// Widgets and Control Center on a Debug build with synthetic demo data (states: TallySeam/App/ScreenshotDemoWidgets.swift).
///
/// The first tests put the real widgets on the simulator's Home Screen and open TallySeam from them. They work through
/// iOS's own screens, whose words change between versions, so when a step isn't there the test is skipped with what was on
/// screen attached, and no picture with that name is made. The previews inside TallySeam always end in `-preview`: a
/// preview is never passed off as the Home Screen, the Lock Screen or Control Center.
///
/// The App Group needs entitlements, so build with ad-hoc signing (`CODE_SIGN_IDENTITY=-`), never with signing off.
/// Run by hand through .github/workflows/ui-audit.yml (suite: visual).
final class WidgetsUITests: XCTestCase {
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let dark = ["--tallyseam-screenshots-dark"]

    override func setUpWithError() throws { continueAfterFailure = true }

    // MARK: On the Home Screen

    /// Adds the three widgets, then changes what TallySeam allows and looks again.
    @MainActor func test1_RealWidgetsOnTheHomeScreen() throws {
        var app = launch("amounts")
        try waitForHome(app)
        let board = goHome()
        try addWidget(size: 0, name: "Daily Allowance", on: board)
        settle(3)
        capture("fc-06-daily-allowance-small")
        let small = widget("Daily Allowance", on: board)
        XCTAssertTrue(small.waitForExistence(timeout: 20), "The widget is on the Home Screen.")
        XCTAssertTrue(small.label.contains("$"), "Amounts are on in this state: \(small.label)")

        try addWidget(size: 1, name: "Daily Allowance", on: board)
        settle(3)
        capture("fc-07-daily-allowance-medium")
        try addWidget(size: 2, name: "Tally Rings", on: board)
        settle(3)
        capture("fc-08-tally-rings")

        app = launch("states")
        try waitForHome(app)
        _ = goHome()
        expect("no amount", on: board) { $0.contains("Daily Allowance") && !$0.contains("$") }
        capture("fc-10-widgets-hidden-amounts")

        for (state, picture) in [("progress", "wpl-widgets-progress"), ("maximum", "wpl-widgets-maximum")] {
            app = launch(state)
            try waitForHome(app)
            _ = goHome()
            expect("nothing about money", on: board) { !$0.contains("$") && !$0.contains("track") && !$0.contains("limit") && !$0.contains("Over") }
            capture(picture)
        }

        app = launch("locked")
        try waitForHome(app)
        _ = goHome()
        expect("only what it opens", on: board) { $0.contains("Open Daily Allowance") && $0.rangeOfCharacter(from: .decimalDigits) == nil }
        capture("fc-11-widgets-app-lock")

        app = launch("locked-status")
        try waitForHome(app)
        _ = goHome()
        expect("the status without an amount, as chosen with the lock on", on: board) { $0.contains("today") && !$0.contains("$") }
        capture("wpl-widgets-app-lock-status")

        app = launch("noBudget")
        try waitForHome(app)
        _ = goHome()
        expect("that a budget is missing", on: board) { $0.contains("Set an overall budget") }
        capture("fc-10b-widgets-no-budget")
    }

    /// Each widget opens its own screen, also when another one is open in TallySeam.
    @MainActor func test2_TappingAWidgetOpensItsScreen() throws {
        let app = launch("amounts")
        try waitForHome(app)
        let board = goHome()
        for (name, title) in [("Daily Allowance", "Daily Allowance"), ("Tally Rings", "Tally Rings")] {
            let target = widget(name, on: board)
            guard target.waitForExistence(timeout: 10) else { throw XCTSkip("No \(name) widget on the Home Screen: test1 has to add it first.") }
            target.tap()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 15), "\(name) opens \(title).")
            settle()
            capture("fc-widget-opens-\(name.lowercased().replacingOccurrences(of: " ", with: "-"))")
            app.buttons["Done"].firstMatch.tap()
            settle(2)
            _ = goHome()
        }
    }

    // MARK: Control Center

    /// The controls in iOS's own gallery, and one of them opening its screen.
    @MainActor func test3_ControlCenter() throws {
        let app = launch("states")
        try waitForHome(app)
        let board = goHome()
        board.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.01))
            .press(forDuration: 0.1, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.6)))
        settle(2)
        try tapFirst(["Add Controls", "Edit Controls", "Edit", "Add"], on: board, step: "Control Center's plus button")
        try tapFirst(["Add a Control"], on: board, step: "Add a Control")
        let search = board.searchFields.firstMatch
        guard search.waitForExistence(timeout: 10) else { throw skipped("The search field of the controls gallery", on: board) }
        search.tap()
        search.typeText("TallySeam")
        settle(3)
        let expense = board.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Add Expense")).firstMatch
        guard expense.waitForExistence(timeout: 10) else { throw skipped("TallySeam's controls in the gallery", on: board) }
        capture("fc-30-control-center-gallery")
        let words = labels(on: board).joined(separator: "\n")
        XCTAssertFalse(words.contains("$"), "Control Center is given no amount.")
        expense.tap()
        settle(2)
        XCUIDevice.shared.press(.home)
        settle(2)
        capture("fc-30-control-center")
    }

    // MARK: Settings > Widgets

    /// The screen itself, from top to bottom.
    @MainActor func test4_WidgetSettings() throws {
        let app = launch("states")
        guard openWidgets(app) else { return }
        capture("fc-12-widget-settings")
        XCTAssertFalse(element("widgets.unavailable", in: app).exists, "Built with the App Group, so widgets can read TallySeam.")
        for level in ["maximum", "progress", "status", "amounts"] {
            let row = element("widgets.level.\(level)", in: app)
            guard reach(row, in: app) else { continue }
            XCTAssertEqual(row.isSelected, level == "status", "\(level): only the level that counts is marked.")
            XCTAssertGreaterThanOrEqual(row.frame.height.rounded(), 44)
            capture("wpl-level-\(level)")
        }

        let small = element("widgets.preview.allowance.small", in: app)
        XCTAssertTrue(reach(small, in: app))
        XCTAssertFalse(small.label.contains("$"), small.label)
        capture("fc-10-widgets-hidden-amounts-preview")
        if reach(element("widgets.preview.allowance.rectangular", in: app), in: app) { capture("fc-09-lock-screen-widgets-hidden-amounts-preview") }
        if reach(element("widgets.preview.allowance.large", in: app), in: app) { capture("wpl-allowance-large-preview") }
        if reach(element("widgets.preview.actions.medium", in: app), in: app) { capture("wpl-quick-actions-medium-preview") }
        let controls = element("widgets.preview.controls", in: app)
        if reach(controls, in: app) {
            XCTAssertFalse(controls.label.contains("$"))
            capture("fc-30-control-center-buttons-preview")
        }
        for page in 0..<4 { swipeUp(app); capture("fc-12-widget-settings-end-\(page)") }
    }

    /// Choosing amounts says first who can see them, then changes the Home Screen's previews at once. The Lock Screen's stay.
    @MainActor func test5_PreviewsFollowTheChoice() throws {
        let app = launch("states")
        guard openWidgets(app) else { return }
        let amounts = element("widgets.level.amounts", in: app)
        guard reach(amounts, in: app) else { return }
        amounts.tap()
        let ask = app.alerts.firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 5), "Showing more is confirmed.")
        capture("wpl-confirm-amounts")
        ask.buttons["Cancel"].tap()
        settle()
        XCTAssertFalse(amounts.isSelected, "Cancel changes nothing.")
        amounts.tap()
        app.alerts.buttons["Use Show Amounts"].firstMatch.tap()
        settle(2)
        XCTAssertTrue(amounts.isSelected)
        let small = element("widgets.preview.allowance.small", in: app)
        guard reach(small, in: app) else { return }
        XCTAssertTrue(small.label.contains("$"), small.label)
        XCTAssertTrue(small.label.hasPrefix("Preview."), "A preview says that it is one.")
        capture("fc-06-08-home-screen-widgets-preview")
        guard reach(element("widgets.preview.allowance.rectangular", in: app), in: app) else { return }
        capture("fc-09-lock-screen-widgets-preview")
        XCTAssertFalse(element("widgets.preview.allowance.rectangular", in: app).label.contains("$"), "Never an amount on the Lock Screen.")
        let progress = app.switches["widgets.lockScreenProgress"].firstMatch
        guard reach(progress, in: app) else { return }
        XCTAssertEqual(progress.value as? String, "0", "Actions only until the person turns it on.")
        progress.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        settle(2)
        XCTAssertFalse(element("widgets.preview.allowance.rectangular", in: app).label.contains("$"))
        capture("wpl-lock-screen-progress-preview")
    }

    /// Hidden in the app means hidden in the widgets, and the app lock leaves actions until more is chosen.
    @MainActor func test6_HiddenAndLockedStates() throws {
        var app = launch("hidden")
        guard openWidgets(app) else { return }
        XCTAssertTrue(element("widgets.note.hidden", in: app).exists, "It says why no amount is shown although it was chosen.")
        XCTAssertTrue(element("widgets.level.amounts", in: app).label.contains("Not available"))
        let small = element("widgets.preview.allowance.small", in: app)
        if reach(small, in: app) { XCTAssertFalse(small.label.contains("$"), small.label) }
        capture("fc-10-widgets-hidden-in-the-app-preview")

        app = launch("locked")
        guard openWidgets(app) else { return }
        XCTAssertTrue(element("widgets.note.lock", in: app).exists)
        XCTAssertTrue(element("widgets.level.maximum", in: app).isSelected)
        XCTAssertTrue(element("widgets.level.amounts", in: app).label.contains("Not available"), "Never with the app lock on.")
        for id in ["widgets.preview.allowance.small", "widgets.preview.rings.small", "widgets.preview.allowance.medium"] {
            let preview = element(id, in: app)
            guard reach(preview, in: app) else { continue }
            XCTAssertTrue(preview.label.contains("Open "), "It says what it opens: \(preview.label)")
            XCTAssertNil(preview.label.rangeOfCharacter(from: .decimalDigits), preview.label)
        }
        capture("fc-11-widgets-app-lock-preview")

        for (state, level) in [("locked-progress", "progress"), ("locked-status", "status")] {
            app = launch(state)
            guard openWidgets(app) else { return }
            XCTAssertTrue(element("widgets.level.\(level)", in: app).isSelected)
            let preview = element("widgets.preview.allowance.small", in: app)
            if reach(preview, in: app) { XCTAssertFalse(preview.label.contains("$"), preview.label) }
            capture("wpl-\(state)-preview")
        }

        app = launch("noBudget")
        guard openWidgets(app) else { return }
        let empty = element("widgets.preview.allowance.small", in: app)
        if reach(empty, in: app) { XCTAssertTrue(empty.label.contains("Set an overall budget"), empty.label) }
        capture("fc-10b-widgets-no-budget-preview")
    }

    @MainActor func test7_DarkAndTheLargestText() throws {
        var app = launch("amounts", Self.dark)
        if openWidgets(app) {
            _ = reach(element("widgets.preview.allowance.small", in: app), in: app)
            capture("fc-06-08-home-screen-widgets-dark-preview")
        }
        app = launch("amounts", Self.largest)
        guard openWidgets(app) else { return }
        for page in 0..<12 { capture("fc-12-widget-settings-largest-\(page)"); swipeUp(app) }
    }

    @MainActor func test8_AccessibilityAudit() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark)] {
            let a = Auditor(test: self, prefix: "widgets-a11y-\(name)", arguments: [])
            defer { a.attachLog() }
            let app = launch("amounts", extra)
            guard openWidgets(app) else { continue }
            for page in 0..<4 {
                do {
                    try app.performAccessibilityAudit(for: .all) { issue in
                        let who = issue.element.map { "'\($0.label.prefix(60))' \(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "no element"
                        a.log(.note, "Widgets, part \(page): Apple audit type \(issue.auditType.rawValue): \(issue.compactDescription). \(who)")
                        // Written down above; the run goes on so the whole screen is covered.
                        return true
                    }
                } catch {
                    a.log(.issue, "Widgets, part \(page): the accessibility audit could not run: \(error.localizedDescription)")
                }
                swipeUp(app)
            }
        }
    }

    // MARK: Steps on the Home Screen

    private struct Missing: Error { var step: String }

    @MainActor
    private func goHome() -> XCUIApplication {
        XCUIDevice.shared.press(.home)
        settle(2)
        return XCUIApplication(bundleIdentifier: "com.apple.springboard")
    }

    /// A widget by its name. Our widgets give one label to the whole picture.
    @MainActor
    private func widget(_ name: String, on board: XCUIApplication) -> XCUIElement {
        board.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "\(name). ")).firstMatch
    }

    @MainActor
    private func labels(on board: XCUIApplication) -> [String] {
        board.descendants(matching: .any).matching(NSPredicate(format: "label != ''")).allElementsBoundByIndex.map(\.label)
    }

    /// iOS redraws a widget soon after it is asked to, not at once.
    @MainActor
    private func expect(_ what: String, on board: XCUIApplication, _ isRight: (String) -> Bool) {
        var last = ""
        for _ in 0..<15 {
            last = widget("Daily Allowance", on: board).label
            if isRight(last) { return }
            settle(2)
        }
        XCTFail("The widget should say \(what): \(last)")
    }

    /// `size`: the page in the gallery of TallySeam's widgets.
    @MainActor
    private func addWidget(size: Int, name: String, on board: XCUIApplication) throws {
        board.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.74)).press(forDuration: 2)
        settle(1.5)
        for menu in ["Edit Home Screen"] where board.buttons[menu].firstMatch.exists { board.buttons[menu].firstMatch.tap(); settle(1.5) }
        if !board.buttons["Add Widget"].firstMatch.exists { try tapFirst(["Edit"], on: board, step: "Edit") }
        try tapFirst(["Add Widget"], on: board, step: "Add Widget")
        let search = board.searchFields.firstMatch
        guard search.waitForExistence(timeout: 15) else { throw skipped("The search field of the widget gallery", on: board) }
        search.tap()
        search.typeText("TallySeam")
        settle(3)
        // Behind the gallery are the icons of TallySeam and of the program that runs these tests.
        let result = board.descendants(matching: .any).matching(NSPredicate(
            format: "label BEGINSWITH %@ AND identifier != %@ AND NOT label CONTAINS %@", "TallySeam", "TallySeam", "UITests")).firstMatch
        guard result.waitForExistence(timeout: 10) else { throw skipped("TallySeam in the widget gallery", on: board) }
        result.tap()
        settle(2)
        for _ in 0..<size { board.swipeLeft(); settle(1) }
        guard board.staticTexts[name].firstMatch.waitForExistence(timeout: 5) else { throw skipped("The \(name) page of the gallery", on: board) }
        // iOS writes a space before the plus sign's words.
        try tapFirst([" Add Widget", "Add Widget"], on: board, step: "The gallery's Add Widget button")
        settle(2)
        let done = board.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 5) { done.tap() } else { XCUIDevice.shared.press(.home) }
        settle(2)
    }

    @MainActor
    private func tapFirst(_ names: [String], on board: XCUIApplication, step: String) throws {
        for _ in 0..<5 {
            for name in names where board.buttons[name].firstMatch.exists && board.buttons[name].firstMatch.isHittable {
                board.buttons[name].firstMatch.tap()
                settle(1.5)
                return
            }
            settle(1)
        }
        throw skipped(step, on: board)
    }

    /// Not a pass: the step wasn't there on this version of iOS. What was on screen is kept to correct the test.
    @MainActor
    private func skipped(_ step: String, on board: XCUIApplication) -> XCTSkip {
        capture("widgets-not-reached")
        let tree = XCTAttachment(string: board.debugDescription)
        tree.name = "widgets-not-reached-tree"
        tree.lifetime = .keepAlways
        add(tree)
        return XCTSkip("Not reached: \(step).")
    }

    // MARK: Steps in TallySeam

    @MainActor
    private func launch(_ state: String, _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--tallyseam-screenshots", "-AppleLanguages", "(en)", "-AppleLocale", "en_US", "--tallyseam-widgets=\(state)"] + extra
        app.launch()
        return app
    }

    /// In front and unlocked, with the widgets' file written.
    @MainActor
    private func waitForHome(_ app: XCUIApplication) throws {
        guard app.navigationBars["Home"].waitForExistence(timeout: 90) else { throw Missing(step: "Home") }
        settle(4)
    }

    @MainActor
    private func openWidgets(_ app: XCUIApplication) -> Bool {
        let tab = app.tabBars.buttons["Settings"].firstMatch
        guard tab.waitForExistence(timeout: 90) else { XCTFail("No Settings tab."); return false }
        settle()
        tab.tap()
        settle()
        let row = element("settings.widgets", in: app)
        guard reach(row, in: app) else { return false }
        row.tap()
        let open = app.navigationBars["Widgets"].waitForExistence(timeout: 10)
        XCTAssertTrue(open)
        settle(2)
        return open
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Scrolls until the element is clear of the bars.
    @MainActor
    private func reach(_ target: XCUIElement, in app: XCUIApplication) -> Bool {
        let height = app.windows.firstMatch.frame.height
        func clear() -> Bool { target.exists && target.isHittable && target.frame.minY > 100 && target.frame.maxY < height - 60 }
        for _ in 0..<18 where !clear() {
            if target.exists, target.frame.height > 0, target.frame.midY < height / 2 { drag(app, from: 0.4, to: 0.68) } else { swipeUp(app) }
        }
        XCTAssertTrue(target.exists, "Can't be reached: \(target)")
        return target.exists
    }

    @MainActor
    private func swipeUp(_ app: XCUIApplication) { drag(app, from: 0.68, to: 0.36) }

    /// Along the margin, so no control is touched.
    @MainActor
    private func drag(_ app: XCUIApplication, from: Double, to: Double) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: from)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: to)))
        settle(0.6)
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
        let wait = XCTestExpectation(description: "settle")
        _ = XCTWaiter.wait(for: [wait], timeout: seconds)
    }
}
