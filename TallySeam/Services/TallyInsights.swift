import Foundation

// Tally Intelligence (Momentum Phase 13): a weekly report, category trends, unusual expenses, charges that look
// recurring, and what subscriptions cost.
//
// Everything here is pure and deterministic. Every figure is a total, a difference or a ratio of the user's own
// records under the same rules as every other total (expenses only, refunds subtract, transfers and adjustments never
// count, one currency, nothing converted). Nothing is estimated, invented or stored; an insight is recomputed each time.

// MARK: Results

struct WeeklyReport: Equatable, Sendable {
    var currencyCode: String
    /// The last completed week, start inclusive, end exclusive.
    var week: DateRange
    var spentMinorUnits: Int64
    var previousWeekMinorUnits: Int64
    /// Average of the four weeks before `week`, rounded down. nil until those four weeks have any spending.
    var fourWeekAverageMinorUnits: Int64?
    var transactionCount: Int
    /// Days in the week without any expense recorded.
    var daysWithoutSpending: Int
    var topCategories: [CategoryShare]
    var largestExpense: ExpenseHighlight?
    /// Spending in other currencies that week, counted and never converted.
    var otherCurrencyCount: Int

    var changeFromPreviousWeek: Int64 { spentMinorUnits.subtractingClamped(previousWeekMinorUnits) }
}

struct CategoryShare: Equatable, Sendable, Identifiable {
    var categoryId: UUID?
    var minorUnits: Int64
    /// Of the week's spending, 0...1. For display only.
    var share: Double
    var id: String { categoryId?.uuidString ?? "none" }
}

struct ExpenseHighlight: Equatable, Sendable {
    var transactionId: UUID
    var title: String
    var minorUnits: Int64
    var date: Date
    var categoryId: UUID?
}

struct CategoryTrend: Equatable, Sendable, Identifiable {
    var categoryId: UUID?
    /// This month up to now.
    var thisPeriodMinorUnits: Int64
    /// Last month over the same number of days.
    var lastPeriodMinorUnits: Int64
    var id: String { categoryId?.uuidString ?? "none" }
    var differenceMinorUnits: Int64 { thisPeriodMinorUnits.subtractingClamped(lastPeriodMinorUnits) }
    /// Relative change, for display. nil when last period was zero.
    var change: Double? {
        guard lastPeriodMinorUnits > 0 else { return nil }
        return Double(differenceMinorUnits) / Double(lastPeriodMinorUnits)
    }
}

struct UnusualExpense: Equatable, Sendable, Identifiable {
    var transactionId: UUID
    var title: String
    var categoryId: UUID?
    var minorUnits: Int64
    var date: Date
    /// The category's typical (median) expense before this one.
    var typicalMinorUnits: Int64
    /// How many earlier expenses the typical amount is based on.
    var basedOn: Int
    var id: UUID { transactionId }
    /// `minorUnits` ÷ `typicalMinorUnits`, rounded down to a whole number. For display.
    var multiple: Int64 { typicalMinorUnits > 0 ? minorUnits / typicalMinorUnits : 0 }
}

enum RecurringCadence: String, Sendable, Equatable {
    case weekly, monthly, yearly

    var title: String {
        switch self {
        case .weekly: "Weekly"
        case .monthly: "Monthly"
        case .yearly: "Yearly"
        }
    }
}

/// Expenses at one merchant that repeat at a steady interval and similar amount, and aren't a bill yet.
struct RecurringCandidate: Equatable, Sendable, Identifiable {
    var merchant: String
    var cadence: RecurringCadence
    var occurrences: Int
    /// The middle amount of the occurrences.
    var typicalMinorUnits: Int64
    var lastDate: Date
    var id: String { "\(merchant.lowercased())-\(cadence.rawValue)" }
}

struct SubscriptionCost: Equatable, Sendable {
    var currencyCode: String
    var count: Int
    /// Bills marked as subscriptions without an expected amount: counted, not included.
    var withoutAmount: Int
    var monthlyMinorUnits: Int64
    var yearlyMinorUnits: Int64
}

/// A bill whose latest payment was higher than the one before.
struct PriceIncrease: Equatable, Sendable, Identifiable {
    var billId: UUID
    var title: String
    var previousMinorUnits: Int64
    var latestMinorUnits: Int64
    var latestDate: Date
    var id: UUID { billId }
    var increaseMinorUnits: Int64 { latestMinorUnits.subtractingClamped(previousMinorUnits) }
}

