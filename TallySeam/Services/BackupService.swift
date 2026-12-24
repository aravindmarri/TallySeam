import Foundation
import ImageIO
import SwiftData

/// Everything a backup contains. Settings and the app lock are device preferences and are not included.
struct BackupPayload: Codable, Equatable, Sendable {
    struct CategoryItem: Codable, Equatable, Sendable {
        var id: UUID; var name: String; var symbol: String; var colorIdentifier: String
        var kind: CategoryKind; var isSystemCategory: Bool; var displayOrder: Int
    }
    struct PaymentMethodItem: Codable, Equatable, Sendable {
        var id: UUID; var name: String; var type: String; var accountNickname: String?
        var lastFourDigits: String?; var isActive: Bool; var createdAt: Date; var underlyingPaymentMethodId: UUID?
    }
    struct ReceiptItem: Codable, Equatable, Sendable {
        var id: UUID; var importedAt: Date; var extractedText: String?; var extractedMerchant: String?
        var extractedDate: Date?; var extractedTotalMinorUnits: Int64?; var currencyCode: String?
        var reviewStatus: String; var imageFingerprint: String?
        /// JPEG data; nil if the image file was missing when the backup was made.
        var imageData: Data?
    }
    struct BillItem: Codable, Equatable, Sendable {
        var id: UUID; var title: String; var expectedAmountMinorUnits: Int64?; var currencyCode: String
        var categoryId: UUID?; var paymentMethodId: UUID?; var recurrence: String; var customIntervalDays: Int?
        var nextDueDate: Date; var isActive: Bool; var notes: String?
    }
    struct BudgetItem: Codable, Equatable, Sendable {
        var id: UUID; var categoryId: UUID?; var amountMinorUnits: Int64; var currencyCode: String
        var effectiveStartMonth: Date; var isActive: Bool
    }

    /// The payload version this build writes and the newest it restores. Raise it whenever a
    /// section is added that an older build would silently drop.
    static let currentSchemaVersion = 2
    /// What a backup is marked with unless it holds something an older build can't read. A one-time bill (2.2) is the
    /// only such thing: its repeat rule is unknown before 2.2, so a backup with one is version 2 and an older build
    /// says it is too new instead of calling it damaged.
    static let compatibleSchemaVersion = 1
    /// The longest free-text field a restore keeps; longer text is shortened to this length.
    static let maximumTextLength = 10_000
    /// The longest statement file name a restore keeps.
    static let maximumFilenameLength = 1_000

    var schemaVersion = BackupPayload.compatibleSchemaVersion
    var exportedAt: Date
    var categories: [CategoryItem] = []
    var paymentMethods: [PaymentMethodItem] = []
    var transactions: [TransactionRecord] = []
    var receipts: [ReceiptItem] = []
    var bills: [BillItem] = []
    var budgets: [BudgetItem] = []
    /// Statement import data. Absent in backups made before statement import.
    var reconciliation: BackupReconciliationData?
    /// Investments and monthly snapshots. Absent in backups made before investments.
    var investments: BackupInvestmentData?
    /// People, split shares and settle-up entries. Absent in backups made before splits.
    var splits: BackupSplitData?
    /// Subscription types and links. Absent in backups made before subscription types.
    var subscriptions: BackupSubscriptionData?
    /// Auto-pay, reminder, start, trial and cancellation details of bills (schema 14.0.0). Absent in backups made
    /// before them. An older build skips the section and restores every bill, so the payload version stays 1.
    var billTerms: [BillTermsRecord]?
    /// Tally Daily review history (days and what the user declared; no amounts). Absent in backups
    /// made before Tally Daily. An older build skips it, which loses only review history, so the
    /// payload version stays 1 and older builds keep restoring everything else.
    var dailyReviews: BackupDailyReviewData?
    /// Unfinished Quick Capture entries saved to the Financial Inbox (schema 9.0.0). Absent in backups
    /// made before drafts. An older build skips it, which loses only drafts, so the payload version stays 1.
    var drafts: BackupInboxDraftData?
    /// Achievement history (schema 10.0.0): ids, days, dates and small counts, never amounts. Absent in
    /// backups made before it. An older build skips it, which loses only achievement history, so the
    /// payload version stays 1.
    var achievements: BackupAchievementData?
    /// Money set aside inside a month's budget (schema 11.0.0). Absent in backups made before it. An
    /// older build skips it, which loses only reserves, so the payload version stays 1.
    var reserves: BackupReserveData?
    /// Savings goals and their contributions (schema 11.0.0, Phase 14). Optional for the same reason.
    var goals: BackupGoalData?
    /// Exchange rates the user entered and transfers abroad (schema 11.0.0, Phase 15). Optional for the same reason.
    var global: BackupGlobalData?
    /// Transaction purposes, loans, loan payments and personal debts (schema 12.0.0). Absent in backups made before
    /// them. An older build skips the section and restores every transaction, which then counts by its type as it did
    /// before purposes existed, so the payload version stays 1.
    var liabilities: BackupLiabilityData?

