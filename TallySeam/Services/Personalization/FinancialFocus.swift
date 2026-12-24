import Foundation

/// What someone wants help with. It only decides what Home puts first and suggests. It is never a savings goal, a budget or a
/// record, and nothing is hidden because it wasn't chosen.
enum FinancialFocus: String, CaseIterable, Identifiable, Codable, Sendable {
    case everydaySpending, monthlyBudget, saveMore, reduceSpending, billsAndSubscriptions, payOffDebt
    case investments, netWorth, lentAndBorrowed, sharedExpenses, bankStatements, understandFinances

    var id: String { rawValue }

    var title: String {
        switch self {
        case .everydaySpending: "Track everyday spending"
        case .monthlyBudget: "Stay within my monthly budget"
        case .saveMore: "Save more money"
        case .reduceSpending: "Reduce unnecessary spending"
        case .billsAndSubscriptions: "Manage bills and subscriptions"
        case .payOffDebt: "Pay off loans and credit cards"
        case .investments: "Track investments"
        case .netWorth: "Understand my net worth"
        case .lentAndBorrowed: "Track money lent or borrowed"
        case .sharedExpenses: "Manage shared expenses"
        case .bankStatements: "Review bank statements"
        case .understandFinances: "Understand my monthly finances"
        }
    }

    var systemImage: String {
        switch self {
        case .everydaySpending: "cart"
        case .monthlyBudget: "gauge.with.dots.needle.33percent"
        case .saveMore: "leaf"
        case .reduceSpending: "scissors"
        case .billsAndSubscriptions: "calendar.badge.clock"
        case .payOffDebt: "building.columns"
        case .investments: "chart.line.uptrend.xyaxis"
        case .netWorth: "scalemass"
        case .lentAndBorrowed: "arrow.left.arrow.right"
        case .sharedExpenses: "person.2"
        case .bankStatements: "doc.text.magnifyingglass"
        case .understandFinances: "chart.bar.xaxis"
        }
    }

    static func encode(_ goals: Set<FinancialFocus>) -> String { allCases.filter(goals.contains).map(\.rawValue).joined(separator: ",") }
    /// Unknown names are dropped.
    static func decode(_ text: String) -> Set<FinancialFocus> { Set(text.split(separator: ",").compactMap { FinancialFocus(rawValue: String($0)) }) }
}

// MARK: Home

/// The parts of Home below Today. Everything above them never moves.
enum HomeSection: String, CaseIterable, Sendable {
    case allowance, budgets, netWorth, bills, recent, spending, cashFlow, owedToMe
}

/// A row in Home's "For You": a place that Home has no card for.
enum HomeShortcut: String, CaseIterable, Identifiable, Sendable {
    case importStatement, loans, savingsGoals, subscriptions, splits, insights, investments, monthlyReview
    var id: String { rawValue }

    var title: String {
        switch self {
        case .importStatement: "Import a Statement"
        case .loans: "Loans & Debts"
        case .savingsGoals: "Savings Goals"
        case .subscriptions: "Subscriptions"
        case .splits: "Splits"
        case .insights: "Tally Insights"
        case .investments: "Investments"
        case .monthlyReview: "Monthly Review"
        }
    }

    var detail: String {
        switch self {
        case .importStatement: "Check it against what you recorded"
        case .loans: "Balances, payments and progress"
        case .savingsGoals: "What you're putting aside"
        case .subscriptions: "Renewals and what they cost"
        case .splits: "Who owes what"
        case .insights: "Where your spending changed"
        case .investments: "Holdings and performance"
        case .monthlyReview: "Look back on last month"
        }
    }

    var systemImage: String {
        switch self {
        case .importStatement: "doc.text.magnifyingglass"
        case .loans: "building.columns"
        case .savingsGoals: "leaf"
        case .subscriptions: "repeat.circle"
        case .splits: "person.2"
        case .insights: "lightbulb"
        case .investments: "chart.line.uptrend.xyaxis"
        case .monthlyReview: "sparkles.rectangle.stack"
        }
    }
}

/// How Home follows the goals. Pure: the same goals always give the same Home, so nothing moves by itself.
enum HomeLayout {
    static let maximumShortcuts = 3

    static func sections(for goals: Set<FinancialFocus>) -> [HomeSection] {
        let first = Set(goals.flatMap(leading))
        return HomeSection.allCases.filter(first.contains) + HomeSection.allCases.filter { !first.contains($0) }
    }

