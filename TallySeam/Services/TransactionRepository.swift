import Foundation
import SwiftData

enum RepositoryError: Error, Equatable, LocalizedError {
    case notFound
    case categoryInUse(transactions: Int)
    case invalidReassignmentTarget
    case paymentMethodInUse(transactions: Int)
    case invalidName
    case receiptAlreadyAttached
    /// The receipt is already carried by a transaction (Financial Inbox).
    case receiptAlreadyRecorded
    case billPaymentMustBeExpense
    case transactionAlreadyLinkedToBill
    case billCurrencyMismatch
    case invalidBillSchedule
    case splitNoLongerFits
    /// The same entry was already saved (a repeated tap or a retry).
    case alreadyRecorded
    /// Another category of the same kind already has this name (case and spacing ignored).
    case duplicateCategoryName(String)

    var errorDescription: String? {
        switch self {
        case .receiptAlreadyAttached: "That transaction already has a receipt."
        case .receiptAlreadyRecorded: "This receipt is already attached to a transaction."
        case .billPaymentMustBeExpense: "Only an expense can be recorded as a bill payment."
        case .transactionAlreadyLinkedToBill: "That transaction is already recorded as a bill payment."
        case .billCurrencyMismatch: "The transaction is in a different currency from the bill."
        case .invalidBillSchedule: "The bill's repeat interval is not valid. Edit the bill first."
        case .splitNoLongerFits: "This expense is split. Edit or remove the split first so the shares still fit."
        case .alreadyRecorded: "This was already saved. Nothing was recorded twice."
        case .notFound: "The item no longer exists."
        case .categoryInUse(let n): "This category is used by \(n) transaction(s). Choose where to move them first."
        case .invalidReassignmentTarget: "Choose a different category of the same type."
        case .paymentMethodInUse(let n): "This payment method is used by \(n) transaction(s). Deactivate it instead to keep history intact."
        case .invalidName: "Enter a name."
        case .duplicateCategoryName(let name): "There is already a category named “\(name)”. Choose another name."
        }
    }
}

/// Create, update, delete and duplicate transactions. Every change is saved immediately.
@MainActor
final class TransactionRepository {
    private let context: ModelContext
    private let logger: any AppLogger

    init(context: ModelContext, logger: any AppLogger = DiagnosticsService.shared) { self.context = context; self.logger = logger }

    func fetch(id: UUID) throws -> MoneyTransaction? {
        var d = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    func allRecords() throws -> [TransactionRecord] {
        try logger.measure(.transactionFetch) { try context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record) }
    }

    /// Inserts a new transaction or updates the one being edited.
    /// An edit that changes the amount, type, refund flag or currency so that a split's shares no longer fit
    /// (larger than the expense, or no longer an expense in the same currency) is refused until the split is
    /// changed. Edits that leave those fields alone always save, so older rows can still be corrected.
    @discardableResult
    func save(_ draft: TransactionDraft, categoryKinds: [UUID: CategoryKind], now: Date = .now) throws -> TransactionRecord {
        var record = try draft.makeRecord(categoryKinds: categoryKinds, now: now, fallbackTitle: Self.fallbackTitle(for: draft, context: context))
        var existing: MoneyTransaction?
        // The same new entry saved again (a repeated tap, a retry) is refused, never recorded twice.
        if draft.editingId == nil, let id = draft.newId, try fetch(id: id) != nil { throw RepositoryError.alreadyRecorded }
        if let id = draft.editingId {
            guard let t = try fetch(id: id) else { throw RepositoryError.notFound }
            let stored = t.record
            let splitFieldsChanged = record.amountMinorUnits != stored.amountMinorUnits
                || record.transactionType != stored.transactionType
                || record.isRefund != stored.isRefund
                || record.currencyCode != stored.currencyCode
            if splitFieldsChanged {
                let shares = try SplitRepository(context: context).shares(for: id).map(\.shareMinorUnits)
                guard Self.splitStillFits(shares: shares, record: record, previousCurrencyCode: t.currencyCode) else {
                    throw RepositoryError.splitNoLongerFits
                }
            }
            existing = t
            // A bill payment is an expense in the bill's currency. An edit that makes it something else takes it off the
            // bill, and the period it paid is owed again.
            if let billId = record.recurringBillId, record.transactionType != .expense || record.isRefund || record.currencyCode != stored.currencyCode {
                var d = FetchDescriptor<RecurringBill>(predicate: #Predicate { $0.id == billId })
                d.fetchLimit = 1
                let billCurrency = try context.fetch(d).first?.currencyCode
                if record.transactionType != .expense || record.isRefund || billCurrency != record.currencyCode { record.recurringBillId = nil }
            }
        }
        do {
            if let existing {
                // The bill it no longer pays is owed that period again.
                if let billId = existing.recurringBillId, record.recurringBillId == nil {
                    try BillRepository(context: context).paymentRemoved(id: existing.id, billId: billId, paidOn: existing.transactionDate)
                }
                // Loan payments, purposes and personal debt entries linked to this transaction follow the edit in the same save.
                try LiabilityRepository(context: context).transactionEdited(from: existing.record, to: record, now: now)
                existing.apply(record)
            } else {
                context.insert(MoneyTransaction(record: record))
            }
            try logger.measure(.databaseSave) { try context.save() }
        } catch {
            context.rollback()
            throw error
        }
        return record
    }

    /// The title for a draft whose description and merchant are both blank: the chosen category's name when it has
    /// one, otherwise nil (the type's own name). Every capture path that saves a draft uses this, so a blank optional
    /// field never stops a save anywhere, and no path makes up a merchant.
    static func fallbackTitle(for draft: TransactionDraft, context: ModelContext) -> String? {
        guard draft.resolvedTitle.isEmpty, draft.type.categoryKind != nil, let id = draft.categoryId else { return nil }
        var d = FetchDescriptor<SpendingCategory>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return (try? context.fetch(d).first)?.name
    }

    /// True when a transaction with these split shares can take this record: no split, or a
    /// non-refund expense in the same currency whose amount still covers the shares.
    nonisolated static func splitStillFits(shares: [Int64], record: TransactionRecord, previousCurrencyCode: String) -> Bool {
        guard !shares.isEmpty else { return true }
        guard record.transactionType == .expense, !record.isRefund, record.currencyCode == previousCurrencyCode else { return false }
        return SplitMath.sharesFit(shares, within: record.amountMinorUnits)
    }

    /// Deletes one transaction. Callers must confirm with the user first.
    /// An attached receipt record is kept (receipt cleanup is handled with receipts in Phase 4).
    func delete(id: UUID) throws {
        guard let t = try fetch(id: id) else { throw RepositoryError.notFound }
        do {
            // The period it paid is owed again, so recording the payment once more never skips one.
            if let billId = t.recurringBillId { try BillRepository(context: context).paymentRemoved(id: id, billId: billId, paidOn: t.transactionDate) }
            context.delete(t)
            try SplitRepository(context: context).transactionDeleted(id)
            try SubscriptionRepository(context: context).targetDeleted(id)
            try LiabilityRepository(context: context).transactionDeleted(id)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Inserts imported transactions with one save. On any error nothing is kept.
    @discardableResult
    func insertImported(_ records: [TransactionRecord]) throws -> Int {
        for r in records { context.insert(MoneyTransaction(record: r)) }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return records.count
    }
}
