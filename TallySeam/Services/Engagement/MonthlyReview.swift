import Foundation

// The monthly review: Money Wrapped for the last full month, with more to look back on. The totals are the ones every
// other screen shows (`FinanceCalculationService`, `MoneyWrappedService`, `TallyInsightsService`,
// `SavingsPlanService`); nothing is worked out a second way here. A part is left out when there is nothing recorded to
// say: missing is never shown as zero, and a comparison needs a full month before it.

struct MonthlyReviewInput: Sendable {
    /// The same input as the story's, so both always agree.
    var wrapped: WrappedInput
    var goals: [SavingsGoalRecord] = []
    /// Bills and subscriptions as they are now.
    var bills: [InsightBillInput] = []
    var snapshots: [SnapshotBalances] = []
    /// Achievements with the time they were earned, when it is known.
    var earned: [(name: String, at: Date)] = []
}

struct MonthlyReview: Equatable, Sendable {
    struct Share: Equatable, Sendable {
        var name: String
        var amountMinorUnits: Int64
        /// Whole percent of the month's spending, rounded down.
        var percent: Int
    }

    struct Change: Equatable, Sendable {
        var name: String
        var amountMinorUnits: Int64
        var previousMinorUnits: Int64
        var differenceMinorUnits: Int64 { amountMinorUnits.subtractingClamped(previousMinorUnits) }
    }

    struct Bills: Equatable, Sendable {
        /// Payments recorded in the month for a bill or subscription, and what they come to in spending.
        var payments: Int
        var paidMinorUnits: Int64
        /// Active subscriptions now, and their monthly cost where an amount is known.
        var subscriptions: Int
        var subscriptionsWithoutAmount: Int
        var monthlyCostMinorUnits: Int64
    }

    struct Goal: Equatable, Sendable, Identifiable {
        var id: UUID
        var title: String
        /// Put toward it in the month, withdrawals taken off.
        var addedMinorUnits: Int64
        /// Whole percent of the target at the end of the month, rounded down.
        var percent: Int
        var isReached: Bool
    }

    /// Two check-ins in a row, like for like.
    struct NetWorthChange: Equatable, Sendable {
        var fromMonth: Int
        var toMonth: Int
        var changeMinorUnits: Int64
    }

    var story: WrappedStory
    /// The largest categories, then the rest as one.
    var categories: [Share] = []
    var otherCategoriesMinorUnits: Int64 = 0
    /// nil when the month before isn't fully recorded.
    var previousSpentMinorUnits: Int64?
    var changes: [Change] = []
    var bills: Bills?
    var goals: [Goal] = []
    var netWorth: NetWorthChange?
    var achievements: [String] = []
    /// A few calm suggestions, each about something that can really be done.
    var nextSteps: [String] = []

    var hasIncome: Bool { story.incomeMinorUnits > 0 }
    var hasSpending: Bool { story.spentMinorUnits > 0 }
    /// Cash flow needs both sides. Without recorded income it would only repeat the spending.
    var hasCashFlow: Bool { hasIncome && hasSpending }
}

enum MonthlyReviewBuilder {
    static let maximumCategories = 5
    static let maximumChanges = 3
    static let maximumNextSteps = 3

    /// Enough was recorded to look back on. A handful of entries on a day or two would make a misleading story.
    static func isMeaningful(_ s: WrappedStory) -> Bool {
        switch s.period {
        case .week: s.entryCount >= 3 && s.activeDays >= 2
        case .month, .year: s.entryCount >= 5 && s.activeDays >= 3
        }
    }

