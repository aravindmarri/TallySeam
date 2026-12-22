import XCTest
import UIKit

/// Opens every screen of the app by name on synthetic demo data, with screenshots (top and scrolled) and
/// automatic checks, then the first row inside each list. Each stop starts from its tab's root.
final class AuditTourUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    @MainActor func testTourLight() throws { tour(prefix: "tour-light", extra: []) }
    @MainActor func testTourDark() throws { tour(prefix: "tour-dark", extra: ["--tallyseam-screenshots-dark"]) }
    @MainActor func testTourLargestText() throws {
        tour(prefix: "tour-xxxl", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    /// (tab, labels to tap in order). A label is matched exactly, then as a prefix, on buttons, cells,
    /// links, static texts or an accessibility identifier.
    private static let stops: [(String, [String])] = [
        ("Home", []),
        ("Home", ["home.today.rings"]),
        ("Home", ["home.today.confidence"]),
        ("Home", ["Financial Inbox"]),
        ("Home", ["How Your Daily Tally and Tally Rings work"]),
        ("Home", ["Daily Allowance"]),
        ("Home", ["Tracked Net Worth"]),
        ("Home", ["Add"]),
        ("Home", ["Speak or Type an Entry"]),
        ("Home", ["Import Payment Screenshot"]),
        ("Transactions", []),
        ("Transactions", ["Filters"]),
        ("Transactions", ["#firstRow"]),
        ("Import", []),
        ("Reports", []),
        ("Reports", ["Tally Insights"]),
        ("Reports", ["Tally Global"]),
        ("Reports", ["Money Wrapped"]),
        ("Reports", ["Money Wrapped", "Last Month"]),
        ("Settings", []),
        ("Settings", ["Categories"]),
        ("Settings", ["Categories", "#firstRow"]),
        ("Settings", ["Payment Methods"]),
        ("Settings", ["Payment Methods", "#firstRow"]),
        ("Settings", ["Recurring Bills"]),
        ("Settings", ["Recurring Bills", "#firstRow"]),
        ("Settings", ["Budgets"]),
        ("Settings", ["Budgets", "Daily Allowance"]),
        ("Settings", ["Budgets", "Savings Goals"]),
        ("Settings", ["Budgets", "Savings Goals", "#firstRow"]),
        ("Settings", ["Budgets", "Cash-Flow Forecast"]),
        ("Settings", ["Investments"]),
        ("Settings", ["Investments", "#firstRow"]),
        ("Settings", ["Splits"]),
        ("Settings", ["Splits", "#firstRow"]),
        ("Settings", ["Subscriptions"]),
        ("Settings", ["Subscriptions", "#firstRow"]),
        ("Settings", ["Tally Tap"]),
        ("Settings", ["Achievements"]),
        ("Settings", ["Achievements", "#firstRow"]),
        ("Settings", ["Backup & Data"]),
        ("Settings", ["Family Sharing"]),
        ("Settings", ["Developer Diagnostics"]),
        ("Settings", ["Privacy"]),
        ("Settings", ["About the Developer"]),
    ]

    @MainActor
    private func tour(prefix: String, extra: [String]) {
        let a = Auditor(test: self, prefix: prefix, arguments: ["--tallyseam-screenshots"] + extra)
        defer { a.attachLog() }
        a.launch()
        let monitor = a.monitorSystemAlerts(allow: false)
        defer { removeUIInterruptionMonitor(monitor) }
        var opened = 0, missing: [String] = []
        for (tab, labels) in Self.stops {
            let name = ([tab] + labels).joined(separator: " > ")
            resetToRoot(tab, a: a)
            var ok = true
            for label in labels {
                if !open(label, a: a) { ok = false; break }
                if let alert = a.readAndDismissAlert(context: label) { a.log(.info, "\(name): alert \(alert)") }
                if !a.checkAlive(after: "opening \(name)") { ok = false; break }
            }
            guard ok else { missing.append(name); continue }
            opened += 1
            let ns = a.nodes()
            a.shot(name)
            a.audit(screen: name, nodes: ns)
            a.swipeUpGently(); a.swipeUpGently()
            let lower = a.nodes()
            if lower.map(\.label) != ns.map(\.label) {
                a.shot(name + " lower")
                a.audit(screen: name + " (lower)", nodes: lower)
            }
            if !labels.isEmpty { a.back(); a.confirmDiscard() }
        }
        a.log(.info, "Tour: \(opened) of \(Self.stops.count) screens opened. Not reached: \(missing.joined(separator: " | "))")
    }

    @MainActor
    private func resetToRoot(_ tab: String, a: Auditor) {
        for _ in 0..<3 where !a.app.tabBars.firstMatch.isHittable {
            a.back(); a.confirmDiscard()
            _ = a.readAndDismissAlert(context: "reset")
        }
        if !a.app.tabBars.firstMatch.exists {
            a.app.terminate()
            a.launch()
        }
        _ = a.openTab(tab)
        if !a.app.navigationBars[tab].exists { _ = a.openTab(tab) }
        a.scrollToTop()
    }

    @MainActor
    private func open(_ label: String, a: Auditor) -> Bool {
        let before = a.signature().key
        if label == "#firstRow" {
            let size = a.screenSize
            let cell = a.nodes().first { n in
                n.type == .cell && n.frame.minY > 150 && n.frame.maxY < size.height - 110 && !n.hasInteractiveChild
            } ?? a.nodes().first { n in
                n.type == .button && n.ancestors.contains(.cell) && n.frame.minY > 150 && n.frame.maxY < size.height - 110
            }
            guard let cell else { a.log(.note, "No row to open on \(a.signature().title)."); return false }
            a.tap(cell.frame)
            a.settle(1.5)
            if a.signature().key == before { a.log(.note, "First row on \(a.signature().title) opens nothing."); return false }
            return true
        }
        let types = [XCUIElement.ElementType.button, .cell, .link, .staticText].map(\.rawValue)
        let exact = a.app.descendants(matching: .any).matching(NSPredicate(format: "(label == %@ AND elementType IN %@) OR identifier == %@", label, types, label)).firstMatch
        let prefixed = a.app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ AND elementType IN %@", label, types)).firstMatch
        // At the largest text sizes Settings and Home are several screens long: keep scrolling until the row shows.
        for _ in 0..<28 {
            if exact.exists && exact.isHittable && exact.frame.maxY < a.screenSize.height - 100 { exact.tap(); break }
            if prefixed.exists && prefixed.isHittable && prefixed.frame.maxY < a.screenSize.height - 100 { prefixed.tap(); break }
            a.swipeUpGently()
        }
        a.settle(1.5)
        if a.signature().key == before && !a.app.alerts.firstMatch.exists {
            a.log(.issue, "Could not open '\(label)' from \(a.signature().title).")
            return false
        }
        return true
    }
}
