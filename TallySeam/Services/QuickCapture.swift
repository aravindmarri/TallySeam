import Foundation

// Quick Capture (Momentum Phase 2): the pure parts. Amount entry, local suggestions, draft
// building and duplicate hints. No SwiftData, no clock reads, no randomness, no model calls.
// Saving always goes through `TransactionRepository.save` and `TransactionDraft.makeRecord`, so
// Quick Capture follows exactly the same validation as the full editor.

// MARK: - Amount entry

/// Keypad amount entry that can only ever hold an amount the currency allows: at most the
/// currency's minor-unit digits after the point (none for JPY, three for KWD), and never more than
/// `CurrencyMath.maximumMinorUnits`. A key that would break either rule is refused, not trimmed.
struct AmountEntry: Equatable, Sendable {
    enum Key: Equatable, Sendable {
        case digit(Int)
        case decimalPoint
        case backspace
        case clear
    }

    let currencyCode: String
    private(set) var integerDigits = ""
    private(set) var fractionDigits = ""
    private(set) var hasDecimalPoint = false

    init(currencyCode: String) {
        self.currencyCode = currencyCode
    }

    /// Starts from a stored amount (repeat, favorite "use last amount", editing a failed save).
    init(minorUnits: Int64, currencyCode: String) {
        self.init(currencyCode: currencyCode)
        guard minorUnits > 0, CurrencyMath.isWithinLimit(minorUnits) else { return }
        let text = TransactionDraft.editableAmount(minorUnits, currencyCode: currencyCode)
        self = AmountEntry(text: text, currencyCode: currencyCode) ?? AmountEntry(currencyCode: currencyCode)
    }

    /// Parses plain "123.45" text (the draft's own format). nil if the currency can't hold it.
    init?(text: String, currencyCode: String) {
        self.init(currencyCode: currencyCode)
        for ch in text {
            let ok: Bool
            if ch == "." { ok = press(.decimalPoint) }
            else if let d = ch.wholeNumberValue, ch.isASCII { ok = press(.digit(d)) }
            else { ok = false }
            if !ok { return nil }
        }
        // "1.50" keeps its trailing zero, but an amount that is exactly zero isn't an amount.
        if minorUnits == nil && !isEmpty { return nil }
    }

    /// Text typed with the system decimal pad, replayed key by key under the same rules as `press`.
    /// Digits are kept; ".", "," or the given locale separator is the decimal point; spaces are ignored.
    /// Anything else, a second decimal point, too many decimals or an amount over the limit gives nil, so
    /// a slip such as "12.345" is refused as it is typed instead of being read as 12,345.
    init?(typed: String, currencyCode: String, decimalSeparator: String) {
        self.init(currencyCode: currencyCode)
        guard let typed = NumberText.western(typed, fractionDigits: CurrencyMath.exponent(for: currencyCode)) else { return nil }
        for ch in typed {
            if ch.isWhitespace { continue }
            let ok: Bool
            if let d = ch.wholeNumberValue, ch.isASCII { ok = press(.digit(d)) }
            else if ch == "." || ch == "," || String(ch) == decimalSeparator { ok = press(.decimalPoint) }
            else { ok = false }
            if !ok { return nil }
        }
    }

    /// The entry as editable text for the system decimal pad, with the locale's decimal separator.
    func inputText(decimalSeparator: String) -> String {
        guard !isEmpty else { return "" }
        return integerDigits + (hasDecimalPoint ? decimalSeparator + fractionDigits : "")
    }

    var exponent: Int { CurrencyMath.exponent(for: currencyCode) }
    var allowsDecimalPoint: Bool { exponent > 0 }
    var isEmpty: Bool { integerDigits.isEmpty && !hasDecimalPoint }

    /// Plain text with "." as the decimal point, ready for `TransactionDraft.amountText`.
    var text: String {
        guard !isEmpty else { return "" }
        let whole = integerDigits.isEmpty ? "0" : integerDigits
        return hasDecimalPoint ? whole + "." + fractionDigits : whole
    }

