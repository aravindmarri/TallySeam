import Foundation
import XCTest
@testable import TallySeam

/// Amounts, rates and dates in the digits of any script (RA-32), and dates written as one number (RA-31).
final class NumberTextTests: XCTestCase {
    private let us = Locale(identifier: "en_US"), saudi = Locale(identifier: "ar_SA"), germany = Locale(identifier: "de_DE")

    private func typed(_ text: String, _ code: String = "USD", _ locale: Locale? = nil) -> Int64? {
        CurrencyMath.parseTyped(text, currencyCode: code, locale: locale ?? us)
    }

    func testAmountsInOtherDigitsAreExact() {
        let cases: [(String, Int64)] = [
            ("١٢٣٤٫٥٦", 123_456), ("١٬٢٣٤٫٥٦", 123_456), ("١٬٢٣٤", 123_400), ("٠٫٠٥", 5), ("٫٥", 50), ("١٢", 1_200), ("١٢.٥٠", 1_250),
            ("۱۲۳۴٫۵۶", 123_456), ("१२३४.५६", 123_456), ("१,२३,४५६.७८", 12_345_678), ("१٬२३٬४५६", 12_345_600), ("১২৩৪.৫৬", 123_456),
            ("１２３４．５６", 123_456), ("１，２３４．５６", 123_456), ("$ ١٢٫٥٠", 1_250), ("12٫50", 1_250), ("\u{200F}١٢٫٥٠\u{200F}", 1_250),
        ]
        for (text, expected) in cases {
            XCTAssertEqual(typed(text), expected, text)
            XCTAssertEqual(CSVAmountParser.parse(text, currencyCode: "USD"), expected, text)
        }
        XCTAssertEqual(typed("١٫٢٣٤", "KWD"), 1_234)
        XCTAssertEqual(typed("١٬٢٣٤", "KWD"), 1_234_000, "\u{066C} always separates thousands, also where three decimals are usual.")
        XCTAssertEqual(typed("१२३४", "JPY"), 1_234)
        XCTAssertEqual(CSVAmountParser.parse("-١٢٫٥٠", currencyCode: "USD"), -1_250)
        XCTAssertEqual(CSVAmountParser.parse("(१२.५०)", currencyCode: "USD"), -1_250)
        XCTAssertEqual(typed("٩٩٩٩٫٩٩"), 999_999)
    }

    func testTextThatCanMeanTwoThingsIsRefused() {
        for text in ["1٢", "١२", "١٢٫٣٤٥", "١٫٢٫٣", "١٫٢.٣", "١.٢٣٤٫٥٦", "١٢٬٣٤", "٬١٢٣", "١٢،٥٠", "١٫٢٣٤٬٥", "½", "五", "-١٢", "١٢ e", "٫", ""] {
            XCTAssertNil(typed(text), text)
        }
        XCTAssertNil(typed("१.२३४"), "A slip as likely as thousands, as with ordinary digits.")
        XCTAssertNil(typed("1.234", "USD", saudi), "Where \u{066B} is the separator, the point of the keyboard stands for it.")
        XCTAssertNil(typed("१,२३४", "EUR", germany))
        XCTAssertNil(typed("١٢٫٥", "JPY"))
        XCTAssertNil(typed("٩٩٩٩٩٩٩٩٩٩٩٩٩٩٩٩"))
    }

    /// Ordinary input is untouched: every spelling gives what it gave before.
    func testOrdinaryDigitsReadAsBefore() {
        for text in ["12.50", "1,234.56", "1.234,56", "12,5", " 7 ", "$5", "€ 3,20", "1 234.50"] {
            XCTAssertEqual(NumberText.western(text, fractionDigits: 2), text)
        }
        XCTAssertEqual(typed("1,234.56"), 123_456)
        XCTAssertEqual(typed("1.234,56", "EUR", germany), 123_456)
        XCTAssertNil(typed("12.345"))
        XCTAssertNil(typed("1e5"))
    }

    func testWhatIPhoneItselfPrintsCanBeTypedBack() {
        for (code, language) in [("USD", "ar_SA@numbers=arab"), ("INR", "hi_IN@numbers=deva"), ("INR", "mr_IN@numbers=deva"), ("EUR", "fa_IR@numbers=arabext"), ("USD", "bn_BD@numbers=beng")] {
            let locale = Locale(identifier: language), f = NumberFormatter()
            f.locale = locale; f.numberStyle = .decimal
            f.minimumFractionDigits = 2; f.maximumFractionDigits = 2
            for minor in [Int64(5), 100, 123_456, 98_765_432] {
                let text = f.string(from: NSDecimalNumber(decimal: CurrencyMath.decimal(fromMinorUnits: minor, currencyCode: code)))!
                XCTAssertEqual(CurrencyMath.parseTyped(text, currencyCode: code, locale: locale), minor, "\(language) \(text)")
            }
        }
    }

    func testQuickAddTakesTheDigitsOfTheKeyboard() {
        XCTAssertEqual(AmountEntry(typed: "١٢٫٥٠", currencyCode: "USD", decimalSeparator: "٫")?.minorUnits, 1_250)
        XCTAssertEqual(AmountEntry(typed: "१२.५", currencyCode: "INR", decimalSeparator: ".")?.minorUnits, 1_250)
        XCTAssertNil(AmountEntry(typed: "١٢٫٥٠١", currencyCode: "USD", decimalSeparator: "٫"))
        XCTAssertNil(AmountEntry(typed: "1٢", currencyCode: "USD", decimalSeparator: "."))
    }

