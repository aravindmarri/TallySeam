import Foundation
import SwiftData

/// Reads what Smart Check-Ins needs to know from the same places the screens use: Daily Tally's day states, the Financial
/// Inbox, Catch-Up's suggestion on Home, the monthly check-in rule and Money Wrapped. It works nothing out in a second way,
/// writes nothing, and passes on only counts, days and short tokens.
@MainActor
final class StoreEngagementFacts: EngagementFacts {
    /// The container owns this object.
    private weak var app: AppContainer?

    init(app: AppContainer) { self.app = app }

    func context(settings: EngagementSettings, history: EngagementHistory, routine: LearnedRoutine, now: Date, calendar: Calendar) -> EngagementContext {
        var c = EngagementContext(now: now, calendar: calendar, settings: settings, history: history)
        guard let app else { c.hasHistory = false; return c }
        let context = app.persistence.context
        let today = c.today

        let days = (try? app.dailyReviews.summaries(from: today.adding(days: -7), through: today, today: today, calendar: calendar)) ?? [:]
        c.todayState = days[today]?.state ?? .notReviewed
        c.recordsToday = days[today]?.activity.recordCount ?? 0
        c.changed = days.values.filter { $0.state.needsAnotherReview }.max { $0.day < $1.day }
            .map { .init(day: $0.day, token: EngagementToken.make($0.activity.fingerprint)) }
        let firstRecord = try? TallyCatchUpLoader.firstRecordDay(context: context, calendar: calendar)
        c.hasHistory = (try? app.dailyReviews.hasReviewHistory()) ?? false || firstRecord.map { $0 < today } ?? false

        let inbox = inboxSnapshot(app, now: now, calendar: calendar)
        let startOfToday = today.range(in: calendar).start
        // Something captured today is still in mind; tomorrow it may need a word.
        c.inboxTokens = (inbox?.items ?? []).filter { $0.isActionable && $0.captureDate.map { $0 < startOfToday } ?? false }
            .map { EngagementToken.make($0.id) }.sorted()
        c.inboxHoldsOnlyStatements = (inbox?.items ?? []).filter { $0.isActionable && $0.captureDate.map { $0 < startOfToday } ?? false }.allSatisfy { $0.source == .statement }
        app.statementFollowUps.refresh(now: now)
        c.statementTopics = app.statementFollowUps.waitingTopics()
        if settings.isOn(.catchUp) { c.catchUp = catchUp(app, inbox: inbox, now: now, calendar: calendar) }
        if settings.isOn(.balances) {
            let currency = WrappedLoader.appSettings(context)?.preferredCurrencyCode ?? CurrencyMath.defaultCode
            let isDue = (try? TallyCatchUpLoader.checkInDue(context: context, today: today, preferredCurrency: currency)) ?? nil
            c.balancesDue = isDue == nil ? nil : today.year * 100 + today.month
        }
        // The stories are read only when they could still be offered.
        c.month = story(.month, at: now, app: app, settings: settings, history: history, calendar: calendar)
        c.week = story(.week, at: now, app: app, settings: settings, history: history, calendar: calendar)

        c.suggestedTimes = settings.timing == .smart ? nil : suggestedTimes(settings: settings, history: history, routine: routine, now: now, calendar: calendar)
        c.hasReminderToday = DailyReminderPlanner.hasReminder(on: today, settings: settings, history: history, isReviewed: c.todayState.isReviewed, calendar: calendar)
        return c
    }

