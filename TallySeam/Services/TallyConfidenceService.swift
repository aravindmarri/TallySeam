import Foundation

// Tally Confidence (Momentum Phase 1).
//
// Answers "how much of what I've recorded have I reviewed and reconciled?" from records already on
// the device. It is NOT a credit score, a financial health rating, or a claim that every real-world
// transaction has been recorded. It never looks at how much someone earns, owes, spends or saves:
// only at whether their records are complete and backed by their own statements.
//
// Everything here is pure and deterministic: value inputs in, value report out. No SwiftData, no
// clock reads, no randomness, no model calls. Nothing is stored; the report is derived each time.
// See docs/MOMENTUM.md for the formula and its limits.

// MARK: - Inputs

/// One imported statement line, reduced to what review needs.
struct ConfidenceStatementLine: Equatable, Sendable {
    var id: UUID
    var statementId: UUID
    var transactionDate: Date
    var status: StatementLineStatus
    var matchedTransactionId: UUID?
    var isPending: Bool
}

/// One imported statement with its balance verdict, worked out by `StatementBalanceValidator`
/// (never re-implemented here).
struct ConfidenceStatement: Equatable, Sendable {
    var id: UUID
    /// The `FinancialAccount` the statement belongs to.
    var accountId: UUID
    var periodStart: Date?
    var periodEnd: Date?
    var importedAt: Date
    var balanceVerdict: BalanceVerdict
    var displayName: String

    /// The date the statement's balance describes: the period end, or the import date when the
    /// statement didn't print one.
    var balanceDate: Date { periodEnd ?? importedAt }
}

/// An active payment method that statements can be imported for, with the statement accounts linked to it.
struct ConfidenceAccount: Equatable, Sendable {
    var paymentMethodId: UUID
    var name: String
    var type: PaymentMethodType
    var financialAccountIds: Set<UUID>
}

struct TallyConfidenceInput: Sendable {
    /// The reporting period shown on Home (start-inclusive, end-exclusive).
    var period: DateRange
    /// Today, for "how recently was this balance confirmed". Passed in so results are reproducible.
    var today: Date
    var calendar: Calendar
    /// The reporting currency. Amounts in other currencies are never added to it.
    var currencyCode: String
    /// All transactions. Only those whose reporting date falls in `period` are measured.
    var transactions: [TransactionRecord]
    var statementLines: [ConfidenceStatementLine]
    var statements: [ConfidenceStatement]
    /// Active payment methods of the types statements exist for (bank and card accounts).
    var accounts: [ConfidenceAccount]
    /// True when the user has set up any payment method at all (cash included). Only used to show how
    /// many records have no account chosen; an account is optional and never affects completeness.
    var hasPaymentMethods: Bool
    /// Receipts still waiting for review: saved for later in the Financial Inbox (Phase 5), or older data.
    var pendingReceiptCount: Int
    /// When the latest monthly balance check-in was recorded, if ever.
    var latestCheckIn: Date?
    /// Possible-duplicate pairs the user marked "Not a duplicate" in the Financial Inbox. They are no
    /// longer counted as outstanding. Never used to change or delete a transaction.
    var dismissedDuplicatePairs: Set<String> = []
}

struct TallyConfidenceConfig: Equatable, Sendable {
    /// Fewer records than this in the period is "not enough to measure", never a percentage.
    var minimumRecords = 3
    /// A statement balance confirmed more than this many days ago counts as due for an update.
    /// Statements are usually monthly and arrive a few days after the period ends.
    var balanceFreshnessDays = 45
    var maximumRecommendations = 3
    /// Payment method types that statements are imported for.
    static let statementAccountTypes: Set<PaymentMethodType> = [.debitCard, .creditCard, .bankTransfer]
}

// MARK: - Results

enum ConfidenceIndicatorKind: String, CaseIterable, Identifiable, Sendable {
    case recordDetails, statementReconciliation, accountBalances
    // Future phases add kinds here (daily check-in consistency, Financial Inbox completion,
    // catch-up progress, budget review, savings goal review) with their own builder below.
    var id: String { rawValue }
}

