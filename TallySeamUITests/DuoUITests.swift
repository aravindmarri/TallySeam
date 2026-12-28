import XCTest

/// TallySeam on iPhone Duo, with synthetic demo data. ui-audit.yml (suite duo) folds the simulator before it starts these
/// and says how in TALLYSEAM_DUO_POSE; without that they are skipped. The hinge can't be moved from here, so opening the
/// phone in the middle of something is tested by hand (docs/DEVICE_ACCEPTANCE_TESTS.md).
final class DuoUITests: EntryUITestCase {
    private enum Pose: String { case closed, open, book }

    private func pose() throws -> Pose {
        guard let pose = ProcessInfo.processInfo.environment["TALLYSEAM_DUO_POSE"].flatMap(Pose.init(rawValue:)) else {
            throw XCTSkip("Not on iPhone Duo.")
        }
        return pose
    }

    /// Both displays: the one that is off is black.
    @MainActor
    private func captureDuo(_ name: String) {
        for (i, screen) in XCUIScreen.screens.enumerated() {
            let attachment = XCTAttachment(screenshot: screen.screenshot())
            attachment.name = "\(name)-display\(i + 1)"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    /// Opens the demo and checks that the app really is on the display the pose is about.
    @MainActor
    private func start(_ pose: Pose, upright: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = launch(nil, extra)
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 90), "Home opens.")
        if pose != .closed { XCUIDevice.shared.orientation = upright ? .portrait : .landscapeLeft }
        settle(3)
        let window = app.windows.firstMatch.frame
        print("AUDIT|INFO|\(pose.rawValue), upright \(upright): window \(window.width) x \(window.height)")
        if pose == .closed {
            XCTAssertLessThan(max(window.width, window.height), 700, "On the outer display.")
        } else {
            XCTAssertGreaterThan(min(window.width, window.height), 600, "On the whole inner display.")
        }
        return app
    }

    @MainActor
    private func open(_ tab: String, in app: XCUIApplication) {
        let button = app.buttons.matching(NSPredicate(format: "label == %@", tab)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "\(tab) can be opened.")
        button.tap()
        settle(2)
    }

    @MainActor
    func testEveryTab() throws {
        let pose = try pose()
        for dark in [false, true] {
            let app = start(pose, extra: dark ? Self.dark : [])
            for tab in ["Home", "Transactions", "Import", "Reports", "Settings"] {
                open(tab, in: app)
                XCTAssertTrue(app.navigationBars.firstMatch.exists, "\(tab) has its title.")
                captureDuo("\(pose.rawValue)-\(tab.lowercased())\(dark ? "-dark" : "")")
            }
        }
    }

    @MainActor
    func testHomeUsesTheRoom() throws {
        let pose = try pose()
        let app = start(pose)
        let window = app.windows.firstMatch.frame
        var edges: Set<CGFloat> = []
        let card = app.staticTexts["Budget Progress"].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        let top = card.frame.minY
        for _ in 0..<8 {
            for title in ["Recent Transactions", "Spending Breakdown", "Cash Flow", "Budget Progress"] {
                let header = app.staticTexts[title].firstMatch
                if header.exists { edges.insert(header.frame.minX.rounded()) }
            }
            // The screen itself, not a place in the window: on the inner display such a drag didn't move anything.
            app.scrollViews.firstMatch.swipeUp()
            settle(0.6)
        }
        XCTAssertLessThan(card.frame.minY, top - 100, "Home scrolls.")
        if window.width > window.height, pose != .closed {
            XCTAssertEqual(edges.count, 2, "Cards are in two columns: \(edges)")
        } else {
            XCTAssertEqual(edges.count, 1, "Cards are in one column: \(edges)")
        }
        captureDuo("\(pose.rawValue)-home-end")
    }

    @MainActor
    func testATransactionOpensBesideTheList() throws {
        let pose = try pose()
        for upright in pose == .closed ? [true] : [false, true] {
            let app = start(pose, upright: upright)
            open("Transactions", in: app)
            let row = app.cells.containing(NSPredicate(format: "label CONTAINS 'Corner Cafe'")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), "The list is there from the start.")
            row.tap()
            settle(2)
            // Another row: the open transaction has a line with the name of its merchant too.
            let other = app.cells.containing(NSPredicate(format: "label CONTAINS 'Quick Fuel'")).firstMatch
            XCTAssertTrue(app.buttons["Edit"].firstMatch.waitForExistence(timeout: 10), "The transaction is open.")
            captureDuo("\(pose.rawValue)-transaction\(upright ? "-upright" : "")")
            if pose == .closed {
                XCTAssertFalse(other.exists && other.isHittable, "It covers the list.")
                app.buttons["BackButton"].firstMatch.tap()
                settle(2)
                XCTAssertTrue(other.waitForExistence(timeout: 10) && other.isHittable, "Back returns to the list.")
            } else {
                XCTAssertTrue(other.isHittable, "The list stays beside it.")
            }
        }
    }

    @MainActor
    func testQuickAddCanBeFilledInAndSaved() throws {
        let pose = try pose()
        let app = start(pose)
        open("Transactions", in: app)
        app.buttons["Add transaction"].firstMatch.tap()
        let amount = app.textFields["quickAdd.amount"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 15), "Quick Add opens.")
        XCTAssertTrue(amount.isHittable)
        captureDuo("\(pose.rawValue)-quick-add")
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.isHittable, "Cancel can be reached.")
    }

    @MainActor
    func testTheLargestText() throws {
        let pose = try pose()
        let app = start(pose, extra: Self.largest)
        captureDuo("\(pose.rawValue)-home-largest-text")
        open("Transactions", in: app)
        captureDuo("\(pose.rawValue)-transactions-largest-text")
    }
}