    func testRatesSharesDaysAndCardDigits() {
        XCTAssertEqual(LoanRate.parse("٦٫٨٧٥"), 6_875)
        XCTAssertEqual(LoanRate.parse("६.५%"), 6_500)
        XCTAssertNil(LoanRate.parse("6٫٨٧٥"))
        XCTAssertEqual(InvestmentMath.parseShares("٢٫٥"), 2_500_000)
        XCTAssertEqual(InvestmentMath.parseShares("१०"), 10_000_000)
        XCTAssertEqual(ExchangeRateRules.parseRate("٨٣٫٢٥"), Decimal(string: "83.25"))
        XCTAssertEqual(ExchangeRateRules.parseRate(ExchangeRateRules.typed("٨٣٫٢٥", locale: saudi)), Decimal(string: "83.25"))
        XCTAssertNil(ExchangeRateRules.parseRate("83,25"))
        XCTAssertEqual(NumberText.wholeNumber(" ٣٠ "), 30)
        XCTAssertNil(NumberText.wholeNumber("3٠"))
        XCTAssertNil(NumberText.wholeNumber("٣٫٠"))
        XCTAssertEqual(PaymentMethod.sanitizedLastFour("١٢٣٤"), "1234")
        XCTAssertNil(PaymentMethod.sanitizedLastFour("١٢٣٤٥"))
    }

    func testDocumentsAndMessages() {
        let receipt = ReceiptParserService().parse(text: "SYNTHETIC CAFE\nTotal १२.५०", defaultCurrency: "INR")
        XCTAssertEqual(receipt.total?.value, 1_250)
        XCTAssertEqual(MoneyText.tokens(in: NumberText.line("CAFE ١٬٢٣٤٫٥٦")).map(\.value), [123_456])
        XCTAssertEqual(ScreenshotMoneyScanner.tokens(in: "$१२.५०").first?.number.minorUnits(currencyCode: "USD").values, [1_250])
    }

    // MARK: Dates written as one number

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func day(_ text: String, _ order: CSVDateOrder = .yearMonthDay) -> String? {
        CSVDateParser.parse(text, order: order, calendar: calendar).map {
            let c = calendar.dateComponents([.year, .month, .day, .hour], from: $0)
            return "\(c.year!)-\(c.month!)-\(c.day!)@\(c.hour!)"
        }
    }

    func testCompactDates() {
        for text in ["20240131", " 20240131 ", "20240131 093000", "20240131 09:30", "20240131 09:30:15", "20240131T093000", "20240131T093000Z", "٢٠٢٤٠١٣١", "2024-01-31"] {
            XCTAssertEqual(day(text), "2024-1-31@12", text)
        }
        XCTAssertEqual(day("20240229"), "2024-2-29@12", "a leap year")
        XCTAssertEqual(day("20000229"), "2000-2-29@12")
        for text in ["20230229", "21000229", "20241301", "20240001", "20240100", "20240431", "20240132", "2024013", "202401311", "00000000", "18991231", "01312024", "31012024",
                     "20240131 Coffee", "20240131 99", "20240131X12", "20240131 20240201", "2024O131"] {
            XCTAssertNil(day(text), text)
        }
        // Eight digits are never read with the day or the month first.
        XCTAssertNil(day("20240131", .monthDayYear))
        XCTAssertNil(day("01022024", .monthDayYear))
        XCTAssertNil(day("01022024", .dayMonthYear))
        XCTAssertEqual(CSVDateParser.candidateOrders(samples: ["20240131", "20240201"], calendar: calendar, locale: us), [.yearMonthDay])
        XCTAssertEqual(CSVDateParser.candidateOrders(samples: ["01022024"], calendar: calendar, locale: us), [])
    }

    func testAFileWithCompactDatesIsRead() throws {
        for header in ["Booking date,Description,Amount\n", ""] {
            let table = try CSVParser.parse(header + "20240131,SYNTHETIC CAFE,-4.50\n2024-02-01,ACME PAYROLL,2000.00\n20240230,BROKEN DAY,-1.00\n20240229,BOOKS,-10.05\n")
            let s = CSVImportSource(table: table, hasHeaderRow: CSVImportSource.looksLikeHeader(table.rows[0], calendar: calendar))
            XCTAssertEqual(s.hasHeaderRow, !header.isEmpty)
            let m = s.suggestedMapping(calendar: calendar, locale: us)
            XCTAssertEqual(m.date, 0)
            XCTAssertEqual(m.dateOrder, .yearMonthDay)
            XCTAssertEqual(m.amount, 2)
            let plan = CSVTransactionImporter.plan(source: s, mapping: m, options: CSVImportOptions(currencyCode: "USD", paymentMethodId: nil), categories: [], existing: [],
                                                   suggester: HeuristicCategorySuggestionService(), calendar: calendar)
            XCTAssertEqual(plan.recordsToImport(includeDuplicates: true).map(\.amountMinorUnits).sorted(), [450, 1_005, 200_000])
            XCTAssertEqual(plan.invalidCount, 1, "The day that doesn't exist is shown as a problem and never moved to another day.")
        }
    }
}
