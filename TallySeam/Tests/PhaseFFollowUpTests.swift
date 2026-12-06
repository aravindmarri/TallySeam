import Foundation
import XCTest
@testable import TallySeam

/// Phase F follow-ups: CSV amounts with a leading decimal point, the CSV export order, and the
/// diagnostic report's file name on the user's own calendar day. Synthetic data only.
@MainActor
final class PhaseFFollowUpTests: XCTestCase {
    // MARK: - CSV amounts with a leading decimal point

    func testLeadingDecimalPointIsNotDropped() {
        // ".125" is 0.125, which USD can't hold: rejected like "0.125", never read as 125.00.
        XCTAssertNil(CSVAmountParser.parse(".125", currencyCode: "USD"), "not $125.00")
        XCTAssertNil(CSVAmountParser.parse("0.125", currencyCode: "USD"))
        XCTAssertNil(CSVAmountParser.parse("$.125", currencyCode: "USD"))
        XCTAssertNil(CSVAmountParser.parse("-.125", currencyCode: "USD"))
        XCTAssertNil(CSVAmountParser.parse("(.125)", currencyCode: "USD"))
        XCTAssertNil(CSVAmountParser.parse(",125", currencyCode: "USD"))
        XCTAssertNil(CSVAmountParser.parse(".5", currencyCode: "JPY"))
    }

    func testLeadingDecimalPointReadsAsAFraction() {
        XCTAssertEqual(CSVAmountParser.parse(".50", currencyCode: "USD"), 50, "not $50.00")
        XCTAssertEqual(CSVAmountParser.parse("$.50", currencyCode: "USD"), 50)
        XCTAssertEqual(CSVAmountParser.parse("-.50", currencyCode: "USD"), -50)
        XCTAssertEqual(CSVAmountParser.parse("(.50)", currencyCode: "USD"), -50)
        XCTAssertEqual(CSVAmountParser.parse(".50 DR", currencyCode: "USD"), -50)
        XCTAssertEqual(CSVAmountParser.parse(",50", currencyCode: "EUR"), 50)
        XCTAssertEqual(CSVAmountParser.parse(".125", currencyCode: "KWD"), 125)
    }

    func testAbbreviationDotBeforeTheNumberIsIgnored() {
        XCTAssertEqual(CSVAmountParser.parse("Rs.125", currencyCode: "INR"), 12_500)
        XCTAssertEqual(CSVAmountParser.parse("Rs. 1,234.56", currencyCode: "INR"), 123_456)
    }

    func testOtherAmountFormatsUnchanged() {
        let cases: [(String, Int64?)] = [
            ("-12.50", -1_250), ("12.50", 1_250), ("+12.50", 1_250), ("(12.50)", -1_250), ("12.50-", -1_250),
            ("12.50 CR", 1_250), ("12.50 DR", -1_250), ("$1,234.56", 123_456), ("-$1,234.56", -123_456),
            ("USD -7", -700), ("1.234,56", 123_456), ("\u{2212}3.00", -300), ("1 234,56", 123_456), ("0.00", 0),
            ("", nil), ("abc", nil), ("12-50", nil), ("1.234", 123_400), ("0.50", 50),
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(CSVAmountParser.parse(raw, currencyCode: "USD"), expected, raw)
        }
    }

    // MARK: - CSV export order

    func testExportOrdersByDateThenCreatedThenId() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let day = Date(timeIntervalSince1970: 1_773_576_000)
        let earlier = day.addingTimeInterval(-86_400)
        let lowId = try XCTUnwrap(UUID(uuidString: "00000000-0000-0000-0000-000000000001"))
        let highId = try XCTUnwrap(UUID(uuidString: "FFFFFFFF-0000-0000-0000-000000000001"))
        let records = [
            TransactionRecord(id: highId, transactionDate: day, createdAt: day, amountMinorUnits: 100,
                              currencyCode: "USD", title: "Delta", transactionType: .expense),
            TransactionRecord(id: lowId, transactionDate: day, createdAt: day, amountMinorUnits: 100,
                              currencyCode: "USD", title: "Charlie", transactionType: .expense),
            TransactionRecord(transactionDate: day, createdAt: earlier, amountMinorUnits: 100,
                              currencyCode: "USD", title: "Bravo", transactionType: .expense),
            TransactionRecord(transactionDate: earlier, createdAt: day, amountMinorUnits: 100,
                              currencyCode: "USD", title: "Alpha", transactionType: .expense),
        ]
        let csv = CSVTransactionExporter.csv(records: records, categoryNames: [:], paymentMethodNames: [:], calendar: cal)
        let positions = try ["Alpha", "Bravo", "Charlie", "Delta"].map { try XCTUnwrap(csv.range(of: $0)?.lowerBound, $0) }
        XCTAssertEqual(positions, positions.sorted())
    }

    // MARK: - Diagnostic report file name

    func testDiagnosticFilenameUsesTheLocalDay() throws {
        // 00:30 UTC on 15 March 2026 is still the evening of 14 March in New York.
        let date = Date(timeIntervalSince1970: 1_773_534_600)
        let newYork = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        XCTAssertEqual(DiagnosticExportService.filename(date, timeZone: newYork), "TallySeam-Diagnostics-2026-03-14.zip")
        XCTAssertEqual(DiagnosticExportService.filename(date, timeZone: utc), "TallySeam-Diagnostics-2026-03-15.zip")
        XCTAssertEqual(DiagnosticExportService.filename(date, timeZone: tokyo), "TallySeam-Diagnostics-2026-03-15.zip")
    }
}
