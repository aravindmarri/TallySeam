import Foundation
import SwiftData

/// What to do with transactions (and bills) that reference a category being deleted.
enum CategoryReassignment: Equatable, Sendable {
    case moveTo(UUID)
    case leaveUncategorized
}

struct CategoryUsage: Equatable, Sendable {
    var transactions = 0
    var bills = 0
    var budgets = 0
    var isUnused: Bool { transactions == 0 && bills == 0 && budgets == 0 }
}

/// Manages categories and payment methods. Never removes references silently:
/// deleting something in use requires an explicit choice from the user.
@MainActor
final class ReferenceDataRepository {
    private let context: ModelContext

    init(context: ModelContext) { self.context = context }

    // MARK: Categories

    func categoryKinds() throws -> [UUID: CategoryKind] {
        Dictionary(uniqueKeysWithValues: try context.fetch(FetchDescriptor<SpendingCategory>()).map { ($0.id, $0.kind) })
    }

    @discardableResult
    func createCategory(name: String, symbol: String, colorIdentifier: String, kind: CategoryKind) throws -> SpendingCategory {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { throw RepositoryError.invalidName }
        if let existing = try categoryNamed(n, kind: kind, excluding: nil) { throw RepositoryError.duplicateCategoryName(existing.name) }
        let order = (try context.fetch(FetchDescriptor<SpendingCategory>()).filter { $0.kind == kind }.map(\.displayOrder).max() ?? -1) + 1
        let c = SpendingCategory(name: n, symbol: symbol, colorIdentifier: colorIdentifier, kind: kind,
                                 isSystemCategory: false, displayOrder: order)
        context.insert(c)
        try context.saveOrRollBack()
        return c
    }

    /// Kind cannot change after creation: existing transactions depend on it.
    func updateCategory(_ c: SpendingCategory, name: String, symbol: String, colorIdentifier: String) throws {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { throw RepositoryError.invalidName }
        if let existing = try categoryNamed(n, kind: c.kind, excluding: c.id) { throw RepositoryError.duplicateCategoryName(existing.name) }
        c.name = n; c.symbol = symbol; c.colorIdentifier = colorIdentifier
        try context.saveOrRollBack()
    }

    /// A category of the same kind whose name matches, ignoring case and spaces around it.
    private func categoryNamed(_ name: String, kind: CategoryKind, excluding id: UUID?) throws -> SpendingCategory? {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return try context.fetch(FetchDescriptor<SpendingCategory>()).first {
            $0.kind == kind && $0.id != id && $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == key
        }
    }

    func usage(ofCategory id: UUID) throws -> CategoryUsage {
        CategoryUsage(
            transactions: try context.fetch(FetchDescriptor<MoneyTransaction>()).filter { $0.categoryId == id }.count,
            bills: try context.fetch(FetchDescriptor<RecurringBill>()).filter { $0.categoryId == id }.count,
            budgets: try context.fetch(FetchDescriptor<Budget>()).filter { $0.categoryId == id }.count
        )
    }

    /// Deletes a category. If it is in use, `reassignment` is required:
    /// - transactions and bills move to the target (same kind) or become uncategorized;
    /// - budgets for the deleted category are deactivated (kept, not deleted) so the
    ///   target's own budget is never silently changed.
    func deleteCategory(id: UUID, reassignment: CategoryReassignment?) throws {
        let categories = try context.fetch(FetchDescriptor<SpendingCategory>())
        guard let category = categories.first(where: { $0.id == id }) else { throw RepositoryError.notFound }
        let use = try usage(ofCategory: id)

        var newCategoryId: UUID? = nil
        if !use.isUnused {
            guard let reassignment else { throw RepositoryError.categoryInUse(transactions: use.transactions) }
            if case .moveTo(let target) = reassignment {
                guard target != id, let t = categories.first(where: { $0.id == target }), t.kind == category.kind else {
                    throw RepositoryError.invalidReassignmentTarget
                }
                newCategoryId = target
            }
        }

        let now = Date.now
        for t in try context.fetch(FetchDescriptor<MoneyTransaction>()) where t.categoryId == id {
            t.categoryId = newCategoryId
            t.updatedAt = now
        }
        for b in try context.fetch(FetchDescriptor<RecurringBill>()) where b.categoryId == id {
            b.categoryId = newCategoryId
        }
        for b in try context.fetch(FetchDescriptor<Budget>()) where b.categoryId == id {
            b.isActive = false
            b.categoryId = nil
        }
        context.delete(category)
        try context.saveOrRollBack()
    }

    // MARK: Payment methods

    @discardableResult
    func createPaymentMethod(name: String, type: PaymentMethodType, nickname: String?, lastFour: String?,
                             underlyingId: UUID?) throws -> PaymentMethod {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { throw RepositoryError.invalidName }
        let m = PaymentMethod(name: n, type: type, accountNickname: Self.clean(nickname), lastFourDigits: lastFour,
                              underlyingPaymentMethodId: type == .applePay ? underlyingId : nil)
        context.insert(m)
        try context.saveOrRollBack()
        return m
    }

