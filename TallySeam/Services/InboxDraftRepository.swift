import Foundation
import SwiftData

// Momentum Phase 5: unfinished Quick Capture entries saved to the Financial Inbox (schema 9.0.0,
// approved 2026-12-10). A draft is never a transaction: no total, budget, report, balance,
// reconciliation, confidence or ring reads `InboxDraft`. It becomes a transaction only when the
// user confirms it, through the same validation every other entry uses, in one save that also
// removes the draft.

/// A draft as plain values (decoupled from SwiftData).
struct InboxDraftRecord: Codable, Equatable, Identifiable, Sendable {
    /// Only income and expenses can wait in the inbox. Transfers and adjustments need both accounts
    /// or a reason, so they are finished on the spot.
    static let allowedTypes: Set<TransactionType> = [.expense, .income]
    /// The most drafts kept on one iPhone (and in one backup).
    static let maximumDrafts = 1_000

    var id: UUID
    var createdAt: Date
    var updatedAt: Date
    var type: TransactionType
    /// nil when no amount has been typed yet.
    var amountMinorUnits: Int64?
    var currencyCode: String
    var title: String
    var merchant: String
    var notes: String
    /// nil when no day was chosen. An undated draft is never assigned to a day.
    var date: Date?
    var categoryId: UUID?
    var paymentMethodId: UUID?
    var isRefund: Bool
    var source: InboxDraftSource

    init(id: UUID = UUID(), createdAt: Date, updatedAt: Date, type: TransactionType, amountMinorUnits: Int64?, currencyCode: String,
         title: String, merchant: String, notes: String, date: Date?, categoryId: UUID?, paymentMethodId: UUID?,
         isRefund: Bool, source: InboxDraftSource) {
        self.id = id; self.createdAt = createdAt; self.updatedAt = updatedAt; self.type = type
        self.amountMinorUnits = amountMinorUnits; self.currencyCode = currencyCode; self.title = title; self.merchant = merchant
        self.notes = notes; self.date = date; self.categoryId = categoryId; self.paymentMethodId = paymentMethodId
        self.isRefund = isRefund; self.source = source
    }

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, updatedAt, type, amountMinorUnits, currencyCode, title, merchant, notes, date, categoryId, paymentMethodId, isRefund, source
    }

    /// An unknown source (from a newer version) reads as Quick Capture instead of refusing the backup.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        type = try c.decode(TransactionType.self, forKey: .type)
        amountMinorUnits = try c.decodeIfPresent(Int64.self, forKey: .amountMinorUnits)
        currencyCode = try c.decode(String.self, forKey: .currencyCode)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        merchant = try c.decodeIfPresent(String.self, forKey: .merchant) ?? ""
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        date = try c.decodeIfPresent(Date.self, forKey: .date)
        categoryId = try c.decodeIfPresent(UUID.self, forKey: .categoryId)
        paymentMethodId = try c.decodeIfPresent(UUID.self, forKey: .paymentMethodId)
        isRefund = try c.decodeIfPresent(Bool.self, forKey: .isRefund) ?? false
        source = InboxDraftSource(rawValue: try c.decodeIfPresent(String.self, forKey: .source) ?? "") ?? .quickCapture
    }

    /// What the inbox shows as its name.
    var displayTitle: String {
        for s in [title, merchant] {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        return type == .income ? "Unfinished income" : "Unfinished expense"
    }

    /// Back into the editor's draft, to finish it. The ids are hints: Quick Capture drops a category or
    /// payment method that no longer exists or no longer fits before anything is saved.
    func transactionDraft(now: Date) -> TransactionDraft {
        var d = TransactionDraft(currencyCode: currencyCode, date: date ?? now)
        d.type = type
        d.amountText = amountMinorUnits.map { TransactionDraft.editableAmount($0, currencyCode: currencyCode) } ?? ""
        d.title = title
        d.merchant = merchant
        d.notes = notes
        d.categoryId = categoryId
        d.paymentMethodId = paymentMethodId
        d.isRefund = (type == .income || type == .expense) && isRefund
        return d
    }
}

