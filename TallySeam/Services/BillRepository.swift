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
        // The day of the month: the one chosen, else the one it already has while its date is unchanged, else the date's own.
        var day = draft.dueDay
        if let id = draft.editingId {
            guard let existing = try fetch(id: id) else { throw RepositoryError.notFound }
            bill = existing
            if day == nil, existing.recurrenceRule == draft.rule, calendar.isDate(existing.nextDueDate, inSameDayAs: draft.nextDueDate) {
                day = BillSchedule.dueDay(stored: existing.customIntervalDays, rule: draft.rule, dueDate: draft.nextDueDate, calendar: calendar)
            }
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
        bill.customIntervalDays = draft.rule == .custom ? draft.customIntervalDays
            : BillSchedule.storedInterval(BillSchedule.chosenDay(day, dueDate: draft.nextDueDate, calendar: calendar), rule: draft.rule, dueDate: draft.nextDueDate,
                                          calendar: calendar)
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
    /// together. `allowing` holds the questions the person already answered: a period that already has a payment, a
    /// payment that is already recorded and an amount below the expected one each throw an `ObligationDuplicate` first.
    @discardableResult
    func markPaid(billId: UUID, payment: BillPayment, allowing: Set<ObligationDuplicate.Check> = [], now: Date = .now) throws -> TransactionRecord {
        guard let bill = try fetch(id: billId) else { throw RepositoryError.notFound }
        if !allowing.contains(.amount) { try askAboutSmallerPayment(payment, of: bill) }
        if let loan = try loanPaidBy(bill) {
            let liabilities = LiabilityRepository(context: context, calendar: calendar)
            switch payment {
            case let .newTransaction(amount, date, paymentMethodId):
                guard amount > 0 else { throw TransactionDraft.ValidationError.zeroAmount }
                return try liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: amount, date: date,
                                                                      paymentMethodId: paymentMethodId ?? loan.paymentMethodId,
                                                                      allowsSameDayDuplicate: allowing.contains(.period)), now: now).transaction
            case let .existingTransaction(id):
                let t = try payableTransaction(id, bill: bill)
                try liabilities.associate(transactionId: id, loanId: loan.id, allocation: nil, advancesSchedule: true, now: now)
                return t.record
            }
        }
        return try saving {
            guard try hasNextStep(bill) else { throw RepositoryError.invalidBillSchedule }
            return try applyPayment(payment, to: bill, allowing: allowing, now: now)
        }
    }

    private func applyPayment(_ payment: BillPayment, to bill: RecurringBill, allowing: Set<ObligationDuplicate.Check>, now: Date) throws -> TransactionRecord {
        let record: TransactionRecord
        switch payment {
        case let .newTransaction(amount, date, paymentMethodId):
            guard amount > 0 else { throw TransactionDraft.ValidationError.zeroAmount }
            if !allowing.contains(.period) { try refuseSecondPayment(of: bill, on: date) }
            let r = TransactionRecord(transactionDate: date, createdAt: now, updatedAt: now, amountMinorUnits: amount,
                                      currencyCode: bill.currencyCode, title: bill.title, transactionType: .expense,
                                      categoryId: try expenseCategory(bill.categoryId), paymentMethodId: paymentMethodId,
                                      recurringBillId: bill.id)
            if !allowing.contains(.payment) { try refuseSamePayment(as: r, billTitle: bill.title) }
            context.insert(MoneyTransaction(record: r))
            record = r
        case let .existingTransaction(id):
            let t = try payableTransaction(id, bill: bill)
            if !allowing.contains(.period) { try refuseSecondPayment(of: bill, on: t.transactionDate) }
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
        guard try !isLinkedToBill(t) else { throw RepositoryError.transactionAlreadyLinkedToBill }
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

    /// True when the transaction is a payment of a bill that still exists. A payment of a deleted bill is an ordinary
    /// expense: it can be converted, or linked to another bill.
    func isLinkedToBill(_ t: MoneyTransaction) throws -> Bool {
        guard let id = t.recurringBillId else { return false }
        return try context.fetchCount(FetchDescriptor<RecurringBill>(predicate: #Predicate { $0.id == id })) > 0
    }

    /// Asks before a payment below the expected amount finishes the period, because what is left isn't tracked.
    func askAboutSmallerPayment(_ paid: Int64, of bill: RecurringBill) throws {
        guard let expected = bill.expectedAmountMinorUnits, paid > 0, paid < expected else { return }
        let next = BillSchedule.nextDueDate(after: bill.nextDueDate, rule: bill.recurrenceRule, customIntervalDays: bill.customIntervalDays, calendar: calendar)
        throw ObligationDuplicate.lessThanExpected(title: bill.title, paid: paid, expected: expected, currencyCode: bill.currencyCode, nextDueDate: next)
    }

    private func askAboutSmallerPayment(_ payment: BillPayment, of bill: RecurringBill) throws {
        switch payment {
        case .newTransaction(let amount, _, _): try askAboutSmallerPayment(amount, of: bill)
        case .existingTransaction(let id):
            let t = try payableTransaction(id, bill: bill)
            try askAboutSmallerPayment(CurrencyMath.clampedAmount(t.amountMinorUnits), of: bill)
        }
    }

    /// Throws when the same amount at the same place is already recorded within a day, however it got there: typed, read
    /// from a receipt or imported from a statement.
    func refuseSamePayment(as record: TransactionRecord, billTitle: String) throws {
        let day = calendar.startOfDay(for: record.transactionDate)
        guard let from = calendar.date(byAdding: .day, value: -1, to: day), let to = calendar.date(byAdding: .day, value: 2, to: day) else { return }
        let amount = record.amountMinorUnits, currency = record.currencyCode
        let near = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.amountMinorUnits == amount && $0.currencyCode == currency && $0.transactionDate >= from && $0.transactionDate < to
        }))
        let names = [record.merchant, record.title, billTitle].map { MerchantName.normalize($0) }.filter { !$0.isEmpty }
        for t in near where t.id != record.id && t.transactionType == .expense && !t.isRefund && t.recurringBillId == nil {
            let others = [t.merchant, t.title].map { MerchantName.normalize($0) }.filter { !$0.isEmpty }
            let matches = others.contains { o in
                names.contains { MerchantName.containsPhrase(o, $0) || MerchantName.containsPhrase($0, o) }
            }
            if matches { throw ObligationDuplicate.paymentAlreadyRecorded(id: t.id, title: t.record.title, on: t.transactionDate) }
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
        let interval = BillSchedule.storedInterval(bill.customIntervalDays, rule: bill.recurrenceRule, dueDate: bill.nextDueDate, calendar: calendar)
        guard let next = BillSchedule.nextDueDate(after: bill.nextDueDate, rule: bill.recurrenceRule, customIntervalDays: interval, calendar: calendar) else {
            throw RepositoryError.invalidBillSchedule
        }
        bill.customIntervalDays = interval
        bill.nextDueDate = next
    }

    /// Moves a bill on one period without a payment. A loan's reminder and its loan are one obligation, so both move.
    func moveOn(_ bill: RecurringBill) throws {
        guard let loan = try loanPaidBy(bill), try LiabilityRepository(context: context, calendar: calendar).moveScheduleOn(loanId: loan.id) else {
            return try advance(bill)
        }
    }

    /// The date a bill goes back to when this payment is deleted or taken off it, or nil when its date stays. nil too for
    /// a one-time bill, which keeps its date, and for a loan's reminder, whose dates belong to the loan.
    func dueDateAfterRemoving(paymentId: UUID, from bill: RecurringBill, paidOn: Date) throws -> Date? {
        let key: UUID? = bill.id
        guard bill.recurrenceRule != .once, try context.fetchCount(FetchDescriptor<LoanAccount>(predicate: #Predicate { $0.billId == key })) == 0 else { return nil }
        let others = try paymentRows(billId: bill.id).filter { $0.id != paymentId }.map(\.transactionDate)
        return BillSchedule.removalReopensPeriod(paidOn: paidOn, otherPayments: others, nextDueDate: bill.nextDueDate, rule: bill.recurrenceRule,
                                                 customIntervalDays: bill.customIntervalDays, calendar: calendar)
    }

    /// The period a removed payment covered is owed again, so paying it later never skips one. Called inside the save
    /// that deletes the payment, takes it off the bill or makes it something other than an expense.
    func paymentRemoved(id paymentId: UUID, billId: UUID, paidOn: Date) throws {
        guard let bill = try fetch(id: billId) else { return }
        if bill.recurrenceRule == .once {
            if try paymentRows(billId: billId).allSatisfy({ $0.id == paymentId }) { bill.isActive = true }
        } else if let due = try dueDateAfterRemoving(paymentId: paymentId, from: bill, paidOn: paidOn) {
            bill.nextDueDate = due
        }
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
            try moveOn(bill)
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
        let budget = try stage(draft, now: now)
        try context.saveOrRollBack()
        return budget.record
    }

    /// The same checks and change, for a caller that saves it together with other changes.
    @discardableResult
    func stage(_ draft: BudgetDraft, now: Date = .now) throws -> Budget {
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
        return budget
    }

    func delete(id: UUID) throws {
        guard let b = try context.fetch(FetchDescriptor<Budget>()).first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        context.delete(b)
        try context.saveOrRollBack()
    }
}
