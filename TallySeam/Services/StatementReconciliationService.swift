import Foundation

// MARK: - Merchant normalization

/// Turns statement descriptions into a comparable merchant key:
/// "WAL-MART STORE #2456" → "walmart", "SQ *BLUE BOTTLE 1234 OAKLAND CA" → "blue bottle",
/// "PURCHASE AUTHORIZED ON 10/04 STARBUCKS STORE 1234 SEATTLE WA" → "starbucks".
enum StatementMerchantNormalizer {
    /// Payment processor and bank wording that comes before the merchant name.
    static let prefixes = [
        "purchase authorized on", "recurring payment authorized on", "pos purchase", "pos debit", "pos", "debit card purchase",
        "checkcard", "check card", "card purchase", "visa purchase", "dbt crd", "pmnt sent", "sq", "tst", "sp", "pp",
        "paypal", "py", "ach debit", "ach credit", "ach", "recurring", "purchase", "online", "web", "ppd", "ccd",
    ]
    /// Words that don't identify the merchant.
    static let noise: Set<String> = [
        "store", "stores", "supercenter", "super", "center", "market", "inc", "llc", "co", "corp", "the", "com", "www", "us",
        "usa", "pos", "card", "purchase", "debit", "credit", "payment", "online", "on", "at",
    ]
    /// US state and territory codes, removed from the end ("SEATTLE WA").
    static let states: Set<String> = [
        "al", "ak", "az", "ar", "ca", "co", "ct", "de", "fl", "ga", "hi", "id", "il", "in", "ia", "ks", "ky", "la", "me", "md",
        "ma", "mi", "mn", "ms", "mo", "mt", "ne", "nv", "nh", "nj", "nm", "ny", "nc", "nd", "oh", "ok", "or", "pa", "ri", "sc",
        "sd", "tn", "tx", "ut", "vt", "va", "wa", "wv", "wi", "wy", "dc", "pr",
    ]
    /// Well-known spellings that statements use for the same merchant.
    static let builtInAliases: [String: String] = [
        "wal mart": "walmart", "wm supercenter": "walmart", "wm": "walmart", "walmart com": "walmart", "wal mart com": "walmart",
        "amzn": "amazon", "amzn mktp": "amazon", "amazon mktplace": "amazon", "amazon com": "amazon", "amazon mktp": "amazon",
        "amzn digital": "amazon", "prime video": "amazon",
        "sbux": "starbucks", "mcdonald s": "mcdonalds", "mcdonalds": "mcdonalds", "trader joe s": "trader joes",
        "whole foods": "whole foods", "wholefds": "whole foods", "target com": "target", "costco whse": "costco",
        "uber trip": "uber", "uber eats": "uber eats", "lyft ride": "lyft", "apple com bill": "apple", "google": "google",
        "netflix com": "netflix", "spotify usa": "spotify",
    ]

    // Longest first. Sorted once: a statement is compared with thousands of names.
    private static let prefixesLongestFirst = prefixes.sorted { $0.count > $1.count }
    private static let aliasesLongestFirst = builtInAliases.sorted { $0.key.count > $1.key.count }

    static func normalize(_ description: String, learnedAliases: [String: String] = [:]) -> String {
        var s = MerchantName.normalize(description.replacingOccurrences(of: "*", with: " "))
        // Drop dates such as "on 10 04" that survive as words after normalization (digits are removed).
        for p in prefixesLongestFirst where s == p || s.hasPrefix(p + " ") {
            s = String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
        }
        var words = s.split(separator: " ").map(String.init)
        // Remove a trailing state code and the city before it ("seattle wa"), when enough name remains.
        if words.count >= 3, let last = words.last, states.contains(last) { words.removeLast(2) }
        let joined = words.joined(separator: " ")
        if let learned = learnedAliases[joined] { return learned }
        for (alias, merchant) in aliasesLongestFirst
        where joined == alias || joined.hasPrefix(alias + " ") {
            return merchant
        }
        let meaningful = words.filter { !noise.contains($0) && $0.count > 1 }
        let key = (meaningful.isEmpty ? words : meaningful).prefix(3).joined(separator: " ")
        return learnedAliases[key] ?? builtInAliases[key] ?? key
    }

