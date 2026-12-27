import Foundation
import CoreGraphics
import SwiftData
import UIKit
import XCTest
@testable import TallySeam

/// Counts how many screenshots are being read at the same moment.
private actor ScreenshotReadProbe {
    private(set) var current = 0
    private(set) var peak = 0
    private(set) var calls = 0

    func enter() {
        current += 1
        calls += 1
        peak = max(peak, current)
    }

    func leave() { current -= 1 }
}

/// Stands in for Vision: returns fixed text with positions, optionally slowly or with no text.
private struct ScreenshotFakeRecognizer: ScreenshotTextRecognizing {
    var fragments: [OCRFragment]
    var delayNanoseconds: UInt64 = 0
    var probe: ScreenshotReadProbe?
    var findsNoText = false

    func recognizeFragments(in image: CGImage) async throws -> [OCRFragment] {
        await probe?.enter()
        if delayNanoseconds > 0 { try? await Task.sleep(nanoseconds: delayNanoseconds) }
        await probe?.leave()
        if findsNoText { throw ReceiptOCRError.noTextFound }
        return fragments
    }
}

/// A picked photo that can't be loaded (iCloud-only original, for example).
private struct ScreenshotUnavailableSource: ScreenshotImageSource {
    func loadData() async -> Data? { nil }
}

