import Foundation

/// Everything the balance checks need, decoupled from SwiftData. Amounts are minor units; header
/// totals may be printed with either sign, so their magnitude is used.
struct StatementBalanceInput: Equatable, Sendable {
    struct Line: Equatable, Sendable {
        var amountMinorUnits: Int64
        var direction: StatementDirection
        var runningBalance: Int64?
        var page: Int
        var line: Int
        var isPending: Bool
    }

    var isCreditCard: Bool
    var currencyCode: String
    var openingBalance: Int64?
    var closingBalance: Int64?
    var totalDeposits: Int64?
    var totalWithdrawals: Int64?
    var totalPaymentsAndCredits: Int64?
    var totalPurchases: Int64?
    var totalFees: Int64?
    var totalInterest: Int64?
    var lines: [Line]
    var unreadLineCount: Int
}

enum BalanceCheckResult: Equatable, Sendable {
    case balanced
    /// Expected minus what the statement shows.
    case difference(Int64)
    case notAvailable(String)

    var isBalanced: Bool { self == .balanced }
    var isDifference: Bool { if case .difference = self { true } else { false } }
}

struct BalanceCheck: Identifiable, Equatable, Sendable {
    var id: String
    var title: String
    var result: BalanceCheckResult
    var expected: Int64?
    var actual: Int64?
    /// What a difference probably means.
    var hint: String?
}

/// A running balance that doesn't follow from the previous one: a row is probably missing above
/// it, or an amount was misread.
struct RunningBalanceBreak: Equatable, Sendable {
    var page: Int
    var line: Int
    var expected: Int64
    var printed: Int64
}

enum BalanceVerdict: Equatable, Sendable {
    /// The transactions read add up to the closing balance and nothing contradicts it.
    case verified
    /// At least one check shows a difference.
    case differences
    /// The statement doesn't give enough to prove the balance (for example no opening balance), or
    /// some lines couldn't be read.
    case notEnoughInformation

    var displayName: String {
        switch self {
        case .verified: "Balance verified"
        case .differences: "Differences found"
        case .notEnoughInformation: "Balance not proven"
        }
    }
}

struct StatementBalanceReport: Equatable, Sendable {
    var checks: [BalanceCheck]
    var runningBalanceBreaks: [RunningBalanceBreak]
    var verdict: BalanceVerdict
    /// Plain-language explanation of the verdict.
    var explanation: String
}

/// Deterministic statement arithmetic.
/// Bank: opening + deposits − withdrawals = closing.
/// Card: previous balance + purchases + fees + interest − payments and credits = new balance.
/// Pending lines are left out of the sums, as statements don't include them in balances.
enum StatementBalanceValidator {
    static let tooLargeMessage = "The amounts are too large to check."

    /// Thrown inside a check whose arithmetic doesn't fit in Int64. The check then says it can't be
    /// done, instead of trapping or showing a clamped figure that could look balanced.
    private struct Overflow: Error {}

    /// `sum(plus) - sum(minus)`, throwing on overflow.
    private static func total(_ plus: [Int64], minus: [Int64] = []) throws -> Int64 {
        var t: Int64 = 0
        for v in plus {
            let (r, o) = t.addingReportingOverflow(v)
            if o { throw Overflow() }
            t = r
        }
        for v in minus {
            let (r, o) = t.subtractingReportingOverflow(v)
            if o { throw Overflow() }
            t = r
        }
        return t
    }

    /// A sum computed up front: nil there means it overflowed.
    private static func need(_ v: Int64?) throws -> Int64 {
        guard let v else { throw Overflow() }
        return v
    }

