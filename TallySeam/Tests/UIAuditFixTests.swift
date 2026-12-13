import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Fixes from the 2.0 simulator UI audit: typed amounts, Quick Add's number pad input, duplicate category
/// names and generic account suggestions. Synthetic data only.
@MainActor
final class UIAuditFixTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let germany = Locale(identifier: "de_DE")

    // MARK: Typed amounts

    func testTypedAmountRefusesAThreeDigitDecimalSlip() {
        XCTAssertNil(CurrencyMath.parseTyped("12.345", currencyCode: "USD", locale: us), "Never read as 12,345.00.")
        XCTAssertNil(CurrencyMath.parseTyped("1.234", currencyCode: "USD", locale: us))
        XCTAssertNil(CurrencyMath.parseTyped("12,345", currencyCode: "EUR", locale: germany))
        // The same text is ordinary grouping where the separator isn't the decimal one.
        XCTAssertEqual(CurrencyMath.parseTyped("1.234", currencyCode: "EUR", locale: germany), 123_400)
        XCTAssertEqual(CurrencyMath.parseTyped("1,234", currencyCode: "USD", locale: us), 123_400)
        // Three-decimal currencies read it as decimals.
        XCTAssertEqual(CurrencyMath.parseTyped("1.234", currencyCode: "KWD", locale: us), 1_234)
        // Imported text keeps the lenient rule.
        XCTAssertEqual(CurrencyMath.parse("12.345", currencyCode: "USD"), 1_234_500)
    }

    func testTypedAmountRefusesLetters() {
        XCTAssertNil(CurrencyMath.parseTyped("1e5", currencyCode: "USD", locale: us), "Never read as 15.00.")
        XCTAssertNil(CurrencyMath.parseTyped("USD 12", currencyCode: "USD", locale: us))
        XCTAssertNil(CurrencyMath.parseTyped("12O", currencyCode: "USD", locale: us))
    }

    func testTypedAmountStillTakesOrdinaryInput() {
        XCTAssertEqual(CurrencyMath.parseTyped("12.50", currencyCode: "USD", locale: us), 1_250)
        XCTAssertEqual(CurrencyMath.parseTyped(" 12.50 ", currencyCode: "USD", locale: us), 1_250)
        XCTAssertEqual(CurrencyMath.parseTyped("$12.50", currencyCode: "USD", locale: us), 1_250)
        XCTAssertEqual(CurrencyMath.parseTyped("1,234.56", currencyCode: "USD", locale: us), 123_456)
        XCTAssertEqual(CurrencyMath.parseTyped("12,34", currencyCode: "USD", locale: us), 1_234)
        XCTAssertEqual(CurrencyMath.parseTyped("1234", currencyCode: "USD", locale: us), 123_400)
        XCTAssertEqual(CurrencyMath.parseTyped("0.125", currencyCode: "KWD", locale: us), 125)
        XCTAssertNil(CurrencyMath.parseTyped("-5", currencyCode: "USD", locale: us))
        XCTAssertNil(CurrencyMath.parseTyped("12.3.4", currencyCode: "USD", locale: us))
    }

    func testFullEditorRefusesTheSlipInAUSLocale() throws {
        try XCTSkipUnless(Locale.current.decimalSeparator == ".", "Runs where the decimal separator is a point.")
        var d = TransactionDraft(currencyCode: "USD")
        d.title = "Synthetic"
        for text in ["12.345", "1e5"] {
            d.amountText = text
            XCTAssertEqual(d.validationErrors(categoryKinds: [:]), [.invalidAmount], text)
        }
        d.amountText = "1,234.56"
        XCTAssertEqual(d.amountMinorUnits, 123_456)
    }

    // MARK: Quick Add with the system number pad

    func testTypedEntryFollowsTheKeypadRules() throws {
        let e = try XCTUnwrap(AmountEntry(typed: "12.5", currencyCode: "USD", decimalSeparator: "."))
        XCTAssertEqual(e.text, "12.5")
        XCTAssertEqual(e.minorUnits, 1_250)
        XCTAssertNil(AmountEntry(typed: "12.345", currencyCode: "USD", decimalSeparator: "."), "A third decimal is refused.")
        XCTAssertNil(AmountEntry(typed: "1e5", currencyCode: "USD", decimalSeparator: "."))
        XCTAssertNil(AmountEntry(typed: "1.2.3", currencyCode: "USD", decimalSeparator: "."))
        XCTAssertNil(AmountEntry(typed: "12.5", currencyCode: "JPY", decimalSeparator: "."), "No decimals in yen.")
        XCTAssertNil(AmountEntry(typed: "999999999999", currencyCode: "USD", decimalSeparator: "."), "Over the limit.")
        XCTAssertEqual(AmountEntry(typed: "12,5", currencyCode: "EUR", decimalSeparator: ",")?.text, "12.5")
        XCTAssertEqual(AmountEntry(typed: "", currencyCode: "USD", decimalSeparator: ".")?.isEmpty, true)
        XCTAssertEqual(AmountEntry(typed: "05", currencyCode: "USD", decimalSeparator: ".")?.text, "5")
        XCTAssertEqual(AmountEntry(typed: ".5", currencyCode: "USD", decimalSeparator: ".")?.text, "0.5")
    }

    func testInputTextRoundTrips() throws {
        let e = try XCTUnwrap(AmountEntry(typed: "1234,5", currencyCode: "EUR", decimalSeparator: ","))
        XCTAssertEqual(e.inputText(decimalSeparator: ","), "1234,5")
        XCTAssertEqual(AmountEntry(typed: e.inputText(decimalSeparator: ","), currencyCode: "EUR", decimalSeparator: ","), e)
        XCTAssertEqual(AmountEntry(currencyCode: "USD").inputText(decimalSeparator: "."), "")
        let point = try XCTUnwrap(AmountEntry(typed: "7.", currencyCode: "USD", decimalSeparator: "."))
        XCTAssertEqual(point.inputText(decimalSeparator: "."), "7.")
    }

    // MARK: Categories

    func testCategoryNamesAreUniquePerKind() throws {
        let persistence = try PersistenceService(inMemory: true)
        try persistence.seedDefaultsIfNeeded()
        let reference = ReferenceDataRepository(context: persistence.context)
        let existing = try XCTUnwrap(persistence.context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.kind == .expense })

        XCTAssertThrowsError(try reference.createCategory(name: " \(existing.name.uppercased()) ", symbol: "tag.fill",
                                                          colorIdentifier: "blue", kind: .expense)) {
            XCTAssertEqual($0 as? RepositoryError, .duplicateCategoryName(existing.name))
        }
        let hobbies = try reference.createCategory(name: "Hobbies", symbol: "tag.fill", colorIdentifier: "blue", kind: .expense)
        XCTAssertThrowsError(try reference.updateCategory(hobbies, name: existing.name, symbol: "tag.fill", colorIdentifier: "blue"))
        // Keeping its own name, with other changes, is fine.
        XCTAssertNoThrow(try reference.updateCategory(hobbies, name: "hobbies", symbol: "star.fill", colorIdentifier: "pink"))
        // The same name may be used once for income and once for expenses.
        XCTAssertNoThrow(try reference.createCategory(name: "Hobbies", symbol: "tag.fill", colorIdentifier: "blue", kind: .income))
    }

    // MARK: Account suggestions

    func testAccountSuggestionsNameNoBrands() {
        let brands = ["wells fargo", "chase", "bank of america", "citi", "capital one", "american express", "discover",
                      "apple card", "barclays", "pnc", "truist", "ally", "u.s. bank", "td bank"]
        for type in PaymentMethodType.allCases {
            for name in AccountPresets.suggestions(for: type) where type != .applePay {
                XCTAssertFalse(brands.contains { name.lowercased().contains($0) }, name)
            }
        }
    }
}
