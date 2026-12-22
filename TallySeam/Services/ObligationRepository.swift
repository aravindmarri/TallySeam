import Foundation
import SwiftData

/// What recording a bill or subscription did, with what is needed to undo it exactly.
struct ObligationReceipt: Sendable {
    /// nil when only the bill or subscription was saved.
    var transaction: TransactionRecord?
    var billId: UUID
    var billTitle: String
    var kind: ObligationKind
    var createdBill: Bool
    var rule: RecurrenceRule
    /// The due date after this save.
    var nextDueDate: Date
    var previousDueDate: Date?
    var previouslyActive = true
    var loanPayment: RecordedLoanPayment?

    /// One line for the saved screen.
    func summary(now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        let day = ObligationText.day(nextDueDate, now: now, calendar: calendar, locale: locale)
        guard transaction != nil else {
            return kind == .bill ? "Due \(day). No payment was recorded." : "Starts \(day). No payment was recorded."
        }
        if rule == .once { return "Paid. Nothing else is scheduled." }
        return kind == .bill ? "Next payment due \(day)." : "Next renewal \(day)."
    }
}

/// Saves an entry that creates or pays a bill or subscription. The model and the tests talk to this protocol.
@MainActor
protocol ObligationSaving: AnyObject {
    func record(_ composition: TransactionComposition, allowing: Set<ObligationDuplicate.Check>, categoryKinds: [UUID: CategoryKind],
                now: Date) throws -> ObligationReceipt
    func undo(_ receipt: ObligationReceipt, restoringDraft draft: InboxDraftRecord?, carrying carried: CarriedPurpose?) throws
}

/// Joins what already exists: a bill (`BillRepository`), its payment, its subscription type, and a loan's payment when
/// the bill is that loan's reminder (`LiabilityRepository`). Every operation is one save. If any part fails, nothing is
/// kept: a payment can never be left without its bill, or a bill without the payment it was saved with.
///
/// A bill is never spending. Exactly one transaction is created for something that was paid, none for something that
/// wasn't, and none when a transaction that is already recorded is converted or linked.
@MainActor
final class ObligationRepository: ObligationSaving {
    private let context: ModelContext
    private let calendar: Calendar
    private let liabilities: LiabilityRepository
    private let bills: BillRepository
    private let subscriptions: SubscriptionRepository

    init(context: ModelContext, calendar: Calendar = .current) {
        self.context = context
        self.calendar = calendar
        self.liabilities = LiabilityRepository(context: context, calendar: calendar)
        self.bills = BillRepository(context: context, calendar: calendar)
        self.subscriptions = SubscriptionRepository(context: context)
    }

    // MARK: Reading