    /// 0...1. 1 for the same key; partial credit for shared words and close spellings.
    static func similarity(_ a: String, _ b: String) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1 }
        let ta = Set(a.split(separator: " ")), tb = Set(b.split(separator: " "))
        let jaccard = Double(ta.intersection(tb).count) / Double(ta.union(tb).count)
        let contains = (a.contains(b) || b.contains(a)) ? 0.85 : 0
        let compactA = a.replacingOccurrences(of: " ", with: ""), compactB = b.replacingOccurrences(of: " ", with: "")
        let distance = levenshtein(compactA, compactB)
        let edit = 1 - Double(distance) / Double(max(compactA.count, compactB.count))
        return max(jaccard, contains, edit)
    }

    static func levenshtein(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }
        if y.isEmpty { return x.count }
        var previous = Array(0...y.count)
        var current = [Int](repeating: 0, count: y.count + 1)
        for i in 1...x.count {
            current[0] = i
            for j in 1...y.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            swap(&previous, &current)
        }
        return previous[y.count]
    }
}

// MARK: - Inputs and results

/// A statement line as the matcher sees it (decoupled from SwiftData for testing).
struct StatementLineInput: Identifiable, Equatable, Sendable {
    var id: UUID
    var transactionDate: Date
    var postingDate: Date?
    var description: String
    var amountMinorUnits: Int64
    var currencyCode: String
    var direction: StatementDirection
    var kind: StatementLineKind
}

enum MatchStrength: String, Codable, Sendable, CaseIterable, Comparable {
    case weak, possible, strong
    var displayName: String {
        switch self {
        case .strong: "Strong match"
        case .possible: "Possible match"
        case .weak: "Weak match"
        }
    }
    private var rank: Int { [.weak: 0, .possible: 1, .strong: 2][self] ?? 0 }
    static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

struct MatchCandidate: Equatable, Sendable {
    var transactionId: UUID
    var score: Int
    var strength: MatchStrength
    var reasons: [String]
    /// Calendar days between the transaction and the closer of the statement's dates (signed:
    /// positive when the statement date is later).
    var dateDifferenceDays: Int
    /// Statement amount minus transaction amount, in minor units.
    var amountDifferenceMinorUnits: Int64
    var merchantSimilarity: Int
}

struct LineReconciliation: Equatable, Sendable {
    var lineId: UUID
    /// Every plausible candidate, best first.
    var candidates: [MatchCandidate]
    /// The candidate suggested for this line, if any. One existing transaction is suggested for
    /// at most one line.
    var suggestion: MatchCandidate?
    /// Another candidate scored within `ambiguityMargin` of the best: the user must pick.
    var isAmbiguous: Bool
    /// Plain-language note when nothing is suggested.
    var note: String?
}

/// Calendar-day window around the statement date.
enum MatchDateWindow: Int, CaseIterable, Identifiable, Codable, Sendable {
    case exact = 0, oneDay = 1, twoDays = 2, threeDays = 3, sevenDays = 7
    var id: Int { rawValue }
    var displayName: String { rawValue == 0 ? "Same day only" : "± \(rawValue) day\(rawValue == 1 ? "" : "s")" }
}

struct ReconciliationConfig: Equatable, Sendable {
    var window: MatchDateWindow = .twoDays
    /// Starting weights, not calibrated probabilities. They must sum to 1.
    var amountWeight = 0.45
    var merchantWeight = 0.25
    var dateWeight = 0.15
    var accountWeight = 0.15
    /// Candidates are also looked for this many days beyond the window, with no date credit.
    var extendedSearchDays = 5
    /// Amounts may differ by up to this fraction (tips, adjusted charges) and still be candidates.
    var maximumAmountDifference = 0.25
    var ambiguityMargin = 5

    static let strongScore = 85, possibleScore = 65, weakScore = 45
}

/// The account a statement belongs to, as far as matching is concerned.
struct ReconciliationAccount: Equatable, Sendable {
    var paymentMethodId: UUID?
    var isCreditCard: Bool
    var displayName: String
}

// MARK: - Matching

/// Deterministic, explainable matching of statement lines to existing transactions. It never
/// changes data: it only proposes. Hard rules: same currency, compatible direction, each existing
/// transaction backs at most one line, and transactions already confirmed elsewhere are skipped.
struct StatementReconciliationService: Sendable {
    var config = ReconciliationConfig()
    var calendar: Calendar = .current

