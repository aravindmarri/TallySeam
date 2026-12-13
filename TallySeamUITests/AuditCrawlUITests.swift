import XCTest
import UIKit

/// Walks every reachable screen of a Debug build filled with synthetic demo data, tapping each row and
/// button that only navigates, with a screenshot and automatic checks on every new screen.
/// Actions that change or remove data, leave the app, or open the camera are skipped here
/// (AuditJourneyUITests covers the data-changing flows on its own store).
final class AuditCrawlUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor func testCrawlLight() throws {
        try crawl(prefix: "light", arguments: ["--tallyseam-screenshots"], depth: 3, minutes: 30)
    }

    @MainActor func testCrawlDark() throws {
        try crawl(prefix: "dark", arguments: ["--tallyseam-screenshots", "--tallyseam-screenshots-dark"], depth: 2, minutes: 12)
    }

    @MainActor func testCrawlLargestText() throws {
        try crawl(prefix: "xxxl", arguments: ["--tallyseam-screenshots", "-UIPreferredContentSizeCategoryName",
                                              "UICTContentSizeCategoryAccessibilityXXXL"], depth: 2, minutes: 14)
    }

    @MainActor func testLaunchTimeWithDemoData() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--tallyseam-screenshots", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: {
            let o = XCTMeasureOptions(); o.iterationCount = 3; return o
        }()) {
            app.launch()
        }
    }

    // MARK: Crawl

    @MainActor
    private func crawl(prefix: String, arguments: [String], depth: Int, minutes: Double) throws {
        let a = Auditor(test: self, prefix: prefix, arguments: arguments)
        let crawler = Crawler(a: a, deadline: Date().addingTimeInterval(minutes * 60), maxDepth: depth)
        a.launch()
        let monitor = a.monitorSystemAlerts(allow: false)
        defer { removeUIInterruptionMonitor(monitor) }
        for tab in ["Home", "Transactions", "Import", "Reports", "Settings"] {
            crawler.crawlTab(tab)
        }
        a.log(.info, "Crawl finished: \(crawler.visited.count) screens, \(crawler.taps) taps, \(crawler.deadEnds.count) taps with no visible result.")
        a.log(.info, "Screens: \(crawler.visited.sorted().joined(separator: " | "))")
        if !crawler.deadEnds.isEmpty {
            a.log(.note, "Taps that changed nothing visible (may be in-place toggles): \(crawler.deadEnds.prefix(60).joined(separator: " | "))")
        }
        a.attachLog()
    }
}

@MainActor
final class Crawler {
    let a: Auditor
    let deadline: Date
    let maxDepth: Int
    private(set) var visited: Set<String> = []
    private(set) var taps = 0
    private(set) var deadEnds: [String] = []
    private var titleStack: [String] = []

    init(a: Auditor, deadline: Date, maxDepth: Int) {
        self.a = a
        self.deadline = deadline
        self.maxDepth = maxDepth
    }

    /// Words that mark an action that changes data, leaves the app, or needs hardware a simulator lacks.
    private static let deny = ["delete", "remove", "erase", "reset", "clear", "deactivate", "export", "share", "restore",
                               "import backup", "website", "policy", "blog", "github", "support", "getting started",
                               "mark paid", "mark as paid", "unpair", "revoke", "pair", "leave", "archive", "undo",
                               "not a duplicate", "merge", "confirm", "save", "add another", "done", "cancel", "close",
                               "back", "ok", "choose files", "scan", "camera", "photo", "screenshot", "speak", "voice",
                               "open settings", "open shortcuts", "shortcuts app", "skip", "dismiss", "record",
                               "accept", "match", "ignore", "approve", "apply", "use ", "finish", "start", "continue",
                               "send", "invite", "copy", "print", "lock", "contribute", "add ", "new ", "duplicate",
                               "repeat", "edit", "pay ", "postpone", "snooze", "later", "turn on", "turn off", "enable",
                               "disable", "allow", "csv", "pdf"]

    private static let navigationOK = ["add budget", "add bill", "add category", "add payment method", "add transaction"]

    func crawlTab(_ tab: String) {
        guard Date() < deadline else { a.log(.skip, "Out of time before the \(tab) tab."); return }
        guard a.openTab(tab) else { return }
        titleStack = [tab]
        explore(path: [tab], depth: maxDepth)
    }

    private func allowed(_ label: String) -> Bool {
        let l = label.lowercased()
        if l.count > 120 { return true } // a long combined card label is a summary card, not an action word
        if titleStack.contains(where: { $0.lowercased() == l }) { return false }
        return !Self.deny.contains { l == $0.trimmingCharacters(in: .whitespaces) || l.hasPrefix($0) || l.contains(" \($0)") }
    }

