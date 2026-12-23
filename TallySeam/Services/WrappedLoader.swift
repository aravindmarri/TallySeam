import Foundation
import SwiftData

/// The first day of the week the person chose in Settings: 1 = Sunday … 7 = Saturday, as `Calendar.firstWeekday` counts.
enum WeekStart {
    static let choices = Array(1...7)

    /// The stored day, or `fallback` when the stored value isn't a weekday.
    static func valid(_ stored: Int, or fallback: Int = Calendar.current.firstWeekday) -> Int { choices.contains(stored) ? stored : fallback }

    static func name(_ day: Int, calendar: Calendar = .current) -> String { calendar.standaloneWeekdaySymbols[valid(day, or: 1) - 1] }

    /// The seven days in the order a row of weekdays shows them.
    static func order(from first: Int) -> [Int] { (0..<7).map { (valid(first, or: 1) - 1 + $0) % 7 + 1 } }
}

/// Reads what Money Wrapped and the monthly review tell from. The same steps Reports and Home take before adding up:
/// only one's own share of a split, and confirmed purposes, so every screen shows the same totals.
@MainActor
enum WrappedLoader {
    /// Weeks begin on the day chosen in TallySeam.
    static func weekCalendar(_ base: Calendar, settings: AppSettings?) -> Calendar {
        var calendar = base
        if let day = settings?.firstDayOfWeek { calendar.firstWeekday = WeekStart.valid(day, or: base.firstWeekday) }
        return calendar
    }

    static func appSettings(_ context: ModelContext) -> AppSettings? { try? context.fetch(FetchDescriptor<AppSettings>()).first }

    static func reportingRecords(_ transactions: [MoneyTransaction], context: ModelContext) throws -> [TransactionRecord] {
        let splits = try context.fetch(FetchDescriptor<TransactionSplit>()).map(\.value)
        let ledger = try context.fetch(FetchDescriptor<SplitLedgerEntry>()).map(\.value)
        return LedgerReporting.reportingRecords(SplitMath.personalRecords(transactions.map(\.record), splits: splits, ledger: ledger),
                                                ledger: try LiabilityRepository.reportingLedger(context: context))
    }

    static func input(context: ModelContext, now: Date, calendar base: Calendar) throws -> WrappedInput {
        let settings = appSettings(context)
        let goals = try context.fetch(FetchDescriptor<SavingsGoal>())
        return WrappedInput(
            records: try reportingRecords(try context.fetch(FetchDescriptor<MoneyTransaction>()), context: context),
            categoryNames: Dictionary(try context.fetch(FetchDescriptor<SpendingCategory>()).map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
            reviewedDays: Set(try context.fetch(FetchDescriptor<DailyFinancialReview>()).filter { $0.firstReviewedAt != nil }.compactMap { DayKey(string: $0.dayKey) }),
            contributions: try context.fetch(FetchDescriptor<GoalContribution>()).map(\.record),
            goalCurrencies: Dictionary(goals.map { ($0.id, $0.currencyCode) }, uniquingKeysWith: { a, _ in a }),
            currencyCode: settings?.preferredCurrencyCode ?? CurrencyMath.defaultCode, now: now, calendar: weekCalendar(base, settings: settings))
    }

    static func monthlyReview(context: ModelContext, achievements: any TallyAchievementRecordStore, now: Date, calendar: Calendar) throws -> MonthlyReview {
        let categories = try context.fetch(FetchDescriptor<SpendingCategory>())
        let subscriptions = Set(categories.filter { SubscriptionMath.isSubscriptionCategory(name: $0.name, symbol: $0.symbol, kind: $0.kind) }.map(\.id))
        let bills = try context.fetch(FetchDescriptor<RecurringBill>()).map {
            InsightBillInput(id: $0.id, title: $0.title, expectedAmountMinorUnits: $0.expectedAmountMinorUnits, currencyCode: $0.currencyCode,
                             rule: $0.recurrenceRule, customIntervalDays: $0.customIntervalDays, isActive: $0.isActive,
                             isSubscription: $0.categoryId.map(subscriptions.contains) ?? false)
        }
        // Without its own date an old achievement could be anyone's month; those found in earlier records are left out.
        let earned = ((try? achievements.allFacts()) ?? []).filter { $0.kind == .earned && $0.origin == .live }
            .compactMap { fact in fact.achievement.map { (name: TallyAchievementService.definition($0).name, at: fact.occurredAt) } }
        return MonthlyReviewBuilder.make(MonthlyReviewInput(
            wrapped: try input(context: context, now: now, calendar: calendar),
            goals: try context.fetch(FetchDescriptor<SavingsGoal>()).map(\.record), bills: bills,
            snapshots: try context.fetch(FetchDescriptor<MonthlySnapshot>()).map(\.balances), earned: earned))
    }

    /// Whether the period looked back on at `date` has enough in it for a review. Reads only the records around it.
    static func facts(_ period: WrappedPeriod, at date: Date, context: ModelContext, calendar base: Calendar) throws -> ReviewPeriodFacts {
        let settings = appSettings(context)
        let calendar = weekCalendar(base, settings: settings)
        let range = MoneyWrappedService.range(period, now: date, calendar: calendar)
        // A transaction can count in the month before or after its own date.
        let start = range.start.addingTimeInterval(-62 * 86_400), end = range.end.addingTimeInterval(62 * 86_400)
        let nearby = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.transactionDate >= start && $0.transactionDate < end }))
        let story = MoneyWrappedService.story(period, input: WrappedInput(
            records: try reportingRecords(nearby, context: context), categoryNames: [:], reviewedDays: [], contributions: [], goalCurrencies: [:],
            currencyCode: settings?.preferredCurrencyCode ?? CurrencyMath.defaultCode, now: date, calendar: calendar))
        return ReviewPeriodFacts(start: DayKey(range.start, calendar: calendar), isMeaningful: MonthlyReviewBuilder.isMeaningful(story))
    }
}