    /// Rejects data the app could never have produced. Nothing is imported if this fails.
    /// A backup from a newer payload version throws `unsupportedVersion`.
    func validate() throws {
        guard schemaVersion >= 1 else { throw BackupError.invalidContents }
        guard schemaVersion <= BackupPayload.currentSchemaVersion else { throw BackupError.unsupportedVersion }
        let maxText = BackupPayload.maximumTextLength
        let maxAmount = CurrencyMath.maximumMinorUnits
        func ok(_ s: String?) -> Bool { (s?.count ?? 0) <= maxText }
        func unique(_ ids: [UUID]) -> Bool { Set(ids).count == ids.count }
        let transactionsValid = transactions.allSatisfy {
            (0...maxAmount).contains($0.amountMinorUnits) && !$0.currencyCode.isEmpty && ok($0.title) && ok($0.notes) && ok($0.merchant)
        }
        let billsValid = bills.allSatisfy {
            (1...maxAmount).contains($0.expectedAmountMinorUnits ?? 1) && RecurrenceRule(rawValue: $0.recurrence) != nil && ok($0.title)
        }
        let budgetsValid = budgets.allSatisfy { (1...maxAmount).contains($0.amountMinorUnits) }
        let receiptsValid = receipts.allSatisfy { CurrencyMath.isWithinLimit($0.extractedTotalMinorUnits ?? 0) }
        let idsUnique = unique(transactions.map(\.id)) && unique(receipts.map(\.id)) && unique(categories.map(\.id))
            && unique(paymentMethods.map(\.id)) && unique(bills.map(\.id)) && unique(budgets.map(\.id))
        guard transactionsValid, billsValid, budgetsValid, receiptsValid, idsUnique,
              categories.allSatisfy({ !$0.name.isEmpty && ok($0.name) }),
              paymentMethods.allSatisfy({ !$0.name.isEmpty && ok($0.name) })
        else { throw BackupError.invalidContents }
        // Checked here too, so a bad section is refused before any receipt image is written.
        try reconciliation?.validate()
        try investments?.validate()
        try splits?.validate()
        try subscriptions?.validate()
        if let billTerms {
            let billIds = Set(bills.map(\.id))
            guard unique(billTerms.map(\.billId)), billTerms.allSatisfy({ billIds.contains($0.billId) && $0.validate() }) else {
                throw BackupError.invalidContents
            }
        }
        try dailyReviews?.validate(exportedAt: exportedAt)
        try drafts?.validate()
        try achievements?.validate(exportedAt: exportedAt)
        try reserves?.validate()
        try goals?.validate()
        try global?.validate()
        try liabilities?.validate(transactions: transactions)
    }
}

extension BackupPayload {
    /// A copy with over-long free text shortened to `maximumTextLength` (statement file names to
    /// `maximumFilenameLength`), and how many fields were shortened. Statement import and manual
    /// entry don't limit these fields, so restore shortens them instead of refusing the whole backup.
    func shorteningLongText() -> (payload: BackupPayload, shortenedFields: Int) {
        var p = self
        var n = 0
        for (i, t) in p.transactions.enumerated() {
            if let v = Self.shortened(t.title) { p.transactions[i].title = v; n += 1 }
            if let v = Self.shortened(t.notes) { p.transactions[i].notes = v; n += 1 }
            if let v = Self.shortened(t.merchant) { p.transactions[i].merchant = v; n += 1 }
        }
        for (i, r) in p.receipts.enumerated() {
            if let v = Self.shortened(r.extractedMerchant) { p.receipts[i].extractedMerchant = v; n += 1 }
        }
        for (i, b) in p.bills.enumerated() {
            if let v = Self.shortened(b.title) { p.bills[i].title = v; n += 1 }
            if let v = Self.shortened(b.notes) { p.bills[i].notes = v; n += 1 }
        }
        for (i, c) in p.categories.enumerated() {
            if let v = Self.shortened(c.name) { p.categories[i].name = v; n += 1 }
        }
        for (i, m) in p.paymentMethods.enumerated() {
            if let v = Self.shortened(m.name) { p.paymentMethods[i].name = v; n += 1 }
            if let v = Self.shortened(m.accountNickname) { p.paymentMethods[i].accountNickname = v; n += 1 }
        }
        if var r = p.reconciliation {
            for (i, a) in r.accounts.enumerated() {
                if let v = Self.shortened(a.institutionName) { r.accounts[i].institutionName = v; n += 1 }
                if let v = Self.shortened(a.nickname) { r.accounts[i].nickname = v; n += 1 }
            }
            for (i, s) in r.statements.enumerated() {
                if let v = Self.shortened(s.originalFilename, limit: BackupPayload.maximumFilenameLength) {
                    r.statements[i].originalFilename = v; n += 1
                }
            }
            for (i, l) in r.lines.enumerated() {
                if let v = Self.shortened(l.originalDescription) { r.lines[i].originalDescription = v; n += 1 }
                if let v = Self.shortened(l.normalizedMerchant) { r.lines[i].normalizedMerchant = v; n += 1 }
            }
            for (i, m) in r.matches.enumerated() {
                if let v = Self.shortened(m.reasonsText) { r.matches[i].reasonsText = v; n += 1 }
            }
            p.reconciliation = r
        }
        if var inv = p.investments {
            for (i, item) in inv.investments.enumerated() {
                if let v = Self.shortened(item.name) { inv.investments[i].name = v; n += 1 }
                if let v = Self.shortened(item.notes) { inv.investments[i].notes = v; n += 1 }
            }
            for (i, s) in inv.snapshots.enumerated() {
                if let v = Self.shortened(s.notes) { inv.snapshots[i].notes = v; n += 1 }
            }
            p.investments = inv
        }
        if var sp = p.splits {
            for (i, e) in sp.entries.enumerated() {
                if let v = Self.shortened(e.note) { sp.entries[i].note = v; n += 1 }
            }
            p.splits = sp
        }
        return (p, n)
    }

    /// A copy with every amount above `CurrencyMath.maximumMinorUnits` brought down to it (signed
    /// balances and totals to ±the cap), and how many amounts were changed. Builds before the cap
    /// stored and backed up larger amounts (an OCR misread, a pasted card number), so restore limits
    /// them as export does instead of refusing the whole backup. Amounts that are never negative are
    /// only capped from above: a negative one is still refused by `validate`.
    func limitingAmounts() -> (payload: BackupPayload, limitedAmounts: Int) {
        let result = limitingAmountsBySection()
        return (result.payload, result.counts.limitedAmounts)
    }

