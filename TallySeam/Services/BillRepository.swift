import Foundation
import SwiftData

/// How a bill payment is recorded. Either way exactly one expense transaction ends up linked.
enum BillPayment: Equatable, Sendable {
    /// Creates a new expense for the bill.
    case newTransaction(amountMinorUnits: Int64, date: Date, paymentMethodId: UUID?)
    /// Links an expense that was already recorded (for example from a receipt) instead of creating another one.
    case existingTransaction(id: UUID)
}

extension BillSchedule {
    /// Existing expenses that could be this bill's payment: same currency, not already linked to a bill,
    /// within `windowDays` of the due date. Exact amount matches come first, then the closest dates.
    static func paymentCandidates(_ records: [TransactionRecord], dueDate: Date, expectedAmount: Int64?, currencyCode: String,
                                  calendar: Calendar, windowDays: Int = 10) -> [TransactionRecord] {
        let due = calendar.startOfDay(for: dueDate)
        func distance(_ r: TransactionRecord) -> Int {
            abs(calendar.dateComponents([.day], from: due, to: calendar.startOfDay(for: r.transactionDate)).day ?? .max)
        }
        return records
            .filter { $0.transactionType == .expense && !$0.isRefund && $0.recurringBillId == nil
                && $0.currencyCode == currencyCode && distance($0) <= windowDays }
            .sorted { a, b in
                let am = a.amountMinorUnits == expectedAmount, bm = b.amountMinorUnits == expectedAmount
                if am != bm { return am }
                let da = distance(a), db = distance(b)
                if da != db { return da < db }
                return a.id.uuidString < b.id.uuidString
            }
    }
}

/// Recurring bills: create, edit, pause, delete, and record payments. Every change is one save: if it fails, nothing is
/// left pending, so a later save can't write a change the person was told failed.
@MainActor
final class BillRepository {
    private let context: ModelContext
    private let calendar: Calendar

    init(context: ModelContext, calendar: Calendar = .current) {
        self.context = context
        self.calendar = calendar
    }

