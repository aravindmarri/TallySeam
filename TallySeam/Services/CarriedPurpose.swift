import Foundation
import SwiftData

/// What a transaction meant (its purpose and what it paid), carried when a transaction is continued in the full
/// editor, copied by Repeat or Duplicate, or kept for later in the Financial Inbox. It is saved through
/// `LiabilityRepository.recordMovement`, so a carried loan payment, personal debt entry or purpose follows exactly the
/// rules of the screen that made it.
struct CarriedPurpose: Codable, Equatable, Sendable {
    var purpose: TransactionPurpose
    var counterparty: String?
    var loanId: UUID?
    var loanPaymentKind: LoanPaymentKind?
    var personalDebtId: UUID?
    /// Money lent or borrowed that starts a new record with this person (no personal debt yet).
    var debtDirection: PersonalDebtDirection?
    /// A loan payment's breakdown. Used only while the amount is the one it was typed for.
    var allocation: LoanAllocation?
    /// The expense a reimbursement or refund pays back.
    var linkedTransactionId: UUID?
    var expectedBackMinorUnits: Int64?
    /// The bill or subscription the entry was going to create or pay (2.2). Absent in what an earlier version kept.
    var obligation: ObligationChoice?

    init(purpose: TransactionPurpose, counterparty: String? = nil, loanId: UUID? = nil, loanPaymentKind: LoanPaymentKind? = nil,
         personalDebtId: UUID? = nil, debtDirection: PersonalDebtDirection? = nil, allocation: LoanAllocation? = nil,
         linkedTransactionId: UUID? = nil, expectedBackMinorUnits: Int64? = nil) {
        self.purpose = purpose; self.counterparty = counterparty; self.loanId = loanId; self.loanPaymentKind = loanPaymentKind
        self.personalDebtId = personalDebtId; self.debtDirection = debtDirection; self.allocation = allocation
        self.linkedTransactionId = linkedTransactionId; self.expectedBackMinorUnits = expectedBackMinorUnits
    }

    /// What Quick Add would have saved, so nothing is lost when it continues in the full editor or the inbox.
    init?(plan: MovementPlan, debtDirection: (UUID) -> PersonalDebtDirection?) {
        switch plan {
        case .loanPayment(let d):
            self.init(purpose: .loanPayment, loanId: d.loanId, loanPaymentKind: d.kind, allocation: d.allocation)
        case .entry(_, let p, _):
            guard let p else { return nil }
            self.init(purpose: p.purpose, counterparty: p.counterparty, loanId: p.loanId, personalDebtId: p.personalDebtId,
                      linkedTransactionId: p.linkedTransactionId, expectedBackMinorUnits: p.expectedBackMinorUnits)
        case .newDebt(_, let debt, _):
            self.init(purpose: debt.direction == .lent ? .moneyLent : .moneyBorrowed, counterparty: debt.counterparty, debtDirection: debt.direction)
        case .debtEntry(_, let debtId, let kind, _):
            guard let direction = debtDirection(debtId), let purpose = LiabilityRepository.purpose(for: kind, direction: direction) else { return nil }
            self.init(purpose: purpose, personalDebtId: debtId, debtDirection: direction)
        }
    }

    /// What still applies to a new copy of a transaction (Repeat, Duplicate). A link to one particular expense never
    /// does, a breakdown only for the same amount, and a purpose that needs a personal debt only with that debt.
    static func forCopy(of classification: TransactionClassificationRecord, payment: LoanPaymentRecord?) -> CarriedPurpose? {
        let c = classification
        switch c.purpose {
        case .unclassified, .expense, .income:
            return nil
        case .loanPayment:
            guard let payment else { return nil }
            return CarriedPurpose(purpose: .loanPayment, counterparty: c.counterparty, loanId: payment.loanId, loanPaymentKind: payment.kind,
                                  allocation: payment.allocation)
        default:
            if c.purpose.needsPersonalDebt && c.personalDebtId == nil { return nil }
            if c.purpose.needsLoan && c.purpose != .loanDisbursement { return nil }
            return CarriedPurpose(purpose: c.purpose, counterparty: c.counterparty, loanId: c.loanId, personalDebtId: c.personalDebtId,
                                  expectedBackMinorUnits: c.purpose == .reimbursableExpense ? c.expectedBackMinorUnits : nil)
        }
    }