/// Momentum Phase 8 against a real SwiftData store and the batch reader: picked screenshots read at
/// most two at a time, cancelled and retried, malformed or oversized images failing on their own
/// without losing good results, nothing saved until the user acts, recording and inbox drafts through
/// the existing repositories, the screenshot kept only when chosen, possible duplicates, backup and
/// restore, Delete All, and timings with large synthetic histories. Images are drawn in code and the
/// text is synthetic.
@MainActor
final class ScreenshotImportIntegrationTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var roots: [URL] = []

    override func tearDown() async throws {
        for r in roots { try? FileManager.default.removeItem(at: r) }
        roots = []
    }

    private func at(_ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }
    private var now: Date { at(12, 11) }

    private struct Store {
        var persistence: PersistenceService
        var storage: ReceiptStorageService
        var receipts: ReceiptRepository
        var drafts: InboxDraftRepository
        var transactions: TransactionRepository
        var backup: BackupService
        var statements: StatementRepository
        @MainActor var context: ModelContext { persistence.context }
    }

    /// Keep the returned store for the whole test: a context traps once its container is released.
    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let root = FileManager.default.temporaryDirectory.appending(path: "ScreenshotImport-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(root)
        let storage = ReceiptStorageService(rootURL: root)
        return Store(persistence: p, storage: storage, receipts: ReceiptRepository(context: p.context, storage: storage),
                     drafts: InboxDraftRepository(context: p.context), transactions: TransactionRepository(context: p.context),
                     backup: BackupService(context: p.context, storage: storage), statements: StatementRepository(context: p.context))
    }

    private func count<T: PersistentModel>(_ s: Store, _ type: T.Type) throws -> Int { try s.context.fetchCount(FetchDescriptor<T>()) }

    private let zelleText = ["Zelle", "You sent", "$125.00", "to Maya Patel", "Dec 9, 2026", "Completed", "Confirmation # ZL7Q2K9M"]

    /// Vision-style fragments (origin bottom-left) for evenly spaced lines; `hero` is drawn larger.
    private func fragments(_ texts: [String], hero: Int? = 2) -> [OCRFragment] {
        texts.enumerated().map { i, t in
            OCRFragment(text: t, minX: 0.08, midY: 1 - (Double(i) + 0.5) / Double(texts.count), height: i == hero ? 0.05 : 0.02)
        }
    }

    private func review(_ texts: [String], hero: Int? = 2) -> CaptureReview {
        let lines = ScreenshotLineAssembler.lines(from: fragments(texts, hero: hero))
        let x = ScreenshotExtractor.extract(lines: lines, defaultCurrency: "USD", now: now, calendar: cal)
        return CaptureReview.make(x, defaultCurrency: "USD", now: now, calendar: cal)
    }

    /// A phone-sized PNG drawn in code; `seed` moves a block so each image has its own bytes.
    private func png(_ seed: Int, width: CGFloat = 390, height: CGFloat = 844) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).pngData { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.black.setFill()
            ctx.fill(CGRect(x: CGFloat(20 + seed % 200), y: CGFloat(40 + (seed * 37) % 600), width: 120, height: 30))
        }
    }

    private func center(_ recognizer: ScreenshotFakeRecognizer) -> ScreenshotImportCenter {
        ScreenshotImportCenter(recognizer: recognizer)
    }

    private var settings: ScreenshotImportCenter.Settings { .init(defaultCurrency: "USD", calendar: cal) }

    private func waitUntilRead(_ c: ScreenshotImportCenter, timeout: TimeInterval = 30) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while c.isReading && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertFalse(c.isReading, "reading finished")
    }

    // MARK: Batch reading

    func testBatchesOfOneTenAndTwentyAreReadTwoAtATimeAndSaveNothing() async throws {
        for size in [1, 10, 20] {
            let s = try makeStore()
            let probe = ScreenshotReadProbe()
            let c = center(ScreenshotFakeRecognizer(fragments: fragments(zelleText), delayNanoseconds: 5_000_000, probe: probe))
            let skipped = c.add((0..<size).map { InMemoryScreenshotSource(data: png($0)) }, settings: settings,
                                lookup: StoreCaptureLookup(context: s.context, suggester: HeuristicCategorySuggestionService()))
            XCTAssertEqual(skipped, 0)
            XCTAssertTrue(c.isReading)
            try await waitUntilRead(c)
            XCTAssertEqual(c.items.count, size)
            XCTAssertEqual(c.items.filter { $0.phase == .ready }.count, size, "batch of \(size)")
            XCTAssertEqual(c.items.map(\.position), Array(1...size), "the order the user picked")
            let peak = await probe.peak
            XCTAssertLessThanOrEqual(peak, ScreenshotImportCenter.maximumConcurrentReads, "never more than two images at once")
            XCTAssertEqual(try count(s, MoneyTransaction.self), 0, "reading saves nothing")
            XCTAssertEqual(try count(s, InboxDraft.self), 0)
            XCTAssertEqual(try count(s, Receipt.self), 0)
            XCTAssertEqual(c.items.first?.review?.draft.amountMinorUnits, 12_500)
            XCTAssertNotNil(c.items.first?.previewJPEG, "kept in memory for the review")
        }
    }

    func testAtMostTwentyAreReadFromOnePick() async throws {
        let c = center(ScreenshotFakeRecognizer(fragments: fragments(zelleText)))
        let skipped = c.add((0..<25).map { InMemoryScreenshotSource(data: png($0)) }, settings: settings, lookup: nil)
        XCTAssertEqual(skipped, 5)
        XCTAssertEqual(c.items.count, ScreenshotImportCenter.maximumPerImport)
        try await waitUntilRead(c)
    }

    func testStopKeepsFinishedResultsAndUnfinishedOnesCanBeReadAgain() async throws {
        let c = center(ScreenshotFakeRecognizer(fragments: fragments(zelleText), delayNanoseconds: 300_000_000))
        c.add((0..<6).map { InMemoryScreenshotSource(data: png($0)) }, settings: settings, lookup: nil)
        try await Task.sleep(nanoseconds: 50_000_000)
        c.cancel()
        XCTAssertFalse(c.isReading)
        XCTAssertTrue(c.items.allSatisfy { $0.phase == .failed(.cancelled) || $0.phase == .ready })
        XCTAssertFalse(c.items.contains { if case .recorded = $0.phase { return true } else { return false } }, "stopping never records")
        let first = try XCTUnwrap(c.items.first { $0.phase == .failed(.cancelled) })
        c.retry(first.id)
        try await waitUntilRead(c)
        XCTAssertEqual(c.item(first.id)?.phase, .ready, "read again from the same picked image")
    }

    func testBadImagesFailOnTheirOwnAndGoodResultsAreKept() async throws {
        let c = center(ScreenshotFakeRecognizer(fragments: fragments(zelleText)))
        let sources: [any ScreenshotImageSource] = [
            InMemoryScreenshotSource(data: png(1)),
            InMemoryScreenshotSource(data: Data("not an image".utf8)),
            InMemoryScreenshotSource(data: Data(count: ScreenshotProcessor.maximumImageBytes + 1)),
            InMemoryScreenshotSource(data: Data()),
            ScreenshotUnavailableSource(),
        ]
        c.add(sources, settings: settings, lookup: nil)
        try await waitUntilRead(c)
        XCTAssertEqual(c.items.map(\.phase), [.ready, .failed(.notAnImage), .failed(.tooLarge), .failed(.notAnImage), .failed(.couldNotLoad)])
        XCTAssertTrue(ScreenshotImportFailure.couldNotLoad.canRetry)
        XCTAssertFalse(ScreenshotImportFailure.tooLarge.canRetry, "the same file would fail again")
        for failure in [ScreenshotImportFailure.couldNotLoad, .tooLarge, .notAnImage, .noText, .readFailed, .cancelled] {
            XCTAssertFalse(failure.message.isEmpty)
        }
    }

    func testAnImageWithNoTextSaysSo() async throws {
        let c = center(ScreenshotFakeRecognizer(fragments: [], findsNoText: true))
        c.add([InMemoryScreenshotSource(data: png(3))], settings: settings, lookup: nil)
        try await waitUntilRead(c)
        XCTAssertEqual(c.items.first?.phase, .failed(.noText))
    }

    func testTheSameFilePickedTwiceIsFlaggedNotDropped() async throws {
        let s = try makeStore()
        let c = center(ScreenshotFakeRecognizer(fragments: fragments(zelleText)))
        let image = png(7)
        c.add([InMemoryScreenshotSource(data: image), InMemoryScreenshotSource(data: image)], settings: settings,
              lookup: StoreCaptureLookup(context: s.context, suggester: HeuristicCategorySuggestionService()))
        try await waitUntilRead(c)
        XCTAssertEqual(c.items.count, 2, "a legitimate repeat is never suppressed")
        let flagged = c.items.filter { $0.review?.duplicates.sameFileAs != nil }
        XCTAssertEqual(flagged.count, 1)
        XCTAssertTrue(flagged.first?.review?.hasUnreviewedDuplicate == true)
    }

    func testAnExistingTransactionIsOfferedAsAPossibleMatch() async throws {
        let s = try makeStore()
        let existing = TransactionRecord(transactionDate: at(12, 9), amountMinorUnits: 12_500, currencyCode: "USD", merchant: "Maya Patel",
                                         title: "Maya Patel", transactionType: .expense)
        s.context.insert(MoneyTransaction(record: existing))
        try s.context.save()
        let c = center(ScreenshotFakeRecognizer(fragments: fragments(zelleText)))
        c.add([InMemoryScreenshotSource(data: png(9))], settings: settings,
              lookup: StoreCaptureLookup(context: s.context, suggester: HeuristicCategorySuggestionService()))
        try await waitUntilRead(c)
        let r = try XCTUnwrap(c.items.first?.review)
        XCTAssertEqual(r.duplicates.transactionMatches.map(\.transactionId), [existing.id])
        XCTAssertFalse(r.canRecord, "compared first")
        XCTAssertEqual(try count(s, MoneyTransaction.self), 1, "nothing merged, changed or added")
        let snap = FinancialInboxService.snapshot(try FinancialInboxLoader.input(
            context: s.context, documents: [], readingMessage: nil, dismissed: [], statementRepository: s.statements, now: now, calendar: cal,
            screenshots: c.items))
        XCTAssertEqual(snap.items.first { $0.source == .screenshot }?.status, .possibleMatch)
        c.markAlreadyRecorded(c.items[0].id)
        XCTAssertEqual(c.items.first?.phase, .alreadyRecorded)
        XCTAssertNil(c.items.first?.previewJPEG, "the image is let go")
    }

    func testTheRowsOfAListAreRecordedTogetherAndTheScreenshotIsDoneWithItsLastRow() async throws {
        let s = try makeStore()
        let existing = TransactionRecord(transactionDate: at(12, 9), amountMinorUnits: 1_200, currencyCode: "USD", merchant: "City Parking",
                                         title: "City Parking", transactionType: .expense)
        s.context.insert(MoneyTransaction(record: existing))
        try s.context.save()
        let list = ["Dec 9, 2026", "Blue Kettle  $4.50", "City Parking  $12.00", "Grocer  $30.00"]
        let c = center(ScreenshotFakeRecognizer(fragments: fragments(list, hero: nil)))
        c.add([InMemoryScreenshotSource(data: png(11))], settings: settings,
              lookup: StoreCaptureLookup(context: s.context, suggester: HeuristicCategorySuggestionService()))
        try await waitUntilRead(c)
        let id = try XCTUnwrap(c.items.first?.id)
        var b = try XCTUnwrap(c.rowBatch(for: id))
        XCTAssertEqual(b.entries.map(\.willBeRecorded), [true, false, true], "the one already recorded stays off")
        XCTAssertEqual(try count(s, MoneyTransaction.self), 1, "opening the list saves nothing")
        let result = CaptureActions.record(b, transactions: s.transactions, receipts: s.receipts, categoryKinds: [:], now: now)
        c.markRowsRecorded(id, rows: result.recorded)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 3)
        XCTAssertEqual(c.item(id)?.phase, .ready, "one row is still open")
        b = try XCTUnwrap(c.rowBatch(for: id))
        XCTAssertEqual(b.entries.map(\.row.name), ["City Parking"])
        c.markRowsFinished(id)
        guard case .recorded = c.item(id)?.phase else { return XCTFail("the screenshot is done") }
    }

    func testTheSessionListIsForgottenOnDeleteAll() async throws {
        let c = center(ScreenshotFakeRecognizer(fragments: fragments(zelleText)))
        c.add([InMemoryScreenshotSource(data: png(1))], settings: settings, lookup: nil)
        try await waitUntilRead(c)
        let version = c.version
        c.clear()
        XCTAssertTrue(c.items.isEmpty)
        XCTAssertNotEqual(c.version, version, "the inbox refreshes")
        XCTAssertNil(c.next(after: nil))
    }

    // MARK: Saving (only after the user confirms)

    func testRecordingSavesOneScreenshotTransactionThroughTheRepository() throws {
        let s = try makeStore()
        var r = review(zelleText)
        XCTAssertThrowsError(try CaptureActions.record(r, image: nil, fingerprint: nil, transactions: s.transactions, receipts: s.receipts,
                                                          categoryKinds: [:], now: now), "refused while the type and currency wait")
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)
        r.setEvent(.expense)
        r.confirmCurrency()
        let kinds = try ReferenceDataRepository(context: s.context).categoryKinds()
        let saved = try CaptureActions.record(r, image: nil, fingerprint: nil, transactions: s.transactions, receipts: s.receipts,
                                                 categoryKinds: kinds, now: now)
        let stored = try XCTUnwrap(try s.transactions.fetch(id: saved.id)).record
        XCTAssertEqual(stored.amountMinorUnits, 12_500)
        XCTAssertEqual(stored.currencyCode, "USD")
        XCTAssertEqual(stored.source, .screenshot)
        XCTAssertEqual(stored.transactionType, .expense)
        XCTAssertNil(stored.receiptId, "the screenshot isn't kept unless chosen")
        XCTAssertEqual(try count(s, MoneyTransaction.self), 1)
        XCTAssertEqual(try count(s, Receipt.self), 0)
    }

    func testAKeptScreenshotIsStoredWithoutItsTextOrMetadata() throws {
        let s = try makeStore()
        var r = review(zelleText)
        r.setEvent(.expense)
        r.confirmCurrency()
        r.keepImage = true
        let normalized = try XCTUnwrap(ImageNormalizer.normalize(png(2)))
        let saved = try CaptureActions.record(r, image: normalized.jpeg, fingerprint: "dhash:00ff00ff00ff00ff", transactions: s.transactions,
                                                 receipts: s.receipts, categoryKinds: [:], now: now)
        let stored = try XCTUnwrap(try s.transactions.fetch(id: saved.id)).record
        let receiptId = try XCTUnwrap(stored.receiptId)
        let receipt = try XCTUnwrap(try s.receipts.fetch(id: receiptId))
        XCTAssertNil(receipt.extractedText, "the text read from it isn't kept")
        XCTAssertEqual(stored.source, .screenshot)
        let bytes = try XCTUnwrap(s.storage.loadData(relativePath: receipt.imageRelativePath))
        let source = try XCTUnwrap(CGImageSourceCreateWithData(bytes as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary], "no location")
    }

    func testAPendingPaymentNeverReachesTheStoreUntilTheUserSaysItWentThrough() throws {
        let s = try makeStore()
        var r = review(["Remitly", "Your transfer is on the way", "Amount sent", "$300.00", "Transfer fee $3.99", "Total $303.99",
                        "Recipient receives ₹24,880.00", "Dec 10, 2026"], hero: 3)
        XCTAssertThrowsError(try CaptureActions.saveToInbox(r, drafts: s.drafts, now: now), "a payment to someone needs a type first")
        r.setEvent(.expense)
        XCTAssertThrowsError(try CaptureActions.record(r, image: nil, fingerprint: nil, transactions: s.transactions, receipts: s.receipts,
                                                          categoryKinds: [:], now: now), "pending is never recorded")
        XCTAssertThrowsError(try CaptureActions.saveToInbox(r, drafts: s.drafts, now: now),
                             "a draft has no status column, so a pending payment can't wait there")
        XCTAssertEqual(try count(s, InboxDraft.self), 0)

        r.setStatus(.completed)
        let draft = try CaptureActions.saveToInbox(r, drafts: s.drafts, now: now)
        XCTAssertEqual(draft.source, .screenshot)
        XCTAssertEqual(draft.amountMinorUnits, 30_399)
        XCTAssertTrue(draft.notes.isEmpty, "no status text is written into notes")
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0, "drafts are never counted")
        let stored = try XCTUnwrap(try s.context.fetch(FetchDescriptor<InboxDraft>()).first)
        XCTAssertEqual(stored.sourceRaw, "screenshot", "the schema 9 String column, no schema change")
        let snap = FinancialInboxService.snapshot(try FinancialInboxLoader.input(
            context: s.context, documents: [], readingMessage: nil, dismissed: [], statementRepository: s.statements, now: now, calendar: cal))
        let item = try XCTUnwrap(snap.items.first)
        XCTAssertEqual(item.source, .draft)
        XCTAssertTrue(item.fromScreenshot)
        XCTAssertEqual(item.status, .readyForReview)
        XCTAssertEqual(FinancialInboxService.filter(snap.items, filter: .screenshots, search: "").count, 1)

        // A backup whose draft notes look like a status restores as an ordinary unfinished entry.
        var payload = try s.backup.makePayload(now: now)
        payload.drafts?.drafts[0].notes = "Pending when captured from a screenshot. Check that it went through before finishing."
        let target = try makeStore()
        try target.backup.restore(try BackupService.decode(try BackupService.encode(payload)))
        let restored = FinancialInboxService.snapshot(try FinancialInboxLoader.input(
            context: target.context, documents: [], readingMessage: nil, dismissed: [], statementRepository: target.statements, now: now,
            calendar: cal))
        XCTAssertEqual(restored.items.first?.status, .readyForReview, "notes are the user's text, never a status")
        XCTAssertEqual(try count(target, MoneyTransaction.self), 0, "restoring never finishes a draft")
    }

    func testFailedPaymentsAndTransfersNeverReachTheStore() throws {
        let s = try makeStore()
        var failed = review(["Paytm", "Payment Failed", "₹2,000", "To Metro Electricity Board", "9 Dec 2026, 6:10 PM"])
        failed.setEvent(.expense)
        XCTAssertThrowsError(try CaptureActions.saveToInbox(failed, drafts: s.drafts, now: now))
        XCTAssertThrowsError(try CaptureActions.record(failed, image: nil, fingerprint: nil, transactions: s.transactions, receipts: s.receipts,
                                                          categoryKinds: [:], now: now))
        var card = review(["Capital One", "Payment received", "Thank you for your payment", "$450.00", "Posted Dec 9, 2026"], hero: 3)
        card.confirmCurrency()
        XCTAssertThrowsError(try CaptureActions.saveToInbox(card, drafts: s.drafts, now: now), "a card payment can't wait as an expense draft")
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)
        XCTAssertEqual(try count(s, InboxDraft.self), 0)
    }

    func testACardPaymentIsRecordedAsATransferToTheCard() throws {
        let s = try makeStore()
        let checking = PaymentMethod(name: "Synthetic Checking", type: .bankTransfer, lastFourDigits: "3311")
        let card = PaymentMethod(name: "Synthetic Card", type: .creditCard, lastFourDigits: "4417")
        s.context.insert(checking)
        s.context.insert(card)
        try s.context.save()
        var r = review(["Capital One", "Payment received", "Thank you for your payment", "$450.00", "Posted Dec 9, 2026", "From checking ••••3311",
                        "Card ••••4417"], hero: 3)
        r.suggestPaymentMethods(try StoreCaptureLookup(context: s.context, suggester: HeuristicCategorySuggestionService()).paymentMethods())
        r.draft.paymentMethodId = checking.id
        r.confirmCurrency()
        let saved = try CaptureActions.record(r, image: nil, fingerprint: nil, transactions: s.transactions, receipts: s.receipts,
                                                 categoryKinds: [:], now: now)
        XCTAssertEqual(saved.transactionType, .transfer, "not an expense, so spending isn't counted twice")
        XCTAssertEqual(saved.transferDestinationPaymentMethodId, card.id)
        XCTAssertEqual(saved.paymentMethodId, checking.id)
    }

    func testAttachingToAnExistingTransactionChangesNothingElse() throws {
        let s = try makeStore()
        let existing = TransactionRecord(transactionDate: at(12, 9), amountMinorUnits: 12_500, currencyCode: "USD", merchant: "Maya Patel",
                                         title: "Maya Patel", transactionType: .expense)
        s.context.insert(MoneyTransaction(record: existing))
        try s.context.save()
        let jpeg = try XCTUnwrap(ImageNormalizer.normalize(png(4))).jpeg
        try CaptureActions.attach(image: jpeg, fingerprint: nil, to: existing.id, receipts: s.receipts, now: now)
        let stored = try XCTUnwrap(try s.transactions.fetch(id: existing.id)).record
        XCTAssertNotNil(stored.receiptId)
        XCTAssertEqual(stored.amountMinorUnits, 12_500)
        XCTAssertEqual(stored.title, "Maya Patel")
        XCTAssertThrowsError(try CaptureActions.attach(image: jpeg, fingerprint: nil, to: existing.id, receipts: s.receipts, now: now),
                             "a transaction holds one image")
    }

    // MARK: Backup, restore and Delete All

    func testScreenshotDraftsAndTransactionsSurviveBackupAndRestore() throws {
        let s = try makeStore()
        var r = review(zelleText)
        r.setEvent(.expense)
        r.confirmCurrency()
        let saved = try CaptureActions.record(r, image: nil, fingerprint: nil, transactions: s.transactions, receipts: s.receipts,
                                                 categoryKinds: [:], now: now)
        var pending = review(zelleText)
        pending.setEvent(.income)
        let draft = try CaptureActions.saveToInbox(pending, drafts: s.drafts, now: now)
        let payload = try BackupService.decode(try BackupService.encode(try s.backup.makePayload(now: now)))
        XCTAssertEqual(payload.schemaVersion, 1, "the backup format is unchanged")
        XCTAssertEqual(payload.drafts?.drafts.first?.source, .screenshot)
        XCTAssertEqual(payload.transactions.first { $0.id == saved.id }?.source, .screenshot)

        let target = try makeStore()
        try target.backup.restore(payload)
        XCTAssertEqual(try target.drafts.draft(id: draft.id)?.source, .screenshot)
        XCTAssertEqual(try target.transactions.fetch(id: saved.id)?.record.source, .screenshot)
        XCTAssertEqual(try count(target, MoneyTransaction.self), 1, "the draft didn't become a transaction")
    }

    func testDeleteAllRemovesScreenshotDraftsAndKeptImages() throws {
        let s = try makeStore()
        var r = review(zelleText)
        r.setEvent(.expense)
        r.confirmCurrency()
        r.keepImage = true
        _ = try CaptureActions.record(r, image: try XCTUnwrap(ImageNormalizer.normalize(png(5))).jpeg, fingerprint: nil,
                                         transactions: s.transactions, receipts: s.receipts, categoryKinds: [:], now: now)
        _ = try CaptureActions.saveToInbox(r, drafts: s.drafts, now: now)
        let result = try s.backup.deleteAllData()
        XCTAssertTrue(result.isComplete)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)
        XCTAssertEqual(try count(s, InboxDraft.self), 0)
        XCTAssertEqual(try count(s, Receipt.self), 0)
        XCTAssertEqual(try s.storage.orphanedPaths(referenced: []).count, 0)
    }

    // MARK: Lookups

    func testTheStoreIsReadOnlyAroundTheScreenshotsDate() throws {
        let s = try makeStore()
        for (m, d) in [(12, 1), (12, 8), (12, 9), (12, 10), (11, 1)] {
            s.context.insert(MoneyTransaction(record: TransactionRecord(transactionDate: at(m, d), amountMinorUnits: 100, title: "Synthetic",
                                                                        transactionType: .expense)))
        }
        try s.context.save()
        let lookup = StoreCaptureLookup(context: s.context, suggester: HeuristicCategorySuggestionService())
        let near = try lookup.transactions(around: at(12, 9), radiusDays: 1, calendar: cal)
        XCTAssertEqual(near.count, 3, "8, 9 and 10 December only")
    }

    // MARK: Performance (bounds catch a pathological regression, not a tuning target)

    /// Matching a screenshot against 1,000, 10,000 and 50,000 synthetic transactions (more than the
    /// date window the app fetches). Reports timings as "ScreenshotPerf".
    func testDuplicateMatchingWithLargeHistories() throws {
        var r = review(zelleText)
        r.setEvent(.expense)
        for size in [1_000, 10_000, 50_000] {
            let records = (0..<size).map { i in
                TransactionRecord(transactionDate: cal.date(byAdding: .minute, value: -i * 13, to: now)!, amountMinorUnits: Int64(100 + i % 5_000),
                                  currencyCode: "USD", merchant: "Synthetic Merchant \(i % 300)", title: "Synthetic \(i)", transactionType: .expense)
            }
            let start = Date()
            let matches = CaptureDuplicateFinder.transactionMatches(for: r, amount: 12_500, currency: "USD", date: at(12, 9), candidates: records,
                                                                       calendar: cal)
            let elapsed = Date().timeIntervalSince(start)
            print("ScreenshotPerf matching transactions=\(size) matches=\(matches.count) seconds=\(String(format: "%.3f", elapsed))")
            XCTAssertLessThanOrEqual(matches.count, CaptureDuplicateFinder.maximumSuggestions)
            XCTAssertLessThan(elapsed, 20, "matching against \(size) transactions")
        }
    }

    /// The largest screen the rules accept: 2,000 fragments become at most 400 lines.
    func testReadingAFullScreenIsBounded() {
        let texts = (0..<2_000).map { i in i % 7 == 0 ? "Item \(i)  $\(i % 90).\(String(format: "%02d", i % 100))" : "Synthetic line \(i) Dec 9, 2026" }
        let frags = texts.enumerated().map { i, t in OCRFragment(text: t, minX: 0.1, midY: 1 - Double(i) / 2_000, height: 0.0004) }
        let start = Date()
        let lines = ScreenshotLineAssembler.lines(from: frags)
        let x = ScreenshotExtractor.extract(lines: lines, defaultCurrency: "USD", now: now, calendar: cal)
        let elapsed = Date().timeIntervalSince(start)
        print("ScreenshotPerf extraction lines=\(lines.count) seconds=\(String(format: "%.3f", elapsed))")
        XCTAssertLessThanOrEqual(x.lineCount, ScreenshotLineAssembler.maximumLines)
        XCTAssertLessThanOrEqual(x.rows.count, ScreenshotExtractor.maximumRows)
        XCTAssertLessThan(elapsed, 10)
    }
}