/// A measurement, or the reason there isn't one. Only `.measured` takes part in the overall figure.
enum ConfidenceMeasure: Equatable, Sendable {
    case measured(numerator: Int, denominator: Int)
    /// Applies, but there isn't enough yet to say anything meaningful.
    case insufficient(String)
    /// Doesn't apply to this person's records (for example, no statements imported).
    case notApplicable(String)

    /// 0–100, rounded down so it never overstates. 100 only when numerator == denominator.
    var percent: Int? { basisPoints.map { $0 / 100 } }

    /// 0–10,000, rounded down.
    var basisPoints: Int? {
        guard case let .measured(n, d) = self, d > 0 else { return nil }
        let clamped = Int64(min(max(n, 0), d))
        return Int(clamped * 10_000 / Int64(d))
    }

    var isMeasured: Bool { basisPoints != nil }

    var reason: String? {
        switch self {
        case .measured: nil
        case .insufficient(let r), .notApplicable(let r): r
        }
    }
}

struct ConfidenceIndicator: Identifiable, Equatable, Sendable {
    var kind: ConfidenceIndicatorKind
    var title: String
    var systemImage: String
    var measure: ConfidenceMeasure
    /// What is counted on top, in words.
    var numeratorLabel: String
    /// What is counted underneath, in words.
    var denominatorLabel: String
    var explanation: String
    var id: ConfidenceIndicatorKind { kind }
}

struct RecordReviewDetails: Equatable, Sendable {
    /// Transactions whose reporting date is in the period.
    var totalRecords = 0
    /// Records with every detail they need (see `TallyConfidenceService.missingDetails`).
    var completeRecords = 0
    var missingCategory = 0
    var invalidAmount = 0
    /// Records with no payment method chosen, while payment methods exist. Shown for information only:
    /// the editor treats the account as optional ("Not specified"), so it never makes a record incomplete.
    var withoutAccount = 0
    /// Confirmed against, or added from, a statement line. Evidence from a statement, not a bank check.
    var statementSupported = 0
    /// Everything else: entered by hand, from a receipt or CSV, and not yet confirmed by a statement.
    var notStatementSupported: Int { max(0, totalRecords - statementSupported) }
    var pendingReceipts = 0
    /// Records that share a day, amount, currency and similar name with another record.
    var possibleDuplicates = 0
}

struct StatementAttention: Identifiable, Equatable, Sendable {
    var statementId: UUID
    var displayName: String
    var openLines: Int
    var brokenLinks: Int
    var verdict: BalanceVerdict
    var id: UUID { statementId }
}

struct StatementReconciliationDetails: Equatable, Sendable {
    var hasAnyStatements = false
    /// Posted lines dated in the period. Pending lines are left out, as statements leave them out of balances.
    var linesInPeriod = 0
    var pendingLinesExcluded = 0
    /// Confirmed against an existing transaction, or added as a new one.
    var confirmedLines = 0
    /// Left out on purpose by the user.
    var skippedLines = 0
    /// Not yet decided (no match, or a suggestion waiting).
    var openLines = 0
    /// Confirmed lines whose transaction has since been deleted.
    var brokenLinks = 0
    var resolvedLines: Int { confirmedLines + skippedLines }
    /// Statements whose period overlaps the reporting period, by balance verdict.
    var statementsInPeriod = 0
    var balanceVerified = 0
    var balanceDifferences = 0
    var balanceUnproven = 0
    /// Recorded spending in the reporting currency backed by a statement line, from
    /// `ReconciliationSummaryService.coverage`. Of recorded spending only, not of all real spending.
    var spending = SpendingCoverage(verifiedMinorUnits: 0, unverifiedMinorUnits: 0, verifiedCount: 0, unverifiedCount: 0)
    /// Expenses in the period in other currencies, left out of `spending`.
    var otherCurrencyExpenses = 0
    /// Every statement (any period) with something to do, most urgent first.
    var needingAttention: [StatementAttention] = []

