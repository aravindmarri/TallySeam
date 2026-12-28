import Foundation
import XCTest
@testable import TallySeam

/// Layout rules for the largest text sizes (RA-30). How it looks is seen in the pictures of the UI audit.
final class LargestTextTests: XCTestCase {
    func testLongTitlesMoveIntoTheBarOnlyAtTheLargestSizes() {
        for title in ["Achievements", "Daily Allowance", "Payment Methods", "Savings Goals"] {
            XCTAssertTrue(ScreenTitleRules.fitsLarge(title, isAccessibilitySize: false))
            XCTAssertFalse(ScreenTitleRules.fitsLarge(title, isAccessibilitySize: true))
        }
        for title in ["Home", "Settings", "Budgets", "Investments"] { XCTAssertTrue(ScreenTitleRules.fitsLarge(title, isAccessibilitySize: true), title) }
    }

    func testTheAmountGrowsWithTheTextAndStaysInItsRow() {
        // At the usual size nothing changes.
        XCTAssertEqual(AmountTextSize.points(characters: 5, symbol: 1, scale: 1, width: 340), 52)
        XCTAssertEqual(AmountTextSize.points(characters: 10, symbol: 1, scale: 1, width: 340), 42)
        XCTAssertEqual(AmountTextSize.points(characters: 14, symbol: 1, scale: 1, width: 340), 34)
        XCTAssertEqual(AmountTextSize.points(characters: 1, symbol: 1, scale: 0.8, width: 340), 52)
        // At the largest it grows, less for a long amount, and always fits.
        XCTAssertGreaterThan(AmountTextSize.points(characters: 1, symbol: 1, scale: 2.2, width: 340), 80)
        XCTAssertGreaterThan(AmountTextSize.points(characters: 5, symbol: 1, scale: 2.2, width: 340), 52)
        for count in 1...13 {
            let size = AmountTextSize.points(characters: count, symbol: 1, scale: 2.2, width: 340)
            XCTAssertLessThanOrEqual(size, AmountTextSize.largest)
            if size > 34 { XCTAssertLessThanOrEqual(size * 0.64 * CGFloat(count + 1), 340) }
        }
    }

    func testTheMonthsUnderAChart() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        let july = c.date(from: DateComponents(year: 2026, month: 7, day: 15))!, december = c.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        XCTAssertTrue(ChartMonthWords.range(july, december).contains(" to "))
        XCTAssertFalse(ChartMonthWords.range(july, july).contains(" to "))
    }

    func testTheBarsOfARankedChartShareOneScale() {
        func slice(_ minorUnits: Int64) -> ChartSlice { ChartSlice(id: "\(minorUnits)", label: "Card", colorIdentifier: "gray", minorUnits: minorUnits) }
        let slices = [slice(20_000), slice(5_000), slice(1)]
        XCTAssertEqual(RankedBarChart.share(of: 20_000, in: slices), 1)
        XCTAssertEqual(RankedBarChart.share(of: 5_000, in: slices), 0.25)
        // Small and zero amounts still show a bar, and nothing is divided by zero.
        XCTAssertEqual(RankedBarChart.share(of: 1, in: slices), 0.02)
        XCTAssertEqual(RankedBarChart.share(of: 0, in: [slice(0)]), 0.02)
        XCTAssertEqual(RankedBarChart.share(of: -500, in: slices), 0.02)
    }
}