    private func candidates(_ ns: [Auditor.Node]) -> [(label: String, frame: CGRect)] {
        let size = a.screenSize
        let bars = ns.filter { [.tabBar, .keyboard].contains($0.type) }.map(\.frame)
        let navBars = ns.filter { $0.type == .navigationBar }.map(\.frame)
        var seen = Set<String>()
        var out: [(label: String, frame: CGRect)] = []
        for n in ns where [.button, .cell, .link].contains(n.type) && n.enabled {
            let f = n.frame
            guard f.width > 4, f.height > 4, f.midY > 0, f.midY < size.height else { continue }
            let center = CGPoint(x: f.midX, y: f.midY)
            if bars.contains(where: { $0.contains(center) }) { continue }
            if n.ancestors.contains(.alert) || n.ancestors.contains(.sheet) { continue }
            var label = n.label
            if n.type == .cell {
                if n.hasInteractiveChild { continue }
                if label.isEmpty { label = n.childTexts.prefix(2).joined(separator: " ") }
            }
            guard !label.isEmpty else { continue }
            // Nav bar buttons: only the ones that open an add form (left as-is so their forms get checked).
            if navBars.contains(where: { $0.contains(center) }), !Self.navigationOK.contains(label.lowercased()) { continue }
            guard allowed(label) || Self.navigationOK.contains(label.lowercased()), seen.insert(label).inserted else { continue }
            out.append((label: label, frame: f))
        }
        return out
    }

    private func explore(path: [String], depth: Int) {
        let ns = a.nodes()
        let sig = a.signature(ns)
        guard visited.insert(sig.key).inserted else { return }
        a.shot(path.joined(separator: "-"))
        a.audit(screen: path.joined(separator: " > "), nodes: ns)
        if path.count == 1 || depth > 0 {
            // Scroll once to the bottom for a second screenshot of long screens.
            a.swipeUpGently(); a.swipeUpGently()
            let lower = a.nodes()
            if a.signature(lower).key == sig.key {
                a.shot(path.joined(separator: "-") + "-lower")
                a.audit(screen: path.joined(separator: " > ") + " (lower)", nodes: lower)
            }
            a.scrollToTop()
        }
        guard depth > 0 else { return }

        // Collect labels across up to three pages.
        var labels: [String] = []
        for page in 0..<3 {
            let found = candidates(a.nodes()).map(\.label).filter { !labels.contains($0) }
            if found.isEmpty && page > 0 { break }
            labels += found
            a.swipeUpGently()
        }
        a.scrollToTop()

        for label in labels.prefix(28) {
            guard Date() < deadline else { return }
            if a.signature().key != sig.key { recover(path: path, key: sig.key) }
            guard a.signature().key == sig.key else {
                a.log(.note, "Lost the way back to \(path.joined(separator: " > ")); stopping this branch.")
                return
            }
            guard let target = locate(label) else { continue }
            let tabBefore = selectedTab()
            taps += 1
            a.tap(target)
            a.settle(1.4)
            let alive = a.checkAlive(after: "tapping '\(label)' on \(path.joined(separator: " > "))")
            if !alive { recover(path: path, key: sig.key); continue }
            if let summary = a.readAndDismissAlert(context: label) {
                a.log(.info, "\(path.joined(separator: " > ")) > '\(label)' shows: \(summary)")
                continue
            }
            if a.app.menuItems.firstMatch.exists || a.app.collectionViews["Menu"].exists {
                let items = a.app.menuItems.allElementsBoundByIndex.map(\.label)
                a.shot("menu-\(label)")
                a.log(.info, "\(path.joined(separator: " > ")) > '\(label)' opens a menu: \(items.joined(separator: ", "))")
                a.app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
                a.settle(0.8)
                continue
            }
            if let tabAfter = selectedTab(), let tabBefore, tabAfter != tabBefore {
                a.log(.info, "\(path.joined(separator: " > ")) > '\(label)' switches to the \(tabAfter) tab.")
                _ = a.openTab(tabBefore)
                continue
            }
            let after = a.signature()
            if after.key != sig.key {
                titleStack.append(after.title)
                explore(path: path + [label], depth: depth - 1)
                titleStack.removeLast()
                for _ in 0..<3 where a.signature().key != sig.key { a.back() }
            } else {
                deadEnds.append("\(path.last ?? "") > \(label)")
            }
        }
    }

    private func locate(_ label: String) -> CGRect? {
        for page in 0..<4 {
            if let hit = candidates(a.nodes()).first(where: { $0.label == label }) {
                // Keep clear of the bottom bars.
                if hit.frame.midY < a.screenSize.height - 100 { return hit.frame }
                a.swipeUpGently()
                if let again = candidates(a.nodes()).first(where: { $0.label == label }) { return again.frame }
                return nil
            }
            if page < 3 { a.swipeUpGently() }
        }
        a.scrollToTop()
        return nil
    }

    private func selectedTab() -> String? {
        a.app.tabBars.buttons.matching(NSPredicate(format: "selected == true")).firstMatch.label.nilIfEmpty
    }

    /// Returns to the screen at the end of the path: back taps, then the tab tapped twice (back to its root),
    /// then a relaunch, each followed by the same taps again.
    private func recover(path: [String], key: String) {
        for _ in 0..<3 where a.signature().key != key { a.back() }
        if a.signature().key == key { return }
        if a.app.tabBars.firstMatch.exists, a.openTab(path[0]), a.openTab(path[0]) {
            for label in path.dropFirst() {
                guard let f = locate(label) else { break }
                a.tap(f)
                a.settle(1.4)
            }
            if a.signature().key == key { return }
        }
        a.app.terminate()
        a.launch()
        guard a.openTab(path[0]) else { return }
        for label in path.dropFirst() {
            guard let f = locate(label) else { return }
            a.tap(f)
            a.settle(1.4)
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
