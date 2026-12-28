import SwiftUI
import XCTest
@testable import TallySeam

/// The rules for wide windows, such as the inner display of iPhone Duo. How it looks is seen in ui-audit.yml, suite duo.
final class WideLayoutTests: XCTestCase {
    /// Content widths in points: ordinary iPhones, then iPhone Duo closed, open upright and open on its side.
    private let phones: [CGFloat] = [320, 375, 393, 402, 440]
    private let duoClosed: CGFloat = 466 - 84, duoUpright: CGFloat = 669, duoOpen: CGFloat = 951 - 84

    func testNothingChangesOnOrdinaryPhones() {
        for width in phones + [duoClosed] {
            XCTAssertNil(WideLayout.sideMargin(width: width), "\(width)")
            XCTAssertFalse(WideLayout.hasColumns(width: width - 2 * Space.m, textSize: .large), "\(width)")
        }
    }

    func testListsStayReadableOnTheOpenDuo() throws {
        XCTAssertNil(WideLayout.sideMargin(width: duoUpright))
        let side = try XCTUnwrap(WideLayout.sideMargin(width: duoOpen))
        XCTAssertLessThanOrEqual(duoOpen - 2 * side, WideLayout.readableWidth + 1)
        XCTAssertGreaterThan(side, Space.l)
        // A little too wide isn't worth a margin smaller than the system's own.
        XCTAssertNil(WideLayout.sideMargin(width: WideLayout.readableWidth + 2 * Space.l))
    }

    func testCardsGoSideBySideOnlyWithRoomAndNotAtTheLargestText() {
        let width = duoOpen - 2 * Space.m
        XCTAssertTrue(WideLayout.hasColumns(width: width, textSize: .large))
        XCTAssertTrue(WideLayout.hasColumns(width: width, textSize: .xxxLarge))
        XCTAssertFalse(WideLayout.hasColumns(width: width, textSize: .accessibility1))
        XCTAssertFalse(WideLayout.hasColumns(width: duoUpright - 2 * Space.m, textSize: .large))
    }

    func testColumnsLeaveOutTheFold() {
        let flat = WideLayout.columns(width: 835, spacing: 16, fold: nil)
        XCTAssertEqual(flat[0].upperBound - flat[0].lowerBound, flat[1].upperBound - flat[1].lowerBound)
        XCTAssertEqual(flat[1].lowerBound - flat[0].upperBound, 16)
        XCTAssertEqual(flat[1].upperBound, 835)

        let folded = WideLayout.columns(width: 835, spacing: 16, fold: FoldGap(start: 440, end: 480))
        XCTAssertEqual(folded, [0...440, 480...835])
        // A fold that leaves too little on one side is not followed.
        XCTAssertEqual(WideLayout.columns(width: 835, spacing: 16, fold: FoldGap(start: 100, end: 140)), flat)
        XCTAssertEqual(WideLayout.columns(width: 835, spacing: 16, fold: FoldGap(start: 700, end: 740)), flat)
        // No width yet is no reason to stop.
        XCTAssertEqual(WideLayout.columns(width: 0, spacing: 16, fold: nil).count, 2)
    }

    func testCardsFillTheShorterColumnInTheirOrder() {
        func card(_ height: CGFloat, spans: Bool = false) -> (spans: Bool, heights: [CGFloat]) { (spans, spans ? [height] : [height, height]) }
        let placed = WideLayout.place([card(50, spans: true), card(200), card(60), card(80), card(40, spans: true), card(10)], spacing: 16)
        XCTAssertEqual(placed.cards.map(\.column), [nil, 0, 1, 1, nil, 0])
        XCTAssertEqual(placed.cards.map(\.y), [0, 66, 66, 142, 282, 338])
        XCTAssertEqual(placed.height, 348)
        XCTAssertEqual(WideLayout.place([], spacing: 16).height, 0)
        // A card is as high as its own column makes it.
        XCTAssertEqual(WideLayout.place([(false, [10, 99]), (false, [99, 30])], spacing: 16).height, 30)
    }
}