    /// The amount, when the text is a valid amount for the currency (zero gives 0).
    var minorUnits: Int64? { isEmpty ? nil : CurrencyMath.parse(text, currencyCode: currencyCode) }

    /// Applies a key. Returns false when the key is refused (too many decimals, too large, no
    /// decimal point in this currency), leaving the entry unchanged.
    @discardableResult
    mutating func press(_ key: Key) -> Bool {
        var next = self
        switch key {
        case .digit(let d):
            guard (0...9).contains(d) else { return false }
            if next.hasDecimalPoint {
                guard next.fractionDigits.count < exponent else { return false }
                next.fractionDigits.append(String(d))
            } else if next.integerDigits == "0" {
                next.integerDigits = String(d)
            } else {
                next.integerDigits.append(String(d))
            }
        case .decimalPoint:
            guard allowsDecimalPoint, !next.hasDecimalPoint else { return false }
            if next.integerDigits.isEmpty { next.integerDigits = "0" }
            next.hasDecimalPoint = true
        case .backspace:
            guard !isEmpty else { return false }
            if !next.fractionDigits.isEmpty { next.fractionDigits.removeLast() }
            else if next.hasDecimalPoint { next.hasDecimalPoint = false; if next.integerDigits == "0" { next.integerDigits = "" } }
            else { next.integerDigits.removeLast() }
        case .clear:
            guard !isEmpty else { return false }
            next = AmountEntry(currencyCode: currencyCode)
        }
        // Over the money limit, or not parseable: refuse the key.
        if !next.isEmpty && CurrencyMath.parse(next.text, currencyCode: currencyCode) == nil { return false }
        self = next
        return true
    }

    /// The same digits in another currency, or an empty entry when they don't fit it (for example
    /// "4.50" in JPY). Never converts the value.
    func changingCurrency(to code: String) -> AmountEntry {
        guard code != currencyCode else { return self }
        return AmountEntry(text: text, currencyCode: code) ?? AmountEntry(currencyCode: code)
    }

    /// What the big amount shows while typing: the currency format with exactly the decimals typed
    /// so far, and a trailing decimal separator right after the point is pressed.
    func display(locale: Locale = .current) -> String {
        let minor = minorUnits ?? 0
        let value = CurrencyMath.decimal(fromMinorUnits: minor, currencyCode: currencyCode)
        let shown = hasDecimalPoint ? fractionDigits.count : 0
        var s = value.formatted(.currency(code: currencyCode).precision(.fractionLength(shown)).locale(locale))
        if hasDecimalPoint && fractionDigits.isEmpty, let lastDigit = s.lastIndex(where: { $0.isNumber }) {
            s.insert(contentsOf: locale.decimalSeparator ?? ".", at: s.index(after: lastDigit))
        }
        return s
    }

    /// The spoken amount for VoiceOver.
    func accessibilityValue(locale: Locale = .current) -> String {
        isEmpty ? "No amount" : CurrencyMath.format(minorUnits ?? 0, currencyCode: currencyCode, locale: locale)
    }
}

// MARK: - Suggestions

/// A payment method Quick Capture may offer (decoupled from SwiftData for testing).
struct QuickCaptureMethod: Equatable, Hashable, Sendable {
    var id: UUID
    var name: String
    var type: PaymentMethodType
    var isActive: Bool
}

/// Details that are often recorded together, derived from the user's own records. Never stored.
/// Choosing one fills in its details; the amount is always typed or confirmed by the user.
struct QuickCaptureFavorite: Identifiable, Equatable, Sendable {
    var id: String
    var type: TransactionType
    var title: String
    var merchant: String?
    var categoryId: UUID?
    /// nil when the method used before is no longer active.
    var paymentMethodId: UUID?
    var currencyCode: String
    /// Offered as "use last amount", never filled in automatically.
    var lastAmountMinorUnits: Int64
    var count: Int
    var lastDate: Date
    /// Seen about once a month (25–35 days apart) at least three times in a row. A hint only:
    /// nothing is scheduled and no bill is created.
    var looksMonthly: Bool
}