    static func make(_ input: MonthlyReviewInput) -> MonthlyReview {
        let w = input.wrapped
        let story = MoneyWrappedService.story(.month, input: w)
        let finance = FinanceCalculationService(calendar: w.calendar)
        let code = w.currencyCode
        let before = MoneyWrappedService.previousRange(.month, range: story.range, calendar: w.calendar)
        var review = MonthlyReview(story: story)

        let totals = finance.expensesByCategory(w.records, in: story.range, currencyCode: code)
        func name(_ id: UUID?) -> String { id.flatMap { w.categoryNames[$0] } ?? "No category" }
        if story.spentMinorUnits > 0 {
            review.categories = totals.prefix(maximumCategories).map {
                MonthlyReview.Share(name: name($0.key), amountMinorUnits: $0.minorUnits, percent: percent($0.minorUnits, of: story.spentMinorUnits))
            }
            review.otherCategoriesMinorUnits = totals.dropFirst(maximumCategories).map(\.minorUnits).clampedSum()
        }

        if isComparable(before, input: w) {
            review.previousSpentMinorUnits = story.previousSpentMinorUnits
            let previous = Dictionary(finance.expensesByCategory(w.records, in: before, currencyCode: code).map { ($0.key, $0.minorUnits) },
                                      uniquingKeysWith: { a, _ in a })
            let current = Dictionary(totals.map { ($0.key, $0.minorUnits) }, uniquingKeysWith: { a, _ in a })
            // Only categories with a name: "no category" going up says something about sorting, not about spending.
            review.changes = Set(previous.keys).union(current.keys).compactMap { key -> MonthlyReview.Change? in
                guard let id = key, let title = w.categoryNames[id] else { return nil }
                let change = MonthlyReview.Change(name: title, amountMinorUnits: current[key] ?? 0, previousMinorUnits: previous[key] ?? 0)
                return isWorthShowing(change, currencyCode: code) ? change : nil
            }
            .sorted { ($1.differenceMinorUnits.magnitude, $0.name) < ($0.differenceMinorUnits.magnitude, $1.name) }
            .prefix(maximumChanges).map { $0 }
        }

        review.bills = bills(input, range: story.range)
        review.goals = goals(input, range: story.range)
        review.netWorth = netWorth(input, range: story.range)
        review.achievements = input.earned.filter { story.range.contains($0.at) }.sorted { $0.at < $1.at }.map(\.name)
        review.nextSteps = nextSteps(input, story: story)
        return review
    }

    /// The month before can be compared when recording had begun by its first days and it has enough entries itself.
    /// Otherwise "you spent twice as much" would only mean "you recorded twice as much".
    static func isComparable(_ before: DateRange, input: WrappedInput) -> Bool {
        let entries = input.records.filter { $0.currencyCode == input.currencyCode && ($0.transactionType == .expense || $0.transactionType == .income) }
        guard let first = entries.map(\.transactionDate).min(),
              let latestStart = input.calendar.date(byAdding: .day, value: 3, to: before.start), first < latestStart else { return false }
        return entries.filter { before.contains($0.reportingDate(in: input.calendar)) }.count >= 5
    }

    /// At least a tenth more or less, and at least five of the currency's units, so rounding and coffee aren't news.
    private static func isWorthShowing(_ c: MonthlyReview.Change, currencyCode: String) -> Bool {
        let difference = c.differenceMinorUnits.magnitude
        let floor = 5 * TallyInsightsService.pow10(CurrencyMath.exponent(for: currencyCode))
        return difference >= UInt64(floor) && difference >= max(c.amountMinorUnits, c.previousMinorUnits).magnitude / 10
    }

    private static func bills(_ input: MonthlyReviewInput, range: DateRange) -> MonthlyReview.Bills? {
        let w = input.wrapped
        let payments = w.records.filter {
            $0.recurringBillId != nil && $0.transactionType == .expense && !$0.isRefund && $0.currencyCode == w.currencyCode
                && range.contains($0.reportingDate(in: w.calendar))
        }
        let cost = TallyInsightsService.subscriptionCost(TallyInsightsInput(now: w.now, calendar: w.calendar, firstWeekday: w.calendar.firstWeekday,
                                                                            currencyCode: w.currencyCode, records: [], bills: input.bills))
        guard !payments.isEmpty || cost.count > 0 else { return nil }
        return MonthlyReview.Bills(payments: payments.count, paidMinorUnits: payments.map(\.clampedSignedMinorUnits).clampedSum(),
                                   subscriptions: cost.count, subscriptionsWithoutAmount: cost.withoutAmount, monthlyCostMinorUnits: cost.monthlyMinorUnits)
    }

