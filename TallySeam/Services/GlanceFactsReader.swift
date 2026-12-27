import Foundation
import SwiftData

/// Reads what the glances of today and the next mornings are made of, from the app's own services. Each part is read when a
/// level first asks for it and kept for the other days and for the watch, so a stricter level reads less and two copies cost
/// little more than one.
@MainActor
final class GlanceFactsReader {
    let now: Date
    let calendar: Calendar
    private let app: AppContainer
    private var context: ModelContext { app.persistence.context }
    private var settings: AppSettings?
    private var days: [DayKey: GlanceFacts] = [:]

    init(app: AppContainer, now: Date, timeZone: TimeZone) {
        self.app = app
        self.now = now
        // Today is the day it is where the iPhone is now, as it is for the widget, even if TallySeam was opened in another
        // time zone.
        var calendar = app.finance.calendar
        calendar.timeZone = timeZone
        self.calendar = calendar
        settings = (try? app.reads.settings()).flatMap { $0 }
    }

    private var currency: String { settings?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    /// nil when they can't be read, which is not the same as none: without them today's allowance would look untouched.
    private lazy var records = try? DailyAllowanceLoader.personalRecords(app.reads)
    /// The rings, reviews and what waits need no transaction of another day, so they are kept apart from the records.
    private lazy var firstWeekday = WrappedLoader.weekCalendar(calendar, settings: settings).firstWeekday

    /// Everything the Financial Inbox counts as waiting, so "All caught up" is true there as well. nil when it can't be read.
    private(set) lazy var inboxCount: Int? = (try? FinancialInboxLoader.input(
        context: context, documents: app.importCenter.documents, readingMessage: nil, dismissed: app.inboxDismissals.all,
        statementRepository: app.statements, now: now, calendar: calendar, screenshots: app.screenshots.items,
        shared: app.sharedItems.waiting)).map { FinancialInboxService.snapshot($0).summary.actionable }

    func facts(at date: Date, for privacy: GlancePrivacy) -> GlanceFacts {
        let day = DayKey(date, calendar: calendar)
        var facts = days[day] ?? GlanceFacts()
        if privacy.showsProgress, facts.rings == nil {
            facts.rings = (try? TallyRingsLoader.input(context: context, dailyReviews: app.dailyReviews, statementRepository: app.statements,
                                                       now: date, calendar: calendar, firstWeekday: firstWeekday,
                                                       weeklyGoal: TallyRingsPreferences.weeklyGoal(), preferredCurrency: currency))
                .map { TallyRingsService.snapshot($0) }
            facts.review = review(at: date)
        }
        if privacy.showsStatus, facts.allowance == nil, !facts.allowanceUnavailable {
            let reports = records.flatMap {
                try? DailyAllowanceLoader.reports(context: context, records: $0, preferredCurrency: currency, now: date, calendar: calendar,
                                                  preferences: AllowancePreferences())
            }
            facts.allowance = reports?.first { $0.currencyCode == currency }
            facts.allowanceUnavailable = reports == nil
            facts.outlook = outlook(at: date)
        }
        days[day] = facts
        return facts
    }

    // MARK: Reviews

    private lazy var confirmed: Set<DayKey>? = (try? app.dailyReviews.allReviews()).map { rows in
        TallyStreakService.confirmedDays(rows.map { TallyAchievementLoader.reviewFact($0, calendar: calendar) })
    }
    /// The state of a day never depends on the morning it is asked on, apart from days still to come.
    private var states: [DayKey: DailyDayState] = [:]

    /// Today's review and the current run of reviewed days, by the rules of Tally Streaks.
    private func review(at date: Date) -> TallyGlance.Review? {
        let day = DayKey(date, calendar: calendar), today = DayKey(now, calendar: calendar)
        guard let confirmed else { return nil }
        do {
            // The coming days have nothing yet. Asking the store about them would only say that they are in the future.
            if day == today { try TallyAchievementLoader.fill(&states, from: today, through: today, dailyReviews: app.dailyReviews, today: today, calendar: calendar) }
            let state = day == today ? states[today] : nil
            let end = TallyStreakService.streakEnd(today: day, todayState: state)
            var streak = 0
            if let run = TallyStreakService.candidateRun(confirmed: confirmed, end: end), run.start <= today {
                try TallyAchievementLoader.fill(&states, from: run.start, through: min(end, today), dailyReviews: app.dailyReviews, today: today, calendar: calendar)
                var d = end
                while states[d]?.isReviewed == true { streak += 1; d = d.adding(days: -1) }
            }
            return TallyGlance.Review(state: state?.isReviewed == true ? .reviewed : (state?.needsAnotherReview == true ? .changed : .open),
                                      streak: streak, ready: readyReview(at: date))
        } catch {
            return nil
        }
    }

    /// How many days a finished month or week is offered for.
    static let monthOfferDays = 7

    /// Last month's or last week's review, by the rules of Smart Check-Ins: only with enough in it to look back on, for the
    /// first days after it ended, and not once it was opened or put away.
    private func readyReview(at date: Date) -> TallyGlance.Review.Ready? {
        let day = DayKey(date, calendar: calendar), history = app.engagement.history
        func facts(_ period: WrappedPeriod) -> ReviewPeriodFacts? { try? WrappedLoader.facts(period, at: date, context: context, calendar: calendar) }
        func start(_ period: WrappedPeriod) -> DayKey {
            DayKey(MoneyWrappedService.range(period, now: date, calendar: WrappedLoader.weekCalendar(calendar, settings: settings)).start, calendar: calendar)
        }
        if day.day <= Self.monthOfferDays {
            let topic = ReviewPeriodFacts(start: start(.month), isMeaningful: true).monthTopic
            if history.topics[topic]?.isSettled != true, let month = facts(.month), month.isMeaningful, month.start == day.firstOfMonth.addingMonths(-1) { return .month }
        }
        let week = ReviewPeriodFacts(start: start(.week), isMeaningful: true)
        if (0..<EngagementRules().weeklyOfferDays).contains(week.start.adding(days: 7).days(to: day)), history.topics[week.weekTopic]?.isSettled != true,
           facts(.week)?.isMeaningful == true { return .week }
        return nil
    }

    // MARK: What is coming up

    private lazy var bills: [(due: Date, isSubscription: Bool)]? = {
        guard let bills = try? context.fetch(FetchDescriptor<RecurringBill>(predicate: #Predicate { $0.isActive })),
              let categories = try? context.fetch(FetchDescriptor<SpendingCategory>()) else { return nil }
        let subscriptions = Set(categories.filter { SubscriptionMath.isSubscriptionCategory(name: $0.name, symbol: $0.symbol, kind: $0.kind) }.map(\.id))
        return bills.map { ($0.nextDueDate, $0.categoryId.map(subscriptions.contains) ?? false) }
    }()

    /// Bills and renewals of the next seven days, by the same rule as Recurring Bills' "due soon". nil when they can't be read.
    private func outlook(at date: Date) -> TallyGlance.Outlook? {
        guard let bills else { return nil }
        var result = TallyGlance.Outlook(billsDue: 0, billsLate: 0, nextDueInDays: nil, renewals: 0, statementExpected: app.statementFollowUps.isWaiting)
        var nextBill: Int?, nextRenewal: Int?
        for bill in bills {
            let days: Int
            switch BillSchedule.status(dueDate: bill.due, isActive: true, now: date, calendar: calendar) {
            case .inactive, .upcoming: continue
            case .overdue:
                result.billsLate += 1
                continue
            case .dueToday: days = 0
            case .dueSoon(let n): days = n
            }
            if bill.isSubscription {
                result.renewals += 1
                nextRenewal = min(nextRenewal ?? days, days)
            } else {
                result.billsDue += 1
                nextBill = min(nextBill ?? days, days)
            }
        }
        // Of the kind that is said first.
        result.nextDueInDays = nextBill ?? nextRenewal
        return result
    }
}