    /// Every line with its candidates, best first, and at most one suggestion. See `StatementMatcher`, which also explains
    /// `detailLimit`. `eachLine` can report progress, and stops the work by throwing.
    func reconcile(lines: [StatementLineInput], existing: [TransactionRecord], account: ReconciliationAccount,
                   alreadyMatched: Set<UUID> = [], learnedAliases: [String: String] = [:], detailLimit: Int? = nil) -> [LineReconciliation] {
        reconcile(lines: lines, existing: existing, account: account, alreadyMatched: alreadyMatched, learnedAliases: learnedAliases, detailLimit: detailLimit) { _ in }
    }

    func reconcile(lines: [StatementLineInput], existing: [TransactionRecord], account: ReconciliationAccount,
                   alreadyMatched: Set<UUID>, learnedAliases: [String: String], detailLimit: Int?,
                   eachLine: (Int) throws -> Void) rethrows -> [LineReconciliation] {
        let token = DiagnosticsService.shared.begin(.reconciliation)
        defer { DiagnosticsService.shared.end(token) }
        return try StatementMatcher(service: self, existing: existing, currencyCodes: Set(lines.map(\.currencyCode)), account: account,
                                    alreadyMatched: alreadyMatched, aliases: learnedAliases)
            .match(lines, detailLimit: detailLimit, eachLine: eachLine)
    }

    /// Scores one pair, or nil when a hard rule rules it out.
    func candidate(line: StatementLineInput, transaction t: TransactionRecord, account: ReconciliationAccount,
                   aliases: [String: String] = [:]) -> MatchCandidate? {
        guard t.currencyCode == line.currencyCode else { return nil }
        guard let directionReason = directionCompatibility(line: line, transaction: t, account: account) else { return nil }
        let days = ([line.transactionDate] + (line.postingDate.map { [$0] } ?? [])).map { calendarDays(from: t.transactionDate, to: $0) }
        let lineKey = StatementMerchantNormalizer.normalize(line.description, learnedAliases: aliases)
        let match = accountMatch(from: t.paymentMethodId, to: t.transferDestinationPaymentMethodId, account: account)
        let evaluation = evaluate(lineAmount: line.amountMinorUnits, transactionAmount: t.amountMinorUnits, dayDifferences: days, account: match) {
            [t.merchant, t.title].compactMap { $0 }.map { StatementMerchantNormalizer.normalize($0, learnedAliases: aliases) }
                .map { StatementMerchantNormalizer.similarity(lineKey, $0) }.max() ?? 0
        }
        return evaluation.map { describe($0, line: line, transactionId: t.id, lineKey: lineKey, account: account, directionReason: directionReason) }
    }

    /// The numbers of one pair, or nil when it isn't worth offering. `dayDifferences` are the statement's transaction date and,
    /// if it has one, its posting date, minus the transaction's day. `merchant` is asked last: comparing two names costs more
    /// than everything else, and most pairs are ruled out without it.
    func evaluate(lineAmount: Int64, transactionAmount: Int64, dayDifferences: [Int], account: AccountMatch, merchant similarity: () -> Double) -> MatchEvaluation? {
        let difference = lineAmount.subtractingClamped(transactionAmount)
        let ratio = Double(abs(difference)) / Double(max(lineAmount, transactionAmount, 1))
        guard ratio <= config.maximumAmountDifference else { return nil }

        // Date: calendar days, preferring the transaction date, also trying the posting date.
        let days = dayDifferences.min { abs($0) < abs($1) } ?? 0
        let window = config.window.rawValue
        guard abs(days) <= window + config.extendedSearchDays else { return nil }
        let isInWindow = abs(days) <= window
        let dateScore = !isInWindow ? 0 : window == 0 ? 1 : 1 - Double(abs(days)) / Double(window + 1)

        // Amount: exact is best; small differences (tips, adjustments) need review.
        let amountScore = difference == 0 ? 1 : max(0, 0.6 * (1 - ratio / config.maximumAmountDifference))

        func score(_ merchant: Double) -> Int {
            let raw = config.amountWeight * amountScore + config.merchantWeight * merchant + config.dateWeight * dateScore + config.accountWeight * account.score
            return Int((raw * 100).rounded())
        }
        guard score(1) >= ReconciliationConfig.weakScore else { return nil }
        let merchant = similarity()
        let total = score(merchant)
        // Strong needs an exact amount, a date inside the window AND a matching merchant or account:
        // amount and date alone are never enough.
        let strength: MatchStrength
        if total >= ReconciliationConfig.strongScore, difference == 0, isInWindow, merchant >= 0.6 || account == .same {
            strength = .strong
        } else if total >= ReconciliationConfig.possibleScore {
            strength = .possible
        } else if total >= ReconciliationConfig.weakScore {
            strength = .weak
        } else {
            return nil
        }
        return MatchEvaluation(score: total, strength: strength, dayDifference: days,
                               usesPostingDate: dayDifferences.count > 1 && abs(dayDifferences[1]) < abs(dayDifferences[0]), isInWindow: isInWindow,
                               amountDifference: difference, merchant: merchant, account: account)
    }