    static func validate(_ s: StatementBalanceInput) -> StatementBalanceReport {
        let posted = s.lines.filter { !$0.isPending }
        // nil when the sum doesn't fit in Int64 (only possible with corrupt or crafted data).
        let moneyIn = try? total(posted.filter { $0.direction == .moneyIn }.map(\.amountMinorUnits))
        let moneyOut = try? total(posted.filter { $0.direction == .moneyOut }.map(\.amountMinorUnits))
        // Header totals may be printed with either sign; Int64.min is read as Int64.max rather than trapping.
        func mag(_ v: Int64?) -> Int64 { (v ?? 0).magnitudeClamped }
        var checks: [BalanceCheck] = []

        /// `figures` gives nil for a figure the statement doesn't show, and throws when the arithmetic overflows.
        func compare(_ id: String, _ title: String, missing: String, hint: String,
                     _ figures: () throws -> (expected: Int64?, actual: Int64?)) {
            let pair: (expected: Int64?, actual: Int64?)
            do { pair = try figures() } catch {
                checks.append(BalanceCheck(id: id, title: title, result: .notAvailable(tooLargeMessage), expected: nil, actual: nil))
                return
            }
            guard let expected = pair.expected, let actual = pair.actual else {
                checks.append(BalanceCheck(id: id, title: title, result: .notAvailable(missing), expected: pair.expected, actual: pair.actual))
                return
            }
            let (diff, overflow) = expected.subtractingReportingOverflow(actual)
            guard !overflow else {
                checks.append(BalanceCheck(id: id, title: title, result: .notAvailable(tooLargeMessage), expected: expected, actual: actual))
                return
            }
            checks.append(BalanceCheck(id: id, title: title, result: diff == 0 ? .balanced : .difference(diff),
                                       expected: expected, actual: actual, hint: diff == 0 ? nil : hint))
        }

        if s.isCreditCard {
            // 1. Read transactions → new balance.
            compare("lines", "Transactions read add up to the new balance",
                    missing: "The previous or new balance wasn't found on the statement.",
                    hint: "A transaction may be missing from what was read, or an amount was misread.") {
                guard let o = s.openingBalance else { return (nil, s.closingBalance) }
                let expected = try total([o, need(moneyOut)], minus: [need(moneyIn)])
                return (expected, s.closingBalance)
            }
            // 2. The statement's own summary.
            compare("summary", "Statement summary adds up",
                    missing: "The summary totals weren't all found.",
                    hint: "A summary figure was probably misread. Check it against the statement.") {
                guard let o = s.openingBalance, let p = s.totalPurchases, let c = s.totalPaymentsAndCredits else { return (nil, s.closingBalance) }
                let expected = try total([o, mag(p), mag(s.totalFees), mag(s.totalInterest)], minus: [mag(c)])
                return (expected, s.closingBalance)
            }
            // 3. Totals read vs printed totals.
            compare("out", "Charges read match the statement",
                    missing: "The purchases total wasn't found.", hint: "Charges read differ from the printed total.") {
                guard let p = s.totalPurchases else { return (nil, moneyOut) }
                let expected = try total([mag(p), mag(s.totalFees), mag(s.totalInterest)])
                let actual = try need(moneyOut)
                return (expected, actual)
            }
            compare("in", "Payments and credits read match the statement",
                    missing: "The payments total wasn't found.", hint: "Payments read differ from the printed total.") {
                guard let c = s.totalPaymentsAndCredits else { return (nil, moneyIn) }
                let actual = try need(moneyIn)
                return (mag(c), actual)
            }
        } else {
            compare("lines", "Transactions read add up to the closing balance",
                    missing: "The opening or closing balance wasn't found on the statement.",
                    hint: "A transaction may be missing from what was read, or an amount was misread.") {
                guard let o = s.openingBalance else { return (nil, s.closingBalance) }
                let expected = try total([o, need(moneyIn)], minus: [need(moneyOut)])
                return (expected, s.closingBalance)
            }
            compare("summary", "Statement summary adds up",
                    missing: "The deposit and withdrawal totals weren't both found.",
                    hint: "A summary figure was probably misread. Check it against the statement.") {
                guard let o = s.openingBalance, let d = s.totalDeposits, let w = s.totalWithdrawals else { return (nil, s.closingBalance) }
                let expected = try total([o, mag(d)], minus: [mag(w)])
                return (expected, s.closingBalance)
            }
            compare("in", "Deposits read match the statement",
                    missing: "The deposits total wasn't found.", hint: "Deposits read differ from the printed total.") {
                guard let d = s.totalDeposits else { return (nil, moneyIn) }
                let actual = try need(moneyIn)
                return (mag(d), actual)
            }
            compare("out", "Withdrawals read match the statement",
                    missing: "The withdrawals total wasn't found.", hint: "Withdrawals read differ from the printed total.") {
                guard let w = s.totalWithdrawals else { return (nil, moneyOut) }
                let actual = try need(moneyOut)
                return (mag(w), actual)
            }
        }

        let breaks = s.isCreditCard ? [] : runningBalanceBreaks(posted, opening: s.openingBalance)

        let main = checks.first { $0.id == "lines" }?.result
        let verdict: BalanceVerdict
        let explanation: String
        if checks.contains(where: { $0.result.isDifference }) || !breaks.isEmpty {
            verdict = .differences
            explanation = breaks.first.map { "The running balance stops adding up at page \($0.page), line \($0.line). A row may be missing just above it, or an amount was misread." }
                ?? "The figures don't add up. See the checks below for where the difference is."
        } else if s.unreadLineCount > 0 {
            verdict = .notEnoughInformation
            explanation = "\(s.unreadLineCount.counted("part")) of the statement couldn't be read, so the balance can't be proven."
        } else if main?.isBalanced == true {
            verdict = .verified
            explanation = "The transactions read add up exactly to the statement's balance."
        } else {
            verdict = .notEnoughInformation
            explanation = "The statement doesn't show enough figures (opening and closing balance) to prove the balance."
        }
        return StatementBalanceReport(checks: checks, runningBalanceBreaks: breaks, verdict: verdict, explanation: explanation)
    }