    func fetch(id: UUID) throws -> RecurringBill? {
        var d = FetchDescriptor<RecurringBill>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    private func saving<T>(_ body: () throws -> T) throws -> T {
        do {
            let result = try body()
            try context.save()
            return result
        } catch {
            context.rollback()
            throw error
        }
    }

    @discardableResult
    func save(_ draft: BillDraft, now: Date = .now) throws -> RecurringBill {
        try saving { try apply(draft, id: UUID(), now: now) }
    }

    /// Creates or changes a bill without saving, for a caller that saves it together with its first payment.
    func apply(_ draft: BillDraft, id newId: UUID, now: Date) throws -> RecurringBill {
        if let first = draft.validationErrors.first { throw first }
        guard case .some(let amount) = draft.expectedAmount else { throw BillDraft.ValidationError.invalidAmount }
        let bill: RecurringBill
        if let id = draft.editingId {
            guard let existing = try fetch(id: id) else { throw RepositoryError.notFound }
            bill = existing
        } else {
            bill = RecurringBill(id: newId, title: draft.trimmedTitle, expectedAmountMinorUnits: amount, currencyCode: draft.currencyCode,
                                 recurrenceRule: draft.rule, nextDueDate: draft.nextDueDate)
            context.insert(bill)
        }
        bill.title = draft.trimmedTitle
        bill.expectedAmountMinorUnits = amount
        bill.currencyCode = draft.currencyCode
        bill.categoryId = try expenseCategory(draft.categoryId)
        bill.paymentMethodId = draft.paymentMethodId
        bill.recurrenceRule = draft.rule
        bill.customIntervalDays = draft.rule == .custom ? draft.customIntervalDays : nil
        bill.nextDueDate = draft.nextDueDate
        bill.isActive = draft.isActive
        let notes = draft.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        bill.notes = notes.isEmpty ? nil : notes
        var terms = try draft.terms ?? BillTermsStore.terms(billId: bill.id, context: context)
        terms.billId = bill.id
        // An active bill isn't cancelled.
        if draft.isActive { terms.cancelledOn = nil }
        try BillTermsStore.set(terms, context: context, now: now)
        return bill
    }

    func terms(billId: UUID) throws -> BillTermsRecord { try BillTermsStore.terms(billId: billId, context: context) }

    /// Pauses a bill, or makes it active again with the due date it has. `ObligationRepository.resume` also moves a due
    /// date that passed while it was paused.
    func setActive(_ isActive: Bool, billId: UUID, now: Date = .now) throws {
        try saving {
            guard let bill = try fetch(id: billId) else { throw RepositoryError.notFound }
            bill.isActive = isActive
            if isActive {
                var terms = try BillTermsStore.terms(billId: billId, context: context)
                terms.cancelledOn = nil
                try BillTermsStore.set(terms, context: context, now: now)
            }
        }
    }

    /// Deletes the bill only. Payments already recorded stay as ordinary expenses with their history intact.
    func delete(id: UUID) throws {
        try saving {
            guard let bill = try fetch(id: id) else { throw RepositoryError.notFound }
            context.delete(bill)
            try SubscriptionRepository(context: context).targetDeleted(id)
            try LiabilityRepository(context: context).billDeleted(id)
            try BillTermsStore.billDeleted(id, context: context)
        }
    }

    /// Records one payment and moves the bill to its next due date (one period after the current due date).
    /// A bill that is a loan's reminder is paid through the loan instead (`LiabilityRepository`), the same way the
    /// loan's own screen and Quick Add record it: one transaction, one loan payment, and the loan and its bill move on
    /// together. `allowsSameDayDuplicate` is passed on after the person confirmed a second payment of the same period:
    /// without it, a period that already has a payment throws `ObligationDuplicate.periodAlreadyPaid`.
    @discardableResult
    func markPaid(billId: UUID, payment: BillPayment, allowsSameDayDuplicate: Bool = false, now: Date = .now) throws -> TransactionRecord {
        guard let bill = try fetch(id: billId) else { throw RepositoryError.notFound }
        if let loan = try loanPaidBy(bill) {
            let liabilities = LiabilityRepository(context: context, calendar: calendar)
            switch payment {
            case let .newTransaction(amount, date, paymentMethodId):
                guard amount > 0 else { throw TransactionDraft.ValidationError.zeroAmount }
                return try liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: amount, date: date,
                                                                      paymentMethodId: paymentMethodId ?? loan.paymentMethodId,
                                                                      allowsSameDayDuplicate: allowsSameDayDuplicate), now: now).transaction
            case let .existingTransaction(id):
                let t = try payableTransaction(id, bill: bill)
                try liabilities.associate(transactionId: id, loanId: loan.id, allocation: nil, advancesSchedule: true, now: now)
                return t.record
            }
        }
        return try saving {
            guard try hasNextStep(bill) else { throw RepositoryError.invalidBillSchedule }
            return try applyPayment(payment, to: bill, allowsDuplicate: allowsSameDayDuplicate, now: now)
        }
    }

    private func applyPayment(_ payment: BillPayment, to bill: RecurringBill, allowsDuplicate: Bool, now: Date) throws -> TransactionRecord {
        let record: TransactionRecord
        switch payment {
        case let .newTransaction(amount, date, paymentMethodId):
            guard amount > 0 else { throw TransactionDraft.ValidationError.zeroAmount }
            if !allowsDuplicate { try refuseSecondPayment(of: bill, on: date) }
            let r = TransactionRecord(transactionDate: date, createdAt: now, updatedAt: now, amountMinorUnits: amount,
                                      currencyCode: bill.currencyCode, title: bill.title, transactionType: .expense,
                                      categoryId: try expenseCategory(bill.categoryId), paymentMethodId: paymentMethodId,
                                      recurringBillId: bill.id)
            context.insert(MoneyTransaction(record: r))
            record = r
        case let .existingTransaction(id):
            let t = try payableTransaction(id, bill: bill)
            if !allowsDuplicate { try refuseSecondPayment(of: bill, on: t.transactionDate) }
            // Only the link and the edit time are written, so linking never rewrites the stored amount.
            t.recurringBillId = bill.id
            t.updatedAt = now
            record = t.record
        }
        try advance(bill)
        return record
    }

    /// An expense that can become this bill's payment, or the reason it can't.
    func payableTransaction(_ id: UUID, bill: RecurringBill) throws -> MoneyTransaction {
        var d = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        guard let t = try context.fetch(d).first else { throw RepositoryError.notFound }
        guard t.transactionType == .expense, !t.isRefund else { throw RepositoryError.billPaymentMustBeExpense }
        guard t.recurringBillId == nil else { throw RepositoryError.transactionAlreadyLinkedToBill }
        guard t.currencyCode == bill.currencyCode else { throw RepositoryError.billCurrencyMismatch }
        return t
    }

    /// Throws when the period a payment on `date` would be for already has one.
    func refuseSecondPayment(of bill: RecurringBill, on date: Date) throws {
        let paid = try paymentRows(billId: bill.id).map(\.transactionDate)
        if let earlier = BillSchedule.earlierPayment(near: date, payments: paid, nextDueDate: bill.nextDueDate, rule: bill.recurrenceRule,
                                                     customIntervalDays: bill.customIntervalDays, calendar: calendar) {
            throw ObligationDuplicate.periodAlreadyPaid(title: bill.title, paidOn: earlier, nextDueDate: bill.nextDueDate)
        }
    }

    private func hasNextStep(_ bill: RecurringBill) throws -> Bool {
        bill.recurrenceRule == .once || BillSchedule.nextDueDate(after: bill.nextDueDate, rule: bill.recurrenceRule,
                                                                 customIntervalDays: bill.customIntervalDays, calendar: calendar) != nil
    }

    /// Moves a bill on one period, without saving. A one-time bill has no next period: it is finished and keeps its date.
    func advance(_ bill: RecurringBill) throws {
        if bill.recurrenceRule == .once {
            bill.isActive = false
            return
        }
        guard let next = BillSchedule.nextDueDate(after: bill.nextDueDate, rule: bill.recurrenceRule,
                                                  customIntervalDays: bill.customIntervalDays, calendar: calendar) else {
            throw RepositoryError.invalidBillSchedule
        }
        bill.nextDueDate = next
    }

    /// The open loan, in the bill's currency, whose payment reminder this bill is.
    func loanPaidBy(_ bill: RecurringBill) throws -> LoanRecord? {
        let key: UUID? = bill.id
        return try context.fetch(FetchDescriptor<LoanAccount>(predicate: #Predicate { $0.billId == key }))
            .map(\.record).first { $0.status.isOpen && $0.currencyCode == bill.currencyCode }
    }

    /// Moves the bill to its next due date without recording a payment (for example a waived month).
    /// Skipping a one-time bill finishes it.
    func skipPeriod(billId: UUID) throws {
        try saving {
            guard let bill = try fetch(id: billId) else { throw RepositoryError.notFound }
            try advance(bill)
        }
    }

    /// Recorded payments for a bill, newest first.
    func payments(billId: UUID) throws -> [TransactionRecord] {
        try paymentRows(billId: billId).map(\.record).sorted { $0.transactionDate > $1.transactionDate }
    }

    private func paymentRows(billId: UUID) throws -> [MoneyTransaction] {
        let key: UUID? = billId
        return try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.recurringBillId == key }))
    }

    /// Keeps only an existing expense category; anything else becomes uncategorized.
    private func expenseCategory(_ id: UUID?) throws -> UUID? {
        guard let id else { return nil }
        var d = FetchDescriptor<SpendingCategory>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        guard let c = try context.fetch(d).first, c.kind == .expense else { return nil }
        return id
    }
}

