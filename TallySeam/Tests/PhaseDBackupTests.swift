import Foundation
import SwiftData
import UIKit
import XCTest
@testable import TallySeam

/// Phase D: backup file format and size, restore limits, password normalisation, delete-all and
/// schema-shape guards. Synthetic data only.
@MainActor
final class PhaseDBackupTests: XCTestCase {
    private var roots: [URL] = []
    private let password = "synthetic-pass"
    private let day = Date(timeIntervalSince1970: 1_790_000_000)

    override func tearDown() async throws {
        for r in roots { try? FileManager.default.removeItem(at: r) }
    }

    private func makeStore() throws -> (PersistenceService, BackupService, ReceiptRepository, ReceiptStorageService) {
        let persistence = try PersistenceService(inMemory: true)
        try persistence.seedDefaultsIfNeeded()
        let root = FileManager.default.temporaryDirectory.appending(path: "PhaseD-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(root)
        let storage = ReceiptStorageService(rootURL: root)
        return (persistence, BackupService(context: persistence.context, storage: storage),
                ReceiptRepository(context: persistence.context, storage: storage), storage)
    }

    /// A store with one receipt transaction, one plain transaction, a custom subscription type with
    /// nothing linked, an investment and a monthly snapshot.
    private func populate(_ p: PersistenceService, receipts: ReceiptRepository, jpeg: Data) throws {
        let kinds = try ReferenceDataRepository(context: p.context).categoryKinds()
        var d = TransactionDraft(currencyCode: "USD", date: day)
        d.title = "Corner Cafe"; d.amountText = "8.39"
        try receipts.saveNewTransaction(from: d, receipt: ReceiptImport(jpegData: jpeg, fingerprint: "dhash:00000000000000aa"), categoryKinds: kinds)
        var plain = TransactionDraft(currencyCode: "USD", date: day.addingTimeInterval(86_400))
        plain.title = "Fresh Mart"; plain.amountText = "47.80"
        try TransactionRepository(context: p.context).save(plain, categoryKinds: kinds)
        p.context.insert(SubscriptionType(name: "Climbing", symbol: "figure.climbing", displayOrder: 50))
        p.context.insert(Investment(ticker: "SYNT", name: "Synthetic Index", kind: .stock, shareMicros: 2_000_000,
                                    purchasePriceMinorUnits: 10_000, currentPriceMinorUnits: 12_000, currencyCode: "USD"))
        p.context.insert(MonthlySnapshot(month: 202611, currencyCode: "USD", cashMinorUnits: 1_000, bankMinorUnits: 2_000,
                                         investmentsMinorUnits: 24_000, creditCardDebtMinorUnits: 500))
        try p.context.save()
    }

    private func jpeg(width: Int, height: Int) throws -> Data {
        try XCTUnwrap(image(width: width, height: height).jpegData(compressionQuality: 0.8))
    }

    private func image(width: Int, height: Int) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            UIColor.gray.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func expectError(_ expected: BackupError, _ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try body(), file: file, line: line) { XCTAssertEqual($0 as? BackupError, expected, file: file, line: line) }
    }

    // MARK: Round trip and file format

    func testRoundTripThroughTheNewFileFormat() throws {
        let (source, sourceBackup, sourceReceipts, _) = try makeStore()
        let photo = try jpeg(width: 120, height: 90)
        try populate(source, receipts: sourceReceipts, jpeg: photo)
        let payload = try sourceBackup.makePayload()
        XCTAssertNotNil(payload.subscriptions, "a custom type with nothing linked is still backed up")
        let file = try BackupCrypto.encrypt(try BackupService.encode(payload), password: password, iterations: 100_000)
        XCTAssertTrue(file.starts(with: BackupCrypto.binaryMagic))

        let (target, targetBackup, targetReceipts, _) = try makeStore()
        let restored = try BackupService.decode(try BackupCrypto.decrypt(file, password: password))
        XCTAssertEqual(restored, payload)
        let summary = try targetBackup.restore(restored)
        XCTAssertEqual(summary.transactionsAdded, 2)
        XCTAssertEqual(summary.receiptsAdded, 1)
        XCTAssertEqual(summary.receiptImagesSkipped, 0)
        XCTAssertEqual(summary.textFieldsShortened, 0)
        XCTAssertEqual(summary.subscriptionTypesAdded, 1)
        XCTAssertEqual(summary.investmentsAdded, 1)
        XCTAssertEqual(summary.snapshotsAdded, 1)
        XCTAssertTrue(try target.context.fetch(FetchDescriptor<SubscriptionType>()).contains { $0.name == "Climbing" })
        let cafe = try XCTUnwrap(TransactionRepository(context: target.context).allRecords().first { $0.title == "Corner Cafe" })
        XCTAssertEqual(targetReceipts.imageData(forReceipt: try XCTUnwrap(cafe.receiptId)), photo, "a normal receipt photo is restored unchanged")

        let again = try targetBackup.restore(restored)
        XCTAssertEqual(again.transactionsAdded, 0)
        XCTAssertEqual(again.investmentsAdded, 0)
        XCTAssertEqual(again.snapshotsAdded, 0)
        XCTAssertEqual(again.snapshotsSkipped, 1)
        XCTAssertEqual(again.subscriptionTypesAdded, 0)
    }

