import Foundation
import SwiftData

/// A reviewed receipt ready to store: normalized image plus what OCR extracted.
struct ReceiptImport: Sendable {
    var jpegData: Data
    var fingerprint: String?
    var recognizedText: String?
    var parsed: ParsedReceipt?
}

/// Saves receipts and links them to transactions. The image file and the database rows are
/// written together; if the database save fails, the file is removed again. Receipts saved for later
/// review are stored as pending rows (Phase 5) and become reviewed only with a verified save or link.
@MainActor
final class ReceiptRepository {
    private let context: ModelContext
    let storage: ReceiptStorageService

    init(context: ModelContext, storage: ReceiptStorageService) {
        self.context = context
        self.storage = storage
    }

    func fingerprints() throws -> [ReceiptFingerprintEntry] {
        try context.fetch(FetchDescriptor<Receipt>()).map { ReceiptFingerprintEntry(id: $0.id, fingerprint: $0.imageFingerprint) }
    }

    func fetch(id: UUID) throws -> Receipt? {
        var d = FetchDescriptor<Receipt>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    func imageData(forReceipt id: UUID) -> Data? {
        guard let receipt = try? fetch(id: id) else { return nil }
        return storage.loadData(relativePath: receipt.imageRelativePath)
    }

    /// Creates a new verified transaction with the receipt attached. The draft is validated
    /// before anything is written to disk. `source` is `.screenshot` when a reviewed screenshot is kept
    /// with its transaction (Momentum Phase 8).
    @discardableResult
    func saveNewTransaction(from draft: TransactionDraft, receipt: ReceiptImport,
                            categoryKinds: [UUID: CategoryKind], now: Date = .now,
                            source: TransactionSource = .receiptOCR) throws -> TransactionRecord {
        let receiptId = UUID()
        var d = draft
        d.editingId = nil
        d.receiptId = receiptId
        d.source = source
        let record = try d.makeRecord(categoryKinds: categoryKinds, now: now,
                                    fallbackTitle: TransactionRepository.fallbackTitle(for: d, context: context))

        let path = try storage.save(jpegData: receipt.jpegData, id: receiptId)
        context.insert(makeReceipt(id: receiptId, path: path, receipt: receipt, now: now))
        context.insert(MoneyTransaction(record: record))
        try saveOrRollBack(removing: path)
        return record
    }

    /// Attaches the receipt to an existing transaction instead of creating a new one
    /// (used when the receipt belongs to an expense the user already entered).
    func link(receipt: ReceiptImport, toTransaction transactionId: UUID, now: Date = .now) throws {
        var d = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.id == transactionId })
        d.fetchLimit = 1
        guard let transaction = try context.fetch(d).first else { throw RepositoryError.notFound }
        guard transaction.receiptId == nil else { throw RepositoryError.receiptAlreadyAttached }