struct TallyInsightsReport: Equatable, Sendable {
    var currencyCode: String
    var week: WeeklyReport
    var trends: [CategoryTrend]
    var unusual: [UnusualExpense]
    var recurring: [RecurringCandidate]
    var subscriptions: SubscriptionCost
    var priceIncreases: [PriceIncrease]

    var isEmpty: Bool {
        week.spentMinorUnits == 0 && week.previousWeekMinorUnits == 0 && trends.isEmpty && unusual.isEmpty && recurring.isEmpty
            && subscriptions.count == 0 && priceIncreases.isEmpty
    }
}

// MARK: Inputs

/// A bill as insights need it.
struct InsightBillInput: Equatable, Sendable {
    var id: UUID
    var title: String
    var expectedAmountMinorUnits: Int64?
    var currencyCode: String
    var rule: RecurrenceRule
    var customIntervalDays: Int?
    var isActive: Bool
    var isSubscription: Bool
}

struct TallyInsightsInput: Sendable {
    var now: Date
    var calendar: Calendar
    /// 1 = Sunday ... 7 = Saturday.
    var firstWeekday: Int
    var currencyCode: String
    /// Personal records (split expenses as the user's share), all currencies.
    var records: [TransactionRecord]
    var bills: [InsightBillInput]
    /// What was really paid, by transaction, for the payments whose record above holds only a part (a split or a loan
    /// payment). Prices are compared on it.
    var paidAmounts: [UUID: Int64] = [:]
}

struct TallyInsightsConfig: Sendable {
    /// A category trend is shown when it changed by at least this fraction...
    var trendMinimumChange = 0.25
    /// ...and by at least this many whole currency units.
    var trendMinimumUnits: Int64 = 20
    /// Recent window searched for unusual expenses.
    var unusualWindowDays = 14
    /// History the typical amount comes from.
    var unusualHistoryDays = 180
    /// Earlier expenses needed in a category before anything is called unusual.
    var unusualMinimumHistory = 6
    /// An expense is unusual when it's at least this many times the typical amount...
    var unusualMinimumMultiple: Int64 = 3
    /// ...and above the median by this many median absolute deviations.
    var unusualDeviations: Int64 = 4
    /// History searched for recurring charges.
    var recurringHistoryDays = 400
    var recurringMinimumOccurrences = 3
    /// Occurrences' amounts within this fraction of their middle amount.
    var recurringAmountTolerance = 0.10
    /// Listed at most.
    var maximumItems = 5
}

// MARK: Engine

enum TallyInsightsService {
    static func evaluate(_ input: TallyInsightsInput, config: TallyInsightsConfig = TallyInsightsConfig()) -> TallyInsightsReport {
        let expenses = input.records.filter { $0.transactionType == .expense && $0.currencyCode == input.currencyCode }
        return TallyInsightsReport(
            currencyCode: input.currencyCode,
            week: weeklyReport(input, expenses: expenses),
            trends: trends(input, expenses: expenses, config: config),
            unusual: unusual(input, expenses: expenses, config: config),
            recurring: recurring(input, expenses: expenses, config: config),
            subscriptions: subscriptionCost(input),
            priceIncreases: priceIncreases(input, expenses: expenses, config: config))
    }

    // MARK: Weekly report

    static func weekRange(containing date: Date, calendar: Calendar, firstWeekday: Int) -> DateRange {
        var cal = calendar
        cal.firstWeekday = (1...7).contains(firstWeekday) ? firstWeekday : calendar.firstWeekday
        if let interval = cal.dateInterval(of: .weekOfYear, for: date) {
            return DateRange(start: interval.start, end: interval.end)
        }
        let start = cal.startOfDay(for: date)
        return DateRange(start: start, end: cal.date(byAdding: .day, value: 7, to: start) ?? start)
    }

    private static func shifted(_ range: DateRange, weeks: Int, calendar: Calendar) -> DateRange {
        DateRange(start: calendar.date(byAdding: .day, value: 7 * weeks, to: range.start) ?? range.start,
                  end: calendar.date(byAdding: .day, value: 7 * weeks, to: range.end) ?? range.end)
    }

    private static func spent(_ expenses: [TransactionRecord], in range: DateRange, calendar: Calendar) -> Int64 {
        expenses.filter { range.contains($0.reportingDate(in: calendar)) }.map(\.clampedSignedMinorUnits).clampedSum()
    }