    func testOldJSONBackupsStillOpenAndTamperingIsDetected() throws {
        let data = Data("synthetic payload".utf8)
        let legacy = try BackupCrypto.encrypt(data, password: password, iterations: 100_000, legacyEnvelope: true)
        XCTAssertEqual(try JSONDecoder().decode(BackupCrypto.Envelope.self, from: legacy).version, BackupCrypto.legacyVersion)
        XCTAssertEqual(try BackupCrypto.decrypt(legacy, password: password), data)

        var flipped = try BackupCrypto.encrypt(data, password: password, iterations: 100_000)
        flipped[flipped.count - 1] ^= 0x01
        expectError(.wrongPasswordOrDamaged) { _ = try BackupCrypto.decrypt(flipped, password: password) }
        expectError(.notABackup) { _ = try BackupCrypto.decrypt(BackupCrypto.binaryMagic + Data("not json\n".utf8), password: password) }
    }

    func testFileFromANewerFormatVersionFailsClearly() throws {
        var file = BackupCrypto.binaryMagic
        file.append(try JSONEncoder().encode(BackupCrypto.Header(format: BackupCrypto.format, version: BackupCrypto.version + 1,
                                                                 kdf: BackupCrypto.kdfName, iterations: 100_000, salt: Data(count: 16),
                                                                 cipher: BackupCrypto.cipherName)))
        file.append(Data("\n".utf8))
        file.append(Data(count: 64))
        expectError(.unsupportedVersion) { _ = try BackupCrypto.decrypt(file, password: password) }
    }

    // MARK: Export size

    func testExportRefusesAFileImportWouldReject() throws {
        expectError(.exportTooLarge) {
            _ = try BackupCrypto.encrypt(Data(count: 2_048), password: password, iterations: 100_000, maximumBytes: 1_024)
        }
        // Passes the early estimate but the encoded file is over the limit.
        expectError(.exportTooLarge) {
            _ = try BackupCrypto.encrypt(Data(count: 3_000), password: password, iterations: 100_000, maximumBytes: 4_096, legacyEnvelope: true)
        }
        XCTAssertNoThrow(try BackupCrypto.encrypt(Data(count: 2_048), password: password, iterations: 100_000, maximumBytes: 4_096))
        XCTAssertNotNil(BackupError.exportTooLarge.errorDescription)
    }

    func testNewFormatAvoidsTheSecondBase64Layer() throws {
        let random = Data((0..<200_000).map { _ in UInt8.random(in: 0...255) })
        let v2 = try BackupCrypto.encrypt(random, password: password, iterations: 100_000)
        XCTAssertLessThan(v2.count, random.count + 1_024)
        let v1 = try BackupCrypto.encrypt(random, password: password, iterations: 100_000, legacyEnvelope: true)
        XCTAssertGreaterThan(v1.count, random.count * 13 / 10)
        XCTAssertEqual(try BackupCrypto.decrypt(v2, password: password), random)
    }

