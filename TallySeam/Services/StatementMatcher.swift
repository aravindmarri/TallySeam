import Foundation

/// The transactions a statement is compared with, prepared once so that each line looks only at those that can fit it.
///
/// They are grouped by calendar day and sorted by amount inside a day. A line needs the days around its own dates and, on
/// each, the amounts within the allowed difference: two binary searches a day instead of a look at every transaction. Every
/// distinct name is normalized once, and two names are compared once however many lines and transactions share them.
///
/// It finds the same candidates, scores and words as comparing every line with every transaction through
/// `StatementReconciliationService.candidate`. `StatementScaleTests` holds it to that.
struct StatementMatcher: Sendable {
    private struct Entry {
        var amount: Int64
        /// Position in `records`.
        var record: Int
        var day: Int
        /// The first names' positions in `names`: merchant and title. -1 is none.
        var merchant: Int
        var title: Int
        /// Position in `shapes`: type, refund and accounts, which many transactions share.
        var shape: Int
        /// The id as two numbers. They sort the way its text does.
        var idHigh: UInt64
        var idLow: UInt64
    }

    private struct Shape: Hashable {
        var type: TransactionType
        var isRefund: Bool
        var from: UUID?
        var to: UUID?
    }

    private struct Found {
        var entry: Entry
        var evaluation: MatchEvaluation
    }

    let service: StatementReconciliationService
    let account: ReconciliationAccount
    let aliases: [String: String]
    private let records: [TransactionRecord]
    private let days: [Int: [Entry]]
    private let names: [MerchantKey]
    private let shapes: [Shape]
    private let clock: DayCounter

    init(service: StatementReconciliationService, existing: [TransactionRecord], currencyCodes: Set<String>, account: ReconciliationAccount,
         alreadyMatched: Set<UUID>, aliases: [String: String]) {
        self.service = service
        self.account = account
        self.aliases = aliases
        let clock = DayCounter(calendar: service.calendar)
        var keyIndex: [String: Int] = [:], spellings: [String: Int] = [:], names: [MerchantKey] = []
        // Bank wording repeats month after month, so each spelling is worked out once, and spellings of one name share a key.
        func name(_ text: String?) -> Int {
            guard let text else { return -1 }
            if let known = spellings[text] { return known }
            let key = StatementMerchantNormalizer.normalize(text, learnedAliases: aliases)
            let index = keyIndex[key] ?? { names.append(MerchantKey(key)); keyIndex[key] = names.count - 1; return names.count - 1 }()
            spellings[text] = index
            return index
        }
        var shapeIndex: [Shape: Int] = [:], shapes: [Shape] = []
        var records: [TransactionRecord] = [], days: [Int: [Entry]] = [:]
        for r in existing where currencyCodes.contains(r.currencyCode) && !alreadyMatched.contains(r.id) {
            let shape = Shape(type: r.transactionType, isRefund: r.isRefund, from: r.paymentMethodId, to: r.transferDestinationPaymentMethodId)
            let s = shapeIndex[shape] ?? { shapes.append(shape); shapeIndex[shape] = shapes.count - 1; return shapes.count - 1 }()
            let day = clock.number(r.transactionDate), id = Self.order(r.id)
            days[day, default: []].append(Entry(amount: r.amountMinorUnits, record: records.count, day: day, merchant: name(r.merchant), title: name(r.title),
                                                shape: s, idHigh: id.0, idLow: id.1))
            records.append(r)
        }
        for day in Array(days.keys) { days[day]?.sort { $0.amount < $1.amount } }
        self.records = records; self.days = days; self.names = names; self.shapes = shapes; self.clock = clock
    }