    private static func leading(_ goal: FinancialFocus) -> [HomeSection] {
        switch goal {
        case .everydaySpending: [.recent]
        case .monthlyBudget: [.allowance, .budgets]
        case .saveMore: [.budgets]
        case .reduceSpending: [.spending]
        case .billsAndSubscriptions, .payOffDebt: [.bills]
        case .investments, .netWorth: [.netWorth]
        case .lentAndBorrowed, .sharedExpenses: [.owedToMe]
        case .bankStatements: []
        case .understandFinances: [.cashFlow]
        }
    }

    /// At most three, so Home stays short. The rest are where they always were.
    static func shortcuts(for goals: Set<FinancialFocus>) -> [HomeShortcut] {
        var result: [HomeShortcut] = []
        // The ones without a card of their own on Home come first.
        let order: [FinancialFocus] = [.bankStatements, .payOffDebt, .saveMore, .billsAndSubscriptions, .investments, .lentAndBorrowed, .sharedExpenses,
                                       .reduceSpending, .understandFinances]
        for goal in order where goals.contains(goal) {
            let shortcut: HomeShortcut = switch goal {
            case .bankStatements: .importStatement
            case .payOffDebt, .lentAndBorrowed: .loans
            case .saveMore: .savingsGoals
            case .billsAndSubscriptions: .subscriptions
            case .investments: .investments
            case .sharedExpenses: .splits
            case .reduceSpending: .insights
            default: .monthlyReview
            }
            if !result.contains(shortcut) { result.append(shortcut) }
        }
        return Array(result.prefix(maximumShortcuts))
    }
}

// MARK: Setup guidance

/// Something optional that isn't set up yet.
enum SetupTask: String, CaseIterable, Identifiable, Sendable {
    case budget, paymentMethod, firstStatement, billReminders
    var id: String { rawValue }

    var title: String {
        switch self {
        case .budget: "Set a monthly budget"
        case .paymentMethod: "Add a payment method"
        case .firstStatement: "Review your first statement"
        case .billReminders: "Set up bill reminders"
        }
    }

    var systemImage: String {
        switch self {
        case .budget: "gauge.with.dots.needle.33percent"
        case .paymentMethod: "creditcard"
        case .firstStatement: "doc.text.magnifyingglass"
        case .billReminders: "bell.badge"
        }
    }
}

/// The goals, and the little list of things to set up. Kept with the other device preferences.
struct PersonalizationStore: @unchecked Sendable {
    static let goalsKey = "personalization.goals"
    static let guidanceKey = "personalization.guidance"
    static let declinedKey = "personalization.guidance.declined"

    enum Guidance: String, Sendable {
        /// Getting Started hasn't been used since there is a list, as after an update: Home stays as it was.
        case notStarted
        case shown
        /// For good.
        case dismissed
    }

    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var goals: Set<FinancialFocus> { FinancialFocus.decode(defaults.string(forKey: Self.goalsKey) ?? "") }
    var guidance: Guidance { defaults.string(forKey: Self.guidanceKey).flatMap(Guidance.init(rawValue:)) ?? .notStarted }
    var declined: Set<SetupTask> { Self.decode(defaults.string(forKey: Self.declinedKey) ?? "") }

    func setGoals(_ goals: Set<FinancialFocus>) { defaults.set(FinancialFocus.encode(goals), forKey: Self.goalsKey) }

    /// After Getting Started. A list that was dismissed never comes back by itself.
    func startGuidance() { if guidance == .notStarted { defaults.set(Guidance.shown.rawValue, forKey: Self.guidanceKey) } }
    func dismissGuidance() { defaults.set(Guidance.dismissed.rawValue, forKey: Self.guidanceKey) }
    func decline(_ task: SetupTask) { defaults.set(Self.encode(declined.union([task])), forKey: Self.declinedKey) }

    func reset() { for key in [Self.goalsKey, Self.guidanceKey, Self.declinedKey] { defaults.removeObject(forKey: key) } }

    static func encode(_ tasks: Set<SetupTask>) -> String { SetupTask.allCases.filter(tasks.contains).map(\.rawValue).joined(separator: ",") }
    static func decode(_ text: String) -> Set<SetupTask> { Set(text.split(separator: ",").compactMap { SetupTask(rawValue: String($0)) }) }

    /// What is left to suggest: not done, not turned down, and only while the list is wanted.
    static func open(guidance: Guidance, declined: Set<SetupTask>, done: Set<SetupTask>) -> [SetupTask] {
        guidance == .shown ? SetupTask.allCases.filter { !declined.contains($0) && !done.contains($0) } : []
    }
}