    /// nil when there is no positive recorded spending to compare against.
    var spendingPercent: Int? { spending.totalMinorUnits > 0 ? spending.percentVerified : nil }
}

enum AccountBalanceState: Equatable, Sendable {
    /// The latest statement's balance adds up and is recent.
    case confirmed(Date)
    /// The latest statement is recent but its balance has differences or isn't proven.
    case needsReview(Date, BalanceVerdict)
    /// The latest statement is older than the freshness window.
    case stale(Date)
    /// No statement imported for this account yet. Listed, never counted against the user.
    case noStatement
}

struct AccountBalanceStatus: Identifiable, Equatable, Sendable {
    var paymentMethodId: UUID
    var name: String
    var state: AccountBalanceState
    var latestStatementId: UUID?
    var hasOpenLines: Bool
    var id: UUID { paymentMethodId }
}

struct AccountBalanceDetails: Equatable, Sendable {
    var accounts: [AccountBalanceStatus] = []
    /// The most recent date any account's balance was confirmed by a statement.
    var latestConfirmedDate: Date?
    /// The latest monthly check-in. It covers all accounts together, so it is shown on its own
    /// and never assigned to one account.
    var latestCheckIn: Date?

    var tracked: [AccountBalanceStatus] { accounts.filter { $0.state != .noStatement } }
    var confirmedCount: Int { accounts.filter { if case .confirmed = $0.state { true } else { false } }.count }
}

/// The overall figure: the plain average of the indicators that could be measured.
struct ConfidenceAggregate: Equatable, Sendable {
    /// 0–100, rounded down.
    var percent: Int
    var basedOn: [ConfidenceIndicatorKind]
    var possibleCount: Int
}

enum ConfidenceDestination: Hashable, Sendable {
    case statement(UUID)
    case reconciliationOverview
    case importStatements
    case transactions
    case receiptScanner
    /// The Financial Inbox (Phase 5): receipts saved for later and possible duplicates are reviewed there.
    case financialInbox
}

enum ConfidenceRecommendationKind: String, CaseIterable, Sendable {
    // Declared in priority order.
    case resolveBalanceDifference, recheckDeletedMatches, reviewStatementLines, finishReceiptReview
    case completeRecordDetails, updateAccountBalance, checkPossibleDuplicates, importFirstStatement

    var priority: Int { Self.allCases.firstIndex(of: self) ?? Int.max }
}

struct ConfidenceRecommendation: Identifiable, Equatable, Sendable {
    var kind: ConfidenceRecommendationKind
    var title: String
    var detail: String
    var systemImage: String
    var destination: ConfidenceDestination
    var id: ConfidenceRecommendationKind { kind }
}

enum ConfidenceState: Equatable, Sendable {
    /// Nothing recorded yet.
    case newUser
    /// Some records, but too few to measure anything.
    case notEnoughData
    /// Something specific needs a look (a balance difference, open statement lines, a broken match).
    case attentionNeeded
    case inProgress
    /// Every measured indicator is complete and nothing is outstanding. This describes the records in
    /// TallySeam only; it never means every real-world transaction was recorded.
    case allReviewed
}

struct TallyConfidenceReport: Equatable, Sendable {
    var period: DateRange
    var currencyCode: String
    var state: ConfidenceState
    var aggregate: ConfidenceAggregate?
    var indicators: [ConfidenceIndicator]
    var records: RecordReviewDetails
    var statements: StatementReconciliationDetails
    var balances: AccountBalanceDetails
    /// At most `maximumRecommendations`, most important first.
    var recommendations: [ConfidenceRecommendation]
    /// Items that need a decision: open and broken statement lines, records missing details,
    /// receipts waiting, balance differences, possible duplicates.
    var outstandingCount: Int

    func indicator(_ kind: ConfidenceIndicatorKind) -> ConfidenceIndicator? { indicators.first { $0.kind == kind } }
}

// MARK: - Service

struct TallyConfidenceService: Sendable {
    var config = TallyConfidenceConfig()

