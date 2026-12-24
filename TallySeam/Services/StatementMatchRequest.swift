import Foundation
import SwiftData

/// Everything that decides how the lines of one statement are matched, as plain values. Nothing here belongs to a screen or to
/// one actor, so the same request gives the same results wherever it runs.
struct StatementMatchRequest: Sendable {
    /// How many other possible transactions are kept beside the suggested one.
    static let alternatives = 2

    var lines: [StatementLineInput]
    /// nil while the account isn't in the database yet: then none of its lines are.
    var accountId: UUID?
    var account: ReconciliationAccount
    var statementId: UUID
    var config: ReconciliationConfig
    var calendar: Calendar
    /// The most suggestions refused for any one of the lines. Refused ones are dropped later, so that many more are needed.
    var mostRejected = 0

    /// Reads the transactions that can match and compares them. `eachStep` gets the part that is done, from 0 to 1, and can
    /// stop the work by throwing. The context is only read.
    func results(in context: ModelContext, eachStep: (Double) throws -> Void = { _ in }) throws -> [LineReconciliation] {
        guard !lines.isEmpty else { return [] }
        // Only transactions near the statement's dates and in its currency can match.
        let margin = config.window.rawValue + config.extendedSearchDays + 1
        let dates = lines.flatMap { [$0.transactionDate] + ($0.postingDate.map { [$0] } ?? []) }
        let low = calendar.date(byAdding: .day, value: -margin, to: dates.min() ?? .now) ?? .distantPast
        let high = calendar.date(byAdding: .day, value: margin, to: dates.max() ?? .now) ?? .distantFuture
        var existing: [TransactionRecord] = []
        for currency in Set(lines.map(\.currencyCode)) {
            existing += try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
                $0.transactionDate >= low && $0.transactionDate <= high && $0.currencyCode == currency
            })).map(\.record)
        }
        try eachStep(0.2)
        let blocked = try StatementRepository.blockedTransactionIds(forAccount: accountId, excludingStatement: statementId, in: context)
        let aliases = Dictionary(try context.fetch(FetchDescriptor<MerchantAlias>()).map { ($0.aliasKey, $0.merchantKey) }, uniquingKeysWith: { a, _ in a })
        try eachStep(0.3)
        let total = Double(lines.count)
        return try StatementReconciliationService(config: config, calendar: calendar)
            .reconcile(lines: lines, existing: existing, account: account, alreadyMatched: blocked, learnedAliases: aliases,
                       detailLimit: 1 + Self.alternatives + mostRejected) { number in
                if number % 16 == 0 { try eachStep(0.3 + 0.7 * Double(number) / total) }
            }
    }

    /// The same away from the main actor, in a context of its own. It sees what is saved, which is everything: each change in
    /// TallySeam is one save. Throws `CancellationError` when the task that waits for it is cancelled.
    func resultsInBackground(_ container: ModelContainer, progress: @escaping @Sendable (Double) -> Void) async throws -> [LineReconciliation] {
        let work = Task.detached(priority: .userInitiated) {
            let context = ModelContext(container)
            context.autosaveEnabled = false
            return try results(in: context) {
                try Task.checkCancellation()
                progress($0)
            }
        }
        let found = try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        try Task.checkCancellation()
        return found
    }
}