struct QuickCaptureConfig: Equatable, Sendable {
    /// Uses this recent count more than older ones when ranking categories.
    var recentDays = 90
    var favoriteMinimumCount = 3
    var favoriteWindowDays = 180
    var maximumFavorites = 6
    var maximumRecent = 5
}

/// Local, deterministic suggestions built once when Quick Capture opens, from the records it
/// already fetched. Every lookup afterwards is a dictionary read, so typing never scans history.
struct QuickCaptureSuggestions: Sendable {
    private struct Usage: Sendable {
        var count = 0
        var recentCount = 0
        var lastDate = Date.distantPast
    }

    private struct MerchantStats: Sendable {
        var display: String
        var lastDate: Date
        var count = 0
        /// Most recent category per type, as the existing suggester's "history" rule picks it.
        var lastCategory: [TransactionType: (UUID, Date)] = [:]
        var methods: [UUID: Usage] = [:]
    }

    private struct DayKey: Hashable, Sendable {
        var day: Date
        var amount: Int64
        var currency: String
    }

    private struct FavoriteKey: Hashable, Sendable {
        var type: TransactionType
        var name: String
        var categoryId: UUID?
        var paymentMethodId: UUID?
        var currency: String
    }

    let config: QuickCaptureConfig
    let calendar: Calendar
    private let categories: [CategoryOption]
    private let categoryIds: Set<UUID>
    private let activeMethodIds: Set<UUID>
    private var categoryUsage: [TransactionType: [UUID: Usage]] = [:]
    private var methodUsage: [TransactionType: [UUID: Usage]] = [:]
    private var merchants: [String: MerchantStats] = [:]
    private var byDay: [DayKey: [TransactionRecord]] = [:]
    private(set) var favorites: [QuickCaptureFavorite] = []
    /// The most recent records, newest first, for "Repeat recent".
    private(set) var recent: [TransactionRecord] = []

    /// - Parameters:
    ///   - records: the history to learn from (Quick Capture passes its most recent records).
    ///   - categories: existing categories only; anything else is never suggested.
    ///   - methods: all payment methods; inactive ones are never suggested.
    init(records: [TransactionRecord], categories: [CategoryOption], methods: [QuickCaptureMethod], now: Date,
         calendar: Calendar, config: QuickCaptureConfig = QuickCaptureConfig()) {
        self.config = config
        self.calendar = calendar
        self.categories = categories
        self.categoryIds = Set(categories.map(\.id))
        self.activeMethodIds = Set(methods.filter(\.isActive).map(\.id))
        let kinds = Dictionary(categories.map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a })
        let recentStart = calendar.date(byAdding: .day, value: -config.recentDays, to: now) ?? now
        let favoriteStart = calendar.date(byAdding: .day, value: -config.favoriteWindowDays, to: now) ?? now

        var groups: [FavoriteKey: [TransactionRecord]] = [:]
        // The same few merchants come back in most records, so each spelling is normalized once.
        var normalized: [String: String] = [:]
        for r in records {
            let isRecent = r.transactionDate >= recentStart
            if let c = r.categoryId, let kind = kinds[c], kind == r.transactionType.categoryKind {
                Self.bump(&categoryUsage[r.transactionType, default: [:]][c, default: Usage()], date: r.transactionDate, recent: isRecent)
            }
            if let m = r.paymentMethodId, activeMethodIds.contains(m) {
                Self.bump(&methodUsage[r.transactionType, default: [:]][m, default: Usage()], date: r.transactionDate, recent: isRecent)
            }
            let display = (r.merchant ?? r.title).trimmingCharacters(in: .whitespacesAndNewlines)
            let key = normalized[display] ?? MerchantName.normalize(display)
            normalized[display] = key
            if !key.isEmpty {
                var stats = merchants[key] ?? MerchantStats(display: display, lastDate: r.transactionDate)
                stats.count += 1
                if r.transactionDate >= stats.lastDate { stats.lastDate = r.transactionDate; stats.display = display }
                if let c = r.categoryId, categoryIds.contains(c), kinds[c] == r.transactionType.categoryKind,
                   r.transactionDate >= (stats.lastCategory[r.transactionType]?.1 ?? .distantPast) {
                    stats.lastCategory[r.transactionType] = (c, r.transactionDate)
                }
                if let m = r.paymentMethodId, activeMethodIds.contains(m) {
                    Self.bump(&stats.methods[m, default: Usage()], date: r.transactionDate, recent: isRecent)
                }
                merchants[key] = stats
                if r.transactionDate >= favoriteStart && r.transactionDate <= now {
                    let category = r.categoryId.flatMap { categoryIds.contains($0) ? $0 : nil }
                    groups[FavoriteKey(type: r.transactionType, name: key, categoryId: category, paymentMethodId: r.paymentMethodId,
                                       currency: r.currencyCode), default: []].append(r)
                }
            }
            byDay[DayKey(day: calendar.startOfDay(for: r.transactionDate), amount: r.amountMinorUnits, currency: r.currencyCode), default: []].append(r)
        }

