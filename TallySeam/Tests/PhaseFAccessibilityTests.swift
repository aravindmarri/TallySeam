import SwiftUI
import UIKit
import XCTest
@testable import TallySeam

/// Phase F accessibility fixes: text contrast in light and dark mode, layout at accessibility text sizes,
/// spoken names, and the receipt duplicate check that now builds records only for matching amounts.
@MainActor
final class PhaseFAccessibilityTests: XCTestCase {
    private var light: UITraitCollection { UITraitCollection(userInterfaceStyle: .light) }
    private var dark: UITraitCollection { UITraitCollection(userInterfaceStyle: .dark) }
    private let white = UIColor(red: 1, green: 1, blue: 1, alpha: 1)

    // MARK: Contrast

    /// 2.3: the app's own screens are forest green. The icon and the launch screen keep the icon's teal.
    func testBrandIsForestGreenAndTheLaunchScreenKeepsTheIconTeal() throws {
        assertRGB(resolve(Theme.brand, light), 23, 78, 67)
        assertRGB(resolve(Theme.heroStart, light), 23, 78, 67)
        let launch = try XCTUnwrap(UIColor(named: LaunchPalette.colorName, in: Bundle(for: AppContainer.self), compatibleWith: light))
        assertRGB(launch.resolvedColor(with: light), 15, 118, 110)
    }