    static func weeklyReport(_ input: TallyInsightsInput, expenses: [TransactionRecord]) -> WeeklyReport {
        let calendar = input.calendar
        let thisWeek = weekRange(containing: input.now, calendar: calendar, firstWeekday: input.firstWeekday)
        let week = shifted(thisWeek, weeks: -1, calendar: calendar)
        let inWeek = expenses.filter { week.contains($0.reportingDate(in: calendar)) }
        let spentNow = inWeek.map(\.clampedSignedMinorUnits).clampedSum()
        let previous = spent(expenses, in: shifted(week, weeks: -1, calendar: calendar), calendar: calendar)
        let earlier = (1...4).map { spent(expenses, in: shifted(week, weeks: -$0, calendar: calendar), calendar: calendar) }
        let average: Int64? = earlier.contains { $0 != 0 } ? earlier.clampedSum() / 4 : nil

        var byCategory: [UUID?: Int64] = [:]
        for r in inWeek { byCategory[r.categoryId, default: 0] = byCategory[r.categoryId, default: 0].addingClamped(r.clampedSignedMinorUnits) }
        let top = byCategory.filter { $0.value > 0 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : ($0.key?.uuidString ?? "") < ($1.key?.uuidString ?? "") }
            .prefix(3)
            .map { CategoryShare(categoryId: $0.key, minorUnits: $0.value, share: spentNow > 0 ? min(1, Double($0.value) / Double(spentNow)) : 0) }

        let largest = inWeek.filter { !$0.isRefund }
            .max { $0.amountMinorUnits != $1.amountMinorUnits ? $0.amountMinorUnits < $1.amountMinorUnits : $0.id.uuidString > $1.id.uuidString }
            .map { ExpenseHighlight(transactionId: $0.id, title: $0.merchant?.isEmpty == false ? $0.merchant! : $0.title,
                                    minorUnits: CurrencyMath.clampedAmount($0.amountMinorUnits), date: $0.transactionDate, categoryId: $0.categoryId) }

        var daysWithSpending = Set<DayKey>()
        for r in inWeek where !r.isRefund { daysWithSpending.insert(DayKey(r.reportingDate(in: calendar), calendar: calendar)) }
        let dayCount = calendar.dateComponents([.day], from: week.start, to: week.end).day ?? 7
        let otherCurrency = input.records.filter {
            $0.transactionType == .expense && $0.currencyCode != input.currencyCode && week.contains($0.reportingDate(in: calendar))
        }.count

        return WeeklyReport(currencyCode: input.currencyCode, week: week, spentMinorUnits: spentNow, previousWeekMinorUnits: previous,
                            fourWeekAverageMinorUnits: average, transactionCount: inWeek.count,
                            daysWithoutSpending: max(0, dayCount - daysWithSpending.count), topCategories: Array(top),
                            largestExpense: largest, otherCurrencyCount: otherCurrency)
    }

    // MARK: Trends

    /// This month so far against last month over the same number of days, per category.
    static func trends(_ input: TallyInsightsInput, expenses: [TransactionRecord], config: TallyInsightsConfig) -> [CategoryTrend] {
        let calendar = input.calendar
        let month = calendar.monthRange(containing: input.now)
        let tomorrow = calendar.startOfDay(for: calendar.date(byAdding: .day, value: 1, to: input.now) ?? input.now)
        let thisPeriod = DateRange(start: month.start, end: min(tomorrow, month.end))
        let days = calendar.dateComponents([.day], from: thisPeriod.start, to: thisPeriod.end).day ?? 0
        guard days >= 7, let lastStart = calendar.date(byAdding: .month, value: -1, to: month.start) else { return [] }
        let lastMonth = DateRange(start: lastStart, end: month.start)
        let lastEnd = min(calendar.date(byAdding: .day, value: days, to: lastStart) ?? month.start, lastMonth.end)
        let lastPeriod = DateRange(start: lastStart, end: lastEnd)

        var now: [UUID?: Int64] = [:], before: [UUID?: Int64] = [:]
        for r in expenses {
            let d = r.reportingDate(in: calendar)
            if thisPeriod.contains(d) { now[r.categoryId, default: 0] = now[r.categoryId, default: 0].addingClamped(r.clampedSignedMinorUnits) }
            else if lastPeriod.contains(d) { before[r.categoryId, default: 0] = before[r.categoryId, default: 0].addingClamped(r.clampedSignedMinorUnits) }
        }
        let minimum = config.trendMinimumUnits.multipliedClamped(by: pow10(CurrencyMath.exponent(for: input.currencyCode)))
        let keys = Set(now.keys).union(before.keys)
        return keys.compactMap { key -> CategoryTrend? in
            let t = CategoryTrend(categoryId: key, thisPeriodMinorUnits: max(0, now[key] ?? 0), lastPeriodMinorUnits: max(0, before[key] ?? 0))
            guard t.differenceMinorUnits.magnitudeClamped >= minimum else { return nil }
            if let change = t.change { guard abs(change) >= config.trendMinimumChange else { return nil } }
            return t
        }
        .sorted { a, b in
            let x = a.differenceMinorUnits.magnitudeClamped, y = b.differenceMinorUnits.magnitudeClamped
            return x != y ? x > y : a.id < b.id
        }
        .prefix(config.maximumItems).map { $0 }
    }

