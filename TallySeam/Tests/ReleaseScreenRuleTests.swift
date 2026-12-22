import AVFoundation
import XCTest
@testable import TallySeam

/// Screen rules that don't need a simulator.
@MainActor
final class ReleaseScreenRuleTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func at(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }

    /// PERF-05. Left open over midnight on December 31, Home moves to January; a month the person chose stays.
    func testHomeFollowsTheNewMonth() {
        let home = DashboardViewModel(now: at(2027, 12, 31), calendar: calendar)
        home.followToday(now: at(2028, 1, 1))
        XCTAssertEqual(home.selectedMonth, calendar.monthRange(containing: at(2028, 1, 1)).start)
        home.moveMonth(by: -3)
        let october = home.selectedMonth
        home.followToday(now: at(2028, 2, 1))
        XCTAssertEqual(home.selectedMonth, october)
    }

    /// PERF-01. The same suggestions as before, found once for a long statement among many saved ones.
    func testSuggestionsForALongStatementAreFoundAtOnce() {
        func match(_ line: UUID, primary: Bool, score: Int, status: MatchStatus = .suggested) -> ReconciliationMatch {
            let m = ReconciliationMatch(statementTransactionId: line, candidate: MatchCandidate(transactionId: UUID(), score: score, strength: .strong, reasons: [],
                                                                                                 dateDifferenceDays: 0, amountDifferenceMinorUnits: 0, merchantSimilarity: 100),
                                        isAmbiguous: false, isPrimary: primary)
            m.status = status
            return m
        }
        let lines = (0..<200).map { _ in UUID() }
        var all: [ReconciliationMatch] = []
        for _ in 0..<4_400 { all.append(match(UUID(), primary: true, score: 90)) }
        for line in lines { all += [match(line, primary: false, score: 40), match(line, primary: true, score: 80), match(line, primary: false, score: 60)] }
        let rejected = UUID()
        all.append(match(rejected, primary: true, score: 99, status: .rejected))
        let start = ContinuousClock.now
        let found = StatementSuggestions(all, lineIds: Set(lines + [rejected]))
        XCTAssertEqual(lines.compactMap { found.primary($0)?.score }, Array(repeating: 80, count: 200))
        XCTAssertEqual(found.alternatives(lines[0]).map(\.score), [60, 40])
        XCTAssertNil(found.primary(rejected))
        XCTAssertNil(found.primary(all[0].statementTransactionId), "Another statement's line")
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(1))
    }

    /// UX-07. An untouched check-in has nothing to record.
    func testABlankCheckInCannotBeSaved() {
        XCTAssertEqual(MonthlyCheckInView.blankCount(["", " ", "", ""]), 4)
        XCTAssertEqual(MonthlyCheckInView.blankCount(["100", "", "0", ""]), 2)
    }

    /// PA-07.
    func testARefusedCameraIsRecognized() {
        XCTAssertTrue(CameraAccess.isRefused(.denied))
        XCTAssertTrue(CameraAccess.isRefused(.restricted))
        XCTAssertFalse(CameraAccess.isRefused(.notDetermined), "iOS asks the first time")
        XCTAssertFalse(CameraAccess.isRefused(.authorized))
    }
}