    /// The same pair with its reasons in plain words.
    func describe(_ e: MatchEvaluation, line: StatementLineInput, transactionId: UUID, lineKey: String, account: ReconciliationAccount,
                  directionReason: String) -> MatchCandidate {
        let window = config.window.rawValue, apart = abs(e.dayDifference)
        var reasons: [String] = []
        if e.isInWindow {
            reasons.append(apart == 0 ? "Same date"
                           : "\(apart) day\(apart == 1 ? "" : "s") apart (within ± \(window))" + (e.usesPostingDate ? ", using the posting date" : ""))
        } else {
            reasons.append("\(apart) days apart: outside your ± \(window)-day window, so confidence is lower")
        }
        if e.amountDifference == 0 {
            reasons.append("Same amount")
        } else {
            let shown = CurrencyMath.format(abs(e.amountDifference), currencyCode: line.currencyCode)
            reasons.append(e.amountDifference > 0 ? "Statement is \(shown) more: a tip or adjusted charge? Review before confirming"
                                                  : "Statement is \(shown) less: a partial or adjusted charge? Review before confirming")
        }
        if e.merchant >= 0.99 { reasons.append("Same merchant (\(lineKey))") }
        else if e.merchant >= 0.6 { reasons.append("Similar merchant names") }
        else { reasons.append("Merchant names differ") }
        switch e.account {
        case .same: reasons.append("Recorded on \(account.displayName)")
        case .unknown: reasons.append("No payment method to compare")
        case .different: reasons.append("Recorded on a different payment method")
        }
        reasons.append(directionReason)
        return MatchCandidate(transactionId: transactionId, score: e.score, strength: e.strength, reasons: reasons, dateDifferenceDays: e.dayDifference,
                              amountDifferenceMinorUnits: e.amountDifference, merchantSimilarity: Int((e.merchant * 100).rounded()))
    }

    func accountMatch(from: UUID?, to: UUID?, account: ReconciliationAccount) -> AccountMatch {
        if let pm = account.paymentMethodId, from == pm || to == pm { return .same }
        return (from == nil && to == nil) || account.paymentMethodId == nil ? .unknown : .different
    }

    /// Which existing transaction types a statement line may correspond to. Returns the reason, or
    /// nil when the direction rules it out. Card repayments and transfers match transfers only, so
    /// a repayment is never matched to (or counted as) a purchase.
    func directionCompatibility(line: StatementLineInput, transaction t: TransactionRecord, account: ReconciliationAccount) -> String? {
        direction(line: line, type: t.transactionType, isRefund: t.isRefund, from: t.paymentMethodId, to: t.transferDestinationPaymentMethodId, account: account)
    }

    func direction(line: StatementLineInput, type: TransactionType, isRefund: Bool, from: UUID?, to: UUID?, account: ReconciliationAccount) -> String? {
        let isTransferLine = line.kind == .cardPayment || line.kind == .transfer || line.kind == .cashWithdrawal
        switch (line.direction, type) {
        case (.moneyOut, .expense) where !isRefund && !isTransferLine:
            return "Money out matches an expense"
        case (.moneyIn, .income) where !isRefund && !isTransferLine:
            return "Money in matches income"
        case (.moneyIn, .expense) where isRefund:
            return "Credit matches a refund"
        case (.moneyOut, .transfer):
            // Leaving this account: the transfer's source should be this account (or unknown).
            if let pm = account.paymentMethodId, let from, from != pm { return nil }
            return "Money out matches a transfer from this account"
        case (.moneyIn, .transfer):
            if let pm = account.paymentMethodId, let to, to != pm { return nil }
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
