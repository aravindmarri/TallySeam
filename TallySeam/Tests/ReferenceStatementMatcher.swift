import Foundation
@testable import TallySeam

/// The matcher of version 2.4 and earlier, word for word: every line is compared with every transaction near its dates. It is
/// here only so that the faster one can be held to exactly the same results. Do not improve it.
struct ReferenceStatementMatcher: Sendable {
    var config = ReconciliationConfig()
    var calendar: Calendar = .current

    func reconcile(lines: [StatementLineInput], existing: [TransactionRecord], account: ReconciliationAccount,
                   alreadyMatched: Set<UUID> = [], learnedAliases: [String: String] = [:]) -> [LineReconciliation] {
        // Work out each day number and merchant key once, then compare a line only with transactions
        // dated near it (binary search), so long statements and long histories stay fast.
        let reference = calendar.startOfDay(for: Date(timeIntervalSince1970: 0))
        func dayNumber(_ d: Date) -> Int { calendar.dateComponents([.day], from: reference, to: calendar.startOfDay(for: d)).day ?? 0 }
        let pool = existing.filter { !alreadyMatched.contains($0.id) }
            .map { (day: dayNumber($0.transactionDate), record: $0) }
            .sorted { $0.day < $1.day }
        let poolDays = pool.map(\.day)
        // The same merchants come back month after month, so each spelling is worked out once.
        var keys: [String: String] = [:]
        func key(_ name: String) -> String {
            if let known = keys[name] { return known }
            let key = StatementMerchantNormalizer.normalize(name, learnedAliases: learnedAliases)
            keys[name] = key
            return key
        }
        var transactionKeys: [UUID: [String]] = [:]
        for t in pool.map(\.record) { transactionKeys[t.id] = [t.merchant, t.title].compactMap { $0 }.map(key) }
        func lowerBound(_ value: Int) -> Int {
            var lo = 0, hi = poolDays.count
            while lo < hi { let mid = (lo + hi) / 2; if poolDays[mid] < value { lo = mid + 1 } else { hi = mid } }
            return lo
        }
        let reach = config.window.rawValue + config.extendedSearchDays
        var all: [UUID: [MatchCandidate]] = [:]
        for line in lines {
            let lineDays = ([line.transactionDate] + (line.postingDate.map { [$0] } ?? [])).map(dayNumber)
            let start = lowerBound((lineDays.min() ?? 0) - reach), end = lowerBound((lineDays.max() ?? 0) + reach + 1)
            let lineKey = StatementMerchantNormalizer.normalize(line.description, learnedAliases: learnedAliases)
            all[line.id] = pool[start..<end].compactMap {
                let day = $0.day
                return candidate(line: line, transaction: $0.record, account: account, aliases: learnedAliases,
                                 lineKey: lineKey, transactionKeys: transactionKeys[$0.record.id], dayDifferences: lineDays.map { $0 - day })
            }
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                if abs(a.dateDifferenceDays) != abs(b.dateDifferenceDays) { return abs(a.dateDifferenceDays) < abs(b.dateDifferenceDays) }
                return a.transactionId.uuidString > b.transactionId.uuidString
            }
        }

        // Assign best-first across the whole statement so one transaction is never suggested for two
        // lines (two identical coffees stay two separate purchases).
        var taken = Set<UUID>()
        var suggestion: [UUID: MatchCandidate] = [:]
        let ranked = all.flatMap { lineId, cs in cs.map { (lineId, $0) } }
            .sorted { a, b in
                if a.1.score != b.1.score { return a.1.score > b.1.score }
                if abs(a.1.dateDifferenceDays) != abs(b.1.dateDifferenceDays) { return abs(a.1.dateDifferenceDays) < abs(b.1.dateDifferenceDays) }
                return (a.0.uuidString, a.1.transactionId.uuidString) < (b.0.uuidString, b.1.transactionId.uuidString)
            }
        for (lineId, c) in ranked where suggestion[lineId] == nil && !taken.contains(c.transactionId) {
            suggestion[lineId] = c
            taken.insert(c.transactionId)
        }