    func evaluate(_ input: TallyConfidenceInput) -> TallyConfidenceReport {
        let cal = input.calendar
        let inPeriod = input.transactions.filter { input.period.contains($0.reportingDate(in: cal)) }
        let existingIds = Set(input.transactions.map(\.id))

        let statementDetails = statementReconciliation(input, existingIds: existingIds, periodRecords: inPeriod)
        let supportedIds = confirmedTransactionIds(input.statementLines, existingIds: existingIds)
        let recordDetails = recordReview(inPeriod, supportedIds: supportedIds, input: input)
        let balanceDetails = accountBalances(input)

        let indicators = [
            recordIndicator(recordDetails, hasAnyRecords: !input.transactions.isEmpty),
            statementIndicator(statementDetails),
            balanceIndicator(balanceDetails, hasAnyStatements: statementDetails.hasAnyStatements, hasAccounts: !input.accounts.isEmpty),
        ]
        let aggregate = Self.aggregate(indicators)
        let recommendations = self.recommendations(records: recordDetails, statements: statementDetails, balances: balanceDetails,
                                                   hasAnyRecords: !input.transactions.isEmpty)

        let openStatementItems: Int = statementDetails.needingAttention.reduce(0) { $0 + $1.openLines + $1.brokenLinks }
        let differenceCount: Int = statementDetails.needingAttention.filter { $0.verdict == .differences }.count
        let incompleteRecords: Int = recordDetails.totalRecords - recordDetails.completeRecords
        var outstanding = openStatementItems + differenceCount + incompleteRecords
        outstanding += recordDetails.pendingReceipts + recordDetails.possibleDuplicates

        let state: ConfidenceState
        let attention = statementDetails.needingAttention.contains { $0.openLines > 0 || $0.brokenLinks > 0 || $0.verdict == .differences }
        if input.transactions.isEmpty && input.statements.isEmpty {
            state = .newUser
        } else if attention {
            state = .attentionNeeded
        } else if aggregate == nil {
            state = .notEnoughData
        } else if aggregate?.percent == 100 && outstanding == 0 {
            state = .allReviewed
        } else {
            state = .inProgress
        }

        return TallyConfidenceReport(period: input.period, currencyCode: input.currencyCode, state: state, aggregate: aggregate,
                                     indicators: indicators, records: recordDetails, statements: statementDetails,
                                     balances: balanceDetails, recommendations: recommendations, outstandingCount: outstanding)
    }

    // MARK: Record details

    enum MissingDetail: Equatable, Sendable { case category, amount }

    /// What a record still needs, following the editor's own rules:
    /// - every record needs a positive amount within the money limit and a three-letter currency;
    /// - income and expenses (refunds and reversals included) need a category;
    /// - transfers and adjustments have no category, so they never need one.
    /// A payment method is optional in the editor ("Not specified"), so it is never required here.
    static func missingDetails(_ r: TransactionRecord) -> [MissingDetail] {
        var missing: [MissingDetail] = []
        if r.amountMinorUnits <= 0 || !CurrencyMath.isWithinLimit(r.amountMinorUnits) || r.currencyCode.count != 3 {
            missing.append(.amount)
        }
        if r.transactionType.categoryKind != nil && r.categoryId == nil { missing.append(.category) }
        return missing
    }

    /// No account chosen while payment methods exist (both accounts, for a transfer). Information only.
    static func lacksAccount(_ r: TransactionRecord, hasPaymentMethods: Bool) -> Bool {
        guard hasPaymentMethods else { return false }
        switch r.transactionType {
        case .transfer: return r.paymentMethodId == nil || r.transferDestinationPaymentMethodId == nil
        case .income, .expense, .adjustment: return r.paymentMethodId == nil
        }
    }

