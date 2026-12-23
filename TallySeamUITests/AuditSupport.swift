import XCTest
import UIKit

/// Shared helpers for the full-app UI audit (AuditCrawlUITests, AuditJourneyUITests).
///
/// The audit never stops at the first problem: each finding is written to a log (an attachment named
/// "audit-log-…" and lines starting with "AUDIT|" in the test output) and a screenshot is kept for every
/// screen and step. Only synthetic data is used.
@MainActor
final class Auditor {
    enum Kind: String { case info = "INFO", pass = "PASS", issue = "ISSUE", note = "NOTE", skip = "SKIP" }

    /// One accessibility element, copied from a snapshot so it can be read without asking the app again.
    struct Node {
        let type: XCUIElement.ElementType
        let label: String
        let identifier: String
        let value: String
        let frame: CGRect
        let enabled: Bool
        let selected: Bool
        /// Element types of the ancestors, nearest first.
        let ancestors: [XCUIElement.ElementType]
        /// Whether any descendant is itself interactive.
        let hasInteractiveChild: Bool
        /// Text of the descendant static texts, in order.
        let childTexts: [String]
    }

    let test: XCTestCase
    let app = XCUIApplication()
    let prefix: String
    var arguments: [String]
    private(set) var lines: [String] = []
    private var shotIndex = 0
    private(set) var issueCount = 0

    init(test: XCTestCase, prefix: String, arguments: [String]) {
        self.test = test
        self.prefix = prefix
        self.arguments = arguments
    }

    // MARK: Launch

    func launch(fresh: Bool = false) {
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = arguments + ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        let start = Date()
        app.launch()
        let up = app.tabBars.firstMatch.waitForExistence(timeout: 60)
            || app.staticTexts["Welcome to TallySeam"].waitForExistence(timeout: 5)
        log(.info, String(format: "Launched (%@) in %.1f s; tab bar or welcome visible: %@", arguments.joined(separator: " "),
                          Date().timeIntervalSince(start), up ? "yes" : "no"))
        dismissCelebration()
    }

    /// An achievement celebration can cover Home after a save in a real store.
    @discardableResult
    func dismissCelebration() -> Bool {
        let button = app.buttons["Continue"].firstMatch
        if button.exists && button.isHittable {
            shot("celebration")
            log(.note, "An achievement celebration appeared and was closed with Continue.")
            button.tap()
            settle(1)
            return true
        }
        return false
    }

    // MARK: Log and screenshots

    func log(_ kind: Kind, _ text: String) {
        if kind == .issue { issueCount += 1 }
        let line = "\(kind.rawValue) [\(prefix)] \(text)"
        lines.append(line)
        print("AUDIT|\(line)")
    }

    @discardableResult
    func shot(_ label: String) -> String {
        shotIndex += 1
        let clean = label.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let slug = String(String(clean).split(separator: "-").joined(separator: "-").prefix(60))
        let name = String(format: "%@-%03d-%@", prefix, shotIndex, slug)
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        test.add(attachment)
        return name
    }

    func attachLog() {
        let summary = "\(issueCount) issue lines\n"
        let attachment = XCTAttachment(string: summary + lines.joined(separator: "\n"))
        attachment.name = "audit-log-\(prefix)"
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }

    func settle(_ seconds: TimeInterval = 1.2) {
        let wait = XCTestExpectation(description: "settle")
        _ = XCTWaiter.wait(for: [wait], timeout: seconds)
    }

    /// Records a crash or an unexpected exit after an action and brings the app back.
    @discardableResult
    func checkAlive(after action: String) -> Bool {
        switch app.state {
        case .runningForeground:
            return true
        case .notRunning, .unknown:
            log(.issue, "CRASH or exit: the app is not running after \(action).")
            launch()
            return false
        default:
            log(.note, "The app left the foreground after \(action) (state \(app.state.rawValue)); brought back.")
            app.activate()
            settle(1.5)
            return false
        }
    }

    // MARK: Snapshot

    func nodes() -> [Node] {
        guard let root = try? app.snapshot() else {
            log(.note, "Could not read the screen's accessibility snapshot.")
            return []
        }
        var out: [Node] = []
        _ = flatten(root, ancestors: [], into: &out)
        return out
    }

    private static let interactive: Set<XCUIElement.ElementType> = [.button, .link, .switch, .textField, .secureTextField,
                                                                    .slider, .stepper, .segmentedControl, .textView,
                                                                    .picker, .datePicker, .menuButton, .toggle]

