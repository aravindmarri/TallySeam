import Foundation
import XCTest
@testable import TallySeam

/// Phase F fixes to money and share parsing: Indian lakh grouping, decimal-comma amounts on
/// statements, leading-zero amounts and ambiguous share counts. Synthetic data only.
@MainActor
final class PhaseFParsingTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .current
        return c
    }()

    // MARK: - Statement amounts

    func testStatementTokensReadIndianGrouping() {
        let t = MoneyText.tokens(in: "SALARY ACME 1,25,000.00 45,678.90", currencyCode: "INR")
        XCTAssertEqual(t.map(\.value), [12_500_000, 4_567_890])
        XCTAssertEqual(MoneyText.tokens(in: "TRANSFER 12,34,567.00", currencyCode: "INR").map(\.value), [123_456_700])
        XCTAssertEqual(MoneyText.tokens(in: "TRANSFER 1,00,00,000.00 CR", currencyCode: "INR").map(\.value), [1_000_000_000])
    }

    func testStatementTokensSkipDecimalCommaAmounts() {
        XCTAssertTrue(MoneyText.tokens(in: "REWE Markt 1.234,56 EUR", currencyCode: "EUR").isEmpty, "not read as 1.23")
        XCTAssertTrue(MoneyText.tokens(in: "Total 1.234,56", currencyCode: "EUR").isEmpty)
    }

    func testStatementTokensStillReadUSDAmounts() {
        let t = MoneyText.tokens(in: "10/05 STORE #2456 ON 10/04 $1,234.56 (12.00) 8.10- 3.00 CR 99")
        XCTAssertEqual(t.map(\.value), [123_456, -1_200, -810, 300])
        XCTAssertEqual(MoneyText.tokens(in: "PAYROLL 2,500.00 3,500.00").map(\.value), [250_000, 350_000])
    }

    func testBankLineWithIndianGroupingKeepsAmountAndBalanceApart() {
        let periodEnd = cal.date(from: DateComponents(year: 2026, month: 10, day: 31, hour: 12)) ?? Date()
        let text = DocumentText(pages: [DocumentPage(index: 0, lines: ["10/01 SALARY ACME 1,25,000.00 45,678.90"], source: .plainText)])
        let header = StatementHeader(periodEnd: periodEnd, currencyCode: "INR")
        let result = StatementLineParser.parse(text: text, kind: .bankStatement, header: header, calendar: cal, referenceDate: periodEnd)
        XCTAssertEqual(result.lines.count, 1)
        XCTAssertEqual(result.lines.first?.amountMinorUnits, 12_500_000)
        XCTAssertEqual(result.lines.first?.runningBalance, 4_567_890, "the balance column is not taken as the amount")
        XCTAssertEqual(result.lines.first?.description, "SALARY ACME")
    }

    // MARK: - Typed and imported amounts

    func testLeadingZeroAmountsAreNotReadAsGrouping() {
        XCTAssertNil(CurrencyMath.parse("0.125", currencyCode: "USD"), "not $125.00")
        XCTAssertNil(CurrencyMath.parse("0,125", currencyCode: "USD"))
        XCTAssertNil(CurrencyMath.parse("00.125", currencyCode: "USD"))
        XCTAssertNil(CurrencyMath.parse(".125", currencyCode: "USD"))
        XCTAssertNil(CurrencyMath.parse("0,005", currencyCode: "USD"), "not $5.00")
        XCTAssertNil(CurrencyMath.parse("0.125", currencyCode: "JPY"))
        XCTAssertNil(CurrencyMath.parse("1234.567", currencyCode: "USD"), "four digits before the separator can't be grouping")
    }

    func testGroupingAndThreeDecimalCurrenciesStillParse() {
        XCTAssertEqual(CurrencyMath.parse("1,234", currencyCode: "USD"), 123_400)
        XCTAssertEqual(CurrencyMath.parse("1.234", currencyCode: "USD"), 123_400)
        XCTAssertEqual(CurrencyMath.parse("12,500", currencyCode: "USD"), 1_250_000)
        XCTAssertEqual(CurrencyMath.parse("1,200", currencyCode: "JPY"), 1_200)
        XCTAssertEqual(CurrencyMath.parse("0.125", currencyCode: "KWD"), 125)
        XCTAssertEqual(CurrencyMath.parse("0.12", currencyCode: "USD"), 12)
        XCTAssertEqual(CurrencyMath.parse("1,234,567", currencyCode: "USD"), 123_456_700)
    }

    func testMalformedGroupingIsRejectedInsteadOfReadAsALargerAmount() {
        XCTAssertNil(CurrencyMath.parse("6.1.0", currencyCode: "USD"), "not $610.00")
        XCTAssertNil(CurrencyMath.parse("12.3.4", currencyCode: "USD"), "not $1,234.00")
        XCTAssertNil(CurrencyMath.parse("1,23.45", currencyCode: "USD"), "not $123.45")
        XCTAssertNil(CurrencyMath.parse("1,234,", currencyCode: "USD"))
        XCTAssertNil(CurrencyMath.parse("1,2345", currencyCode: "USD"))
        XCTAssertNil(CurrencyMath.parse("1.234,567.89", currencyCode: "USD"), "two kinds of grouping")
        XCTAssertEqual(CurrencyMath.parse("1.234.567,89", currencyCode: "EUR"), 123_456_789)
        XCTAssertEqual(CurrencyMath.parse("1,23,456.78", currencyCode: "INR"), 12_345_678, "Indian grouping")
        XCTAssertEqual(CurrencyMath.parse("12,34,56,789", currencyCode: "INR"), 12_345_678_900)
        XCTAssertEqual(CurrencyMath.parse("1,234.", currencyCode: "USD"), 123_400)
        XCTAssertEqual(CurrencyMath.parse("6.10", currencyCode: "USD"), 610)
    }

    // MARK: - Receipt totals

    func testReceiptTotalWithIndianGrouping() {
        let parser = ReceiptParserService()
        let r = parser.parse(text: "Sample Electronics\nTOTAL ₹1,25,000.00", defaultCurrency: "USD")
        XCTAssertEqual(r.total?.value, 12_500_000, "not 1.25")
        XCTAssertEqual(r.currencyCode?.value, "INR")
        XCTAssertEqual(parser.parse(text: "Sample Store\nTOTAL 12,34,567.00", defaultCurrency: "INR").total?.value, 123_456_700)
    }

    func testReceiptAmountsStillReadCommonFormats() {
        let parser = ReceiptParserService()
        XCTAssertEqual(parser.parse(text: "Sample Store\nTOTAL $1,249.99", defaultCurrency: "USD").total?.value, 124_999)
        XCTAssertEqual(parser.parse(text: "Sample Markt\nTOTAL EUR 1.234,56", defaultCurrency: "USD").total?.value, 123_456)
        XCTAssertEqual(parser.parse(text: "Sample Cafe\nTOTAL 12,34", defaultCurrency: "EUR").total?.value, 1_234)
    }

    // MARK: - Share counts

    func testAmbiguousShareCountsAreRejected() {
        XCTAssertNil(InvestmentMath.parseShares("1,000"), "not 1 share")
        XCTAssertNil(InvestmentMath.parseShares("12,500"))
        XCTAssertNil(InvestmentMath.parseShares("1,000.5"))
        XCTAssertNil(InvestmentMath.parseShares("1,000,000"))
    }

    func testDecimalCommaShareCountsStillParse() {
        XCTAssertEqual(InvestmentMath.parseShares("0,123"), 123_000)
        XCTAssertEqual(InvestmentMath.parseShares("2,5"), 2_500_000)
        XCTAssertEqual(InvestmentMath.parseShares("0,123456"), 123_456)
        XCTAssertEqual(InvestmentMath.parseShares("1000"), 1_000_000_000)
        XCTAssertEqual(InvestmentMath.parseShares("1.000"), 1_000_000)
    }
}