    /// The movement to save for `draft` (already checked by the caller) carrying this purpose. A breakdown that no
    /// longer adds up to the amount is left out, so the payment waits for a new one rather than being wrong.
    func plan(for draft: TransactionDraft, record: TransactionRecord) -> MovementPlan {
        switch purpose {
        case .loanPayment where loanId != nil:
            var d = LoanPaymentDraft(loanId: loanId!, amountMinorUnits: record.amountMinorUnits, date: record.transactionDate,
                                     paymentMethodId: record.paymentMethodId, kind: loanPaymentKind ?? .regular,
                                     allocation: allocation.flatMap { $0.isValid(forPayment: record.amountMinorUnits) ? $0 : nil })
            d.advancesSchedule = (loanPaymentKind ?? .regular) == .regular
            d.title = draft.title
            d.notes = draft.notes
            return .loanPayment(d)
        case .moneyLent, .moneyBorrowed, .loanRepaymentReceived, .borrowedMoneyRepaid, .interestReceived:
            if let debtId = personalDebtId, let kind = entryKind {
                return .debtEntry(draft, debtId: debtId, kind: kind, fallbackTitle: nil)
            }
            if let direction = debtDirection ?? (purpose == .moneyLent ? .lent : purpose == .moneyBorrowed ? .borrowed : nil),
               purpose == .moneyLent || purpose == .moneyBorrowed {
                return .newDebt(draft, PersonalDebtRecord(direction: direction, counterparty: counterparty ?? "", originalMinorUnits: record.amountMinorUnits,
                                                          currencyCode: record.currencyCode, date: record.transactionDate, createdAt: record.createdAt),
                                fallbackTitle: nil)
            }
            return .entry(draft, purpose: nil, fallbackTitle: nil)
        default:
            let p = TransactionClassificationRecord(transactionId: record.id, purpose: purpose, counterparty: counterparty, loanId: loanId,
                                                    personalDebtId: personalDebtId, linkedTransactionId: linkedTransactionId,
                                                    expectedBackMinorUnits: expectedBackMinorUnits, confirmedAt: record.createdAt)
            return .entry(draft, purpose: p, fallbackTitle: nil)
        }
    }

    private var entryKind: PersonalDebtEntryKind? {
        switch purpose {
        case .moneyLent, .moneyBorrowed: .increase
        case .loanRepaymentReceived, .borrowedMoneyRepaid: .repayment
        case .interestReceived: .interest
        default: nil
        }
    }

    /// Shown where the carried purpose is listed: the loan or person it belongs to when known.
    func summary(loanName: (UUID) -> String?) -> String {
        if purpose == .loanPayment, let id = loanId, let name = loanName(id) { return "Payment for \(name)" }
        if let who = counterparty, !who.isEmpty { return "\(purpose.title) · \(who)" }
        return purpose.title
    }

    /// The transaction type a carried purpose needs: a loan payment is money paid out.
    var requiredType: TransactionType? { purpose == .loanPayment ? .expense : nil }
}

/// A purpose kept with a Financial Inbox draft (schema 13.0.0), so Finish Later never drops what the entry was for.
/// One row per draft, removed with it. The payload is a `CarriedPurpose` in JSON.
@Model
final class InboxDraftPurpose {
    @Attribute(.unique) var id: UUID
    var draftId: UUID
    var payload: Data
    var updatedAt: Date

    init(id: UUID = UUID(), draftId: UUID, payload: Data, updatedAt: Date) {
        self.id = id; self.draftId = draftId; self.payload = payload; self.updatedAt = updatedAt
    }

    var carried: CarriedPurpose? { try? JSONDecoder().decode(CarriedPurpose.self, from: payload) }
}

/// The inbox drafts' purposes in a backup (absent from backups written before 2.2).
struct BackupDraftPurpose: Codable, Equatable, Sendable {
    var draftId: UUID
    var carried: CarriedPurpose
}

@MainActor
enum InboxDraftPurposes {
    static func carried(draftId: UUID, context: ModelContext) throws -> CarriedPurpose? {
        try row(draftId: draftId, context: context)?.carried
    }

    /// Saves or clears the purpose kept with a draft, inside the caller's save.
    static func set(_ carried: CarriedPurpose?, draftId: UUID, context: ModelContext, now: Date) throws {
        let existing = try row(draftId: draftId, context: context)
        guard let carried else {
            if let existing { context.delete(existing) }
            return
        }
        let data = try JSONEncoder().encode(carried)
        if let existing {
            existing.payload = data
            existing.updatedAt = now
        } else {
            context.insert(InboxDraftPurpose(draftId: draftId, payload: data, updatedAt: now))
        }
    }

    static func all(context: ModelContext) throws -> [BackupDraftPurpose] {
        try context.fetch(FetchDescriptor<InboxDraftPurpose>()).compactMap { row in row.carried.map { BackupDraftPurpose(draftId: row.draftId, carried: $0) } }
    }

    private static func row(draftId: UUID, context: ModelContext) throws -> InboxDraftPurpose? {
        let key = draftId
        var d = FetchDescriptor<InboxDraftPurpose>(predicate: #Predicate { $0.draftId == key })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}
