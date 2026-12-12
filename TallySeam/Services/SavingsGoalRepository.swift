import Foundation
import SwiftData

/// Savings goals and their contributions (schema 11.0.0, Momentum Phase 14). Never a transaction: nothing that totals
/// income or spending reads them.
@MainActor
final class SavingsGoalRepository {
    private let context: ModelContext

    init(context: ModelContext) { self.context = context }

    func goals() throws -> [SavingsGoalRecord] {
        try context.fetch(FetchDescriptor<SavingsGoal>(sortBy: [SortDescriptor(\.createdAt)])).map(\.record)
    }

    func contributions(goalId: UUID? = nil) throws -> [GoalContributionRecord] {
        let descriptor: FetchDescriptor<GoalContribution>
        if let goalId {
            descriptor = FetchDescriptor(predicate: #Predicate { $0.goalId == goalId }, sortBy: [SortDescriptor(\.date)])
        } else {
            descriptor = FetchDescriptor(sortBy: [SortDescriptor(\.date)])
        }
        return try context.fetch(descriptor).map(\.record)
    }

    /// Adds or updates a goal after checking it. The title is trimmed.
    @discardableResult
    func save(_ goal: SavingsGoalRecord, now: Date) throws -> SavingsGoalRecord {
        var g = goal
        g.title = g.title.trimmingCharacters(in: .whitespacesAndNewlines)
        g.updatedAt = now
        try SavingsGoalRules.validate(g)
        let id = g.id
        if let existing = try context.fetch(FetchDescriptor<SavingsGoal>(predicate: #Predicate { $0.id == id })).first {
            g.createdAt = existing.createdAt
            existing.apply(g)
        } else {
            guard try context.fetchCount(FetchDescriptor<SavingsGoal>()) < SavingsGoalRecord.maximumGoals else { throw SavingsGoalError.tooMany }
            g.createdAt = now
            context.insert(SavingsGoal(record: g))
        }
        try commit()
        return g
    }

    func setArchived(_ archived: Bool, goalId: UUID, now: Date) throws {
        guard let goal = try context.fetch(FetchDescriptor<SavingsGoal>(predicate: #Predicate { $0.id == goalId })).first else {
            throw SavingsGoalError.notFound
        }
        goal.archivedAt = archived ? now : nil
        goal.updatedAt = now
        try commit()
    }

    /// Deletes a goal and its contributions together.
    func delete(goalId: UUID) throws {
        guard let goal = try context.fetch(FetchDescriptor<SavingsGoal>(predicate: #Predicate { $0.id == goalId })).first else {
            throw SavingsGoalError.notFound
        }
        for c in try context.fetch(FetchDescriptor<GoalContribution>(predicate: #Predicate { $0.goalId == goalId })) { context.delete(c) }
        context.delete(goal)
        try commit()
    }

    /// Records money put toward (positive) or taken from (negative) a goal. A withdrawal can't take the goal below zero.
    @discardableResult
    func addContribution(_ contribution: GoalContributionRecord, now: Date) throws -> GoalContributionRecord {
        var c = contribution
        c.note = c.note.trimmingCharacters(in: .whitespacesAndNewlines)
        c.createdAt = now
        try SavingsGoalRules.validate(c)
        let goalId = c.goalId
        guard try context.fetchCount(FetchDescriptor<SavingsGoal>(predicate: #Predicate { $0.id == goalId })) == 1 else {
            throw SavingsGoalError.notFound
        }
        guard try context.fetchCount(FetchDescriptor<GoalContribution>()) < GoalContributionRecord.maximumContributions else {
            throw SavingsGoalError.tooMany
        }
        if c.amountMinorUnits < 0 {
            let saved = try contributions(goalId: goalId).map(\.amountMinorUnits).clampedSum()
            guard saved.addingClamped(c.amountMinorUnits) >= 0 else { throw SavingsGoalError.withdrawalTooLarge }
        }
        context.insert(GoalContribution(record: c))
        try commit()
        return c
    }

    func deleteContribution(id: UUID) throws {
        guard let c = try context.fetch(FetchDescriptor<GoalContribution>(predicate: #Predicate { $0.id == id })).first else {
            throw SavingsGoalError.notFound
        }
        context.delete(c)
        try commit()
    }

    private func commit() throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}

// MARK: Backup

/// The optional `goals` section of a backup (schema 11.0.0). An older build skips it and loses only goals, so the
/// payload version stays 1.
struct BackupGoalData: Codable, Equatable, Sendable {
    var goals: [SavingsGoalRecord] = []
    var contributions: [GoalContributionRecord] = []

    var isEmpty: Bool { goals.isEmpty && contributions.isEmpty }

    @MainActor
    static func make(from context: ModelContext) throws -> BackupGoalData {
        let repo = SavingsGoalRepository(context: context)
        return BackupGoalData(goals: try repo.goals(), contributions: try repo.contributions())
    }

    /// Rejects anything the app could never have written.
    func validate() throws {
        guard goals.count <= SavingsGoalRecord.maximumGoals, contributions.count <= GoalContributionRecord.maximumContributions,
              Set(goals.map(\.id)).count == goals.count, Set(contributions.map(\.id)).count == contributions.count else {
            throw BackupError.invalidContents
        }
        let goalIds = Set(goals.map(\.id))
        do {
            for g in goals { try SavingsGoalRules.validate(g) }
            for c in contributions {
                try SavingsGoalRules.validate(c)
                guard goalIds.contains(c.goalId) else { throw BackupError.invalidContents }
            }
        } catch {
            throw BackupError.invalidContents
        }
    }

    /// Adds goals and contributions this iPhone doesn't have. Never creates, changes or deletes a transaction.
    @MainActor
    func restore(into context: ModelContext) throws -> (goals: Int, contributions: Int, skipped: Int) {
        let existingGoals = Set(try context.fetch(FetchDescriptor<SavingsGoal>()).map(\.id))
        let existingContributions = Set(try context.fetch(FetchDescriptor<GoalContribution>()).map(\.id))
        var goalCount = existingGoals.count
        var contributionCount = existingContributions.count
        var addedGoals = Set<UUID>()
        var skipped = 0
        for g in goals where !existingGoals.contains(g.id) {
            guard goalCount < SavingsGoalRecord.maximumGoals else { skipped += 1; continue }
            var copy = g
            copy.title = copy.title.trimmingCharacters(in: .whitespacesAndNewlines)
            context.insert(SavingsGoal(record: copy))
            addedGoals.insert(g.id)
            goalCount += 1
        }
        let knownGoals = existingGoals.union(addedGoals)
        var addedContributions = 0
        for c in contributions where !existingContributions.contains(c.id) {
            guard knownGoals.contains(c.goalId), contributionCount < GoalContributionRecord.maximumContributions else { skipped += 1; continue }
            context.insert(GoalContribution(record: c))
            contributionCount += 1
            addedContributions += 1
        }
        return (addedGoals.count, addedContributions, skipped)
    }
}
