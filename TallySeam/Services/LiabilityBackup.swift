import Foundation
import SwiftData

/// The optional `liabilities` section of a backup (schema 12.0.0): purposes, loans with their payments, balance
/// history and rate changes, and personal debts with their entries. The transactions themselves travel in the
/// transactions section as usual.
struct BackupLiabilityData: Codable, Equatable, Sendable {
    var classifications: [TransactionClassificationRecord] = []
    var loans: [LoanRecord] = []
    var payments: [LoanPaymentRecord] = []
    var balanceEvents: [LoanBalanceEventRecord] = []
    var rateChanges: [LoanRateChangeRecord] = []
    var debts: [PersonalDebtRecord] = []
    var debtEntries: [PersonalDebtEntryRecord] = []

    var isEmpty: Bool {
        classifications.isEmpty && loans.isEmpty && payments.isEmpty && balanceEvents.isEmpty && rateChanges.isEmpty && debts.isEmpty
            && debtEntries.isEmpty
    }

    @MainActor
    static func make(from context: ModelContext) throws -> BackupLiabilityData {
        BackupLiabilityData(
            classifications: try context.fetch(FetchDescriptor<TransactionClassification>(sortBy: [SortDescriptor(\.confirmedAt)])).map(\.record),
            loans: try context.fetch(FetchDescriptor<LoanAccount>(sortBy: [SortDescriptor(\.createdAt)])).map(\.record),
            payments: try context.fetch(FetchDescriptor<LoanPayment>(sortBy: [SortDescriptor(\.createdAt)])).map(\.record),
            balanceEvents: try context.fetch(FetchDescriptor<LoanBalanceEvent>(sortBy: [SortDescriptor(\.date)])).compactMap(\.record),
            rateChanges: try context.fetch(FetchDescriptor<LoanRateChange>(sortBy: [SortDescriptor(\.effectiveDate)])).map(\.record),
            debts: try context.fetch(FetchDescriptor<PersonalDebt>(sortBy: [SortDescriptor(\.createdAt)])).compactMap(\.record),
            debtEntries: try context.fetch(FetchDescriptor<PersonalDebtEntry>(sortBy: [SortDescriptor(\.date)])).compactMap(\.record))
    }

