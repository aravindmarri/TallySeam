import Foundation
import SwiftData

/// What Quick Add saves for one real-world money movement. Every case is exactly one transaction.
enum MovementPlan: Sendable {
    /// A new transaction, with the purpose the person chose saved beside it (nil: counted by its type).
    case entry(TransactionDraft, purpose: TransactionClassificationRecord?, fallbackTitle: String?)
    /// A loan payment through the existing loan payment workflow.
    case loanPayment(LoanPaymentDraft)
    /// A new transaction and the new personal debt it starts (money lent or borrowed).
    case newDebt(TransactionDraft, PersonalDebtRecord, fallbackTitle: String?)
    /// A new transaction and an entry on an existing personal debt (a repayment, or more lent or borrowed).
    case debtEntry(TransactionDraft, debtId: UUID, kind: PersonalDebtEntryKind, fallbackTitle: String?)

    /// A transaction with nothing saved beside it.
    var isPlainEntry: Bool {
        if case .entry(_, nil, _) = self { return true }
        return false
    }
}

/// What a recorded movement needs to be undone exactly.
struct MovementReceipt: Sendable {
    var transaction: TransactionRecord
    var loanPayment: RecordedLoanPayment?
    /// Set only when this same save created the personal debt, so undo removes it again.
    var createdDebtId: UUID?

    init(transaction: TransactionRecord, loanPayment: RecordedLoanPayment? = nil, createdDebtId: UUID? = nil) {
        self.transaction = transaction
        self.loanPayment = loanPayment
        self.createdDebtId = createdDebtId
    }
}

/// Saves and undoes a Quick Add money movement through `LiabilityRepository`, so loan payments, purposes and personal
/// debts follow exactly the rules their own screens follow.
@MainActor
protocol MoneyMovementSaving: AnyObject {
    func record(_ plan: MovementPlan, categoryKinds: [UUID: CategoryKind], now: Date) throws -> MovementReceipt
    /// Records the movement and removes the inbox draft it finishes, in one save.
    func record(_ plan: MovementPlan, finishingDraft draftId: UUID?, categoryKinds: [UUID: CategoryKind], now: Date) throws -> MovementReceipt
    func undo(_ receipt: MovementReceipt) throws
    /// Undoes a movement that finished an inbox draft and puts the draft back (same id, with its purpose), in one save.
    func undo(_ receipt: MovementReceipt, restoringDraft draft: InboxDraftRecord, carrying carried: CarriedPurpose?) throws
}

extension MoneyMovementSaving {
    func record(_ plan: MovementPlan, finishingDraft draftId: UUID?, categoryKinds: [UUID: CategoryKind], now: Date) throws -> MovementReceipt {
        try record(plan, categoryKinds: categoryKinds, now: now)
    }
}

@MainActor
final class MoneyMovementRepository: MoneyMovementSaving {
    private let context: ModelContext

    init(context: ModelContext) { self.context = context }

    func record(_ plan: MovementPlan, categoryKinds: [UUID: CategoryKind], now: Date) throws -> MovementReceipt {
        try LiabilityRepository(context: context).recordMovement(plan, categoryKinds: categoryKinds, now: now)
    }

    func record(_ plan: MovementPlan, finishingDraft draftId: UUID?, categoryKinds: [UUID: CategoryKind], now: Date) throws -> MovementReceipt {
        try LiabilityRepository(context: context).recordMovement(plan, finishingDraft: draftId, categoryKinds: categoryKinds, now: now)
    }

    func undo(_ receipt: MovementReceipt) throws {
        try LiabilityRepository(context: context).undoMovement(receipt)
    }

    func undo(_ receipt: MovementReceipt, restoringDraft draft: InboxDraftRecord, carrying carried: CarriedPurpose?) throws {
        try LiabilityRepository(context: context).undoMovement(receipt, restoringDraft: draft, carrying: carried)
    }
}

/// The loans and personal debts Quick Add can offer, read once when it opens.
@MainActor
enum MovementLoader {
    static func load(context: ModelContext) throws -> (loans: [MovementLoan], debts: [MovementDebt]) {
        let loans = try context.fetch(FetchDescriptor<LoanAccount>(sortBy: [SortDescriptor(\.createdAt)]))
            .map(\.record).filter { $0.status.isOpen }.map(MovementLoan.init)
        let entries = try context.fetch(FetchDescriptor<PersonalDebtEntry>()).compactMap(\.record)
        let debts = try context.fetch(FetchDescriptor<PersonalDebt>(sortBy: [SortDescriptor(\.createdAt)])).compactMap(\.record)
            .filter { $0.closedAt == nil }
            .map { d in
                MovementDebt(id: d.id, direction: d.direction, counterparty: d.counterparty, currencyCode: d.currencyCode,
                             remainingMinorUnits: PersonalDebtMath.balance(d, entries: entries).remainingMinorUnits)
            }
        return (loans, debts)
    }
}