enum InboxDraftError: Error, Equatable, LocalizedError {
    case nothingToSave, typeNotAllowed, invalidAmount, invalidCurrency, textTooLong, limitReached
    /// Phase 10: a draft a Shortcuts payment automation captured, finished without the user confirming it went through.
    case paymentNotConfirmed

    var errorDescription: String? {
        switch self {
        case .nothingToSave: "Enter an amount or a name before saving it to the inbox."
        case .typeNotAllowed: "Only expenses and income can be saved to the inbox. Finish transfers now."
        case .invalidAmount: "Enter a valid amount, or leave it empty for now."
        case .invalidCurrency: "Choose a currency."
        case .textTooLong: "Some text is too long to save."
        case .limitReached: "The inbox already holds \(InboxDraftRecord.maximumDrafts) unfinished entries. Finish or discard some first."
        case .paymentNotConfirmed:
            "This payment was captured by a Shortcuts automation and hasn't been confirmed. Open it from the Financial Inbox to confirm it went through."
        }
    }
}

/// The rules every draft follows, whether it comes from Quick Capture or a backup.
enum InboxDraftRules {
    static func validate(_ r: InboxDraftRecord) throws {
        guard InboxDraftRecord.allowedTypes.contains(r.type) else { throw InboxDraftError.typeNotAllowed }
        if let a = r.amountMinorUnits, a <= 0 || !CurrencyMath.isWithinLimit(a) { throw InboxDraftError.invalidAmount }
        guard r.currencyCode.count == 3, r.currencyCode.allSatisfy({ $0.isASCII && $0.isUppercase }) else { throw InboxDraftError.invalidCurrency }
        let limit = BackupPayload.maximumTextLength
        guard r.title.count <= limit, r.merchant.count <= limit, r.notes.count <= limit else { throw InboxDraftError.textTooLong }
        let hasText = [r.title, r.merchant, r.notes].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard r.amountMinorUnits != nil || hasText else { throw InboxDraftError.nothingToSave }
    }

    /// A record from the editor's draft. An empty amount is allowed (it stays nil); anything typed must parse.
    static func record(from d: TransactionDraft, id: UUID, createdAt: Date, now: Date,
                       source: InboxDraftSource = .quickCapture) throws -> InboxDraftRecord {
        let amountText = d.amountText.trimmingCharacters(in: .whitespacesAndNewlines)
        var amount: Int64?
        if !amountText.isEmpty {
            guard let a = d.amountMinorUnits else { throw InboxDraftError.invalidAmount }
            amount = a == 0 ? nil : a
        }
        let r = InboxDraftRecord(id: id, createdAt: createdAt, updatedAt: now, type: d.type, amountMinorUnits: amount,
                                 currencyCode: d.currencyCode, title: d.title.trimmingCharacters(in: .whitespacesAndNewlines),
                                 merchant: d.merchant.trimmingCharacters(in: .whitespacesAndNewlines),
                                 notes: d.notes.trimmingCharacters(in: .whitespacesAndNewlines), date: d.date,
                                 categoryId: d.categoryId, paymentMethodId: d.paymentMethodId,
                                 isRefund: (d.type == .income || d.type == .expense) && d.isRefund, source: source)
        try validate(r)
        return r
    }
}

/// Saving and finishing drafts. Quick Capture talks to this, never to SwiftData directly.
@MainActor
protocol InboxDraftSaving: AnyObject {
    /// Saves the form as a draft, replacing `replacing` when it still exists.
    func saveDraft(_ draft: TransactionDraft, replacing id: UUID?, now: Date) throws -> InboxDraftRecord
    /// Saves the finished transaction and removes the draft in the same save. Throws `notFound` when
    /// the draft is already gone (finished or discarded elsewhere), so it can never be recorded twice.
    func confirmDraft(id: UUID, as draft: TransactionDraft, categoryKinds: [UUID: CategoryKind], now: Date) throws -> TransactionRecord
    /// Undo after confirming: deletes that transaction and puts the draft back, in one save.
    func undoConfirmation(transactionId: UUID, restoring draft: InboxDraftRecord) throws
    /// Finish Later with what the entry was for kept beside the draft.
    func saveDraft(_ draft: TransactionDraft, carrying carried: CarriedPurpose?, replacing id: UUID?, now: Date) throws -> InboxDraftRecord
    /// A draft finished by another save (a loan payment or a purpose recorded with it), so Catch-Up counts it as finished.
    func noteFinished(draftId: UUID, at date: Date)
    /// That finish was undone: the draft is no longer counted as finished.
    func forgetFinished(draftId: UUID)
}