    private static func goals(_ input: MonthlyReviewInput, range: DateRange) -> [MonthlyReview.Goal] {
        let w = input.wrapped
        let untilEnd = w.contributions.filter { $0.date < range.end }
        return input.goals.filter { $0.currencyCode == w.currencyCode }.compactMap { goal in
            let added = untilEnd.filter { $0.goalId == goal.id && range.contains($0.date) }.map(\.amountMinorUnits).clampedSum()
            guard added > 0 else { return nil }
            let p = SavingsPlanService.progress(goal, contributions: untilEnd, now: range.end.addingTimeInterval(-1), calendar: w.calendar)
            return MonthlyReview.Goal(id: goal.id, title: goal.title, addedMinorUnits: added, percent: percent(p.savedMinorUnits, of: goal.targetMinorUnits),
                                      isReached: p.isReached)
        }
        .sorted { ($1.addedMinorUnits, $0.title) < ($0.addedMinorUnits, $1.title) }
    }

    /// The month's check-in against the one of the month before, both in this currency. Two check-ins further apart
    /// aren't a month's change, so then there is none.
    private static func netWorth(_ input: MonthlyReviewInput, range: DateRange) -> MonthlyReview.NetWorthChange? {
        let calendar = input.wrapped.calendar
        let month = SnapshotMonth.key(for: range.start, calendar: calendar)
        guard let start = calendar.date(byAdding: .month, value: -1, to: range.start) else { return nil }
        let before = SnapshotMonth.key(for: start, calendar: calendar)
        let mine = input.snapshots.filter { $0.currencyCode == input.wrapped.currencyCode }
        guard let to = mine.first(where: { $0.month == month }), let from = mine.first(where: { $0.month == before }) else { return nil }
        return MonthlyReview.NetWorthChange(fromMonth: before, toMonth: month,
                                            changeMinorUnits: NetWorth(to).netWorthMinorUnits.subtractingClamped(NetWorth(from).netWorthMinorUnits))
    }

    private static func nextSteps(_ input: MonthlyReviewInput, story: WrappedStory) -> [String] {
        let w = input.wrapped
        var steps: [String] = []
        let unsorted = w.records.filter { $0.transactionType == .expense && $0.categoryId == nil && story.range.contains($0.reportingDate(in: w.calendar)) }.count
        if unsorted > 0 {
            steps.append(unsorted == 1 ? "1 expense has no category yet. Adding one makes the next review clearer."
                         : "\(unsorted) expenses have no category yet. Adding them makes the next review clearer.")
        }
        // Only for someone who reviews their days: for anyone else this would be a list of things they never asked for.
        // Days before anything was recorded or reviewed aren't open, they are from before TallySeam.
        let begun = [w.records.map(\.transactionDate).min().map { DayKey($0, calendar: w.calendar) }, w.reviewedDays.min()].compactMap { $0 }.min()
        let firstDay = DayKey(story.range.start, calendar: w.calendar)
        let open = max(firstDay, begun ?? firstDay).days(to: DayKey(story.range.end, calendar: w.calendar)) - story.reviewedDays
        if story.reviewedDays > 0, open > 0 {
            steps.append(open == 1 ? "1 day is still open to review, whenever it suits you." : "\(open) days are still open to review, whenever it suits you.")
        }
        let thisMonth = SnapshotMonth.key(for: w.now, calendar: w.calendar)
        if !input.snapshots.isEmpty, !input.snapshots.contains(where: { $0.month == thisMonth && $0.currencyCode == w.currencyCode }) {
            steps.append("Update your balances to see how this month goes.")
        }
        return Array(steps.prefix(maximumNextSteps))
    }

    static func percent(_ part: Int64, of whole: Int64) -> Int {
        guard whole > 0, part > 0 else { return 0 }
        return min(100, Int((Decimal(part) / Decimal(whole) * 100 as NSDecimalNumber).doubleValue.rounded(.down)))
    }
}
