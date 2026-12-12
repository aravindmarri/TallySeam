import Foundation
import SwiftData

/// A savings goal or emergency fund (schema 11.0.0, Momentum Phase 14).
///
/// Goals and their contributions are the user's own plan and progress notes. They are **not** transactions: income,
/// expenses, budgets, reports and reconciliation never read them, so recording a contribution never changes a total.
/// Money actually moved to a savings account is still recorded as a transfer, as before.
@Model
final class SavingsGoal {
    @Attribute(.unique) var id: UUID
    var title: String
    /// "goal" or "emergencyFund".
    var kindRaw: String
    var targetMinorUnits: Int64
    var currencyCode: String
    /// Optional date the user wants to reach it by.
    var targetDate: Date?
    var symbol: String
    var createdAt: Date
    var updatedAt: Date
    /// Set when the user archives a goal (reached or no longer wanted). Kept, with its contributions.
    var archivedAt: Date?

    init(record r: SavingsGoalRecord) {
        id = r.id
        title = r.title
        kindRaw = r.kind.rawValue
        targetMinorUnits = r.targetMinorUnits
        currencyCode = r.currencyCode
        targetDate = r.targetDate
        symbol = r.symbol
        createdAt = r.createdAt
        updatedAt = r.updatedAt
        archivedAt = r.archivedAt
    }

    var record: SavingsGoalRecord {
        SavingsGoalRecord(id: id, title: title, kind: SavingsGoalKind(rawValue: kindRaw) ?? .goal, targetMinorUnits: targetMinorUnits,
                          currencyCode: currencyCode, targetDate: targetDate, symbol: symbol, createdAt: createdAt, updatedAt: updatedAt,
                          archivedAt: archivedAt)
    }

    func apply(_ r: SavingsGoalRecord) {
        title = r.title
        kindRaw = r.kind.rawValue
        targetMinorUnits = r.targetMinorUnits
        currencyCode = r.currencyCode
        targetDate = r.targetDate
        symbol = r.symbol
        updatedAt = r.updatedAt
        archivedAt = r.archivedAt
    }
}

/// Money the user put toward (positive) or took from (negative) a goal, on a day (schema 11.0.0).
@Model
final class GoalContribution {
    @Attribute(.unique) var id: UUID
    var goalId: UUID
    var amountMinorUnits: Int64
    var date: Date
    var note: String
    var createdAt: Date

    init(record r: GoalContributionRecord) {
        id = r.id
        goalId = r.goalId
        amountMinorUnits = r.amountMinorUnits
        date = r.date
        note = r.note
        createdAt = r.createdAt
    }

    var record: GoalContributionRecord {
        GoalContributionRecord(id: id, goalId: goalId, amountMinorUnits: amountMinorUnits, date: date, note: note, createdAt: createdAt)
    }
}

enum SavingsGoalKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case goal, emergencyFund

    var id: String { rawValue }
    var title: String {
        switch self {
        case .goal: "Savings Goal"
        case .emergencyFund: "Emergency Fund"
        }
    }
}

struct SavingsGoalRecord: Codable, Hashable, Sendable, Identifiable {
    static let maximumTitleLength = 60
    static let maximumGoals = 200
    static let symbols = ["star.fill", "airplane", "house.fill", "car.fill", "graduationcap.fill", "gift.fill", "heart.fill",
                          "laptopcomputer", "cross.case.fill", "shield.lefthalf.filled", "leaf.fill", "banknote.fill"]

    var id: UUID
    var title: String
    var kind: SavingsGoalKind
    var targetMinorUnits: Int64
    var currencyCode: String
    var targetDate: Date?
    var symbol: String
    var createdAt: Date
    var updatedAt: Date
    var archivedAt: Date?

    init(id: UUID = UUID(), title: String, kind: SavingsGoalKind = .goal, targetMinorUnits: Int64, currencyCode: String, targetDate: Date? = nil,
         symbol: String = "star.fill", createdAt: Date, updatedAt: Date? = nil, archivedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.kind = kind
        self.targetMinorUnits = targetMinorUnits
        self.currencyCode = currencyCode
        self.targetDate = targetDate
        self.symbol = symbol
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.archivedAt = archivedAt
    }
}

struct GoalContributionRecord: Codable, Hashable, Sendable, Identifiable {
    static let maximumNoteLength = 120
    static let maximumContributions = 20_000

    var id: UUID
    var goalId: UUID
    /// Positive: put toward the goal. Negative: taken out.
    var amountMinorUnits: Int64
    var date: Date
    var note: String
    var createdAt: Date

    init(id: UUID = UUID(), goalId: UUID, amountMinorUnits: Int64, date: Date, note: String = "", createdAt: Date) {
        self.id = id
        self.goalId = goalId
        self.amountMinorUnits = amountMinorUnits
        self.date = date
        self.note = note
        self.createdAt = createdAt
    }
}

enum SavingsGoalError: Error, Equatable, LocalizedError {
    case missingTitle, titleTooLong, invalidTarget, invalidCurrency, invalidSymbol, invalidAmount, noteTooLong, tooMany, notFound
    case withdrawalTooLarge

    var errorDescription: String? {
        switch self {
        case .missingTitle: "Give the goal a name."
        case .titleTooLong: "Use a name of up to \(SavingsGoalRecord.maximumTitleLength) characters."
        case .invalidTarget: "Enter a target greater than zero."
        case .invalidCurrency: "Choose a currency."
        case .invalidSymbol: "Choose a symbol."
        case .invalidAmount: "Enter an amount other than zero."
        case .noteTooLong: "Use a note of up to \(GoalContributionRecord.maximumNoteLength) characters."
        case .tooMany: "You've reached the most TallySeam keeps here. Remove some you no longer need."
        case .notFound: "This goal no longer exists."
        case .withdrawalTooLarge: "You can't take out more than has been put toward this goal."
        }
    }
}

enum SavingsGoalRules {
    static func validate(_ g: SavingsGoalRecord) throws {
        let title = g.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw SavingsGoalError.missingTitle }
        guard title.count <= SavingsGoalRecord.maximumTitleLength else { throw SavingsGoalError.titleTooLong }
        guard g.targetMinorUnits > 0, g.targetMinorUnits <= CurrencyMath.maximumMinorUnits else { throw SavingsGoalError.invalidTarget }
        guard g.currencyCode.count == 3, g.currencyCode.allSatisfy({ $0.isASCII && $0.isUppercase }) else { throw SavingsGoalError.invalidCurrency }
        guard SavingsGoalRecord.symbols.contains(g.symbol) else { throw SavingsGoalError.invalidSymbol }
    }

    static func validate(_ c: GoalContributionRecord) throws {
        guard c.amountMinorUnits != 0, c.amountMinorUnits.magnitudeClamped <= CurrencyMath.maximumMinorUnits else {
            throw SavingsGoalError.invalidAmount
        }
        guard c.note.count <= GoalContributionRecord.maximumNoteLength else { throw SavingsGoalError.noteTooLong }
    }
}
