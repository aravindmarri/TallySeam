import Foundation
import Observation
import SwiftData

/// The personal weekly goal for the Daily Review ring, kept in UserDefaults like other device
/// preferences. It holds a number of days only (no financial data) and, like all preferences, is not
/// part of backups.
enum TallyRingsPreferences {
    static let weeklyGoalKey = "tallyRings.weeklyGoal"
    /// Stored value meaning "no goal".
    static let noGoal = 0

    /// nil = no goal. A missing or out-of-range value reads as the default goal.
    static func weeklyGoal(_ defaults: UserDefaults = .standard) -> Int? {
        goal(fromStored: defaults.object(forKey: weeklyGoalKey) as? Int)
    }

    static func goal(fromStored stored: Int?) -> Int? {
        guard let stored else { return TallyRingsConfig.defaultWeeklyGoal }
        if stored == noGoal { return nil }
        return TallyRingsConfig.goalChoices.contains(stored) ? stored : TallyRingsConfig.defaultWeeklyGoal
    }
}

/// Reads what the rings need from the store: this week's Tally Daily states (one date-range fetch),
/// recent statements with their lines and the existence of their linked transactions, and the
/// monthly check-ins. Reads only, and never the whole transaction history.
@MainActor
enum TallyRingsLoader {
    static func input(context: ModelContext, dailyReviews: DailyReviewRepository, statementRepository: StatementRepository,
                      now: Date, calendar: Calendar, firstWeekday: Int, weeklyGoal: Int?, preferredCurrency: String,
                      config: TallyRingsConfig = TallyRingsConfig()) throws -> TallyRingsInput {
        let today = DayKey(now, calendar: calendar)
        let week = TallyRingsService.week(containing: today, firstWeekday: firstWeekday)
        let summaries = try dailyReviews.summaries(from: week.start, through: week.end, today: today, calendar: calendar)
        let states = summaries.mapValues(\.state)

        // Statements: few, read whole; lines only for statements in the window.
        let windowStart = today.adding(days: -(config.statementWindowDays - 1))
        let allStatements = try context.fetch(FetchDescriptor<ImportedStatement>())
        let recentIds = Set(allStatements.filter {
            let day = balanceDay($0, calendar: calendar)
            return day >= windowStart && day <= today
        }.map(\.id))
        let statementInputs = try self.statementInputs(allStatements, measuring: recentIds, context: context,
                                                       statementRepository: statementRepository, calendar: calendar)

        let checkIns = try context.fetch(FetchDescriptor<MonthlySnapshot>()).map {
            RingCheckInInput(month: $0.month, currencyCode: $0.currencyCode, recordedAt: $0.recordedAt)
        }
        return TallyRingsInput(today: today, firstWeekday: firstWeekday, weeklyGoal: weeklyGoal, trackingStart: try dailyReviews.firstReviewDay(),
                               weekStates: states, statements: statementInputs, checkIns: checkIns, preferredCurrency: preferredCurrency)
    }

    /// The day a statement's balance describes (period end, or import day without one).
    static func balanceDay(_ s: ImportedStatement, calendar: Calendar) -> DayKey {
        DayKey(s.periodEnd ?? s.importedAt, calendar: calendar)
    }

    /// Statement inputs with lines, linked-transaction checks and the balance verdict for the
    /// statements in `measuring`; the others get their date only (their lines aren't read). Shared by
    /// the Statements ring and Tally Achievements, so reconciliation is judged by one rule.
    static func statementInputs(_ statements: [ImportedStatement], measuring: Set<UUID>, context: ModelContext,
                                statementRepository: StatementRepository, calendar: Calendar) throws -> [RingStatementInput] {
        let accounts = Dictionary(try context.fetch(FetchDescriptor<FinancialAccount>()).map { ($0.id, $0.nickname) }, uniquingKeysWith: { a, _ in a })
        let measuredIds = Array(measuring)
        let lines = measuredIds.isEmpty ? []
            : try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate { measuredIds.contains($0.statementId) }))
        let linkedIds = Array(Set(lines.filter { $0.status == .matched || $0.status == .created }.compactMap(\.matchedTransactionId)))
        let existing = linkedIds.isEmpty ? Set<UUID>()
            : Set(try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { linkedIds.contains($0.id) })).map(\.id))
        let byStatement = Dictionary(grouping: lines, by: \.statementId)

        return statements.map { s -> RingStatementInput in
            let own = byStatement[s.id] ?? []
            let confirmed = own.filter { $0.status == .matched || $0.status == .created }
            // Statements that aren't measured only need their date, so their lines aren't read.
            let verdict = measuring.contains(s.id) ? StatementBalanceValidator.validate(statementRepository.balanceInput(s, lines: own)).verdict : .notEnoughInformation
            return RingStatementInput(
                id: s.id, displayName: accounts[s.accountId] ?? s.institutionName ?? "Statement", balanceDay: balanceDay(s, calendar: calendar),
                lineCount: own.count, openLineCount: own.filter { $0.status == .unmatched || $0.status == .suggested }.count,
                confirmedLineCount: confirmed.count, skippedLineCount: own.filter { $0.status == .skipped }.count,
                missingTransactionCount: confirmed.filter { $0.matchedTransactionId.map { !existing.contains($0) } ?? true }.count,
                balanceVerdict: verdict, hasOpeningAndClosingBalance: s.openingBalance != nil && s.closingBalance != nil,
                unreadLineCount: s.unreadLineCount)
        }
    }

    /// Statement-by-statement status for the Statements ring detail screen, newest first.
    static func statementStatuses(_ input: TallyRingsInput, config: TallyRingsConfig = TallyRingsConfig()) -> [RingStatementRow] {
        let start = input.today.adding(days: -(config.statementWindowDays - 1))
        return input.statements.filter { $0.balanceDay >= start && $0.balanceDay <= input.today }
            .sorted { $0.balanceDay > $1.balanceDay }
            .map { RingStatementRow(statement: $0, status: TallyRingsService.status(of: $0)) }
    }
}

/// Holds the latest ring snapshot. Recalculated only when its key changes (a save, a new day, a
/// different goal or week start), never on an ordinary redraw.
@MainActor
@Observable
final class TallyRingsModel {
    struct Key: Equatable {
        var generation: Int
        var day: DayKey
        var transactionCount: Int
        var weeklyGoal: Int?
        var firstWeekday: Int
        var preferredCurrency: String
    }

    private(set) var snapshot: TallyRingSnapshot?
    private(set) var input: TallyRingsInput?
    /// Bumped when a ring becomes complete during this session (drives one light haptic).
    private(set) var milestoneCount = 0
    private(set) var lastMilestone: TallyRingKind?
    var generation = 0
    private var lastKey: Key?

    func refresh(key: Key, makeInput: () -> TallyRingsInput?) {
        guard key != lastKey, let input = makeInput() else { return }
        lastKey = key
        let new = TallyRingsService.snapshot(input)
        let completed = TallyRingsService.newlyCompleted(from: snapshot, to: new)
        if let first = completed.first {
            lastMilestone = first
            milestoneCount += 1
        }
        self.input = input
        snapshot = new
    }

    /// A new weekly goal changes only the arithmetic, so the rings update at once without reading the
    /// store. Never a milestone: lowering a goal isn't an achievement.
    func updateGoal(_ goal: Int?) {
        guard var current = input else { return }
        current.weeklyGoal = goal
        input = current
        snapshot = TallyRingsService.snapshot(current)
        lastKey?.weeklyGoal = goal
    }
}