    /// The active bills and subscriptions a payment can belong to, with the days they were paid on.
    func options() throws -> [ObligationOption] {
        let rows = try context.fetch(FetchDescriptor<RecurringBill>(predicate: #Predicate { $0.isActive }, sortBy: [SortDescriptor(\.nextDueDate)]))
        guard !rows.isEmpty else { return [] }
        let subscriptionIds = try subscriptionCategoryIds()
        var paid: [UUID: [Date]] = [:]
        for t in try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.recurringBillId != nil })) {
            if let id = t.recurringBillId { paid[id, default: []].append(t.transactionDate) }
        }
        return rows.map { b in
            ObligationOption(id: b.id, kind: b.categoryId.map(subscriptionIds.contains) == true ? .subscription : .bill, title: b.title,
                             expectedAmountMinorUnits: b.expectedAmountMinorUnits, currencyCode: b.currencyCode, categoryId: b.categoryId,
                             paymentMethodId: b.paymentMethodId, rule: b.recurrenceRule, customIntervalDays: b.customIntervalDays,
                             nextDueDate: b.nextDueDate, paidOn: paid[b.id] ?? [])
        }
    }

    func kind(of bill: RecurringBill) throws -> ObligationKind {
        try bill.categoryId.map(subscriptionCategoryIds().contains) == true ? .subscription : .bill
    }

    // MARK: Recording

    /// Saves one entry. `allowing` holds the duplicate questions the person already answered.
    @discardableResult
    func record(_ c: TransactionComposition, allowing: Set<ObligationDuplicate.Check> = [], categoryKinds: [UUID: CategoryKind],
                now: Date) throws -> ObligationReceipt {
        let options = try options()
        if let first = ObligationRules.issues(c.obligation, draft: c.draft, options: options, now: now, calendar: calendar).first { throw first }
        guard c.draft.editingId == nil else { throw ObligationIssue.alreadyLinked }
        return try liabilities.finishingInboxDraft(c.inboxDraftId, now: now) {
            // The entry's own id: the same entry is never recorded twice, however often Save is tapped or retried.
            guard try transaction(c.entryId) == nil, try bills.fetch(id: c.entryId) == nil else { throw RepositoryError.alreadyRecorded }
            switch c.obligation {
            case .none:
                throw ObligationIssue.chooseExisting
            case .create(let setup):
                return try create(setup, composition: c, allowing: allowing, categoryKinds: categoryKinds, now: now)
            case .payExisting(let id):
                return try pay(id, composition: c, allowing: allowing, categoryKinds: categoryKinds, now: now)
            }
        }
    }

    private func create(_ setup: ObligationSetup, composition c: TransactionComposition, allowing: Set<ObligationDuplicate.Check>,
                        categoryKinds: [UUID: CategoryKind], now: Date) throws -> ObligationReceipt {
        let name = setup.resolvedName(for: c.draft)
        if !allowing.contains(.name) { try refuseSecondObligation(named: name, currencyCode: c.draft.currencyCode) }
        var draft = c.draft
        var kinds = categoryKinds
        if setup.kind == .subscription {
            let id = try subscriptionCategoryId(preferring: draft.categoryId)
            draft.categoryId = id
            kinds[id] = .expense
        }
        // A scheduled bill takes the entry's id, a paid one gives it to the payment.
        let bill = try insertBill(setup, name: name, draft: draft, id: setup.isPaid ? UUID() : c.entryId, now: now)
        var record: TransactionRecord?
        if setup.isPaid {
            record = try insertPayment(c, draft: draft, bill: bill, allowing: allowing, categoryKinds: kinds, now: now)
            if setup.rule == .once { bill.isActive = false }
        }
        return ObligationReceipt(transaction: record, billId: bill.id, billTitle: bill.title, kind: setup.kind, createdBill: true,
                                 rule: bill.recurrenceRule, nextDueDate: bill.nextDueDate)
    }

    private func pay(_ billId: UUID, composition c: TransactionComposition, allowing: Set<ObligationDuplicate.Check>,
                     categoryKinds: [UUID: CategoryKind], now: Date) throws -> ObligationReceipt {
        guard let bill = try bills.fetch(id: billId) else { throw RepositoryError.notFound }
        let kind = try kind(of: bill), due = bill.nextDueDate, wasActive = bill.isActive
        if let loan = try bills.loanPaidBy(bill) {
            guard let amount = c.draft.amountMinorUnits, amount > 0 else { throw TransactionDraft.ValidationError.zeroAmount }
            var d = LoanPaymentDraft(loanId: loan.id, amountMinorUnits: amount, date: c.draft.date,
                                     paymentMethodId: c.draft.paymentMethodId ?? loan.paymentMethodId)
            d.title = c.draft.resolvedTitle
            d.notes = c.draft.notes
            d.allowsSameDayDuplicate = allowing.contains(.period)
            let recorded: RecordedLoanPayment
            do {
                recorded = try liabilities.recordPayment(d, now: now)
            } catch LiabilityError.possibleDuplicatePayment {
                throw ObligationDuplicate.periodAlreadyPaid(title: bill.title, paidOn: c.draft.date, nextDueDate: due)
            }
            return ObligationReceipt(transaction: recorded.transaction, billId: bill.id, billTitle: bill.title, kind: kind, createdBill: false,
                                     rule: bill.recurrenceRule, nextDueDate: bill.nextDueDate, previousDueDate: due, previouslyActive: wasActive,
                                     loanPayment: recorded)
        }
        if !allowing.contains(.period) { try bills.refuseSecondPayment(of: bill, on: c.draft.date) }
        var draft = c.draft
        if draft.categoryId == nil { draft.categoryId = bill.categoryId }
        let record = try insertPayment(c, draft: draft, bill: bill, allowing: allowing, categoryKinds: categoryKinds, now: now)
        try bills.advance(bill)
        return ObligationReceipt(transaction: record, billId: bill.id, billTitle: bill.title, kind: kind, createdBill: false,
                                 rule: bill.recurrenceRule, nextDueDate: bill.nextDueDate, previousDueDate: due, previouslyActive: wasActive)
    }

    private func insertBill(_ setup: ObligationSetup, name: String, draft: TransactionDraft, id: UUID, now: Date) throws -> RecurringBill {
        guard let due = setup.resolvedDueDate(paidOn: draft.date, now: now, calendar: calendar) else { throw ObligationIssue.invalidInterval }
        var b = BillDraft(currencyCode: draft.currencyCode, nextDueDate: due)
        b.title = name
        b.amountText = setup.amountVaries ? "" : draft.amountText
        b.categoryId = draft.categoryId
        b.paymentMethodId = draft.paymentMethodId
        b.rule = setup.rule
        b.customIntervalText = setup.customIntervalText
        // A note about one payment stays with that payment.
        b.notes = setup.isPaid ? "" : draft.notes
        b.terms = setup.terms(billId: id)
        let bill = try bills.apply(b, id: id, now: now)
        if setup.kind == .subscription { try subscriptions.applyType(setup.typeId, for: bill.id) }
        return bill
    }

    private func insertPayment(_ c: TransactionComposition, draft: TransactionDraft, bill: RecurringBill, allowing: Set<ObligationDuplicate.Check>,
                               categoryKinds: [UUID: CategoryKind], now: Date) throws -> TransactionRecord {
        var d = draft
        d.newId = c.entryId
        d.recurringBillId = bill.id
        let record = try d.makeRecord(categoryKinds: categoryKinds, now: now, calendar: calendar, fallbackTitle: bill.title)
        if !allowing.contains(.payment) { try refuseSamePayment(as: record, billTitle: bill.title) }
        context.insert(MoneyTransaction(record: record))
        // "Work expense" or "To be paid back" can go with a bill. A loan payment or money lent is saved its own way.
        if let carried = c.carried {
            guard case .entry(_, let purpose?, _) = carried.plan(for: d, record: record), !purpose.purpose.needsPersonalDebt else {
                throw ObligationIssue.otherPurpose
            }
            try liabilities.classify(purpose, now: now)
        }
        return record
    }

    // MARK: Undo

    /// Puts everything back exactly: the payment is removed, the bill returns to the due date it had, and a bill this
    /// save created is removed with it. The inbox draft it finished comes back in the same save.
    func undo(_ receipt: ObligationReceipt, restoringDraft draft: InboxDraftRecord? = nil, carrying carried: CarriedPurpose? = nil) throws {
        try liabilities.inOneSave {
            if let loan = receipt.loanPayment {
                try liabilities.undo(loan)
            } else {
                if let t = receipt.transaction { try liabilities.removeTransaction(t.id) }
                if let bill = try bills.fetch(id: receipt.billId) {
                    if receipt.createdBill {
                        context.delete(bill)
                        try subscriptions.targetDeleted(bill.id)
                        try BillTermsStore.billDeleted(receipt.billId, context: context)
                    } else if bill.nextDueDate == receipt.nextDueDate, let due = receipt.previousDueDate {
                        // Moved again since (another payment, an edit): the newer date is kept.
                        bill.nextDueDate = due
                        bill.isActive = receipt.previouslyActive
                    }
                }
            }
            if let draft { try liabilities.restoreInboxDraft(draft, carrying: carried) }
        }
    }

    // MARK: A transaction that is already recorded

    /// Makes a recorded expense the first payment of a new bill or subscription. The transaction keeps its id, amount,
    /// account, date, receipt, notes, split and statement match, and no second one is created, so spending is unchanged.
    /// A subscription's payment moves to the Subscriptions category, which is how TallySeam knows subscriptions.
    @discardableResult
    func convert(transactionId: UUID, to setup: ObligationSetup, allowing: Set<ObligationDuplicate.Check> = [], now: Date) throws -> ObligationReceipt {
        try liabilities.inOneSave {
            let t = try linkableTransaction(transactionId)
            var setup = setup
            setup.isPaid = true
            var draft = TransactionDraft(editing: t.record)
            if let first = ObligationRules.issues(.create(setup), draft: draft, options: [], now: now, calendar: calendar).first { throw first }
            let name = setup.resolvedName(for: draft)
            if !allowing.contains(.name) { try refuseSecondObligation(named: name, currencyCode: t.currencyCode) }
            if setup.kind == .subscription {
                draft.categoryId = try subscriptionCategoryId(preferring: t.categoryId)
                if setup.typeId == nil { setup.typeId = try subscriptions.typeId(for: transactionId) }
            }
            let bill = try insertBill(setup, name: name, draft: draft, id: UUID(), now: now)
            if setup.rule == .once { bill.isActive = false }
            t.recurringBillId = bill.id
            t.categoryId = draft.categoryId
            t.updatedAt = now
            return ObligationReceipt(transaction: t.record, billId: bill.id, billTitle: bill.title, kind: setup.kind, createdBill: true,
                                     rule: bill.recurrenceRule, nextDueDate: bill.nextDueDate)
        }
    }

    /// Links a recorded expense to a bill or subscription as its payment. The bill moves on only when the payment is for
    /// the period that is due; an older payment is added to its history and the schedule stays.
    /// Returns true when the due date moved.
    @discardableResult
    func link(transactionId: UUID, toBill billId: UUID, allowing: Set<ObligationDuplicate.Check> = [], now: Date) throws -> Bool {
        try liabilities.inOneSave {
            guard let bill = try bills.fetch(id: billId) else { throw RepositoryError.notFound }
            let t = try linkableTransaction(transactionId)
            guard t.currencyCode == bill.currencyCode else { throw RepositoryError.billCurrencyMismatch }
            let due = bill.nextDueDate
            if let loan = try bills.loanPaidBy(bill) {
                try liabilities.associate(transactionId: transactionId, loanId: loan.id, allocation: nil, advancesSchedule: true, now: now)
                return bill.nextDueDate != due
            }
            if !allowing.contains(.period) { try bills.refuseSecondPayment(of: bill, on: t.transactionDate) }
            t.recurringBillId = bill.id
            t.updatedAt = now
            guard bill.isActive, BillSchedule.paysCurrentPeriod(paidOn: t.transactionDate, nextDueDate: due, rule: bill.recurrenceRule,
                                                                customIntervalDays: bill.customIntervalDays, calendar: calendar) else { return false }
            try bills.advance(bill)
            return true
        }
    }

    /// Takes a payment off its bill or subscription. The transaction stays an ordinary expense and the due date is kept:
    /// the person can change it on the bill. A one-time bill is owed again.
    func unlink(transactionId: UUID, now: Date) throws {
        try liabilities.inOneSave {
            guard let t = try transaction(transactionId), let billId = t.recurringBillId else { throw RepositoryError.notFound }
            if try liabilities.payment(transactionId: transactionId) != nil { try liabilities.unlinkPayment(transactionId: transactionId) }
            t.recurringBillId = nil
            t.updatedAt = now
            if let bill = try bills.fetch(id: billId), bill.recurrenceRule == .once { bill.isActive = true }
        }
    }

    // MARK: Managing

    /// Stops the schedule for now. Payments already recorded are untouched.
    func pause(billId: UUID) throws { try bills.setActive(false, billId: billId) }

    /// Stops the schedule and says why: it was cancelled on `now`. Payments already recorded are untouched.
    func cancel(billId: UUID, now: Date) throws {
        try liabilities.inOneSave {
            guard let bill = try bills.fetch(id: billId) else { throw RepositoryError.notFound }
            bill.isActive = false
            var terms = try BillTermsStore.terms(billId: billId, context: context)
            terms.cancelledOn = now
            try BillTermsStore.set(terms, context: context, now: now)
        }
    }

    /// Starts the schedule again. Due dates that passed while it was stopped are skipped, because nothing was owed then.
    /// A one-time bill keeps its date. Returns the due date it resumes with.
    @discardableResult
    func resume(billId: UUID, now: Date) throws -> Date {
        try liabilities.inOneSave {
            guard let bill = try bills.fetch(id: billId) else { throw RepositoryError.notFound }
            let today = calendar.startOfDay(for: now)
            var steps = 0
            while bill.nextDueDate < today, bill.recurrenceRule != .once, steps < 5_000 {
                try bills.advance(bill)
                steps += 1
            }
            bill.isActive = true
            var terms = try BillTermsStore.terms(billId: billId, context: context)
            terms.cancelledOn = nil
            try BillTermsStore.set(terms, context: context, now: now)
            return bill.nextDueDate
        }
    }

    // MARK: Checks

    private func refuseSecondObligation(named name: String, currencyCode: String) throws {
        let key = MerchantName.normalize(name)
        guard !key.isEmpty else { return }
        let active = try context.fetch(FetchDescriptor<RecurringBill>(predicate: #Predicate { $0.isActive && $0.currencyCode == currencyCode }))
        if let same = active.first(where: { MerchantName.normalize($0.title) == key }) {
            throw ObligationDuplicate.nameAlreadyUsed(id: same.id, title: same.title, kind: try kind(of: same))
        }
    }

    /// The same amount at the same place within a day, however it was recorded: typed, read from a receipt or imported
    /// from a statement.
    private func refuseSamePayment(as record: TransactionRecord, billTitle: String) throws {
        let day = calendar.startOfDay(for: record.transactionDate)
        guard let from = calendar.date(byAdding: .day, value: -1, to: day), let to = calendar.date(byAdding: .day, value: 2, to: day) else { return }
        let amount = record.amountMinorUnits, currency = record.currencyCode
        let near = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.amountMinorUnits == amount && $0.currencyCode == currency && $0.transactionDate >= from && $0.transactionDate < to
        }))
        let names = [record.merchant, record.title, billTitle].map { MerchantName.normalize($0) }.filter { !$0.isEmpty }
        for t in near where t.transactionType == .expense && !t.isRefund && t.recurringBillId == nil {
            let others = [t.merchant, t.title].map { MerchantName.normalize($0) }.filter { !$0.isEmpty }
            let matches = others.contains { o in
                names.contains { MerchantName.containsPhrase(o, $0) || MerchantName.containsPhrase($0, o) }
            }
            if matches { throw ObligationDuplicate.paymentAlreadyRecorded(id: t.id, title: t.record.title, on: t.transactionDate) }
        }
    }

    private func linkableTransaction(_ id: UUID) throws -> MoneyTransaction {
        guard let t = try transaction(id) else { throw RepositoryError.notFound }
        guard t.transactionType == .expense, !t.isRefund else { throw ObligationIssue.notAnExpense }
        guard t.recurringBillId == nil else { throw ObligationIssue.alreadyLinked }
        let purpose = try liabilities.classification(transactionId: id)?.purpose
        guard try liabilities.payment(transactionId: id) == nil, purpose?.needsPersonalDebt != true, purpose?.needsLoan != true else {
            throw ObligationIssue.otherPurpose
        }
        return t
    }

    private func transaction(_ id: UUID) throws -> MoneyTransaction? {
        var d = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    private func subscriptionCategoryIds() throws -> Set<UUID> {
        Set(try context.fetch(FetchDescriptor<SpendingCategory>())
            .filter { SubscriptionMath.isSubscriptionCategory(name: $0.name, symbol: $0.symbol, kind: $0.kind) }.map(\.id))
    }

    /// The category that makes a bill a subscription: the chosen one when it already is, else the first there is, else
    /// the default one, added again if it was deleted.
    private func subscriptionCategoryId(preferring chosen: UUID?) throws -> UUID {
        let all = try context.fetch(FetchDescriptor<SpendingCategory>(sortBy: [SortDescriptor(\.displayOrder)]))
        let matching = all.filter { SubscriptionMath.isSubscriptionCategory(name: $0.name, symbol: $0.symbol, kind: $0.kind) }.map(\.id)
        if let chosen, matching.contains(chosen) { return chosen }
        if let first = matching.first { return first }
        let c = SpendingCategory(name: "Subscriptions", symbol: "repeat.circle.fill", colorIdentifier: "indigo", kind: .expense,
                                 isSystemCategory: true, displayOrder: (all.map(\.displayOrder).max() ?? -1) + 1)
        context.insert(c)
        return c.id
    }
}