    /// Rejects anything the app could never have written: duplicate ids, counts over the limits, amounts, rates or
    /// dates out of range, a link to a row that isn't in the backup, a breakdown that doesn't add up to its
    /// transaction, mixed currencies, or two rows claiming the same transaction. Nothing is imported if this fails.
    func validate(transactions: [TransactionRecord]) throws {
        func unique(_ ids: [UUID]) -> Bool { Set(ids).count == ids.count }
        guard classifications.count <= TransactionClassificationRecord.maximumClassifications, loans.count <= LoanRecord.maximumLoans,
              payments.count <= LoanPaymentRecord.maximumPayments, balanceEvents.count <= LoanBalanceEventRecord.maximumEvents,
              rateChanges.count <= LoanRateChangeRecord.maximumChanges, debts.count <= PersonalDebtRecord.maximumDebts,
              debtEntries.count <= PersonalDebtEntryRecord.maximumEntries,
              unique(classifications.map(\.id)), unique(loans.map(\.id)), unique(payments.map(\.id)), unique(balanceEvents.map(\.id)),
              unique(rateChanges.map(\.id)), unique(debts.map(\.id)), unique(debtEntries.map(\.id)),
              // One purpose and one loan payment per transaction; one personal debt entry per transaction.
              unique(classifications.map(\.transactionId)), unique(payments.map(\.transactionId)),
              unique(debtEntries.compactMap(\.transactionId) + debts.compactMap(\.transactionId)),
              unique(loans.compactMap(\.cardPaymentMethodId)) else {
            throw BackupError.invalidContents
        }
        let byTransaction = Dictionary(transactions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let loanById = Dictionary(loans.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let debtById = Dictionary(debts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let paymentTransactions = Set(payments.map(\.transactionId))
        let maxText = BackupPayload.maximumTextLength
        do {
            for l in loans {
                try LiabilityRules.validate(l)
                guard balanceEvents.contains(where: { $0.loanId == l.id && $0.kind == .reportedBalance }) else { throw BackupError.invalidContents }
            }
            for e in balanceEvents {
                try LiabilityRules.validate(e)
                guard loanById[e.loanId] != nil else { throw BackupError.invalidContents }
            }
            for c in rateChanges {
                try LiabilityRules.validate(c)
                guard loanById[c.loanId] != nil else { throw BackupError.invalidContents }
            }
            for p in payments {
                guard let loan = loanById[p.loanId], let t = byTransaction[p.transactionId], t.currencyCode == loan.currencyCode,
                      t.transactionType == .expense || t.transactionType == .transfer, !t.isRefund else { throw BackupError.invalidContents }
                if let a = p.allocation { guard a.isValid(forPayment: t.amountMinorUnits) else { throw BackupError.invalidContents } }
            }
            // Versions 2.1 and 2.2 could store a debt that is due before it was made, was repaid by more than its amount
            // after an edit, or has a repayment linked in another currency. Such a debt is restored exactly as it was on
            // the other iPhone: refusing it would refuse everything else in the backup with it.
            for d in debts {
                var checked = d
                checked.dueDate = nil
                try LiabilityRules.validate(checked)
                if let id = d.transactionId { guard byTransaction[id] != nil else { throw BackupError.invalidContents } }
            }
            for e in debtEntries {
                try LiabilityRules.validate(e)
                guard debtById[e.debtId] != nil else { throw BackupError.invalidContents }
                if let id = e.transactionId { guard byTransaction[id] != nil else { throw BackupError.invalidContents } }
            }
            for c in classifications {
                guard let t = byTransaction[c.transactionId], (c.counterparty?.count ?? 0) <= maxText else { throw BackupError.invalidContents }
                // A purpose from a newer app reads as unclassified and is skipped at restore, never guessed.
                guard c.purpose != .unclassified else { continue }
                guard c.purpose.directions.contains(CashDirection(t)) else { throw BackupError.invalidContents }
                guard (c.purpose == .loanPayment) == paymentTransactions.contains(c.transactionId) else { throw BackupError.invalidContents }
                if let id = c.loanId { guard let loan = loanById[id], loan.currencyCode == t.currencyCode else { throw BackupError.invalidContents } }
                if c.purpose.needsLoan { guard c.loanId != nil else { throw BackupError.invalidContents } }
                if let id = c.personalDebtId { guard debtById[id] != nil else { throw BackupError.invalidContents } }
                if c.purpose.needsPersonalDebt { guard c.personalDebtId != nil else { throw BackupError.invalidContents } }
                if let id = c.linkedTransactionId {
                    guard c.purpose.canLinkExpense, id != c.transactionId, let expense = byTransaction[id], expense.transactionType == .expense,
                          !expense.isRefund, expense.currencyCode == t.currencyCode else { throw BackupError.invalidContents }
                }
                if let expected = c.expectedBackMinorUnits {
                    guard c.purpose == .reimbursableExpense, expected > 0, expected <= t.amountMinorUnits else { throw BackupError.invalidContents }
                }
            }
            for p in payments {
                guard classifications.contains(where: { $0.transactionId == p.transactionId && $0.purpose == .loanPayment && $0.loanId == p.loanId }) else {
                    throw BackupError.invalidContents
                }
            }
        } catch {
            throw BackupError.invalidContents
        }
    }

    /// Adds what this iPhone doesn't have. Nothing already here is changed or removed:
    /// - a loan or personal debt is added only when its id is new (and its card isn't already tracked);
    /// - balance rows, rate changes, payments and entries are added only for loans and debts added by this restore;
    /// - a purpose or a link to a transaction is added only for a transaction added by this same restore.
    /// Everything left out is counted in `skipped`, so the summary can say so.
    @MainActor
    func restore(into context: ModelContext, addedTransactionIds: Set<UUID>,
                 knownPaymentMethodIds: Set<UUID>) throws -> (loans: Int, payments: Int, debts: Int, purposes: Int, skipped: Int,
                                                                loansWithoutPayments: Int) {
        var skipped = 0
        let existingLoans = try context.fetch(FetchDescriptor<LoanAccount>())
        let existingLoanIds = Set(existingLoans.map(\.id))
        var trackedCards = Set(existingLoans.compactMap(\.cardPaymentMethodId))
        var loanCount = existingLoans.count
        let knownBills = Set(try context.fetch(FetchDescriptor<RecurringBill>()).map(\.id))
            .union(context.insertedModelsArray.compactMap { ($0 as? RecurringBill)?.id })
        var addedLoans = Set<UUID>()
        for l in loans {
            guard !existingLoanIds.contains(l.id), loanCount < LoanRecord.maximumLoans else { skipped += 1; continue }
            var copy = l
            if let card = copy.cardPaymentMethodId {
                guard !trackedCards.contains(card) else { skipped += 1; continue }
                // The card itself was deleted: the loan is still owed.
                if knownPaymentMethodIds.contains(card) { trackedCards.insert(card) } else { copy.cardPaymentMethodId = nil }
            }
            if let method = copy.paymentMethodId, !knownPaymentMethodIds.contains(method) { copy.paymentMethodId = nil }
            if let bill = copy.billId, !knownBills.contains(bill) { copy.billId = nil }
            context.insert(LoanAccount(record: copy))
            addedLoans.insert(l.id)
            loanCount += 1
        }
        for e in balanceEvents {
            guard addedLoans.contains(e.loanId) else { skipped += 1; continue }
            var copy = e
            if let t = copy.linkedTransactionId, !addedTransactionIds.contains(t) { copy.linkedTransactionId = nil }
            context.insert(LoanBalanceEvent(record: copy))
        }
        for c in rateChanges {
            guard addedLoans.contains(c.loanId) else { skipped += 1; continue }
            context.insert(LoanRateChange(record: c))
        }
        var addedPayments = Set<UUID>()
        var loansWithoutPayments = Set<UUID>()
        for p in payments {
            guard addedLoans.contains(p.loanId), addedTransactionIds.contains(p.transactionId) else {
                // The loan comes back but its payment's transaction was already here, so its balance is higher than it was.
                if addedLoans.contains(p.loanId) { loansWithoutPayments.insert(p.loanId) }
                skipped += 1
                continue
            }
            context.insert(LoanPayment(record: p))
            addedPayments.insert(p.transactionId)
        }

        let existingDebts = Set(try context.fetch(FetchDescriptor<PersonalDebt>()).map(\.id))
        var debtCount = existingDebts.count
        var addedDebts = Set<UUID>()
        for d in debts {
            guard !existingDebts.contains(d.id), debtCount < PersonalDebtRecord.maximumDebts else { skipped += 1; continue }
            var copy = d
            if let t = copy.transactionId, !addedTransactionIds.contains(t) { copy.transactionId = nil }
            context.insert(PersonalDebt(record: copy))
            addedDebts.insert(d.id)
            debtCount += 1
        }
        for e in debtEntries {
            guard addedDebts.contains(e.debtId) else { skipped += 1; continue }
            var copy = e
            if let t = copy.transactionId, !addedTransactionIds.contains(t) { copy.transactionId = nil }
            context.insert(PersonalDebtEntry(record: copy))
        }

        var purposes = 0
        for c in classifications {
            guard c.purpose != .unclassified, addedTransactionIds.contains(c.transactionId) else { skipped += 1; continue }
            // A purpose that needs a row this restore didn't add is left out, so the transaction counts by its type.
            if c.purpose == .loanPayment, !addedPayments.contains(c.transactionId) { skipped += 1; continue }
            if let loan = c.loanId, !addedLoans.contains(loan) { skipped += 1; continue }
            if let debt = c.personalDebtId, !addedDebts.contains(debt) { skipped += 1; continue }
            var copy = c
            if let linked = copy.linkedTransactionId, !addedTransactionIds.contains(linked) { copy.linkedTransactionId = nil }
            context.insert(TransactionClassification(record: copy))
            purposes += 1
        }
        return (addedLoans.count, addedPayments.count, addedDebts.count, purposes, skipped, loansWithoutPayments.count)
    }
}
