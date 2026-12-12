import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Momentum Phase 5 (Tally Financial Inbox) against a real SwiftData store: receipts saved for later
/// and recorded, attached or discarded exactly once; drafts (schema 9.0.0) saved, finished, undone
/// and discarded; the inbox read from the store and the session's files without writing anything;
/// statements counted once; duplicates and "Not a duplicate"; backup and restore; Delete All Data;
/// the V8 to V9 migration; Tally Confidence, Daily and Rings; and timing with large synthetic data.
/// Synthetic data only.
@MainActor
final class FinancialInboxIntegrationTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var roots: [URL] = []
    private var suites: [String] = []

    override func tearDown() async throws {
        for r in roots { try? FileManager.default.removeItem(at: r) }
        for s in suites { UserDefaults(suiteName: s)?.removePersistentDomain(forName: s) }
        roots = []
        suites = []
    }

    private func at(_ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }
    private var now: Date { at(12, 10, 21) }

    private struct InboxStore {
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
    private func makeStore() throws -> InboxStore {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let root = FileManager.default.temporaryDirectory.appending(path: "FinancialInbox-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(root)
        let storage = ReceiptStorageService(rootURL: root)
        return InboxStore(persistence: p, storage: storage, receipts: ReceiptRepository(context: p.context, storage: storage),
                          drafts: InboxDraftRepository(context: p.context), transactions: TransactionRepository(context: p.context),
                          backup: BackupService(context: p.context, storage: storage), statements: StatementRepository(context: p.context))
    }

    private func receiptImport(merchant: String = "Synthetic Cafe", total: Int64? = 549, date: Date? = nil, text: Bool = true,
                               fingerprint: String? = nil) -> ReceiptImport {
        let parsed = ParsedReceipt(merchant: ParsedValue(value: merchant, confidence: .high),
                                   date: ParsedValue(value: date ?? at(12, 9), confidence: .high),
                                   total: total.map { ParsedValue(value: $0, confidence: .high) },
                                   currencyCode: ParsedValue(value: "USD", confidence: .high))
        return ReceiptImport(jpegData: Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02]), fingerprint: fingerprint,
                             recognizedText: text ? "\(merchant.uppercased())\nTOTAL 5.49" : nil, parsed: text ? parsed : nil)
    }

    private func form(_ amount: String = "5.49", merchant: String = "Synthetic Cafe", date: Date? = nil) -> TransactionDraft {
        var d = TransactionDraft(currencyCode: "USD", date: date ?? at(12, 9))
        d.amountText = amount
        d.merchant = merchant
        return d
    }

    @discardableResult
    private func add(_ s: InboxStore, _ amount: Int64 = 549, on date: Date? = nil, merchant: String = "Synthetic Cafe",
                     method: UUID? = nil, refund: Bool = false, receipt: UUID? = nil) throws -> TransactionRecord {
        let r = TransactionRecord(transactionDate: date ?? at(12, 9), amountMinorUnits: amount, currencyCode: "USD", merchant: merchant,
                                  title: merchant, transactionType: .expense, paymentMethodId: method, receiptId: receipt, isRefund: refund)
        s.context.insert(MoneyTransaction(record: r))
        try s.context.save()
        return r
    }

    private func kinds(_ s: InboxStore) throws -> [UUID: CategoryKind] { try ReferenceDataRepository(context: s.context).categoryKinds() }

    private func snapshot(_ s: InboxStore, documents: [ImportedDocument] = [], reading: String? = nil,
                          dismissed: Set<String> = []) throws -> FinancialInboxSnapshot {
        FinancialInboxService.snapshot(try FinancialInboxLoader.input(context: s.context, documents: documents, readingMessage: reading,
                                                                     dismissed: dismissed, statementRepository: s.statements, now: now, calendar: cal))
    }

    private func count<T: PersistentModel>(_ s: InboxStore, _ type: T.Type) throws -> Int { try s.context.fetchCount(FetchDescriptor<T>()) }

    private func dismissals() throws -> FinancialInboxDismissals {
        let name = "FinancialInboxIntegration-\(UUID().uuidString)"
        suites.append(name)
        return FinancialInboxDismissals(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
    }

    // MARK: Opening the inbox writes nothing

    func testOpeningTheInboxCreatesNothing() throws {
        let s = try makeStore()
        try add(s)
        _ = try s.receipts.savePending(receiptImport())
        try s.drafts.saveDraft(form(), replacing: nil, now: now)
        let before = (try count(s, MoneyTransaction.self), try count(s, Receipt.self), try count(s, InboxDraft.self))
        s.context.processPendingChanges()
        XCTAssertFalse(s.context.hasChanges)
        for _ in 0..<3 { _ = try snapshot(s) }
        XCTAssertFalse(s.context.hasChanges, "reading the inbox leaves nothing to save")
        XCTAssertEqual(try count(s, MoneyTransaction.self), before.0)
        XCTAssertEqual(try count(s, Receipt.self), before.1)
        XCTAssertEqual(try count(s, InboxDraft.self), before.2)
    }

    func testEmptyStoreIsCaughtUp() throws {
        let s = try makeStore()
        let snap = try snapshot(s)
        XCTAssertTrue(snap.items.isEmpty)
        XCTAssertEqual(snap.summary.headline, "You're all caught up.")
    }

    // MARK: Receipts: capture now, review later, record once

    func testReceiptSavedForLaterPersistsWithoutATransaction() throws {
        let s = try makeStore()
        let id = try s.receipts.savePending(receiptImport())
        let stored = try XCTUnwrap(try s.receipts.fetch(id: id))
        XCTAssertEqual(stored.reviewStatus, .pending)
        XCTAssertEqual(stored.extractedTotalMinorUnits, 549)
        XCTAssertTrue(s.storage.fileExists(relativePath: stored.imageRelativePath), "the image is kept in protected storage")
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0, "nothing is counted until it is reviewed")
        let item = try XCTUnwrap(try snapshot(s).items.first)
        XCTAssertEqual(item.reference, .receipt(id))
        XCTAssertEqual(item.status, .readyForReview)
        XCTAssertEqual(item.amountMinorUnits, 549)

        // Still there after TallySeam is closed and opened again (a new context on the same store).
        let reopened = ModelContext(s.persistence.context.container)
        XCTAssertEqual(try reopened.fetchCount(FetchDescriptor<Receipt>()), 1)
    }

    func testRecordingAPendingReceiptSavesOnceAndLeavesTheInbox() throws {
        let s = try makeStore()
        let id = try s.receipts.savePending(receiptImport())
        let record = try s.receipts.record(receiptId: id, from: form(), categoryKinds: try kinds(s))
        XCTAssertEqual(record.receiptId, id)
        XCTAssertEqual(record.amountMinorUnits, 549, "the amount the user confirmed")
        XCTAssertEqual(try s.receipts.fetch(id: id)?.reviewStatus, .reviewed)
        XCTAssertTrue(try snapshot(s).items.isEmpty, "recorded only after the verified save")
        XCTAssertThrowsError(try s.receipts.record(receiptId: id, from: form(), categoryKinds: try kinds(s))) {
            XCTAssertEqual($0 as? RepositoryError, .receiptAlreadyRecorded)
        }
        XCTAssertEqual(try count(s, MoneyTransaction.self), 1, "a second tap never records it twice")
    }

    func testAFailedRecordLeavesTheReceiptPending() throws {
        let s = try makeStore()
        let id = try s.receipts.savePending(receiptImport())
        XCTAssertThrowsError(try s.receipts.record(receiptId: id, from: form(""), categoryKinds: try kinds(s)))
        XCTAssertEqual(try s.receipts.fetch(id: id)?.reviewStatus, .pending)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)
        XCTAssertEqual(try snapshot(s).items.count, 1, "still waiting, nothing marked done")
    }

    func testPendingReceiptSuggestsAnExistingExpenseAndAttachesWithoutChangingIt() throws {
        let s = try makeStore()
        let existing = try add(s, 549, on: at(12, 9, 8))
        let euro = TransactionRecord(transactionDate: at(12, 9), amountMinorUnits: 549, currencyCode: "EUR", merchant: "Synthetic Cafe",
                                     title: "Synthetic Cafe", transactionType: .expense)
        s.context.insert(MoneyTransaction(record: euro))
        try s.context.save()
        let id = try s.receipts.savePending(receiptImport())
        let item = try XCTUnwrap(try snapshot(s).items.first)
        XCTAssertEqual(item.status, .possibleMatch)
        XCTAssertEqual(item.matches.map(\.transactionId), [existing.id], "never a match in another currency")

        try s.receipts.attach(receiptId: id, toTransaction: existing.id, now: now)
        let after = try XCTUnwrap(try s.transactions.fetch(id: existing.id)?.record)
        XCTAssertEqual(after.receiptId, id)
        XCTAssertEqual(after.amountMinorUnits, existing.amountMinorUnits, "the user's amount is never overwritten")
        XCTAssertEqual(after.transactionDate, existing.transactionDate)
        XCTAssertEqual(after.title, existing.title)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 2, "attaching creates nothing")
        XCTAssertTrue(try snapshot(s).items.isEmpty)
        XCTAssertThrowsError(try s.receipts.attach(receiptId: id, toTransaction: euro.id)) { XCTAssertEqual($0 as? RepositoryError, .receiptAlreadyRecorded) }
    }

    func testAttachingToATransactionThatHasAReceiptIsRefused() throws {
        let s = try makeStore()
        let first = try s.receipts.savePending(receiptImport())
        let t = try add(s, receipt: first)
        let second = try s.receipts.savePending(receiptImport(merchant: "Synthetic Bakery"))
        XCTAssertThrowsError(try s.receipts.attach(receiptId: second, toTransaction: t.id)) { XCTAssertEqual($0 as? RepositoryError, .receiptAlreadyAttached) }
        XCTAssertEqual(try s.receipts.fetch(id: second)?.reviewStatus, .pending)
    }

    func testDiscardingRemovesOnlyTheReceipt() throws {
        let s = try makeStore()
        let t = try add(s)
        let id = try s.receipts.savePending(receiptImport())
        let path = try XCTUnwrap(try s.receipts.fetch(id: id)?.imageRelativePath)
        try s.receipts.discardUnattached(receiptId: id)
        XCTAssertNil(try s.receipts.fetch(id: id))
        XCTAssertFalse(s.storage.fileExists(relativePath: path), "no unprotected copy is left behind")
        XCTAssertNotNil(try s.transactions.fetch(id: t.id), "discarding never deletes a transaction")
        let attached = try s.receipts.savePending(receiptImport())
        try add(s, 700, receipt: attached)
        XCTAssertThrowsError(try s.receipts.discardUnattached(receiptId: attached), "an attached receipt can't be discarded here")
    }

    func testDeletedTransactionBringsItsReceiptBackWithoutTrustingTheOldStatus() throws {
        let s = try makeStore()
        let record = try s.receipts.saveNewTransaction(from: form(), receipt: receiptImport(), categoryKinds: try kinds(s))
        XCTAssertTrue(try snapshot(s).items.isEmpty)
        try s.transactions.delete(id: record.id)
        let item = try XCTUnwrap(try snapshot(s).items.first)
        XCTAssertEqual(item.source, .receipt)
        XCTAssertTrue(item.notes.contains { $0.contains("since been deleted") })
        XCTAssertNotEqual(item.status, .recorded)
    }

    func testUnattachedReceiptCleanupNeverDeletesReceiptsSavedForLater() throws {
        let s = try makeStore()
        let pending = try s.receipts.savePending(receiptImport())
        let record = try s.receipts.saveNewTransaction(from: form(), receipt: receiptImport(merchant: "Synthetic Bakery"), categoryKinds: try kinds(s))
        try s.transactions.delete(id: record.id)
        XCTAssertEqual(try s.backup.unattachedReceipts().count, 1, "only the reviewed receipt left behind")
        XCTAssertEqual(try s.backup.deleteUnattachedReceipts(), 1)
        XCTAssertNotNil(try s.receipts.fetch(id: pending), "a receipt saved for later is an inbox item, not a leftover")
    }

    func testReceiptWithoutTextIsCapturedAndSameImageIsFlagged() throws {
        let s = try makeStore()
        let fingerprint = ImageFingerprint.string(0xAAAA_AAAA_AAAA_AAAA)
        _ = try s.receipts.savePending(receiptImport(text: false, fingerprint: fingerprint))
        _ = try s.receipts.savePending(receiptImport(text: false, fingerprint: fingerprint))
        let items = try snapshot(s).items
        XCTAssertEqual(items.map(\.status), [.captured, .captured])
        XCTAssertTrue(items.allSatisfy { $0.notes.contains("This image looks like one that was already imported.") })
    }

    // MARK: Drafts (schema 9.0.0)

    func testDraftIsNeverCountedUntilConfirmed() throws {
        let s = try makeStore()
        let draft = try s.drafts.saveDraft(form(), replacing: nil, now: now)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)
        let report = TallyConfidenceService().evaluate(try TallyConfidenceLoader.input(context: s.context, period: cal.monthRange(containing: now),
                                                                                       today: now, calendar: cal, currencyCode: "USD"))
        XCTAssertEqual(report.records.totalRecords, 0, "a draft is not a record")
        let summary = FinanceCalculationService().summary(of: try s.transactions.allRecords(), in: cal.monthRange(containing: now), currencyCode: "USD")
        XCTAssertEqual(summary.expenseMinorUnits, 0)
        XCTAssertEqual(summary.transactionCount, 0)
        XCTAssertEqual(try snapshot(s).items.first?.reference, .draft(draft.id))

        let record = try s.drafts.confirmDraft(id: draft.id, as: draft.transactionDraft(now: now), categoryKinds: try kinds(s), now: now)
        XCTAssertEqual(record.amountMinorUnits, 549)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 1)
        XCTAssertEqual(try count(s, InboxDraft.self), 0, "the draft goes in the same save")
        XCTAssertThrowsError(try s.drafts.confirmDraft(id: draft.id, as: draft.transactionDraft(now: now), categoryKinds: try kinds(s), now: now)) {
            XCTAssertEqual($0 as? RepositoryError, .notFound)
        }
        XCTAssertEqual(try count(s, MoneyTransaction.self), 1, "never recorded twice")
    }

    func testInvalidConfirmationKeepsTheDraft() throws {
        let s = try makeStore()
        let draft = try s.drafts.saveDraft(form(""), replacing: nil, now: now)
        XCTAssertThrowsError(try s.drafts.confirmDraft(id: draft.id, as: draft.transactionDraft(now: now), categoryKinds: try kinds(s), now: now))
        XCTAssertEqual(try count(s, InboxDraft.self), 1)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)
    }

    func testUpdatingDiscardingAndTheLimit() throws {
        let s = try makeStore()
        let first = try s.drafts.saveDraft(form("1.00"), replacing: nil, now: now)
        let updated = try s.drafts.saveDraft(form("2.00"), replacing: first.id, now: now.addingTimeInterval(60))
        XCTAssertEqual(updated.id, first.id)
        XCTAssertEqual(updated.createdAt, first.createdAt)
        XCTAssertEqual(try s.drafts.drafts().map(\.amountMinorUnits), [200])
        try s.drafts.discard(id: first.id)
        XCTAssertEqual(try count(s, InboxDraft.self), 0)
        XCTAssertThrowsError(try s.drafts.discard(id: first.id))

        for i in 0..<InboxDraftRecord.maximumDrafts {
            s.context.insert(InboxDraft(record: InboxDraftRecord(createdAt: now, updatedAt: now, type: .expense, amountMinorUnits: Int64(i + 1),
                                                                 currencyCode: "USD", title: "Synthetic \(i)", merchant: "", notes: "", date: now,
                                                                 categoryId: nil, paymentMethodId: nil, isRefund: false, source: .quickCapture)))
        }
        try s.context.save()
        XCTAssertThrowsError(try s.drafts.saveDraft(form(), replacing: nil, now: now)) { XCTAssertEqual($0 as? InboxDraftError, .limitReached) }
        var transfer = form()
        transfer.type = .transfer
        let s2 = try makeStore()
        XCTAssertThrowsError(try s2.drafts.saveDraft(transfer, replacing: nil, now: now)) { XCTAssertEqual($0 as? InboxDraftError, .typeNotAllowed) }
    }

    func testQuickCaptureSavesToTheInboxAndFinishesLater() throws {
        let s = try makeStore()
        let snapshotData = QuickCaptureLoader.Snapshot(records: [], categories: [], methods: [], isComplete: true)
        let capture = QuickCaptureModel(route: .new(.expense), currencyCode: "USD", saver: s.transactions, drafts: s.drafts, calendar: cal, now: now)
        capture.load(snapshotData, now: now)
        XCTAssertTrue(capture.offersSaveToInbox)
        XCTAssertFalse(capture.canSaveToInbox, "nothing typed yet")
        capture.setMerchant("Synthetic Cafe")
        capture.saveToInbox(now: now)
        guard case .savedToInbox(let saved) = capture.phase else { return XCTFail("not saved: \(capture.errorMessage ?? "")") }
        XCTAssertNil(saved.amountMinorUnits, "an amount can be added later")
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)
        capture.saveToInbox(now: now)
        XCTAssertEqual(try count(s, InboxDraft.self), 1, "a second tap saves nothing more")

        let finish = QuickCaptureModel(route: .draft(saved), currencyCode: "USD", saver: s.transactions, drafts: s.drafts, calendar: cal, now: now)
        finish.load(snapshotData, now: now)
        XCTAssertEqual(finish.draft.merchant, "Synthetic Cafe")
        finish.press(.digit(5))
        finish.save(now: now)
        guard case .saved(let record) = finish.phase else { return XCTFail("not saved: \(finish.errorMessage ?? "")") }
        XCTAssertEqual(try count(s, MoneyTransaction.self), 1)
        XCTAssertEqual(try count(s, InboxDraft.self), 0)

        finish.undo { _ in false }
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0, "undo deletes only that transaction")
        XCTAssertEqual(try s.drafts.draft(id: saved.id)?.merchant, "Synthetic Cafe", "and puts the draft back")
        XCTAssertNil(try s.transactions.fetch(id: record.id))
    }

    func testFinishingADraftThatIsGoneSavesNothing() throws {
        let s = try makeStore()
        let saved = try s.drafts.saveDraft(form(), replacing: nil, now: now)
        let finish = QuickCaptureModel(route: .draft(saved), currencyCode: "USD", saver: s.transactions, drafts: s.drafts, calendar: cal, now: now)
        finish.load(QuickCaptureLoader.Snapshot(records: [], categories: [], methods: [], isComplete: true), now: now)
        try s.drafts.discard(id: saved.id)
        finish.save(now: now)
        XCTAssertEqual(finish.phase, .editing)
        XCTAssertNotNil(finish.errorMessage)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0)
    }

    func testStaleCategoryAndPaymentMethodOnADraftAreDropped() throws {
        let s = try makeStore()
        var f = form()
        f.categoryId = UUID()
        f.paymentMethodId = UUID()
        let saved = try s.drafts.saveDraft(f, replacing: nil, now: now)
        let finish = QuickCaptureModel(route: .draft(saved), currencyCode: "USD", saver: s.transactions, drafts: s.drafts, calendar: cal, now: now)
        finish.load(QuickCaptureLoader.Snapshot(records: [], categories: [], methods: [], isComplete: true), now: now)
        XCTAssertNil(finish.draft.categoryId)
        XCTAssertNil(finish.draft.paymentMethodId)
    }

    // MARK: Statements and session files

    private func seedStatement(_ s: InboxStore, statuses: [StatementLineStatus], unread: Int = 0, fingerprint: String = UUID().uuidString) throws -> UUID {
        let account = FinancialAccount(institutionName: "Synthetic Bank", nickname: "Synthetic Checking", accountType: .checking,
                                       lastFourDigits: nil, currencyCode: "USD", linkedPaymentMethodId: nil)
        s.context.insert(account)
        let session = ImportSession(startedAt: at(12, 2))
        s.context.insert(session)
        let statement = ImportedStatement(sessionId: session.id, accountId: account.id, originalFilename: "synthetic-november.pdf",
                                          fingerprint: fingerprint, documentKind: .bankStatement, currencyCode: "USD", importedAt: at(12, 2))
        statement.periodStart = at(11, 1)
        statement.periodEnd = at(11, 30)
        statement.openingBalance = 10_000
        statement.closingBalance = 10_000 - Int64(statuses.count) * 100
        statement.unreadLineCount = unread
        s.context.insert(statement)
        for (i, status) in statuses.enumerated() {
            let line = StatementTransaction(statementId: statement.id, line: ParsedStatementLine(
                page: 1, line: i + 1, transactionDate: at(11, 10), description: "SYNTHETIC SHOP", amountMinorUnits: 100,
                direction: .moneyOut, kind: .purchase, isPending: false, confidence: .high), currencyCode: "USD")
            line.status = status
            if status == .matched || status == .created {
                let t = try add(s, 100, on: at(11, 10), merchant: "Synthetic Shop \(i)")
                line.matchedTransactionId = t.id
            }
            s.context.insert(line)
        }
        try s.context.save()
        return statement.id
    }

    func testStatementWithOpenLinesIsOneItemAndReconciledOnesAreNotShown() throws {
        let s = try makeStore()
        let open = try seedStatement(s, statuses: [.matched, .unmatched, .suggested, .unmatched])
        _ = try seedStatement(s, statuses: [.matched, .matched])
        let snap = try snapshot(s)
        XCTAssertEqual(snap.items.filter { $0.source == .statement }.count, 1)
        let item = try XCTUnwrap(snap.items.first { $0.source == .statement })
        XCTAssertEqual(item.reference, .statement(open))
        XCTAssertEqual(item.openParts, 3)
        XCTAssertEqual(item.status, .possibleMatch, "a suggested line is waiting")
        XCTAssertEqual(snap.summary.actionable, 1)
        XCTAssertEqual(item.detail, "4 transactions read · 1 of 4 reviewed")
    }

    func testDeletedMatchAndUnreadLinesAreNeverHidden() throws {
        let s = try makeStore()
        let id = try seedStatement(s, statuses: [.matched])
        let line = try XCTUnwrap(try s.context.fetch(FetchDescriptor<StatementTransaction>()).first { $0.statementId == id })
        try s.transactions.delete(id: try XCTUnwrap(line.matchedTransactionId))
        XCTAssertEqual(try snapshot(s).items.first?.status, .needsReconciliation)
        let s2 = try makeStore()
        _ = try seedStatement(s2, statuses: [.matched], unread: 2)
        XCTAssertEqual(try snapshot(s2).items.first?.status, .missingInformation)
    }

    func testSessionFilesAppearUntilSavedAndPasswordsAreNeverStored() throws {
        let s = try makeStore()
        let locked = ImportedDocument(filename: "locked.pdf", format: .pdf, byteCount: 10, fingerprint: "lockedprint", content: .needsPassword(Data([1])))
        let failed = ImportedDocument(filename: "broken.xlsx", format: .xlsx, byteCount: 0, fingerprint: "", content: .failed("Synthetic reason"))
        let saved = ImportedDocument(filename: "synthetic-november.pdf", format: .pdf, byteCount: 10, fingerprint: "savedprint", content: .failed("x"))
        _ = try seedStatement(s, statuses: [.matched], fingerprint: "savedprint")
        let snap = try snapshot(s, documents: [locked, failed, saved], reading: "Reading 1 of 1: synthetic.csv")
        let files = snap.items.filter { $0.source == .importedFile && $0.status != .processing }
        XCTAssertEqual(Set(files.map(\.title)), ["locked.pdf", "broken.xlsx"], "a saved statement is never listed twice")
        XCTAssertEqual(snap.items.first?.status, .passwordRequired)
        XCTAssertTrue(snap.items.contains { $0.status == .processing })
        XCTAssertEqual(try count(s, ImportedStatement.self), 1, "listing files saves nothing")
        let json = String(decoding: try BackupService.encode(try s.backup.makePayload(now: now)), as: UTF8.self)
        XCTAssertFalse(json.contains("locked.pdf"), "session files are never backed up")
    }

    // MARK: Duplicates

    func testDuplicatesUseRecentExpensesAndHonourNotADuplicate() throws {
        let s = try makeStore()
        let a = try add(s, 1_250, on: at(12, 8, 9))
        let b = try add(s, 1_250, on: at(12, 8, 18), merchant: "SYNTHETIC CAFE #2")
        try add(s, 1_250, on: at(9, 1, 9))
        try add(s, 1_250, on: at(9, 1, 18))
        try add(s, 1_250, on: at(12, 7), method: UUID())
        try add(s, 1_250, on: at(12, 7), method: UUID())
        let snap = try snapshot(s)
        let pairs = snap.items.filter { $0.source == .possibleDuplicate }
        XCTAssertEqual(pairs.count, 1, "older than 60 days and different cards are left out")
        XCTAssertEqual(pairs.first?.id, InboxDuplicatePair(first: a, second: b).key)
        let store = try dismissals()
        store.dismiss(try XCTUnwrap(pairs.first?.id))
        XCTAssertTrue(try snapshot(s, dismissed: store.all).items.isEmpty)
        XCTAssertEqual(try count(s, MoneyTransaction.self), 6, "Not a duplicate changes no transaction")

        let period = cal.monthRange(containing: now)
        let counted = TallyConfidenceService().evaluate(try TallyConfidenceLoader.input(context: s.context, period: period, today: now,
                                                                                        calendar: cal, currencyCode: "USD"))
        XCTAssertEqual(counted.records.possibleDuplicates, 2)
        let dismissed = TallyConfidenceService().evaluate(try TallyConfidenceLoader.input(context: s.context, period: period, today: now, calendar: cal,
                                                                                          currencyCode: "USD", dismissedDuplicatePairs: store.all))
        XCTAssertEqual(dismissed.records.possibleDuplicates, 0, "Confidence agrees with the inbox")
        XCTAssertEqual(dismissed.aggregate, counted.aggregate, "a dismissal never changes a percentage")
    }

    func testRefundAndPurchaseOnTheSameDayAreNotDuplicates() throws {
        let s = try makeStore()
        try add(s, 1_250, on: at(12, 8))
        try add(s, 1_250, on: at(12, 8), refund: true)
        XCTAssertTrue(try snapshot(s).items.isEmpty)
    }

    // MARK: Backup and Delete All

    func testBackupRoundTripsDraftsAndPendingReceiptsWithoutCreatingTransactions() throws {
        let s = try makeStore()
        let pending = try s.receipts.savePending(receiptImport())
        var f = form()
        let category = try XCTUnwrap(try s.context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.kind == .expense })
        f.categoryId = category.id
        f.paymentMethodId = UUID()   // not on this iPhone and not in the backup
        let draft = try s.drafts.saveDraft(f, replacing: nil, now: now)
        let payload = try BackupService.decode(try BackupService.encode(try s.backup.makePayload(now: now)))
        XCTAssertEqual(payload.drafts?.drafts.map(\.id), [draft.id])
        XCTAssertEqual(payload.schemaVersion, 1)

        let target = try makeStore()
        let summary = try target.backup.restore(payload)
        XCTAssertEqual(summary.draftsAdded, 1)
        XCTAssertEqual(try count(target, MoneyTransaction.self), 0, "restoring drafts or pending receipts creates no transaction")
        let restored = try XCTUnwrap(try target.drafts.draft(id: draft.id))
        XCTAssertNotNil(restored.categoryId, "mapped to this iPhone's category")
        XCTAssertNil(restored.paymentMethodId, "an unknown account is dropped")
        XCTAssertEqual(try target.receipts.fetch(id: pending)?.reviewStatus, .pending)
        XCTAssertEqual(try snapshot(target).items.count, 2)

        let again = try target.backup.restore(payload)
        XCTAssertEqual(again.draftsAdded, 0, "no duplicates on a second restore")
        XCTAssertEqual(try count(target, InboxDraft.self), 1)
    }

    func testRestoredReviewedStatusWithoutATransactionIsNotTrusted() throws {
        let s = try makeStore()
        var p = BackupPayload(exportedAt: now)
        p.receipts = [.init(id: UUID(), importedAt: at(12, 1), extractedText: "SYNTHETIC CAFE", extractedMerchant: "Synthetic Cafe",
                            extractedDate: at(12, 1), extractedTotalMinorUnits: 549, currencyCode: "USD", reviewStatus: "reviewed",
                            imageFingerprint: nil, imageData: nil)]
        try s.backup.restore(p)
        let item = try XCTUnwrap(try snapshot(s).items.first)
        XCTAssertEqual(item.source, .receipt, "a 'reviewed' receipt with no transaction is back in the inbox")
        XCTAssertTrue(item.notes.contains { $0.contains("since been deleted") })
    }

    func testInvalidDraftSectionRefusesTheWholeBackup() throws {
        let s = try makeStore()
        var p = BackupPayload(exportedAt: now)
        p.transactions = [TransactionRecord(transactionDate: now, amountMinorUnits: 1, title: "Synthetic", transactionType: .expense)]
        let bad = InboxDraftRecord(createdAt: now, updatedAt: now, type: .transfer, amountMinorUnits: 100, currencyCode: "USD", title: "Synthetic",
                                   merchant: "", notes: "", date: now, categoryId: nil, paymentMethodId: nil, isRefund: false, source: .quickCapture)
        p.drafts = BackupInboxDraftData(drafts: [bad])
        XCTAssertThrowsError(try s.backup.restore(p))
        XCTAssertEqual(try count(s, MoneyTransaction.self), 0, "nothing is imported")
        var duplicated = BackupInboxDraftData(drafts: [bad, bad])
        duplicated.drafts[0].type = .expense
        duplicated.drafts[1].type = .expense
        XCTAssertThrowsError(try duplicated.validate(), "duplicate ids")
    }

    func testDeleteAllRemovesDraftsAndPendingReceiptsAndReportsFileCleanup() throws {
        let s = try makeStore()
        _ = try s.receipts.savePending(receiptImport())
        try s.drafts.saveDraft(form(), replacing: nil, now: now)
        let result = try s.backup.deleteAllData()
        XCTAssertTrue(result.isComplete)
        XCTAssertEqual(result.message, "All data was deleted.")
        XCTAssertEqual(try count(s, InboxDraft.self), 0)
        XCTAssertEqual(try count(s, Receipt.self), 0)
        XCTAssertEqual(try s.storage.orphanedPaths(referenced: []).count, 0)
        XCTAssertTrue(try snapshot(s).items.isEmpty)
    }

    func testDeleteAllNeverClaimsSuccessWhenFilesRemain() throws {
        let s = try makeStore()
        _ = try s.receipts.savePending(receiptImport())
        let folder = s.storage.rootURL.appending(path: ReceiptStorageService.folderName, directoryHint: .isDirectory)
        try FileManager.default.removeItem(at: folder)
        XCTAssertTrue(FileManager.default.createFile(atPath: folder.path, contents: Data("x".utf8)))
        let result = try s.backup.deleteAllData()
        XCTAssertFalse(result.isComplete)
        XCTAssertNotEqual(result.message, "All data was deleted.")
        XCTAssertEqual(try count(s, Receipt.self), 0, "records are still all gone")
    }

    // MARK: Migration

    func testVersion8StoreMigratesTo9AndKeepsEverything() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "InboxMigration-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        roots.append(folder)
        let url = folder.appending(path: "TallySeam.store")
        let id = UUID(), receiptId = UUID()
        do {
            let schema = Schema(versionedSchema: TallySeamSchemaV8.self)
            let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let context = ModelContext(old)
            context.insert(MoneyTransaction(record: TransactionRecord(id: id, transactionDate: at(12, 1), amountMinorUnits: 4_321, currencyCode: "EUR",
                                                                      title: "Synthetic", transactionType: .expense)))
            let r = Receipt(id: receiptId, imageRelativePath: ReceiptStorageService.relativePath(for: receiptId), importedAt: at(12, 1), imageFingerprint: nil)
            r.reviewStatus = .pending
            context.insert(r)
            context.insert(AppSettings())
            try context.save()
        }
        let migrated = try PersistenceService(storeURL: url)
        XCTAssertEqual(try TransactionRepository(context: migrated.context).fetch(id: id)?.amountMinorUnits, 4_321)
        XCTAssertEqual(try migrated.context.fetchCount(FetchDescriptor<InboxDraft>()), 0, "the new table starts empty")
        let drafts = InboxDraftRepository(context: migrated.context)
        try drafts.saveDraft(form(), replacing: nil, now: now)
        XCTAssertEqual(try drafts.count(), 1)
        let pending = ReceiptReviewStatus.pending.rawValue
        XCTAssertEqual(try migrated.context.fetchCount(FetchDescriptor<Receipt>(predicate: #Predicate { $0.reviewStatusRaw == pending })), 1,
                       "an older pending receipt becomes an inbox item")
    }

    // MARK: Phases 1–4

    func testPendingReceiptsCountInConfidenceAndPointToTheInbox() throws {
        let s = try makeStore()
        for i in 0..<3 { try add(s, Int64(100 + i), on: at(12, 2 + i), merchant: "Synthetic Shop \(i)") }
        _ = try s.receipts.savePending(receiptImport())
        let report = TallyConfidenceService().evaluate(try TallyConfidenceLoader.input(context: s.context, period: cal.monthRange(containing: now),
                                                                                       today: now, calendar: cal, currencyCode: "USD"))
        XCTAssertEqual(report.records.pendingReceipts, 1)
        XCTAssertEqual(report.recommendations.first { $0.kind == .finishReceiptReview }?.destination, .financialInbox)
    }

    func testDraftsAndPendingReceiptsDoNotChangeDailyOrRings() throws {
        let s = try makeStore()
        let reviews = DailyReviewRepository(context: s.context)
        let day = DayKey(year: 2026, month: 12, day: 9)!
        let today = DayKey(now, calendar: cal)
        try add(s, on: at(12, 9))
        try reviews.confirm(.allRecorded, day: day, today: today, calendar: cal, now: now)
        let before = try reviews.summary(for: day, today: today, calendar: cal)
        let ringsBefore = TallyRingsService.snapshot(try TallyRingsLoader.input(context: s.context, dailyReviews: reviews, statementRepository: s.statements,
                                                                               now: now, calendar: cal, firstWeekday: 1, weeklyGoal: 5, preferredCurrency: "USD"))
        try s.drafts.saveDraft(form(date: at(12, 9)), replacing: nil, now: now)
        _ = try s.receipts.savePending(receiptImport(date: at(12, 9)))
        let after = try reviews.summary(for: day, today: today, calendar: cal)
        XCTAssertEqual(after.activity.recordCount, before.activity.recordCount, "a draft is not activity")
        XCTAssertEqual(after.state, before.state, "the reviewed day stays reviewed")
        let ringsAfter = TallyRingsService.snapshot(try TallyRingsLoader.input(context: s.context, dailyReviews: reviews, statementRepository: s.statements,
                                                                              now: now, calendar: cal, firstWeekday: 1, weeklyGoal: 5, preferredCurrency: "USD"))
        XCTAssertEqual(ringsAfter.rings, ringsBefore.rings, "no fourth ring, and the rings don't move")
        XCTAssertEqual(try snapshot(s).items(on: day).count, 2, "the day's inbox items are listed for the review")
    }

    // MARK: Performance

    /// Synthetic histories of 1,000, 10,000 and 50,000 transactions, with receipts waiting, drafts, a
    /// statement and duplicates. Reports timings as "FinancialInboxPerf". The bound is generous: it
    /// catches a pathological regression, not a tuning target.
    func testInboxWithLargeHistories() throws {
        for size in [1_000, 10_000, 50_000] {
            let s = try makeStore()
            for i in 0..<size {
                let date = cal.date(byAdding: .minute, value: -i * 13, to: now)!
                let r = TransactionRecord(transactionDate: date, amountMinorUnits: Int64(100 + i % 5_000), currencyCode: "USD",
                                          merchant: "Synthetic Merchant \(i % 300)", title: "Synthetic \(i)", transactionType: i % 9 == 0 ? .income : .expense)
                s.context.insert(MoneyTransaction(record: r))
            }
            try s.context.save()
            for _ in 0..<50 { _ = try s.receipts.savePending(receiptImport(date: at(12, 9))) }
            for i in 0..<50 { try s.drafts.saveDraft(form("\(i + 1).00"), replacing: nil, now: now) }
            _ = try seedStatement(s, statuses: Array(repeating: .unmatched, count: 200))
            let start = Date()
            let snap = try snapshot(s)
            let elapsed = Date().timeIntervalSince(start)
            print("FinancialInboxPerf transactions=\(size) items=\(snap.items.count) seconds=\(String(format: "%.3f", elapsed))")
            XCTAssertGreaterThanOrEqual(snap.summary.actionable, 101)
            XCTAssertLessThan(elapsed, 20, "inbox for \(size) transactions")
        }
    }

    /// A large inbox: 1,000 receipts waiting, 1,000 drafts and a statement with 5,000 lines.
    func testLargeInbox() throws {
        let s = try makeStore()
        for i in 0..<1_000 {
            let r = Receipt(id: UUID(), imageRelativePath: ReceiptStorageService.relativePath(for: UUID()), importedAt: now, imageFingerprint: nil)
            r.extractedMerchant = "Synthetic \(i)"
            r.extractedTotalMinorUnits = Int64(100 + i)
            r.extractedDate = cal.date(byAdding: .day, value: -(i % 30), to: now)
            r.currencyCode = "USD"
            r.extractedText = "SYNTHETIC"
            r.reviewStatus = .pending
            s.context.insert(r)
            s.context.insert(InboxDraft(record: InboxDraftRecord(createdAt: now, updatedAt: now, type: .expense, amountMinorUnits: Int64(i + 1),
                                                                 currencyCode: "USD", title: "Synthetic \(i)", merchant: "", notes: "", date: now,
                                                                 categoryId: nil, paymentMethodId: nil, isRefund: false, source: .quickCapture)))
        }
        try s.context.save()
        _ = try seedStatement(s, statuses: Array(repeating: .unmatched, count: 5_000))
        let start = Date()
        let snap = try snapshot(s)
        let filtered = FinancialInboxService.filter(snap.items, filter: .receipts, search: "synthetic 9")
        let elapsed = Date().timeIntervalSince(start)
        print("FinancialInboxPerf largeInbox items=\(snap.items.count) seconds=\(String(format: "%.3f", elapsed))")
        XCTAssertEqual(snap.summary.actionable, 2_001, "1,000 receipts, 1,000 drafts and one statement, whose 5,000 lines are its parts")
        XCTAssertEqual(snap.summary.openStatementLines, 5_000)
        XCTAssertFalse(filtered.isEmpty)
        XCTAssertLessThan(elapsed, 20)
    }
}
