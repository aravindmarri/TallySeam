import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Phase E: restore asks before it changes any amount, and backups in file format v1 (the JSON
/// envelope written up to v1.5) and v2 (the binary file) still restore. Synthetic data only.
@MainActor
final class PhaseEBackupTests: XCTestCase {
    private typealias PayloadChange = (name: String, apply: (inout BackupPayload) -> Void)

    private var roots: [URL] = []
    private let day = Date(timeIntervalSince1970: 1_790_000_000)
    /// Bytes that start like a JPEG. Restore keeps them as the receipt image.
    private let imageBytes = Data([0xFF, 0xD8, 0x01, 0x02])

    private let categoryId = UUID(), methodId = UUID(), receiptId = UUID(), transactionId = UUID()
    private let billId = UUID(), budgetId = UUID(), accountId = UUID(), sessionId = UUID(), statementId = UUID()
    private let lineId = UUID(), matchId = UUID(), investmentId = UUID(), snapshotId = UUID()
    private let personId = UUID(), shareId = UUID(), entryId = UUID(), typeId = UUID(), linkId = UUID()

    override func tearDown() async throws {
        for r in roots { try? FileManager.default.removeItem(at: r) }
        roots = []
    }

    /// Keep the returned PersistenceService for the whole test: a SwiftData context traps once its
    /// container has been released.
    private func makeStore() throws -> (PersistenceService, BackupService, ReceiptStorageService) {
        let persistence = try PersistenceService(inMemory: true)
        try persistence.seedDefaultsIfNeeded()
        let root = FileManager.default.temporaryDirectory.appending(path: "PhaseE-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(root)
        let storage = ReceiptStorageService(rootURL: root)
        return (persistence, BackupService(context: persistence.context, storage: storage), storage)
    }

    private func expectError(_ expected: BackupError, _ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try body(), file: file, line: line) { XCTAssertEqual($0 as? BackupError, expected, file: file, line: line) }
    }

    /// A backup with something in every section and every amount within the limit.
    private func validPayload() -> BackupPayload {
        var p = BackupPayload(exportedAt: day)
        p.categories = [.init(id: categoryId, name: "Synthetic Hobby", symbol: "paintbrush", colorIdentifier: "pink",
                              kind: .expense, isSystemCategory: false, displayOrder: 40)]
        p.paymentMethods = [.init(id: methodId, name: "Synthetic Card", type: PaymentMethodType.creditCard.rawValue,
                                  accountNickname: "Everyday", lastFourDigits: "4242", isActive: true, createdAt: day,
                                  underlyingPaymentMethodId: nil)]
        p.transactions = [TransactionRecord(id: transactionId, transactionDate: day, createdAt: day, updatedAt: day,
                                            amountMinorUnits: 1_234, currencyCode: "USD", merchant: "Synthetic Shop",
                                            title: "Synthetic Shop", notes: "Synthetic note", transactionType: .expense,
                                            categoryId: categoryId, paymentMethodId: methodId, receiptId: receiptId)]
        p.receipts = [.init(id: receiptId, importedAt: day, extractedText: "SYNTHETIC SHOP 12.34", extractedMerchant: "Synthetic Shop",
                            extractedDate: day, extractedTotalMinorUnits: 1_234, currencyCode: "USD", reviewStatus: "reviewed",
                            imageFingerprint: "dhash:00000000000000ee", imageData: imageBytes)]
        p.bills = [.init(id: billId, title: "Synthetic Phone", expectedAmountMinorUnits: 5_000, currencyCode: "USD",
                         categoryId: categoryId, paymentMethodId: methodId, recurrence: RecurrenceRule.monthly.rawValue,
                         customIntervalDays: nil, nextDueDate: day, isActive: true, notes: "Synthetic bill")]
        p.budgets = [.init(id: budgetId, categoryId: categoryId, amountMinorUnits: 40_000, currencyCode: "USD",
                           effectiveStartMonth: day, isActive: true)]

        var r = BackupReconciliationData()
        r.accounts = [.init(id: accountId, institutionName: "Synthetic Bank", nickname: "Card", accountType: "creditCard",
                            lastFourDigits: "4242", currencyCode: "USD", isActive: true, createdAt: day, linkedPaymentMethodId: methodId)]
        r.sessions = [.init(id: sessionId, startedAt: day, finishedAt: day, status: "completed", documentCount: 1, parseIssueCount: 0,
                            confirmedMatchCount: 1, newTransactionCount: 0, rejectedSuggestionCount: 0)]
        r.statements = [.init(id: statementId, sessionId: sessionId, accountId: accountId, originalFilename: "synthetic.pdf",
                              fingerprint: "fp-synthetic-phase-e", documentKind: "creditCardStatement",
                              openingBalance: 0, closingBalance: 1_234, totalDeposits: 0, totalWithdrawals: 0,
                              totalPaymentsAndCredits: 0, totalPurchases: 1_234, totalFees: 0, totalInterest: 0,
                              minimumPayment: 100, currencyCode: "USD", importedAt: day, pageCount: 1, unreadLineCount: 0,
                              reconciliationStatus: "verified")]
        r.lines = [.init(id: lineId, statementId: statementId, transactionDate: day, originalDescription: "SYNTHETIC SHOP",
                         normalizedMerchant: "synthetic shop", amountMinorUnits: 1_234, currencyCode: "USD",
                         direction: StatementDirection.moneyOut.rawValue, kind: StatementLineKind.purchase.rawValue,
                         sourcePage: 1, sourceLine: 1, confidence: 2, isPending: false, wasEditedByUser: false,
                         status: StatementLineStatus.matched.rawValue, matchedTransactionId: transactionId, runningBalance: 1_234)]
        r.matches = [.init(id: matchId, statementTransactionId: lineId, transactionId: transactionId, score: 95, strength: "strong",
                           reasonsText: "Same amount", dateDifferenceDays: 0, amountDifferenceMinorUnits: 0, merchantSimilarity: 100,
                           isAmbiguous: false, isPrimary: true, status: "confirmed", confirmedAt: day, previousAmountMinorUnits: 1_200)]
        p.reconciliation = r

        p.investments = BackupInvestmentData(
            investments: [.init(id: investmentId, ticker: "SYNT", name: "Synthetic Index", kind: InvestmentKind.stock.rawValue,
                                shareMicros: 2_000_000, purchasePriceMinorUnits: 10_000, currentPriceMinorUnits: 12_000,
                                currencyCode: "USD", priceUpdatedAt: day, createdAt: day, notes: "Synthetic holding")],
            snapshots: [.init(id: snapshotId, month: 202611, currencyCode: "USD", cashMinorUnits: 1_000, bankMinorUnits: 2_000,
                              investmentsMinorUnits: 24_000, creditCardDebtMinorUnits: 500, recordedAt: day, notes: "Synthetic month")])
        p.splits = BackupSplitData(
            people: [.init(id: personId, name: "Sam", isActive: true, createdAt: day)],
            shares: [.init(id: shareId, transactionId: transactionId, personId: personId, shareMinorUnits: 600, createdAt: day)],
            entries: [.init(id: entryId, personId: personId, kind: SplitLedgerKind.theyPaidMe.rawValue, amountMinorUnits: 300,
                            currencyCode: "USD", date: day, note: "Synthetic payback", linkedTransactionId: nil, createdAt: day)])
        p.subscriptions = BackupSubscriptionData(
            types: [.init(id: typeId, name: "Synthetic Club", symbol: "star", displayOrder: 50, createdAt: day)],
            links: [.init(id: linkId, targetId: billId, typeId: typeId, createdAt: day)])
        return p
    }

    /// One change per amount field that restore limits. Each puts exactly one amount above the limit.
    private func overLimitChanges() -> [PayloadChange] {
        let over: Int64 = CurrencyMath.maximumMinorUnits + 1
        var c: [PayloadChange] = []
        c.append(("transaction amount", { $0.transactions[0].amountMinorUnits = over }))
        c.append(("receipt total", { $0.receipts[0].extractedTotalMinorUnits = Int64.min }))
        c.append(("bill amount", { $0.bills[0].expectedAmountMinorUnits = over }))
        c.append(("budget amount", { $0.budgets[0].amountMinorUnits = Int64.max }))
        c.append(("statement opening balance", { $0.reconciliation?.statements[0].openingBalance = over }))
        c.append(("statement closing balance", { $0.reconciliation?.statements[0].closingBalance = -over }))
        c.append(("statement deposits", { $0.reconciliation?.statements[0].totalDeposits = over }))
        c.append(("statement withdrawals", { $0.reconciliation?.statements[0].totalWithdrawals = Int64.max }))
        c.append(("statement payments and credits", { $0.reconciliation?.statements[0].totalPaymentsAndCredits = over }))
        c.append(("statement purchases", { $0.reconciliation?.statements[0].totalPurchases = over }))
        c.append(("statement fees", { $0.reconciliation?.statements[0].totalFees = over }))
        c.append(("statement interest", { $0.reconciliation?.statements[0].totalInterest = over }))
        c.append(("statement minimum payment", { $0.reconciliation?.statements[0].minimumPayment = over }))
        c.append(("statement line amount", { $0.reconciliation?.lines[0].amountMinorUnits = over }))
        c.append(("statement line running balance", { $0.reconciliation?.lines[0].runningBalance = Int64.min }))
        c.append(("match amount difference", { $0.reconciliation?.matches[0].amountDifferenceMinorUnits = -over }))
        c.append(("match previous amount", { $0.reconciliation?.matches[0].previousAmountMinorUnits = over }))
        c.append(("investment purchase price", { $0.investments?.investments[0].purchasePriceMinorUnits = over }))
        c.append(("investment current price", { $0.investments?.investments[0].currentPriceMinorUnits = Int64.max }))
        c.append(("snapshot cash", { $0.investments?.snapshots[0].cashMinorUnits = over }))
        c.append(("snapshot bank", { $0.investments?.snapshots[0].bankMinorUnits = over }))
        c.append(("snapshot investments", { $0.investments?.snapshots[0].investmentsMinorUnits = over }))
        c.append(("snapshot card debt", { $0.investments?.snapshots[0].creditCardDebtMinorUnits = over }))
        c.append(("split share", { $0.splits?.shares[0].shareMinorUnits = over }))
        c.append(("settle-up entry", { $0.splits?.entries[0].amountMinorUnits = over }))
        return c
    }

    /// The valid backup with every amount field above the limit.
    private func overLimitPayload() -> BackupPayload {
        var p = validPayload()
        for change in overLimitChanges() { change.apply(&p) }
        return p
    }

    /// Rows of every model in the store.
    private func rowCounts(_ p: PersistenceService) throws -> [String: Int] {
        let c = p.context
        return try [
            "MoneyTransaction": c.fetchCount(FetchDescriptor<MoneyTransaction>()),
            "SpendingCategory": c.fetchCount(FetchDescriptor<SpendingCategory>()),
            "PaymentMethod": c.fetchCount(FetchDescriptor<PaymentMethod>()),
            "Receipt": c.fetchCount(FetchDescriptor<Receipt>()),
            "RecurringBill": c.fetchCount(FetchDescriptor<RecurringBill>()),
            "Budget": c.fetchCount(FetchDescriptor<Budget>()),
            "AppSettings": c.fetchCount(FetchDescriptor<AppSettings>()),
            "FinancialAccount": c.fetchCount(FetchDescriptor<FinancialAccount>()),
            "ImportSession": c.fetchCount(FetchDescriptor<ImportSession>()),
            "ImportedStatement": c.fetchCount(FetchDescriptor<ImportedStatement>()),
            "StatementTransaction": c.fetchCount(FetchDescriptor<StatementTransaction>()),
            "ReconciliationMatch": c.fetchCount(FetchDescriptor<ReconciliationMatch>()),
            "MerchantAlias": c.fetchCount(FetchDescriptor<MerchantAlias>()),
            "Investment": c.fetchCount(FetchDescriptor<Investment>()),
            "MonthlySnapshot": c.fetchCount(FetchDescriptor<MonthlySnapshot>()),
            "SplitPerson": c.fetchCount(FetchDescriptor<SplitPerson>()),
            "TransactionSplit": c.fetchCount(FetchDescriptor<TransactionSplit>()),
            "SplitLedgerEntry": c.fetchCount(FetchDescriptor<SplitLedgerEntry>()),
            "SubscriptionType": c.fetchCount(FetchDescriptor<SubscriptionType>()),
            "SubscriptionLink": c.fetchCount(FetchDescriptor<SubscriptionLink>()),
        ]
    }

    // MARK: Restore preflight

    func testValidBackupNeedsNoConfirmation() throws {
        let payload = validPayload()
        XCTAssertEqual(payload.restorePreflight(), BackupRestorePreflight())
        XCTAssertEqual(try BackupService.restorePreflight(for: payload), BackupRestorePreflight())
        XCTAssertFalse(payload.restorePreflight().needsConfirmation)
    }

    func testPreflightCountsEveryAmountThatRestoreLimits() throws {
        let changes = overLimitChanges()
        XCTAssertEqual(changes.count, 25)
        for change in changes {
            var payload = validPayload()
            change.apply(&payload)
            XCTAssertEqual(payload.restorePreflight().limitedAmounts, 1, change.name)
            XCTAssertEqual(payload.limitingAmounts().limitedAmounts, 1, change.name)
            XCTAssertTrue(payload.restorePreflight().needsConfirmation, change.name)
            XCTAssertNoThrow(try BackupService.restorePreflight(for: payload), "\(change.name): valid once limited")
        }

        let all = overLimitPayload()
        let expected = BackupRestorePreflight(transactionAmounts: 1, receiptTotals: 1, billAmounts: 1, budgetAmounts: 1,
                                              statementAmounts: 13, investmentAmounts: 6, splitAmounts: 2, shortenedTextFields: 0)
        XCTAssertEqual(all.restorePreflight(), expected)
        XCTAssertEqual(try BackupService.restorePreflight(for: all), expected)
        XCTAssertEqual(expected.limitedAmounts, 25)
        XCTAssertEqual(all.limitingAmounts().limitedAmounts, 25, "the preflight and the restore count the same amounts")
    }

    func testPreflightCountsShortenedText() throws {
        var payload = validPayload()
        payload.transactions[0].notes = String(repeating: "n", count: BackupPayload.maximumTextLength + 1)
        let preflight = payload.restorePreflight()
        XCTAssertEqual(preflight.shortenedTextFields, 1)
        XCTAssertEqual(preflight.limitedAmounts, 0)
        XCTAssertFalse(preflight.needsConfirmation, "shortened text alone needs no confirmation")
    }

    func testPreflightRefusesTheSameDataRestoreRefuses() throws {
        var payload = overLimitPayload()
        payload.transactions.append(TransactionRecord(transactionDate: day, amountMinorUnits: -1, title: "Negative", transactionType: .expense))
        expectError(.invalidContents) { _ = try BackupService.restorePreflight(for: payload) }
        let (p, backup, _) = try makeStore()
        let before = try rowCounts(p)
        // Refused data is reported first, so the user is never asked to confirm a backup that can't be restored.
        expectError(.invalidContents) { _ = try backup.restore(payload) }
        expectError(.invalidContents) { _ = try backup.restore(payload, allowingLimitedAmounts: true) }
        XCTAssertEqual(try rowCounts(p), before)
    }

    // MARK: Restore confirmation

    func testRestoreWithoutConfirmationWritesNothing() throws {
        let (p, backup, storage) = try makeStore()
        let before = try rowCounts(p)
        expectError(.limitedAmountsNeedConfirmation) { _ = try backup.restore(overLimitPayload()) }
        XCTAssertEqual(try rowCounts(p), before, "no rows are added")
        XCTAssertFalse(p.context.hasChanges)
        XCTAssertFalse(storage.fileExists(relativePath: ReceiptStorageService.relativePath(for: receiptId)), "no receipt image is written")
        XCTAssertEqual(try storage.orphanedPaths(referenced: []), [])

        // One amount is enough to need confirmation.
        var one = validPayload()
        one.splits?.entries[0].amountMinorUnits = CurrencyMath.maximumMinorUnits + 1
        expectError(.limitedAmountsNeedConfirmation) { _ = try backup.restore(one) }
        XCTAssertEqual(try rowCounts(p), before)
        XCTAssertNotNil(BackupError.limitedAmountsNeedConfirmation.errorDescription)
        XCTAssertTrue(BackupError.limitedAmountsNeedConfirmation.localizedDescription.contains("Nothing was imported"))
    }

    func testConfirmedRestoreLimitsEveryAmount() throws {
        let max = CurrencyMath.maximumMinorUnits
        let (p, backup, storage) = try makeStore()
        let summary = try backup.restore(overLimitPayload(), allowingLimitedAmounts: true)
        XCTAssertEqual(summary.amountsLimited, 25)
        XCTAssertEqual(summary.transactionsAdded, 1)
        XCTAssertEqual(summary.statementsAdded, 1)
        XCTAssertEqual(summary.settleUpEntriesAdded, 1)
        XCTAssertTrue(storage.fileExists(relativePath: ReceiptStorageService.relativePath(for: receiptId)))

        let c = p.context
        XCTAssertEqual(try c.fetch(FetchDescriptor<MoneyTransaction>()).first?.amountMinorUnits, max)
        XCTAssertEqual(try c.fetch(FetchDescriptor<Receipt>()).first?.extractedTotalMinorUnits, -max)
        XCTAssertEqual(try c.fetch(FetchDescriptor<RecurringBill>()).first?.expectedAmountMinorUnits, max)
        XCTAssertEqual(try c.fetch(FetchDescriptor<Budget>()).first?.amountMinorUnits, max)
        let statement = try XCTUnwrap(c.fetch(FetchDescriptor<ImportedStatement>()).first)
        XCTAssertEqual(statement.openingBalance, max)
        XCTAssertEqual(statement.closingBalance, -max)
        XCTAssertEqual(statement.totalDeposits, max)
        XCTAssertEqual(statement.totalWithdrawals, max)
        XCTAssertEqual(statement.totalPaymentsAndCredits, max)
        XCTAssertEqual(statement.totalPurchases, max)
        XCTAssertEqual(statement.totalFees, max)
        XCTAssertEqual(statement.totalInterest, max)
        XCTAssertEqual(statement.minimumPayment, max)
        let line = try XCTUnwrap(c.fetch(FetchDescriptor<StatementTransaction>()).first)
        XCTAssertEqual(line.amountMinorUnits, max)
        XCTAssertEqual(line.runningBalance, -max)
        let match = try XCTUnwrap(c.fetch(FetchDescriptor<ReconciliationMatch>()).first)
        XCTAssertEqual(match.amountDifferenceMinorUnits, -max)
        XCTAssertEqual(match.previousAmountMinorUnits, max)
        let investment = try XCTUnwrap(c.fetch(FetchDescriptor<Investment>()).first)
        XCTAssertEqual(investment.purchasePriceMinorUnits, max)
        XCTAssertEqual(investment.currentPriceMinorUnits, max)
        let snapshot = try XCTUnwrap(c.fetch(FetchDescriptor<MonthlySnapshot>()).first)
        XCTAssertEqual(snapshot.cashMinorUnits, max)
        XCTAssertEqual(snapshot.bankMinorUnits, max)
        XCTAssertEqual(snapshot.investmentsMinorUnits, max)
        XCTAssertEqual(snapshot.creditCardDebtMinorUnits, max)
        XCTAssertEqual(try c.fetch(FetchDescriptor<TransactionSplit>()).first?.shareMinorUnits, max)
        XCTAssertEqual(try c.fetch(FetchDescriptor<SplitLedgerEntry>()).first?.amountMinorUnits, max)
    }

    func testBackupWithinTheLimitRestoresWithoutConfirmation() throws {
        let (p, backup, _) = try makeStore()
        let summary = try backup.restore(validPayload())
        XCTAssertEqual(summary.amountsLimited, 0)
        XCTAssertEqual(summary.transactionsAdded, 1)
        XCTAssertEqual(try TransactionRepository(context: p.context).fetch(id: transactionId)?.amountMinorUnits, 1_234)
    }

    func testSummaryDoesNotClaimSkippedRowsWereRestored() throws {
        let (p, backup, _) = try makeStore()
        _ = try backup.restore(overLimitPayload(), allowingLimitedAmounts: true)
        let again = try backup.restore(overLimitPayload(), allowingLimitedAmounts: true)
        XCTAssertEqual(again.transactionsAdded, 0)
        XCTAssertEqual(again.transactionsSkipped, 1)
        XCTAssertEqual(again.statementsSkipped, 1)
        XCTAssertEqual(again.amountsLimited, 25, "the count covers the backup, not the rows added")

        let message = DataManagementView.summaryMessage(again)
        XCTAssertTrue(message.contains("25 amounts in this backup were above the largest amount TallySeam accepts"))
        XCTAssertTrue(message.contains("where they were added"))
        XCTAssertTrue(message.contains("1 saved statement(s) were already on this iPhone and were skipped."))
        XCTAssertFalse(DataManagementView.summaryMessage(ImportSummary()).contains("above the largest amount"))
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 1, "the second restore added no transaction")
    }

    func testConfirmationMessageStatesTheCountAndTheLimit() {
        // The message spells the limit out in words; keep it in step with the limit itself.
        XCTAssertEqual(CurrencyMath.maximumMinorUnits, 10_000_000_000_000)
        let many = DataManagementView.limitConfirmationMessage(overLimitPayload().restorePreflight())
        XCTAssertTrue(many.contains("25 amounts in this backup are larger than the largest amount TallySeam accepts"))
        XCTAssertTrue(many.contains("100,000,000,000.00"))
        XCTAssertTrue(many.contains("They will be restored at that limit."))
        XCTAssertTrue(many.contains("Choose Cancel to import nothing."))
        let one = DataManagementView.limitConfirmationMessage(BackupRestorePreflight(billAmounts: 1))
        XCTAssertTrue(one.contains("1 amount in this backup is larger"))
        XCTAssertTrue(one.contains("It will be restored at that limit."))
    }

    // MARK: File format v1 and v2

    /// Builds up to v1.5 wrote file format v1: a JSON envelope keyed with the password exactly as
    /// typed. The earliest builds also used the "MyMoneyAI-Backup" tag.
    func testFileFormatV1FromEarlyBuildsRestoresInFull() throws {
        let (source, sourceBackup, _) = try makeStore()
        _ = try sourceBackup.restore(validPayload())
        let payload = try sourceBackup.makePayload(now: day)
        XCTAssertEqual(payload.receipts.first?.imageData, imageBytes)
        XCTAssertNotNil(payload.reconciliation)
        XCTAssertNotNil(payload.investments)
        XCTAssertNotNil(payload.splits)
        XCTAssertNotNil(payload.subscriptions)

        let password = "cafe\u{301}-synthetic"   // "é" typed as "e" plus a combining accent
        XCTAssertFalse(password.utf8.elementsEqual(BackupCrypto.normalizedPassword(password).utf8))
        let file = try BackupCrypto.encrypt(try BackupService.encode(payload), password: password, iterations: 100_000,
                                            format: "MyMoneyAI-Backup", legacyEnvelope: true)
        XCTAssertFalse(file.starts(with: BackupCrypto.binaryMagic))
        let envelope = try JSONDecoder().decode(BackupCrypto.Envelope.self, from: file)
        XCTAssertEqual(envelope.version, BackupCrypto.legacyVersion)
        XCTAssertEqual(envelope.format, "MyMoneyAI-Backup")

        let decoded = try BackupService.decode(try BackupCrypto.decrypt(file, password: password))
        XCTAssertEqual(decoded, payload)
        XCTAssertFalse(decoded.restorePreflight().needsConfirmation)

        let (target, targetBackup, targetStorage) = try makeStore()
        let summary = try targetBackup.restore(decoded)
        XCTAssertEqual(summary.transactionsAdded, 1)
        XCTAssertEqual(summary.receiptsAdded, 1)
        XCTAssertEqual(summary.receiptImagesSkipped, 0)
        XCTAssertEqual(summary.billsAdded, 1)
        XCTAssertEqual(summary.budgetsAdded, 1)
        XCTAssertEqual(summary.paymentMethodsAdded, 1)
        XCTAssertEqual(summary.categoriesAdded, 1, "only the custom category is new")
        XCTAssertEqual(summary.statementsAdded, 1)
        XCTAssertEqual(summary.investmentsAdded, 1)
        XCTAssertEqual(summary.snapshotsAdded, 1)
        XCTAssertEqual(summary.splitPeopleAdded, 1)
        XCTAssertEqual(summary.splitSharesAdded, 1)
        XCTAssertEqual(summary.settleUpEntriesAdded, 1)
        XCTAssertEqual(summary.subscriptionTypesAdded, 1)
        XCTAssertEqual(summary.amountsLimited, 0)

        let restored = try targetBackup.makePayload(now: day)
        XCTAssertEqual(restored.transactions, payload.transactions)
        XCTAssertEqual(restored.receipts, payload.receipts)
        XCTAssertEqual(restored.bills, payload.bills)
        XCTAssertEqual(restored.budgets, payload.budgets)
        XCTAssertEqual(restored.reconciliation?.statements, payload.reconciliation?.statements)
        XCTAssertEqual(restored.reconciliation?.lines, payload.reconciliation?.lines)
        XCTAssertEqual(restored.reconciliation?.matches, payload.reconciliation?.matches)
        XCTAssertEqual(restored.investments, payload.investments)
        XCTAssertEqual(restored.splits, payload.splits)
        XCTAssertEqual(try TransactionRepository(context: target.context).fetch(id: transactionId)?.amountMinorUnits, 1_234)
        XCTAssertEqual(try target.context.fetch(FetchDescriptor<MonthlySnapshot>()).first?.investmentsMinorUnits, 24_000)
        XCTAssertEqual(targetStorage.loadData(relativePath: ReceiptStorageService.relativePath(for: receiptId)), imageBytes)
        XCTAssertEqual(try TransactionRepository(context: source.context).allRecords().count, 1, "the source store is unchanged")
    }

    func testBinaryFileWithVersion1HeaderIsNotABackup() throws {
        // A binary file is never older than version 2, so version 1 there means the file isn't a backup.
        var file = BackupCrypto.binaryMagic
        file.append(try JSONEncoder().encode(BackupCrypto.Header(format: BackupCrypto.format, version: BackupCrypto.legacyVersion,
                                                                 kdf: BackupCrypto.kdfName, iterations: 100_000, salt: Data(count: 16),
                                                                 cipher: BackupCrypto.cipherName)))
        file.append(Data("\n".utf8))
        file.append(Data(count: 64))
        expectError(.notABackup) { _ = try BackupCrypto.decrypt(file, password: "synthetic-pass") }
    }

    func testPayloadSchemaVersionZeroIsInvalid() throws {
        let zero = UpdateCompatibilityTests.frozenV1Backup.replacingOccurrences(of: "\"schemaVersion\":1", with: "\"schemaVersion\":0")
        XCTAssertNotEqual(zero, UpdateCompatibilityTests.frozenV1Backup)
        let payload = try BackupService.decode(Data(zero.utf8))
        XCTAssertEqual(payload.schemaVersion, 0)
        expectError(.invalidContents) { try payload.validate() }
        expectError(.invalidContents) { _ = try BackupService.restorePreflight(for: payload) }
        let (p, backup, _) = try makeStore()
        expectError(.invalidContents) { _ = try backup.restore(payload) }
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "nothing is imported")
    }
}