    /// Returns the static texts under the element and whether any descendant is interactive.
    private func flatten(_ s: XCUIElementSnapshot, ancestors: [XCUIElement.ElementType],
                         into out: inout [Node]) -> (texts: [String], interactive: Bool) {
        var texts: [String] = []
        var interactive = false
        let index = out.count
        out.append(Node(type: s.elementType, label: s.label, identifier: s.identifier, value: "\(s.value ?? "")",
                        frame: s.frame, enabled: s.isEnabled, selected: s.isSelected, ancestors: ancestors,
                        hasInteractiveChild: false, childTexts: []))
        for child in s.children {
            let r = flatten(child, ancestors: [s.elementType] + ancestors, into: &out)
            if child.elementType == .staticText, !child.label.isEmpty { texts.append(child.label) }
            texts += r.texts
            if Self.interactive.contains(child.elementType) || r.interactive { interactive = true }
        }
        let n = out[index]
        out[index] = Node(type: n.type, label: n.label, identifier: n.identifier, value: n.value, frame: n.frame,
                          enabled: n.enabled, selected: n.selected, ancestors: n.ancestors,
                          hasInteractiveChild: interactive, childTexts: Array(texts.prefix(4)))
        return (texts, interactive)
    }

    /// Navigation bar titles on screen (a sheet adds its own), plus any alert title.
    func signature(_ ns: [Node]? = nil) -> (key: String, title: String, alert: Node?) {
        let ns = ns ?? nodes()
        let bars = ns.filter { $0.type == .navigationBar && !$0.identifier.isEmpty }.map(\.identifier)
        let alert = ns.first { $0.type == .alert || $0.type == .sheet }
        var title = bars.last ?? ""
        if title.isEmpty {
            title = ns.first { $0.type == .staticText && $0.frame.minY > 40 && $0.frame.height > 30 }?.label ?? "untitled"
        }
        return (bars.joined(separator: " > ") + (alert != nil ? " !alert" : "") + (bars.isEmpty ? "#" + title : ""), title, alert)
    }

    var screenSize: CGSize { app.windows.firstMatch.frame.size }

    // MARK: Screen checks

    private static let badText = ["nan", "inf", "-inf", "optional(", "%@", "%lld", "%d", "(null)", "<null>", "undefined",
                                  "todo", "fixme", "lorem", "-0.00", "$-", "-$0.00", "error domain", "nsinternal"]

    /// Automatic checks on what is on screen. Findings go to the log.
    func audit(screen: String, nodes ns: [Node]) {
        let size = screenSize
        var unlabeled = 0, symbols: [String] = [], clipped: [String] = [], small: [String] = [], bad: [String] = []
        let barFrames = ns.filter { [.navigationBar, .tabBar, .toolbar, .keyboard].contains($0.type) }.map(\.frame)
        for n in ns {
            let onScreen = n.frame.maxY > 0 && n.frame.minY < size.height && n.frame.width > 0 && n.frame.height > 0
            guard onScreen else { continue }
            let inBar = barFrames.contains { $0.contains(CGPoint(x: n.frame.midX, y: n.frame.midY)) }
            if [.button, .link].contains(n.type), n.label.isEmpty, n.identifier.isEmpty, n.childTexts.isEmpty, !inBar {
                unlabeled += 1
            }
            if [.button, .image, .link, .cell].contains(n.type),
               !n.ancestors.contains(.tabBar), !(n.type == .image && n.ancestors.contains(where: { [.button, .cell, .link].contains($0) })),
               n.label.range(of: #"^[a-z0-9]+(\.[a-z0-9]+)+$"#, options: .regularExpression) != nil {
                symbols.append(n.label)
            }
            if n.type == .staticText, !n.label.isEmpty, n.frame.minX < -1 || n.frame.maxX > size.width + 1,
               !n.ancestors.contains(.scrollView) {
                clipped.append("\(n.label.prefix(40)) x=\(Int(n.frame.minX))…\(Int(n.frame.maxX))")
            }
            if [.button, .link].contains(n.type), n.enabled, !inBar, n.frame.height < 28 || n.frame.width < 28 {
                small.append("\(n.label.isEmpty ? n.identifier : n.label) \(Int(n.frame.width))x\(Int(n.frame.height))")
            }
            if [.staticText, .button, .cell].contains(n.type) {
                let words = n.label.lowercased()
                for b in Self.badText where Self.containsToken(words, b) { bad.append("\(n.label.prefix(60)) [\(b)]") }
            }
        }
        if unlabeled > 0 { log(.issue, "\(screen): \(unlabeled) button(s) with no accessibility label (VoiceOver reads nothing).") }
        if !symbols.isEmpty { log(.issue, "\(screen): symbol names read aloud by VoiceOver: \(Set(symbols).sorted().prefix(6).joined(separator: ", "))") }
        if !clipped.isEmpty { log(.issue, "\(screen): text runs off the screen edge: \(clipped.prefix(4).joined(separator: "; "))") }
        if !small.isEmpty { log(.note, "\(screen): small tap targets (<28 pt): \(Set(small).sorted().prefix(6).joined(separator: "; "))") }
        if !bad.isEmpty { log(.issue, "\(screen): suspicious text: \(Set(bad).sorted().prefix(6).joined(separator: "; "))") }
    }

    private static func containsToken(_ text: String, _ token: String) -> Bool {
        if token.contains(where: { !$0.isLetter }) { return text.contains(token) }
        return text.split(whereSeparator: { !$0.isLetter }).contains { $0 == token }
    }

    // MARK: Taps

    func tap(_ frame: CGRect) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    func swipeUpGently() {
        // Along the margin: a drag that starts on a chart picks a month instead of scrolling.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.75))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.3)))
        settle(0.8)
    }

