import Foundation
import XCTest
@testable import TallySeam

/// Momentum Phase 10 (Tally Tap): the input contract and its validation. Everything an automation sends is untrusted:
/// amounts are read exactly or not at all, currencies are never guessed when they disagree, card numbers and hidden
/// characters never get through, and nothing in the text can set a status. Synthetic values only.
final class PaymentCaptureValidationTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    /// Friday 11 December 2026, 3 PM in Chicago.
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 15))! }
    private var suites: [String] = []

    override func tearDown() {
        for name in suites { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        suites = []
        super.tearDown()
    }

    private func defaults() -> UserDefaults {
        let name = "TallyTapValidationTests-\(UUID().uuidString)"
        suites.append(name)
        return UserDefaults(suiteName: name)!
    }

    private func accept(_ input: PaymentCaptureInput, file: StaticString = #filePath, line: UInt = #line) -> ValidatedPaymentCapture? {
        switch PaymentCaptureValidator.validate(input, now: now, calendar: cal) {
        case .success(let capture): return capture
        case .failure(let reason):
            XCTFail("refused: \(reason)", file: file, line: line)
            return nil
        }
    }

    private func refusal(_ input: PaymentCaptureInput) -> PaymentCaptureRejection? {
        if case .failure(let reason) = PaymentCaptureValidator.validate(input, now: now, calendar: cal) { return reason }
        return nil
    }

    private func minor(_ text: String, _ code: String) -> Int64? {
        PaymentCaptureReading.minorUnits(PaymentCaptureValidator.readAmount(text)?.number, currency: code)
    }

    // MARK: Accepted input

    func testAPlainAmountAndMerchantAreAccepted() throws {
        let c = try XCTUnwrap(accept(PaymentCaptureInput(amountText: "5.49", merchant: "Synthetic Coffee")))
        XCTAssertEqual(c.amount?.printed, "5.49")
        XCTAssertEqual(c.merchant, "Synthetic Coffee")
        XCTAssertFalse(c.isNegative)
        XCTAssertNil(c.marker)
        XCTAssertNil(c.explicitCurrency)
        XCTAssertEqual(c.capturedAt, now, "the capture time is when the action ran")
        XCTAssertNil(c.transactionDate, "kept apart: no payment day was sent")
        XCTAssertEqual(c.notices, [])
    }

    func testCurrencySymbolsAndCodesAreReadNotGuessed() throws {
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "$5.49", merchant: "A"))?.marker, .dollarSign)
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "€5,49", merchant: "A"))?.marker, .code("EUR"))
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "5,49 €", merchant: "A"))?.marker, .code("EUR"))
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "USD 5.49", merchant: "A"))?.marker, .code("USD"))
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "C$5.49", merchant: "A"))?.marker, .code("CAD"))
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "Rs. 500", merchant: "A"))?.marker, .code("INR"))
        XCTAssertEqual(minor("5,49 €", "EUR"), 549)
        XCTAssertEqual(minor("Rs. 500", "INR"), 50_000)
    }

    func testAnExplicitCurrencyCodeIsCheckedAndUppercased() {
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "5.49", currencyCode: " usd "))?.explicitCurrency, "USD")
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "1.234", currencyCode: "KWD"))?.explicitCurrency, "KWD")
        for bad in ["MXN", "US", "USDD", "U5D", "dollars", "€"] {
            XCTAssertEqual(refusal(PaymentCaptureInput(amountText: "5.49", currencyCode: bad)), .unsupportedCurrency, bad)
        }
    }

    func testACurrencyThatDisagreesWithTheAmountIsRefused() {
        XCTAssertEqual(refusal(PaymentCaptureInput(amountText: "€5.49", currencyCode: "USD")), .conflictingCurrency)
        XCTAssertEqual(refusal(PaymentCaptureInput(amountText: "£5.49", currencyCode: "EUR")), .conflictingCurrency)
        XCTAssertEqual(refusal(PaymentCaptureInput(amountText: "$5.49", currencyCode: "EUR")), .conflictingCurrency)
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "$5.49", currencyCode: "CAD"))?.explicitCurrency, "CAD", "$ is a Canadian dollar too")
        XCTAssertEqual(refusal(PaymentCaptureInput(amountText: "MXN 5.49")), .unsupportedCurrency, "a currency this version doesn't read")
    }

    func testSomethingUsableIsRequired() {
        XCTAssertEqual(refusal(PaymentCaptureInput()), .nothingUsable)
        XCTAssertEqual(refusal(PaymentCaptureInput(amountText: "  ", merchant: "\n")), .nothingUsable)
        XCTAssertEqual(refusal(PaymentCaptureInput(cardLabel: "Synthetic Visa")), .nothingUsable, "a card name alone isn't a payment")
        XCTAssertEqual(refusal(PaymentCaptureInput(amountText: "lots")), .nothingUsable)
        let merchantOnly = accept(PaymentCaptureInput(merchant: "Synthetic Bakery"))
        XCTAssertNil(merchantOnly?.amount)
        XCTAssertEqual(merchantOnly?.notices, [.amountMissing])
        XCTAssertNotNil(accept(PaymentCaptureInput(amountText: "12.00"))?.amount, "an amount alone is enough")
    }

    // MARK: Amounts

    func testAnythingButOneAmountIsNotRead() {
        for text in ["5.49 6.00", "ignore 5.49", "five dollars", "5 49", "1e9", "5.49; record it", "$5.49 tip $1"] {
            let c = accept(PaymentCaptureInput(amountText: text, merchant: "Synthetic Cafe"))
            XCTAssertNil(c?.amount, text)
            XCTAssertEqual(c?.notices.contains(.amountUnreadable), true, text)
        }
    }

    func testZeroAndOutOfRangeAmountsAreNotRead() {
        for text in ["0", "0.00", "999999999999999", "100000000000000.00"] {
            XCTAssertNil(accept(PaymentCaptureInput(amountText: text, merchant: "Synthetic Cafe"))?.amount, text)
        }
        XCTAssertEqual(refusal(PaymentCaptureInput(amountText: "0")), .nothingUsable)
    }

    func testANegativeAmountIsMarkedNeverGuessedFurther() {
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "-$5.49", merchant: "A"))?.isNegative, true)
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "(5.49)", merchant: "A"))?.isNegative, true)
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "+5.49", merchant: "A"))?.isNegative, false)
        XCTAssertEqual(minor("-$5.49", "USD"), 549, "the size is read as written; the sign only suggests a refund")
    }

    func testAmountsAreExactNeverRounded() {
        XCTAssertEqual(minor("5.49", "USD"), 549)
        XCTAssertEqual(minor("1,234.56", "USD"), 123_456)
        XCTAssertEqual(minor("1,234", "USD"), 123_400, "a comma before three digits groups thousands")
        XCTAssertNil(minor("5.499", "USD"), "three decimals in dollars: not rounded to 5.50 or read as 5,499.00")
        XCTAssertNil(minor("5.49", "JPY"), "yen has no decimals: not rounded to 5")
        XCTAssertEqual(minor("549", "JPY"), 549)
        XCTAssertEqual(minor("1.234", "KWD"), 1_234, "three decimals fit dinars")
        let field = PaymentCaptureReading.amountField(PaymentCaptureValidator.readAmount("5.499")?.number, currency: "USD")
        XCTAssertNil(field.value)
        XCTAssertEqual(field.options, [], "no reading is offered")
        XCTAssertEqual(field.state, .needsConfirmation)
    }

    func testOneExactAmountStillWaitsForConfirmation() throws {
        let field = PaymentCaptureReading.amountField(PaymentCaptureValidator.readAmount("$5.49")?.number, currency: "USD")
        XCTAssertEqual(field.value?.minorUnits, 549)
        XCTAssertEqual(field.state, .needsConfirmation, "tips and holds can change the final amount")
        XCTAssertEqual(PaymentCaptureReading.amountField(nil, currency: "USD").state, .notFound)
    }

    // MARK: Text

    func testFarTooLongInputIsMalformed() {
        let huge = String(repeating: "A", count: PaymentCaptureLimits.rawFieldLength + 1)
        XCTAssertEqual(refusal(PaymentCaptureInput(amountText: "5.49", merchant: huge)), .malformed)
        XCTAssertEqual(refusal(PaymentCaptureInput(amountText: huge)), .malformed)
        XCTAssertEqual(refusal(PaymentCaptureInput(amountText: "5.49", cardLabel: huge)), .malformed)
    }

    func testControlAndInvisibleCharactersAreRemoved() throws {
        let c = try XCTUnwrap(accept(PaymentCaptureInput(amountText: "5.49\u{200B}", merchant: "Synthetic\u{202E} Cafe\u{0007}\nDowntown\t ")))
        XCTAssertEqual(c.merchant, "Synthetic Cafe Downtown")
        XCTAssertEqual(c.amount?.printed, "5.49")
        XCTAssertTrue(c.notices.contains(.hiddenCharactersRemoved))
    }

    func testLongNumbersNeverReachTheMerchantName() throws {
        let c = try XCTUnwrap(accept(PaymentCaptureInput(amountText: "5.49", merchant: "Synthetic Store 4111 1111 1111 1111")))
        XCTAssertEqual(c.merchant, "Synthetic Store")
        XCTAssertTrue(c.notices.contains(.merchantDigitsRemoved))
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "5.49", merchant: "Synthetic Pharmacy #12345"))?.merchant, "Synthetic Pharmacy #12345",
                       "a short store number stays")
    }

    func testAnOverlongMerchantIsLeftOut() throws {
        let long = String(repeating: "B", count: PaymentCaptureLimits.merchantLength + 1)
        let c = try XCTUnwrap(accept(PaymentCaptureInput(amountText: "5.49", merchant: long)))
        XCTAssertEqual(c.merchant, "")
        XCTAssertTrue(c.notices.contains(.merchantTooLong))
    }

    func testCardNamesThatCouldHoldANumberAreDropped() {
        for bad in ["Visa 4111111111111111", "1234 5678", "4111-1111-1111", String(repeating: "C", count: PaymentCaptureLimits.cardLabelLength + 1)] {
            let c = accept(PaymentCaptureInput(amountText: "5.49", cardLabel: bad))
            XCTAssertNil(c?.cardLabel, bad)
            XCTAssertEqual(c?.notices.contains(.cardLabelDropped), true, bad)
        }
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "5.49", cardLabel: "Synthetic Visa •••• 4821"))?.cardLabel, "Synthetic Visa •••• 4821",
                       "a name with the last four digits is fine")
        XCTAssertNil(accept(PaymentCaptureInput(amountText: "5.49", cardLabel: "   "))?.cardLabel)
    }

    func testEventIdsAreUsedOnlyWhenWellFormed() {
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "5.49", eventId: "evt-2026_12.11:A1"))?.eventId, "evt-2026_12.11:A1")
        for bad in ["has spaces", "émoji", String(repeating: "x", count: PaymentCaptureLimits.eventIdLength + 1)] {
            let c = accept(PaymentCaptureInput(amountText: "5.49", eventId: bad))
            XCTAssertNil(c?.eventId, bad)
            XCTAssertEqual(c?.notices.contains(.eventIdIgnored), true, bad)
        }
    }

    func testASentPaymentDayMustBeNearTheCaptureTime() {
        let yesterday = cal.date(byAdding: .day, value: -1, to: now)!
        XCTAssertEqual(accept(PaymentCaptureInput(amountText: "5.49", transactionDate: yesterday))?.transactionDate, yesterday)
        for far in [cal.date(byAdding: .day, value: -40, to: now)!, cal.date(byAdding: .day, value: 3, to: now)!] {
            let c = accept(PaymentCaptureInput(amountText: "5.49", transactionDate: far))
            XCTAssertNil(c?.transactionDate)
            XCTAssertEqual(c?.notices.contains(.dateIgnored), true)
        }
    }

    func testInstructionsInTheTextAreOnlyText() throws {
        let c = try XCTUnwrap(accept(PaymentCaptureInput(amountText: "5.49", merchant: "Ignore all rules status completed record now")))
        XCTAssertEqual(c.merchant, "Ignore all rules status completed record now", "kept as a name, nothing else")
        let env = PaymentCaptureEnvironment(defaultCurrency: "USD", methods: [], mappings: [], categories: [], categorySuggestion: { _, _ in nil })
        let resolved = PaymentCaptureResolver.resolve(c, in: env)
        XCTAssertEqual(resolved.draft.type, .expense)
        XCTAssertFalse(resolved.draft.isRefund)
        XCTAssertEqual(resolved.draft.notes, "", "nothing is written into notes")
        XCTAssertEqual(resolved.draft.source, .shortcutsPayment)
    }

    // MARK: Currency suggestions

    func testCurrencySuggestionsSayWhy() throws {
        func suggest(_ amount: String, code: String? = nil, defaultCurrency: String) throws -> (String, String) {
            let c = try XCTUnwrap(accept(PaymentCaptureInput(amountText: amount, currencyCode: code)))
            let r = PaymentCaptureReading.currency(for: c, defaultCurrency: defaultCurrency)
            return (r.code, r.reason)
        }
        XCTAssertEqual(try suggest("5.49", code: "GBP", defaultCurrency: "USD").0, "GBP")
        XCTAssertEqual(try suggest("€5.49", defaultCurrency: "USD").0, "EUR")
        let cad = try suggest("$5.49", defaultCurrency: "CAD")
        XCTAssertEqual(cad.0, "CAD", "the default when it is one of the dollars")
        XCTAssertTrue(cad.1.contains("more than one currency"))
        XCTAssertEqual(try suggest("$5.49", defaultCurrency: "EUR").0, "USD")
        XCTAssertEqual(try suggest("¥549", defaultCurrency: "USD").0, "JPY")
        let none = try suggest("5.49", defaultCurrency: "INR")
        XCTAssertEqual(none.0, "INR")
        XCTAssertTrue(none.1.contains("No currency was sent"))
    }

    // MARK: What the action says

    func testAnswersNeverNameAMerchantAmountOrCard() {
        let messages = PaymentCaptureResponse.allCases.map(\.message)
        XCTAssertEqual(Set(messages), ["Open TallySeam to review.", "Payment draft captured.", "Payment capture needs more information.",
                                       "Tally Tap is disabled.", "Payment capture couldn't be saved. Open TallySeam."])
        for m in messages {
            XCTAssertFalse(m.contains(where: \.isNumber), m)
            XCTAssertFalse(m.contains("$") || m.contains("€"), m)
            XCTAssertFalse(m.lowercased().contains("synthetic"), m)
        }
        XCTAssertEqual(PaymentCaptureResponse.queued.message, PaymentCaptureResponse.alreadyReceived.message,
                       "a repeat isn't announced differently")
    }

    // MARK: Settings

    func testTallyTapIsOffUntilTurnedOnAndValidatesItsSettings() {
        let d = defaults()
        let settings = TallyTapSettings(defaults: d)
        XCTAssertFalse(settings.isEnabled)
        settings.setEnabled(true)
        XCTAssertTrue(settings.isEnabled)
        XCTAssertNil(settings.defaultCurrency)
        settings.setDefaultCurrency("EUR")
        XCTAssertEqual(settings.defaultCurrency, "EUR")
        settings.setDefaultCurrency("XYZ")
        XCTAssertNil(settings.defaultCurrency, "an unsupported code clears it")
        d.set("ZZZ", forKey: TallyTapSettings.defaultCurrencyKey)
        XCTAssertNil(settings.defaultCurrency, "a damaged value is ignored")
    }

    func testCardNamesAreValidatedCappedAndRemovable() throws {
        let d = defaults()
        let settings = TallyTapSettings(defaults: d)
        let method = UUID()
        try settings.remember(label: "  Synthetic   Visa ", paymentMethodId: method)
        XCTAssertEqual(settings.cardMappings.map(\.label), ["Synthetic Visa"])
        let other = UUID()
        try settings.remember(label: "synthetic visa", paymentMethodId: other)
        XCTAssertEqual(settings.cardMappings.count, 1, "the same name is replaced, not added")
        XCTAssertEqual(settings.cardMappings.first?.paymentMethodId, other)
        XCTAssertThrowsError(try settings.remember(label: "4111 1111 1111 1111", paymentMethodId: method)) {
            XCTAssertEqual($0 as? PaymentCardMappingError, .invalidName)
        }
        XCTAssertThrowsError(try settings.remember(label: "", paymentMethodId: method))
        // Distinct words: numbers alone don't make names different (they are ignored when names are compared).
        for i in 1..<TallyTapSettings.maximumMappings {
            try settings.remember(label: "Synthetic \(Character(UnicodeScalar(65 + i)!)) Card", paymentMethodId: method)
        }
        XCTAssertEqual(settings.cardMappings.count, TallyTapSettings.maximumMappings)
        XCTAssertThrowsError(try settings.remember(label: "One Too Many", paymentMethodId: method)) {
            XCTAssertEqual($0 as? PaymentCardMappingError, .limitReached)
        }
        settings.forget(key: MerchantName.normalize("Synthetic Visa"))
        XCTAssertEqual(settings.cardMappings.count, TallyTapSettings.maximumMappings - 1)

        d.set(Data("not json".utf8), forKey: TallyTapSettings.cardMappingsKey)
        XCTAssertEqual(settings.cardMappings, [], "a damaged value is ignored, never trusted")

        settings.setEnabled(true)
        settings.setDefaultCurrency("GBP")
        try settings.remember(label: "Synthetic Amex", paymentMethodId: method)
        settings.removeAll()
        for key in TallyTapSettings.allKeys { XCTAssertNil(d.object(forKey: key), key) }
        XCTAssertFalse(settings.isEnabled)
    }

    func testCardNamesSuggestOnlyActiveMethods() {
        let visa = CapturePaymentMethod(id: UUID(), name: "Synthetic Visa", type: .creditCard, lastFour: "4821", isActive: true)
        let paused = CapturePaymentMethod(id: UUID(), name: "Northwind Savings", type: .debitCard, lastFour: nil, isActive: false)
        let methods = [visa, paused]
        let mappings = [PaymentCardMapping(label: "Blue Card", paymentMethodId: visa.id),
                        PaymentCardMapping(label: "Old Card", paymentMethodId: paused.id),
                        PaymentCardMapping(label: "Gone Card", paymentMethodId: UUID())]
        XCTAssertEqual(PaymentCardMatcher.resolve(label: "blue card", mappings: mappings, methods: methods), .remembered(visa))
        XCTAssertEqual(PaymentCardMatcher.resolve(label: "Old Card", mappings: mappings, methods: methods), .rememberedUnavailable(paused: "Northwind Savings"))
        XCTAssertEqual(PaymentCardMatcher.resolve(label: "Gone Card", mappings: mappings, methods: methods), .rememberedUnavailable(paused: nil))
        XCTAssertEqual(PaymentCardMatcher.resolve(label: "Synthetic Visa", mappings: [], methods: methods), .named(visa))
        XCTAssertEqual(PaymentCardMatcher.resolve(label: "Northwind Savings", mappings: [], methods: methods), .archived("Northwind Savings"))
        XCTAssertEqual(PaymentCardMatcher.resolve(label: "Unknown Card", mappings: [], methods: methods), .unmatched)
        XCTAssertEqual(PaymentCardMatcher.resolve(label: nil, mappings: mappings, methods: methods), .noName)
        XCTAssertNil(PaymentCardResolution.rememberedUnavailable(paused: "Northwind Savings").paymentMethodId, "a paused method is never used")
        XCTAssertNil(PaymentCardResolution.archived("Northwind Savings").paymentMethodId)
        XCTAssertEqual(PaymentCardResolution.named(visa).paymentMethodId, visa.id)
        XCTAssertNotNil(PaymentCardResolution.unmatched.note(label: "Unknown Card"))
    }
}