    private func recordReview(_ records: [TransactionRecord], supportedIds: Set<UUID>, input: TallyConfidenceInput) -> RecordReviewDetails {
        var d = RecordReviewDetails()
        d.totalRecords = records.count
        d.pendingReceipts = max(0, input.pendingReceiptCount)
        for r in records {
            let missing = Self.missingDetails(r)
            if missing.isEmpty { d.completeRecords += 1 }
            if missing.contains(.category) { d.missingCategory += 1 }
            if missing.contains(.amount) { d.invalidAmount += 1 }
            if Self.lacksAccount(r, hasPaymentMethods: input.hasPaymentMethods) { d.withoutAccount += 1 }
            if supportedIds.contains(r.id) { d.statementSupported += 1 }
        }
        d.possibleDuplicates = Self.possibleDuplicates(records, supportedIds: supportedIds, calendar: input.calendar,
                                                       dismissed: input.dismissedDuplicatePairs).count
        return d
    }

    /// Expenses that look like the same purchase recorded twice, using `DuplicateDetectionService`'s
    /// rule (same amount, same day, overlapping name). Records are first grouped by day, amount and
    /// currency, so the check stays linear for large histories. Two records that are each confirmed
    /// by their own statement line are separate purchases and are not flagged.
    ///
    /// Phase 5: this now uses the Financial Inbox's `DuplicatePairFinder`, so Home and the inbox
    /// agree. That adds two safeguards Quick Capture already had (a refund never pairs with a
    /// purchase; two different known payment methods are two payments) and leaves out pairs the user
    /// marked "Not a duplicate". It changes only the outstanding count and the recommendation, never
    /// a percentage.
    static func possibleDuplicates(_ records: [TransactionRecord], supportedIds: Set<UUID>, calendar: Calendar,
                                   dismissed: Set<String> = []) -> Set<UUID> {
        var flagged = Set<UUID>()
        for p in DuplicatePairFinder.pairs(records, supportedIds: supportedIds, calendar: calendar) where !dismissed.contains(p.key) {
            flagged.insert(p.first.id)
            flagged.insert(p.second.id)
        }
        return flagged
    }

    private func recordIndicator(_ d: RecordReviewDetails, hasAnyRecords: Bool) -> ConfidenceIndicator {
        let measure: ConfidenceMeasure
        if d.totalRecords == 0 {
            measure = hasAnyRecords ? .notApplicable("No transactions in this period.") : .insufficient("No transactions recorded yet.")
        } else if d.totalRecords < config.minimumRecords {
            measure = .insufficient("Add at least \(config.minimumRecords) transactions in this period to see this.")
        } else {
            measure = .measured(numerator: d.completeRecords, denominator: d.totalRecords)
        }
        return ConfidenceIndicator(
            kind: .recordDetails, title: "Records complete", systemImage: "list.bullet.clipboard", measure: measure,
            numeratorLabel: "transactions with a valid amount and, for income and expenses, a category", denominatorLabel: "transactions in this period",
            explanation: "A transaction is complete when it has a valid amount and, if it's income or an expense (refunds included), a category. Transfers and adjustments don't need a category, and the account is optional. Complete means the details are filled in; it doesn't mean the transaction was checked against a statement or a bank.")
    }

    // MARK: Statement reconciliation

    /// Transactions backed by a confirmed or created statement line that still exists.
    private func confirmedTransactionIds(_ lines: [ConfidenceStatementLine], existingIds: Set<UUID>) -> Set<UUID> {
        Set(lines.filter { $0.status == .matched || $0.status == .created }.compactMap(\.matchedTransactionId).filter { existingIds.contains($0) })
    }