    /// `limitingAmounts`, with how many amounts were changed in each section. `shortenedTextFields`
    /// in `counts` is always 0 here.
    func limitingAmountsBySection() -> (payload: BackupPayload, counts: BackupRestorePreflight) {
        var p = self
        var counts = BackupRestorePreflight()
        var n = 0
        let maxAmount = CurrencyMath.maximumMinorUnits
        func capAmount(_ v: inout Int64) {
            if v > maxAmount { v = maxAmount; n += 1 }
        }
        func capOptionalAmount(_ v: inout Int64?) {
            if let x = v, x > maxAmount { v = maxAmount; n += 1 }
        }
        func limitSigned(_ v: inout Int64?) {
            if let x = v, BackupPayload.limited(x) != x { v = BackupPayload.limited(x); n += 1 }
        }
        for i in p.transactions.indices { capAmount(&p.transactions[i].amountMinorUnits) }
        counts.transactionAmounts = n
        n = 0
        for i in p.receipts.indices { limitSigned(&p.receipts[i].extractedTotalMinorUnits) }
        counts.receiptTotals = n
        n = 0
        for i in p.bills.indices { capOptionalAmount(&p.bills[i].expectedAmountMinorUnits) }
        counts.billAmounts = n
        n = 0
        for i in p.budgets.indices { capAmount(&p.budgets[i].amountMinorUnits) }
        counts.budgetAmounts = n
        n = 0
        if var r = p.reconciliation {
            for i in r.statements.indices {
                limitSigned(&r.statements[i].openingBalance)
                limitSigned(&r.statements[i].closingBalance)
                limitSigned(&r.statements[i].totalDeposits)
                limitSigned(&r.statements[i].totalWithdrawals)
                limitSigned(&r.statements[i].totalPaymentsAndCredits)
                limitSigned(&r.statements[i].totalPurchases)
                limitSigned(&r.statements[i].totalFees)
                limitSigned(&r.statements[i].totalInterest)
                limitSigned(&r.statements[i].minimumPayment)
            }
            for i in r.lines.indices {
                capAmount(&r.lines[i].amountMinorUnits)
                limitSigned(&r.lines[i].runningBalance)
            }
            for i in r.matches.indices {
                let difference = r.matches[i].amountDifferenceMinorUnits
                if BackupPayload.limited(difference) != difference {
                    r.matches[i].amountDifferenceMinorUnits = BackupPayload.limited(difference); n += 1
                }
                capOptionalAmount(&r.matches[i].previousAmountMinorUnits)
            }
            p.reconciliation = r
        }
        counts.statementAmounts = n
        n = 0
        if var inv = p.investments {
            for i in inv.investments.indices {
                capAmount(&inv.investments[i].purchasePriceMinorUnits)
                capAmount(&inv.investments[i].currentPriceMinorUnits)
            }
            for i in inv.snapshots.indices {
                capAmount(&inv.snapshots[i].cashMinorUnits)
                capAmount(&inv.snapshots[i].bankMinorUnits)
                capAmount(&inv.snapshots[i].investmentsMinorUnits)
                capAmount(&inv.snapshots[i].creditCardDebtMinorUnits)
            }
            p.investments = inv
        }
        counts.investmentAmounts = n
        n = 0
        if var sp = p.splits {
            for i in sp.shares.indices { capAmount(&sp.shares[i].shareMinorUnits) }
            for i in sp.entries.indices { capAmount(&sp.entries[i].amountMinorUnits) }
            p.splits = sp
        }
        counts.splitAmounts = n
        return (p, counts)
    }

    /// The payload a restore writes (long text shortened, then amounts above the limit brought down
    /// to it) and what that changed. Restore and its preflight both use this, so their counts
    /// always agree.
    func preparedForRestore() -> (payload: BackupPayload, preflight: BackupRestorePreflight) {
        let shortened = shorteningLongText()
        let limited = shortened.payload.limitingAmountsBySection()
        var preflight = limited.counts
        preflight.shortenedTextFields = shortened.shortenedFields
        return (limited.payload, preflight)
    }

    /// What restoring this backup would change. Pure: reads nothing and writes nothing.
    func restorePreflight() -> BackupRestorePreflight {
        preparedForRestore().preflight
    }

    /// `v` clamped to ±`CurrencyMath.maximumMinorUnits`.
    static func limited(_ v: Int64) -> Int64 {
        Swift.min(Swift.max(v, -CurrencyMath.maximumMinorUnits), CurrencyMath.maximumMinorUnits)
    }

    /// `s` cut to `limit` characters, or nil when it already fits.
    private static func shortened(_ s: String?, limit: Int = BackupPayload.maximumTextLength) -> String? {
        guard let s, s.utf8.count > limit, s.count > limit else { return nil }
        return String(s.prefix(limit))
    }
}

/// What a restore would change, worked out before anything is written. The counts cover the whole
/// backup, including rows that restore later skips because they are already on this iPhone.
struct BackupRestorePreflight: Equatable, Sendable {
    /// Transaction amounts above `CurrencyMath.maximumMinorUnits`.
    var transactionAmounts = 0
    /// Receipt totals beyond ±`CurrencyMath.maximumMinorUnits`.
    var receiptTotals = 0
    var billAmounts = 0
    var budgetAmounts = 0
    /// Statement totals and balances, statement line amounts and balances, and match amounts.
    var statementAmounts = 0
    /// Investment prices and monthly snapshot balances.
    var investmentAmounts = 0
    /// Split shares and settle-up entries.
    var splitAmounts = 0
    /// Text fields longer than a restore keeps. They are shortened.
    var shortenedTextFields = 0