    func testFilledButtonLabelsReachAAOnTheBrandFill() {
        for traits in [light, dark] {
            let ratio = contrast(resolve(Theme.onBrand, traits), resolve(Theme.brand, traits))
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "button label on brand fill, \(traits.userInterfaceStyle.rawValue)")
        }
        // White on the soft dark-mode fill would be under 2:1; the dark-mode label is near-black instead.
        XCTAssertLessThan(contrast(white, resolve(Theme.brand, dark)), 3)
    }

    func testWhiteHeroTextReachesAAAcrossTheGradient() {
        for traits in [light, dark] {
            let start = resolve(Theme.heroStart, traits)
            let end = resolve(Theme.brandDeep, traits)
            XCTAssertGreaterThanOrEqual(contrast(white, start), 4.5)
            XCTAssertGreaterThanOrEqual(contrast(white, end), 4.5)
            // The hero captions are white at 0.9 opacity.
            XCTAssertGreaterThanOrEqual(contrast(blend(white, alpha: 0.9, over: start), start), 4.5)
        }
    }

    func testWarningTextAndWarningButtonReachAA() {
        XCTAssertGreaterThanOrEqual(contrast(resolve(Theme.warning, light), white), 4.5)
        for traits in [light, dark] {
            let surface = resolve(Theme.surface, traits)
            XCTAssertGreaterThanOrEqual(contrast(resolve(Theme.warning, traits), surface), 4.5)
            XCTAssertGreaterThanOrEqual(contrast(resolve(Theme.onBrand, traits), resolve(Theme.warning, traits)), 4.5,
                                        "label on the orange Record as Transfer button")
        }
    }

    func testIncomeExpenseAndNetTextReachAAOnCardsAndScreens() {
        for traits in [light, dark] {
            for (name, color) in [("income", Theme.income), ("expense", Theme.expense), ("net", Theme.net)] {
                let fg = resolve(color, traits)
                XCTAssertGreaterThanOrEqual(contrast(fg, resolve(Theme.surface, traits)), 4.5, "\(name) on surface")
                XCTAssertGreaterThanOrEqual(contrast(fg, resolve(Theme.background, traits)), 4.5, "\(name) on background")
            }
        }
        XCTAssertGreaterThanOrEqual(contrast(resolve(Theme.income, light), white), 4.5)
        XCTAssertGreaterThanOrEqual(contrast(resolve(Theme.expense, light), white), 4.5)
    }

    func testLaunchTaglineReachesAAOnTheLaunchColour() throws {
        let bundle = Bundle(for: AppContainer.self)
        for traits in [light, dark] {
            let bg = try XCTUnwrap(UIColor(named: LaunchPalette.colorName, in: bundle, compatibleWith: traits)).resolvedColor(with: traits)
            XCTAssertGreaterThanOrEqual(contrast(blend(white, alpha: 0.9, over: bg), bg), 4.5)
        }
    }

    // MARK: Layout and spoken names

    func testSummaryCardsUseOneColumnAndWrapAtAccessibilitySizes() {
        XCTAssertEqual(SummaryCard.columnCount(for: .large), 2)
        XCTAssertEqual(SummaryCard.columnCount(for: .xxxLarge), 2)
        XCTAssertEqual(SummaryCard.columnCount(for: .accessibility1), 1)
        XCTAssertEqual(SummaryCard.columnCount(for: .accessibility5), 1)
        XCTAssertEqual(1.counted("transaction"), "1 transaction")
        XCTAssertEqual(0.counted("transaction"), "0 transactions")
        XCTAssertEqual(2.counted("category", "categories"), "2 categories")
        // Rows put the amount under the name instead of squeezing both; the amount stays on one line and shrinks.
        XCTAssertFalse(AdaptiveRow<EmptyView, EmptyView>.stacks(at: .xxxLarge))
        XCTAssertTrue(AdaptiveRow<EmptyView, EmptyView>.stacks(at: .accessibility1))
        XCTAssertTrue(AdaptiveRow<EmptyView, EmptyView>.stacks(at: .accessibility5))
    }

    func testEveryCategoryAndGoalIconHasASpokenName() {
        for symbol in CategoryEditorView.symbols + SavingsGoalRecord.symbols {
            let name = CategoryEditorView.symbolName(symbol)
            XCTAssertNotEqual(name, "Icon", "\(symbol) has no spoken name")
            XCTAssertFalse(name.contains("."), "\(symbol) would be read as an identifier")
        }
        XCTAssertEqual(CategoryEditorView.symbolName("cup.and.saucer.fill"), "Coffee")
        XCTAssertEqual(CategoryEditorView.symbolName("not.a.symbol"), "Icon")
    }

    func testPortfolioDataTableListsEachMonthAsMoney() {
        let s = MonthlySnapshot(month: 202611, currencyCode: "USD", cashMinorUnits: 1_000, bankMinorUnits: 2_000,
                                investmentsMinorUnits: 24_000, creditCardDebtMinorUnits: 500)
        let rows = PortfolioHistoryChart.tableRows([s], calendar: Calendar(identifier: .gregorian))
        XCTAssertEqual(rows.count, 1)
        let value = rows.first?.value ?? ""
        XCTAssertTrue(value.contains(CurrencyMath.format(24_000, currencyCode: "USD")))
        XCTAssertTrue(value.contains(CurrencyMath.format(NetWorth(s.balances).netWorthMinorUnits, currencyCode: "USD")))
    }

    // MARK: Receipt duplicate check

    func testDuplicateCandidatesGiveTheSameMatchesAsEveryTransaction() throws {
        let p = try PersistenceService(inMemory: true)
        let cal = Calendar.current
        let day = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 12)))
        let nextDay = try XCTUnwrap(cal.date(byAdding: .day, value: 1, to: day))
        let records = [
            TransactionRecord(transactionDate: day, amountMinorUnits: 1_250, currencyCode: "USD", merchant: "Corner Cafe",
                              title: "Coffee", transactionType: .expense),
            TransactionRecord(transactionDate: nextDay, amountMinorUnits: 1_250, currencyCode: "USD", merchant: "Corner Cafe",
                              title: "Coffee", transactionType: .expense),
            TransactionRecord(transactionDate: day, amountMinorUnits: 999, currencyCode: "USD", merchant: "Corner Cafe",
                              title: "Snack", transactionType: .expense),
            TransactionRecord(transactionDate: day, amountMinorUnits: 1_250, currencyCode: "USD", merchant: "Sample Store",
                              title: "Other", transactionType: .income),
        ]
        let models = records.map { MoneyTransaction(record: $0) }
        models.forEach { p.context.insert($0) }
        try p.context.save()

        let amounts: [Int64?] = [1_250, 999, 5, 0, -1_250, nil]
        for amount in amounts {
            let all = DuplicateDetectionService.findDuplicates(
                fingerprint: nil, amountMinorUnits: amount, date: day, merchant: "Corner Cafe",
                receipts: [], transactions: models.map(\.record), calendar: cal)
            let fast = DuplicateDetectionService.findDuplicates(
                fingerprint: nil, amountMinorUnits: amount, date: day, merchant: "Corner Cafe",
                receipts: [], transactions: ReceiptReviewView.duplicateCandidates(models, amountMinorUnits: amount), calendar: cal)
            XCTAssertEqual(all.map(\.transactionId), fast.map(\.transactionId), "amount \(String(describing: amount))")
        }
        XCTAssertEqual(ReceiptReviewView.duplicateCandidates(models, amountMinorUnits: 1_250).count, 3)
        XCTAssertTrue(ReceiptReviewView.duplicateCandidates(models, amountMinorUnits: nil).isEmpty)
        XCTAssertTrue(ReceiptReviewView.duplicateCandidates(models, amountMinorUnits: 0).isEmpty)
    }

    // MARK: Helpers

    private func resolve(_ color: Color, _ traits: UITraitCollection) -> UIColor {
        UIColor(color).resolvedColor(with: traits)
    }

    private func rgb(_ color: UIColor) -> (Double, Double, Double) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a))
        return (Double(r), Double(g), Double(b))
    }

    /// WCAG 2.x relative luminance.
    private func luminance(_ color: UIColor) -> Double {
        func channel(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let (r, g, b) = rgb(color)
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }

    private func contrast(_ a: UIColor, _ b: UIColor) -> Double {
        let la = luminance(a), lb = luminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    /// `fg` drawn at `alpha` over an opaque `bg`.
    private func blend(_ fg: UIColor, alpha: Double, over bg: UIColor) -> UIColor {
        let f = rgb(fg), b = rgb(bg)
        return UIColor(red: CGFloat(f.0 * alpha + b.0 * (1 - alpha)), green: CGFloat(f.1 * alpha + b.1 * (1 - alpha)),
                       blue: CGFloat(f.2 * alpha + b.2 * (1 - alpha)), alpha: 1)
    }

    private func assertRGB(_ color: UIColor, _ red: Int, _ green: Int, _ blue: Int,
                           file: StaticString = #filePath, line: UInt = #line) {
        let (r, g, b) = rgb(color)
        XCTAssertEqual(Int((r * 255).rounded()), red, file: file, line: line)
        XCTAssertEqual(Int((g * 255).rounded()), green, file: file, line: line)
        XCTAssertEqual(Int((b * 255).rounded()), blue, file: file, line: line)
    }
}