        return lines.map { line in
            let cs = all[line.id] ?? []
            let chosen = suggestion[line.id]
            let ambiguous: Bool = {
                guard let chosen else { return false }
                // A close runner-up that isn't already suggested for another line.
                return cs.contains { $0.transactionId != chosen.transactionId && chosen.score - $0.score <= config.ambiguityMargin
                    && !taken.contains($0.transactionId) }
            }()
            var note: String?
            if chosen == nil {
                note = cs.isEmpty ? "No transaction in the app matches this line." : "The likely matches are already suggested for other lines."
            }
            return LineReconciliation(lineId: line.id, candidates: cs, suggestion: chosen, isAmbiguous: ambiguous, note: note)
        }
    }

    /// Scores one pair, or nil when a hard rule rules it out.
    func candidate(line: StatementLineInput, transaction t: TransactionRecord, account: ReconciliationAccount,
                   aliases: [String: String] = [:], lineKey precomputedLineKey: String? = nil,
                   transactionKeys precomputedKeys: [String]? = nil, dayDifferences precomputedDays: [Int]? = nil) -> MatchCandidate? {
        guard t.currencyCode == line.currencyCode else { return nil }
        guard let directionReason = directionCompatibility(line: line, transaction: t, account: account) else { return nil }

        // An amount that is too different rules most pairs out, and costs less to compare than two calendar dates.
        let diff = line.amountMinorUnits.subtractingClamped(t.amountMinorUnits)
        let ratio = Double(abs(diff)) / Double(max(line.amountMinorUnits, t.amountMinorUnits, 1))
        guard ratio <= config.maximumAmountDifference else { return nil }

        // Date: calendar days, preferring the transaction date, also trying the posting date.
        let diffs = precomputedDays
            ?? ([line.transactionDate] + (line.postingDate.map { [$0] } ?? [])).map { calendarDays(from: t.transactionDate, to: $0) }
        let dayDiff = diffs.min { abs($0) < abs($1) } ?? 0
        let window = config.window.rawValue
        guard abs(dayDiff) <= window + config.extendedSearchDays else { return nil }
        let inWindow = abs(dayDiff) <= window
        let dateScore = !inWindow ? 0 : window == 0 ? 1 : 1 - Double(abs(dayDiff)) / Double(window + 1)

        // Amount: exact is best; small differences (tips, adjustments) need review.
        let amountScore = diff == 0 ? 1 : max(0, 0.6 * (1 - ratio / config.maximumAmountDifference))

        // Merchant.
        let lineKey = precomputedLineKey ?? StatementMerchantNormalizer.normalize(line.description, learnedAliases: aliases)
        let names = precomputedKeys ?? [t.merchant, t.title].compactMap { $0 }.map { StatementMerchantNormalizer.normalize($0, learnedAliases: aliases) }
        let merchant = names.map { StatementMerchantNormalizer.similarity(lineKey, $0) }.max() ?? 0

        // Account / payment method.
        let accountScore: Double, accountReason: String
        let methods = [t.paymentMethodId, t.transferDestinationPaymentMethodId].compactMap { $0 }
        if let pm = account.paymentMethodId, methods.contains(pm) {
            accountScore = 1; accountReason = "Recorded on \(account.displayName)"
        } else if methods.isEmpty || account.paymentMethodId == nil {
            accountScore = 0.5; accountReason = "No payment method to compare"
        } else {
            accountScore = 0; accountReason = "Recorded on a different payment method"
        }

        let raw = config.amountWeight * amountScore + config.merchantWeight * merchant + config.dateWeight * dateScore + config.accountWeight * accountScore
        let score = Int((raw * 100).rounded())
        // Strong needs an exact amount, a date inside the window AND a matching merchant or account:
        // amount and date alone are never enough.
        let strength: MatchStrength
        if score >= ReconciliationConfig.strongScore, diff == 0, inWindow, merchant >= 0.6 || accountScore == 1 {
            strength = .strong
        } else if score >= ReconciliationConfig.possibleScore {
            strength = .possible
        } else if score >= ReconciliationConfig.weakScore {
            strength = .weak
        } else {
            return nil
        }

        // The words are written only for a pair that is offered. Most pairs aren't, and formatting money takes longest.
        var reasons: [String] = []
        if inWindow {
            reasons.append(dayDiff == 0 ? "Same date" : "\(abs(dayDiff)) day\(abs(dayDiff) == 1 ? "" : "s") apart (within ± \(window))"
                           + (line.postingDate != nil && diffs.count > 1 && abs(diffs[1]) < abs(diffs[0]) ? ", using the posting date" : ""))
        } else {
            reasons.append("\(abs(dayDiff)) days apart: outside your ± \(window)-day window, so confidence is lower")
        }
        if diff == 0 {
            reasons.append("Same amount")
        } else {
            let shown = CurrencyMath.format(abs(diff), currencyCode: line.currencyCode)
            reasons.append(diff > 0 ? "Statement is \(shown) more: a tip or adjusted charge? Review before confirming"
                                    : "Statement is \(shown) less: a partial or adjusted charge? Review before confirming")
        }
        if merchant >= 0.99 { reasons.append("Same merchant (\(lineKey))") }
        else if merchant >= 0.6 { reasons.append("Similar merchant names") }
        else { reasons.append("Merchant names differ") }
        reasons.append(accountReason)
        reasons.append(directionReason)
        return MatchCandidate(transactionId: t.id, score: score, strength: strength, reasons: reasons, dateDifferenceDays: dayDiff,
                              amountDifferenceMinorUnits: diff, merchantSimilarity: Int((merchant * 100).rounded()))
    }

    /// Which existing transaction types a statement line may correspond to. Returns the reason, or
    /// nil when the direction rules it out. Card repayments and transfers match transfers only, so
    /// a repayment is never matched to (or counted as) a purchase.
    func directionCompatibility(line: StatementLineInput, transaction t: TransactionRecord, account: ReconciliationAccount) -> String? {
        let isTransferLine = line.kind == .cardPayment || line.kind == .transfer || line.kind == .cashWithdrawal
        switch (line.direction, t.transactionType) {
        case (.moneyOut, .expense) where !t.isRefund && !isTransferLine:
            return "Money out matches an expense"
        case (.moneyIn, .income) where !t.isRefund && !isTransferLine:
            return "Money in matches income"
        case (.moneyIn, .expense) where t.isRefund:
            return "Credit matches a refund"
        case (.moneyOut, .transfer):
            // Leaving this account: the transfer's source should be this account (or unknown).
            if let pm = account.paymentMethodId, let from = t.paymentMethodId, from != pm { return nil }
            return "Money out matches a transfer from this account"
        case (.moneyIn, .transfer):
            if let pm = account.paymentMethodId, let to = t.transferDestinationPaymentMethodId, to != pm { return nil }
            return account.isCreditCard ? "Card payment matches a transfer to this card" : "Money in matches a transfer to this account"
        default:
            return nil
        }
    }

    /// Whole calendar days between two dates in the user's calendar (not elapsed hours).
    func calendarDays(from a: Date, to b: Date) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: b)).day ?? 0
    }
}
