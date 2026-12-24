import Foundation
import SwiftData

/// The "Cash" that TallySeam makes by itself, when someone picks cash in the guide or in quick account setup.
///
/// It has one fixed id, so it can be told from a cash account a person made and named, and so the same Cash of an earlier
/// installation is recognised when a backup comes back. Before 2.4.1 every installation gave it a new id: setting
/// TallySeam up again and restoring a backup then left two.
@MainActor
enum AutomaticCash {
    static let id = UUID(uuidString: "7A11C5EA-CA50-4000-8000-000000000001")!
    static let name = "Cash"

    /// The id for a new payment method: the fixed one for the plain Cash, a new one for everything else and while the
    /// fixed one is in use.
    static func newId(name: String, type: PaymentMethodType, context: ModelContext) throws -> UUID {
        guard type == .cash, name == Self.name else { return UUID() }
        return try method(id, context: context) == nil ? id : UUID()
    }

    /// Called at the end of a restore, before it is saved. When the automatic Cash is on one side (this iPhone or the
    /// backup) and a person's own cash account is on the other, only one of them is needed:
    ///
    /// - An automatic Cash nothing uses is removed.
    /// - One that is used gives its records to the other side's Cash, when that one is just as plain. Every record keeps
    ///   an account, and nothing else about it changes.
    /// - Otherwise both stay. A cash account with its own name ("Travel cash") never takes over someone's records, and
    ///   two accounts a person made are never joined, whatever they are called.
    ///
    /// Returns true when the one that was removed came from the backup.
    static func settle(existing: Set<UUID>, incoming: Set<UUID>, context: ModelContext) throws -> Bool {
        let isHere = existing.contains(id), isInBackup = incoming.contains(id)
        guard isHere != isInBackup, let automatic = try method(id, context: context), isPlain(automatic) else { return false }
        let otherSide = isHere ? incoming.subtracting(existing) : existing
        let others = try context.fetch(FetchDescriptor<PaymentMethod>()).filter { otherSide.contains($0.id) && $0.id != id && $0.type == .cash && $0.isActive }
        guard !others.isEmpty else { return false }
        let uses = try Uses(of: id, context: context)
        if !uses.isEmpty {
            let plain = others.filter(isPlain)
            guard plain.count == 1, let target = plain.first else { return false }
            uses.move(from: id, to: target.id)
        }
        context.delete(automatic)
        return isInBackup
    }

    private static func method(_ id: UUID, context: ModelContext) throws -> PaymentMethod? {
        try context.fetch(FetchDescriptor<PaymentMethod>(predicate: #Predicate { $0.id == id })).first
    }

    /// Exactly as TallySeam makes it: nobody renamed it or added anything to it.
    private static func isPlain(_ m: PaymentMethod) -> Bool {
        m.type == .cash && m.name == name && m.accountNickname == nil && m.lastFourDigits == nil && m.underlyingPaymentMethodId == nil && m.isActive
    }

    /// Everything that can point at a payment method.
    private struct Uses {
        let transactions: [MoneyTransaction]
        let bills: [RecurringBill]
        let accounts: [FinancialAccount]
        let drafts: [InboxDraft]
        let loans: [LoanAccount]
        let methods: [PaymentMethod]

        init(of id: UUID, context: ModelContext) throws {
            let key: UUID? = id
            transactions = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
                $0.paymentMethodId == key || $0.transferDestinationPaymentMethodId == key
            }))
            bills = try context.fetch(FetchDescriptor<RecurringBill>(predicate: #Predicate { $0.paymentMethodId == key }))
            accounts = try context.fetch(FetchDescriptor<FinancialAccount>(predicate: #Predicate { $0.linkedPaymentMethodId == key }))
            drafts = try context.fetch(FetchDescriptor<InboxDraft>(predicate: #Predicate { $0.paymentMethodId == key }))
            loans = try context.fetch(FetchDescriptor<LoanAccount>(predicate: #Predicate { $0.paymentMethodId == key || $0.cardPaymentMethodId == key }))
            methods = try context.fetch(FetchDescriptor<PaymentMethod>(predicate: #Predicate { $0.underlyingPaymentMethodId == key }))
        }

        var isEmpty: Bool { transactions.isEmpty && bills.isEmpty && accounts.isEmpty && drafts.isEmpty && loans.isEmpty && methods.isEmpty }

        func move(from old: UUID, to new: UUID) {
            for t in transactions {
                if t.paymentMethodId == old { t.paymentMethodId = new }
                if t.transferDestinationPaymentMethodId == old { t.transferDestinationPaymentMethodId = new }
            }
            bills.forEach { $0.paymentMethodId = new }
            accounts.forEach { $0.linkedPaymentMethodId = new }
            drafts.forEach { $0.paymentMethodId = new }
            for l in loans {
                if l.paymentMethodId == old { l.paymentMethodId = new }
                if l.cardPaymentMethodId == old { l.cardPaymentMethodId = new }
            }
            methods.forEach { $0.underlyingPaymentMethodId = new }
        }
    }
}