extension InboxDraftSaving {
    /// Stores that keep no purposes save the draft alone.
    func saveDraft(_ draft: TransactionDraft, carrying carried: CarriedPurpose?, replacing id: UUID?, now: Date) throws -> InboxDraftRecord {
        try saveDraft(draft, replacing: id, now: now)
    }
    func noteFinished(draftId: UUID, at date: Date) {}
    func forgetFinished(draftId: UUID) {}
}

@MainActor
final class InboxDraftRepository: InboxDraftSaving {
    private let context: ModelContext
    private let logger: any AppLogger
    /// When each draft was finished (confirmed into a transaction) while TallySeam has been open, by
    /// draft id. Memory only, ids and times only: Catch-Up uses it to say how many entries were
    /// finished during a session, which the store can't tell apart from discarded ones.
    private(set) var finishedDrafts: [UUID: Date] = [:]
    static let finishedDraftsLimit = 2_000

    init(context: ModelContext, logger: any AppLogger = DiagnosticsService.shared) {
        self.context = context
        self.logger = logger
    }

    func noteFinished(draftId: UUID, at date: Date) { noteFinished(draftId, at: date) }

    func forgetFinished(draftId: UUID) { finishedDrafts[draftId] = nil }

    private func noteFinished(_ id: UUID, at date: Date) {
        finishedDrafts[id] = date
        if finishedDrafts.count > Self.finishedDraftsLimit,
           let oldest = finishedDrafts.min(by: { $0.value < $1.value })?.key {
            finishedDrafts[oldest] = nil
        }
    }