    private func statementReconciliation(_ input: TallyConfidenceInput, existingIds: Set<UUID>,
                                         periodRecords: [TransactionRecord]) -> StatementReconciliationDetails {
        var d = StatementReconciliationDetails()
        d.hasAnyStatements = !input.statements.isEmpty

        func isBroken(_ l: ConfidenceStatementLine) -> Bool {
            (l.status == .matched || l.status == .created) && !(l.matchedTransactionId.map { existingIds.contains($0) } ?? false)
        }

        for l in input.statementLines where input.period.contains(l.transactionDate) {
            if l.isPending { d.pendingLinesExcluded += 1; continue }
            d.linesInPeriod += 1
            switch l.status {
            case .unmatched, .suggested: d.openLines += 1
            case .skipped: d.skippedLines += 1
            case .matched, .created:
                if isBroken(l) { d.brokenLinks += 1 } else { d.confirmedLines += 1 }
            }
        }

        for s in input.statements where overlaps(s, input.period) {
            d.statementsInPeriod += 1
            switch s.balanceVerdict {
            case .verified: d.balanceVerified += 1
            case .differences: d.balanceDifferences += 1
            case .notEnoughInformation: d.balanceUnproven += 1
            }
        }

        // Same rules as Home and the Reconciliation screen: reporting month, refunds subtract,
        // transfers and other currencies left out.
        let supported = confirmedTransactionIds(input.statementLines, existingIds: existingIds)
        d.spending = ReconciliationSummaryService.coverage(records: periodRecords, verifiedIds: supported, range: input.period,
                                                           currencyCode: input.currencyCode, calendar: input.calendar)
        d.otherCurrencyExpenses = periodRecords.filter { $0.transactionType == .expense && $0.currencyCode != input.currencyCode }.count

        // What needs doing, across all statements: open lines don't stop mattering when the month changes.
        var open: [UUID: Int] = [:], broken: [UUID: Int] = [:]
        for l in input.statementLines where !l.isPending {
            if l.status == .unmatched || l.status == .suggested { open[l.statementId, default: 0] += 1 }
            else if isBroken(l) { broken[l.statementId, default: 0] += 1 }
        }
        d.needingAttention = input.statements.compactMap { (s: ConfidenceStatement) -> StatementAttention? in
            let o = open[s.id] ?? 0, b = broken[s.id] ?? 0
            guard o > 0 || b > 0 || s.balanceVerdict == .differences else { return nil }
            return StatementAttention(statementId: s.id, displayName: s.displayName, openLines: o, brokenLinks: b, verdict: s.balanceVerdict)
        }
        .sorted { (x: StatementAttention, y: StatementAttention) -> Bool in
            let a = (x.verdict == .differences ? 0 : 1, -(x.brokenLinks + x.openLines), x.displayName, x.statementId.uuidString)
            let b = (y.verdict == .differences ? 0 : 1, -(y.brokenLinks + y.openLines), y.displayName, y.statementId.uuidString)
            return a < b
        }
        return d
    }

    private func overlaps(_ s: ConfidenceStatement, _ period: DateRange) -> Bool {
        guard let start = s.periodStart, let end = s.periodEnd else { return period.contains(s.balanceDate) }
        return start < period.end && end >= period.start
    }

    private func statementIndicator(_ d: StatementReconciliationDetails) -> ConfidenceIndicator {
        let measure: ConfidenceMeasure
        if !d.hasAnyStatements {
            measure = .notApplicable("No statements imported. That's fine: everything else still works.")
        } else if d.linesInPeriod == 0 {
            measure = .notApplicable("No imported statement lines are dated in this period.")
        } else {
            measure = .measured(numerator: d.resolvedLines, denominator: d.linesInPeriod)
        }
        return ConfidenceIndicator(
            kind: .statementReconciliation, title: "Statement lines reviewed", systemImage: "doc.text.magnifyingglass", measure: measure,
            numeratorLabel: "statement lines confirmed, added or skipped", denominatorLabel: "posted statement lines dated in this period",
            explanation: "Each line on an imported statement is reviewed once you confirm it against a transaction, add it as a new one, or skip it. A confirmed line whose transaction was later deleted counts as open again. This is separate from whether the statement's balance adds up.")
    }

    // MARK: Account balances

