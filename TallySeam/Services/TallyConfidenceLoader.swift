import Foundation
import Observation
import SwiftData

/// Turns stored models into a `TallyConfidenceInput`. Reads only; never writes or caches anything to disk.
/// Statement balance verdicts come from the existing `StatementBalanceValidator`, with lines grouped
/// once per statement so the cost stays linear in the number of lines.
@MainActor
enum TallyConfidenceLoader {
    static func input(period: DateRange, today: Date, calendar: Calendar, currencyCode: String,
                      records: [TransactionRecord], lines: [StatementTransaction], statements: [ImportedStatement],
                      financialAccounts: [FinancialAccount], paymentMethods: [PaymentMethod],
                      pendingReceiptCount: Int, latestCheckIn: Date?, statementRepository: StatementRepository,
                      dismissedDuplicatePairs: Set<String> = []) -> TallyConfidenceInput {
        let linesByStatement = Dictionary(grouping: lines, by: \.statementId)
        let accountNames = Dictionary(financialAccounts.map { ($0.id, $0.nickname) }, uniquingKeysWith: { a, _ in a })

        let confidenceStatements = statements.map { s in
            let verdict = StatementBalanceValidator.validate(statementRepository.balanceInput(s, lines: linesByStatement[s.id] ?? [])).verdict
            return ConfidenceStatement(id: s.id, accountId: s.accountId, periodStart: s.periodStart, periodEnd: s.periodEnd,
                                       importedAt: s.importedAt, balanceVerdict: verdict,
                                       displayName: accountNames[s.accountId] ?? s.institutionName ?? "Statement")
        }
        let confidenceLines = lines.map {
            ConfidenceStatementLine(id: $0.id, statementId: $0.statementId, transactionDate: $0.transactionDate, status: $0.status,
                                    matchedTransactionId: $0.matchedTransactionId, isPending: $0.isPending)
        }
        let active = paymentMethods.filter(\.isActive)
        let accounts = active.filter { TallyConfidenceConfig.statementAccountTypes.contains($0.type) }.map { pm in
            ConfidenceAccount(paymentMethodId: pm.id, name: pm.name, type: pm.type,
                              financialAccountIds: Set(financialAccounts.filter { $0.linkedPaymentMethodId == pm.id }.map(\.id)))
        }
        return TallyConfidenceInput(period: period, today: today, calendar: calendar, currencyCode: currencyCode, transactions: records,
                                    statementLines: confidenceLines, statements: confidenceStatements, accounts: accounts,
                                    hasPaymentMethods: !paymentMethods.isEmpty, pendingReceiptCount: pendingReceiptCount,
                                    latestCheckIn: latestCheckIn, dismissedDuplicatePairs: dismissedDuplicatePairs)
    }

    /// Fetches everything from a context. Used by tests and anywhere outside a view with queries.
    static func input(context: ModelContext, period: DateRange, today: Date, calendar: Calendar, currencyCode: String,
                      dismissedDuplicatePairs: Set<String> = []) throws -> TallyConfidenceInput {
        let pending = ReceiptReviewStatus.pending.rawValue
        let snapshots = try context.fetch(FetchDescriptor<MonthlySnapshot>())
        return input(period: period, today: today, calendar: calendar, currencyCode: currencyCode,
                     records: try context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record),
                     lines: try context.fetch(FetchDescriptor<StatementTransaction>()),
                     statements: try context.fetch(FetchDescriptor<ImportedStatement>()),
                     financialAccounts: try context.fetch(FetchDescriptor<FinancialAccount>()),
                     paymentMethods: try context.fetch(FetchDescriptor<PaymentMethod>()),
                     pendingReceiptCount: try context.fetchCount(FetchDescriptor<Receipt>(predicate: #Predicate { $0.reviewStatusRaw == pending })),
                     latestCheckIn: snapshots.map(\.recordedAt).max(),
                     statementRepository: StatementRepository(context: context), dismissedDuplicatePairs: dismissedDuplicatePairs)
    }
}

/// Holds the latest report for Home. It is recalculated only when its key changes: a save to the
/// database (any edit, import, delete or backup restore), a different period, currency or day. It is
/// never recalculated during an ordinary redraw.
@MainActor
@Observable
final class TallyConfidenceModel {
    struct Key: Hashable {
        var generation: Int
        /// The whole period: a year and its January begin on the same day.
        var period: DateRange
        var currencyCode: String
        var day: Date
        var transactionCount: Int
        var lineCount: Int
    }

    private(set) var report: TallyConfidenceReport?
    private(set) var lastKey: Key?
    /// Bumped on every database save.
    var generation = 0
    let service: TallyConfidenceService

    init(service: TallyConfidenceService = TallyConfidenceService()) {
        self.service = service
    }

    /// `makeInput` returns nil when the data couldn't be read; the previous report is then kept and
    /// the next change tries again.
    func refresh(key: Key, makeInput: () -> TallyConfidenceInput?) {
        guard key != lastKey else { return }
        guard let input = makeInput() else { return }
        report = DiagnosticsService.shared.measure(.calculation) { service.evaluate(input) }
        lastKey = key
    }
}
