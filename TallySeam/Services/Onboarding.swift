import Foundation
import SwiftData

/// How the guide was opened: by itself on a fresh install, or from Settings → Getting Started.
enum OnboardingMode: String, Identifiable, Sendable {
    case firstLaunch, reopened
    var id: String { rawValue }
}

/// Where the guide leads when it closes.
enum OnboardingOutcome: Sendable {
    case dashboard, addExpense, importStatement, addBill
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

/// The ways to pay offered in the guide. Cards get the user's own names; no numbers, balances or logins are asked for.
/// Apple Pay isn't one of them: it is how a card is used, so the guide asks for that card. Apple Pay methods made
/// before, or in Settings > Payment Methods, are never touched here.
enum OnboardingPaymentChoices {
    static let types: [PaymentMethodType] = [.cash, .debitCard, .creditCard]
    static func isCard(_ type: PaymentMethodType) -> Bool { type == .debitCard || type == .creditCard }

    /// Names a person might use, shown as an example only.
    static func examples(for type: PaymentMethodType) -> [String] {
        switch type {
        case .debitCard: ["Chase Debit", "Bank of America Debit", "Everyday Checking"]
        case .creditCard: ["Chase Sapphire", "Amex Gold", "Capital One Venture", "Discover"]
        case .cash, .bankTransfer, .applePay, .investment, .other: []
        }
    }
}

/// What is chosen in "How do you usually pay?", with the card names typed so far. The guide keeps it while the user goes
/// back and forth, and nothing is saved until they finish.
struct OnboardingPaymentSelection: Equatable, Sendable {
    struct Card: Identifiable, Equatable, Sendable {
        var id = UUID()
        var name = ""
    }

    /// A payment method that is already saved.
    struct Existing: Equatable, Sendable {
        var id: UUID
        var name: String
        var type: PaymentMethodType
        var isActive: Bool
    }

    /// What finishing does with one choice.
    enum Outcome: Equatable, Sendable {
        case add(String)
        /// A method with this name was made inactive before; it is turned back on instead of making a second one.
        case turnOn(id: UUID, name: String)
        /// Nothing, because this name is taken.
        case alreadyAdded(String)
        /// Nothing, because a card without a name can't be told from the ones already saved.
        case needsName
    }

    private(set) var chosen: Set<PaymentMethodType> = []
    private var names: [PaymentMethodType: [Card]] = [:]

    /// The cards shown for a chosen type.
    func cards(_ type: PaymentMethodType) -> [Card] { chosen.contains(type) ? names[type] ?? [] : [] }

    /// Chooses a way to pay, or stops choosing it. A card starts with one empty name; names typed before come back.
    mutating func toggle(_ type: PaymentMethodType) {
        guard OnboardingPaymentChoices.types.contains(type) else { return }
        if chosen.remove(type) != nil { return }
        chosen.insert(type)
        if OnboardingPaymentChoices.isCard(type), (names[type] ?? []).isEmpty { names[type] = [Card()] }
    }

    /// Adds an empty card and returns its id.
    @discardableResult
    mutating func addCard(_ type: PaymentMethodType) -> UUID? {
        guard OnboardingPaymentChoices.isCard(type) else { return nil }
        let card = Card()
        names[type] = cards(type) + [card]
        chosen.insert(type)
        return card.id
    }

    mutating func removeCard(_ id: UUID) {
        for (type, cards) in names where cards.contains(where: { $0.id == id }) {
            names[type] = cards.filter { $0.id != id }
            if names[type]?.isEmpty == true { chosen.remove(type) }
        }
    }

    func name(of id: UUID) -> String { names.values.joined().first { $0.id == id }?.name ?? "" }

    mutating func rename(_ id: UUID, to name: String) {
        for (type, cards) in names {
            if let i = cards.firstIndex(where: { $0.id == id }) { names[type]?[i].name = name }
        }
    }

    /// What finishing does with each choice, in the order of the screen. `cardId` is nil for cash.
    ///
    /// A card left without a name is called "Debit Card", then "Debit Card 2", but only while no card of that kind is
    /// saved: opening the guide again and finishing never makes a second unnamed one. No name is used twice, whether
    /// it was saved before or typed twice here.
    func outcomes(existing: [Existing]) -> [(type: PaymentMethodType, cardId: UUID?, outcome: Outcome)] {
        let active = Set(existing.filter(\.isActive).map { AccountSetup.nameKey($0.name) })
        var taken = Set(existing.map { AccountSetup.nameKey($0.name) })
        let typed = Set(OnboardingPaymentChoices.types.flatMap { cards($0) }.map { AccountSetup.nameKey($0.name) })
        var turnedOn = Set<UUID>()

        func outcome(_ name: String, _ type: PaymentMethodType) -> Outcome {
            let key = AccountSetup.nameKey(name)
            if !active.contains(key),
               let old = existing.first(where: { $0.type == type && !$0.isActive && AccountSetup.nameKey($0.name) == key }) {
                return turnedOn.insert(old.id).inserted ? .turnOn(id: old.id, name: old.name) : .alreadyAdded(name)
            }
            return taken.insert(key).inserted ? .add(name) : .alreadyAdded(name)
        }

        var result: [(type: PaymentMethodType, cardId: UUID?, outcome: Outcome)] = []
        for type in OnboardingPaymentChoices.types where chosen.contains(type) {
            let same = existing.filter { $0.type == type }
            let isSaved = same.contains(where: \.isActive)
            guard OnboardingPaymentChoices.isCard(type) else {
                // One cash method is enough, whatever it is called.
                if isSaved { result.append((type, nil, .alreadyAdded(type.displayName))) }
                else if let old = same.first { result.append((type, nil, .turnOn(id: old.id, name: old.name))) }
                else { result.append((type, nil, outcome(type.displayName, type))) }
                continue
            }
            var number = 0
            for card in cards(type) {
                var name = card.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if name.isEmpty {
                    guard !isSaved else { result.append((type, card.id, .needsName)); continue }
                    repeat {
                        number += 1
                        name = number == 1 ? type.displayName : "\(type.displayName) \(number)"
                    } while typed.contains(AccountSetup.nameKey(name))
                }
                result.append((type, card.id, outcome(name, type)))
            }
        }
        return result
    }
}
