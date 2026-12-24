import XCTest

/// Steps shared by the tests of "Add an Entry", Getting Started and Family Sharing, on a Debug build with synthetic demo
/// data. The states come from TallySeam/App/ScreenshotDemoEntries.swift.
class EntryUITestCase: XCTestCase {
    static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    static let dark = ["--tallyseam-screenshots-dark"]

    override func setUpWithError() throws { continueAfterFailure = true }

    /// `state` nil: the demo on Home.
    @MainActor
    func launch(_ state: String?, _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--tallyseam-screenshots", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (state.map { ["--tallyseam-entry=\($0)"] } ?? []) + extra
        app.launch()
        return app
    }

    @MainActor
    func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Anything whose label contains these words.
    @MainActor
    func text(_ words: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    @MainActor
    func gone(_ element: XCUIElement) -> Bool {
        let left = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter.wait(for: [left], timeout: 8) == .completed
    }

    /// Opens a row of Settings and waits for its page.
    @MainActor
    func openSettings(_ row: XCUIElement, in app: XCUIApplication, page: String?) -> Bool {
        let tab = app.tabBars.buttons["Settings"].firstMatch
        guard tab.waitForExistence(timeout: 90) else { XCTFail("No Settings tab."); return false }
        settle()
        tab.tap()
        settle()
        guard reach(row, in: app) else { return false }
        row.tap()
        guard let page else { return true }
        let open = app.navigationBars[page].firstMatch.waitForExistence(timeout: 10)
        XCTAssertTrue(open, page)
        settle()
        return open
    }

    /// Scrolls until the element can be tapped clear of the bars.
    @MainActor
    func reach(_ target: XCUIElement, in app: XCUIApplication, margin: CGFloat = 100, down: Bool = false) -> Bool {
        let height = app.windows.firstMatch.frame.height
        func clear() -> Bool { target.exists && target.isHittable && target.frame.minY > margin && target.frame.maxY < height - margin + 60 }
        // Settings is more than 18 screens long at the largest text.
        for _ in 0..<40 where !clear() {
            let goesDown = target.exists && target.frame.height > 0 ? target.frame.midY < height / 2 : down
            if goesDown { swipeDown(app) } else { swipeUp(app) }
        }
        XCTAssertTrue(target.exists && target.isHittable, "Can't be reached: \(target)")
        return target.exists && target.isHittable
    }

    @MainActor
    func swipeUp(_ app: XCUIApplication) { drag(app, from: 0.68, to: 0.36) }

    @MainActor
    func swipeDown(_ app: XCUIApplication) { drag(app, from: 0.4, to: 0.68) }

    /// Along the margin, so no control is touched.
    @MainActor
    private func drag(_ app: XCUIApplication, from: Double, to: Double) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: from)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: to)))
        settle(0.6)
    }

    /// Replaces what is in a field, and says whether the field then holds exactly `words`. Each step is checked: a busy
    /// simulator can miss a tap, and where a tap puts the cursor depends on the length of the text.
    @MainActor
    func replaceText(in field: XCUIElement, with words: String, app: XCUIApplication) -> Bool {
        func held() -> String {
            let value = field.value as? String ?? ""
            // An empty field gives its placeholder as its value.
            return value == field.placeholderValue ? "" : value
        }
        // A password field shows a dot for each character, so only their number can be checked. What it opens is checked by the test.
        func holdsWords() -> Bool {
            let value = held()
            return field.elementType == .secureTextField ? value.count == words.count && !value.contains { $0 != "•" } : value == words
        }
        for _ in 0..<3 where !holdsWords() {
            if !app.keyboards.firstMatch.exists { field.tap() }
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "The keyboard opens.")
            for _ in 0..<4 where !held().isEmpty {
                // Three taps select everything, wherever the cursor was.
                field.tap(withNumberOfTaps: 3, numberOfTouches: 1)
                field.typeText(XCUIKeyboardKey.delete.rawValue)
                if !held().isEmpty { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: held().count)) }
            }
            guard held().isEmpty else { continue }
            field.typeText(words)
        }
        XCTAssertTrue(holdsWords(), "The field holds what was typed, not \(held()).")
        return holdsWords()
    }

    @MainActor
    func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func settle(_ seconds: TimeInterval = 1) {
        let wait = XCTestExpectation(description: "settle")
        _ = XCTWaiter.wait(for: [wait], timeout: seconds)
    }
}
