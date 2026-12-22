import Foundation
import SwiftData

/// What a new loan payment needs. The amount and date become the one transaction that records the money leaving.
struct LoanPaymentDraft: Sendable {
    var loanId: UUID
    var amountMinorUnits: Int64
    var date: Date
    var paymentMethodId: UUID?
    var kind: LoanPaymentKind = .regular
    /// nil records the payment without a breakdown: the cash is counted, the principal is not touched.
    var allocation: LoanAllocation?
    /// When true and the payment is a regular one, the loan's next payment date (and its bill, if any) moves on a period.
    var advancesSchedule = true
    /// The description the person typed in Quick Add. nil or blank keeps "<loan> payment".
    var title: String?
    /// The person's note for the transaction.
    var notes: String?
    /// Set only after the person confirmed that a second payment of the same amount on the same day is intended.
    /// Without it such a payment is refused as a likely duplicate (a repeated tap, or the same bill paid twice).
    var allowsSameDayDuplicate = false
}

/// A payment that was just recorded, with what is needed to undo it exactly.
struct RecordedLoanPayment: Sendable {
    var transaction: TransactionRecord
    var payment: LoanPaymentRecord
    var previousNextPaymentDate: Date?
    var previousBillDueDate: Date?
    var advancedSchedule: Bool
}

/// Transaction purposes, loans, loan payments and personal debts (schema 12.0.0).
///
/// Every operation that touches more than one row is one save: if any part fails, the context is rolled back and
/// nothing is kept, so a payment can never exist without its transaction or the other way round.
@MainActor
final class LiabilityRepository {
    private let context: ModelContext
    private let calendar: Calendar
    /// Depth of nested `transaction` calls; only the outermost one saves or rolls back.
    private var batchDepth = 0

    init(context: ModelContext, calendar: Calendar = .current) {
        self.context = context
        self.calendar = calendar
    }

    // MARK: Reading

    /// Everything calculations need, loaded once. Payments carry the date and amount of their transaction; a payment
    /// whose transaction is missing is left out, so it can never count.
    func ledger() throws -> LiabilityLedger {
        var l = LiabilityLedger()
        l.loans = try context.fetch(FetchDescriptor<LoanAccount>(sortBy: [SortDescriptor(\.createdAt)])).map(\.record)
        l.events = try context.fetch(FetchDescriptor<LoanBalanceEvent>()).compactMap(\.record)
        l.rateChanges = try context.fetch(FetchDescriptor<LoanRateChange>()).map(\.record)
        l.debts = try context.fetch(FetchDescriptor<PersonalDebt>(sortBy: [SortDescriptor(\.createdAt)])).compactMap(\.record)
        l.debtEntries = try context.fetch(FetchDescriptor<PersonalDebtEntry>()).compactMap(\.record)
        l.classifications = try context.fetch(FetchDescriptor<TransactionClassification>()).map(\.record)
        let payments = try context.fetch(FetchDescriptor<LoanPayment>())
        if !payments.isEmpty {
            let wanted = Set(payments.map(\.transactionId))
            var byId: [UUID: MoneyTransaction] = [:]
            for t in try context.fetch(FetchDescriptor<MoneyTransaction>()) where wanted.contains(t.id) { byId[t.id] = t }
            l.payments = payments.compactMap { p in
                guard let t = byId[p.transactionId] else { return nil }
                return LoanPaymentFact(payment: p.record, date: t.transactionDate, amountMinorUnits: CurrencyMath.clampedAmount(t.amountMinorUnits))
            }
        }
        return l
    }

    /// The same ledger built from rows a view already queried, so screens update as rows change.
    static func ledger(loans: [LoanAccount], events: [LoanBalanceEvent], rateChanges: [LoanRateChange], payments: [LoanPayment],
                       debts: [PersonalDebt], debtEntries: [PersonalDebtEntry], classifications: [TransactionClassification],
                       transactions: [MoneyTransaction]) -> LiabilityLedger {
        var l = LiabilityLedger()
        l.loans = loans.map(\.record).sorted { $0.createdAt < $1.createdAt }
        l.events = events.compactMap(\.record)
        l.rateChanges = rateChanges.map(\.record)
        l.debts = debts.compactMap(\.record).sorted { $0.createdAt < $1.createdAt }
        l.debtEntries = debtEntries.compactMap(\.record)
        l.classifications = classifications.map(\.record)
        if !payments.isEmpty {
            let wanted = Set(payments.map(\.transactionId))
            var byId: [UUID: MoneyTransaction] = [:]
            for t in transactions where wanted.contains(t.id) { byId[t.id] = t }
            l.payments = payments.compactMap { p in
                guard let t = byId[p.transactionId] else { return nil }
                return LoanPaymentFact(payment: p.record, date: t.transactionDate, amountMinorUnits: CurrencyMath.clampedAmount(t.amountMinorUnits))
            }
        }
        return l
    }

    /// Only what spending and income totals need, for code that works from a context instead of a screen's queries.
    static func reportingLedger(context: ModelContext) throws -> LiabilityLedger {
        LiabilityLedger.forReporting(classifications: try context.fetch(FetchDescriptor<TransactionClassification>()).map(\.record),
                                     payments: try context.fetch(FetchDescriptor<LoanPayment>()).map(\.record))
    }

    func loan(id: UUID) throws -> LoanRecord? { try loanRow(id)?.record }
    func classification(transactionId: UUID) throws -> TransactionClassificationRecord? { try classificationRow(transactionId)?.record }
    func payment(transactionId: UUID) throws -> LoanPaymentRecord? { try paymentRow(transactionId: transactionId)?.record }

    // MARK: Loans

    /// Adds a loan with the balance the person reports for `asOf`. Only the loan and its first balance row are
    /// written: no transaction, income or deposit is created for a loan that already existed.
    @discardableResult
    func createLoan(_ loan: LoanRecord, balanceMinorUnits: Int64, asOf: Date, now: Date) throws -> LoanRecord {
        var l = normalized(loan)
        l.createdAt = now
        l.updatedAt = now
        try LiabilityRules.validate(l)
        guard (0...CurrencyMath.maximumMinorUnits).contains(balanceMinorUnits) else { throw LiabilityError.invalidAmount }
        return try transaction {
            guard try context.fetchCount(FetchDescriptor<LoanAccount>()) < LoanRecord.maximumLoans else { throw LiabilityError.tooMany }
            guard try loanRow(l.id) == nil else { throw LiabilityError.tooMany }
            try checkCardIsFree(l)
            context.insert(LoanAccount(record: l))
            context.insert(LoanBalanceEvent(record: LoanBalanceEventRecord(loanId: l.id, date: asOf, kind: .reportedBalance,
                                                                           amountMinorUnits: balanceMinorUnits, note: "Starting balance", createdAt: now)))
            return l
        }
    }