    private func accountBalances(_ input: TallyConfidenceInput) -> AccountBalanceDetails {
        var d = AccountBalanceDetails()
        d.latestCheckIn = input.latestCheckIn
        let byAccount = Dictionary(grouping: input.statements, by: \.accountId)
        var openByStatement = Set<UUID>()
        for l in input.statementLines where !l.isPending && (l.status == .unmatched || l.status == .suggested) {
            openByStatement.insert(l.statementId)
        }
        let cal = input.calendar
        let today = cal.startOfDay(for: input.today)

        d.accounts = input.accounts.map { (a: ConfidenceAccount) -> AccountBalanceStatus in
            let statements = a.financialAccountIds.flatMap { byAccount[$0] ?? [] }
            guard let latest = statements.max(by: { ($0.balanceDate, $0.id.uuidString) < ($1.balanceDate, $1.id.uuidString) }) else {
                return AccountBalanceStatus(paymentMethodId: a.paymentMethodId, name: a.name, state: .noStatement, latestStatementId: nil, hasOpenLines: false)
            }
            let age = cal.dateComponents([.day], from: cal.startOfDay(for: latest.balanceDate), to: today).day ?? 0
            let state: AccountBalanceState
            if age > config.balanceFreshnessDays {
                state = .stale(latest.balanceDate)
            } else if latest.balanceVerdict == .verified {
                state = .confirmed(latest.balanceDate)
            } else {
                state = .needsReview(latest.balanceDate, latest.balanceVerdict)
            }
            return AccountBalanceStatus(paymentMethodId: a.paymentMethodId, name: a.name, state: state, latestStatementId: latest.id,
                                        hasOpenLines: openByStatement.contains(latest.id))
        }
        .sorted { ($0.name.lowercased(), $0.paymentMethodId.uuidString) < ($1.name.lowercased(), $1.paymentMethodId.uuidString) }

        d.latestConfirmedDate = input.accounts.flatMap { a in a.financialAccountIds.flatMap { byAccount[$0] ?? [] } }
            .filter { $0.balanceVerdict == .verified }.map(\.balanceDate).max()
        return d
    }

    private func balanceIndicator(_ d: AccountBalanceDetails, hasAnyStatements: Bool, hasAccounts: Bool) -> ConfidenceIndicator {
        let measure: ConfidenceMeasure
        let tracked = d.tracked
        if !hasAccounts {
            measure = .notApplicable("No bank or card accounts added.")
        } else if !hasAnyStatements || tracked.isEmpty {
            measure = .notApplicable("Import a statement for an account to confirm its balance.")
        } else {
            measure = .measured(numerator: d.confirmedCount, denominator: tracked.count)
        }
        return ConfidenceIndicator(
            kind: .accountBalances, title: "Recent statements add up", systemImage: "building.columns", measure: measure,
            numeratorLabel: "accounts whose latest statement adds up to its printed balance and ended in the last \(config.balanceFreshnessDays) days",
            denominatorLabel: "bank and card accounts with at least one imported statement",
            explanation: "This checks the statement, not your current balance: the transactions read from an account's latest statement must add up exactly to the balance printed on it, and the statement must be recent. Anything after the statement date isn't covered. Accounts you've never imported a statement for are listed but not counted. Your monthly check-in covers all accounts together, so it isn't assigned to any one account.")
    }

    // MARK: Aggregate

    /// The plain average of measured indicators, rounded down. nil when none can be measured, so
    /// an empty or tiny history never shows a score, and never 100%.
    static func aggregate(_ indicators: [ConfidenceIndicator]) -> ConfidenceAggregate? {
        let measured = indicators.compactMap { i in i.measure.basisPoints.map { (i.kind, $0) } }
        guard !measured.isEmpty else { return nil }
        let mean = measured.reduce(0) { $0 + $1.1 } / measured.count
        return ConfidenceAggregate(percent: mean / 100, basedOn: measured.map(\.0), possibleCount: indicators.count)
    }

    // MARK: Recommendations