        favorites = groups.compactMap { key, items -> QuickCaptureFavorite? in
            guard items.count >= config.favoriteMinimumCount, key.type != .adjustment else { return nil }
            let sorted = items.sorted {
                $0.transactionDate == $1.transactionDate ? $0.id.uuidString < $1.id.uuidString : $0.transactionDate < $1.transactionDate
            }
            guard let last = sorted.last else { return nil }
            let method = key.paymentMethodId.flatMap { activeMethodIds.contains($0) ? $0 : nil }
            let idParts = [key.type.rawValue, key.name, key.categoryId?.uuidString ?? "-", key.paymentMethodId?.uuidString ?? "-", key.currency]
            return QuickCaptureFavorite(id: idParts.joined(separator: "|"), type: key.type,
                                        title: (last.merchant ?? last.title).trimmingCharacters(in: .whitespacesAndNewlines),
                                        merchant: last.merchant, categoryId: key.categoryId, paymentMethodId: method,
                                        currencyCode: key.currency, lastAmountMinorUnits: last.amountMinorUnits, count: items.count,
                                        lastDate: last.transactionDate, looksMonthly: Self.looksMonthly(sorted.map(\.transactionDate), calendar: calendar))
        }
        .sorted { ($1.count, $1.lastDate, $0.id) < ($0.count, $0.lastDate, $1.id) }
        favorites = Array(favorites.prefix(config.maximumFavorites))