/// Monthly budgets: create, edit and delete. Budgets are limits, not financial records.
@MainActor
final class BudgetRepository {
    private let context: ModelContext
    private let calendar: Calendar

    init(context: ModelContext, calendar: Calendar = .current) {
        self.context = context
        self.calendar = calendar
    }

    func all() throws -> [BudgetRecord] {
        try context.fetch(FetchDescriptor<Budget>()).map(\.record)
    }

    /// New budgets start in the month containing `now`; editing keeps the original start month.
    @discardableResult
    func save(_ draft: BudgetDraft, now: Date = .now) throws -> BudgetRecord {
        guard let amount = draft.amountMinorUnits else { throw BudgetDraft.ValidationError.invalidAmount }
        if let cid = draft.categoryId {
            var d = FetchDescriptor<SpendingCategory>(predicate: #Predicate { $0.id == cid })
            d.fetchLimit = 1
            guard let c = try context.fetch(d).first, c.kind == .expense else { throw BudgetDraft.ValidationError.notExpenseCategory }
        }
        let budgets = try context.fetch(FetchDescriptor<Budget>())
        if draft.isActive, budgets.contains(where: { $0.id != draft.editingId && $0.isActive && $0.categoryId == draft.categoryId
            && $0.currencyCode == draft.currencyCode }) {
            throw BudgetDraft.ValidationError.duplicate
        }
        let budget: Budget
        if let id = draft.editingId {
            guard let existing = budgets.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
            budget = existing
        } else {
            budget = Budget(categoryId: draft.categoryId, amountMinorUnits: amount, currencyCode: draft.currencyCode,
                            effectiveStartMonth: calendar.monthRange(containing: now).start)
            context.insert(budget)
        }
        budget.categoryId = draft.categoryId
        budget.amountMinorUnits = amount
        budget.currencyCode = draft.currencyCode
        budget.isActive = draft.isActive
        try context.save()
        return budget.record
    }

    func delete(id: UUID) throws {
        guard let b = try context.fetch(FetchDescriptor<Budget>()).first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        context.delete(b)
        try context.save()
    }
}
