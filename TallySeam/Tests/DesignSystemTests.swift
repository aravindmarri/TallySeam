import SwiftUI
import UIKit
import XCTest
@testable import TallySeam

/// The colours measured against WCAG 2.2, the app's movements, and the layouts that decide whether something fits.
@MainActor
final class DesignSystemTests: XCTestCase {
    private struct Mode {
        let name: String
        let traits: UITraitCollection
    }

    private var modes: [Mode] {
        func traits(_ style: UIUserInterfaceStyle, _ contrast: UIAccessibilityContrast) -> UITraitCollection {
            UITraitCollection { $0.userInterfaceStyle = style; $0.accessibilityContrast = contrast }
        }
        return [Mode(name: "light", traits: traits(.light, .normal)), Mode(name: "dark", traits: traits(.dark, .normal)),
                Mode(name: "light, increased contrast", traits: traits(.light, .high)),
                Mode(name: "dark, increased contrast", traits: traits(.dark, .high))]
    }

    private let surfaces: [(String, Color)] = [("background", Theme.background), ("surface", Theme.surface), ("elevated", Theme.elevated)]

    // MARK: Colour

    func testTextReachesAAOnEverySurface() {
        let text: [(String, Color)] = [("primary", Theme.textPrimary), ("secondary", Theme.textSecondary), ("brand", Theme.brandText),
                                       ("income", Theme.income), ("expense", Theme.expense), ("warning", Theme.warning)]
        for mode in modes {
            for (name, color) in text {
                for (surface, back) in surfaces {
                    XCTAssertGreaterThanOrEqual(contrast(color, back, mode), 4.5, "\(name) text on \(surface), \(mode.name)")
                }
            }
        }
    }

    /// Amounts are what people come for, so they go past AA.
    func testPlainAmountsReachAAA() {
        for mode in modes {
            for (surface, back) in surfaces { XCTAssertGreaterThanOrEqual(contrast(Theme.textPrimary, back, mode), 7, "\(surface), \(mode.name)") }
            XCTAssertGreaterThanOrEqual(contrast(.white, Theme.heroStart, mode), 7, "hero start, \(mode.name)")
            XCTAssertGreaterThanOrEqual(contrast(.white, Theme.brandDeep, mode), 7, "hero end, \(mode.name)")
            for color in SeamBackground.colors { XCTAssertGreaterThanOrEqual(contrast(.white, color, mode), 7, "Money Wrapped, \(mode.name)") }
        }
    }

    func testControlsReachTheirContrast() {
        for mode in modes {
            XCTAssertGreaterThanOrEqual(contrast(Theme.onBrand, Theme.brand, mode), 4.5, "label on a filled button, \(mode.name)")
            XCTAssertGreaterThanOrEqual(contrast(Theme.brandText, Theme.surfaceSelected, mode), 4.5, "label on a quiet button, \(mode.name)")
            XCTAssertGreaterThanOrEqual(contrast(Theme.destructive, Theme.surfaceSelected, mode), 4.5, "a quiet button that removes, \(mode.name)")
            XCTAssertGreaterThanOrEqual(contrast(Theme.textPrimary, Theme.surfaceSelected, mode), 4.5, "text on a chosen row, \(mode.name)")
            XCTAssertGreaterThanOrEqual(contrast(.white, Theme.destructiveFill, mode), 4.5, "label on Delete, \(mode.name)")
            XCTAssertGreaterThanOrEqual(contrast(.white, Theme.switchOn, mode), 3, "a switch's knob, \(mode.name)")
            XCTAssertGreaterThanOrEqual(contrast(Theme.switchOn, Theme.surface, mode), 3, "a switch on a card, \(mode.name)")
            for (name, color) in [("statement ring", Theme.ringStatement), ("balance ring", Theme.ringBalance), ("daily ring", Theme.brand)] {
                XCTAssertGreaterThanOrEqual(contrast(color, Theme.surface, mode), 3, "\(name), \(mode.name)")
            }
        }
    }

    func testEveryCategoryColourStandsOutAndHoldsItsSymbol() {
        for mode in modes {
            for name in Theme.categoryColorNames {
                XCTAssertGreaterThanOrEqual(contrast(Theme.color(name), Theme.surface, mode), 3, "\(name) on a card, \(mode.name)")
                XCTAssertGreaterThanOrEqual(contrast(Theme.onCategory, Theme.color(name), mode), 4.5, "symbol on \(name), \(mode.name)")
            }
        }
        // The names are saved with categories and in backups.
        XCTAssertEqual(Set(CategoryEditorView.colors).subtracting(Theme.categoryColorNames), [])
        XCTAssertEqual(Set(DefaultCategories.makeAll().map(\.colorIdentifier)).subtracting(Theme.categoryColorNames), [])
    }