    // MARK: Unusual expenses

    /// Expenses from the last `unusualWindowDays` days far above what the category usually costs. "Usually" is the
    /// category's expenses in the `unusualHistoryDays` before that window, so a run of large expenses can't make
    /// itself look usual.
    static func unusual(_ input: TallyInsightsInput, expenses: [TransactionRecord], config: TallyInsightsConfig) -> [UnusualExpense] {
        let calendar = input.calendar
        let today = calendar.startOfDay(for: input.now)
        guard let windowStart = calendar.date(byAdding: .day, value: -(config.unusualWindowDays - 1), to: today),
              let historyStart = calendar.date(byAdding: .day, value: -config.unusualHistoryDays, to: windowStart),
              let end = calendar.date(byAdding: .day, value: 1, to: today) else { return [] }
        var recent: [UUID?: [TransactionRecord]] = [:]
        var history: [UUID?: [Int64]] = [:]
        for r in expenses where !r.isRefund && r.amountMinorUnits > 0 {
            let d = r.reportingDate(in: calendar)
            if d >= windowStart && d < end {
                recent[r.categoryId, default: []].append(r)
            } else if d >= historyStart && d < windowStart {
                history[r.categoryId, default: []].append(CurrencyMath.clampedAmount(r.amountMinorUnits))
            }
        }
        var found: [UnusualExpense] = []
        for (category, items) in recent {
            guard let earlier = history[category], earlier.count >= config.unusualMinimumHistory else { continue }
            let typical = median(earlier)
            let spread = median(earlier.map { $0.subtractingClamped(typical).magnitudeClamped })
            guard typical > 0 else { continue }
            for r in items {
                let amount = CurrencyMath.clampedAmount(r.amountMinorUnits)
                guard amount >= typical.multipliedClamped(by: config.unusualMinimumMultiple),
                      amount.subtractingClamped(typical) > spread.multipliedClamped(by: config.unusualDeviations) else { continue }
                found.append(UnusualExpense(transactionId: r.id, title: r.merchant?.isEmpty == false ? r.merchant! : r.title, categoryId: category,
                                            minorUnits: amount, date: r.transactionDate, typicalMinorUnits: typical, basedOn: earlier.count))
            }
        }
        return found.sorted { $0.date != $1.date ? $0.date > $1.date : $0.transactionId.uuidString < $1.transactionId.uuidString }
            .prefix(config.maximumItems).map { $0 }
    }

    /// The middle value; for an even count, the lower of the two middle values (never a made-up amount).
    static func median(_ values: [Int64]) -> Int64 {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[(sorted.count - 1) / 2]
    }

    // MARK: Recurring charges

    static func merchantKey(_ name: String) -> String {
        let lowered = name.lowercased().components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        // Drop trailing reference numbers ("store 0142", "#88").
        var words = lowered
        while let last = words.last, words.count > 1, last.allSatisfy({ $0.isNumber || $0 == "#" || $0 == "*" }) { words.removeLast() }
        return words.joined(separator: " ")
    }