    /// Every amount a restore would bring down to the limit.
    var limitedAmounts: Int {
        transactionAmounts + receiptTotals + billAmounts + budgetAmounts + statementAmounts + investmentAmounts + splitAmounts
    }

    /// True when restoring would change amounts, so the user must confirm first.
    var needsConfirmation: Bool { limitedAmounts > 0 }
}

/// What Delete All Data finished. Records are always all gone when it returns; image files are
/// removed after that, and can fail separately (for example a locked or damaged folder).
struct DeleteAllDataResult: Equatable, Sendable {
    /// Receipt image files still on this iPhone; nil when the folder couldn't be read.
    var remainingImageFiles: Int?
    /// Family snapshots still on this iPhone. Removed after the records, by the screen that asked.
    var remainingFamilyFiles = 0
    /// True while files that waited outside the records couldn't be removed: ones shared with TallySeam, payments from
    /// Apple Watch or Tally Tap, or the widgets' copy. Removed after the records too.
    var remainingWaitingFiles = false

    var isComplete: Bool { remainingImageFiles == 0 && !canTryAgain }
    /// What the screen that asked can try once more right away. Receipt images are when TallySeam next opens.
    var canTryAgain: Bool { remainingFamilyFiles > 0 || remainingWaitingFiles }

    var message: String {
        if isComplete { return "All data was deleted." }
        var parts = ["Your records were deleted, but not everything is gone yet."]
        if remainingImageFiles != 0 { parts.append("Some receipt image files couldn't be removed. TallySeam will try again the next time it opens.") }
        if remainingFamilyFiles > 0 {
            parts.append(FamilySnapshotStore.NotRemoved(files: remainingFamilyFiles).errorDescription ?? "")
        }
        if remainingWaitingFiles { parts.append("Files shared with TallySeam or payments waiting for the Financial Inbox couldn't be removed. Try again.") }
        return parts.joined(separator: " ")
    }
}

/// What an import added and skipped.
struct ImportSummary: Equatable, Sendable {
    var transactionsAdded = 0
    var transactionsSkipped = 0
    var categoriesAdded = 0
    var paymentMethodsAdded = 0
    var receiptsAdded = 0
    var billsAdded = 0
    var budgetsAdded = 0
    /// Budgets imported as paused because an active budget for the same category and currency already exists.
    var budgetsPaused = 0
    var statementsAdded = 0
    /// Statements already on the device (same id or same file).
    var statementsSkipped = 0
    var investmentsAdded = 0
    var snapshotsAdded = 0
    /// Snapshots already on the device, or for a month and currency that already has one.
    var snapshotsSkipped = 0
    var splitPeopleAdded = 0
    var splitSharesAdded = 0
    var settleUpEntriesAdded = 0
    var subscriptionTypesAdded = 0
    var dailyReviewsAdded = 0
    var draftsAdded = 0
    /// Drafts not added because this iPhone already holds the most drafts it keeps.
    var draftsSkipped = 0
    /// Achievement facts added (earned achievements and the habits they count). Already earned here, or
    /// unknown to this build, they are skipped.
    var achievementFactsAdded = 0
    var reservesAdded = 0
    /// Reserves not added because this iPhone already holds the most it keeps.
    var reservesSkipped = 0
    var goalsAdded = 0
    var goalContributionsAdded = 0
    /// Goals or contributions not added (over the device limit, or a contribution whose goal isn't here).
    var goalItemsSkipped = 0
    var exchangeRatesAdded = 0
    var remittancesAdded = 0
    /// Rates or transfer records not added because this iPhone already holds the most it keeps.
    var globalItemsSkipped = 0
    var loansAdded = 0
    var loanPaymentsAdded = 0
    var personalDebtsAdded = 0
    var purposesAdded = 0
    /// Loan or debt rows not added: already here, over a device limit, or pointing at a record that isn't in this restore.
    var liabilityItemsSkipped = 0
    /// Loans added without some of their payments, because those transactions were already on this iPhone.
    var loansMissingPayments = 0
    /// Receipts restored without their image because it wasn't a JPEG or was too large.
    var receiptImagesSkipped = 0
    /// Text fields shortened to the longest length a restore keeps.
    var textFieldsShortened = 0
    /// Amounts in the backup above the largest amount the app accepts. Each was restored at that
    /// limit where its row was added; rows skipped as already on this iPhone are counted too.
    var amountsLimited = 0
}

/// Checks a receipt image from a backup before it is written. Reads only the image header through
/// ImageIO and never decodes pixels, so an oversized image can't exhaust memory here.
enum BackupImageCheck {
    /// Receipt images the app stores are JPEGs of at most 2400 px, well under these limits.
    static let maximumBytes = 25 * 1024 * 1024
    static let maximumPixels = 4_096

    /// True for JPEG data within the limits. Data that starts like a JPEG but whose header ImageIO
    /// can't read is kept: nothing can be decoded from it either.
    static func isRestorable(_ data: Data) -> Bool {
        guard !data.isEmpty, data.count <= maximumBytes, data.starts(with: [0xFF, 0xD8]) else { return false }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return true }
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        return width <= maximumPixels && height <= maximumPixels
    }
}

/// A backup being exported. Built on the main actor from the store, without receipt images;
/// `makeFile` then reads the images, encodes and encrypts, and can run off the main actor.
struct BackupExportJob: Sendable {
    /// Receipts carry no image data yet.
    var payload: BackupPayload
    /// The stored image path of each receipt.
    var imagePaths: [UUID: String]
    var storage: ReceiptStorageService

    /// The payload with every receipt image that could be read. File I/O only.
    func payloadWithImages() -> BackupPayload {
        var p = payload
        for i in p.receipts.indices {
            p.receipts[i].imageData = imagePaths[p.receipts[i].id].flatMap { storage.loadData(relativePath: $0) }
        }
        return p
    }