    func testExportJobReportsMissingImagesAndRunsOffTheMainActor() async throws {
        let (source, sourceBackup, sourceReceipts, storage) = try makeStore()
        try populate(source, receipts: sourceReceipts, jpeg: try jpeg(width: 60, height: 40))
        let receipt = try XCTUnwrap(source.context.fetch(FetchDescriptor<Receipt>()).first)
        try storage.delete(relativePath: receipt.imageRelativePath)

        let job = try sourceBackup.makeExportJob()
        XCTAssertNil(job.payload.receipts.first?.imageData, "images are read later, off the main actor")
        let pass = password
        let file = try await Task.detached { try job.makeFile(password: pass) }.value
        XCTAssertEqual(file.missingImages, 1)
        let payload = try await Task.detached { try BackupService.decode(try BackupCrypto.decrypt(file.data, password: pass)) }.value
        XCTAssertEqual(payload.transactions.count, 2)

        // Keep the target store: a SwiftData context traps if its container has been released.
        let (target, targetBackup, _, _) = try makeStore()
        XCTAssertEqual(try targetBackup.restore(payload).receiptsAdded, 1)
        XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<Receipt>()), 1)
    }

    // MARK: Restore limits

    func testOversizedAmountsAreRejected() throws {
        let max = CurrencyMath.maximumMinorUnits
        var ok = BackupPayload(exportedAt: day)
        ok.transactions = [TransactionRecord(transactionDate: day, amountMinorUnits: max, title: "At the cap", transactionType: .expense)]
        XCTAssertNoThrow(try ok.validate())

        var tooBig = ok
        tooBig.transactions[0].amountMinorUnits = max + 1
        expectError(.invalidContents) { try tooBig.validate() }
        let (p, backup, _, _) = try makeStore()
        var negative = ok
        negative.transactions[0].amountMinorUnits = -1
        expectError(.invalidContents) { _ = try backup.restore(negative) }
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "nothing is imported")

        var bill = ok
        bill.bills = [.init(id: UUID(), title: "Phone", expectedAmountMinorUnits: max + 1, currencyCode: "USD",
                            recurrence: RecurrenceRule.monthly.rawValue, nextDueDate: day, isActive: true)]
        expectError(.invalidContents) { try bill.validate() }
        var budget = ok
        budget.budgets = [.init(id: UUID(), amountMinorUnits: Int64.max, currencyCode: "USD", effectiveStartMonth: day, isActive: true)]
        expectError(.invalidContents) { try budget.validate() }
        var receipt = ok
        receipt.receipts = [.init(id: UUID(), importedAt: day, extractedTotalMinorUnits: Int64.min, reviewStatus: "reviewed")]
        expectError(.invalidContents) { try receipt.validate() }
        var duplicate = ok
        let billId = UUID()
        duplicate.bills = [.init(id: billId, title: "A", currencyCode: "USD", recurrence: RecurrenceRule.monthly.rawValue, nextDueDate: day, isActive: true),
                           .init(id: billId, title: "B", currencyCode: "USD", recurrence: RecurrenceRule.monthly.rawValue, nextDueDate: day, isActive: true)]
        expectError(.invalidContents) { try duplicate.validate() }
    }

    /// Builds before the cap stored and backed up larger amounts; once the user confirms, restore
    /// brings them down to the cap, as export does, instead of refusing the whole backup.
    func testOversizedAmountsFromOlderBackupsAreRestoredAtTheCap() throws {
        let max = CurrencyMath.maximumMinorUnits
        let transaction = TransactionRecord(transactionDate: day, amountMinorUnits: Int64.max, title: "Old", transactionType: .expense)
        var payload = BackupPayload(exportedAt: day)
        payload.transactions = [transaction]
        payload.receipts = [.init(id: UUID(), importedAt: day, extractedTotalMinorUnits: Int64.min, reviewStatus: "reviewed")]
        payload.bills = [.init(id: UUID(), title: "Phone", expectedAmountMinorUnits: max + 1, currencyCode: "USD",
                               recurrence: RecurrenceRule.monthly.rawValue, nextDueDate: day, isActive: true)]
        payload.budgets = [.init(id: UUID(), amountMinorUnits: Int64.max, currencyCode: "USD", effectiveStartMonth: day, isActive: true)]
        var statements = statementData(transactionId: transaction.id)
        statements.statements[0].closingBalance = -(max + 1)
        statements.lines[0].runningBalance = Int64.max
        statements.matches[0].previousAmountMinorUnits = max + 1
        payload.reconciliation = statements
        let personId = UUID()
        payload.splits = BackupSplitData(people: [.init(id: personId, name: "Sam", isActive: true, createdAt: day)],
                                         shares: [.init(id: UUID(), transactionId: transaction.id, personId: personId,
                                                        shareMinorUnits: max + 1, createdAt: day)])
        expectError(.invalidContents) { try payload.validate() }

        let (p, backup, _, _) = try makeStore()
        let summary = try backup.restore(payload, allowingLimitedAmounts: true)
        XCTAssertEqual(summary.amountsLimited, 8)
        XCTAssertEqual(summary.transactionsAdded, 1)
        XCTAssertEqual(try p.context.fetch(FetchDescriptor<MoneyTransaction>()).first?.amountMinorUnits, max)
        XCTAssertEqual(try p.context.fetch(FetchDescriptor<Receipt>()).first?.extractedTotalMinorUnits, -max)
        XCTAssertEqual(try p.context.fetch(FetchDescriptor<RecurringBill>()).first?.expectedAmountMinorUnits, max)
        XCTAssertEqual(try p.context.fetch(FetchDescriptor<StatementTransaction>()).first?.runningBalance, max)
        XCTAssertEqual(try p.context.fetch(FetchDescriptor<TransactionSplit>()).first?.shareMinorUnits, max)
    }

    /// One account, statement, line and match that pass validation.
    private func statementData(transactionId: UUID) -> BackupReconciliationData {
        let accountId = UUID(), statementId = UUID(), sessionId = UUID(), lineId = UUID()
        var r = BackupReconciliationData()
        r.accounts = [.init(id: accountId, institutionName: "Synthetic Bank", nickname: "Card", accountType: "creditCard",
                            currencyCode: "USD", isActive: true, createdAt: day)]
        r.sessions = [.init(id: sessionId, startedAt: day, status: "finished", documentCount: 1, parseIssueCount: 0,
                            confirmedMatchCount: 1, newTransactionCount: 0, rejectedSuggestionCount: 0)]
        r.statements = [.init(id: statementId, sessionId: sessionId, accountId: accountId, originalFilename: "synthetic.pdf",
                              fingerprint: "fp-\(statementId.uuidString)", documentKind: "creditCardStatement",
                              openingBalance: 0, closingBalance: 1_234, totalPurchases: 1_234, currencyCode: "USD",
                              importedAt: day, pageCount: 1, unreadLineCount: 0, reconciliationStatus: "verified")]
        r.lines = [.init(id: lineId, statementId: statementId, transactionDate: day, originalDescription: "SYNTHETIC SHOP",
                         normalizedMerchant: "synthetic shop", amountMinorUnits: 1_234, currencyCode: "USD",
                         direction: StatementDirection.moneyOut.rawValue, kind: StatementLineKind.purchase.rawValue,
                         sourcePage: 1, sourceLine: 1, confidence: 2, isPending: false, wasEditedByUser: false,
                         status: StatementLineStatus.matched.rawValue, matchedTransactionId: transactionId, runningBalance: 1_234)]
        r.matches = [.init(id: UUID(), statementTransactionId: lineId, transactionId: transactionId, score: 95, strength: "strong",
                           reasonsText: "Same amount", dateDifferenceDays: 0, amountDifferenceMinorUnits: 0, merchantSimilarity: 100,
                           isAmbiguous: false, isPrimary: true, status: "confirmed", confirmedAt: day, previousAmountMinorUnits: 1_200)]
        return r
    }

    func testStatementTotalsBalancesAndUndoAmountsAreChecked() throws {
        let max = CurrencyMath.maximumMinorUnits
        let base = statementData(transactionId: UUID())
        XCTAssertNoThrow(try base.validate())

        var header = base; header.statements[0].totalPurchases = Int64.min
        expectError(.invalidContents) { try header.validate() }
        var minimum = base; minimum.statements[0].minimumPayment = max + 1
        expectError(.invalidContents) { try minimum.validate() }
        var running = base; running.lines[0].runningBalance = -(max + 1)
        expectError(.invalidContents) { try running.validate() }
        var line = base; line.lines[0].amountMinorUnits = max + 1
        expectError(.invalidContents) { try line.validate() }
        var negativeUndo = base; negativeUndo.matches[0].previousAmountMinorUnits = -1
        expectError(.invalidContents) { try negativeUndo.validate() }
        var hugeUndo = base; hugeUndo.matches[0].previousAmountMinorUnits = Int64.min
        expectError(.invalidContents) { try hugeUndo.validate() }
        var difference = base; difference.matches[0].amountDifferenceMinorUnits = Int64.min
        expectError(.invalidContents) { try difference.validate() }
        var negativeBalance = base; negativeBalance.statements[0].closingBalance = -max
        XCTAssertNoThrow(try negativeBalance.validate(), "balances may be negative within the cap")

        // Through the full restore: a bad statement refuses the whole backup, before anything is written.
        let transaction = TransactionRecord(transactionDate: day, amountMinorUnits: 1_234, title: "Synthetic Shop", transactionType: .expense)
        var payload = BackupPayload(exportedAt: day)
        payload.transactions = [transaction]
        payload.reconciliation = statementData(transactionId: transaction.id)
        payload.reconciliation?.matches[0].previousAmountMinorUnits = Int64.min
        let (p, backup, _, _) = try makeStore()
        expectError(.invalidContents) { _ = try backup.restore(payload) }
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<ReconciliationMatch>()), 0)

        payload.reconciliation?.matches[0].previousAmountMinorUnits = 1_200
        let summary = try backup.restore(payload)
        XCTAssertEqual(summary.transactionsAdded, 1)
        XCTAssertEqual(summary.statementsAdded, 1)
        XCTAssertEqual(try p.context.fetch(FetchDescriptor<ReconciliationMatch>()).first?.previousAmountMinorUnits, 1_200)
    }

    func testOverLongTextIsShortenedInsteadOfRefusingTheBackup() throws {
        let limit = BackupPayload.maximumTextLength
        var t = TransactionRecord(transactionDate: day, amountMinorUnits: 500, title: String(repeating: "t", count: limit + 2_000),
                                  notes: String(repeating: "n", count: limit * 2), transactionType: .expense)
        t.merchant = "Normal Merchant"
        var payload = BackupPayload(exportedAt: day)
        payload.transactions = [t]
        var statements = statementData(transactionId: t.id)
        statements.lines[0].originalDescription = String(repeating: "d", count: limit + 5_000)
        payload.reconciliation = statements
        let personId = UUID()
        payload.splits = BackupSplitData(people: [.init(id: personId, name: "Sam", isActive: true, createdAt: day)],
                                         entries: [.init(id: UUID(), personId: personId, kind: SplitLedgerKind.theyPaidMe.rawValue,
                                                         amountMinorUnits: 300, currencyCode: "USD", date: day,
                                                         note: String(repeating: "s", count: limit + 1), createdAt: day)])

        let (p, backup, _, _) = try makeStore()
        let summary = try backup.restore(payload)
        XCTAssertEqual(summary.transactionsAdded, 1)
        XCTAssertEqual(summary.statementsAdded, 1)
        XCTAssertEqual(summary.settleUpEntriesAdded, 1)
        XCTAssertEqual(summary.textFieldsShortened, 4)
        let stored = try XCTUnwrap(TransactionRepository(context: p.context).allRecords().first)
        XCTAssertEqual(stored.title.count, limit)
        XCTAssertEqual(stored.notes?.count, limit)
        XCTAssertEqual(stored.merchant, "Normal Merchant")
        XCTAssertEqual(try p.context.fetch(FetchDescriptor<StatementTransaction>()).first?.originalDescription.count, limit)
        XCTAssertEqual(try p.context.fetch(FetchDescriptor<SplitLedgerEntry>()).first?.note?.count, limit)
    }

    func testRestoredReceiptImagesAreCheckedWithoutDecoding() throws {
        let normal = try jpeg(width: 120, height: 90)
        let oversized = try jpeg(width: BackupImageCheck.maximumPixels + 904, height: 8)
        let png = try XCTUnwrap(image(width: 10, height: 10).pngData())
        let junk = Data("junk".utf8)
        XCTAssertTrue(BackupImageCheck.isRestorable(normal))
        XCTAssertTrue(BackupImageCheck.isRestorable(Data([0xFF, 0xD8, 0x01, 0x02])), "unreadable JPEG-like bytes can't be decoded either")
        XCTAssertFalse(BackupImageCheck.isRestorable(oversized))
        XCTAssertFalse(BackupImageCheck.isRestorable(png))
        XCTAssertFalse(BackupImageCheck.isRestorable(junk))
        XCTAssertFalse(BackupImageCheck.isRestorable(Data()))

        let images = [normal, oversized, png, junk]
        var payload = BackupPayload(exportedAt: day)
        payload.receipts = images.map { .init(id: UUID(), importedAt: day, reviewStatus: "reviewed", imageData: $0) }
        let (p, backup, _, storage) = try makeStore()
        let summary = try backup.restore(payload)
        XCTAssertEqual(summary.receiptsAdded, 4, "the receipt records are kept")
        XCTAssertEqual(summary.receiptImagesSkipped, 3)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<Receipt>()), 4)
        let paths = payload.receipts.map { ReceiptStorageService.relativePath(for: $0.id) }
        XCTAssertEqual(storage.loadData(relativePath: paths[0]), normal)
        XCTAssertEqual(paths.dropFirst().filter { storage.fileExists(relativePath: $0) }.count, 0)
    }

    // MARK: Payload version

    func testBackupFromANewerPayloadVersionFailsClearly() throws {
        let newer = UpdateCompatibilityTests.frozenV1Backup.replacingOccurrences(of: "\"schemaVersion\":1", with: "\"schemaVersion\":3")
        XCTAssertNotEqual(newer, UpdateCompatibilityTests.frozenV1Backup)
        let payload = try BackupService.decode(Data(newer.utf8))
        let (p, backup, _, _) = try makeStore()
        expectError(.unsupportedVersion) { _ = try backup.restore(payload) }
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "nothing is restored partially")

        // A newer payload that no longer decodes here is reported the same way.
        expectError(.unsupportedVersion) { _ = try BackupService.decode(Data(#"{"schemaVersion":3,"exportedAt":"later"}"#.utf8)) }
        expectError(.invalidContents) { _ = try BackupService.decode(Data(#"{"schemaVersion":1,"exportedAt":"later"}"#.utf8)) }
        XCTAssertNotNil(BackupError.unsupportedVersion.errorDescription)

        // Older (version 1) backups still restore.
        XCTAssertEqual(try backup.restore(try BackupService.decode(Data(UpdateCompatibilityTests.frozenV1Backup.utf8))).transactionsAdded, 1)
    }

    func testPayloadSectionsMatchTheVersionSnapshot() throws {
        // Adding a section that older builds would drop needs a new currentSchemaVersion and an update here.
        var p = BackupPayload(exportedAt: day)
        p.reconciliation = BackupReconciliationData()
        p.investments = BackupInvestmentData()
        p.splits = BackupSplitData()
        p.subscriptions = BackupSubscriptionData()
        // Tally Daily history: an older build skips it and loses only review history, so the version stays 1.
        p.dailyReviews = BackupDailyReviewData()
        // Inbox drafts (schema 9.0.0): an older build skips them and loses only unfinished drafts, so the version stays 1.
        p.drafts = BackupInboxDraftData()
        // Achievement history (schema 10.0.0): an older build skips it and loses only that history, so the version stays 1.
        p.achievements = BackupAchievementData()
        // Amounts set aside (schema 11.0.0): an older build skips them and loses only reserves, so the version stays 1.
        p.reserves = BackupReserveData()
        // Savings goals (schema 11.0.0): the same.
        p.goals = BackupGoalData()
        // Exchange rates and transfers abroad (schema 11.0.0): the same.
        p.global = BackupGlobalData()
        // Bill terms (schema 14.0.0): an older build skips them and loses only reminder and auto-pay choices, so the version stays 1.
        p.billTerms = []
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try BackupService.encode(p)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["achievements", "billTerms", "bills", "budgets", "categories", "dailyReviews", "drafts", "exportedAt", "global", "goals", "investments",
                                          "paymentMethods", "receipts", "reconciliation", "reserves", "schemaVersion", "splits", "subscriptions",
                                          "transactions"])
        // Version 2 is only written when there is a one-time bill, which version 1 builds can't read.
        XCTAssertEqual(BackupPayload.currentSchemaVersion, 2)
        XCTAssertEqual(BackupPayload.compatibleSchemaVersion, 1)
        XCTAssertEqual(object["schemaVersion"] as? Int, 1)
    }

    // MARK: Password normalisation

    func testPasswordsInEitherUnicodeFormOpenTheSameBackup() throws {
        let decomposed = "cafe\u{301}-xyz1", composed = "caf\u{E9}-xyz1"
        XCTAssertFalse(decomposed.utf8.elementsEqual(composed.utf8))
        let data = Data("synthetic".utf8)
        let fromDecomposed = try BackupCrypto.encrypt(data, password: decomposed, iterations: 100_000)
        XCTAssertEqual(try BackupCrypto.decrypt(fromDecomposed, password: composed), data)
        let fromComposed = try BackupCrypto.encrypt(data, password: composed, iterations: 100_000)
        XCTAssertEqual(try BackupCrypto.decrypt(fromComposed, password: decomposed), data)

        // Backups made before normalisation were keyed with the password exactly as typed.
        let legacy = try BackupCrypto.encrypt(data, password: decomposed, iterations: 100_000, legacyEnvelope: true)
        XCTAssertEqual(try BackupCrypto.decrypt(legacy, password: decomposed), data)
        expectError(.wrongPasswordOrDamaged) { _ = try BackupCrypto.decrypt(legacy, password: "cafe-xyz12") }
    }

    // MARK: Delete all data

    func testDeleteAllDataKeepsTheAppLockSetting() throws {
        for locked in [true, false] {
            let (p, backup, receipts, _) = try makeStore()
            try populate(p, receipts: receipts, jpeg: Data([0xFF, 0xD8, 0x01, 0x02]))
            let settings = try p.settings()
            settings.requireBiometricUnlock = locked
            settings.preferredCurrencyCode = "EUR"
            try p.context.save()

            try backup.deleteAllData()
            XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<AppSettings>()), 1)
            XCTAssertEqual(try p.settings().requireBiometricUnlock, locked, "turning the lock off needs authentication")
            XCTAssertEqual(try p.settings().preferredCurrencyCode, CurrencyMath.defaultCode, "other settings still reset")
            XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0)
            XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<Investment>()), 0)
            XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MonthlySnapshot>()), 0)
            XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<SubscriptionType>()), DefaultSubscriptionTypes.makeAll().count)
        }
    }

    func testDeleteAllDataFinishesWhenImageCleanupFails() throws {
        let (p, backup, receipts, storage) = try makeStore()
        try populate(p, receipts: receipts, jpeg: Data([0xFF, 0xD8, 0x01, 0x02]))
        // Replace the Receipts folder with a plain file, so listing it throws.
        let folder = storage.rootURL.appending(path: ReceiptStorageService.folderName, directoryHint: .isDirectory)
        try FileManager.default.removeItem(at: folder)
        XCTAssertTrue(FileManager.default.createFile(atPath: folder.path, contents: Data("x".utf8)))

        XCTAssertNoThrow(try backup.deleteAllData())
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<Receipt>()), 0)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<SpendingCategory>()), DefaultCategories.makeAll().count)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<AppSettings>()), 1)
    }

    // MARK: Schema shape and migrations

    /// Every stored property of every current model, as "name: Type" with "?" for optional. Changing
    /// a shipped model changes its store checksum, so this must fail until a new VersionedSchema with
    /// frozen copies and a MigrationStage are added, and then this snapshot is updated.
    static let expectedSchemaShape: [String: String] = [
        "AppSettings": "firstDayOfWeek: Int, preferredAppearanceRaw: String, preferredCurrencyCode: String, requireBiometricUnlock: Bool, selectedDashboardPeriodRaw: String",
        "BillTerms": "billId: UUID, cancelledOn: Date?, id: UUID, paysAutomatically: Bool, remindersOff: Bool, startedOn: Date?, trialEndsOn: Date?, updatedAt: Date",
        "Budget": "amountMinorUnits: Int64, categoryId: UUID?, currencyCode: String, effectiveStartMonth: Date, id: UUID, isActive: Bool, periodRaw: String",
        "DailyFinancialReview": "activityFingerprint: String, dayKey: String, declarationRaw: String?, firstReviewedAt: Date?, id: UUID, reviewedAt: Date?, reviewedRecordCount: Int, revision: Int, statusRaw: String, timeZoneIdentifier: String, updatedAt: Date",
        "FinancialAccount": "accountTypeRaw: String, createdAt: Date, currencyCode: String, id: UUID, institutionName: String, isActive: Bool, lastFourDigits: String?, linkedPaymentMethodId: UUID?, nickname: String",
        "ImportSession": "confirmedMatchCount: Int, documentCount: Int, finishedAt: Date?, id: UUID, newTransactionCount: Int, parseIssueCount: Int, rejectedSuggestionCount: Int, startedAt: Date, statusRaw: String",
        "ImportedStatement": "accountId: UUID, closingBalance: Int64?, currencyCode: String, documentKindRaw: String, fingerprint: String, id: UUID, importedAt: Date, institutionName: String?, lastFourDigits: String?, localDocumentPath: String?, minimumPayment: Int64?, openingBalance: Int64?, originalFilename: String, pageCount: Int, paymentDueDate: Date?, periodEnd: Date?, periodStart: Date?, processingStatusRaw: String, reconciliationStatusRaw: String, sessionId: UUID, totalDeposits: Int64?, totalFees: Int64?, totalInterest: Int64?, totalPaymentsAndCredits: Int64?, totalPurchases: Int64?, totalWithdrawals: Int64?, unreadLineCount: Int",
        "InboxDraftPurpose": "draftId: UUID, id: UUID, payload: Data, updatedAt: Date",
        "InboxDraft": "amountMinorUnits: Int64?, categoryId: UUID?, createdAt: Date, currencyCode: String, date: Date?, id: UUID, isRefund: Bool, merchant: String, notes: String, paymentMethodId: UUID?, sourceRaw: String, title: String, typeRaw: String, updatedAt: Date",
        "Investment": "createdAt: Date, currencyCode: String, currentPriceMinorUnits: Int64, id: UUID, kindRaw: String, name: String, notes: String?, priceUpdatedAt: Date, purchasePriceMinorUnits: Int64, shareMicros: Int64, ticker: String",
        "MerchantAlias": "aliasKey: String, confirmations: Int, createdAt: Date, id: UUID, merchantKey: String",
        "MoneyTransaction": "amountMinorUnits: Int64, categoryId: UUID?, countedMonth: Int?, createdAt: Date, currencyCode: String, id: UUID, isRefund: Bool, isVerified: Bool, merchant: String?, notes: String?, paymentMethodId: UUID?, receiptId: UUID?, recurringBillId: UUID?, sourceRaw: String, title: String, transactionDate: Date, transactionTypeRaw: String, transferDestinationPaymentMethodId: UUID?, transferGroupId: UUID?, updatedAt: Date",
        "MonthlySnapshot": "bankMinorUnits: Int64, cashMinorUnits: Int64, creditCardDebtMinorUnits: Int64, currencyCode: String, id: UUID, investmentsMinorUnits: Int64, month: Int, notes: String?, recordedAt: Date",
        "PaymentMethod": "accountNickname: String?, createdAt: Date, id: UUID, isActive: Bool, lastFourDigits: String?, name: String, typeRaw: String, underlyingPaymentMethodId: UUID?",
        "Receipt": "currencyCode: String?, extractedDate: Date?, extractedMerchant: String?, extractedText: String?, extractedTotalMinorUnits: Int64?, id: UUID, imageFingerprint: String?, imageRelativePath: String, importedAt: Date, reviewStatusRaw: String",
        "ReconciliationMatch": "amountDifferenceMinorUnits: Int64, confirmedAt: Date?, dateDifferenceDays: Int, id: UUID, isAmbiguous: Bool, isPrimary: Bool, merchantSimilarity: Int, previousAmountMinorUnits: Int64?, reasonsText: String, score: Int, statementTransactionId: UUID, statusRaw: String, strengthRaw: String, transactionId: UUID",
        "RecurringBill": "categoryId: UUID?, currencyCode: String, customIntervalDays: Int?, expectedAmountMinorUnits: Int64?, id: UUID, isActive: Bool, nextDueDate: Date, notes: String?, paymentMethodId: UUID?, recurrenceRaw: String, title: String",
        "SpendingCategory": "colorIdentifier: String, displayOrder: Int, id: UUID, isSystemCategory: Bool, kindRaw: String, name: String, symbol: String",
        "SplitLedgerEntry": "amountMinorUnits: Int64, createdAt: Date, currencyCode: String, date: Date, id: UUID, kindRaw: String, linkedTransactionId: UUID?, note: String?, personId: UUID",
        "SplitPerson": "createdAt: Date, id: UUID, isActive: Bool, name: String",
        "StatementTransaction": "amountMinorUnits: Int64, confidenceRaw: Int, currencyCode: String, directionRaw: String, id: UUID, isPending: Bool, kindRaw: String, matchedTransactionId: UUID?, normalizedMerchant: String, originalDescription: String, postingDate: Date?, referenceNumber: String?, runningBalance: Int64?, sourceLine: Int, sourcePage: Int, statementId: UUID, statusRaw: String, transactionDate: Date, wasEditedByUser: Bool",
        "SpendingReserve": "amountMinorUnits: Int64, createdAt: Date, currencyCode: String, id: UUID, monthKey: Int, title: String, updatedAt: Date",
        "SavingsGoal": "archivedAt: Date?, createdAt: Date, currencyCode: String, id: UUID, kindRaw: String, symbol: String, targetDate: Date?, targetMinorUnits: Int64, title: String, updatedAt: Date",
        "GoalContribution": "amountMinorUnits: Int64, createdAt: Date, date: Date, goalId: UUID, id: UUID, note: String",
        "ExchangeRate": "createdAt: Date, effectiveDate: Date, fromCurrency: String, id: UUID, rateText: String, toCurrency: String",
        "Remittance": "countryCode: String, createdAt: Date, date: Date, feeMinorUnits: Int64, feeTransactionId: UUID?, id: UUID, receivedCurrency: String, receivedMinorUnits: Int64, recipient: String, sentCurrency: String, sentMinorUnits: Int64, transactionId: UUID?",
        "SubscriptionLink": "createdAt: Date, id: UUID, targetId: UUID, typeId: UUID",
        "SubscriptionType": "createdAt: Date, displayOrder: Int, id: UUID, name: String, symbol: String",
        "TallyAchievementRecord": "achievementId: String?, celebratedAt: Date?, evidenceCount: Int?, evidenceDay: String?, evidenceId: UUID?, id: UUID, key: String, kindRaw: String, occurredAt: Date, originRaw: String, ruleVersion: Int",
        "TransactionSplit": "createdAt: Date, id: UUID, personId: UUID, shareMinorUnits: Int64, transactionId: UUID",
        "TransactionClassification": "channelRaw: String?, confirmedAt: Date, counterparty: String?, expectedBackMinorUnits: Int64?, id: UUID, linkedTransactionId: UUID?, loanId: UUID?, personalDebtId: UUID?, purposeRaw: String, transactionId: UUID, updatedAt: Date",
        "LoanAccount": "accrualRaw: String, assetName: String?, billId: UUID?, cardPaymentMethodId: UUID?, closedAt: Date?, createdAt: Date, currencyCode: String, frequencyRaw: String, graceEndDate: Date?, groupName: String?, id: UUID, interestTypeRaw: String, kindRaw: String, lender: String, maturityDate: Date?, name: String, nextPaymentDate: Date?, notes: String, originalPrincipalIsEstimate: Bool, originalPrincipalMinorUnits: Int64?, paymentIsEstimate: Bool, paymentMethodId: UUID?, paymentMinorUnits: Int64?, promoEndDate: Date?, promoRateMilliPercent: Int?, rateMilliPercent: Int?, repaymentStartDate: Date?, startDate: Date?, statusRaw: String, termMonths: Int?, updatedAt: Date",
        "LoanPayment": "createdAt: Date, escrowMinorUnits: Int64, feesMinorUnits: Int64, id: UUID, insuranceMinorUnits: Int64, interestMinorUnits: Int64, isAllocated: Bool, kindRaw: String, loanId: UUID, otherMinorUnits: Int64, principalMinorUnits: Int64, transactionId: UUID, updatedAt: Date",
        "LoanBalanceEvent": "amountMinorUnits: Int64, createdAt: Date, date: Date, id: UUID, kindRaw: String, linkedTransactionId: UUID?, loanId: UUID, note: String",
        "LoanRateChange": "createdAt: Date, effectiveDate: Date, id: UUID, loanId: UUID, note: String, rateMilliPercent: Int",
        "PersonalDebt": "closedAt: Date?, counterparty: String, createdAt: Date, currencyCode: String, date: Date, directionRaw: String, dueDate: Date?, id: UUID, notes: String, originalMinorUnits: Int64, rateMilliPercent: Int?, transactionId: UUID?, updatedAt: Date",
        "PersonalDebtEntry": "amountMinorUnits: Int64, createdAt: Date, date: Date, debtId: UUID, id: UUID, kindRaw: String, note: String, transactionId: UUID?",
    ]

    func testCurrentSchemaShapeMatchesSnapshot() {
        let schema = Schema(versionedSchema: TallySeamCurrentSchema.self)
        var shape: [String: String] = [:]
        for entity in schema.entities {
            shape[entity.name] = entity.attributes.map { attribute in
                var type = String(describing: attribute.valueType)
                let optional = attribute.isOptional || type.hasPrefix("Optional<")
                if type.hasPrefix("Optional<"), type.hasSuffix(">") { type = String(type.dropFirst("Optional<".count).dropLast()) }
                return "\(attribute.name): \(type)\(optional ? "?" : "")"
            }.sorted().joined(separator: ", ")
        }
        XCTAssertEqual(shape, Self.expectedSchemaShape)
        XCTAssertTrue(schema.entities.allSatisfy { $0.relationships.isEmpty }, "models refer to each other by id only")
    }

    func testMigrationStagesLinkEachVersionToTheNext() {
        let schemas = TallySeamMigrationPlan.schemas
        let stages = TallySeamMigrationPlan.stages
        XCTAssertEqual(schemas.map { $0.versionIdentifier }, (1...schemas.count).map { Schema.Version($0, 0, 0) })
        XCTAssertEqual(schemas.last.map { ObjectIdentifier($0) }, ObjectIdentifier(TallySeamCurrentSchema.self))
        XCTAssertEqual(stages.count, schemas.count - 1)
        for (i, stage) in stages.enumerated() where i + 1 < schemas.count {
            var from: (any VersionedSchema.Type)?
            var to: (any VersionedSchema.Type)?
            if case .lightweight(let f, let t) = stage { from = f; to = t }
            if case .custom(let f, let t, _, _) = stage { from = f; to = t }
            XCTAssertEqual(from.map { ObjectIdentifier($0) }, ObjectIdentifier(schemas[i]), "stage \(i) starts at schema \(i + 1)")
            XCTAssertEqual(to.map { ObjectIdentifier($0) }, ObjectIdentifier(schemas[i + 1]), "stage \(i) ends at schema \(i + 2)")
        }
    }

    /// Writes a store with an older schema (V4–V6 use the live model types), then opens it as the app does.
    private func upgrade(_ version: any VersionedSchema.Type, insert: (ModelContext) -> Void) throws -> PersistenceService {
        let folder = FileManager.default.temporaryDirectory.appending(path: "PhaseDMigration-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        roots.append(folder)
        let url = folder.appending(path: "TallySeam.store")
        do {
            let schema = Schema(versionedSchema: version)
            let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let context = ModelContext(old)
            insert(context)
            try context.save()
        }
        return try PersistenceService(storeURL: url)
    }

    func testVersion4To6StoresUpgradeWithDataKept() throws {
        let transactionId = UUID(), investmentId = UUID(), personId = UUID()
        func addTransaction(_ context: ModelContext) {
            context.insert(MoneyTransaction(record: TransactionRecord(id: transactionId, transactionDate: day, amountMinorUnits: 4_321,
                                                                      title: "Synthetic", transactionType: .expense)))
        }
        func addInvestment(_ context: ModelContext) {
            context.insert(Investment(id: investmentId, ticker: "SYNT", name: "Synthetic Index", kind: .stock, shareMicros: 1_000_000,
                                      purchasePriceMinorUnits: 100, currentPriceMinorUnits: 110, currencyCode: "USD"))
        }

        let v4 = try upgrade(TallySeamSchemaV4.self) { addTransaction($0) }
        XCTAssertEqual(try TransactionRepository(context: v4.context).fetch(id: transactionId)?.amountMinorUnits, 4_321)

        let v5 = try upgrade(TallySeamSchemaV5.self) { addTransaction($0); addInvestment($0) }
        XCTAssertEqual(try TransactionRepository(context: v5.context).fetch(id: transactionId)?.amountMinorUnits, 4_321)
        XCTAssertEqual(try v5.context.fetch(FetchDescriptor<Investment>()).first?.id, investmentId)

        let v6 = try upgrade(TallySeamSchemaV6.self) { context in
            addTransaction(context); addInvestment(context)
            context.insert(SplitPerson(id: personId, name: "Sam"))
        }
        XCTAssertEqual(try TransactionRepository(context: v6.context).fetch(id: transactionId)?.amountMinorUnits, 4_321)
        XCTAssertEqual(try v6.context.fetch(FetchDescriptor<Investment>()).first?.id, investmentId)
        XCTAssertEqual(try v6.context.fetch(FetchDescriptor<SplitPerson>()).first?.id, personId)
        XCTAssertEqual(try v6.context.fetchCount(FetchDescriptor<SubscriptionType>()), 0, "the new 7.0.0 table starts empty")
    }
}