    static func recurring(_ input: TallyInsightsInput, expenses: [TransactionRecord], config: TallyInsightsConfig) -> [RecurringCandidate] {
        let calendar = input.calendar
        guard let start = calendar.date(byAdding: .day, value: -config.recurringHistoryDays, to: input.now) else { return [] }
        let billKeys = Set(input.bills.filter(\.isActive).map { merchantKey($0.title) })
        var groups: [String: [TransactionRecord]] = [:]
        var names: [String: String] = [:]
        for r in expenses where !r.isRefund && r.recurringBillId == nil && r.amountMinorUnits > 0 {
            guard let merchant = r.merchant?.trimmingCharacters(in: .whitespacesAndNewlines), !merchant.isEmpty else { continue }
            let d = r.reportingDate(in: calendar)
            guard d >= start, d <= input.now else { continue }
            let key = merchantKey(merchant)
            guard !key.isEmpty, !billKeys.contains(key) else { continue }
            groups[key, default: []].append(r)
            names[key] = names[key] ?? merchant
        }
        var result: [RecurringCandidate] = []
        for (key, items) in groups where items.count >= config.recurringMinimumOccurrences {
            let sorted = items.sorted { $0.transactionDate < $1.transactionDate }
            let gaps = zip(sorted, sorted.dropFirst()).map {
                calendar.dateComponents([.day], from: calendar.startOfDay(for: $0.transactionDate), to: calendar.startOfDay(for: $1.transactionDate)).day ?? 0
            }
            guard let cadence = cadence(gaps) else { continue }
            let amounts = sorted.map { CurrencyMath.clampedAmount($0.amountMinorUnits) }
            let middle = median(amounts)
            let tolerance = Int64(Double(middle) * config.recurringAmountTolerance)
            guard middle > 0, amounts.allSatisfy({ $0.subtractingClamped(middle).magnitudeClamped <= tolerance }) else { continue }
            result.append(RecurringCandidate(merchant: names[key] ?? key, cadence: cadence, occurrences: sorted.count, typicalMinorUnits: middle,
                                             lastDate: sorted.last?.transactionDate ?? input.now))
        }
        return result.sorted { $0.lastDate != $1.lastDate ? $0.lastDate > $1.lastDate : $0.id < $1.id }.prefix(config.maximumItems).map { $0 }
    }

    /// Every gap fits one cadence.
    static func cadence(_ gaps: [Int]) -> RecurringCadence? {
        guard !gaps.isEmpty else { return nil }
        if gaps.allSatisfy({ (6...8).contains($0) }) { return .weekly }
        if gaps.allSatisfy({ (27...34).contains($0) }) { return .monthly }
        if gaps.allSatisfy({ (358...372).contains($0) }) { return .yearly }
        return nil
    }

    // MARK: Subscriptions

    static func subscriptionCost(_ input: TallyInsightsInput) -> SubscriptionCost {
        let subs = input.bills.filter { $0.isActive && $0.isSubscription && $0.currencyCode == input.currencyCode }
        var monthly: Int64 = 0, yearly: Int64 = 0, missing = 0
        for b in subs {
            guard let m = SubscriptionMath.monthlyAmount(expected: b.expectedAmountMinorUnits, rule: b.rule, customDays: b.customIntervalDays),
                  let y = SubscriptionMath.yearlyAmount(expected: b.expectedAmountMinorUnits, rule: b.rule, customDays: b.customIntervalDays) else {
                missing += 1
                continue
            }
            monthly = monthly.addingClamped(m)
            yearly = yearly.addingClamped(y)
        }
        return SubscriptionCost(currencyCode: input.currencyCode, count: subs.count, withoutAmount: missing, monthlyMinorUnits: monthly,
                                yearlyMinorUnits: yearly)
    }

    /// Bills whose two latest linked payments went up.
    static func priceIncreases(_ input: TallyInsightsInput, expenses: [TransactionRecord], config: TallyInsightsConfig) -> [PriceIncrease] {
        let active = Dictionary(input.bills.filter(\.isActive).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var paid: [UUID: [TransactionRecord]] = [:]
        for r in expenses where !r.isRefund {
            guard let id = r.recurringBillId, active[id] != nil else { continue }
            paid[id, default: []].append(r)
        }
        var result: [PriceIncrease] = []
        for (id, items) in paid where items.count >= 2 {
            let sorted = items.sorted { $0.transactionDate != $1.transactionDate ? $0.transactionDate < $1.transactionDate : $0.id.uuidString < $1.id.uuidString }
            let latest = sorted[sorted.count - 1], previous = sorted[sorted.count - 2]
            func paid(_ r: TransactionRecord) -> Int64 { CurrencyMath.clampedAmount(input.paidAmounts[r.id] ?? r.amountMinorUnits) }
            let a = paid(previous), b = paid(latest)
            guard b > a, let bill = active[id] else { continue }
            result.append(PriceIncrease(billId: id, title: bill.title, previousMinorUnits: a, latestMinorUnits: b, latestDate: latest.transactionDate))
        }
        return result.sorted { $0.latestDate != $1.latestDate ? $0.latestDate > $1.latestDate : $0.billId.uuidString < $1.billId.uuidString }
            .prefix(config.maximumItems).map { $0 }
    }

    static func pow10(_ exponent: Int) -> Int64 {
        var v: Int64 = 1
        for _ in 0..<max(0, min(exponent, 6)) { v = v.multipliedClamped(by: 10) }
        return v
    }
}