        let receiptId = UUID()
        let path = try storage.save(jpegData: receipt.jpegData, id: receiptId)
        context.insert(makeReceipt(id: receiptId, path: path, receipt: receipt, now: now))
        transaction.receiptId = receiptId
        transaction.updatedAt = now
        try saveOrRollBack(removing: path)
    }

    // MARK: Capture now, review later (Momentum Phase 5)

    /// Saves a receipt for later review: the image goes to protected storage and a pending `Receipt`
    /// row records what was read. No transaction is created, so nothing is counted until it's reviewed.
    /// `id`: the shared file it came from, so TallySeam sees that it is already here if it was closed in between.
    @discardableResult
    func savePending(_ receipt: ReceiptImport, id: UUID? = nil, now: Date = .now) throws -> UUID {
        let receiptId = id ?? UUID()
        if id != nil, try fetch(id: receiptId) != nil { return receiptId }
        let path = try storage.save(jpegData: receipt.jpegData, id: receiptId)
        let r = makeReceipt(id: receiptId, path: path, receipt: receipt, now: now)
        r.reviewStatus = .pending
        context.insert(r)
        try saveOrRollBack(removing: path)
        return receiptId
    }

    /// The transaction that points to this receipt, read from the store.
    func transactionId(carrying receiptId: UUID) throws -> UUID? {
        let target: UUID? = receiptId
        return try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.receiptId == target })).first?.id
    }

    /// True when a transaction points to this receipt.
    func isAttached(_ receiptId: UUID) throws -> Bool {
        let target: UUID? = receiptId
        return try context.fetchCount(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.receiptId == target })) > 0
    }

    /// Records a stored receipt that no transaction points to (saved for later, or left behind when its
    /// transaction was deleted) as a new expense. The transaction and the receipt's reviewed status are
    /// saved together. Refused when a transaction already carries it, so it is never recorded twice.
    @discardableResult
    func record(receiptId: UUID, from draft: TransactionDraft, categoryKinds: [UUID: CategoryKind], now: Date = .now) throws -> TransactionRecord {
        guard let receipt = try fetch(id: receiptId) else { throw RepositoryError.notFound }
        guard try !isAttached(receiptId) else { throw RepositoryError.receiptAlreadyRecorded }
        var d = draft
        d.editingId = nil
        d.receiptId = receiptId
        d.source = .receiptOCR
        let record = try d.makeRecord(categoryKinds: categoryKinds, now: now,
                                    fallbackTitle: TransactionRepository.fallbackTitle(for: d, context: context))
        do {
            context.insert(MoneyTransaction(record: record))
            receipt.reviewStatus = .reviewed
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return record
    }

    /// Attaches a stored, unattached receipt to an existing transaction that has no receipt. The
    /// transaction's amount, date and every other field stay exactly as the user entered them.
    func attach(receiptId: UUID, toTransaction transactionId: UUID, now: Date = .now) throws {
        guard let receipt = try fetch(id: receiptId) else { throw RepositoryError.notFound }
        guard try !isAttached(receiptId) else { throw RepositoryError.receiptAlreadyRecorded }
        var d = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.id == transactionId })
        d.fetchLimit = 1
        guard let transaction = try context.fetch(d).first else { throw RepositoryError.notFound }
        guard transaction.receiptId == nil else { throw RepositoryError.receiptAlreadyAttached }
        do {
            transaction.receiptId = receiptId
            transaction.updatedAt = now
            receipt.reviewStatus = .reviewed
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Discards a stored receipt that no transaction points to: the row first, then its image file.
    /// Refused for an attached receipt, so discarding can never affect a transaction. The user confirms first.
    func discardUnattached(receiptId: UUID) throws {
        guard let receipt = try fetch(id: receiptId) else { throw RepositoryError.notFound }
        guard try !isAttached(receiptId) else { throw RepositoryError.receiptAlreadyRecorded }
        let path = receipt.imageRelativePath
        do {
            context.delete(receipt)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        // If the file can't be removed now, it is an orphan and goes at the next launch.
        try? storage.delete(relativePath: path)
    }

    /// Deletes image files that no receipt references (left by an interrupted save).
    @discardableResult
    func removeOrphanedImages() throws -> Int {
        let referenced = Set(try context.fetch(FetchDescriptor<Receipt>()).map(\.imageRelativePath))
        return try storage.removeOrphans(referenced: referenced)
    }

    private func makeReceipt(id: UUID, path: String, receipt: ReceiptImport, now: Date) -> Receipt {
        let r = Receipt(id: id, imageRelativePath: path, importedAt: now, imageFingerprint: receipt.fingerprint)
        r.extractedText = receipt.recognizedText
        r.extractedMerchant = receipt.parsed?.merchant?.value
        r.extractedDate = receipt.parsed?.date?.value
        r.extractedTotalMinorUnits = receipt.parsed?.total?.value
        r.currencyCode = receipt.parsed?.currencyCode?.value
        r.reviewStatus = .reviewed
        return r
    }

    private func saveOrRollBack(removing path: String) throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            try? storage.delete(relativePath: path)
            throw error
        }
    }
}