    @discardableResult
    func updateLoan(_ loan: LoanRecord, now: Date) throws -> LoanRecord {
        var l = normalized(loan)
        l.updatedAt = now
        try LiabilityRules.validate(l)
        return try transaction {
            guard let row = try loanRow(l.id) else { throw LiabilityError.notFound }
            // The currency can't change once money is linked: the links would no longer be in one currency.
            if row.currencyCode != l.currencyCode {
                let id = l.id
                guard try context.fetchCount(FetchDescriptor<LoanPayment>(predicate: #Predicate { $0.loanId == id })) == 0 else {
                    throw LiabilityError.currencyMismatch
                }
            }
            try checkCardIsFree(l)
            l.createdAt = row.createdAt
            row.apply(l)
            return l
        }
    }

    func setStatus(_ status: LoanStatus, loanId: UUID, now: Date) throws {
        try transaction {
            guard let row = try loanRow(loanId) else { throw LiabilityError.notFound }
            row.statusRaw = status.rawValue
            row.closedAt = status.isOpen ? nil : (row.closedAt ?? now)
            row.updatedAt = now
        }
    }

    /// Deletes a loan with its balance history, rate changes and payment links. The transactions that paid it are
    /// kept and count by their type again, exactly as before they were linked.
    func deleteLoan(id: UUID) throws {
        try transaction {
            guard let row = try loanRow(id) else { throw LiabilityError.notFound }
            for p in try context.fetch(FetchDescriptor<LoanPayment>(predicate: #Predicate { $0.loanId == id })) { context.delete(p) }
            for e in try context.fetch(FetchDescriptor<LoanBalanceEvent>(predicate: #Predicate { $0.loanId == id })) { context.delete(e) }
            for c in try context.fetch(FetchDescriptor<LoanRateChange>(predicate: #Predicate { $0.loanId == id })) { context.delete(c) }
            let key: UUID? = id
            for c in try context.fetch(FetchDescriptor<TransactionClassification>(predicate: #Predicate { $0.loanId == key })) { context.delete(c) }
            context.delete(row)
        }
    }

    @discardableResult
    func addBalanceEvent(_ event: LoanBalanceEventRecord, now: Date) throws -> LoanBalanceEventRecord {
        var e = event
        e.note = e.note.trimmingCharacters(in: .whitespacesAndNewlines)
        e.createdAt = now
        try LiabilityRules.validate(e)
        return try transaction {
            guard let loan = try loanRow(e.loanId) else { throw LiabilityError.notFound }
            guard try context.fetchCount(FetchDescriptor<LoanBalanceEvent>()) < LoanBalanceEventRecord.maximumEvents else { throw LiabilityError.tooMany }
            if let linked = e.linkedTransactionId {
                guard let t = try transactionRow(linked) else { throw LiabilityError.transactionNotFound }
                guard t.currencyCode == loan.currencyCode else { throw LiabilityError.currencyMismatch }
            }
            context.insert(LoanBalanceEvent(record: e))
            loan.updatedAt = now
            return e
        }
    }

    /// Removes a balance row. The only reported balance of a loan can't be removed: a loan always has one.
    func deleteBalanceEvent(id: UUID) throws {
        try transaction {
            guard let row = try context.fetch(FetchDescriptor<LoanBalanceEvent>(predicate: #Predicate { $0.id == id })).first else {
                throw LiabilityError.notFound
            }
            if row.kindRaw == LoanBalanceEventKind.reportedBalance.rawValue {
                let loanId = row.loanId, kind = LoanBalanceEventKind.reportedBalance.rawValue
                let reports = try context.fetchCount(FetchDescriptor<LoanBalanceEvent>(predicate: #Predicate { $0.loanId == loanId && $0.kindRaw == kind }))
                guard reports > 1 else { throw LiabilityError.invalidAmount }
            }
            context.delete(row)
        }
    }

    @discardableResult
    func addRateChange(_ change: LoanRateChangeRecord, now: Date) throws -> LoanRateChangeRecord {
        var c = change
        c.note = c.note.trimmingCharacters(in: .whitespacesAndNewlines)
        c.createdAt = now
        try LiabilityRules.validate(c)
        return try transaction {
            guard let loan = try loanRow(c.loanId) else { throw LiabilityError.notFound }
            guard try context.fetchCount(FetchDescriptor<LoanRateChange>()) < LoanRateChangeRecord.maximumChanges else { throw LiabilityError.tooMany }
            context.insert(LoanRateChange(record: c))
            loan.updatedAt = now
            return c
        }
    }

    func deleteRateChange(id: UUID) throws {
        try transaction {
            guard let row = try context.fetch(FetchDescriptor<LoanRateChange>(predicate: #Predicate { $0.id == id })).first else {
                throw LiabilityError.notFound
            }
            context.delete(row)
        }
    }

    // MARK: Loan payments

    /// Records a loan payment as one event: one transaction for the money that left, one payment row that links it to
    /// the loan, and one purpose row, in a single save. With a breakdown, the parts must add up to the amount exactly.
    @discardableResult
    func recordPayment(_ draft: LoanPaymentDraft, now: Date) throws -> RecordedLoanPayment {
        guard LiabilityRules.validAmount(draft.amountMinorUnits) else { throw LiabilityError.invalidAmount }
        if let a = draft.allocation { guard a.isValid(forPayment: draft.amountMinorUnits) else { throw LiabilityError.allocationDoesNotAddUp } }
        return try transaction {
            guard let loan = try loanRow(draft.loanId) else { throw LiabilityError.notFound }
            let record = loan.record
            guard record.status.isOpen else { throw LiabilityError.loanClosed }
            guard try context.fetchCount(FetchDescriptor<LoanPayment>()) < LoanPaymentRecord.maximumPayments else { throw LiabilityError.tooMany }
            let typedTitle = draft.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let typedNotes = draft.notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var t = TransactionRecord(transactionDate: draft.date, createdAt: now, updatedAt: now, amountMinorUnits: draft.amountMinorUnits,
                                      currencyCode: record.currencyCode, merchant: record.lender.isEmpty ? nil : record.lender,
                                      title: typedTitle.isEmpty ? "\(record.name) payment" : typedTitle,
                                      notes: typedNotes.isEmpty ? nil : typedNotes, transactionType: .expense,
                                      paymentMethodId: draft.paymentMethodId ?? record.paymentMethodId)
            if !draft.allowsSameDayDuplicate, try hasSameDayPayment(loanId: record.id, amountMinorUnits: draft.amountMinorUnits, on: draft.date) {
                throw LiabilityError.possibleDuplicatePayment
            }
            let step = draft.kind == .regular && draft.advancesSchedule
                ? try advanceSchedule(loan, paymentDate: draft.date) : ScheduleStep(previousNext: loan.nextPaymentDate)
            if let billId = step.billId { t.recurringBillId = billId }
            let previousNext = step.previousNext
            let previousBillDue = step.previousBillDue
            let advanced = step.advanced
            let payment = LoanPaymentRecord(loanId: record.id, transactionId: t.id, kind: draft.kind, allocation: draft.allocation, createdAt: now)
            context.insert(MoneyTransaction(record: t))
            context.insert(LoanPayment(record: payment))
            context.insert(TransactionClassification(record: TransactionClassificationRecord(
                transactionId: t.id, purpose: .loanPayment, counterparty: record.lender.isEmpty ? nil : record.lender, loanId: record.id,
                confirmedAt: now)))
            loan.updatedAt = now
            return RecordedLoanPayment(transaction: t, payment: payment, previousNextPaymentDate: previousNext,
                                       previousBillDueDate: previousBillDue, advancedSchedule: advanced)
        }
    }

    /// What one regular payment did to the loan's schedule, so undo can put it back exactly.
    private struct ScheduleStep {
        var previousNext: Date?
        var previousBillDue: Date?
        /// The loan's bill, when the payment belongs to it (the payment is then listed as that bill's payment).
        var billId: UUID?
        var advanced = false
    }

    /// Moves a loan, and its bill, on one period for a regular payment made on `paymentDate`. The one place a payment
    /// advances a schedule, whether it was recorded from the loan, from its bill or from Quick Add.
    /// A payment dated before the period that is due now (an older payment entered late) is history: it is counted,
    /// but it never moves the schedule, so the next due date is never pushed past a payment that is still owed.
    private func advanceSchedule(_ loan: LoanAccount, paymentDate: Date) throws -> ScheduleStep {
        let record = loan.record
        var step = ScheduleStep(previousNext: loan.nextPaymentDate)
        let bill = try loan.billId.flatMap { try billRow($0) }.flatMap { $0.currencyCode == record.currencyCode ? $0 : nil }
        step.billId = bill?.id
        if let next = loan.nextPaymentDate {
            let periodStart = record.frequency.date(periods: -1, after: next, calendar: calendar)
            guard calendar.startOfDay(for: paymentDate) >= calendar.startOfDay(for: periodStart) else { return step }
            loan.nextPaymentDate = record.frequency.next(after: next, calendar: calendar)
            step.advanced = true
        }
        // The loan's bill is the same obligation: it moves on once, so it never asks for a payment just recorded.
        // A bill that was due on the loan's payment day follows the loan's own date, so a quarterly loan (whose
        // reminder repeats every 91 days) and a loan paid on the 31st stay in step with their reminder.
        if let bill, let nextDue = Self.nextBillDue(bill: bill, loanWasDue: step.advanced ? step.previousNext : nil,
                                                    loanNext: loan.nextPaymentDate, calendar: calendar) {
            step.previousBillDue = bill.nextDueDate
            // A loan due on the 29th to 31st keeps its day after a short month, because its reminder remembers it.
            var due = nextDue
            if bill.customIntervalDays != nil, bill.recurrenceRule == .monthly || bill.recurrenceRule == .yearly,
               bill.recurrenceRule == record.frequency.recurrenceRule,
               let was = step.previousNext, step.advanced, calendar.isDate(was, inSameDayAs: bill.nextDueDate),
               let kept = BillSchedule.nextDueDate(after: bill.nextDueDate, rule: bill.recurrenceRule, customIntervalDays: bill.customIntervalDays, calendar: calendar) {
                due = kept
                loan.nextPaymentDate = kept
            }
            bill.nextDueDate = due
            step.advanced = true
        }
        return step
    }

    /// Moves an open loan and its reminder on one period without a payment (a skipped or paused one), inside the
    /// caller's save. False when the loan has no schedule or reminder to move.
    func moveScheduleOn(loanId: UUID) throws -> Bool {
        guard let loan = try loanRow(loanId), let due = loan.nextPaymentDate else { return false }
        return try advanceSchedule(loan, paymentDate: due).previousBillDue != nil
    }

    /// True when the loan already has a payment of exactly this amount on the same day.
    private func hasSameDayPayment(loanId: UUID, amountMinorUnits: Int64, on date: Date) throws -> Bool {
        let key = loanId
        for p in try context.fetch(FetchDescriptor<LoanPayment>(predicate: #Predicate { $0.loanId == key })) {
            if let t = try transactionRow(p.transactionId), t.amountMinorUnits == amountMinorUnits,
               calendar.isDate(t.transactionDate, inSameDayAs: date) { return true }
        }
        return false
    }

    /// The loan's bill's next due date after a regular payment: the loan's own next date when the bill was due on the
    /// day the loan was, otherwise one bill period on.
    private static func nextBillDue(bill: RecurringBill, loanWasDue: Date?, loanNext: Date?, calendar: Calendar) -> Date? {
        if let was = loanWasDue, let loanNext, calendar.isDate(was, inSameDayAs: bill.nextDueDate) { return loanNext }
        return BillSchedule.nextDueDate(after: bill.nextDueDate, rule: bill.recurrenceRule, customIntervalDays: bill.customIntervalDays,
                                        calendar: calendar)
    }

    /// Undoes `recordPayment` exactly: the transaction, the payment and the purpose are removed and the schedule is
    /// put back. Links made to the transaction since are released the same way a delete releases them.
    func undo(_ recorded: RecordedLoanPayment) throws {
        try transaction {
            let transactionId = recorded.transaction.id
            guard let t = try transactionRow(transactionId) else { throw LiabilityError.transactionNotFound }
            if let p = try paymentRow(transactionId: transactionId) {
                if recorded.advancedSchedule, let loan = try loanRow(p.loanId) {
                    loan.nextPaymentDate = recorded.previousNextPaymentDate
                    if let due = recorded.previousBillDueDate, let billId = loan.billId, let bill = try billRow(billId) { bill.nextDueDate = due }
                }
            }
            // The same clean-up as deleting the transaction anywhere else, so nothing that was linked to it in the
            // meantime (a split, a subscription, a reimbursement, a balance check-in) is left pointing at it.
            try SplitRepository(context: context).transactionDeleted(transactionId)
            try SubscriptionRepository(context: context).targetDeleted(transactionId)
            try transactionDeleted(transactionId)
            context.delete(t)
        }
    }

    /// Links a transaction that is already recorded to a loan. The transaction itself is not changed: it keeps its id,
    /// amount, date, receipt, bill and statement match, and no second transaction is created. Only the person calls
    /// this, one transaction at a time.
    @discardableResult
    func associate(transactionId: UUID, loanId: UUID, allocation: LoanAllocation?, kind: LoanPaymentKind = .regular,
                   advancesSchedule: Bool = false, now: Date) throws -> LoanPaymentRecord {
        try transaction {
            guard let t = try transactionRow(transactionId) else { throw LiabilityError.transactionNotFound }
            guard let loan = try loanRow(loanId) else { throw LiabilityError.notFound }
            let r = t.record
            guard r.transactionType == .expense || r.transactionType == .transfer, !r.isRefund else { throw LiabilityError.notAnOutflow }
            guard r.currencyCode == loan.currencyCode else { throw LiabilityError.currencyMismatch }
            guard try paymentRow(transactionId: transactionId) == nil, try !isLinkedToPersonalDebt(transactionId) else {
                throw LiabilityError.transactionAlreadyLinked
            }
            guard try SplitRepository(context: context).shares(for: transactionId).isEmpty else { throw LiabilityError.transactionIsSplit }
            if let a = allocation { guard a.isValid(forPayment: r.amountMinorUnits) else { throw LiabilityError.allocationDoesNotAddUp } }
            guard try context.fetchCount(FetchDescriptor<LoanPayment>()) < LoanPaymentRecord.maximumPayments else { throw LiabilityError.tooMany }
            let payment = LoanPaymentRecord(loanId: loanId, transactionId: transactionId, kind: kind, allocation: allocation, createdAt: now)
            context.insert(LoanPayment(record: payment))
            // Marking the loan's bill paid with a transaction already recorded moves the schedule the same way a new
            // payment does; linking an old transaction from its own screen never does.
            if advancesSchedule, kind == .regular, loan.record.status.isOpen {
                let step = try advanceSchedule(loan, paymentDate: r.transactionDate)
                if let billId = step.billId { t.recurringBillId = billId }
            }
            let purpose = TransactionClassificationRecord(transactionId: transactionId, purpose: .loanPayment,
                                                          counterparty: loan.lender.isEmpty ? nil : loan.lender, loanId: loanId, confirmedAt: now)
            if let existing = try classificationRow(transactionId) {
                var updated = purpose
                updated.id = existing.id
                updated.channel = existing.channelRaw.flatMap(PaymentChannel.init(rawValue:))
                existing.apply(updated)
            } else {
                context.insert(TransactionClassification(record: purpose))
            }
            loan.updatedAt = now
            return payment
        }
    }

    /// Sets or clears a payment's breakdown. The parts must add up to the transaction's amount exactly.
    func setAllocation(_ allocation: LoanAllocation?, paymentId: UUID, now: Date) throws {
        try transaction {
            guard let p = try context.fetch(FetchDescriptor<LoanPayment>(predicate: #Predicate { $0.id == paymentId })).first else {
                throw LiabilityError.paymentNotFound
            }
            guard let t = try transactionRow(p.transactionId) else { throw LiabilityError.transactionNotFound }
            if let a = allocation { guard a.isValid(forPayment: t.amountMinorUnits) else { throw LiabilityError.allocationDoesNotAddUp } }
            p.setAllocation(allocation, now: now)
        }
    }

    func setPaymentKind(_ kind: LoanPaymentKind, paymentId: UUID, now: Date) throws {
        try transaction {
            guard let p = try context.fetch(FetchDescriptor<LoanPayment>(predicate: #Predicate { $0.id == paymentId })).first else {
                throw LiabilityError.paymentNotFound
            }
            p.kindRaw = kind.rawValue
            p.updatedAt = now
        }
    }

    /// Removes the link between a transaction and its loan. The transaction stays and counts by its type again.
    func unlinkPayment(transactionId: UUID) throws {
        try transaction {
            guard let p = try paymentRow(transactionId: transactionId) else { throw LiabilityError.paymentNotFound }
            context.delete(p)
            if let c = try classificationRow(transactionId), c.purposeRaw == TransactionPurpose.loanPayment.rawValue { context.delete(c) }
        }
    }

    /// True when an expense is a loan payment, belongs to a debt between people, or was partly paid back by a linked
    /// reimbursement. Such an expense can't be split as well: `associate` and `classify` refuse the other order.
    func countsAnotherWay(transactionId: UUID) throws -> Bool {
        if try paymentRow(transactionId: transactionId) != nil { return true }
        if try isLinkedToPersonalDebt(transactionId) { return true }
        let key: UUID? = transactionId
        return try context.fetchCount(FetchDescriptor<TransactionClassification>(predicate: #Predicate { $0.linkedTransactionId == key })) > 0
    }

    // MARK: Purposes

    /// Saves the person's purpose for a transaction (one per transaction; saving again replaces it). Loan payments go
    /// through `associate`, and money lent or borrowed through the personal debt functions, so their rows always agree.
    @discardableResult
    func classify(_ classification: TransactionClassificationRecord, now: Date) throws -> TransactionClassificationRecord {
        var c = classification
        c.counterparty = c.counterparty?.trimmingCharacters(in: .whitespacesAndNewlines)
        if c.counterparty?.isEmpty == true { c.counterparty = nil }
        guard (c.counterparty?.count ?? 0) <= TransactionClassificationRecord.maximumNameLength else { throw ClassificationError.nameTooLong }
        guard !c.purpose.needsLoan || c.purpose == .loanDisbursement else { throw ClassificationError.alreadyLoanPayment }
        return try transaction {
            guard let t = try transactionRow(c.transactionId) else { throw ClassificationError.transactionNotFound }
            let r = t.record
            guard c.purpose.directions.contains(CashDirection(r)) else { throw ClassificationError.wrongDirection }
            guard try paymentRow(transactionId: r.id) == nil else { throw ClassificationError.alreadyLoanPayment }
            if c.purpose == .loanDisbursement {
                guard let loanId = c.loanId else { throw ClassificationError.loanRequired }
                guard let loan = try loanRow(loanId) else { throw ClassificationError.loanNotFound }
                guard loan.currencyCode == r.currencyCode else { throw ClassificationError.currencyMismatch }
            } else {
                c.loanId = nil
            }
            if c.purpose.needsPersonalDebt {
                guard let debtId = c.personalDebtId else { throw ClassificationError.personalDebtRequired }
                guard let debt = try debtRow(debtId) else { throw ClassificationError.personalDebtNotFound }
                guard debt.currencyCode == r.currencyCode else { throw ClassificationError.currencyMismatch }
            } else {
                c.personalDebtId = nil
                // Changing the purpose away from a personal debt removes that debt's link to this transaction too.
                try detachFromPersonalDebts(r.id)
            }
            if c.purpose.canLinkExpense, let expenseId = c.linkedTransactionId {
                guard expenseId != r.id else { throw ClassificationError.linkedToItself }
                guard let expense = try transactionRow(expenseId)?.record else { throw ClassificationError.linkedExpenseNotFound }
                guard expense.transactionType == .expense, !expense.isRefund else { throw ClassificationError.linkedExpenseNotAnExpense }
                guard expense.currencyCode == r.currencyCode else { throw ClassificationError.linkedExpenseOtherCurrency }
                guard try SplitRepository(context: context).shares(for: expenseId).isEmpty else { throw ClassificationError.linkedExpenseIsSplit }
                // Everything already linked to that expense, plus this, can't be more than the expense.
                let expenseKey: UUID? = expenseId
                let others = try context.fetch(FetchDescriptor<TransactionClassification>(predicate: #Predicate { $0.linkedTransactionId == expenseKey }))
                    .filter { $0.transactionId != r.id }
                var already: Int64 = 0
                for o in others {
                    let amount = try transactionRow(o.transactionId)?.amountMinorUnits ?? 0
                    already = already.addingClamped(CurrencyMath.clampedAmount(amount))
                }
                guard already.addingClamped(r.amountMinorUnits) <= expense.amountMinorUnits else { throw ClassificationError.reimbursementTooLarge }
            } else {
                c.linkedTransactionId = nil
            }
            if c.purpose == .reimbursableExpense, let expected = c.expectedBackMinorUnits {
                guard expected > 0, expected <= r.amountMinorUnits else { throw ClassificationError.invalidExpectedAmount }
            } else {
                c.expectedBackMinorUnits = nil
            }
            c.updatedAt = now
            if let existing = try classificationRow(r.id) {
                c.id = existing.id
                c.confirmedAt = existing.confirmedAt
                existing.apply(c)
            } else {
                guard try context.fetchCount(FetchDescriptor<TransactionClassification>()) < TransactionClassificationRecord.maximumClassifications else {
                    throw ClassificationError.tooMany
                }
                c.confirmedAt = now
                context.insert(TransactionClassification(record: c))
            }
            return c
        }
    }

    /// Removes a transaction's purpose and whatever the purpose linked (a loan payment, a personal debt entry). The
    /// transaction is kept and counts by its type again.
    func removeClassification(transactionId: UUID) throws {
        try transaction {
            if let p = try paymentRow(transactionId: transactionId) { context.delete(p) }
            try detachFromPersonalDebts(transactionId)
            if let c = try classificationRow(transactionId) { context.delete(c) }
        }
    }

    // MARK: Personal lending and borrowing

    /// Adds money lent or borrowed. With `transactionId`, the transaction that moved the money is linked and marked
    /// as lent or borrowed, so it is not spending or income. Without one, nothing is created besides the record.
    @discardableResult
    func createDebt(_ debt: PersonalDebtRecord, now: Date) throws -> PersonalDebtRecord {
        var d = debt
        d.counterparty = d.counterparty.trimmingCharacters(in: .whitespacesAndNewlines)
        d.notes = d.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        d.createdAt = now
        d.updatedAt = now
        try LiabilityRules.validate(d)
        return try transaction {
            guard try context.fetchCount(FetchDescriptor<PersonalDebt>()) < PersonalDebtRecord.maximumDebts else { throw LiabilityError.tooMany }
            if let transactionId = d.transactionId {
                guard let t = try transactionRow(transactionId) else { throw LiabilityError.transactionNotFound }
                let r = t.record
                let purpose: TransactionPurpose = d.direction == .lent ? .moneyLent : .moneyBorrowed
                guard purpose.directions.contains(CashDirection(r)) else { throw ClassificationError.wrongDirection }
                guard r.currencyCode == d.currencyCode else { throw LiabilityError.currencyMismatch }
                guard try paymentRow(transactionId: transactionId) == nil, try !isLinkedToPersonalDebt(transactionId) else {
                    throw LiabilityError.transactionAlreadyLinked
                }
                // The record and its transaction are the same money: the amount and day come from the transaction.
                d.originalMinorUnits = CurrencyMath.clampedAmount(r.amountMinorUnits)
                d.date = r.transactionDate
                try LiabilityRules.validate(d)
                try upsertClassification(TransactionClassificationRecord(transactionId: transactionId, purpose: purpose,
                                                                         counterparty: d.counterparty, personalDebtId: d.id, confirmedAt: now))
            }
            context.insert(PersonalDebt(record: d))
            return d
        }
    }

    @discardableResult
    func updateDebt(_ debt: PersonalDebtRecord, now: Date) throws -> PersonalDebtRecord {
        var d = debt
        d.counterparty = d.counterparty.trimmingCharacters(in: .whitespacesAndNewlines)
        d.notes = d.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        d.updatedAt = now
        try LiabilityRules.validate(d)
        return try transaction {
            guard let row = try debtRow(d.id) else { throw LiabilityError.notFound }
            // A linked transaction decides the amount, day and currency; they change by editing the transaction.
            if row.transactionId != nil {
                d.originalMinorUnits = row.originalMinorUnits
                d.date = row.date
                d.currencyCode = row.currencyCode
            }
            d.transactionId = row.transactionId
            d.createdAt = row.createdAt
            try LiabilityRules.validate(d)
            let lowered = d.originalMinorUnits < row.originalMinorUnits
            if d.currencyCode != row.currencyCode {
                let debtId = d.id
                for e in try context.fetch(FetchDescriptor<PersonalDebtEntry>(predicate: #Predicate { $0.debtId == debtId })) {
                    if let id = e.transactionId, let t = try transactionRow(id), t.currencyCode != d.currencyCode { throw LiabilityError.debtCurrencyInUse }
                }
            }
            row.apply(d)
            if lowered, try isOverpaid(debtId: d.id) { throw LiabilityError.editWouldOverpayDebt }
            return d
        }
    }

    func setDebtClosed(_ closed: Bool, debtId: UUID, now: Date) throws {
        try transaction {
            guard let row = try debtRow(debtId) else { throw LiabilityError.notFound }
            row.closedAt = closed ? now : nil
            row.updatedAt = now
        }
    }

    /// Deletes a personal debt with its entries and the purposes that pointed at it. Transactions are kept.
    func deleteDebt(id: UUID) throws {
        try transaction {
            guard let row = try debtRow(id) else { throw LiabilityError.notFound }
            for e in try context.fetch(FetchDescriptor<PersonalDebtEntry>(predicate: #Predicate { $0.debtId == id })) { context.delete(e) }
            let key: UUID? = id
            for c in try context.fetch(FetchDescriptor<TransactionClassification>(predicate: #Predicate { $0.personalDebtId == key })) { context.delete(c) }
            context.delete(row)
        }
    }

    /// Adds a repayment, interest, an increase or a forgiven amount. A repayment or forgiven amount can't be more than
    /// is still owed. With `transactionId`, that transaction is linked (once) and given the matching purpose, so a
    /// repayment received is never income and a repayment made is never spending.
    @discardableResult
    func addDebtEntry(_ entry: PersonalDebtEntryRecord, now: Date) throws -> PersonalDebtEntryRecord {
        var e = entry
        e.note = e.note.trimmingCharacters(in: .whitespacesAndNewlines)
        e.createdAt = now
        return try transaction {
            guard let row = try debtRow(e.debtId), let debt = row.record else { throw LiabilityError.notFound }
            guard try context.fetchCount(FetchDescriptor<PersonalDebtEntry>()) < PersonalDebtEntryRecord.maximumEntries else { throw LiabilityError.tooMany }
            if let transactionId = e.transactionId {
                guard let t = try transactionRow(transactionId) else { throw LiabilityError.transactionNotFound }
                let r = t.record
                guard r.currencyCode == debt.currencyCode else { throw LiabilityError.currencyMismatch }
                guard try paymentRow(transactionId: transactionId) == nil, try !isLinkedToPersonalDebt(transactionId) else {
                    throw LiabilityError.transactionAlreadyLinked
                }
                let purpose = Self.purpose(for: e.kind, direction: debt.direction)
                guard let purpose, purpose.directions.contains(CashDirection(r)) else { throw ClassificationError.wrongDirection }
                e.amountMinorUnits = CurrencyMath.clampedAmount(r.amountMinorUnits)
                e.date = r.transactionDate
                try upsertClassification(TransactionClassificationRecord(transactionId: transactionId, purpose: purpose,
                                                                         counterparty: debt.counterparty, personalDebtId: debt.id, confirmedAt: now))
            }
            try LiabilityRules.validate(e)
            if e.kind == .repayment || e.kind == .forgiven {
                let debtId = debt.id
                let entries = try context.fetch(FetchDescriptor<PersonalDebtEntry>(predicate: #Predicate { $0.debtId == debtId })).compactMap(\.record)
                guard e.amountMinorUnits <= PersonalDebtMath.balance(debt, entries: entries).remainingMinorUnits else {
                    throw LiabilityError.repaymentTooLarge
                }
            }
            context.insert(PersonalDebtEntry(record: e))
            row.updatedAt = now
            return e
        }
    }

    func deleteDebtEntry(id: UUID) throws {
        try transaction {
            guard let row = try context.fetch(FetchDescriptor<PersonalDebtEntry>(predicate: #Predicate { $0.id == id })).first else {
                throw LiabilityError.notFound
            }
            if let transactionId = row.transactionId, let c = try classificationRow(transactionId), c.personalDebtId == row.debtId { context.delete(c) }
            try removeDebtEntry(row)
        }
    }

    /// The purpose a linked transaction gets for an entry. nil when that kind has no cash of its own (forgiven).
    nonisolated static func purpose(for kind: PersonalDebtEntryKind, direction: PersonalDebtDirection) -> TransactionPurpose? {
        switch (kind, direction) {
        case (.repayment, .lent): .loanRepaymentReceived
        case (.repayment, .borrowed): .borrowedMoneyRepaid
        case (.increase, .lent): .moneyLent
        case (.increase, .borrowed): .moneyBorrowed
        case (.interest, .lent): .interestReceived
        case (.interest, .borrowed): .loanInterest
        case (.forgiven, _): nil
        }
    }

    // MARK: Reminders

    /// Turns on payment reminders for a loan by giving it a bill, so reminders, their limit and their Lock Screen
    /// privacy are the ones bills already have. An existing bill can be passed instead, so the loan's payment is
    /// never two obligations. The loan needs a next payment date.
    @discardableResult
    func enableReminder(loanId: UUID, existingBillId: UUID? = nil, now: Date) throws -> UUID {
        try transaction {
            guard let loan = try loanRow(loanId) else { throw LiabilityError.notFound }
            if let existingBillId {
                guard let bill = try billRow(existingBillId) else { throw LiabilityError.notFound }
                guard bill.currencyCode == loan.currencyCode else { throw LiabilityError.currencyMismatch }
                loan.billId = bill.id
                loan.updatedAt = now
                return bill.id
            }
            guard let next = loan.nextPaymentDate else { throw LiabilityError.invalidDates }
            let record = loan.record
            let bill = RecurringBill(title: record.name, expectedAmountMinorUnits: record.paymentMinorUnits, currencyCode: record.currencyCode,
                                     recurrenceRule: record.frequency.recurrenceRule, nextDueDate: next)
            bill.customIntervalDays = record.frequency.customIntervalDays
                ?? BillSchedule.storedInterval(calendar.component(.day, from: next), rule: record.frequency.recurrenceRule, dueDate: next, calendar: calendar)
            bill.paymentMethodId = record.paymentMethodId
            context.insert(bill)
            loan.billId = bill.id
            loan.updatedAt = now
            return bill.id
        }
    }

    /// Turns reminders off: the loan lets go of its bill and the bill is paused, not deleted, so its payment history stays.
    func disableReminder(loanId: UUID, now: Date) throws {
        try transaction {
            guard let loan = try loanRow(loanId) else { throw LiabilityError.notFound }
            if let billId = loan.billId, let bill = try billRow(billId) { bill.isActive = false }
            loan.billId = nil
            loan.updatedAt = now
        }
    }

    // MARK: Called when a transaction changes (inside the caller's save)

    /// Removes everything that hung on a deleted transaction. Called by `TransactionRepository.delete` before its save,
    /// so the transaction and its links go together or not at all.
    func transactionDeleted(_ id: UUID) throws {
        if let p = try paymentRow(transactionId: id) { context.delete(p) }
        if let c = try classificationRow(id) { context.delete(c) }
        let key: UUID? = id
        try detachFromPersonalDebts(id)
        // A reimbursement whose expense is gone stays marked as a reimbursement, clearly unlinked.
        for c in try context.fetch(FetchDescriptor<TransactionClassification>(predicate: #Predicate { $0.linkedTransactionId == key })) {
            c.linkedTransactionId = nil
        }
        for e in try context.fetch(FetchDescriptor<LoanBalanceEvent>(predicate: #Predicate { $0.linkedTransactionId == key })) {
            e.linkedTransactionId = nil
        }
    }

    /// A deleted bill no longer carries any loan's reminders. Called by `BillRepository.delete` before its save.
    func billDeleted(_ id: UUID) throws {
        let key: UUID? = id
        for loan in try context.fetch(FetchDescriptor<LoanAccount>(predicate: #Predicate { $0.billId == key })) { loan.billId = nil }
    }

    /// Keeps links true after a transaction was edited. Called by `TransactionRepository.save` before its save.
    /// - A loan payment whose amount changed loses its breakdown (the parts no longer add up) and waits for a new one.
    /// - A link that no longer fits (the money now moves the other way, or in another currency) is removed.
    /// - A personal debt entry follows its transaction's amount and day.
    func transactionEdited(from old: TransactionRecord, to new: TransactionRecord, now: Date) throws {
        let id = new.id
        if let p = try paymentRow(transactionId: id) {
            let loanCurrency = try loanRow(p.loanId)?.currencyCode
            let stillOutflow = (new.transactionType == .expense || new.transactionType == .transfer) && !new.isRefund
            if !stillOutflow || loanCurrency != new.currencyCode {
                context.delete(p)
                if let c = try classificationRow(id) { context.delete(c) }
            } else if old.amountMinorUnits != new.amountMinorUnits, p.isAllocated {
                p.setAllocation(nil, now: now)
            }
        }
        if let c = try classificationRow(id) {
            let purpose = TransactionPurpose(rawValue: c.purposeRaw) ?? .unclassified
            if !purpose.directions.contains(CashDirection(new)) || old.currencyCode != new.currencyCode {
                try detachFromPersonalDebts(id)
                context.delete(c)
            } else if purpose == .reimbursableExpense, let expected = c.expectedBackMinorUnits, expected > new.amountMinorUnits {
                c.expectedBackMinorUnits = nil
            }
        }
        let key: UUID? = id
        var touchedDebts = Set<UUID>()
        for e in try context.fetch(FetchDescriptor<PersonalDebtEntry>(predicate: #Predicate { $0.transactionId == key })) {
            e.amountMinorUnits = CurrencyMath.clampedAmount(new.amountMinorUnits)
            e.date = new.transactionDate
            if let record = e.record { try LiabilityRules.validate(record) }
            touchedDebts.insert(e.debtId)
        }
        for d in try context.fetch(FetchDescriptor<PersonalDebt>(predicate: #Predicate { $0.transactionId == key })) {
            d.originalMinorUnits = max(1, CurrencyMath.clampedAmount(new.amountMinorUnits))
            d.date = new.transactionDate
            if let record = d.record { try LiabilityRules.validate(record) }
            touchedDebts.insert(d.id)
        }
        // A larger repayment, or a smaller amount lent, may not leave more paid back than was owed.
        for debtId in touchedDebts where try isOverpaid(debtId: debtId) { throw LiabilityError.editWouldOverpayDebt }
        try keepReimbursementLinksTrue(from: old, to: new)
    }

    /// Reimbursements stay true when either side of the link is edited:
    /// - An expense that is no longer an expense (or now in another currency) loses its links, as if it were deleted;
    ///   the reimbursements stay marked as reimbursements, clearly unlinked.
    /// - An expense can't shrink below what was already paid back for it.
    /// - A linked reimbursement can't grow past what is still unpaid on its expense.
    private func keepReimbursementLinksTrue(from old: TransactionRecord, to new: TransactionRecord) throws {
        let key: UUID? = new.id
        let linked = try context.fetch(FetchDescriptor<TransactionClassification>(predicate: #Predicate { $0.linkedTransactionId == key }))
            .filter { $0.transactionId != new.id && !$0.isDeleted }
        if !linked.isEmpty {
            if new.transactionType != .expense || new.isRefund || new.currencyCode != old.currencyCode {
                for c in linked { c.linkedTransactionId = nil }
            } else if new.amountMinorUnits < old.amountMinorUnits {
                var paidBack: Int64 = 0
                for c in linked { paidBack = paidBack.addingClamped(CurrencyMath.clampedAmount(try transactionRow(c.transactionId)?.amountMinorUnits ?? 0)) }
                guard paidBack <= new.amountMinorUnits else { throw ClassificationError.expenseSmallerThanReimbursements }
            }
        }
        if new.amountMinorUnits > old.amountMinorUnits, let c = try classificationRow(new.id), !c.isDeleted, let expenseId = c.linkedTransactionId,
           let expense = try transactionRow(expenseId) {
            let expenseKey: UUID? = expenseId
            var paidBack = CurrencyMath.clampedAmount(new.amountMinorUnits)
            for o in try context.fetch(FetchDescriptor<TransactionClassification>(predicate: #Predicate { $0.linkedTransactionId == expenseKey }))
                where o.transactionId != new.id {
                paidBack = paidBack.addingClamped(CurrencyMath.clampedAmount(try transactionRow(o.transactionId)?.amountMinorUnits ?? 0))
            }
            guard paidBack <= expense.amountMinorUnits else { throw ClassificationError.reimbursementTooLarge }
        }
    }

    /// Removes one entry. An amount added to a debt can't go while what was paid back depends on it: the debt would then
    /// show more repaid than was ever lent or borrowed.
    private func removeDebtEntry(_ row: PersonalDebtEntry) throws {
        let debtId = row.debtId, id = row.id, isIncrease = row.kindRaw == PersonalDebtEntryKind.increase.rawValue
        context.delete(row)
        if isIncrease, try isOverpaid(debtId: debtId, without: id) { throw LiabilityError.removalWouldOverpayDebt }
    }

    /// True when the debt's repayments and forgiven amounts are more than was lent or borrowed in total.
    private func isOverpaid(debtId: UUID, without removedId: UUID? = nil) throws -> Bool {
        guard let debt = try debtRow(debtId)?.record else { return false }
        let key = debtId
        var total = CurrencyMath.clampedAmount(debt.originalMinorUnits), settled: Int64 = 0
        for e in try context.fetch(FetchDescriptor<PersonalDebtEntry>(predicate: #Predicate { $0.debtId == key })).compactMap(\.record) where e.id != removedId {
            switch e.kind {
            case .increase: total = total.addingClamped(CurrencyMath.clampedAmount(e.amountMinorUnits))
            case .repayment, .forgiven: settled = settled.addingClamped(CurrencyMath.clampedAmount(e.amountMinorUnits))
            case .interest: break
            }
        }
        return settled > total
    }

    // MARK: Integrity

    /// Every broken link in the stored rows, as plain sentences. Empty when everything agrees. Asserted by the tests after each flow.
    /// It only reads.
    func integrityIssues() throws -> [String] {
        var issues: [String] = []
        let transactions = Dictionary(try context.fetch(FetchDescriptor<MoneyTransaction>()).map { ($0.id, $0.record) }, uniquingKeysWith: { a, _ in a })
        let loans = Dictionary(try context.fetch(FetchDescriptor<LoanAccount>()).map { ($0.id, $0.record) }, uniquingKeysWith: { a, _ in a })
        let debts = Set(try context.fetch(FetchDescriptor<PersonalDebt>()).map(\.id))
        let payments = try context.fetch(FetchDescriptor<LoanPayment>())
        let classifications = try context.fetch(FetchDescriptor<TransactionClassification>())
        if Set(payments.map(\.transactionId)).count != payments.count { issues.append("A transaction is linked to more than one loan payment.") }
        if Set(classifications.map(\.transactionId)).count != classifications.count { issues.append("A transaction has more than one purpose.") }
        let purposeByTransaction = Dictionary(classifications.map { ($0.transactionId, $0) }, uniquingKeysWith: { a, _ in a })
        for p in payments {
            guard let loan = loans[p.loanId] else { issues.append("A loan payment points at a loan that doesn't exist."); continue }
            guard let t = transactions[p.transactionId] else { issues.append("A loan payment points at a transaction that doesn't exist."); continue }
            if t.currencyCode != loan.currencyCode { issues.append("A loan payment is in a different currency from its loan.") }
            if let a = p.allocation, !a.isValid(forPayment: t.amountMinorUnits) { issues.append("A loan payment's parts don't add up to its amount.") }
            if purposeByTransaction[p.transactionId]?.purposeRaw != TransactionPurpose.loanPayment.rawValue
                || purposeByTransaction[p.transactionId]?.loanId != p.loanId {
                issues.append("A loan payment's transaction isn't marked as a payment for that loan.")
            }
        }
        for c in classifications {
            if transactions[c.transactionId] == nil { issues.append("A purpose points at a transaction that doesn't exist.") }
            if let loanId = c.loanId, loans[loanId] == nil { issues.append("A purpose points at a loan that doesn't exist.") }
            if let debtId = c.personalDebtId, !debts.contains(debtId) { issues.append("A purpose points at a personal debt that doesn't exist.") }
            if c.purposeRaw == TransactionPurpose.loanPayment.rawValue, !payments.contains(where: { $0.transactionId == c.transactionId }) {
                issues.append("A transaction is marked as a loan payment but has no payment row.")
            }
        }
        for e in try context.fetch(FetchDescriptor<LoanBalanceEvent>()) where loans[e.loanId] == nil {
            issues.append("A balance row points at a loan that doesn't exist.")
        }
        for c in try context.fetch(FetchDescriptor<LoanRateChange>()) where loans[c.loanId] == nil {
            issues.append("A rate change points at a loan that doesn't exist.")
        }
        for loan in loans.values {
            let id = loan.id, kind = LoanBalanceEventKind.reportedBalance.rawValue
            if try context.fetchCount(FetchDescriptor<LoanBalanceEvent>(predicate: #Predicate { $0.loanId == id && $0.kindRaw == kind })) == 0 {
                issues.append("A loan has no reported balance.")
            }
        }
        let cards = loans.values.compactMap(\.cardPaymentMethodId)
        if Set(cards).count != cards.count { issues.append("A card's debt is tracked by more than one loan.") }
        let entries = try context.fetch(FetchDescriptor<PersonalDebtEntry>())
        for e in entries where !debts.contains(e.debtId) { issues.append("A repayment points at a personal debt that doesn't exist.") }
        let linkedEntries = entries.compactMap(\.transactionId)
        if Set(linkedEntries).count != linkedEntries.count { issues.append("A transaction is linked to more than one personal debt entry.") }
        return issues
    }

    // MARK: Quick Add (one real-world money movement = one save)

    /// `recordMovement` that also finishes the Financial Inbox draft it came from, in the same save: the draft and its
    /// kept purpose are removed, or nothing is saved when the draft is already gone.
    @discardableResult
    func recordMovement(_ plan: MovementPlan, finishingDraft draftId: UUID?, categoryKinds: [UUID: CategoryKind], now: Date) throws -> MovementReceipt {
        try finishingInboxDraft(draftId, now: now) { try recordMovement(plan, categoryKinds: categoryKinds, now: now) }
    }

    /// Runs `body` and removes the inbox draft it finishes, in one save. nil only runs `body`.
    func finishingInboxDraft<T>(_ draftId: UUID?, now: Date, _ body: () throws -> T) throws -> T {
        try transaction {
            // The draft is checked before anything is recorded.
            var row: InboxDraft?
            if let draftId {
                let key = draftId
                guard let found = try context.fetch(FetchDescriptor<InboxDraft>(predicate: #Predicate { $0.id == key })).first else {
                    throw QuickCaptureInboxError.draftAlreadyGone
                }
                // A captured payment is finished only through its own review, once the person confirmed it went through.
                if InboxDraftSource(rawValue: found.sourceRaw)?.needsPaymentConfirmation == true { throw InboxDraftError.paymentNotConfirmed }
                row = found
            }
            let result = try body()
            if let row, let draftId {
                context.delete(row)
                try InboxDraftPurposes.set(nil, draftId: draftId, context: context, now: now)
            }
            return result
        }
    }

    /// Puts back an inbox draft that a save finished, with what it was kept for. Joins the caller's save.
    func restoreInboxDraft(_ draft: InboxDraftRecord, carrying carried: CarriedPurpose?) throws {
        try transaction {
            let key = draft.id
            if try context.fetch(FetchDescriptor<InboxDraft>(predicate: #Predicate { $0.id == key })).isEmpty {
                context.insert(InboxDraft(record: draft))
            }
            try InboxDraftPurposes.set(carried, draftId: draft.id, context: context, now: draft.updatedAt)
        }
    }

    /// Removes one transaction and every link to it, the way deleting it anywhere else does. Joins the caller's save.
    func removeTransaction(_ id: UUID) throws {
        try transaction {
            guard let t = try transactionRow(id) else { throw LiabilityError.transactionNotFound }
            try SplitRepository(context: context).transactionDeleted(id)
            try SubscriptionRepository(context: context).targetDeleted(id)
            try transactionDeleted(id)
            context.delete(t)
        }
    }

    /// Records what Quick Add built: a new transaction together with what it means (its purpose, a new personal debt
    /// or a debt entry), or a loan payment through `recordPayment`, all in one save. If any part is refused, nothing
    /// is kept. A transaction is never created twice, and nothing besides the one transaction moves money.
    @discardableResult
    func recordMovement(_ plan: MovementPlan, categoryKinds: [UUID: CategoryKind], now: Date) throws -> MovementReceipt {
        switch plan {
        case .loanPayment(let draft):
            let recorded = try recordPayment(draft, now: now)
            return MovementReceipt(transaction: recorded.transaction, loanPayment: recorded)
        case .entry(let draft, let purpose, let fallbackTitle):
            return try transaction {
                let record = try insertNew(draft, categoryKinds: categoryKinds, fallbackTitle: fallbackTitle, now: now)
                if var p = purpose {
                    p.transactionId = record.id
                    try classify(p, now: now)
                }
                return MovementReceipt(transaction: record)
            }
        case .newDebt(let draft, let debt, let fallbackTitle):
            return try transaction {
                let record = try insertNew(draft, categoryKinds: categoryKinds, fallbackTitle: fallbackTitle, now: now)
                var d = debt
                d.transactionId = record.id
                d.originalMinorUnits = record.amountMinorUnits
                d.currencyCode = record.currencyCode
                d.date = record.transactionDate
                let created = try createDebt(d, now: now)
                return MovementReceipt(transaction: record, createdDebtId: created.id)
            }
        case .debtEntry(let draft, let debtId, let kind, let fallbackTitle):
            return try transaction {
                let record = try insertNew(draft, categoryKinds: categoryKinds, fallbackTitle: fallbackTitle, now: now)
                try addDebtEntry(PersonalDebtEntryRecord(debtId: debtId, kind: kind, amountMinorUnits: record.amountMinorUnits,
                                                         date: record.transactionDate, transactionId: record.id, createdAt: now), now: now)
                return MovementReceipt(transaction: record)
            }
        }
    }

    /// Undoes `recordMovement` exactly, in one save: the transaction and everything linked to it, and a personal debt
    /// only when that same save created it.
    func undoMovement(_ receipt: MovementReceipt) throws {
        try undoMovement(receipt, restoringDraft: nil, carrying: nil)
    }

    /// Undoes a movement that finished an inbox draft: the draft comes back with the same id and what it was kept for,
    /// in the same save that removes the transaction, so a failure keeps both as they were.
    func undoMovement(_ receipt: MovementReceipt, restoringDraft draft: InboxDraftRecord?, carrying carried: CarriedPurpose?) throws {
        try transaction {
            try removeMovement(receipt)
            if let draft { try restoreInboxDraft(draft, carrying: carried) }
        }
    }

    private func removeMovement(_ receipt: MovementReceipt) throws {
        if let payment = receipt.loanPayment { return try undo(payment) }
        try transaction {
            if let debtId = receipt.createdDebtId, let row = try debtRow(debtId) {
                for e in try context.fetch(FetchDescriptor<PersonalDebtEntry>(predicate: #Predicate { $0.debtId == debtId })) { context.delete(e) }
                context.delete(row)
            }
            try removeTransaction(receipt.transaction.id)
        }
    }

    private func insertNew(_ draft: TransactionDraft, categoryKinds: [UUID: CategoryKind], fallbackTitle: String?,
                           now: Date) throws -> TransactionRecord {
        guard draft.editingId == nil else { throw LiabilityError.transactionAlreadyLinked }
        let record = try draft.makeRecord(categoryKinds: categoryKinds, now: now, calendar: calendar,
                                          fallbackTitle: fallbackTitle ?? TransactionRepository.fallbackTitle(for: draft, context: context))
        context.insert(MoneyTransaction(record: record))
        return record
    }

    // MARK: Helpers

    /// Runs `body` as one save, for a repository that combines its own rows with the ones kept here
    /// (`ObligationRepository`: a bill, its payment and, for a loan's reminder, the loan payment).
    func inOneSave<T>(_ body: () throws -> T) throws -> T { try transaction(body) }

    /// Runs `body` and saves. On any error the context is rolled back, so nothing half-written is left pending.
    /// Calls made inside another call's body join that one save (Quick Add records a transaction and its purpose or
    /// personal debt this way), so either everything is kept or nothing is.
    private func transaction<T>(_ body: () throws -> T) throws -> T {
        if batchDepth > 0 { return try body() }
        batchDepth += 1
        defer { batchDepth -= 1 }
        do {
            let result = try body()
            try context.save()
            return result
        } catch {
            context.rollback()
            throw error
        }
    }

    private func normalized(_ loan: LoanRecord) -> LoanRecord {
        var l = loan
        l.name = l.name.trimmingCharacters(in: .whitespacesAndNewlines)
        l.lender = l.lender.trimmingCharacters(in: .whitespacesAndNewlines)
        l.notes = l.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        l.groupName = l.groupName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if l.groupName?.isEmpty == true { l.groupName = nil }
        l.assetName = l.assetName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if l.assetName?.isEmpty == true { l.assetName = nil }
        // A rate only means something for a fixed or variable loan.
        if l.interestType == .interestFree || l.interestType == .unknown { l.rateMilliPercent = nil }
        if l.kind != .creditCard { l.cardPaymentMethodId = nil }
        if l.promoRateMilliPercent == nil || l.promoEndDate == nil { l.promoRateMilliPercent = nil; l.promoEndDate = nil }
        return l
    }

    /// One loan per card: a card's debt is never listed twice.
    private func checkCardIsFree(_ loan: LoanRecord) throws {
        guard let cardId = loan.cardPaymentMethodId else { return }
        let card: UUID? = cardId
        let id = loan.id
        let taken = try context.fetchCount(FetchDescriptor<LoanAccount>(predicate: #Predicate { $0.cardPaymentMethodId == card && $0.id != id }))
        guard taken == 0 else { throw LiabilityError.cardAlreadyTracked }
    }

    private func upsertClassification(_ c: TransactionClassificationRecord) throws {
        if let existing = try classificationRow(c.transactionId) {
            var updated = c
            updated.id = existing.id
            updated.confirmedAt = existing.confirmedAt
            updated.channel = existing.channelRaw.flatMap(PaymentChannel.init(rawValue:))
            existing.apply(updated)
        } else {
            guard try context.fetchCount(FetchDescriptor<TransactionClassification>()) < TransactionClassificationRecord.maximumClassifications else {
                throw ClassificationError.tooMany
            }
            context.insert(TransactionClassification(record: c))
        }
    }

    private func isLinkedToPersonalDebt(_ transactionId: UUID) throws -> Bool {
        let id: UUID? = transactionId
        return try context.fetchCount(FetchDescriptor<PersonalDebtEntry>(predicate: #Predicate { $0.transactionId == id })) > 0
            || context.fetchCount(FetchDescriptor<PersonalDebt>(predicate: #Predicate { $0.transactionId == id })) > 0
    }

    private func detachFromPersonalDebts(_ transactionId: UUID) throws {
        let id: UUID? = transactionId
        for e in try context.fetch(FetchDescriptor<PersonalDebtEntry>(predicate: #Predicate { $0.transactionId == id })) { try removeDebtEntry(e) }
        for d in try context.fetch(FetchDescriptor<PersonalDebt>(predicate: #Predicate { $0.transactionId == id })) { d.transactionId = nil }
    }

    private func loanRow(_ id: UUID) throws -> LoanAccount? {
        var d = FetchDescriptor<LoanAccount>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    private func debtRow(_ id: UUID) throws -> PersonalDebt? {
        var d = FetchDescriptor<PersonalDebt>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    private func transactionRow(_ id: UUID) throws -> MoneyTransaction? {
        var d = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    private func billRow(_ id: UUID) throws -> RecurringBill? {
        var d = FetchDescriptor<RecurringBill>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    private func classificationRow(_ transactionId: UUID) throws -> TransactionClassification? {
        var d = FetchDescriptor<TransactionClassification>(predicate: #Predicate { $0.transactionId == transactionId })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    private func paymentRow(transactionId: UUID) throws -> LoanPayment? {
        var d = FetchDescriptor<LoanPayment>(predicate: #Predicate { $0.transactionId == transactionId })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}
