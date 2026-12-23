import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Momentum Phase 2: Quick Capture saving through the real repository (in-memory store), failure
/// handling, undo, repeat, Tally Confidence and dashboard refresh, and timing with large synthetic
/// histories. Synthetic data only.
@MainActor
final class QuickCaptureIntegrationTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Denver")!
        return c
    }()
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 3, day: 15, hour: 12))! }

    private struct Store {
        var persistence: PersistenceService
        var repo: TransactionRepository
        var card: UUID, bank: UUID, oldCard: UUID
        var groceries: UUID, restaurants: UUID, salary: UUID
    }

    /// Keep the returned store for the whole test: a context traps once its container is released.
    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let card = PaymentMethod(name: "Synthetic Card", type: .creditCard)
        let bank = PaymentMethod(name: "Synthetic Bank", type: .debitCard)
        let old = PaymentMethod(name: "Old Card", type: .creditCard, isActive: false)
        [card, bank, old].forEach { p.context.insert($0) }
        try p.context.save()
        let cats = try p.context.fetch(FetchDescriptor<SpendingCategory>())
        func id(_ name: String) throws -> UUID { try XCTUnwrap(cats.first { $0.name == name }?.id) }
        return Store(persistence: p, repo: TransactionRepository(context: p.context), card: card.id, bank: bank.id, oldCard: old.id,
                     groceries: try id("Groceries"), restaurants: try id("Restaurants"), salary: try id("Salary"))
    }

    private func model(_ s: Store, route: QuickCaptureRoute = .new(.expense), saver: (any TransactionSaving)? = nil) throws -> QuickCaptureModel {
        let m = QuickCaptureModel(route: route, currencyCode: "USD", saver: saver ?? s.repo, calendar: cal, now: now)
        m.load(try QuickCaptureLoader.load(context: s.persistence.context), now: now)
        return m
    }

    private func type(_ m: QuickCaptureModel, _ keys: String) {
        for ch in keys { m.press(ch == "." ? .decimalPoint : .digit(ch.wholeNumberValue!)) }
    }

    private func all(_ s: Store) throws -> [TransactionRecord] { try s.repo.allRecords() }

    private func insert(_ s: Store, _ r: TransactionRecord) throws {
        s.persistence.context.insert(MoneyTransaction(record: r))
        try s.persistence.context.save()
    }

    // MARK: - Saving

    func testExpenseInFourSteps() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "4.50")                  // 1. amount
        m.selectCategory(s.groceries)    // 2. category
        m.selectMethod(s.card)           // 3. account
        m.save(now: now)                 // 4. save
        guard case .saved(let r) = m.phase else { return XCTFail("not saved: \(m.errorMessage ?? "")") }
        let stored = try all(s)
        XCTAssertEqual(stored, [r])
        XCTAssertEqual(r.amountMinorUnits, 450)
        XCTAssertEqual(r.transactionType, .expense)
        XCTAssertEqual(r.title, "Groceries", "The chosen category names it; no merchant is made up.")
        XCTAssertNil(r.merchant)
        XCTAssertEqual(r.categoryId, s.groceries)
        XCTAssertEqual(r.paymentMethodId, s.card)
        XCTAssertEqual(r.source, .manual)
        XCTAssertEqual(r.transactionDate, now)
        XCTAssertEqual(m.savedCount, 1)
    }

    func testIncome() throws {
        let s = try makeStore()
        let m = try model(s, route: .new(.income))
        type(m, "2500")
        m.selectCategory(s.salary)
        m.setMerchant("Synthetic Employer")
        m.save(now: now)
        let r = try XCTUnwrap(all(s).first)
        XCTAssertEqual(r.transactionType, .income)
        XCTAssertEqual(r.categoryId, s.salary, "The category the user picked stays, even with a merchant typed.")
        XCTAssertEqual(r.merchant, "Synthetic Employer")
    }

    func testCreditCardRepaymentIsATransferNotSpending() throws {
        let s = try makeStore()
        let m = try model(s)
        m.setMerchant("Card payment thank you")
        XCTAssertTrue(m.showsRepaymentWarning)
        m.convertToTransfer()
        XCTAssertEqual(m.draft.type, .transfer)
        m.selectMethod(s.bank)
        m.selectDestination(s.card)
        type(m, "200")
        m.save(now: now)
        let r = try XCTUnwrap(all(s).first)
        XCTAssertEqual(r.transactionType, .transfer)
        XCTAssertNil(r.categoryId)
        XCTAssertEqual(r.transferDestinationPaymentMethodId, s.card)
        let summary = FinanceCalculationService(calendar: cal).summary(of: try all(s), in: cal.monthRange(containing: now), currencyCode: "USD")
        XCTAssertEqual(summary.expenseMinorUnits, 0, "A card repayment is never spending.")
        XCTAssertEqual(summary.incomeMinorUnits, 0)
    }

    func testTransferWithoutDescriptionGetsATypeTitle() throws {
        let s = try makeStore()
        let m = try model(s, route: .new(.transfer))
        m.selectMethod(s.bank)
        m.selectDestination(s.card)
        type(m, "50")
        XCTAssertEqual(m.draftForSaving.title, "Card payment")
        m.selectDestination(nil)
        XCTAssertEqual(m.draftForSaving.title, "Transfer")
    }

    func testZeroAndInvalidAmountsCannotBeSaved() throws {
        let s = try makeStore()
        let m = try model(s)
        m.selectCategory(s.groceries)
        XCTAssertFalse(m.canSave)
        m.save(now: now)
        XCTAssertEqual(try all(s), [], "Nothing typed: nothing saved.")
        type(m, "0")
        XCTAssertFalse(m.canSave)
        m.save(now: now)
        XCTAssertEqual(try all(s), [])
        // The repository still refuses a zero amount on its own, whoever calls it.
        var d = QuickCaptureDrafts.new(currencyCode: "USD", now: now)
        d.amountText = "0"; d.title = "Synthetic"
        XCTAssertThrowsError(try s.repo.save(d, categoryKinds: m.categoryKinds, now: now)) {
            XCTAssertEqual($0 as? TransactionDraft.ValidationError, .zeroAmount)
        }
    }

    func testNoTitleMerchantOrCategorySavesWithTheTypeAsTitle() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "12")
        m.save(now: now)
        XCTAssertNil(m.errorMessage, "Quick Add has no title field, so it never stops at the title rule.")
        let saved = try all(s)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.title, "Expense")
        XCTAssertNil(saved.first?.merchant, "A merchant is never made up.")
        XCTAssertNil(saved.first?.categoryId)

        let income = try model(s)
        income.setType(.income)
        type(income, "2500")
        income.save(now: now)
        XCTAssertNil(income.errorMessage)
        XCTAssertEqual(try all(s).filter { $0.transactionType == .income }.map(\.title), ["Income"])
    }

    func testCurrencyDecimalsAreStoredExactly() throws {
        let s = try makeStore()
        for (code, keys, minor) in [("JPY", "1500", Int64(1_500)), ("KWD", "1.234", 1_234), ("INR", "99.99", 9_999)] {
            let m = try model(s)
            m.setCurrency(code)
            type(m, keys)
            m.selectCategory(s.groceries)
            m.save(now: now)
            guard case .saved(let r) = m.phase else { return XCTFail(code) }
            XCTAssertEqual(r.currencyCode, code)
            XCTAssertEqual(r.amountMinorUnits, minor, code)
        }
    }

    // MARK: - Double taps and failures

    func testRepeatedTapsSaveOnce() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "4.50"); m.selectCategory(s.groceries)
        m.save(now: now); m.save(now: now); m.save(now: now)
        XCTAssertEqual(try all(s).count, 1)
        XCTAssertEqual(m.savedCount, 1)
    }

    @MainActor
    private final class FlakySaver: TransactionSaving {
        var failuresLeft: Int
        let inner: TransactionRepository
        var saveCalls = 0
        init(failures: Int, inner: TransactionRepository) { failuresLeft = failures; self.inner = inner }
        struct DiskFull: Error {}
        func save(_ draft: TransactionDraft, categoryKinds: [UUID: CategoryKind], now: Date) throws -> TransactionRecord {
            saveCalls += 1
            if failuresLeft > 0 { failuresLeft -= 1; throw DiskFull() }
            return try inner.save(draft, categoryKinds: categoryKinds, now: now)
        }
        func delete(id: UUID) throws { try inner.delete(id: id) }
    }

    func testFailedPersistenceShowsNoSuccessAndKeepsTheDraft() throws {
        let s = try makeStore()
        let saver = FlakySaver(failures: 1, inner: s.repo)
        let m = try model(s, saver: saver)
        type(m, "4.50"); m.selectCategory(s.groceries); m.setMerchant("Corner Cafe")
        m.save(now: now)
        XCTAssertEqual(m.phase, .editing, "Never shows success when the save failed.")
        XCTAssertNotNil(m.errorMessage)
        XCTAssertEqual(m.savedCount, 0)
        XCTAssertEqual(m.entry.text, "4.50")
        XCTAssertEqual(m.draft.merchant, "Corner Cafe")
        XCTAssertEqual(try all(s), [])
        m.save(now: now)
        XCTAssertEqual(try all(s).count, 1, "The kept draft saves on retry.")
        XCTAssertEqual(saver.saveCalls, 2)
    }

    // MARK: - Save and add another, undo

    func testSaveAndAddAnother() throws {
        let s = try makeStore()
        let m = try model(s)
        m.setCurrency("EUR")
        type(m, "3.20"); m.setMerchant("Corner Cafe"); m.selectCategory(s.restaurants); m.selectMethod(s.card)
        m.save(now: now)
        m.addAnother()
        XCTAssertEqual(m.phase, .editing)
        XCTAssertTrue(m.entry.isEmpty)
        XCTAssertEqual(m.draft.merchant, "")
        XCTAssertNil(m.draft.categoryId)
        XCTAssertEqual(m.draft.currencyCode, "EUR")
        XCTAssertEqual(m.draft.paymentMethodId, s.card)
        type(m, "3.20"); m.selectCategory(s.restaurants)
        XCTAssertEqual(m.possibleDuplicates.count, 1, "The entry just saved is noticed as a possible accidental repeat…")
        m.save(now: now)
        let stored = try all(s)
        XCTAssertEqual(stored.count, 2)
        XCTAssertEqual(Set(stored.map(\.id)).count, 2, "…but never blocks a deliberate second one.")
    }

    func testUndoRemovesOnlyTheNewTransaction() throws {
        let s = try makeStore()
        let existing = TransactionRecord(transactionDate: now, amountMinorUnits: 999, merchant: "Synthetic Grocer", title: "Synthetic Grocer",
                                         transactionType: .expense, categoryId: s.groceries, paymentMethodId: s.card)
        try insert(s, existing)
        let m = try model(s)
        type(m, "4.50"); m.selectCategory(s.groceries)
        m.save(now: now)
        m.undo { _ in false }
        XCTAssertEqual(try all(s).map(\.id), [existing.id])
        XCTAssertEqual(m.phase, .editing)
        XCTAssertEqual(m.entry.text, "4.50", "The details come back so they can be corrected.")
        XCTAssertNil(m.draft.editingId)
        XCTAssertEqual(m.undoCount, 1)
        m.undo { _ in false }
        XCTAssertEqual(try all(s).count, 1, "Undo only works right after a save.")
    }

    func testUndoIsRefusedOnceMatchedToAStatement() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "4.50"); m.selectCategory(s.groceries)
        m.save(now: now)
        m.undo { _ in true }
        XCTAssertEqual(try all(s).count, 1)
        XCTAssertNotNil(m.errorMessage)
        if case .saved = m.phase {} else { XCTFail("still saved") }
    }

    func testStatementLinkCheckReadsTheStore() throws {
        let s = try makeStore()
        let id = UUID()
        XCTAssertFalse(QuickCaptureLoader.isMatchedToStatement(id, context: s.persistence.context))
        let line = StatementTransaction(statementId: UUID(), line: ParsedStatementLine(page: 1, line: 1, transactionDate: now, description: "SYNTHETIC",
                                                                                         amountMinorUnits: 100, direction: .moneyOut, kind: .purchase,
                                                                                         isPending: false, confidence: .high), currencyCode: "USD")
        line.status = .matched; line.matchedTransactionId = id
        s.persistence.context.insert(line)
        try s.persistence.context.save()
        XCTAssertTrue(QuickCaptureLoader.isMatchedToStatement(id, context: s.persistence.context))
    }

    // MARK: - Repeat and suggestions

    func testRepeatCreatesAFreshTransactionAndLeavesTheOriginal() throws {
        let s = try makeStore()
        var original = TransactionRecord(transactionDate: cal.date(byAdding: .day, value: -20, to: now)!, amountMinorUnits: 4_250, merchant: "Synthetic Grocer",
                                         title: "Synthetic Grocer", notes: "Synthetic", transactionType: .expense, categoryId: s.groceries,
                                         paymentMethodId: s.oldCard, receiptId: UUID(), recurringBillId: UUID(), source: .statementImport,
                                         countedMonth: CountedMonth.key(year: 2026, month: 3))
        original.transferGroupId = UUID()
        try insert(s, original)
        let m = try model(s, route: .repeating(original))
        XCTAssertEqual(m.entry.text, "42.50")
        XCTAssertNil(m.draft.paymentMethodId, "The inactive card isn't carried over or swapped.")
        XCTAssertFalse(m.provenance.paymentMethodSuggested)
        m.selectMethod(s.card)
        m.save(now: now)
        guard case .saved(let r) = m.phase else { return XCTFail("not saved: \(m.errorMessage ?? "")") }
        XCTAssertNotEqual(r.id, original.id)
        XCTAssertNil(r.receiptId); XCTAssertNil(r.recurringBillId); XCTAssertNil(r.transferGroupId); XCTAssertNil(r.countedMonth); XCTAssertNil(r.notes)
        XCTAssertEqual(r.source, .manual)
        XCTAssertEqual(r.transactionDate, now)
        XCTAssertEqual(try s.repo.fetch(id: original.id)?.record, original, "The original is untouched.")
    }

    func testSuggestionsAreMarkedAndOverridable() throws {
        let s = try makeStore()
        for d in 1...3 {
            try insert(s, TransactionRecord(transactionDate: cal.date(byAdding: .day, value: -d, to: now)!, amountMinorUnits: 450, merchant: "Corner Cafe",
                                            title: "Corner Cafe", transactionType: .expense, categoryId: s.restaurants, paymentMethodId: s.bank))
        }
        try insert(s, TransactionRecord(transactionDate: now.addingTimeInterval(-60), amountMinorUnits: 100, title: "Old card use",
                                        transactionType: .expense, categoryId: s.groceries, paymentMethodId: s.oldCard))
        let m = try model(s)
        XCTAssertEqual(m.draft.paymentMethodId, s.bank, "Last used active method, never the inactive one used later.")
        XCTAssertTrue(m.provenance.paymentMethodSuggested)
        m.setMerchant("corner cafe")
        XCTAssertEqual(m.draft.categoryId, s.restaurants)
        XCTAssertTrue(m.provenance.categorySuggested)
        m.selectCategory(s.groceries)
        XCTAssertFalse(m.provenance.categorySuggested)
        m.setMerchant("Corner Cafe Downtown")
        XCTAssertEqual(m.draft.categoryId, s.groceries, "A user choice is never replaced by a suggestion.")
        m.selectMethod(s.card)
        XCTAssertFalse(m.provenance.paymentMethodSuggested)
        XCTAssertEqual(m.merchantMethodHint, nil, "No hint for an unknown merchant spelling.")
        m.setMerchant("Corner Cafe")
        XCTAssertEqual(m.merchantMethodHint, s.bank, "Offered as a hint…")
        XCTAssertEqual(m.draft.paymentMethodId, s.card, "…never switched silently.")
        XCTAssertEqual(m.favorites.first?.title, "Corner Cafe")
        XCTAssertFalse(m.methodChoices.contains { $0.id == s.oldCard })
    }

    func testCrossAccountPurchasesAreNotDuplicatesAndWarningsNeverBlock() throws {
        let s = try makeStore()
        try insert(s, TransactionRecord(transactionDate: now, amountMinorUnits: 450, merchant: "Corner Cafe", title: "Corner Cafe",
                                        transactionType: .expense, categoryId: s.restaurants, paymentMethodId: s.card))
        let m = try model(s)
        type(m, "4.50"); m.setMerchant("Corner Cafe"); m.selectMethod(s.bank)
        XCTAssertEqual(m.possibleDuplicates.count, 0)
        m.selectMethod(s.card)
        XCTAssertEqual(m.possibleDuplicates.count, 1)
        m.save(now: now)
        XCTAssertEqual(try all(s).count, 2, "A legitimate second coffee still saves.")
    }

    // MARK: - Refresh of Home and Tally Confidence

    func testSavingAndUndoNotifyEverythingThatRecalculates() throws {
        let s = try makeStore()
        let m = try model(s)
        final class Counter: @unchecked Sendable { var n = 0 }
        let saves = Counter()
        let token = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { _ in saves.n += 1 }
        defer { NotificationCenter.default.removeObserver(token) }
        type(m, "4.50"); m.selectCategory(s.groceries)
        m.save(now: now)
        XCTAssertGreaterThanOrEqual(saves.n, 1, "Tally Confidence's cache, @Query lists, budgets and reports refresh on this notification.")
        let afterSave = saves.n
        m.undo { _ in false }
        XCTAssertGreaterThan(saves.n, afterSave)
    }

    func testQuickCaptureDoesNotInflateTallyConfidence() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "4.50"); m.selectCategory(s.groceries); m.selectMethod(s.card)
        m.save(now: now)
        let report = TallyConfidenceService().evaluate(try TallyConfidenceLoader.input(context: s.persistence.context,
                                                                                      period: cal.monthRange(containing: now), today: now,
                                                                                      calendar: cal, currencyCode: "USD"))
        XCTAssertEqual(report.records.totalRecords, 1)
        XCTAssertEqual(report.records.statementSupported, 0, "A manual entry is never treated as bank- or statement-verified.")
        XCTAssertNil(report.aggregate, "One entry is not enough for a figure.")
        XCTAssertNotEqual(report.state, .allReviewed, "One saved expense doesn't mean the records are complete.")
    }

    func testDashboardTotalsIncludeTheNewEntry() throws {
        let s = try makeStore()
        let m = try model(s)
        type(m, "4.50"); m.selectCategory(s.groceries)
        m.save(now: now)
        let summary = FinanceCalculationService(calendar: cal).summary(of: try all(s), in: cal.monthRange(containing: now), currencyCode: "USD")
        XCTAssertEqual(summary.expenseMinorUnits, 450)
    }

    func testOlderDatesLoadThatDayForDuplicateHints() throws {
        let s = try makeStore()
        let m = QuickCaptureModel(route: .new(.expense), currencyCode: "USD", saver: s.repo, calendar: cal, now: now)
        let old = cal.date(byAdding: .year, value: -2, to: now)!
        try insert(s, TransactionRecord(transactionDate: old, amountMinorUnits: 450, merchant: "Corner Cafe", title: "Corner Cafe", transactionType: .expense))
        try insert(s, TransactionRecord(transactionDate: now, amountMinorUnits: 100, title: "Recent", transactionType: .expense))
        // Only the newest record fits the limit, so the old day isn't loaded yet.
        m.load(try QuickCaptureLoader.load(context: s.persistence.context, limit: 1), now: now)
        XCTAssertFalse(m.needsDayRecords(for: now))
        XCTAssertTrue(m.needsDayRecords(for: old))
        m.includeDayRecords(try QuickCaptureLoader.records(onDayOf: old, calendar: cal, context: s.persistence.context))
        m.setDate(old); type(m, "4.50"); m.setMerchant("Corner Cafe")
        XCTAssertEqual(m.possibleDuplicates.count, 1)
    }

    // MARK: - Accessibility

    func testAccessibilityText() throws {
        let s = try makeStore()
        let m = try model(s)
        XCTAssertEqual(m.entry.accessibilityValue(locale: Locale(identifier: "en_US")), "No amount")
        type(m, "4.5")
        XCTAssertEqual(m.entry.accessibilityValue(locale: Locale(identifier: "en_US")), "$4.50")
        XCTAssertFalse(m.categoryShortcuts().isEmpty, "Category shortcuts exist even with no history.")
        XCTAssertTrue(m.categoryShortcuts().allSatisfy { !$0.name.isEmpty }, "Every shortcut has a spoken name.")
    }

    // MARK: - Performance (synthetic histories)

    private func syntheticRecords(_ count: Int, s: Store) -> [TransactionRecord] {
        var rng = SeededGenerator(seed: UInt64(count) &+ 7)
        let methods = [s.card, s.bank, s.oldCard]
        let categories = [s.groceries, s.restaurants]
        return (0..<count).map { i in
            let when = cal.date(byAdding: .minute, value: -rng.int(in: 0...(730 * 24 * 60)), to: now)!
            return TransactionRecord(transactionDate: when, createdAt: when, updatedAt: when, amountMinorUnits: rng.int64(in: 100...20_000),
                                     merchant: "Synthetic Merchant \(rng.int(in: 0...400))", title: "Synthetic", transactionType: i % 15 == 0 ? .income : .expense,
                                     categoryId: i % 15 == 0 ? s.salary : rng.pick(categories), paymentMethodId: rng.pick(methods))
        }
    }

    private func milliseconds(_ body: () -> Void) -> Double {
        let t0 = ContinuousClock.now
        body()
        let d = ContinuousClock.now - t0
        return Double(d.components.seconds) * 1_000 + Double(d.components.attoseconds) / 1e15
    }

    func testRecentEntriesKeepOneOrderEvenForTheSameMoment() throws {
        let s = try makeStore()
        // Forty moments for 600 records, so that the time they were made and the id decide too.
        let records = syntheticRecords(600, s: s).enumerated().map { i, r in
            var r = r
            r.transactionDate = now.addingTimeInterval(Double(-(i % 40) * 3_600))
            r.createdAt = now.addingTimeInterval(Double(-(i % 7) * 60))
            return r
        }
        let expected = records.sorted { ($1.transactionDate, $1.createdAt, $1.id.uuidString) < ($0.transactionDate, $0.createdAt, $0.id.uuidString) }
        for shown in [records, records.reversed()] {
            let suggestions = QuickCaptureSuggestions(records: shown, categories: [], methods: [], now: now, calendar: cal)
            XCTAssertFalse(suggestions.recent.isEmpty)
            XCTAssertEqual(suggestions.recent.map(\.id), expected.prefix(suggestions.recent.count).map(\.id))
        }
    }

    func testSuggestionAndKeystrokePerformance1k10k50k() throws {
        let s = try makeStore()
        let categories = try s.persistence.context.fetch(FetchDescriptor<SpendingCategory>()).map { CategoryOption(id: $0.id, name: $0.name, kind: $0.kind) }
        let methods = try s.persistence.context.fetch(FetchDescriptor<PaymentMethod>()).map { QuickCaptureMethod(id: $0.id, name: $0.name, type: $0.type, isActive: $0.isActive) }
        for n in [1_000, 10_000, 50_000] {
            let records = syntheticRecords(n, s: s)
            var built: QuickCaptureSuggestions?
            let buildMs = milliseconds { built = QuickCaptureSuggestions(records: records, categories: categories, methods: methods, now: now, calendar: cal) }
            let suggestions = try XCTUnwrap(built)
            // 1,000 keystrokes, each doing what the screen does on a change.
            var entry = AmountEntry(currencyCode: "USD")
            let keysMs = milliseconds {
                for i in 0..<1_000 {
                    if !entry.press(.digit(i % 10)) || entry.text.count > 6 { entry = AmountEntry(currencyCode: "USD") }
                    _ = suggestions.possibleDuplicates(type: .expense, amountMinorUnits: entry.minorUnits, currencyCode: "USD", date: now,
                                                       merchant: "Synthetic Merchant \(i % 400)", paymentMethodId: s.card)
                    _ = suggestions.category(forMerchant: "Synthetic Merchant \(i % 400)", type: .expense)
                    _ = suggestions.merchants(matching: "Synthetic Merchant \(i % 40)")
                }
            } / 1_000
            print("QuickCapturePerf n=\(n): build \(String(format: "%.1f", buildMs)) ms, per keystroke \(String(format: "%.3f", keysMs)) ms")
            XCTAssertLessThan(buildMs, 3_000, "n=\(n): generous CI ceiling; the printed value is the result")
            XCTAssertLessThan(keysMs, 50, "n=\(n)")
        }
    }

    func testOpenAndSavePerformanceWithLargeStores() throws {
        for n in [1_000, 10_000, 50_000] {
            let s = try makeStore()
            for r in syntheticRecords(n, s: s) { s.persistence.context.insert(MoneyTransaction(record: r)) }
            try s.persistence.context.save()
            var m: QuickCaptureModel?
            let openMs = milliseconds {
                let model = QuickCaptureModel(route: .new(.expense), currencyCode: "USD", saver: s.repo, calendar: cal, now: now)
                model.load((try? QuickCaptureLoader.load(context: s.persistence.context)) ?? .init(records: [], categories: [], methods: [], isComplete: false), now: now)
                m = model
            }
            let model = try XCTUnwrap(m)
            XCTAssertEqual(model.suggestions?.recent.count, 5)
            type(model, "4.50"); model.selectCategory(s.groceries)
            let saveMs = milliseconds { model.save(now: now) }
            if case .saved = model.phase {} else { XCTFail("n=\(n) not saved") }
            print("QuickCapturePerf store n=\(n): open (fetch \(QuickCaptureLoader.historyLimit) + build) \(String(format: "%.1f", openMs)) ms, save \(String(format: "%.1f", saveMs)) ms")
            XCTAssertLessThan(openMs, 5_000, "n=\(n)")
            XCTAssertLessThan(saveMs, 5_000, "n=\(n)")
        }
    }
}