    /// Matches every line. `detailLimit` keeps only that many of the best candidates of each line, with their reasons, and
    /// always the suggested one: a caller that saves three doesn't need sentences for three hundred. What is suggested, and
    /// whether it is ambiguous, is worked out from all of them. `eachLine` is called before every line with its number.
    func match(_ lines: [StatementLineInput], detailLimit: Int?, eachLine: (Int) throws -> Void) rethrows -> [LineReconciliation] {
        let config = service.config
        let reach = config.window.rawValue + config.extendedSearchDays
        var all: [[Found]] = []
        all.reserveCapacity(lines.count)
        // How alike a line's name and each known name are; negative until it is needed.
        var similarities: [String: [Double]] = [:]
        // Whether a kind of line and a kind of transaction can go together at all.
        var fits: [LineShape: [Fit?]] = [:]
        for (number, line) in lines.enumerated() {
            try eachLine(number)
            let lineDays = ([line.transactionDate] + (line.postingDate.map { [$0] } ?? [])).map(clock.number)
            let key = StatementMerchantNormalizer.normalize(line.description, learnedAliases: aliases)
            let prepared = MerchantKey(key)
            var known = similarities.removeValue(forKey: key) ?? [Double](repeating: -1, count: names.count)
            func similarity(_ index: Int) -> Double {
                guard index >= 0 else { return 0 }
                if known[index] < 0 { known[index] = prepared.similarity(names[index]) }
                return known[index]
            }
            let lineShape = LineShape(direction: line.direction, kind: line.kind)
            let fit = fits[lineShape] ?? shapes.map { shape in
                service.direction(line: line, type: shape.type, isRefund: shape.isRefund, from: shape.from, to: shape.to, account: account)
                    .map { Fit(direction: $0, account: service.accountMatch(from: shape.from, to: shape.to, account: account)) }
            }
            fits[lineShape] = fit
            let amounts = Self.amountRange(line.amountMinorUnits, maximumDifference: config.maximumAmountDifference)
            var found: [Found] = []
            let first = (lineDays.min() ?? 0) - reach, last = (lineDays.max() ?? 0) + reach
            for day in first...last {
                guard let entries = days[day] else { continue }
                let differences = lineDays.map { $0 - day }
                var i = Self.lowerBound(entries, amounts.lowerBound)
                while i < entries.count, entries[i].amount <= amounts.upperBound {
                    let entry = entries[i]
                    i += 1
                    guard let fit = fit[entry.shape], records[entry.record].currencyCode == line.currencyCode else { continue }
                    if let e = service.evaluate(lineAmount: line.amountMinorUnits, transactionAmount: entry.amount, dayDifferences: differences, account: fit.account,
                                                merchant: { max(similarity(entry.merchant), similarity(entry.title)) }) {
                        found.append(Found(entry: entry, evaluation: e))
                    }
                }
            }
            similarities[key] = known
            found.sort { a, b in
                if a.evaluation.score != b.evaluation.score { return a.evaluation.score > b.evaluation.score }
                let da = abs(a.evaluation.dayDifference), db = abs(b.evaluation.dayDifference)
                if da != db { return da < db }
                return (a.entry.idHigh, a.entry.idLow) > (b.entry.idHigh, b.entry.idLow)
            }
            all.append(found)
        }

        // Best first across the whole statement, so one transaction is never suggested for two lines (two identical coffees
        // stay two separate purchases).
        struct Pair { var line: Int; var position: Int; var score: Int; var days: Int; var lineId: (UInt64, UInt64); var id: (UInt64, UInt64) }
        var pairs: [Pair] = []
        pairs.reserveCapacity(all.reduce(0) { $0 + $1.count })
        for (l, found) in all.enumerated() {
            let lineId = Self.order(lines[l].id)
            for (position, f) in found.enumerated() {
                pairs.append(Pair(line: l, position: position, score: f.evaluation.score, days: abs(f.evaluation.dayDifference), lineId: lineId,
                                  id: (f.entry.idHigh, f.entry.idLow)))
            }
        }
        pairs.sort { a, b in
            if a.score != b.score { return a.score > b.score }
            if a.days != b.days { return a.days < b.days }
            if a.lineId != b.lineId { return a.lineId < b.lineId }
            return a.id < b.id
        }
        var taken = [Bool](repeating: false, count: records.count)
        var chosen = [Int?](repeating: nil, count: lines.count)
        for p in pairs {
            let record = all[p.line][p.position].entry.record
            guard chosen[p.line] == nil, !taken[record] else { continue }
            chosen[p.line] = p.position
            taken[record] = true
        }

        return lines.indices.map { l in
            let line = lines[l], found = all[l], pick = chosen[l]
            var isAmbiguous = false, note: String?
            if let pick {
                let best = found[pick].evaluation.score
                // A close runner-up that isn't already suggested for another line.
                isAmbiguous = found.indices.contains { $0 != pick && best - found[$0].evaluation.score <= config.ambiguityMargin && !taken[found[$0].entry.record] }
            } else {
                note = found.isEmpty ? "No transaction in the app matches this line." : "The likely matches are already suggested for other lines."
            }
            let lineKey = StatementMerchantNormalizer.normalize(line.description, learnedAliases: aliases)
            func described(_ position: Int) -> MatchCandidate {
                let f = found[position], shape = shapes[f.entry.shape]
                return service.describe(f.evaluation, line: line, transactionId: records[f.entry.record].id, lineKey: lineKey, account: account,
                                        directionReason: service.direction(line: line, type: shape.type, isRefund: shape.isRefund, from: shape.from, to: shape.to,
                                                                           account: account) ?? "")
            }
            let kept = found.indices.filter { detailLimit == nil || $0 < detailLimit! || $0 == pick }
            let candidates = kept.map(described)
            return LineReconciliation(lineId: line.id, candidates: candidates, suggestion: pick.flatMap { p in kept.firstIndex(of: p).map { candidates[$0] } },
                                      isAmbiguous: isAmbiguous, note: note)
        }
    }