    private func row(id: UUID) throws -> InboxDraft? {
        var d = FetchDescriptor<InboxDraft>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Every readable draft, most recently changed first. Rows this version can't read are left out.
    func drafts() throws -> [InboxDraftRecord] {
        try context.fetch(FetchDescriptor<InboxDraft>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])).compactMap(\.record)
    }

    func draft(id: UUID) throws -> InboxDraftRecord? { try row(id: id)?.record }

    func count() throws -> Int { try context.fetchCount(FetchDescriptor<InboxDraft>()) }

    @discardableResult
    func saveDraft(_ draft: TransactionDraft, replacing id: UUID?, now: Date = .now) throws -> InboxDraftRecord {
        try saveDraft(draft, replacing: id, source: .quickCapture, now: now)
    }

    /// Finish Later from Quick Add: the draft and what it was for, in one save.
    @discardableResult
    func saveDraft(_ draft: TransactionDraft, carrying carried: CarriedPurpose?, replacing id: UUID?, now: Date) throws -> InboxDraftRecord {
        try storeDraft(draft, replacing: id, source: .quickCapture, carried: .some(carried), now: now)
    }

    /// The purpose kept with a draft, if any.
    func carriedPurpose(draftId: UUID) throws -> CarriedPurpose? { try InboxDraftPurposes.carried(draftId: draftId, context: context) }

    /// Tally Tap: a new draft with the capture's id, or the one that already has that id (never a second draft).
    @discardableResult
    func saveNewDraft(_ draft: TransactionDraft, id: UUID, source: InboxDraftSource, now: Date = .now) throws -> InboxDraftRecord {
        if let existing = try row(id: id)?.record { return existing }
        guard try count() < InboxDraftRecord.maximumDrafts else { throw InboxDraftError.limitReached }
        let record = try InboxDraftRules.record(from: draft, id: id, createdAt: now, now: now, source: source)
        do {
            context.insert(InboxDraft(record: record))
            try logger.measure(.databaseSave) { try context.save() }
        } catch {
            context.rollback()
            throw error
        }
        return record
    }

    /// Saves a draft from `source`. A draft that is replaced keeps the source it was first saved with.
    @discardableResult
    func saveDraft(_ draft: TransactionDraft, replacing id: UUID?, source: InboxDraftSource, now: Date = .now) throws -> InboxDraftRecord {
        try storeDraft(draft, replacing: id, source: source, carried: nil, now: now)
    }

    /// `carried`: nil keeps the draft's stored purpose as it is; `.some(nil)` removes it; `.some(p)` stores `p`.
    private func storeDraft(_ draft: TransactionDraft, replacing id: UUID?, source: InboxDraftSource, carried: CarriedPurpose??,
                            now: Date) throws -> InboxDraftRecord {
        let existing = try id.flatMap { try row(id: $0) }
        if existing == nil, try count() >= InboxDraftRecord.maximumDrafts { throw InboxDraftError.limitReached }
        let storedSource = existing.flatMap { InboxDraftSource(rawValue: $0.sourceRaw) } ?? source
        let record = try InboxDraftRules.record(from: draft, id: existing?.id ?? UUID(), createdAt: existing?.createdAt ?? now, now: now,
                                                source: storedSource)
        do {
            if let existing { existing.apply(record) } else { context.insert(InboxDraft(record: record)) }
            // nil leaves a kept purpose as it is (a save from elsewhere); .some(nil) clears it.
            if let carried { try InboxDraftPurposes.set(carried, draftId: record.id, context: context, now: now) }
            try logger.measure(.databaseSave) { try context.save() }
        } catch {
            context.rollback()
            throw error
        }
        return record
    }

    /// Finishes a draft into a transaction. Refuses a draft captured by a Shortcuts payment automation (Phase 10): nobody
    /// has confirmed that payment went through, so it is finished only through `confirmCapturedPayment`.
    @discardableResult
    func confirmDraft(id: UUID, as draft: TransactionDraft, categoryKinds: [UUID: CategoryKind], now: Date = .now) throws -> TransactionRecord {
        guard let stored = try row(id: id) else { throw RepositoryError.notFound }
        if InboxDraftSource(rawValue: stored.sourceRaw)?.needsPaymentConfirmation == true { throw InboxDraftError.paymentNotConfirmed }
        return try finish(stored, id: id, as: draft, categoryKinds: categoryKinds, now: now)
    }

    /// Phase 10: finishes a captured payment once the user confirmed, in the Tally Tap review, that it went through and
    /// that its amount, currency and day are final. The transaction keeps the source `shortcutsPayment`.
    @discardableResult
    func confirmCapturedPayment(id: UUID, as draft: TransactionDraft, confirmation: PaymentCaptureConfirmation,
                                categoryKinds: [UUID: CategoryKind], now: Date = .now) throws -> TransactionRecord {
        // Only a captured payment goes this way; any other draft is finished through `confirmDraft`.
        guard let stored = try row(id: id), InboxDraftSource(rawValue: stored.sourceRaw) == .shortcutsPayment else { throw RepositoryError.notFound }
        var d = draft
        d.source = .shortcutsPayment
        return try finish(stored, id: id, as: d, categoryKinds: categoryKinds, now: now)
    }

    private func finish(_ stored: InboxDraft, id: UUID, as draft: TransactionDraft, categoryKinds: [UUID: CategoryKind], now: Date) throws -> TransactionRecord {
        var d = draft
        d.editingId = nil
        d.receiptId = nil
        d.recurringBillId = nil
        let record = try d.makeRecord(categoryKinds: categoryKinds, now: now,
                                    fallbackTitle: TransactionRepository.fallbackTitle(for: d, context: context))
        do {
            context.insert(MoneyTransaction(record: record))
            context.delete(stored)
            try InboxDraftPurposes.set(nil, draftId: id, context: context, now: now)
            try logger.measure(.databaseSave) { try context.save() }
        } catch {
            context.rollback()
            throw error
        }
        noteFinished(id, at: now)
        return record
    }

    func undoConfirmation(transactionId: UUID, restoring draft: InboxDraftRecord) throws {
        let target = transactionId
        var fetch = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.id == target })
        fetch.fetchLimit = 1
        guard let t = try context.fetch(fetch).first else { throw RepositoryError.notFound }
        do {
            context.delete(t)
            try SplitRepository(context: context).transactionDeleted(transactionId)
            try SubscriptionRepository(context: context).targetDeleted(transactionId)
            try LiabilityRepository(context: context).transactionDeleted(transactionId)
            if try row(id: draft.id) == nil { context.insert(InboxDraft(record: draft)) }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        finishedDrafts[draft.id] = nil
    }

    /// Removes a draft. No transaction is touched. The user confirms first.
    func discard(id: UUID) throws {
        guard let stored = try row(id: id) else { throw RepositoryError.notFound }
        do {
            context.delete(stored)
            try InboxDraftPurposes.set(nil, draftId: id, context: context, now: .now)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}

// MARK: Backup

/// The optional `drafts` backup section. Absent in backups made before schema 9.0.0. An older build
/// skips it, which loses only unfinished drafts, so the payload version stays 1.
struct BackupInboxDraftData: Codable, Equatable, Sendable {
    var drafts: [InboxDraftRecord] = []
    /// What each draft was for (2.2 and later). Missing in older backups, which restore exactly as before.
    var purposes: [BackupDraftPurpose]?

    var isEmpty: Bool { drafts.isEmpty }

    @MainActor
    static func make(from context: ModelContext) throws -> BackupInboxDraftData {
        let drafts = try InboxDraftRepository(context: context).drafts()
        // Only purposes whose draft is still here: one left behind by a draft removed elsewhere would make the whole
        // backup fail its own check on restore.
        let ids = Set(drafts.map(\.id))
        let purposes = try InboxDraftPurposes.all(context: context).filter { ids.contains($0.draftId) }
        return BackupInboxDraftData(drafts: drafts, purposes: purposes.isEmpty ? nil : purposes)
    }

    /// Rejects anything the app could never have written.
    func validate() throws {
        guard drafts.count <= InboxDraftRecord.maximumDrafts, Set(drafts.map(\.id)).count == drafts.count else { throw BackupError.invalidContents }
        if let purposes {
            let ids = Set(drafts.map(\.id))
            guard purposes.count <= drafts.count, Set(purposes.map(\.draftId)).count == purposes.count,
                  purposes.allSatisfy({ ids.contains($0.draftId) }) else { throw BackupError.invalidContents }
        }
        do {
            for d in drafts { try InboxDraftRules.validate(d) }
        } catch {
            throw BackupError.invalidContents
        }
    }

    /// Adds drafts this iPhone doesn't have. Never creates, changes or deletes a transaction. A category
    /// is kept only through the restore's category map, and a payment method only if it exists here or
    /// arrives in the same backup. Drafts past the device limit are skipped and counted.
    @MainActor
    func restore(into context: ModelContext, categoryMap: [UUID: UUID], knownPaymentMethodIds: Set<UUID>) throws -> (added: Int, skipped: Int) {
        let existing = try context.fetch(FetchDescriptor<InboxDraft>())
        var ids = Set(existing.map(\.id))
        var total = existing.count
        var added = 0, skipped = 0
        let purposeByDraft = Dictionary((purposes ?? []).map { ($0.draftId, $0.carried) }, uniquingKeysWith: { a, _ in a })
        let loanIds = Set(try context.fetch(FetchDescriptor<LoanAccount>()).map(\.id))
        let debtIds = Set(try context.fetch(FetchDescriptor<PersonalDebt>()).map(\.id))
        for var d in drafts where !ids.contains(d.id) {
            guard total < InboxDraftRecord.maximumDrafts else { skipped += 1; continue }
            d.categoryId = d.categoryId.flatMap { categoryMap[$0] }
            if let m = d.paymentMethodId, !knownPaymentMethodIds.contains(m) { d.paymentMethodId = nil }
            context.insert(InboxDraft(record: d))
            // A purpose comes back only with the draft it belongs to, and only when its loan or person is here.
            if var carried = purposeByDraft[d.id] {
                carried.linkedTransactionId = nil
                let loanOK = carried.loanId.map(loanIds.contains) ?? true
                let debtOK = carried.personalDebtId.map(debtIds.contains) ?? true
                if loanOK && debtOK { try InboxDraftPurposes.set(carried, draftId: d.id, context: context, now: d.updatedAt) }
            }
            ids.insert(d.id)
            total += 1
            added += 1
        }
        return (added, skipped)
    }
}