    func suggestedTimes(settings: EngagementSettings, history: EngagementHistory, routine: LearnedRoutine, now: Date, calendar: Calendar) -> ReminderTimes? {
        guard let app else { return nil }
        let today = DayKey(now, calendar: calendar)
        let start = today.adding(days: -AdaptiveReminderConfig().windowDays).range(in: calendar).start
        let entered = (try? app.persistence.context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.createdAt >= start })))?.map(\.createdAt) ?? []
        let reviews = ((try? app.dailyReviews.allReviews()) ?? []).filter { ($0.reviewedAt ?? .distantPast) >= start }
        let observations = RoutineEvidence.observations(reviews: reviews, recordedAt: entered, routine: routine, remindedDays: history.remindedDays,
                                                        learns: settings.learnsRoutine, calendar: calendar)
        return EngagementDecisionEngine.suggestedTimes(profile: AdaptiveReminderPlanner.profile(observations, today: today), history: history, today: today,
                                                       quietHours: settings.quietHours)
    }

    /// What the reminders of the coming week can be about. No app code runs when they appear, so this is decided now, from
    /// what is recorded so far, and again every time TallySeam opens.
    func highlights(now: Date, calendar: Calendar, settings: EngagementSettings, history: EngagementHistory) -> ReminderHighlights {
        guard let app else { return ReminderHighlights() }
        var result = ReminderHighlights()
        app.statementFollowUps.refresh(now: now)
        result.statementsOn = app.statementFollowUps.reminderDays(now: now)
        result.isWaitingForStatement = app.statementFollowUps.isWaiting
        // Nothing else has a reminder of its own while the daily one is off.
        guard settings.timing != .off else { return result }
        let today = DayKey(now, calendar: calendar)
        let horizon = today.adding(days: DailyReminderPlanner.horizonDays - 1)
        // On the first days themselves the review is ready now; otherwise it will be on the coming first.
        let firsts = [today.day == 1 ? today : nil, DayKey(year: today.year, month: today.month, day: 1)?.addingMonths(1)].compactMap { $0 }
        result.monthlyOn = firsts.first { $0 <= horizon && story(.month, at: $0.noon(in: calendar), app: app, settings: settings, history: history, calendar: calendar)?.isMeaningful == true }
        let firstWeekday = WrappedLoader.weekCalendar(calendar, settings: WrappedLoader.appSettings(app.persistence.context)).firstWeekday
        for offset in 0..<DailyReminderPlanner.horizonDays {
            let day = today.adding(days: offset)
            guard day.weekday == firstWeekday else { continue }
            if story(.week, at: day.noon(in: calendar), app: app, settings: settings, history: history, calendar: calendar)?.isMeaningful == true { result.weeklyOn.insert(day) }
        }
        if DailyReminderPlanner.hasReminder(on: today, settings: settings, history: history, isReviewed: false, calendar: calendar) {
            let highlight = EngagementDecisionEngine.todayHighlight(context(settings: settings, history: history, routine: LearnedRoutine(), now: now, calendar: calendar))
            result.today = highlight?.kind
            result.todayTopics = highlight?.topics ?? []
        }
        return result
    }

    /// Days from the most recent back to the first, as Daily Tally sees them.
    func latestChangedDay(now: Date, calendar: Calendar) -> DayKey? {
        let today = DayKey(now, calendar: calendar)
        guard let days = try? app?.dailyReviews.summaries(from: today.adding(days: -7), through: today, today: today, calendar: calendar) else { return nil }
        return days.values.filter { $0.state.needsAnotherReview }.map(\.day).max()
    }

    // MARK: Parts

    /// nil when the review was already offered or seen, or its topic is off.
    private func story(_ period: WrappedPeriod, at date: Date, app: AppContainer, settings: EngagementSettings, history: EngagementHistory,
                       calendar: Calendar) -> ReviewPeriodFacts? {
        let context = app.persistence.context
        let day = DayKey(date, calendar: calendar)
        let range = MoneyWrappedService.range(period, now: date, calendar: WrappedLoader.weekCalendar(calendar, settings: WrappedLoader.appSettings(context)))
        let empty = ReviewPeriodFacts(start: DayKey(range.start, calendar: calendar), isMeaningful: false)
        let isOffered = period == .month ? settings.isOn(.monthly) && history.isAvailable(empty.monthTopic, on: day)
            : settings.isOn(.weekly) && history.isAvailable(empty.weekTopic, on: day)
        guard isOffered else { return nil }
        return try? WrappedLoader.facts(period, at: date, context: context, calendar: calendar)
    }

    private func inboxSnapshot(_ app: AppContainer, now: Date, calendar: Calendar) -> FinancialInboxSnapshot? {
        (try? FinancialInboxLoader.input(context: app.persistence.context, documents: app.importCenter.documents, readingMessage: nil,
                                         dismissed: app.inboxDismissals.all, statementRepository: app.statements, now: now, calendar: calendar,
                                         screenshots: app.screenshots.items, shared: app.sharedItems.waiting)).map(FinancialInboxService.snapshot)
    }

    /// Exactly when Home offers Catch-Up, so "Not Now" there counts here too.
    private func catchUp(_ app: AppContainer, inbox: FinancialInboxSnapshot?, now: Date, calendar: Calendar) -> EngagementContext.CatchUp? {
        let context = app.persistence.context
        let currency = WrappedLoader.appSettings(context)?.preferredCurrencyCode ?? CurrencyMath.defaultCode
        let today = DayKey(now, calendar: calendar)
        app.catchUp.load(today: today, now: now)
        guard let input = try? TallyCatchUpLoader.input(context: context, dailyReviews: app.dailyReviews, inbox: inbox, preferences: app.catchUp.preferences,
                                                        now: now, calendar: calendar, preferredCurrency: currency) else { return nil }
        let snapshot = TallyCatchUpService.snapshot(input)
        let progress = app.catchUp.session.flatMap { session in
            (try? TallyCatchUpLoader.days(in: session.range, dailyReviews: app.dailyReviews, today: today, calendar: calendar)).map {
                TallyCatchUpService.progress(session, days: $0)
            }
        }
        guard let suggestion = TallyCatchUpService.homeSuggestion(snapshot, hasReviewHistory: input.hasReviewHistory,
                                                                  postponedUntil: app.catchUp.preferences.postponedUntil, session: progress) else { return nil }
        let open = snapshot.openDayKeys
        let isUnderWay = suggestion.kind == .resume
        // "Welcome back" is for someone who was away: yesterday is open too. One older gap stays a row on Home.
        guard let first = open.first ?? app.catchUp.session?.range.first, isUnderWay || open.contains(today.adding(days: -1)) else { return nil }
        return .init(openDays: open.count, firstOpenDay: first, isUnderWay: isUnderWay)
    }
}