    private struct LineShape: Hashable { var direction: StatementDirection; var kind: StatementLineKind }
    private struct Fit { var direction: String; var account: AccountMatch }

    /// The amounts that can be within `maximumDifference` of `amount`, a little wide: `evaluate` decides exactly.
    private static func amountRange(_ amount: Int64, maximumDifference: Double) -> ClosedRange<Int64> {
        guard maximumDifference < 1, amount >= 0 else { return Int64.min...Int64.max }
        let a = Double(amount), slack = 2 + a * 1e-9
        let low = a * (1 - maximumDifference) - slack, high = a / (1 - maximumDifference) + slack
        return (Int64(exactly: low.rounded(.down)) ?? .min)...(Int64(exactly: high.rounded(.up)) ?? .max)
    }

    private static func lowerBound(_ entries: [Entry], _ amount: Int64) -> Int {
        var lo = 0, hi = entries.count
        while lo < hi { let mid = (lo + hi) / 2; if entries[mid].amount < amount { lo = mid + 1 } else { hi = mid } }
        return lo
    }

    private static func order(_ id: UUID) -> (UInt64, UInt64) {
        withUnsafeBytes(of: id.uuid) { bytes in
            (bytes[0..<8].reduce(0) { $0 << 8 | UInt64($1) }, bytes[8..<16].reduce(0) { $0 << 8 | UInt64($1) })
        }
    }
}

/// Whole calendar days since one fixed day, so that two dates are compared as numbers.
struct DayCounter: Sendable {
    let calendar: Calendar
    private let reference: Date

    init(calendar: Calendar) {
        self.calendar = calendar
        reference = calendar.startOfDay(for: Date(timeIntervalSince1970: 0))
    }

    func number(_ date: Date) -> Int { calendar.dateComponents([.day], from: reference, to: calendar.startOfDay(for: date)).day ?? 0 }
}

/// A normalized merchant name with what comparing it needs, worked out once.
struct MerchantKey: Sendable {
    let key: String
    private let words: Set<Substring>
    private let compact: [UInt8]
    /// Bytes stand for letters only in plain ASCII. Anything else is compared letter by letter, as before.
    private let isASCII: Bool

    init(_ key: String) {
        self.key = key
        words = Set(key.split(separator: " "))
        isASCII = key.utf8.allSatisfy { $0 < 128 }
        compact = key.utf8.filter { $0 != 32 }
    }

    /// `StatementMerchantNormalizer.similarity` of the two names.
    func similarity(_ other: MerchantKey) -> Double {
        guard isASCII, other.isASCII, !compact.isEmpty, !other.compact.isEmpty else { return StatementMerchantNormalizer.similarity(key, other.key) }
        if key == other.key { return 1 }
        let shared = words.intersection(other.words).count
        let jaccard = Double(shared) / Double(words.count + other.words.count - shared)
        let contains = (key.contains(other.key) || other.key.contains(key)) ? 0.85 : 0
        let best = max(jaccard, contains)
        // The spelling can't come closer than the difference in length allows.
        let longest = Double(max(compact.count, other.compact.count))
        guard 1 - Double(abs(compact.count - other.compact.count)) / longest > best else { return best }
        return max(best, 1 - Double(Self.distance(compact, other.compact)) / longest)
    }

    /// Levenshtein over bytes.
    private static func distance(_ a: [UInt8], _ b: [UInt8]) -> Int {
        withUnsafeTemporaryAllocation(of: Int.self, capacity: b.count + 1) { row in
            for j in 0...b.count { row[j] = j }
            for i in 0..<a.count {
                var diagonal = row[0]
                row[0] = i + 1
                for j in 0..<b.count {
                    let above = row[j + 1]
                    row[j + 1] = min(above + 1, row[j] + 1, diagonal + (a[i] == b[j] ? 0 : 1))
                    diagonal = above
                }
            }
            return row[b.count]
        }
    }
}

/// How a transaction's accounts compare with the statement's.
enum AccountMatch: Sendable {
    case same, unknown, different
    var score: Double {
        switch self {
        case .same: 1
        case .unknown: 0.5
        case .different: 0
        }
    }
}

/// How well one line and one transaction fit, as numbers. The words come later, and only for a pair that is offered.
struct MatchEvaluation: Sendable {
    var score: Int
    var strength: MatchStrength
    var dayDifference: Int
    var usesPostingDate: Bool
    var isInWindow: Bool
    var amountDifference: Int64
    var merchant: Double
    var account: AccountMatch
}
