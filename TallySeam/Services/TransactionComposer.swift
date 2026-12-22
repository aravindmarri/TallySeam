import Foundation

/// Saves a composed entry for the full editor through the same repositories Quick Add uses, choosing the one that keeps
/// everything in a single save. It holds no rules of its own.
@MainActor
struct TransactionComposer {
    let transactions: any TransactionSaving
    let movements: any MoneyMovementSaving
    let obligations: any ObligationSaving
    let drafts: any InboxDraftSaving

    /// The saved transaction, or nil when a bill or subscription was set up without a payment. `allowing` holds the
    /// duplicate questions the person already answered.
    @discardableResult
    func save(_ c: TransactionComposition, allowing: Set<ObligationDuplicate.Check> = [], allowsSameDayDuplicate: Bool = false,
              categoryKinds: [UUID: CategoryKind], fallbackTitle: String?, now: Date) throws -> TransactionRecord? {
        if c.draft.editingId != nil { return try transactions.save(c.draft, categoryKinds: categoryKinds, now: now) }
        if c.obligation != .none {
            let receipt = try obligations.record(c, allowing: allowing, categoryKinds: categoryKinds, now: now)
            if let id = c.inboxDraftId { drafts.noteFinished(draftId: id, at: now) }
            return receipt.transaction
        }
        var draft = c.draft
        draft.newId = c.entryId
        if let carried = c.carried {
            let record = try draft.makeRecord(categoryKinds: categoryKinds, now: now, fallbackTitle: fallbackTitle)
            var plan = carried.plan(for: draft, record: record)
            if case .loanPayment(var payment) = plan {
                payment.allowsSameDayDuplicate = allowsSameDayDuplicate
                plan = .loanPayment(payment)
            }
            let receipt = try movements.record(plan, finishingDraft: c.inboxDraftId, categoryKinds: categoryKinds, now: now)
            if let id = c.inboxDraftId { drafts.noteFinished(draftId: id, at: now) }
            return receipt.transaction
        }
        if let id = c.inboxDraftId {
            do {
                return try drafts.confirmDraft(id: id, as: draft, categoryKinds: categoryKinds, now: now)
            } catch RepositoryError.notFound {
                throw QuickCaptureInboxError.draftAlreadyGone
            }
        }
        return try transactions.save(draft, categoryKinds: categoryKinds, now: now)
    }
}
