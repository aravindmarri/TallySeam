import XCTest

/// Pictures of the screens a visual change touches, light and dark, at the default and the largest text size, on a
/// Debug build with synthetic demo data (TallySeam/App/ScreenshotDemo.swift). It only looks: a screen or control a build
/// doesn't have is noted and skipped, so the same journey runs before and after a change. The rules are checked in
/// VisualRefinementUITests. Run by hand through .github/workflows/ui-audit.yml (suite: visual).
final class VisualReviewUITests: XCTestCase {
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let dark = ["--tallyseam-screenshots-dark"]

    override func setUpWithError() throws { continueAfterFailure = true }

    @MainActor func testLight() throws { review("light", extra: []) }
    @MainActor func testDark() throws { review("dark", extra: Self.dark) }
    @MainActor func testLightLargestText() throws { review("light-xxxl", extra: Self.largest) }
    @MainActor func testDarkLargestText() throws { review("dark-xxxl", extra: Self.dark + Self.largest) }

    /// Apple's own accessibility audit on each main screen. Every finding is written down; none is hidden.
    @MainActor func testAccessibilityAudit() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark)] {
            let a = auditor("a11y-\(name)", extra: extra)
            defer { a.attachLog() }
            a.launch()
            report("Home", a)
            a.swipeUpGently()
            report("Home, scrolled", a)
            if openNetWorth(a) { report("Net Worth", a); a.back() }
            if openSubscriptionForm(a) { report("Quick Add, subscription", a); a.back(); a.confirmDiscard() }
            guard a.openTab("Settings") else { continue }
            report("Settings", a)
            if a.tapLabel("Achievements", required: false) { report("Achievements", a) }
        }
    }

    /// Unhurried taps through everything that moves, for the screen recording.
    @MainActor func testMotion() throws {
        let a = auditor("motion", extra: [])
        defer { a.attachLog() }
        a.launch()
        a.settle(1.5)
        for label in ["Previous month", "Previous month", "Next month", "Next month"] {
            let b = a.app.buttons[label].firstMatch
            if b.exists, b.isHittable { b.tap(); a.settle(0.9) }
        }
        for id in ["home.hideIncome", "home.hideIncome"] { _ = tapIfPresent(id, a, pages: 0); a.settle(0.9) }
        for id in ["home.netWorth.breakdown", "home.netWorth.breakdown", "home.hideNetWorth", "home.hideNetWorth"] {
            _ = tapIfPresent(id, a, pages: 14); a.settle(1)
        }
        if openSubscriptionForm(a) { a.settle(1); a.back(); a.confirmDiscard() }
        if openAchievement(a) {
            if a.tapLabel("Replay Celebration", required: false) { a.settle(1.5); _ = a.tapLabel("Continue", pages: 0, required: false) }
        }
    }

    // MARK: Journey

    @MainActor
    private func review(_ prefix: String, extra: [String]) {
        let a = auditor(prefix, extra: extra)
        defer { a.attachLog() }
        a.launch()
        let isLargest = !Set(extra).isDisjoint(with: Self.largest)
        a.shot("home top")
        pages(a, "home", limit: isLargest ? 30 : 8)

        if tapIfPresent("home.netWorth.breakdown", a, pages: 0, scrollsUp: true) {
            a.shot("net worth expanded")
            a.swipeUpGently()
            a.shot("net worth expanded lower")
        }
        if openNetWorth(a) {
            a.shot("net worth details")
            pages(a, "net worth details", limit: isLargest ? 8 : 3)
            a.scrollToTop()
            a.back()
        }

        if openSubscriptionForm(a) {
            a.shot("subscription more options")
            pages(a, "subscription more options", limit: isLargest ? 8 : 3)
            a.back(); a.confirmDiscard()
        }
        if openQuickAdd(a, kind: "quickAdd.kind.bill") {
            a.shot("bill")
            a.back(); a.confirmDiscard()
        }

        if a.openTab("Settings"), tapIfPresent("settings.hideIncome", a, pages: 16) {
            _ = tapIfPresent("settings.hideNetWorth", a, pages: 2)
            a.shot("settings privacy")
            _ = a.openTab("Home")
            a.scrollToTop(); a.scrollToTop(); a.scrollToTop()
            a.shot("hidden home top")
            pages(a, "hidden home", limit: isLargest ? 30 : 8)
            if openNetWorth(a) {
                a.shot("hidden net worth details")
                pages(a, "hidden net worth details", limit: 3)
                a.back()
            }
        }

        if openAchievement(a) {
            a.shot("achievement detail")
            if tapIfPresent("achievement.share", a, pages: 4) {
                a.shot("share preview")
                for format in ["Portrait", "Story"] {
                    let b = a.app.buttons[format].firstMatch
                    if b.exists, b.isHittable { b.tap(); a.settle(1.5); a.shot("share preview \(format)") }
                }
                a.back()
            }
            if a.tapLabel("Replay Celebration", required: false) {
                a.settle(1)
                a.shot("celebration")
                _ = a.tapLabel("Continue", pages: 0, required: false)
            }
        }
    }

    // MARK: Steps

    @MainActor
    private func auditor(_ prefix: String, extra: [String]) -> Auditor {
        Auditor(test: self, prefix: prefix, arguments: ["--tallyseam-screenshots", "--tallyseam-screenshots-money"] + extra)
    }

    /// A picture after each gentle swipe, until the end of the screen.
    @MainActor
    private func pages(_ a: Auditor, _ name: String, limit: Int) {
        var last = a.nodes().map { "\($0.label)\(Int($0.frame.minY))" }
        for page in 0..<limit {
            a.swipeUpGently()
            let now = a.nodes()
            let key = now.map { "\($0.label)\(Int($0.frame.minY))" }
            if key == last { return }
            last = key
            a.shot("\(name) \(page + 2)")
            a.audit(screen: "\(name) \(page + 2)", nodes: now)
        }
    }

    @MainActor
    private func tapIfPresent(_ identifier: String, _ a: Auditor, pages: Int, scrollsUp: Bool = false) -> Bool {
        let target = a.app.descendants(matching: .any)[identifier].firstMatch
        var found = clear(target, a)
        for _ in 0..<pages where !found { a.swipeUpGently(); found = clear(target, a) }
        if scrollsUp { for _ in 0..<8 where !found { swipeDownGently(a); found = clear(target, a) } }
        guard found else { a.log(.skip, "\(identifier) is not in this build or can't be reached."); return false }
        if target.elementType == .switch, target.frame.width > 120 { flip(target) } else { target.tap() }
        a.settle()
        return true
    }

    /// On screen and clear of the bars at the bottom.
    @MainActor
    private func clear(_ target: XCUIElement, _ a: Auditor) -> Bool {
        target.exists && target.isHittable && target.frame.midY < a.screenSize.height - 110 && target.frame.midY > 100
    }

    @MainActor
    private func swipeDownGently(_ a: Auditor) {
        a.app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.35))
            .press(forDuration: 0.05, thenDragTo: a.app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.7)))
        a.settle(0.8)
    }

    /// A tap in the middle of a switch's row lands on its name. The switch is at the end of the row, or at the start of the
    /// line under the name at the largest text.
    @MainActor
    private func flip(_ row: XCUIElement) {
        let before = row.value as? String
        let end = row.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5))
        let under = row.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 1)).withOffset(CGVector(dx: 30, dy: -20))
        for spot in [end, under] where row.value as? String == before {
            spot.tap()
            Thread.sleep(forTimeInterval: 0.5)
        }
    }

    @MainActor
    private func openNetWorth(_ a: Auditor) -> Bool {
        guard a.openTab("Home") else { return false }
        for _ in 0..<2 where !a.app.descendants(matching: .any)["home.netWorth"].firstMatch.exists { a.swipeUpGently() }
        guard tapIfPresent("home.netWorth", a, pages: 18, scrollsUp: true) else { return false }
        return a.app.navigationBars["Net Worth"].waitForExistence(timeout: 8)
    }

    @MainActor
    private func openQuickAdd(_ a: Auditor, kind: String) -> Bool {
        guard a.openTab("Transactions") else { return false }
        let add = a.app.buttons["Add transaction"].firstMatch
        guard add.waitForExistence(timeout: 8) else { a.log(.issue, "No Add transaction button."); return false }
        add.tap()
        let amount = a.app.textFields["quickAdd.amount"].firstMatch
        guard amount.waitForExistence(timeout: 8) else { a.log(.issue, "Quick Add did not open."); return false }
        a.settle(1)
        // The amount is ready for typing on its own; a busy simulator can be late with it.
        if !a.app.keyboards.firstMatch.waitForExistence(timeout: 5) { amount.tap() }
        amount.typeText("12.50")
        a.dismissKeyboard()
        a.shot("quick add")
        // The kinds of expense are one row that slides sideways; builds before 2.3 have them in a grid.
        let target = a.app.descendants(matching: .any)[kind].firstMatch
        let row = a.app.descendants(matching: .any)["quickAdd.kinds"].firstMatch
        if row.exists { for _ in 0..<8 where !target.isHittable { row.swipeLeft(velocity: .slow); a.settle(0.5) } }
        return tapIfPresent(kind, a, pages: 4)
    }

    @MainActor
    private func openSubscriptionForm(_ a: Auditor) -> Bool {
        guard openQuickAdd(a, kind: "quickAdd.kind.subscription") else { return false }
        a.shot("subscription")
        let more = a.app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "More options")).firstMatch
        for _ in 0..<8 where !clear(more, a) { a.swipeUpGently() }
        guard more.exists, more.isHittable else { a.log(.issue, "More options can't be reached."); return true }
        more.tap()
        a.settle()
        return true
    }

    @MainActor
    private func openAchievement(_ a: Auditor) -> Bool {
        guard a.openTab("Settings") else { return false }
        a.back()
        a.scrollToTop(); a.scrollToTop()
        guard a.tapLabel("Achievements", pages: 10) else { return false }
        a.settle(1)
        a.shot("achievements")
        let first = a.app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Getting Started, ")).firstMatch
        guard a.find(first, pages: 6) != nil else { a.log(.issue, "No earned achievement to open."); return false }
        first.tap()
        a.settle(1)
        return true
    }

    @MainActor
    private func report(_ screen: String, _ a: Auditor) {
        a.shot("audit \(screen)")
        do {
            try a.app.performAccessibilityAudit(for: .all) { issue in
                let who = issue.element.map { "\($0.elementType.rawValue) '\($0.label.prefix(60))' \(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "no element"
                a.log(.note, "\(screen): Apple audit type \(issue.auditType.rawValue): \(issue.compactDescription). \(who)")
                // Written down above; the run goes on so every screen is covered.
                return true
            }
        } catch {
            a.log(.issue, "\(screen): the accessibility audit could not run: \(error.localizedDescription)")
        }
    }
}