    private func recommendations(records: RecordReviewDetails, statements: StatementReconciliationDetails,
                                 balances: AccountBalanceDetails, hasAnyRecords: Bool) -> [ConfidenceRecommendation] {
        var result: [ConfidenceRecommendation] = []
        let attention = statements.needingAttention

        let differences = attention.filter { $0.verdict == .differences }
        if let first = differences.first {
            result.append(ConfidenceRecommendation(
                kind: .resolveBalanceDifference,
                title: differences.count == 1 ? "Check a balance difference" : "Check \(differences.count) balance differences",
                detail: differences.count == 1 ? "\(first.displayName): the figures don't add up yet." : "Some statements' figures don't add up yet.",
                systemImage: "exclamationmark.triangle",
                destination: differences.count == 1 ? .statement(first.statementId) : .reconciliationOverview))
        }

        let broken = attention.reduce(0) { $0 + $1.brokenLinks }
        if broken > 0, let first = attention.first(where: { $0.brokenLinks > 0 }) {
            let single = attention.filter { $0.brokenLinks > 0 }.count == 1
            result.append(ConfidenceRecommendation(
                kind: .recheckDeletedMatches,
                title: broken == 1 ? "Re-check 1 statement line" : "Re-check \(broken) statement lines",
                detail: "The transaction it was matched to was deleted.",
                systemImage: "link.badge.plus",
                destination: single ? .statement(first.statementId) : .reconciliationOverview))
        }

        let open = attention.reduce(0) { $0 + $1.openLines }
        if open > 0, let first = attention.first(where: { $0.openLines > 0 }) {
            let single = attention.filter { $0.openLines > 0 }.count == 1
            result.append(ConfidenceRecommendation(
                kind: .reviewStatementLines,
                title: open == 1 ? "Review 1 statement line" : "Review \(open) statement lines",
                detail: "Match each to a transaction, add it, or skip it.",
                systemImage: "doc.text.magnifyingglass",
                destination: single ? .statement(first.statementId) : .reconciliationOverview))
        }

        if records.pendingReceipts > 0 {
            result.append(ConfidenceRecommendation(
                kind: .finishReceiptReview,
                title: records.pendingReceipts == 1 ? "Finish 1 receipt review" : "Finish \(records.pendingReceipts) receipt reviews",
                detail: "Check the amount and date that were read.",
                systemImage: "doc.viewfinder", destination: .financialInbox))
        }

        let incomplete = records.totalRecords - records.completeRecords
        if incomplete > 0 {
            result.append(ConfidenceRecommendation(
                kind: .completeRecordDetails,
                title: incomplete == 1 ? "Add details to 1 transaction" : "Add details to \(incomplete) transactions",
                detail: Self.missingDetailText(records),
                systemImage: "square.and.pencil", destination: .transactions))
        }

        // Only accounts with nothing else open: reviewing what's already imported comes first, so
        // "import a newer statement" never competes with "finish the one you have".
        let due = balances.accounts.filter { a in
            guard !a.hasOpenLines else { return false }
            if case .stale = a.state { return true }
            return false
        }
        if let first = due.first {
            result.append(ConfidenceRecommendation(
                kind: .updateAccountBalance,
                title: due.count == 1 ? "Import a recent statement for \(first.name)" : "Import recent statements for \(due.count) accounts",
                detail: "So its latest statement balance can be checked.",
                systemImage: "arrow.down.doc", destination: .importStatements))
        }

        if records.possibleDuplicates > 0 {
            result.append(ConfidenceRecommendation(
                kind: .checkPossibleDuplicates,
                title: "Check \(records.possibleDuplicates) possible duplicates",
                detail: "Same amount, same day, similar name. They may both be right.",
                systemImage: "square.on.square", destination: .financialInbox))
        }

        if !statements.hasAnyStatements && hasAnyRecords && !balances.accounts.isEmpty {
            result.append(ConfidenceRecommendation(
                kind: .importFirstStatement, title: "Import a statement",
                detail: "Optional. It lets you confirm transactions and balances.",
                systemImage: "doc.badge.plus", destination: .importStatements))
        }

        // One per kind by construction; sort by priority so the order never depends on input order.
        return Array(result.sorted { $0.kind.priority < $1.kind.priority }.prefix(config.maximumRecommendations))
    }

    private static func missingDetailText(_ r: RecordReviewDetails) -> String {
        var parts: [String] = []
        if r.missingCategory > 0 { parts.append("a category") }
        if r.invalidAmount > 0 { parts.append("an amount") }
        switch parts.count {
        case 0: return "Some details are missing."
        case 1: return "Missing \(parts[0])."
        default: return "Missing " + parts.dropLast().joined(separator: ", ") + " or " + (parts.last ?? "") + "."
        }
    }
}