    func testIncreasedContrastIsNeverWeaker() {
        let modes = self.modes
        for (normal, high) in [(modes[0], modes[2]), (modes[1], modes[3])] {
            for (name, color) in [("primary", Theme.textPrimary), ("secondary", Theme.textSecondary), ("disabled", Theme.textDisabled),
                                  ("income", Theme.income), ("expense", Theme.expense), ("warning", Theme.warning), ("brand", Theme.brand)] {
                XCTAssertGreaterThan(contrast(color, Theme.surface, high), contrast(color, Theme.surface, normal), "\(name), \(high.name)")
            }
        }
    }

    // MARK: Motion

    func testMovementsStayShortAndReduceMotionRemovesThem() {
        for m in Motion.allCases {
            XCTAssertNil(m.resolved(reduceMotion: true), "\(m) with Reduce Motion")
            XCTAssertNotNil(m.resolved(reduceMotion: false))
            XCTAssertLessThanOrEqual(m.duration, m == .story ? 0.8 : 0.6, "\(m)")
        }
        XCTAssertTrue((0.1...0.15).contains(Motion.press.duration))
        XCTAssertTrue((0.15...0.22).contains(Motion.control.duration))
        XCTAssertTrue((0.22...0.3).contains(Motion.expand.duration))
        XCTAssertTrue((0.25...0.35).contains(Motion.content.duration))
        XCTAssertTrue((0.4...0.6).contains(Motion.achievement.duration))
    }

    // MARK: Shape

    /// Every token is on the scale, from small to large.
    func testTheScalesAreInOrder() {
        XCTAssertEqual(Space.all, [4, 8, 12, 16, 20, 24, 32, 40])
        XCTAssertEqual(Radius.all, Radius.all.sorted())
        XCTAssertEqual(Set(Radius.all).count, Radius.all.count)
    }

    /// The stitch runs at the same distance from the panel's edge all the way round, corners too. Measured along the
    /// diagonal of a corner, where a second reduction of the radius showed.
    func testTheStitchIsParallelToItsPanel() {
        for size in [CGSize(width: 343, height: 132), CGSize(width: 288, height: 260), CGSize(width: 440, height: 96)] {
            for radius in [Radius.panel, Radius.sheet] {
                let rect = CGRect(origin: .zero, size: size), inset = SeamStitch.standardInset
                let outer = points(SeamShape(cornerRadius: radius).path(in: rect))
                let inner = points(SeamShape(cornerRadius: radius, inset: inset).path(in: rect))
                for p in inner {
                    let distance = outer.map { hypot($0.x - p.x, $0.y - p.y) }.min() ?? 0
                    XCTAssertEqual(distance, inset, accuracy: 0.75, "radius \(radius), \(size) at \(p)")
                }
            }
        }
        XCTAssertEqual(SeamShape.innerRadius(outer: 20, inset: 6), 14, "taken off once")
        XCTAssertEqual(SeamShape.innerRadius(outer: 4, inset: 6), 0)
    }

    /// A whole, even number of stitches goes round, one of them centred at the top, so all four corners look alike.
    func testTheStitchesMeetAndMirror() {
        for size in [CGSize(width: 343, height: 132), CGSize(width: 361, height: 188.5), CGSize(width: 408, height: 97)] {
            let path = SeamShape(cornerRadius: Radius.panel, inset: SeamStitch.standardInset).path(in: CGRect(origin: .zero, size: size))
            let measure = SeamMeasure(path)
            let straight = 2 * (size.width + size.height) - 8 * SeamStitch.standardInset
            XCTAssertLessThan(measure.length, straight)
            XCTAssertGreaterThan(measure.length, straight - 40)
            let p = StitchPattern.fitted(length: measure.length, centre: measure.topCentre, dash: SeamStitch.standardDash, gap: SeamStitch.standardGap)
            let count = measure.length / (p.dash + p.gap)
            XCTAssertEqual(count, count.rounded(), accuracy: 0.001)
            XCTAssertEqual(Int(count.rounded()) % 2, 0)
            XCTAssertEqual(p.dash, SeamStitch.standardDash)
            XCTAssertEqual(p.gap, SeamStitch.standardGap, accuracy: 0.2, "the gap hardly gives")
            let atTop = (measure.topCentre + p.phase).truncatingRemainder(dividingBy: p.dash + p.gap)
            XCTAssertEqual(atTop, p.dash / 2, accuracy: 0.001, "the middle of a stitch")
        }
        // Nothing to go round: the plain pattern, never a division by zero.
        XCTAssertEqual(StitchPattern.fitted(length: 0, dash: 5, gap: 5), StitchPattern(dash: 5, gap: 5, phase: 0))
        XCTAssertEqual(StitchPattern.fitted(length: .infinity, dash: 5, gap: 5).gap, 5)
    }

