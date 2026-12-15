import Foundation
import XCTest
@testable import TallySeam

/// Momentum Phase 2: Quick Capture amount entry, suggestions, drafts and duplicate hints.
/// Pure and deterministic. Synthetic data only.
final class QuickCaptureTests: XCTestCase {
    private let groceries = UUID(), restaurants = UUID(), fuel = UUID(), salary = UUID(), gym = UUID(), deletedCategory = UUID()
    private let card = UUID(), bank = UUID(), oldCard = UUID()

    private func calendar(_ zone: String = "America/Denver") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12, minute: Int = 0, cal: Calendar? = nil) -> Date {
        (cal ?? calendar()).date(from: DateComponents(year: y, month: m, day: d, hour: hour, minute: minute))!
    }

    private var now: Date { date(2026, 3, 15) }

    private var categories: [CategoryOption] {
        [CategoryOption(id: groceries, name: "Groceries", kind: .expense), CategoryOption(id: restaurants, name: "Restaurants", kind: .expense),
         CategoryOption(id: fuel, name: "Fuel", kind: .expense), CategoryOption(id: gym, name: "Gym", kind: .expense),
         CategoryOption(id: salary, name: "Salary", kind: .income)]
    }

    private var methods: [QuickCaptureMethod] {
        [QuickCaptureMethod(id: card, name: "Synthetic Card", type: .creditCard, isActive: true),
         QuickCaptureMethod(id: bank, name: "Synthetic Bank", type: .debitCard, isActive: true),
         QuickCaptureMethod(id: oldCard, name: "Old Card", type: .creditCard, isActive: false)]
    }

    private func tx(_ amount: Int64, _ when: Date, merchant: String? = "Synthetic Grocer", type: TransactionType = .expense, category: UUID? = nil,
                    method: UUID? = nil, currency: String = "USD", source: TransactionSource = .manual, receipt: UUID? = nil) -> TransactionRecord {
        TransactionRecord(transactionDate: when, createdAt: when, updatedAt: when, amountMinorUnits: amount, currencyCode: currency, merchant: merchant,
                          title: merchant ?? "Synthetic", transactionType: type, categoryId: category, paymentMethodId: method,
                          receiptId: receipt, source: source)
    }

    private func suggestions(_ records: [TransactionRecord], cal: Calendar? = nil) -> QuickCaptureSuggestions {
        QuickCaptureSuggestions(records: records, categories: categories, methods: methods, now: now, calendar: cal ?? calendar())
    }

    private func typed(_ keys: String, _ code: String) -> AmountEntry {
        var e = AmountEntry(currencyCode: code)
        for ch in keys { _ = ch == "." ? e.press(.decimalPoint) : e.press(.digit(ch.wholeNumberValue!)) }
        return e
    }

    // MARK: - Amount entry

    func testTypingAnAmountInUSD() {
        var e = typed("12.5", "USD")
        XCTAssertEqual(e.text, "12.5")
        XCTAssertEqual(e.minorUnits, 1_250)
        XCTAssertTrue(e.press(.digit(0)))
        XCTAssertFalse(e.press(.digit(9)), "A third decimal is refused for USD.")
        XCTAssertEqual(e.minorUnits, 1_250)
        XCTAssertFalse(e.press(.decimalPoint), "Only one decimal point.")
    }

    func testCurrencyPrecisions() {
        XCTAssertFalse(AmountEntry(currencyCode: "JPY").allowsDecimalPoint)
        var jpy = typed("1500", "JPY")
        XCTAssertFalse(jpy.press(.decimalPoint))
        XCTAssertEqual(jpy.minorUnits, 1_500)
        XCTAssertEqual(typed("1.234", "KWD").minorUnits, 1_234, "KWD has three decimals.")
        XCTAssertEqual(typed("1.2345", "KWD").text, "1.234")
        XCTAssertEqual(typed("1234.56", "INR").minorUnits, 123_456)
        XCTAssertEqual(typed("1234.56", "EUR").minorUnits, 123_456)
    }

    func testOversizedAmountsAreRefusedAsTyped() {
        var e = typed("100000000000", "USD")
        XCTAssertEqual(e.minorUnits, CurrencyMath.maximumMinorUnits, "Exactly the limit is allowed.")
        XCTAssertFalse(e.press(.digit(0)))
        XCTAssertFalse(typed("100000000000.01", "USD").minorUnits.map { $0 > CurrencyMath.maximumMinorUnits } ?? true)
        XCTAssertEqual(typed("100000000000.01", "USD").minorUnits, CurrencyMath.maximumMinorUnits)
    }

    func testZeroLeadingZerosAndBackspace() {
        XCTAssertEqual(typed("005", "USD").text, "5")
        XCTAssertEqual(typed(".5", "USD").text, "0.5")
        XCTAssertEqual(typed("0", "USD").minorUnits, 0)
        var e = typed("12.5", "USD")
        XCTAssertTrue(e.press(.backspace)); XCTAssertEqual(e.text, "12.")
        XCTAssertTrue(e.press(.backspace)); XCTAssertEqual(e.text, "12")
        XCTAssertTrue(e.press(.backspace)); XCTAssertEqual(e.text, "1")
        XCTAssertTrue(e.press(.clear)); XCTAssertTrue(e.isEmpty)
        XCTAssertFalse(e.press(.backspace))
        XCTAssertNil(e.minorUnits)
        XCTAssertFalse(e.press(.digit(10)))
    }

    func testStartingFromStoredAmounts() {
        XCTAssertEqual(AmountEntry(minorUnits: 1_250, currencyCode: "USD").text, "12.50")
        XCTAssertEqual(AmountEntry(minorUnits: 1_500, currencyCode: "JPY").text, "1500")
        XCTAssertEqual(AmountEntry(minorUnits: 1_234, currencyCode: "KWD").text, "1.234")
        XCTAssertTrue(AmountEntry(minorUnits: 0, currencyCode: "USD").isEmpty)
        XCTAssertTrue(AmountEntry(minorUnits: CurrencyMath.maximumMinorUnits + 1, currencyCode: "USD").isEmpty)
        XCTAssertNil(AmountEntry(text: "1.2.3", currencyCode: "USD"))
        XCTAssertNil(AmountEntry(text: "4.50", currencyCode: "JPY"))
    }

    func testChangingCurrencyNeverConverts() {
        XCTAssertTrue(typed("4.50", "USD").changingCurrency(to: "JPY").isEmpty, "Decimals that don't fit clear the amount.")
        XCTAssertEqual(typed("450", "USD").changingCurrency(to: "JPY").minorUnits, 450)
        XCTAssertEqual(typed("4.5", "USD").changingCurrency(to: "EUR").minorUnits, 450)
    }

    func testDisplayAndVoiceOver() {
        let us = Locale(identifier: "en_US")
        XCTAssertEqual(AmountEntry(currencyCode: "USD").display(locale: us), "$0")
        XCTAssertEqual(typed("12.", "USD").display(locale: us), "$12.")
        XCTAssertEqual(typed("12.5", "USD").display(locale: us), "$12.5")
        XCTAssertEqual(typed("1234", "USD").display(locale: us), "$1,234")
        XCTAssertEqual(AmountEntry(currencyCode: "USD").accessibilityValue(locale: us), "No amount")
        XCTAssertEqual(typed("12.5", "USD").accessibilityValue(locale: us), "$12.50")
    }

    // MARK: - Suggestions

    func testFrequentCategoriesFavourRecentUseAndSkipDeletedOrWrongKind() {
        let old = date(2025, 8, 1)
        var records = (0..<10).map { tx(1_000, old.addingTimeInterval(Double($0) * 3_600), merchant: "Fuel Stop", category: fuel) }
        records += (0..<5).map { tx(2_000, date(2026, 3, $0 + 1), category: groceries) }
        records += (0..<3).map { tx(900, date(2026, 3, $0 + 1), merchant: "Corner Cafe", category: restaurants) }
        records += (0..<9).map { tx(500, date(2026, 3, $0 + 1), category: deletedCategory) }
        records.append(tx(400, date(2026, 3, 2), category: salary))
        let s = suggestions(records)
        XCTAssertEqual(s.frequentCategories(for: .expense), [groceries, restaurants, fuel])
        XCTAssertEqual(s.frequentCategories(for: .income), [], "An income category on an expense isn't income history.")
        XCTAssertEqual(s.frequentCategories(for: .transfer), [])
    }

    func testRecentPaymentMethodsNeverIncludeInactiveOnes() {
        let s = suggestions([tx(100, date(2026, 3, 1), method: bank), tx(100, date(2026, 3, 5), method: card),
                             tx(100, date(2026, 3, 10), method: oldCard)])
        XCTAssertEqual(s.recentPaymentMethods(for: .expense), [card, bank])
        XCTAssertEqual(s.defaultPaymentMethod(for: .expense), card)
        XCTAssertNil(s.defaultPaymentMethod(for: .income), "No history for income: nothing is preselected.")
        XCTAssertNil(suggestions([]).defaultPaymentMethod(for: .expense))
    }

    func testMerchantSuggestions() {
        let s = suggestions([tx(450, date(2026, 3, 1), merchant: "Corner Cafe", category: groceries, method: bank),
                             tx(450, date(2026, 3, 2), merchant: "Corner Cafe", category: groceries, method: bank),
                             tx(450, date(2026, 3, 3), merchant: "CORNER CAFE", category: restaurants, method: card),
                             tx(800, date(2026, 3, 4), merchant: "Synthetic Grocer", category: deletedCategory, method: oldCard)])
        // The user's own latest choice wins over the built-in "cafe" keyword.
        XCTAssertEqual(s.category(forMerchant: "corner cafe", type: .expense), CategorySuggestion(categoryId: restaurants, source: .history))
        XCTAssertEqual(s.category(forMerchant: "Shell 1234", type: .expense)?.categoryId, fuel, "Falls back to the merchant directory.")
        XCTAssertNil(s.category(forMerchant: "Synthetic Grocer", type: .expense), "A deleted category is never suggested.")
        XCTAssertNil(s.category(forMerchant: "Corner Cafe", type: .transfer))
        XCTAssertEqual(s.paymentMethod(forMerchant: "Corner Cafe"), bank, "Most used with this merchant.")
        XCTAssertNil(s.paymentMethod(forMerchant: "Synthetic Grocer"), "An inactive method is never offered.")
        XCTAssertEqual(s.merchants(matching: "cor"), ["CORNER CAFE"])
        XCTAssertEqual(s.merchants(matching: ""), [])
    }

    func testFavoritesAreDerivedNeverStoredAndNeverCarryAnAmount() {
        var records = [date(2025, 12, 1), date(2026, 1, 1), date(2026, 2, 1), date(2026, 3, 1)].map {
            tx(4_999, $0, merchant: "Synthetic Gym", category: gym, method: card)
        }
        records += [date(2026, 3, 2), date(2026, 3, 5), date(2026, 3, 9)].map { tx(450, $0, merchant: "Corner Cafe", category: restaurants, method: oldCard) }
        records += [date(2026, 3, 3), date(2026, 3, 4)].map { tx(800, $0, merchant: "Rare Shop", category: groceries, method: card) }
        let s = suggestions(records)
        XCTAssertEqual(s.favorites.map(\.title), ["Synthetic Gym", "Corner Cafe"])
        let gymFavorite = s.favorites[0]
        XCTAssertTrue(gymFavorite.looksMonthly)
        XCTAssertEqual(gymFavorite.lastAmountMinorUnits, 4_999)
        XCTAssertNil(s.favorites[1].paymentMethodId, "The inactive card is dropped, not replaced.")
        let d = QuickCaptureDrafts.from(gymFavorite, now: now)
        XCTAssertEqual(d.amountText, "", "The user always enters or confirms the amount.")
        XCTAssertEqual(d.merchant, "Synthetic Gym")
        XCTAssertEqual(d.categoryId, gym)
        XCTAssertEqual(d.paymentMethodId, card)
        XCTAssertNil(d.recurringBillId, "A favorite never creates a recurring bill.")
    }

    func testLooksMonthly() {
        let cal = calendar()
        XCTAssertTrue(QuickCaptureSuggestions.looksMonthly([date(2026, 1, 1), date(2026, 2, 1), date(2026, 3, 3)], calendar: cal))
        XCTAssertFalse(QuickCaptureSuggestions.looksMonthly([date(2026, 1, 1), date(2026, 2, 1)], calendar: cal))
        XCTAssertFalse(QuickCaptureSuggestions.looksMonthly([date(2026, 1, 1), date(2026, 1, 8), date(2026, 2, 1)], calendar: cal))
    }

    func testRecentIsNewestFirstAndCapped() {
        let records = (1...8).map { tx(Int64($0), date(2026, 3, $0)) }
        XCTAssertEqual(suggestions(records.shuffled()).recent.map(\.amountMinorUnits), [8, 7, 6, 5, 4])
    }

    // MARK: - Duplicate hints

    func testDuplicatesNeedSameAccountCurrencyDayAndName() {
        let existing = tx(450, date(2026, 3, 15, hour: 8), merchant: "Corner Cafe", method: card)
        let s = suggestions([existing])
        func dupes(_ merchant: String?, method: UUID?, currency: String = "USD", type: TransactionType = .expense, day: Int = 15) -> [UUID] {
            s.possibleDuplicates(type: type, amountMinorUnits: 450, currencyCode: currency, date: date(2026, 3, day, hour: 18),
                                 merchant: merchant, paymentMethodId: method).map(\.id)
        }
        XCTAssertEqual(dupes("CORNER CAFE", method: card), [existing.id])
        XCTAssertEqual(dupes("Corner Cafe", method: bank), [], "The same purchase on another account is a different purchase.")
        XCTAssertEqual(dupes("Corner Cafe", method: nil), [existing.id], "Without an account it may be the same one.")
        XCTAssertEqual(dupes(nil, method: card), [existing.id], "No name typed: same amount and day is enough for a hint.")
        XCTAssertEqual(dupes("Hardware Store", method: card), [])
        XCTAssertEqual(dupes("Corner Cafe", method: card, currency: "EUR"), [])
        XCTAssertEqual(dupes("Corner Cafe", method: card, day: 14), [])
        XCTAssertEqual(dupes("Corner Cafe", method: card, type: .income), [])
    }

    func testDuplicatesIncludeStatementAndReceiptTransactions() {
        let fromStatement = tx(2_000, date(2026, 3, 15), merchant: "Synthetic Grocer", method: card, source: .statementImport)
        let fromReceipt = tx(3_000, date(2026, 3, 15), merchant: "Synthetic Pharmacy", method: card, source: .receiptOCR, receipt: UUID())
        let s = suggestions([fromStatement, fromReceipt])
        XCTAssertEqual(s.possibleDuplicates(type: .expense, amountMinorUnits: 2_000, currencyCode: "USD", date: now, merchant: "synthetic grocer",
                                            paymentMethodId: card).map(\.source), [.statementImport])
        let viaReceipt = s.possibleDuplicates(type: .expense, amountMinorUnits: 3_000, currencyCode: "USD", date: now, merchant: "Synthetic Pharmacy",
                                              paymentMethodId: nil)
        XCTAssertNotNil(viaReceipt.first?.receiptId)
        XCTAssertTrue(QuickCaptureView.duplicateText(viaReceipt).contains("(with a receipt)"))
        XCTAssertTrue(QuickCaptureView.duplicateText(viaReceipt).contains("You can still save"))
    }

    func testJustSavedAndUndoneEntriesUpdateTheHints() {
        var s = suggestions([])
        let saved = tx(450, now, merchant: "Corner Cafe", method: card)
        s.recordSaved(saved)
        XCTAssertEqual(s.possibleDuplicates(type: .expense, amountMinorUnits: 450, currencyCode: "USD", date: now, merchant: "Corner Cafe",
                                            paymentMethodId: card).map(\.id), [saved.id], "An accidental second entry is noticed.")
        XCTAssertEqual(s.recent.first?.id, saved.id)
        s.recordRemoved(saved)
        XCTAssertEqual(s.possibleDuplicates(type: .expense, amountMinorUnits: 450, currencyCode: "USD", date: now, merchant: "Corner Cafe",
                                            paymentMethodId: card), [])
        s.include([saved, saved])
        XCTAssertEqual(s.possibleDuplicates(type: .expense, amountMinorUnits: 450, currencyCode: "USD", date: now, merchant: nil, paymentMethodId: nil).count, 1)
    }

    func testDuplicateDaysFollowTheCalendarTimeZone() {
        let denver = calendar("America/Denver"), kolkata = calendar("Asia/Kolkata")
        let lateEvening = date(2026, 3, 14, hour: 23, minute: 30, cal: denver)
        let justAfterMidnight = date(2026, 3, 15, hour: 0, minute: 10, cal: denver)
        let existing = tx(450, lateEvening, merchant: "Corner Cafe", method: card)
        let inDenver = suggestions([existing], cal: denver)
        XCTAssertEqual(inDenver.possibleDuplicates(type: .expense, amountMinorUnits: 450, currencyCode: "USD", date: justAfterMidnight,
                                                   merchant: "Corner Cafe", paymentMethodId: card), [])
        let inKolkata = suggestions([existing], cal: kolkata)
        XCTAssertEqual(inKolkata.possibleDuplicates(type: .expense, amountMinorUnits: 450, currencyCode: "USD", date: justAfterMidnight,
                                                    merchant: "Corner Cafe", paymentMethodId: card).count, 1, "Both are March 15 in Kolkata.")
    }

    // MARK: - Drafts

    func testRepeatingCopiesOnlyEverydayDetails() throws {
        var original = tx(4_250, date(2026, 1, 30), merchant: "Synthetic Grocer", category: groceries, method: oldCard, source: .statementImport,
                          receipt: UUID())
        original.notes = "Synthetic note"
        original.recurringBillId = UUID()
        original.transferGroupId = UUID()
        original.countedMonth = CountedMonth.key(year: 2026, month: 2)
        let kinds = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.kind) })
        let d = QuickCaptureDrafts.repeating(original, now: now, categoryKinds: kinds, activeMethodIds: [card, bank])
        XCTAssertNil(d.editingId)
        XCTAssertEqual(d.date, now)
        XCTAssertEqual(d.amountText, "42.50")
        XCTAssertEqual(d.merchant, "Synthetic Grocer")
        XCTAssertEqual(d.categoryId, groceries)
        XCTAssertNil(d.paymentMethodId, "An inactive account is cleared, never swapped for another.")
        XCTAssertNil(d.receiptId)
        XCTAssertNil(d.recurringBillId)
        XCTAssertNil(d.transferGroupId)
        XCTAssertEqual(d.source, .manual)
        XCTAssertEqual(d.countedMonthOffset, 0)
        XCTAssertEqual(d.notes, "")
        let saved = try d.makeRecord(categoryKinds: kinds, now: now, calendar: calendar())
        XCTAssertNotEqual(saved.id, original.id, "A repeat is a new transaction.")
        XCTAssertNil(saved.countedMonth)
        XCTAssertNil(saved.receiptId)
        XCTAssertEqual(saved.transactionDate, now)
    }

    func testRepeatingDropsADeletedCategory() {
        let original = tx(100, date(2026, 3, 1), category: deletedCategory, method: card)
        let kinds = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.kind) })
        XCTAssertNil(QuickCaptureDrafts.repeating(original, now: now, categoryKinds: kinds, activeMethodIds: [card]).categoryId)
    }

    func testNextEntryKeepsContextAndClearsTheRest() {
        var saved = QuickCaptureDrafts.new(currencyCode: "INR", now: date(2026, 3, 10))
        saved.amountText = "250"; saved.merchant = "Synthetic Grocer"; saved.categoryId = groceries; saved.paymentMethodId = card
        saved.notes = "x"; saved.isRefund = true; saved.countedMonthOffset = 1
        let next = QuickCaptureDrafts.next(after: saved)
        XCTAssertEqual(next.currencyCode, "INR")
        XCTAssertEqual(next.paymentMethodId, card)
        XCTAssertEqual(next.date, date(2026, 3, 10))
        XCTAssertEqual(next.type, .expense)
        XCTAssertEqual(next.amountText, "")
        XCTAssertEqual(next.merchant, "")
        XCTAssertNil(next.categoryId)
        XCTAssertEqual(next.notes, "")
        XCTAssertFalse(next.isRefund)
        XCTAssertEqual(next.countedMonthOffset, 0)
    }

    func testTitleComesFromTheChosenCategoryNeverAMadeUpMerchant() throws {
        let kinds = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.kind) })
        var d = QuickCaptureDrafts.new(currencyCode: "USD", now: now)
        d.amountText = "4.50"
        // Quick Add 3.0: with no category either, the type names it. A blank optional field never stops a save.
        let generic = try QuickCaptureDrafts.withTitle(d, categoryName: nil).makeRecord(categoryKinds: kinds)
        XCTAssertEqual(generic.title, "Expense")
        XCTAssertNil(generic.merchant)
        d.categoryId = groceries
        let r = try QuickCaptureDrafts.withTitle(d, categoryName: "Groceries").makeRecord(categoryKinds: kinds)
        XCTAssertEqual(r.title, "Groceries")
        XCTAssertNil(r.merchant)
        d.merchant = "Corner Cafe"
        XCTAssertEqual(QuickCaptureDrafts.withTitle(d, categoryName: "Groceries").title, "")
    }
}
