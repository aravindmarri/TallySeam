import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Hands back a fixed history whatever the date, to time matching against more than the app ever fetches.
private final class TallyTapBulkLookup: CaptureLookup {
    let records: [TransactionRecord]
    init(records: [TransactionRecord]) { self.records = records }
    func transactions(around date: Date, radiusDays: Int, calendar: Calendar) throws -> [TransactionRecord] { records }
    func drafts() throws -> [InboxDraftRecord] { [] }
    func receiptFingerprints() throws -> [ReceiptFingerprintEntry] { [] }
    func paymentMethods() throws -> [CapturePaymentMethod] { [] }
    func categorySuggestion(merchant: String?, kind: CategoryKind) -> CategorySuggestion? { nil }
}

/// Momentum Phase 10 (Tally Tap) against a real in-memory SwiftData store: a capture becomes one unconfirmed inbox draft
/// (source `shortcutsPayment` in the existing String column, schema 10.0.0 unchanged), is never counted, can't be
/// finished by Quick Capture or the repository's ordinary path, is recorded only after the user confirms it went
/// through, and survives backup and restore still unconfirmed. Synthetic data only. This exercises the app's code with
/// a simulated automation; it says nothing about whether iOS delivers a real Wallet transaction automation.
@MainActor
final class TallyTapIntegrationTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var roots: [URL] = []
    private var suites: [String] = []

    override func tearDown() async throws {
        for r in roots { try? FileManager.default.removeItem(at: r) }
        roots = []
        for name in suites { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        suites = []
    }

    private func at(_ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }
    /// Friday 11 December 2026, 3 PM in Chicago: when the synthetic automation ran.
    private var now: Date { at(12, 11, 15) }

    private struct Store {
        var persistence: PersistenceService
        var drafts: InboxDraftRepository
        var transactions: TransactionRepository
        var backup: BackupService
        var statements: StatementRepository
        var visa: UUID
        @MainActor var context: ModelContext { persistence.context }
    }

    /// Keep the returned store for the whole test: a context traps once its container is released.
    private func makeStore(withCard: Bool = true) throws -> Store {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let root = FileManager.default.temporaryDirectory.appending(path: "TallyTap-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(root)
        let storage = ReceiptStorageService(rootURL: root)
        let card = PaymentMethod(name: "Synthetic Visa", type: .creditCard, lastFourDigits: "4821")
        if withCard {
            p.context.insert(card)
            try p.context.save()
        }
        return Store(persistence: p, drafts: InboxDraftRepository(context: p.context), transactions: TransactionRepository(context: p.context),
                     backup: BackupService(context: p.context, storage: storage), statements: StatementRepository(context: p.context), visa: card.id)
    }

    private func settings(enabled: Bool = true) -> TallyTapSettings {
        let name = "TallyTapIntegrationTests-\(UUID().uuidString)"
        suites.append(name)
        let s = TallyTapSettings(defaults: UserDefaults(suiteName: name)!)
        s.setEnabled(enabled)
        return s
    }

    private func count<T: PersistentModel>(_ s: Store, _ type: T.Type) throws -> Int { try s.context.fetchCount(FetchDescriptor<T>()) }

    private var coffee: PaymentCaptureInput { PaymentCaptureInput(amountText: "$5.49", merchant: "Synthetic Coffee", cardLabel: "Synthetic Visa") }

    private func lookup(_ s: Store) -> StoreCaptureLookup {
        StoreCaptureLookup(context: s.context, suggester: HeuristicCategorySuggestionService())
    }

    /// What the app does once TallySeam is unlocked: the user's own methods, card names and categories.
    private func environment(_ s: Store, mappings: [PaymentCardMapping] = []) throws -> PaymentCaptureEnvironment {
        let l = lookup(s)
        return PaymentCaptureEnvironment(defaultCurrency: "USD", methods: try l.paymentMethods(), mappings: mappings, categories: l.categoryOptions(),
                                         categorySuggestion: { l.categorySuggestion(merchant: $0, kind: $1) })
    }

    /// The automation runs, then the user unlocks TallySeam.
    private func capture(_ s: Store, _ input: PaymentCaptureInput? = nil, center: PaymentCaptureCenter? = nil,
                         mappings: [PaymentCardMapping] = [], file: StaticString = #filePath, line: UInt = #line) throws -> InboxDraftRecord {
        let center = center ?? PaymentCaptureCenter()
        XCTAssertEqual(center.receive(input ?? coffee, settings: settings(), now: now, calendar: cal), .queued, file: file, line: line)
        let id = try XCTUnwrap(center.processWaiting(in: try environment(s, mappings: mappings), drafts: s.drafts).saved.first, file: file, line: line)
        return try XCTUnwrap(try s.drafts.draft(id: id), file: file, line: line)
    }

    /// The review as the screen builds it.
    private func review(_ d: InboxDraftRecord, _ s: Store, context: PaymentCaptureSessionContext? = nil) throws -> TallyTapReview {
        let l = lookup(s)
        var t = TallyTapReview.make(draft: d, context: context, methods: try l.paymentMethods(), categories: l.categoryOptions(),
                                    suggestion: { l.categorySuggestion(merchant: $0, kind: $1) }, now: now, calendar: cal)
        t.review.duplicates = TallyTapActions.duplicates(for: t, lookup: l, calendar: cal)
        return t
    }

    private func record(_ t: inout TallyTapReview, _ s: Store) throws -> TransactionRecord {
        try TallyTapActions.record(&t, drafts: s.drafts, transactions: s.transactions,
                                   categoryKinds: try ReferenceDataRepository(context: s.context).categoryKinds(), now: now)
    }

    private func inbox(_ s: Store) throws -> FinancialInboxSnapshot {
        FinancialInboxService.snapshot(try FinancialInboxLoader.input(context: s.context, documents: [], readingMessage: nil, dismissed: [],
                                                                      statementRepository: s.statements, now: now, calendar: cal))
    }

    // MARK: Capture to inbox

    func testACaptureBecomesOneUnconfirmedInboxDraft() throws {
        let s = try makeStore()
        let d = try capture(s)
        XCTAssertEqual(d.source, .shortcutsPayment)
        XCTAssertEqual(d.amountMinorUnits, 549)
        XCTAssertEqual(d.paymentMethodId, s.visa)
        let row = try XCTUnwrap(try s.context.fetch(FetchDescriptor<InboxDraft>()).first)
        XCTAssertEqual(row.sourceRaw, "shortcutsPayment", "the existing String column, no schema change")
        XCTAssertEqual(try count(s, InboxDraft.self), 1)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0, "a capture is never a transaction and never counted")

        let item = try XCTUnwrap(try inbox(s).items.first)
        XCTAssertEqual(item.source, .draft)
        XCTAssertEqual(item.status, .readyForReview)
        XCTAssertTrue(item.detail.contains("from Tally Tap"))
        XCTAssertEqual(item.transactionDay, DayKey(now, calendar: cal), "shown on its day, for Daily and Catch-Up")
        XCTAssertTrue(item.notes.contains { $0.contains("Nobody has confirmed it went through yet") })
        XCTAssertFalse(item.fromScreenshot)
    }

    func testInboxStatesFollowWhatTheDraftHolds() throws {
        let noCard = try makeStore(withCard: false)
        _ = try capture(noCard)
        XCTAssertEqual(try inbox(noCard).items.first?.status, .needsConfirmation, "no payment method yet")

        let noAmount = try makeStore()
        _ = try capture(noAmount, PaymentCaptureInput(merchant: "Synthetic Coffee"))
        XCTAssertEqual(try inbox(noAmount).items.first?.status, .missingInformation)
    }

    func testTurningTallyTapOffKeepsDraftsAlreadyCaptured() throws {
        let s = try makeStore()
        let d = try capture(s)
        let center = PaymentCaptureCenter()
        XCTAssertEqual(center.receive(coffee, settings: settings(enabled: false), now: now, calendar: cal), .disabled)
        XCTAssertNotNil(try s.drafts.draft(id: d.id), "existing drafts stay in the inbox")
        XCTAssertEqual(try count(s, InboxDraft.self), 1)
    }

    // MARK: Recording only after the user confirms

    func testRecordingNeedsTheConfirmationAndKeepsTheSource() throws {
        let s = try makeStore()
        let d = try capture(s)
        var t = try review(d, s)
        XCTAssertThrowsError(try record(&t, s), "not before the user confirms it went through")
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)

        t.confirmWentThrough()
        let saved = try record(&t, s)
        let stored = try XCTUnwrap(try s.transactions.fetch(id: saved.id)).record
        XCTAssertEqual(stored.source, .shortcutsPayment)
        XCTAssertEqual(stored.amountMinorUnits, 549)
        XCTAssertEqual(stored.currencyCode, "USD")
        XCTAssertEqual(stored.transactionType, .expense)
        XCTAssertEqual(stored.merchant, "Synthetic Coffee")
        XCTAssertEqual(stored.paymentMethodId, s.visa)
        XCTAssertTrue(cal.isDate(stored.transactionDate, inSameDayAs: now), "the day the user confirmed")
        XCTAssertNil(stored.receiptId)
        XCTAssertEqual(t.outcome, .recorded(saved.id))
        XCTAssertNil(try s.drafts.draft(id: d.id), "the draft goes in the same save")

        XCTAssertThrowsError(try record(&t, s)) { error in
            XCTAssertEqual(error as? CaptureActionError, .notReady(TallyTapActions.alreadyHandled))
        }
        var again = t
        again.outcome = .open
        XCTAssertThrowsError(try record(&again, s), "the draft is gone, so it can't be recorded twice") { error in
            XCTAssertEqual(error as? CaptureActionError, .notReady(TallyTapActions.alreadyHandled))
        }
        XCTAssertEqual(try count(s, MoneyTransaction.self), 1)
    }

    func testADeclinedPaymentIsNeverRecorded() throws {
        let s = try makeStore()
        var t = try review(try capture(s), s)
        t.review.setStatus(.declined)
        t.confirmWentThrough()
        XCTAssertThrowsError(try record(&t, s))
        XCTAssertThrowsError(try TallyTapActions.keep(&t, drafts: s.drafts, now: now))
        try TallyTapActions.discard(&t, drafts: s.drafts)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)
        XCTAssertEqual(try count(s, InboxDraft.self), 0)
    }

    func testTheRepositoryRefusesAnUnconfirmedCapturedPayment() throws {
        let s = try makeStore()
        let d = try capture(s)
        let kinds = try ReferenceDataRepository(context: s.context).categoryKinds()
        XCTAssertThrowsError(try s.drafts.confirmDraft(id: d.id, as: d.transactionDraft(now: now), categoryKinds: kinds, now: now)) { error in
            XCTAssertEqual(error as? InboxDraftError, .paymentNotConfirmed)
        }
        XCTAssertNotNil(try s.drafts.draft(id: d.id))
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)

        // The confirmed path accepts only a captured payment.
        var t = try review(d, s)
        t.confirmWentThrough()
        let confirmation = try XCTUnwrap(PaymentCaptureConfirmation(review: t.review))
        let other = try s.drafts.saveDraft(t.keptDraft, replacing: nil, source: .quickCapture, now: now)
        XCTAssertThrowsError(try s.drafts.confirmCapturedPayment(id: other.id, as: t.review.recordingDraft, confirmation: confirmation,
                                                                 categoryKinds: kinds, now: now)) { error in
            XCTAssertEqual(error as? RepositoryError, .notFound)
        }
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)
    }

    func testQuickCaptureCantFinishACapturedPayment() throws {
        let s = try makeStore()
        let d = try capture(s)
        let finish = QuickCaptureModel(route: .draft(d), currencyCode: "USD", saver: s.transactions, drafts: s.drafts, calendar: cal, now: now)
        finish.load(try QuickCaptureLoader.load(context: s.context), now: now)
        XCTAssertTrue(finish.isCapturedPayment)
        finish.save(now: now)
        XCTAssertEqual(finish.errorMessage, InboxDraftError.paymentNotConfirmed.errorDescription)
        if case .saved = finish.phase { XCTFail("nothing may be recorded without the payment confirmation") }
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)
        XCTAssertNotNil(try s.drafts.draft(id: d.id))
    }

    // MARK: Keep, discard, full editor

    func testKeepingSavesTheSameDraftStillUnconfirmed() throws {
        let s = try makeStore()
        let d = try capture(s)
        var t = try review(d, s)
        t.review.typeAmount("6.10")
        let kept = try TallyTapActions.keep(&t, drafts: s.drafts, now: now.addingTimeInterval(300))
        XCTAssertEqual(kept.id, d.id, "the same draft, not a second one")
        XCTAssertEqual(kept.amountMinorUnits, 610)
        XCTAssertEqual(kept.source, .shortcutsPayment, "still unconfirmed")
        XCTAssertEqual(kept.createdAt, now, "the capture time doesn't move")
        XCTAssertEqual(kept.notes, "")
        XCTAssertEqual(t.outcome, .kept)
        XCTAssertEqual(try count(s, InboxDraft.self), 1)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)

        try s.drafts.discard(id: d.id)
        var stale = try review(d, s)
        XCTAssertThrowsError(try TallyTapActions.keep(&stale, drafts: s.drafts, now: now)) { error in
            XCTAssertEqual(error as? CaptureActionError, .notReady(TallyTapActions.alreadyHandled))
        }
        XCTAssertEqual(try count(s, InboxDraft.self), 0, "a draft finished elsewhere is never brought back")
    }

    func testDiscardRemovesOnlyTheDraft() throws {
        let s = try makeStore()
        let existing = TransactionRecord(transactionDate: at(12, 1), amountMinorUnits: 9_900, currencyCode: "USD", title: "Synthetic",
                                         transactionType: .expense)
        s.context.insert(MoneyTransaction(record: existing))
        try s.context.save()
        var t = try review(try capture(s), s)
        try TallyTapActions.discard(&t, drafts: s.drafts)
        XCTAssertEqual(t.state, .dismissed)
        XCTAssertEqual(try count(s, InboxDraft.self), 0)
        XCTAssertNotNil(try s.transactions.fetch(id: existing.id), "no transaction is touched")
        XCTAssertThrowsError(try TallyTapActions.discard(&t, drafts: s.drafts))
    }

    func testFinishingInTheFullEditorRemovesTheDraft() throws {
        let s = try makeStore()
        let d = try capture(s)
        var t = try review(d, s)
        t.confirmWentThrough()
        XCTAssertEqual(t.editorBlockers, [])
        // The editor saves on its own, with the capture's source.
        let saved = try s.transactions.save(t.review.recordingDraft, categoryKinds: try ReferenceDataRepository(context: s.context).categoryKinds(),
                                            now: now)
        XCTAssertEqual(saved.source, .shortcutsPayment)
        try TallyTapActions.finishedInEditor(&t, transactionId: saved.id, drafts: s.drafts)
        XCTAssertEqual(t.outcome, .recorded(saved.id))
        XCTAssertNil(try s.drafts.draft(id: d.id), "the payment doesn't wait twice")
        XCTAssertEqual(try count(s, MoneyTransaction.self), 1)
        try TallyTapActions.finishedInEditor(&t, transactionId: saved.id, drafts: s.drafts)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 1, "finishing again changes nothing")
    }

    // MARK: Possible matches

    func testAnExistingTransactionIsOfferedAsAPossibleMatch() throws {
        let s = try makeStore()
        let existing = TransactionRecord(transactionDate: at(12, 11, 14), amountMinorUnits: 549, currencyCode: "USD", merchant: "Synthetic Coffee",
                                         title: "Synthetic Coffee", transactionType: .expense)
        s.context.insert(MoneyTransaction(record: existing))
        try s.context.save()
        var t = try review(try capture(s), s)
        XCTAssertEqual(t.review.duplicates.transactionMatches.map(\.transactionId), [existing.id])
        XCTAssertEqual(t.state, .possibleMatch)
        t.confirmWentThrough()
        XCTAssertThrowsError(try record(&t, s), "recording waits for the user to compare")
        try TallyTapActions.discardAsAlreadyRecorded(&t, drafts: s.drafts)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 1, "nothing merged, deleted or overwritten")
        XCTAssertEqual(try s.transactions.fetch(id: existing.id)?.record.amountMinorUnits, 549, "the recorded one is left as it was")
        XCTAssertEqual(try count(s, InboxDraft.self), 0)
    }

    func testADifferentKnownCardIsNeverAMatch() throws {
        let s = try makeStore()
        let other = PaymentMethod(name: "Synthetic Debit", type: .debitCard, lastFourDigits: "1188")
        s.context.insert(other)
        let existing = TransactionRecord(transactionDate: at(12, 11, 14), amountMinorUnits: 549, currencyCode: "USD", merchant: "Synthetic Coffee",
                                         title: "Synthetic Coffee", transactionType: .expense, paymentMethodId: other.id)
        s.context.insert(MoneyTransaction(record: existing))
        try s.context.save()
        let t = try review(try capture(s), s)
        XCTAssertEqual(t.review.draft.paymentMethodId, s.visa)
        XCTAssertEqual(t.review.duplicates.transactionMatches, [], "paid with a different known card, so it's a different payment")
        XCTAssertFalse(t.confirmationBlockers.contains(.possibleDuplicate))
    }

    func testTwoCapturesOfTheSamePaymentAreComparedNeverMerged() throws {
        let s = try makeStore()
        let center = PaymentCaptureCenter()
        let first = try capture(s, center: center)
        let second = try capture(s, center: center)
        XCTAssertEqual(try count(s, InboxDraft.self), 2, "without a real reference nothing is treated as a repeat")
        let t = try review(second, s)
        XCTAssertEqual(t.review.duplicates.draftMatches, [first.id], "the other capture, never the draft itself")
        XCTAssertTrue(t.confirmationBlockers.contains(.possibleDuplicate))
        var different = t
        different.review.markDifferentPayment()
        different.confirmWentThrough()
        _ = try record(&different, s)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 1)
        XCTAssertNotNil(try s.drafts.draft(id: first.id), "the other capture still waits for its own review")
    }

    // MARK: Backup, restore and Delete All

    func testCapturesSurviveBackupAndRestoreStillUnconfirmed() throws {
        let s = try makeStore()
        let mappings = [PaymentCardMapping(label: "Work Card", paymentMethodId: s.visa)]
        let draft = try capture(s, PaymentCaptureInput(amountText: "$5.49", merchant: "Synthetic Coffee", cardLabel: "Work Card"), mappings: mappings)
        XCTAssertEqual(draft.paymentMethodId, s.visa)
        var t = try review(try capture(s, PaymentCaptureInput(amountText: "$12.00", merchant: "Synthetic Books")), s)
        t.confirmWentThrough()
        let recorded = try record(&t, s)

        let data = try BackupService.encode(try s.backup.makePayload(now: now))
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("Work Card"), "card names stay on the device, out of backups")
        let payload = try BackupService.decode(data)
        XCTAssertEqual(payload.schemaVersion, 1, "the backup format is unchanged")
        XCTAssertEqual(payload.drafts?.drafts.map(\.source), [.shortcutsPayment])
        XCTAssertEqual(payload.transactions.first { $0.id == recorded.id }?.source, .shortcutsPayment)

        let restored = try makeStore(withCard: false)
        try restored.backup.restore(payload)
        let back = try XCTUnwrap(try restored.drafts.draft(id: draft.id))
        XCTAssertEqual(back.source, .shortcutsPayment)
        XCTAssertTrue(back.source.needsPaymentConfirmation, "a restored capture is still unconfirmed")
        XCTAssertEqual(try count(restored, MoneyTransaction.self), 1, "the draft didn't become a transaction")
        let again = try restored.backup.restore(payload)
        XCTAssertEqual(again.draftsAdded, 0, "restoring twice doesn't multiply captures")
        XCTAssertEqual(try count(restored, InboxDraft.self), 1)
        XCTAssertEqual(try count(restored, MoneyTransaction.self), 1)
    }

    func testADamagedDraftSourceDoesntBreakARestore() throws {
        let s = try makeStore()
        _ = try capture(s)
        let data = try BackupService.encode(try s.backup.makePayload(now: now))
        let damaged = Data(String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: "\"source\":\"shortcutsPayment\"", with: "\"source\":\"futureSource\"").utf8)
        XCTAssertNotEqual(damaged, data)
        let payload = try BackupService.decode(damaged)
        // Phase 5 rule: an unknown source reads as Quick Capture. It is still only a draft the user finishes by hand.
        XCTAssertEqual(payload.drafts?.drafts.first?.source, .quickCapture)
        let restored = try makeStore()
        try restored.backup.restore(payload)
        XCTAssertEqual(try count(restored, InboxDraft.self), 1)
        XCTAssertEqual(try count(restored, MoneyTransaction.self), 0)
    }

    func testDeleteAllRemovesCapturesAndTallyTapSettings() throws {
        let s = try makeStore()
        let center = PaymentCaptureCenter()
        let tapSettings = settings()
        try tapSettings.remember(label: "Work Card", paymentMethodId: s.visa)
        _ = try capture(s, center: center)
        var t = try review(try capture(s, PaymentCaptureInput(amountText: "$12.00", merchant: "Synthetic Books"), center: center), s)
        t.confirmWentThrough()
        _ = try record(&t, s)
        XCTAssertEqual(center.receive(coffee, settings: tapSettings, now: now, calendar: cal), .queued)

        // What Settings > Data > Delete All does.
        let result = try s.backup.deleteAllData()
        tapSettings.removeAll()
        center.reset()
        XCTAssertTrue(result.isComplete)
        XCTAssertEqual(try count(s, InboxDraft.self), 0)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)
        XCTAssertFalse(tapSettings.isEnabled)
        XCTAssertEqual(tapSettings.cardMappings, [])
        XCTAssertTrue(center.waiting.isEmpty)
        XCTAssertTrue(center.contexts.isEmpty)
    }

    func testTallyTapAddedNoModel() {
        // Tally Tap shipped within 10.0.0; later versions add their own models, never a capture table.
        XCTAssertEqual(TallySeamSchemaV10.versionIdentifier, Schema.Version(10, 0, 0))
        XCTAssertEqual(Set(TallySeamSchemaV10.models.map { String(describing: $0) }).subtracting(TallySeamSchemaV9.models.map { String(describing: $0) }),
                       ["TallyAchievementRecord"])
        XCTAssertFalse(TallySeamCurrentSchema.models.map { String(describing: $0) }.contains { $0.contains("Capture") || $0.contains("Tap") })
    }

    // MARK: Performance (bounds catch a pathological regression, not a tuning target)

    /// Matching a captured payment against 1,000, 10,000 and 50,000 synthetic transactions (more than the date window the
    /// app fetches). Reports timings as "TallyTapPerf".
    func testMatchingACaptureAgainstLargeHistories() throws {
        let s = try makeStore()
        var t = try review(try capture(s), s)
        t.review.duplicates = CaptureDuplicateReport()
        for size in [1_000, 10_000, 50_000] {
            let records = (0..<size).map { i in
                TransactionRecord(transactionDate: cal.date(byAdding: .minute, value: -i * 13, to: now)!, amountMinorUnits: Int64(100 + i % 5_000),
                                  currencyCode: "USD", merchant: "Synthetic Merchant \(i % 300)", title: "Synthetic \(i)", transactionType: .expense)
            }
            let started = Date()
            let report = TallyTapActions.duplicates(for: t, lookup: TallyTapBulkLookup(records: records), calendar: cal)
            let elapsed = Date().timeIntervalSince(started)
            print("TallyTapPerf matching transactions=\(size) matches=\(report.transactionMatches.count) seconds=\(String(format: "%.3f", elapsed))")
            XCTAssertLessThanOrEqual(report.transactionMatches.count, CaptureDuplicateFinder.maximumSuggestions)
            XCTAssertLessThan(elapsed, 20, "matching against \(size) transactions")
        }
    }

    /// Category suggestions read the merchant against 1,000, 10,000 and 50,000 synthetic transactions (the app passes at
    /// most 500). Reports timings as "TallyTapPerf".
    func testCategorySuggestionWithLargeHistories() throws {
        let s = try makeStore()
        let categories = lookup(s).categoryOptions()
        let expense = try XCTUnwrap(categories.first { $0.kind == .expense })
        for size in [1_000, 10_000, 50_000] {
            let history = (0..<size).map { i in
                TransactionRecord(transactionDate: cal.date(byAdding: .minute, value: -i * 13, to: now)!, amountMinorUnits: 549, currencyCode: "USD",
                                  merchant: "Synthetic Merchant \(i % 300)", title: "Synthetic \(i)", transactionType: .expense, categoryId: expense.id)
            }
            let started = Date()
            _ = HeuristicCategorySuggestionService().suggest(merchant: "Synthetic Merchant 7", receiptText: nil, kind: .expense,
                                                             categories: categories, history: history)
            let elapsed = Date().timeIntervalSince(started)
            print("TallyTapPerf suggestion transactions=\(size) seconds=\(String(format: "%.3f", elapsed))")
            XCTAssertLessThan(elapsed, 20)
        }
    }

    /// A full queue of captures saved into a store that already holds 1,000 transactions and 980 drafts, then the inbox
    /// built. Reports timings as "TallyTapPerf".
    func testSavingAFullQueueIntoABusyStore() throws {
        let s = try makeStore()
        for i in 0..<1_000 {
            s.context.insert(MoneyTransaction(record: TransactionRecord(transactionDate: cal.date(byAdding: .hour, value: -i, to: now)!,
                                                                        amountMinorUnits: Int64(100 + i), currencyCode: "USD", title: "Synthetic \(i)",
                                                                        transactionType: .expense)))
        }
        for i in 0..<980 {
            s.context.insert(InboxDraft(record: InboxDraftRecord(createdAt: now, updatedAt: now, type: .expense, amountMinorUnits: Int64(200 + i),
                                                                 currencyCode: "USD", title: "Synthetic draft \(i)", merchant: "", notes: "", date: now,
                                                                 categoryId: nil, paymentMethodId: nil, isRefund: false, source: .quickCapture)))
        }
        try s.context.save()
        let center = PaymentCaptureCenter()
        let tapSettings = settings()
        for i in 0..<PaymentCaptureLimits.queue {
            _ = center.receive(PaymentCaptureInput(amountText: "\(i + 1).49", merchant: "Synthetic Shop \(i)"), settings: tapSettings, now: now, calendar: cal)
        }
        let started = Date()
        let result = center.processWaiting(in: try environment(s), drafts: s.drafts)
        let saving = Date().timeIntervalSince(started)
        let built = Date()
        let snapshot = try inbox(s)
        let building = Date().timeIntervalSince(built)
        print("TallyTapPerf saving captures=\(result.saved.count) seconds=\(String(format: "%.3f", saving)) inbox items=\(snapshot.items.count) seconds=\(String(format: "%.3f", building))")
        XCTAssertEqual(result.saved.count, PaymentCaptureLimits.queue)
        XCTAssertEqual(try count(s, InboxDraft.self), InboxDraftRecord.maximumDrafts)
        XCTAssertLessThan(saving, 20)
        XCTAssertLessThan(building, 20)

        // The inbox is full: the next capture waits instead of being lost or claimed.
        XCTAssertEqual(center.receive(coffee, settings: tapSettings, now: now, calendar: cal), .queued)
        let full = center.processWaiting(in: try environment(s), drafts: s.drafts)
        XCTAssertEqual(full.failed, 1)
        XCTAssertEqual(center.waiting.first?.failure, InboxDraftError.limitReached.errorDescription)
    }

    /// The longest accepted input, validated 2,000 times. Reports timings as "TallyTapPerf".
    func testValidationIsBounded() {
        let input = PaymentCaptureInput(amountText: String(repeating: "9", count: PaymentCaptureLimits.rawFieldLength),
                                        merchant: String(repeating: "Synthetic Coffee \u{202E} 4111 1111 1111 1111 ", count: 25).prefix(1_000).description,
                                        cardLabel: String(repeating: "x", count: 1_000), currencyCode: "USD", eventId: String(repeating: "e", count: 1_000))
        let started = Date()
        for _ in 0..<2_000 { _ = PaymentCaptureValidator.validate(input, now: now, calendar: cal) }
        let elapsed = Date().timeIntervalSince(started)
        print("TallyTapPerf validation runs=2000 seconds=\(String(format: "%.3f", elapsed))")
        XCTAssertLessThan(elapsed, 30)
    }
}