        recent = Array(records.sorted(by: Self.isNewer).prefix(config.maximumRecent))
    }

    /// Newest first. The id is written out only for two records of the same moment, not for every comparison.
    private static func isNewer(_ a: TransactionRecord, _ b: TransactionRecord) -> Bool {
        if a.transactionDate != b.transactionDate { return a.transactionDate > b.transactionDate }
        if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
        return a.id.uuidString > b.id.uuidString
    }

    private static func bump(_ u: inout Usage, date: Date, recent: Bool) {
        u.count += 1
        if recent { u.recentCount += 1 }
        if date > u.lastDate { u.lastDate = date }
    }

    /// The last up to six occurrences are each 25–35 days after the previous one, with at least three.
    static func looksMonthly(_ dates: [Date], calendar: Calendar) -> Bool {
        let tail = Array(dates.suffix(6))
        guard tail.count >= 3 else { return false }
        for (a, b) in zip(tail, tail.dropFirst()) {
            let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: b)).day ?? 0
            if !(25...35).contains(days) { return false }
        }
        return true
    }

    /// Categories for this type, most used first (recent use counts first, then all-time, then most
    /// recent). Only existing categories of the right kind.
    func frequentCategories(for type: TransactionType, limit: Int = 6) -> [UUID] {
        guard let kind = type.categoryKind else { return [] }
        let usage = categoryUsage[type] ?? [:]
        let valid = categories.filter { $0.kind == kind && usage[$0.id] != nil }
        return Array(valid.sorted { a, b in
            let x = usage[a.id] ?? Usage(), y = usage[b.id] ?? Usage()
            return (y.recentCount, y.count, y.lastDate, a.name) < (x.recentCount, x.count, x.lastDate, b.name)
        }.map(\.id).prefix(limit))
    }

    /// Active payment methods used for this type, most recent first.
    func recentPaymentMethods(for type: TransactionType, limit: Int = 4) -> [UUID] {
        let usage = methodUsage[type] ?? [:]
        return Array(usage.filter { activeMethodIds.contains($0.key) }
            .sorted { ($1.value.lastDate, $1.key.uuidString) < ($0.value.lastDate, $0.key.uuidString) }
            .map(\.key).prefix(limit))
    }

    /// The method used most recently for this type, when it is still active. Shown as a suggestion.
    func defaultPaymentMethod(for type: TransactionType) -> UUID? { recentPaymentMethods(for: type, limit: 1).first }

    /// Earlier merchants starting with (or containing) what's typed, most recent first.
    func merchants(matching text: String, limit: Int = 4) -> [String] {
        let q = MerchantName.normalize(text)
        guard !q.isEmpty else { return [] }
        let hits = merchants.filter { $0.key != q && ($0.key.hasPrefix(q) || MerchantName.containsPhrase($0.key, q)) }
        return Array(hits.sorted { ($1.value.lastDate, $1.key) < ($0.value.lastDate, $0.key) }.map(\.value.display).prefix(limit))
    }

    /// The category for a merchant: the user's own latest choice for it, otherwise the existing
    /// suggester's merchant directory and keywords. Never Apple Intelligence.
    func category(forMerchant merchant: String, type: TransactionType) -> CategorySuggestion? {
        guard let kind = type.categoryKind else { return nil }
        let key = MerchantName.normalize(merchant)
        guard !key.isEmpty else { return nil }
        if let last = merchants[key]?.lastCategory[type] { return CategorySuggestion(categoryId: last.0, source: .history) }
        return HeuristicCategorySuggestionService().suggest(merchant: merchant, receiptText: nil, kind: kind, categories: categories, history: [])
    }

    /// The active method most used with this merchant. Offered as a tap, never switched to automatically.
    func paymentMethod(forMerchant merchant: String) -> UUID? {
        guard let stats = merchants[MerchantName.normalize(merchant)] else { return nil }
        return stats.methods.filter { activeMethodIds.contains($0.key) }
            .max { ($0.value.count, $0.value.lastDate, $1.key.uuidString) < ($1.value.count, $1.value.lastDate, $0.key.uuidString) }?.key
    }

    /// Expenses already recorded that look like this one, using `DuplicateDetectionService`'s rule
    /// (same amount and day, overlapping name), in the same currency. Two purchases on different
    /// accounts are never treated as duplicates. A hint only: saving is never blocked.
    func possibleDuplicates(type: TransactionType, amountMinorUnits: Int64?, currencyCode: String, date: Date,
                            merchant: String?, paymentMethodId: UUID?) -> [TransactionRecord] {
        guard type == .expense, let amount = amountMinorUnits, amount > 0 else { return [] }
        let candidates = (byDay[DayKey(day: calendar.startOfDay(for: date), amount: amount, currency: currencyCode)] ?? [])
            .filter { r in
                guard let mine = paymentMethodId, let theirs = r.paymentMethodId else { return true }
                return mine == theirs
            }
        guard !candidates.isEmpty else { return [] }
        let matches = DuplicateDetectionService.findDuplicates(fingerprint: nil, amountMinorUnits: amount, date: date, merchant: merchant,
                                                               receipts: [], transactions: candidates, calendar: calendar)
        let ids = Set(matches.compactMap(\.transactionId))
        return candidates.filter { ids.contains($0.id) }.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }

    /// Keeps the hints current after a save in this session, so an accidental second entry is noticed.
    mutating func recordSaved(_ r: TransactionRecord) {
        byDay[DayKey(day: calendar.startOfDay(for: r.transactionDate), amount: r.amountMinorUnits, currency: r.currencyCode), default: []].append(r)
        recent = Array(([r] + recent.filter { $0.id != r.id }).prefix(config.maximumRecent))
    }

    /// Adds already-stored records (one day fetched on demand) to the duplicate hints, once each.
    mutating func include(_ records: [TransactionRecord]) {
        for r in records {
            let key = DayKey(day: calendar.startOfDay(for: r.transactionDate), amount: r.amountMinorUnits, currency: r.currencyCode)
            if !(byDay[key]?.contains { $0.id == r.id } ?? false) { byDay[key, default: []].append(r) }
        }
    }

    /// After an undo.
    mutating func recordRemoved(_ r: TransactionRecord) {
        let key = DayKey(day: calendar.startOfDay(for: r.transactionDate), amount: r.amountMinorUnits, currency: r.currencyCode)
        byDay[key]?.removeAll { $0.id == r.id }
        recent.removeAll { $0.id == r.id }
    }
}