    func updatePaymentMethod(_ m: PaymentMethod, name: String, type: PaymentMethodType, nickname: String?,
                             lastFour: String?, underlyingId: UUID?, isActive: Bool) throws {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { throw RepositoryError.invalidName }
        m.name = n
        m.type = type
        m.accountNickname = Self.clean(nickname)
        m.lastFourDigits = PaymentMethod.sanitizedLastFour(lastFour)
        m.underlyingPaymentMethodId = (type == .applePay && underlyingId != m.id) ? underlyingId : nil
        m.isActive = isActive
        try context.saveOrRollBack()
    }

    func usage(ofPaymentMethod id: UUID) throws -> Int {
        try context.fetch(FetchDescriptor<MoneyTransaction>())
            .filter { $0.paymentMethodId == id || $0.transferDestinationPaymentMethodId == id }.count
    }

    /// Deletes an unused payment method. Methods with history must be deactivated instead,
    /// so past transactions keep showing how they were paid.
    func deletePaymentMethod(id: UUID) throws {
        guard let m = try context.fetch(FetchDescriptor<PaymentMethod>()).first(where: { $0.id == id }) else {
            throw RepositoryError.notFound
        }
        let used = try usage(ofPaymentMethod: id)
        guard used == 0 else { throw RepositoryError.paymentMethodInUse(transactions: used) }
        for other in try context.fetch(FetchDescriptor<PaymentMethod>()) where other.underlyingPaymentMethodId == id {
            other.underlyingPaymentMethodId = nil
        }
        for b in try context.fetch(FetchDescriptor<RecurringBill>()) where b.paymentMethodId == id {
            b.paymentMethodId = nil
        }
        let key: UUID? = id
        for loan in try context.fetch(FetchDescriptor<LoanAccount>(predicate: #Predicate { $0.paymentMethodId == key || $0.cardPaymentMethodId == key })) {
            if loan.paymentMethodId == id { loan.paymentMethodId = nil }
            if loan.cardPaymentMethodId == id { loan.cardPaymentMethodId = nil }
        }
        context.delete(m)
        try context.saveOrRollBack()
    }

    /// Creates several payment methods with one save. Returns how many were added.
    @discardableResult
    func createPaymentMethods(_ items: [AccountSetupItem], existingNames: [String]) throws -> Int {
        let toCreate = try AccountSetup.itemsToCreate(items, existingNames: existingNames)
        for item in toCreate {
            context.insert(PaymentMethod(id: try AutomaticCash.newId(name: item.name, type: item.type, context: context), name: item.name, type: item.type,
                                         lastFourDigits: item.lastFour.isEmpty ? nil : item.lastFour))
        }
        do {
            try context.saveOrRollBack()
        } catch {
            context.rollback()
            throw error
        }
        return toCreate.count
    }

    /// The guide's "How do you usually pay?" step: adds what was chosen, turns inactive methods with the same name back
    /// on, and leaves everything else as it is (`OnboardingPaymentSelection.outcomes`). Running it again, or tapping
    /// twice, adds nothing. Returns how many methods were added or turned back on.
    @discardableResult
    func addOnboardingPaymentMethods(_ selection: OnboardingPaymentSelection) throws -> Int {
        let changed = try stageOnboardingPaymentMethods(selection)
        if changed > 0 { try context.saveOrRollBack() }
        return changed
    }

    /// The same changes, for a caller that saves them together with others.
    func stageOnboardingPaymentMethods(_ selection: OnboardingPaymentSelection) throws -> Int {
        let existing = try context.fetch(FetchDescriptor<PaymentMethod>(sortBy: [SortDescriptor(\.createdAt)]))
        var reactivated = 0
        var newItems: [AccountSetupItem] = []
        for choice in selection.outcomes(existing: existing.map(\.onboardingValue)) {
            switch choice.outcome {
            case .add(let name): newItems.append(AccountSetupItem(name: name, type: choice.type))
            case .turnOn(let id, _):
                existing.first { $0.id == id }?.isActive = true
                reactivated += 1
            case .alreadyAdded, .needsName: break
            }
        }
        let toCreate = try AccountSetup.itemsToCreate(newItems, existingNames: existing.map(\.name))
        for item in toCreate {
            context.insert(PaymentMethod(id: try AutomaticCash.newId(name: item.name, type: item.type, context: context), name: item.name, type: item.type))
        }
        return reactivated + toCreate.count
    }

    private static func clean(_ s: String?) -> String? {
        let t = s?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? nil : t
    }
}

extension PaymentMethod {
    var onboardingValue: OnboardingPaymentSelection.Existing {
        OnboardingPaymentSelection.Existing(id: id, name: name, type: type, isActive: isActive)
    }
}
