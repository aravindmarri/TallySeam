import Foundation

/// Value snapshot of a `Budget` for pure calculations.
struct BudgetRecord: Hashable, Sendable, Identifiable {
    var id: UUID
    /// nil = overall spending.
    var categoryId: UUID?
    var amountMinorUnits: Int64
    var currencyCode: String
    var effectiveStartMonth: Date
    var isActive: Bool

    init(id: UUID = UUID(), categoryId: UUID?, amountMinorUnits: Int64, currencyCode: String = CurrencyMath.defaultCode,
         effectiveStartMonth: Date, isActive: Bool = true) {
        self.id = id; self.categoryId = categoryId; self.amountMinorUnits = amountMinorUnits
        self.currencyCode = currencyCode; self.effectiveStartMonth = effectiveStartMonth; self.isActive = isActive
    }
}

extension Budget {
    /// The limit is clamped to 0...CurrencyMath.maximumMinorUnits; the stored value is not changed.
    var record: BudgetRecord {
        BudgetRecord(id: id, categoryId: categoryId, amountMinorUnits: CurrencyMath.clampedAmount(amountMinorUnits), currencyCode: currencyCode,
                     effectiveStartMonth: effectiveStartMonth, isActive: isActive)
    }
}

enum BudgetStatus: Equatable, Sendable {
    case onTrack, nearLimit, over
}

struct BudgetProgress: Identifiable, Hashable, Sendable {
    /// Over a year its amount is the monthly limits added up.
    var budget: BudgetRecord
    /// Net expenses for the month, or for the year's months (refunds subtracted). Can be negative if refunds exceed spending.
    var spentMinorUnits: Int64
    var id: UUID { budget.id }

    /// Negative when over budget.
    var remainingMinorUnits: Int64 { budget.amountMinorUnits.subtractingClamped(spentMinorUnits) }

    /// Spent ÷ limit, never below 0. May exceed 1 when over budget.
    var fraction: Double {
        guard budget.amountMinorUnits > 0 else { return 0 }
        return max(0, Double(spentMinorUnits) / Double(budget.amountMinorUnits))
    }

    /// `fraction` as a whole percentage, capped at 100,000% so the conversion to Int can't trap.
    var percentUsed: Int { Int((min(fraction, 1_000) * 100).rounded()) }

    var status: BudgetStatus {
        if spentMinorUnits > budget.amountMinorUnits { return .over }
        // Exact Decimal comparison (no floating-point edge cases, no overflow): spent ≥ 80% of the limit.
        if Decimal(spentMinorUnits) * 5 >= Decimal(budget.amountMinorUnits) * 4 { return .nearLimit }
        return .onTrack
    }
}

/// Budget progress from stored transactions. Uses the same rules as every other total:
/// expenses only, refunds subtract, transfers and adjustments never count, and only transactions
/// in the budget's own currency are included (no conversion).
struct BudgetCalculationService: Sendable {
    var finance: FinanceCalculationService

    init(finance: FinanceCalculationService = FinanceCalculationService()) { self.finance = finance }

    /// Active budgets that apply to the month containing `month`, overall budgets first,
    /// then by amount spent (largest first).
    func progress(budgets: [BudgetRecord], records: [TransactionRecord], month: Date) -> [BudgetProgress] {
        let range = finance.calendar.monthRange(containing: month)
        let applicable = budgets.filter { $0.isActive && finance.calendar.monthRange(containing: $0.effectiveStartMonth).start <= range.start }
        var byCurrency: [String: [UUID?: Int64]] = [:]
        var overall: [String: Int64] = [:]
        for code in Set(applicable.map(\.currencyCode)) {
            byCurrency[code] = Dictionary(uniqueKeysWithValues: finance.expensesByCategoryIncludingNegative(records, in: range, currencyCode: code))
            overall[code] = finance.summary(of: records, in: range, currencyCode: code).expenseMinorUnits
        }
        return applicable.map { b in
            let spent = b.categoryId.map { byCurrency[b.currencyCode]?[$0] ?? 0 } ?? overall[b.currencyCode] ?? 0
            return BudgetProgress(budget: b, spentMinorUnits: spent)
        }
        .sorted(by: Self.comesFirst)
    }

    /// The same over a year. Each budget's monthly limit is added up for the months it applies to, from the month it
    /// began, and set against the spending of those same months. Months that haven't started have no limit yet, so a
    /// year in progress is measured through the month of `now`, and a year to come has no progress at all.
    /// One pass over the records.
    func progress(budgets: [BudgetRecord], records: [TransactionRecord], year: DateRange, now: Date) -> [BudgetProgress] {
        let calendar = finance.calendar
        let months = calendar.months(in: year).filter { $0.start <= now }
        let applicable = budgets.compactMap { b -> (budget: BudgetRecord, first: Int)? in
            guard b.isActive else { return nil }
            let start = calendar.monthRange(containing: b.effectiveStartMonth).start
            return months.firstIndex { start <= $0.start }.map { (b, $0) }
        }
        guard !applicable.isEmpty else { return [] }

        struct Line: Hashable { var currencyCode: String; var categoryId: UUID? }
        let codes = Set(applicable.map(\.budget.currencyCode))
        var overall: [String: [Int64]] = [:]
        var byCategory: [Line: [Int64]] = [:]
        let none = [Int64](repeating: 0, count: months.count)
        for r in records where r.transactionType == .expense && codes.contains(r.currencyCode) {
            guard let i = FinanceCalculationService.index(of: r.reportingDate(in: calendar), in: months) else { continue }
            let amount = r.clampedSignedMinorUnits
            overall[r.currencyCode, default: none][i] = overall[r.currencyCode, default: none][i].addingClamped(amount)
            guard let category = r.categoryId else { continue }
            let line = Line(currencyCode: r.currencyCode, categoryId: category)
            byCategory[line, default: none][i] = byCategory[line, default: none][i].addingClamped(amount)
        }

        return applicable.map { item in
            var total = item.budget
            total.amountMinorUnits = (item.first..<months.count).reduce(Int64(0)) { sum, _ in sum.addingClamped(item.budget.amountMinorUnits) }
            let code = item.budget.currencyCode
            let spent = item.budget.categoryId == nil ? overall[code] : byCategory[Line(currencyCode: code, categoryId: item.budget.categoryId)]
            return BudgetProgress(budget: total, spentMinorUnits: (spent ?? none)[item.first...].reduce(Int64(0)) { $0.addingClamped($1) })
        }
        .sorted(by: Self.comesFirst)
    }

    /// Overall budgets first, then the most spent.
    private static func comesFirst(_ a: BudgetProgress, _ b: BudgetProgress) -> Bool {
        if (a.budget.categoryId == nil) != (b.budget.categoryId == nil) { return a.budget.categoryId == nil }
        if a.spentMinorUnits != b.spentMinorUnits { return a.spentMinorUnits > b.spentMinorUnits }
        return a.id.uuidString < b.id.uuidString
    }
}

extension FinanceCalculationService {
    /// Net expense per category including categories whose refunds exceed spending.
    func expensesByCategoryIncludingNegative(_ records: [TransactionRecord], in range: DateRange, currencyCode: String) -> [(UUID?, Int64)] {
        var totals: [UUID?: Int64] = [:]
        for r in records where r.transactionType == .expense && r.currencyCode == currencyCode && range.contains(r.reportingDate(in: calendar)) {
            totals[r.categoryId, default: 0] = totals[r.categoryId, default: 0].addingClamped(r.clampedSignedMinorUnits)
        }
        return totals.map { ($0.key, $0.value) }
    }
}