    /// Reads the receipt images, then encodes and encrypts the backup.
    func makeFile(password: String) throws -> BackupFile {
        let plaintext: Data
        let missing: Int
        do {
            let full = payloadWithImages()
            missing = full.receipts.filter { $0.imageData == nil }.count
            plaintext = try BackupService.encode(full)
        }
        // A backup is only worth keeping if it can be restored, so it is checked here the way a restore checks it.
        let restorable = (try? BackupService.restorePreflight(for: payload)) != nil
        return BackupFile(data: try BackupCrypto.encrypt(plaintext, password: password), missingImages: missing, isRestorable: restorable)
    }
}

/// An encrypted backup ready to save.
struct BackupFile: Sendable {
    var data: Data
    /// Receipts whose image file couldn't be read, so the backup has no image for them.
    var missingImages: Int
    /// False when this version of TallySeam would refuse to import it. The person is told before relying on it.
    var isRestorable = true
}

/// Reads only the payload version, to tell a newer backup from a damaged one.
private struct BackupVersionProbe: Decodable {
    var schemaVersion: Int
}

/// Builds and restores backups, deletes all data, and cleans up unattached receipts.
///
/// Import only ever **adds**: items whose id already exists are skipped and nothing on the device
/// is changed or deleted. Categories are matched by id, then by name and kind, so a backup restores
/// correctly onto a fresh install whose default categories have different ids.
@MainActor
final class BackupService {
    private let context: ModelContext
    private let storage: ReceiptStorageService

    private let logger: any AppLogger

    init(context: ModelContext, storage: ReceiptStorageService, logger: any AppLogger = DiagnosticsService.shared) {
        self.context = context
        self.storage = storage
        self.logger = logger
    }

    // MARK: Export

    /// The complete payload, receipt images included.
    func makePayload(now: Date = .now) throws -> BackupPayload {
        try makeExportJob(now: now).payloadWithImages()
    }

    /// Reads the store on the main actor. The receipt images are read later by `BackupExportJob`.
    func makeExportJob(now: Date = .now) throws -> BackupExportJob {
        try logger.measure(.backupCreate) { try buildJob(now: now) }
    }