    private func points(_ path: Path) -> [CGPoint] {
        var result: [CGPoint] = []
        path.cgPath.copy(dashingWithPhase: 0, lengths: [0.5, 0.01]).applyWithBlock { e in
            if e.pointee.type == .moveToPoint || e.pointee.type == .addLineToPoint { result.append(e.pointee.points[0]) }
            if e.pointee.type == .addCurveToPoint { result.append(e.pointee.points[2]) }
        }
        return result
    }

    // MARK: Buttons

    /// The two buttons of a page are exactly as big, whatever their rank.
    func testEveryKindOfButtonHasTheSameSize() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            let heights = TallyButtonStyle.Kind.allCases.map { kind in
                height(Button("Get started") {}.buttonStyle(.tally(kind)), width: 327, size: size)
            }
            XCTAssertGreaterThanOrEqual(heights[0], ControlHeight.button, "\(size)")
            for h in heights { XCTAssertEqual(h, heights[0], accuracy: 0.5, "\(size)") }
        }
        XCTAssertEqual(height(Button("Get started") {}.buttonStyle(.tally(.primary)), width: 327, size: .large), 52, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(height(Button("Remove") {}.buttonStyle(.quiet), width: 200, size: .large), Theme.minTapTarget)
    }

    /// A long name wraps; it is never cut short or made smaller.
    func testAButtonGrowsForALongName() {
        let button = Button("Attach Receipt to That Expense Instead") {}.buttonStyle(.tally(.secondary))
        XCTAssertGreaterThan(height(button, width: 200, size: .xxxLarge), ControlHeight.button + 15)
    }

    func testEveryButtonCanBeRead() {
        for mode in modes {
            for (name, words, fill) in [("primary", Theme.onBrand, Theme.primaryAction), ("secondary", Theme.brandText, Theme.secondaryAction),
                                        ("removes", Theme.destructive, Theme.secondaryAction), ("destructive", .white, Theme.destructiveFill),
                                        ("caution", Theme.onBrand, Theme.warning), ("on a panel", Theme.panelInk, Theme.cream),
                                        ("can't be used", Theme.textSecondary, Theme.secondaryAction)] {
                XCTAssertGreaterThanOrEqual(contrast(words, fill, mode), 4.5, "\(name), \(mode.name)")
            }
        }
    }

    // MARK: Layout

    func testSummaryCardsTakeAWholeRowForLongAmounts() {
        XCTAssertEqual(SummaryCard.columnCount(for: .large, longestValue: "$12,345.67".count), 2)
        XCTAssertEqual(SummaryCard.columnCount(for: .large, longestValue: "-$12,345,678.90".count), 1)
        XCTAssertEqual(SummaryCard.columnCount(for: .xxxLarge, longestValue: "-$123,456.78".count), 1)
        XCTAssertEqual(SummaryCard.columnCount(for: .accessibility3, longestValue: 3), 1)
    }

    /// One row on every iPhone the app runs on at the standard text size; two by two when a name wouldn't fit.
    func testQuickActionsFitOneRowOrFallBackToTwo() {
        let row = height(quickActions, width: 375 - 32, size: .large)
        XCTAssertGreaterThanOrEqual(row, 44)
        XCTAssertLessThan(row, 80, "One row at 375 points.")
        XCTAssertGreaterThan(height(quickActions, width: 375 - 32, size: .xxxLarge), row * 1.5, "Two rows at the largest standard text.")
        XCTAssertGreaterThan(height(quickActions, width: 320 - 32, size: .accessibility5), 44 * 4, "One under the other.")
    }

    /// The month has its own line at the accessibility text sizes, where it lost its year between the arrows.
    func testThePeriodHasItsOwnLineAtTheLargestText() {
        let stepper = PeriodStepper(title: "September 2026") { _ in }
        let row = height(stepper, width: 320 - 32, size: .xxxLarge)
        XCTAssertGreaterThanOrEqual(row, 44)
        XCTAssertLessThan(row, 60, "One line, with the arrows beside it.")
        XCTAssertGreaterThan(height(stepper, width: 320 - 32, size: .accessibility5), row + 24, "The month above the arrows.")
    }

    private var quickActions: some View {
        QuickActionLayout {
            QuickActionLabel(title: "Add", systemImage: "plus", isPrimary: true)
            QuickActionLabel(title: "Receipt", systemImage: "doc.viewfinder")
            QuickActionLabel(title: "Screenshot", systemImage: "rectangle.on.rectangle")
            QuickActionLabel(title: "Speak", systemImage: "mic")
        }
    }

    /// The amount goes under its name instead of shrinking beside it.
    func testAmountRowsStackBeforeTheyShrink() {
        let short = AmountRow(label: "Cash", amount: "$12.00")
        let long = AmountRow(label: "Borrowed from people", amount: "-$123,456,789.00")
        let one = height(short, width: 300, size: .large)
        XCTAssertGreaterThan(height(long, width: 220, size: .large), one * 1.6)
        XCTAssertLessThan(height(long, width: 420, size: .large), one * 1.4)
        let symbol = AmountRow(label: "Borrowed from people", amount: "None added", systemImage: "arrow.down.left.circle.fill")
        XCTAssertLessThan(height(symbol, width: 320, size: .large), one * 1.4, "A row with a symbol doesn't break early.")
    }

    /// The scale keeps room for its amounts, instead of drawing them over each other.
    func testChartsGrowForTheLargestText() {
        XCTAssertEqual(height(Color.clear.chartFrame(height: 200), width: 300, size: .large), 200, accuracy: 1)
        XCTAssertEqual(height(Color.clear.chartFrame(height: 200), width: 300, size: .accessibility3), 340, accuracy: 1)
    }

    /// Two buttons share a row while both labels fit in full, and Save gets a row of its own when they don't.
    func testTheBottomBarStacksForALongTitle() {
        func bar(_ title: String) -> some View {
            BottomActionBar { SaveButtonLabel(title: title, isActive: true) } secondary: { SecondaryActionLabel(title: "Later", systemImage: "tray") }
        }
        let one = height(bar("Save"), width: 375, size: .large)
        XCTAssertGreaterThan(height(bar("Save Subscription & Payment"), width: 320, size: .large), one + 40)
        XCTAssertLessThan(height(bar("Save Subscription & Payment"), width: 440, size: .large), one + 10)
    }

    /// The system switch keeps its size inside the card at every text size, however long the label is.
    func testSwitchesStayInsideTheirCard() {
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            for direction in [LayoutDirection.leftToRight, .rightToLeft] {
                let width: CGFloat = 288
                let form = VStack(alignment: .leading, spacing: 10) {
                    ExpandableSection("More options", isExpanded: .constant(true)) {
                        Toggle("Amount changes each time", isOn: .constant(true))
                        Toggle("Remind me before it's due, on the day it is due and once more if it is late", isOn: .constant(false))
                    }
                }
                .padding(14)
                .toggleStyle(AdaptiveSwitchStyle())
                .environment(\.dynamicTypeSize, size)
                .environment(\.layoutDirection, direction)
                let view = host(form, width: width)
                let switches = view.descendants(of: UISwitch.self)
                XCTAssertEqual(switches.count, 2, "\(size)")
                for s in switches {
                    let frame = s.convert(s.bounds, to: view)
                    // The card's padding is 14 points; a system switch's frame reaches 2 points past what it draws.
                    XCTAssertGreaterThanOrEqual(frame.minX, 12, "\(size) \(direction)")
                    XCTAssertLessThanOrEqual(frame.maxX, width - 12, "\(size) \(direction)")
                    XCTAssertEqual(s.transform, .identity, "Never scaled.")
                }
            }
        }
    }

    // MARK: Helpers

    private func host(_ view: some View, width: CGFloat) -> UIView {
        let controller = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: width, height: 2_000))
        window.rootViewController = controller
        window.isHidden = false
        controller.view.frame = window.bounds
        controller.view.layoutIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        addTeardownBlock { @MainActor in window.isHidden = true; window.rootViewController = nil }
        return controller.view
    }

    private func height(_ view: some View, width: CGFloat, size: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: view.fixedSize(horizontal: false, vertical: true).environment(\.dynamicTypeSize, size))
            .sizeThatFits(in: CGSize(width: width, height: 10_000)).height
    }

    private func contrast(_ a: Color, _ b: Color, _ mode: Mode) -> Double {
        let la = luminance(UIColor(a).resolvedColor(with: mode.traits)), lb = luminance(UIColor(b).resolvedColor(with: mode.traits))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private func luminance(_ color: UIColor) -> Double {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        func channel(_ c: CGFloat) -> Double { c <= 0.03928 ? Double(c) / 12.92 : pow((Double(c) + 0.055) / 1.055, 2.4) }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }
}

private extension UIView {
    func descendants<V: UIView>(of type: V.Type) -> [V] {
        subviews.flatMap { ($0 as? V).map { [$0] } ?? $0.descendants(of: type) }
    }
}
