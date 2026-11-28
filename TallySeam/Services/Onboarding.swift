import Foundation
import SwiftData

/// How the guide was opened: by itself on a fresh install, or from Settings → Getting Started.
enum OnboardingMode: String, Identifiable, Sendable {
    case firstLaunch, reopened
    var id: String { rawValue }
}

/// Where the guide leads when it closes.
enum OnboardingOutcome: Sendable {
    case dashboard, addExpense
}

/// Whether the guide was finished or skipped. Kept in UserDefaults like the app's other preferences,
/// so no database schema change is needed.
struct OnboardingStore {
    static let completedKey = "onboarding.completed"
    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var isCompleted: Bool { defaults.bool(forKey: Self.completedKey) }
    func markCompleted() { defaults.set(true, forKey: Self.completedKey) }
}

enum OnboardingDecision {
    /// Whether to show the guide by itself at launch.
    ///
    /// A missing flag alone doesn't prove a fresh install: versions before the guide never set it. So the
    /// store is checked too. Anything the user created (transactions, accounts, bills, budgets, receipts,
    /// statements, investments, check-ins, split people, own categories) or an enabled Face ID lock means an
    /// existing user, and the flag is set so the check isn't repeated. Seeded defaults (system categories,
    /// the settings row, subscription types) don't count.
    @MainActor
    static func shouldShowAtLaunch(context: ModelContext, store: OnboardingStore) -> Bool {
        if store.isCompleted { return false }
        if hasUserData(context) {
            store.markCompleted()
            return false
        }
        return true
    }

    @MainActor
    static func hasUserData(_ context: ModelContext) -> Bool {
        func exists<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) -> Bool {
            var d = descriptor
            d.fetchLimit = 1
            // If the store can't be read, assume an existing user rather than risk showing the guide.
            return ((try? context.fetchCount(d)) ?? 1) > 0
        }
        return exists(FetchDescriptor<MoneyTransaction>())
            || exists(FetchDescriptor<PaymentMethod>())
            || exists(FetchDescriptor<RecurringBill>())
            || exists(FetchDescriptor<Budget>())
            || exists(FetchDescriptor<Receipt>())
            || exists(FetchDescriptor<FinancialAccount>())
            || exists(FetchDescriptor<ImportedStatement>())
            || exists(FetchDescriptor<Investment>())
            || exists(FetchDescriptor<MonthlySnapshot>())
            || exists(FetchDescriptor<SplitPerson>())
            || exists(FetchDescriptor<SpendingCategory>(predicate: #Predicate { $0.isSystemCategory == false }))
            || exists(FetchDescriptor<AppSettings>(predicate: #Predicate { $0.requireBiometricUnlock == true }))
    }
}

/// The ways to pay offered in the guide. Each is a type the app already supports and becomes one plainly
/// named payment method ("Cash", "Debit Card"…). No bank names, numbers or balances are asked for.
enum OnboardingPaymentChoices {
    static let types: [PaymentMethodType] = [.cash, .debitCard, .creditCard, .applePay]
}