    func scrollToTop() {
        for _ in 0..<3 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)))
        }
        settle(0.8)
    }

    func openTab(_ name: String) -> Bool {
        let tab = app.tabBars.buttons[name]
        guard tab.waitForExistence(timeout: 8) else {
            log(.issue, "No \(name) tab.")
            return false
        }
        tab.tap()
        settle(1)
        return true
    }

    /// The first hittable element of the query, scrolling down up to `pages` times.
    func find(_ element: XCUIElement, pages: Int = 6) -> XCUIElement? {
        for _ in 0...pages {
            if element.exists && element.isHittable { return element }
            swipeUpGently()
        }
        return element.exists && element.isHittable ? element : nil
    }

    @discardableResult
    func tapLabel(_ label: String, pages: Int = 6, required: Bool = true) -> Bool {
        let candidates = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ AND elementType IN %@", label,
            [XCUIElement.ElementType.button.rawValue, XCUIElement.ElementType.cell.rawValue,
             XCUIElement.ElementType.link.rawValue, XCUIElement.ElementType.staticText.rawValue,
             XCUIElement.ElementType.menuItem.rawValue]))
        if let hit = find(candidates.firstMatch, pages: pages) {
            hit.tap()
            settle()
            checkAlive(after: "tapping \(label)")
            return true
        }
        if required { log(.issue, "Could not find '\(label)' on \(signature().title).") }
        return false
    }

    func button(startingWith prefix: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    /// Closes a sheet or goes back one screen.
    func back() {
        let bars = app.navigationBars.allElementsBoundByIndex
        if let bar = bars.last, bar.exists {
            let first = bar.buttons.element(boundBy: 0)
            if first.exists, first.isHittable, first.frame.minX < 80,
               !["Cancel", "Close", "Done"].contains(first.label) || bars.count == 1 {
                first.tap()
                settle()
                return
            }
        }
        for name in ["Cancel", "Close", "Done", "Not Now", "Not now", "OK"] {
            let b = app.buttons[name].firstMatch
            if b.exists && b.isHittable {
                b.tap()
                settle()
                confirmDiscard()
                return
            }
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12))
            .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        settle()
        confirmDiscard()
    }

    func confirmDiscard() {
        for name in ["Discard Changes", "Discard", "Don't Save", "Leave"] {
            let b = app.buttons[name].firstMatch
            if b.exists && b.isHittable {
                log(.info, "A '\(name)' confirmation appeared when leaving an unsaved form.")
                b.tap()
                settle()
                return
            }
        }
    }

    /// Records an alert or confirmation dialog and closes it without choosing a destructive action.
    func readAndDismissAlert(context: String) -> String? {
        let alert = app.alerts.firstMatch
        let sheet = app.sheets.firstMatch
        let container: XCUIElement
        if alert.exists { container = alert } else if sheet.exists { container = sheet } else { return nil }
        let texts = container.staticTexts.allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
        let buttons = container.buttons.allElementsBoundByIndex.map(\.label)
        let summary = "\(texts.joined(separator: " / ")) [buttons: \(buttons.joined(separator: ", "))]"
        shot("alert-\(context)")
        for name in ["Cancel", "OK", "Not Now", "Close", "Keep", "Don't Allow"] where container.buttons[name].exists {
            container.buttons[name].tap()
            settle()
            return summary
        }
        if alert.exists, let last = alert.buttons.allElementsBoundByIndex.last { last.tap() } else {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        }
        settle()
        return summary
    }

    /// Types into a field after clearing it.
    func replaceText(in field: XCUIElement, with text: String) {
        field.tap()
        settle(0.4)
        if let current = field.value as? String, !current.isEmpty, current != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 2))
        }
        field.typeText(text)
        settle(0.4)
    }

    func dismissKeyboard() {
        if app.keyboards.firstMatch.exists {
            let done = app.toolbars.buttons["Done"].firstMatch
            // Quick Add keeps its Done button in its own bottom bar.
            let quickAddDone = app.buttons["quickAdd.keyboardDone"].firstMatch
            if done.exists && done.isHittable { done.tap() } else if quickAddDone.exists && quickAddDone.isHittable {
                quickAddDone.tap()
            } else if app.keyboards.buttons["Return"].exists {
                app.keyboards.buttons["Return"].tap()
            } else {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            }
            settle(0.5)
        }
    }

    /// Allows or refuses system permission alerts (notifications, microphone, speech, photos) when they appear.
    func monitorSystemAlerts(allow: Bool) -> NSObjectProtocol {
        test.addUIInterruptionMonitor(withDescription: "System alert") { [weak self] alert in
            MainActor.assumeIsolated {
                let title = alert.label
                let choices = allow ? ["Allow", "OK", "Allow Full Access", "Allow While Using App"] : ["Don't Allow", "Not Now", "Cancel"]
                for c in choices where alert.buttons[c].exists {
                    self?.log(.info, "System alert '\(title)': tapped \(c).")
                    alert.buttons[c].tap()
                    return true
                }
                return false
            }
        }
    }
}