    private func buildJob(now: Date) throws -> BackupExportJob {
        var p = BackupPayload(exportedAt: now)
        p.categories = try context.fetch(FetchDescriptor<SpendingCategory>(sortBy: [SortDescriptor(\.displayOrder)])).map {
            .init(id: $0.id, name: $0.name, symbol: $0.symbol, colorIdentifier: $0.colorIdentifier, kind: $0.kind,
                  isSystemCategory: $0.isSystemCategory, displayOrder: $0.displayOrder)
        }
        p.paymentMethods = try context.fetch(FetchDescriptor<PaymentMethod>()).map {
            .init(id: $0.id, name: $0.name, type: $0.typeRaw, accountNickname: $0.accountNickname, lastFourDigits: $0.lastFourDigits,
                  isActive: $0.isActive, createdAt: $0.createdAt, underlyingPaymentMethodId: $0.underlyingPaymentMethodId)
        }
        p.transactions = try context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record).sorted { $0.transactionDate < $1.transactionDate }
        // Amounts stored before the cap existed are written at the cap, so the backup still restores.
        let receipts = try context.fetch(FetchDescriptor<Receipt>())
        p.receipts = receipts.map {
            .init(id: $0.id, importedAt: $0.importedAt, extractedText: $0.extractedText, extractedMerchant: $0.extractedMerchant,
                  extractedDate: $0.extractedDate, extractedTotalMinorUnits: $0.extractedTotalMinorUnits.map(BackupPayload.limited),
                  currencyCode: $0.currencyCode, reviewStatus: $0.reviewStatusRaw, imageFingerprint: $0.imageFingerprint, imageData: nil)
        }
        let imagePaths = Dictionary(receipts.map { ($0.id, $0.imageRelativePath) }, uniquingKeysWith: { first, _ in first })
        p.bills = try context.fetch(FetchDescriptor<RecurringBill>()).map {
            .init(id: $0.id, title: $0.title, expectedAmountMinorUnits: $0.expectedAmountMinorUnits.map(BackupPayload.limited),
                  currencyCode: $0.currencyCode, categoryId: $0.categoryId, paymentMethodId: $0.paymentMethodId, recurrence: $0.recurrenceRaw,
                  customIntervalDays: $0.customIntervalDays, nextDueDate: $0.nextDueDate, isActive: $0.isActive, notes: $0.notes)
        }
        p.budgets = try context.fetch(FetchDescriptor<Budget>()).map {
            .init(id: $0.id, categoryId: $0.categoryId, amountMinorUnits: BackupPayload.limited($0.amountMinorUnits), currencyCode: $0.currencyCode,
                  effectiveStartMonth: $0.effectiveStartMonth, isActive: $0.isActive)
        }
        let reconciliation = try BackupReconciliationData.make(from: context)
        p.reconciliation = reconciliation.isEmpty ? nil : reconciliation
        let investments = try BackupInvestmentData.make(from: context)
        p.investments = investments.isEmpty ? nil : investments
        let splits = try BackupSplitData.make(from: context)
        p.splits = splits.isEmpty ? nil : splits
        let subscriptions = try BackupSubscriptionData.make(from: context)
        // Types alone count too: a custom or renamed type with nothing linked yet is kept.
        p.subscriptions = subscriptions.isEmpty ? nil : subscriptions
        let billIds = Set(p.bills.map(\.id))
        let terms = try BillTermsStore.all(context: context).filter { billIds.contains($0.billId) && $0.validate() }
        p.billTerms = terms.isEmpty ? nil : terms
        if p.bills.contains(where: { $0.recurrence == RecurrenceRule.once.rawValue }) { p.schemaVersion = BackupPayload.currentSchemaVersion }
        let dailyReviews = try BackupDailyReviewData.make(from: context)
        p.dailyReviews = dailyReviews.isEmpty ? nil : dailyReviews
        let drafts = try BackupInboxDraftData.make(from: context)
        p.drafts = drafts.isEmpty ? nil : drafts
        let achievements = try BackupAchievementData.make(from: context)
        p.achievements = achievements.isEmpty ? nil : achievements
        let reserves = try BackupReserveData.make(from: context)
        p.reserves = reserves.isEmpty ? nil : reserves
        let goals = try BackupGoalData.make(from: context)
        p.goals = goals.isEmpty ? nil : goals
        let global = try BackupGlobalData.make(from: context)
        p.global = global.isEmpty ? nil : global
        let liabilities = try BackupLiabilityData.make(from: context)
        p.liabilities = liabilities.isEmpty ? nil : liabilities
        return BackupExportJob(payload: p, imagePaths: imagePaths, storage: storage)
    }

    nonisolated static func encode(_ payload: BackupPayload) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(payload)
    }

    nonisolated static func decode(_ data: Data) throws -> BackupPayload {
        do { return try JSONDecoder().decode(BackupPayload.self, from: data) } catch {
            // A newer app may have changed the payload so it no longer decodes here: say so.
            if let probe = try? JSONDecoder().decode(BackupVersionProbe.self, from: data),
               probe.schemaVersion > BackupPayload.currentSchemaVersion {
                throw BackupError.unsupportedVersion
            }
            throw BackupError.invalidContents
        }
    }

    // MARK: Import

    /// Checks a decoded backup as `restore` does and reports what restoring it would change.
    /// Writes nothing, and throws the same errors `restore` throws for data it refuses.
    /// Safe to run off the main actor.
    nonisolated static func restorePreflight(for payload: BackupPayload) throws -> BackupRestorePreflight {
        let prepared = payload.preparedForRestore()
        try prepared.payload.validate()
        return prepared.preflight
    }

    /// Adds the backup's items to this iPhone. Amounts are never changed without the user's
    /// confirmation: when the backup has amounts above the limit and `allowingLimitedAmounts` is
    /// false, this throws `limitedAmountsNeedConfirmation` before anything is written.
    @discardableResult
    func restore(_ payload: BackupPayload, allowingLimitedAmounts: Bool = false) throws -> ImportSummary {
        try logger.measure(.backupRestore) { try performRestore(payload, allowingLimitedAmounts: allowingLimitedAmounts) }
    }

    private func performRestore(_ original: BackupPayload, allowingLimitedAmounts: Bool) throws -> ImportSummary {
        let prepared = original.preparedForRestore()
        let payload = prepared.payload
        try payload.validate()
        // Checked before any record or receipt image is written.
        guard allowingLimitedAmounts || !prepared.preflight.needsConfirmation else {
            throw BackupError.limitedAmountsNeedConfirmation
        }
        var summary = ImportSummary()
        summary.textFieldsShortened = prepared.preflight.shortenedTextFields
        summary.amountsLimited = prepared.preflight.limitedAmounts
        var writtenImages: [String] = []
        do {
            let categoryMap = try restoreCategories(payload.categories, summary: &summary)
            func mapCategory(_ id: UUID?) -> UUID? { id.flatMap { categoryMap[$0] } }

            let existingMethods = Set(try context.fetch(FetchDescriptor<PaymentMethod>()).map(\.id))
            for m in payload.paymentMethods where !existingMethods.contains(m.id) {
                context.insert(PaymentMethod(id: m.id, name: m.name, type: PaymentMethodType(rawValue: m.type) ?? .other,
                                             accountNickname: m.accountNickname, lastFourDigits: m.lastFourDigits, isActive: m.isActive,
                                             createdAt: m.createdAt, underlyingPaymentMethodId: m.underlyingPaymentMethodId))
                summary.paymentMethodsAdded += 1
            }

            let existingReceipts = Set(try context.fetch(FetchDescriptor<Receipt>()).map(\.id))
            for r in payload.receipts where !existingReceipts.contains(r.id) {
                let path = ReceiptStorageService.relativePath(for: r.id)
                if let data = r.imageData {
                    // Anything but a normal-sized JPEG is left out; the receipt shows no image.
                    if BackupImageCheck.isRestorable(data) {
                        try storage.save(jpegData: data, id: r.id)
                        writtenImages.append(path)
                    } else {
                        summary.receiptImagesSkipped += 1
                    }
                }
                let receipt = Receipt(id: r.id, imageRelativePath: path, importedAt: r.importedAt, imageFingerprint: r.imageFingerprint)
                receipt.extractedText = r.extractedText; receipt.extractedMerchant = r.extractedMerchant
                receipt.extractedDate = r.extractedDate; receipt.extractedTotalMinorUnits = r.extractedTotalMinorUnits
                receipt.currencyCode = r.currencyCode; receipt.reviewStatusRaw = r.reviewStatus
                context.insert(receipt)
                summary.receiptsAdded += 1
            }

            let existingTransactions = Set(try context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.id))
            var addedTransactionIds = Set<UUID>()
            for t in payload.transactions {
                guard !existingTransactions.contains(t.id) else { summary.transactionsSkipped += 1; continue }
                addedTransactionIds.insert(t.id)
                var r = t
                r.categoryId = mapCategory(t.categoryId)
                context.insert(MoneyTransaction(record: r))
                summary.transactionsAdded += 1
            }

            let existingBills = Set(try context.fetch(FetchDescriptor<RecurringBill>()).map(\.id))
            var addedBills = Set<UUID>()
            for b in payload.bills where !existingBills.contains(b.id) {
                let bill = RecurringBill(id: b.id, title: b.title, expectedAmountMinorUnits: b.expectedAmountMinorUnits,
                                         currencyCode: b.currencyCode, recurrenceRule: RecurrenceRule(rawValue: b.recurrence) ?? .monthly,
                                         nextDueDate: b.nextDueDate, isActive: b.isActive)
                bill.categoryId = mapCategory(b.categoryId); bill.paymentMethodId = b.paymentMethodId
                bill.customIntervalDays = b.customIntervalDays; bill.notes = b.notes
                context.insert(bill)
                addedBills.insert(b.id)
                summary.billsAdded += 1
            }
            // Only with the bill they belong to, so a bill already on this iPhone keeps its own.
            for terms in payload.billTerms ?? [] where addedBills.contains(terms.billId) {
                context.insert(BillTerms(record: terms, updatedAt: payload.exportedAt))
            }

            var budgets = try context.fetch(FetchDescriptor<Budget>())
            for b in payload.budgets where !budgets.contains(where: { $0.id == b.id }) {
                let category = mapCategory(b.categoryId)
                if b.categoryId != nil && category == nil { continue }   // category no longer exists
                let clash = budgets.contains { $0.isActive && $0.categoryId == category && $0.currencyCode == b.currencyCode }
                let budget = Budget(id: b.id, categoryId: category, amountMinorUnits: b.amountMinorUnits, currencyCode: b.currencyCode,
                                    effectiveStartMonth: b.effectiveStartMonth, isActive: b.isActive && !clash)
                if b.isActive && clash { summary.budgetsPaused += 1 }
                context.insert(budget)
                budgets.append(budget)
                summary.budgetsAdded += 1
            }
            if let reconciliation = payload.reconciliation {
                let r = try reconciliation.restore(into: context, knownTransactionIds: existingTransactions.union(payload.transactions.map(\.id)))
                summary.statementsAdded = r.statementsAdded
                summary.statementsSkipped = r.statementsSkipped
            }
            // These sections were validated with the payload. Counts come from the context's pending inserts.
            if let investments = payload.investments {
                let investmentsBefore = pendingInserts(of: Investment.self), snapshotsBefore = pendingInserts(of: MonthlySnapshot.self)
                try investments.restore(into: context)
                summary.investmentsAdded = pendingInserts(of: Investment.self) - investmentsBefore
                summary.snapshotsAdded = pendingInserts(of: MonthlySnapshot.self) - snapshotsBefore
                summary.snapshotsSkipped = Swift.max(0, investments.snapshots.count - summary.snapshotsAdded)
            }
            if let splits = payload.splits {
                let peopleBefore = pendingInserts(of: SplitPerson.self), sharesBefore = pendingInserts(of: TransactionSplit.self)
                let entriesBefore = pendingInserts(of: SplitLedgerEntry.self)
                try splits.restore(into: context, addedTransactionIds: addedTransactionIds)
                summary.splitPeopleAdded = pendingInserts(of: SplitPerson.self) - peopleBefore
                summary.splitSharesAdded = pendingInserts(of: TransactionSplit.self) - sharesBefore
                summary.settleUpEntriesAdded = pendingInserts(of: SplitLedgerEntry.self) - entriesBefore
            }
            if let subscriptions = payload.subscriptions {
                let typesBefore = pendingInserts(of: SubscriptionType.self)
                try subscriptions.restore(into: context)
                summary.subscriptionTypesAdded = pendingInserts(of: SubscriptionType.self) - typesBefore
            }
            if let dailyReviews = payload.dailyReviews {
                // Review rows only. A restored review never changes, deletes or reconciles a transaction.
                let before = pendingInserts(of: DailyFinancialReview.self)
                try dailyReviews.restore(into: context)
                summary.dailyReviewsAdded = pendingInserts(of: DailyFinancialReview.self) - before
            }
            if let achievements = payload.achievements {
                // Achievement facts only, marked restored and celebrated. They never change, add or
                // remove a transaction, review, statement or balance, and are never evidence for anything else.
                summary.achievementFactsAdded = try achievements.restore(into: context)
            }
            if let reserves = payload.reserves {
                // Reserve rows only. A reserve is never spending and never changes a transaction or budget.
                let r = try reserves.restore(into: context)
                summary.reservesAdded = r.added
                summary.reservesSkipped = r.skipped
            }
            if let goals = payload.goals {
                // Goals and contributions only: progress notes, never transactions, so no total changes.
                let g = try goals.restore(into: context)
                summary.goalsAdded = g.goals
                summary.goalContributionsAdded = g.contributions
                summary.goalItemsSkipped = g.skipped
            }
            if let global = payload.global {
                // Rates and transfer records only. Their expenses come back with the transactions above, if present.
                let g = try global.restore(into: context)
                summary.exchangeRatesAdded = g.rates
                summary.remittancesAdded = g.remittances
                summary.globalItemsSkipped = g.skipped
            }
            if let liabilities = payload.liabilities {
                // Loans, debts, purposes and links only. A restored link is kept only when it points at a transaction that
                // was added by this same restore, so it can never re-purpose or unlink a record already on this iPhone.
                let l = try liabilities.restore(into: context, addedTransactionIds: addedTransactionIds,
                                                knownPaymentMethodIds: existingMethods.union(payload.paymentMethods.map(\.id)))
                summary.loansAdded = l.loans
                summary.loanPaymentsAdded = l.payments
                summary.personalDebtsAdded = l.debts
                summary.purposesAdded = l.purposes
                summary.liabilityItemsSkipped = l.skipped
                summary.loansMissingPayments = l.loansWithoutPayments
            }
            if let drafts = payload.drafts {
                // Draft rows only. A restored draft is never counted and never becomes a transaction by itself. After the
                // loans and debts above, so a draft kept for a loan or a person keeps that purpose on a new iPhone.
                let knownMethods = existingMethods.union(payload.paymentMethods.map(\.id))
                let r = try drafts.restore(into: context, categoryMap: categoryMap, knownPaymentMethodIds: knownMethods)
                summary.draftsAdded = r.added
                summary.draftsSkipped = r.skipped
            }
            if try AutomaticCash.settle(existing: existingMethods, incoming: Set(payload.paymentMethods.map(\.id)), context: context) {
                summary.paymentMethodsAdded = Swift.max(0, summary.paymentMethodsAdded - 1)
            }
            try context.save()
        } catch {
            context.rollback()
            for path in writtenImages { try? storage.delete(relativePath: path) }
            throw error
        }
        return summary
    }

    /// How many models of one type are inserted and not saved yet.
    private func pendingInserts<T: PersistentModel>(of type: T.Type) -> Int {
        context.insertedModelsArray.reduce(0) { $1 is T ? $0 + 1 : $0 }
    }

    /// Returns a map from backup category id to the id to use on this device.
    private func restoreCategories(_ items: [BackupPayload.CategoryItem], summary: inout ImportSummary) throws -> [UUID: UUID] {
        let existing = try context.fetch(FetchDescriptor<SpendingCategory>())
        var map: [UUID: UUID] = [:]
        var nextOrder = (existing.map(\.displayOrder).max() ?? -1) + 1
        for c in items {
            if existing.contains(where: { $0.id == c.id }) {
                map[c.id] = c.id
            } else if let match = existing.first(where: { $0.kind == c.kind && $0.name.caseInsensitiveCompare(c.name) == .orderedSame }) {
                map[c.id] = match.id
            } else {
                context.insert(SpendingCategory(id: c.id, name: c.name, symbol: c.symbol, colorIdentifier: c.colorIdentifier,
                                                kind: c.kind, isSystemCategory: false, displayOrder: nextOrder))
                nextOrder += 1
                map[c.id] = c.id
                summary.categoriesAdded += 1
            }
        }
        return map
    }

    // MARK: Delete all data

    /// Permanently deletes every transaction, receipt (records and image files), bill, budget, payment method,
    /// custom category, review, inbox draft, achievement record and amount set aside, then restores the default categories. The user must confirm first.
    /// Settings are reset to defaults, except the app lock, which stays as it was: turning it off
    /// needs authentication. Every record is removed in one save; if it fails, nothing is deleted.
    /// Receipt image files are removed after that save. The result says whether that finished, so the
    /// app never reports a complete deletion while files remain.
    @discardableResult
    func deleteAllData() throws -> DeleteAllDataResult {
        do {
            let keepLock = try context.fetch(FetchDescriptor<AppSettings>()).contains { $0.requireBiometricUnlock }
            try context.fetch(FetchDescriptor<MoneyTransaction>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<Receipt>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<RecurringBill>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<BillTerms>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<Budget>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<PaymentMethod>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<SpendingCategory>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<AppSettings>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<ReconciliationMatch>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<StatementTransaction>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<ImportedStatement>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<ImportSession>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<FinancialAccount>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<MerchantAlias>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<Investment>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<MonthlySnapshot>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<SplitLedgerEntry>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<TransactionSplit>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<SplitPerson>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<SubscriptionLink>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<SubscriptionType>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<DailyFinancialReview>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<InboxDraft>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<InboxDraftPurpose>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<TallyAchievementRecord>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<SpendingReserve>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<GoalContribution>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<SavingsGoal>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<ExchangeRate>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<Remittance>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<TransactionClassification>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<LoanPayment>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<LoanBalanceEvent>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<LoanRateChange>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<LoanAccount>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<PersonalDebtEntry>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<PersonalDebt>()).forEach { context.delete($0) }
            DefaultCategories.makeAll().forEach { context.insert($0) }
            DefaultSubscriptionTypes.makeAll().forEach { context.insert($0) }
            let settings = AppSettings(preferredCurrencyCode: CurrencyMath.startingCode())
            settings.requireBiometricUnlock = keepLock
            context.insert(settings)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        // Image files go after the records are gone. Any left over are removed at the next launch, and
        // the result says so.
        return DeleteAllDataResult(remainingImageFiles: Self.removeAllImages(storage))
    }

    /// Deletes every receipt image file and returns how many remain; nil when the folder couldn't be read.
    nonisolated static func removeAllImages(_ storage: ReceiptStorageService) -> Int? {
        guard let paths = try? storage.orphanedPaths(referenced: []) else { return nil }
        for path in paths { try? storage.delete(relativePath: path) }
        return (try? storage.orphanedPaths(referenced: []))?.count
    }

    // MARK: Unattached receipts

    /// Reviewed receipts that no transaction points to (for example after their transaction was deleted).
    /// Receipts saved for later review (pending) are inbox items, not leftovers, so they are never included.
    func unattachedReceipts() throws -> [Receipt] {
        let used = Set(try context.fetch(FetchDescriptor<MoneyTransaction>()).compactMap(\.receiptId))
        let pending = ReceiptReviewStatus.pending.rawValue
        return try context.fetch(FetchDescriptor<Receipt>()).filter { !used.contains($0.id) && $0.reviewStatusRaw != pending }
    }

    /// Deletes unattached receipt records and their images. The user must confirm first.
    @discardableResult
    func deleteUnattachedReceipts() throws -> Int {
        let receipts = try unattachedReceipts()
        let paths = receipts.map(\.imageRelativePath)
        receipts.forEach { context.delete($0) }
        try context.saveOrRollBack()
        for p in paths { try? storage.delete(relativePath: p) }
        return receipts.count
    }
}
