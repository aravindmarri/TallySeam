import Foundation
import Testing
import UIKit
@testable import TallySeam

/// Stands in for the on-device model so every check runs on CI, where Apple Intelligence isn't available.
struct FixedModelReader: ReceiptModelReading {
    var fields: ModelReceiptFields?
    func read(lines: [String], currencyCode: String) async -> ModelReceiptFields? { fields }
}

@Suite struct ModelReceiptCheckerTests {
    /// A restaurant receipt where the rule-based parser has to guess: no "TOTAL" label, a tip line, and
    /// the amounts on their own lines.
    let lines = ["TRATTORIA NONNA", "Table 12  Server: Ana", "2026-11-28 19:42",
                 "Margherita", "14.00", "Lasagna", "17.50", "Tiramisu", "8.00",
                 "Food & Bev", "39.50", "Sales Tax 8.25%", "3.26", "Gratuity", "7.00",
                 "Please Pay", "49.76", "VISA ****4421", "49.76"]

    var good: ModelReceiptFields {
        ModelReceiptFields(merchant: "Trattoria Nonna", date: "2026-11-28",
                           items: [.init(name: "Margherita", amount: "14.00"), .init(name: "Lasagna", amount: "17.50"),
                                   .init(name: "Tiramisu", amount: "8.00")],
                           subtotal: "39.50", tax: "3.26", tip: "7.00", discount: "", total: "49.76")
    }

    let reference = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 2))!

    @Test func acceptsAnAnswerThatAddsUp() {
        let c = ModelReceiptChecker.check(good, lines: lines, currencyCode: "USD", referenceDate: reference)
        #expect(c.totalMinorUnits == 4976)
        #expect(c.totalReconciles)
        #expect(c.items.map(\.minorUnits) == [1400, 1750, 800])
        #expect(c.tipMinorUnits == 700)
        #expect(c.merchant == "Trattoria Nonna")
        #expect(c.date != nil)
    }

    @Test func rejectsATotalThatIsNotPrintedOnTheReceipt() {
        var f = good
        f.total = "49.67"   // digits swapped
        let c = ModelReceiptChecker.check(f, lines: lines, currencyCode: "USD", referenceDate: reference)
        #expect(c.isRejected)
        #expect(c.notes.contains { $0.contains("isn't printed") })
    }

    @Test func rejectsATotalThatDoesNotAddUp() {
        var f = good
        f.tip = ""          // model missed the tip, so 39.50 + 3.26 ≠ 49.76
        let c = ModelReceiptChecker.check(f, lines: lines, currencyCode: "USD", referenceDate: reference)
        #expect(c.isRejected)
        #expect(!c.totalReconciles)
    }

    @Test func dropsLineItemsThatDoNotAddUp() {
        var f = good
        f.items.removeLast()
        let c = ModelReceiptChecker.check(f, lines: lines, currencyCode: "USD", referenceDate: reference)
        #expect(c.totalMinorUnits == 4976, "the total still reconciles from subtotal, tax and tip")
        #expect(c.items.isEmpty)
    }

    @Test func ignoresInventedOrImpossibleDates() {
        for bad in ["2027-01-15", "2026-02-30", "1999-01-01", "28/11/2026"] {
            var f = good
            f.date = bad
            #expect(ModelReceiptChecker.check(f, lines: lines, currencyCode: "USD", referenceDate: reference).date == nil, "\(bad)")
        }
    }

    @Test func mergeKeepsRuleValuesWhenTheModelIsRejected() {
        let rules = ReceiptParserService().parse(lines: lines, defaultCurrency: "USD")
        var f = good
        f.total = "99.99"
        let checked = ModelReceiptChecker.check(f, lines: lines, currencyCode: "USD", referenceDate: reference)
        let merged = ModelReceiptChecker.merge(rules: rules, model: checked, lines: lines)
        #expect(merged.total == rules.total)
    }

    @Test func mergeUsesTheCheckedTotalWithHighConfidence() {
        let rules = ReceiptParserService().parse(lines: lines, defaultCurrency: "USD")
        let checked = ModelReceiptChecker.check(good, lines: lines, currencyCode: "USD", referenceDate: reference)
        let merged = ModelReceiptChecker.merge(rules: rules, model: checked, lines: lines)
        #expect(merged.total == ParsedValue(value: 4976, confidence: .high))
        #expect(merged.taxMinorUnits == 326)
    }

    @Test @MainActor func scannerUsesTheModelOnlyThroughTheChecks() async throws {
        let png = try #require(SyntheticReceipt.render([("X", "1.00")]).pngData())
        let vm = ReceiptScannerViewModel()
        await vm.process(imageData: png, currencyCode: "USD", recognizer: FixedTextRecognizer(lines: lines),
                         suggester: HeuristicCategorySuggestionService(), categories: [], history: [],
                         modelReader: FixedModelReader(fields: good))
        let review = try #require(vm.review)
        #expect(review.parsed?.total?.value == 4976)
        #expect(review.modelCheck?.items.count == 3)
        #expect(review.draft.merchant.lowercased() == "trattoria nonna")

        await vm.process(imageData: png, currencyCode: "USD", recognizer: FixedTextRecognizer(lines: lines),
                         suggester: HeuristicCategorySuggestionService(), categories: [], history: [],
                         modelReader: FixedModelReader(fields: nil))
        #expect(vm.review?.modelCheck == nil, "no model answer leaves the rule-based result alone")
    }

    @Test func noReaderUnlessTheUserTurnsItOn() throws {
        let suite = "ReceiptReader-\(UUID().uuidString)"
        let d = try #require(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        #expect(ReceiptModelReaderFactory.make(defaults: d) == nil)
    }
}