    /// Walks the lines in order; whenever a line prints a running balance, it must equal the last
    /// known balance plus everything since. Lines without a balance are carried forward.
    static func runningBalanceBreaks(_ lines: [StatementBalanceInput.Line], opening: Int64?) -> [RunningBalanceBreak] {
        var running = opening
        var breaks: [RunningBalanceBreak] = []
        for l in lines.sorted(by: { ($0.page, $0.line) < ($1.page, $1.line) }) {
            if let r = running {
                let (next, overflow) = l.direction == .moneyIn ? r.addingReportingOverflow(l.amountMinorUnits)
                                                               : r.subtractingReportingOverflow(l.amountMinorUnits)
                // Unknown until the next printed balance, rather than a wrong figure.
                running = overflow ? nil : next
            }
            if let printed = l.runningBalance {
                if let r = running, r != printed { breaks.append(RunningBalanceBreak(page: l.page, line: l.line, expected: r, printed: printed)) }
                running = printed
            }
        }
        return breaks
    }
}

// MARK: - Verified spending

/// How much of a month's spending is backed by a confirmed statement line.
struct SpendingCoverage: Equatable, Sendable {
    var verifiedMinorUnits: Int64
    var unverifiedMinorUnits: Int64
    var verifiedCount: Int
    var unverifiedCount: Int
    var totalMinorUnits: Int64 { verifiedMinorUnits.addingClamped(unverifiedMinorUnits) }
    /// 0–100, rounded down so it never overstates coverage. Worked out in Decimal, so a huge
    /// stored amount can't overflow the multiplication.
    var percentVerified: Int {
        guard totalMinorUnits > 0 else { return 0 }
        var ratio = Decimal(max(0, verifiedMinorUnits)) * 100 / Decimal(totalMinorUnits)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &ratio, 0, .down)
        return NSDecimalNumber(decimal: rounded).intValue
    }
}

enum ReconciliationSummaryService {
    /// Uses the same rules as every other total (reporting month, refunds subtract, transfers and
    /// other currencies excluded), split by whether a confirmed statement line backs the expense.
    static func coverage(records: [TransactionRecord], verifiedIds: Set<UUID>, range: DateRange, currencyCode: String,
                         calendar: Calendar) -> SpendingCoverage {
        var c = SpendingCoverage(verifiedMinorUnits: 0, unverifiedMinorUnits: 0, verifiedCount: 0, unverifiedCount: 0)
        for r in records where r.transactionType == .expense && r.currencyCode == currencyCode && range.contains(r.reportingDate(in: calendar)) {
            let v = r.isRefund ? Int64(0).subtractingClamped(r.amountMinorUnits) : r.amountMinorUnits
            if verifiedIds.contains(r.id) { c.verifiedMinorUnits = c.verifiedMinorUnits.addingClamped(v); c.verifiedCount += 1 }
            else { c.unverifiedMinorUnits = c.unverifiedMinorUnits.addingClamped(v); c.unverifiedCount += 1 }
        }
        return c
    }
}