// MARK: - Drafts

/// Where a value on the form came from, so suggestions look different from what the user chose.
struct QuickCaptureProvenance: Equatable, Sendable {
    var categorySuggested = false
    var paymentMethodSuggested = false
}

enum QuickCaptureDrafts {
    /// A new draft dated now. Expense unless asked otherwise.
    static func new(type: TransactionType = .expense, currencyCode: String, now: Date) -> TransactionDraft {
        var d = TransactionDraft(currencyCode: currencyCode, date: now)
        d.type = type
        return d
    }

    /// A NEW transaction with a past one's everyday details. Gets a fresh id when saved and is dated
    /// `now`. Copies type, amount, currency, merchant, title, refund flag and transfer accounts.
    /// Never copies: receipt, bill payment, transfer group, statement match (stored on the statement
    /// line, keyed by the old id), split or subscription links (keyed by the old id), notes, the
    /// counted-month override, or the source. A category or payment method that no longer exists or
    /// is inactive is left empty for the user to choose, never swapped for another one.
    static func repeating(_ r: TransactionRecord, now: Date, categoryKinds: [UUID: CategoryKind], activeMethodIds: Set<UUID>) -> TransactionDraft {
        var d = TransactionDraft.duplicating(r, date: now)
        d.countedMonthOffset = 0
        d.notes = ""
        if let c = d.categoryId, categoryKinds[c] != r.transactionType.categoryKind { d.categoryId = nil }
        if let m = d.paymentMethodId, !activeMethodIds.contains(m) { d.paymentMethodId = nil }
        if let m = d.transferDestinationPaymentMethodId, !activeMethodIds.contains(m) { d.transferDestinationPaymentMethodId = nil }
        return d
    }

    /// A favorite's details with an empty amount.
    static func from(_ f: QuickCaptureFavorite, now: Date) -> TransactionDraft {
        var d = new(type: f.type, currencyCode: f.currencyCode, now: now)
        d.merchant = f.merchant ?? ""
        if f.merchant == nil { d.title = f.title }
        d.categoryId = f.type.categoryKind == nil ? nil : f.categoryId
        d.paymentMethodId = f.paymentMethodId
        return d
    }

    /// The next entry after "Save and add another": same type, currency, date and account(s);
    /// amount, merchant, title, category, notes, refund and counted month cleared.
    static func next(after saved: TransactionDraft) -> TransactionDraft {
        var d = TransactionDraft(currencyCode: saved.currencyCode, date: saved.date)
        d.type = saved.type
        d.paymentMethodId = saved.paymentMethodId
        d.transferDestinationPaymentMethodId = saved.type == .transfer ? saved.transferDestinationPaymentMethodId : nil
        return d
    }

    /// The editor requires a title or merchant. When the user typed neither, Quick Capture uses the
    /// name of the category the user chose (or accepted), e.g. "Groceries". It never makes up a
    /// merchant. With no category either, the draft is left as it is and the editor's own
    /// "Enter a title or merchant" rule applies.
    static func withTitle(_ draft: TransactionDraft, categoryName: String?) -> TransactionDraft {
        guard draft.resolvedTitle.isEmpty, let name = categoryName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else {
            return draft
        }
        var d = draft
        d.title = name
        return d
    }
}
