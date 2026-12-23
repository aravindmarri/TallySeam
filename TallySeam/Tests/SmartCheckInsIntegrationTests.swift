import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Smart Check-Ins on the real store with synthetic data: what is waiting leads to the right question, answers change no
/// record, and Delete All Data's step leaves nothing behind.
@MainActor
final class SmartCheckInsIntegrationTests: XCTestCase {
    private var suites: [String] = []
    private var folders: [URL] = []

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        for url in folders { try? FileManager.default.removeItem(at: url) }
        suites = []
        folders = []
        super.tearDown()
    }

    private func defaults() throws -> UserDefaults {
        let name = "smart-check-ins-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func makeApp(reminders: UserDefaults) throws -> AppContainer {
        let folder = FileManager.default.temporaryDirectory.appending(path: "CheckInReceipts-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        return AppContainer(persistence: try PersistenceService(inMemory: true), receiptStorage: ReceiptStorageService(rootURL: folder),
                            onboardingStore: OnboardingStore(defaults: try defaults()), notificationScheduler: QuietScheduler(), reminderDefaults: reminders,
                            inboxDismissals: FinancialInboxDismissals(defaults: try defaults()), catchUpPreferences: CatchUpPreferences(defaults: try defaults()),
                            achievementPreferences: TallyAchievementPreferences(defaults: try defaults()), paymentCaptures: PaymentCaptureCenter())
    }

    private let calendar = Calendar.current

    private func at(_ month: Int, _ day: Int, _ hour: Int = 14, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func key(_ date: Date) -> DayKey { DayKey(date, calendar: calendar) }

    private func record(_ date: Date, _ amount: Int64 = 1_200, type: TransactionType = .expense, currency: String = "USD") -> TransactionRecord {
        TransactionRecord(transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: amount, currencyCode: currency, title: "Synthetic", transactionType: type)
    }

    /// Opens TallySeam at `now` and returns what it asks.
    private func ask(_ app: AppContainer, at now: Date) async -> CheckIn? {
        app.engagement.clock = { now }
        app.engagement.opened(now: now)
        app.engagement.becameUsable(now: now)
        await app.engagement.look(now: now, isClear: { true })
        return app.engagement.presented
    }

    // MARK: What is waiting

    func testNothingIsAskedOfSomeoneNew() async throws {
        let app = try makeApp(reminders: try defaults())
        let shown = await ask(app, at: at(12, 16))
        XCTAssertNil(shown, "Home already offers the first entry")
    }

    func testNothingSoFarLeavesTheDayOpen() async throws {
        let app = try makeApp(reminders: try defaults())
        let now = at(12, 16)
        try app.transactions.insertImported([record(at(12, 15))])
        try app.dailyReviews.confirm(.allRecorded, day: key(at(12, 15)), today: key(now), calendar: calendar, now: at(12, 15, 21))
        let shown = await ask(app, at: now)
        XCTAssertEqual(shown?.kind, .nothingYet)
        app.engagement.respond(.nothingSoFar)
        XCTAssertNil(app.engagement.didLeaveScreen())
        let summary = try app.dailyReviews.summaries(from: key(now), through: key(now), today: key(now), calendar: calendar)[key(now)]
        XCTAssertEqual(summary?.state, .notReviewed, "it says nothing about the whole day")
        XCTAssertEqual(try app.persistence.context.fetchCount(FetchDescriptor<DailyFinancialReview>()), 1)
        XCTAssertEqual(try app.persistence.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 1)
    }

    func testAReviewedDayIsLeftAlone() async throws {
        let app = try makeApp(reminders: try defaults())
        let now = at(12, 16)
        try app.transactions.insertImported([record(at(12, 15)), record(at(12, 16, 9))])
        for (day, hour) in [(15, 21), (16, 13)] {
            try app.dailyReviews.confirm(.allRecorded, day: key(at(12, day)), today: key(at(12, day)), calendar: calendar, now: at(12, day, hour))
        }
        let shown = await ask(app, at: now)
        XCTAssertNil(shown)
    }

    func testActivityAfterAReviewIsAskedAboutAndTheReviewStays() async throws {
        let app = try makeApp(reminders: try defaults())
        try app.transactions.insertImported([record(at(12, 15))])
        try app.dailyReviews.confirm(.allRecorded, day: key(at(12, 15)), today: key(at(12, 15)), calendar: calendar, now: at(12, 15, 21))
        let before = try app.dailyReviews.allReviews()
        try app.transactions.insertImported([record(at(12, 15, 18), 2_500)])
        let shown = await ask(app, at: at(12, 16))
        XCTAssertEqual(shown?.kind, .changedActivity)
        XCTAssertEqual(shown?.day, key(at(12, 15)))
        XCTAssertEqual(app.latestChangedDay(now: at(12, 16)), key(at(12, 15)))
        app.engagement.respond(.reviewChanges)
        XCTAssertEqual(app.engagement.didLeaveScreen(), .review(key(at(12, 15))))
        XCTAssertEqual(try app.dailyReviews.allReviews(), before, "looking at it is up to the person")
    }

    func testAnEntrySavedForLaterIsMentionedTheNextDay() async throws {
        let app = try makeApp(reminders: try defaults())
        try app.transactions.insertImported([record(at(12, 14))])
        var draft = TransactionDraft(currencyCode: "USD", date: at(12, 16, 9))
        draft.type = .expense
        draft.merchant = "Synthetic Cafe"
        draft.amountText = "4.50"
        _ = try app.inboxDrafts.saveDraft(draft, replacing: nil, now: at(12, 16, 9))
        let sameDay = await ask(app, at: at(12, 16))
        XCTAssertNotEqual(sameDay?.kind, .inbox)
        app.engagement.respond(.nothingSoFar)
        _ = app.engagement.didLeaveScreen()
        app.engagement.left(now: at(12, 16, 15), isLocked: false)
        let nextDay = await ask(app, at: at(12, 17))
        XCTAssertEqual(nextDay?.kind, .inbox)
        XCTAssertEqual(try app.inboxDrafts.count(), 1)
    }

    // MARK: Reviews of a month and a week

    /// January 2 after a December with entries, a November without.
    private func december(_ app: AppContainer, days: ClosedRange<Int> = 3...12) throws {
        try app.transactions.insertImported(days.map { record(at(12, $0), Int64($0) * 100) } + [record(at(12, 20), 9_900, currency: "EUR")])
    }

    func testDecemberIsOfferedInJanuaryAndOnlyOnce() async throws {
        let app = try makeApp(reminders: try defaults())
        try december(app)
        let opened = at(1, 4, year: 2027)
        let shown = await ask(app, at: opened)
        XCTAssertEqual(shown?.kind, .monthlyReview)
        XCTAssertEqual(shown?.periodStart, key(at(12, 1)))
        let review = try WrappedLoader.monthlyReview(context: app.persistence.context, achievements: app.achievements.store, now: opened, calendar: calendar)
        XCTAssertEqual(review.story.range.start, calendar.startOfDay(for: at(12, 1)))
        XCTAssertEqual(review.story.range.end, calendar.startOfDay(for: at(1, 1, year: 2027)))
        XCTAssertEqual(review.story.spentMinorUnits, 7_500, "3.00 to 12.00, without the euros")
        XCTAssertEqual(review.story.otherCurrencyEntries, 1)
        app.engagement.respond(.dismiss)
        XCTAssertNil(app.engagement.didLeaveScreen())
        app.engagement.left(now: opened, isLocked: false)
        let later = await ask(app, at: at(1, 8, year: 2027))
        XCTAssertNotEqual(later?.kind, .monthlyReview)
    }

    func testAnEmptyOrNearlyEmptyMonthIsNotOffered() async throws {
        let app = try makeApp(reminders: try defaults())
        try app.transactions.insertImported([record(at(12, 3)), record(at(12, 3)), record(at(12, 9))])
        let shown = await ask(app, at: at(1, 4, year: 2027))
        XCTAssertNotEqual(shown?.kind, .monthlyReview)
    }

    func testAReviewOpenedFromReportsIsNotOfferedAgain() async throws {
        let app = try makeApp(reminders: try defaults())
        try december(app)
        app.engagement.didOpenStory(.month, start: key(at(12, 1)), now: at(1, 1, year: 2027))
        let shown = await ask(app, at: at(1, 4, year: 2027))
        XCTAssertNotEqual(shown?.kind, .monthlyReview)
    }

    func testTheWeekFollowsTheChosenFirstDay() throws {
        let app = try makeApp(reminders: try defaults())
        let settings = try app.persistence.settings()
        // Wednesday, December 16, 2026.
        for (first, start) in [(1, 6), (2, 7), (4, 9)] {
            settings.firstDayOfWeek = first
            try app.persistence.context.save()
            let facts = try WrappedLoader.facts(.week, at: at(12, 16), context: app.persistence.context, calendar: calendar)
            XCTAssertEqual(facts.start, key(at(12, start)), "weeks from day \(first)")
        }
    }

    func testReminderHighlightsFollowWhatIsRecorded() throws {
        let store = try defaults()
        let app = try makeApp(reminders: store)
        try december(app, days: 3...30)
        let facts = StoreEngagementFacts(app: app)
        var settings = EngagementSettings()
        settings.daily.isEnabled = true
        settings.frequency = .daily
        let now = at(12, 29)
        let highlights = facts.highlights(now: now, calendar: calendar, settings: settings, history: EngagementHistory())
        XCTAssertEqual(highlights.monthlyOn, key(at(1, 1, year: 2027)))
        settings.topicsOff = [.monthly]
        XCTAssertNil(facts.highlights(now: now, calendar: calendar, settings: settings, history: EngagementHistory()).monthlyOn)
        XCTAssertNil(facts.highlights(now: at(12, 16), calendar: calendar, settings: EngagementSettings(), history: EngagementHistory()).monthlyOn, "too far away")
    }

    // MARK: Leaving nothing behind

    func testErasingClearsEveryTraceOfSmartCheckIns() async throws {
        let store = try defaults()
        let app = try makeApp(reminders: store)
        try december(app)
        // Asked before reminders are on: with one planned for today, nothing is asked in the afternoon.
        let shown = await ask(app, at: at(12, 16))
        XCTAssertNotNil(shown)
        app.engagement.closed()
        let isOn = await app.engagement.setTiming(.smart, now: at(12, 16))
        XCTAssertTrue(isOn)
        XCTAssertNotNil(store.object(forKey: EngagementStore.historyKey))
        app.engagement.eraseEverything(now: at(12, 16))
        XCTAssertTrue(store.dictionaryRepresentation().keys.filter { $0.hasPrefix("smartCheckIns.") }.isEmpty)
    }

    func testNothingThatIsKeptNamesARecordOrAnAmount() async throws {
        let store = try defaults()
        let app = try makeApp(reminders: store)
        let id = UUID()
        var changed = record(at(12, 15, 18), 987_654)
        changed.id = id
        changed.merchant = "Synthetic Merchant"
        try app.transactions.insertImported([record(at(12, 15))])
        try app.dailyReviews.confirm(.allRecorded, day: key(at(12, 15)), today: key(at(12, 15)), calendar: calendar, now: at(12, 15, 21))
        try app.transactions.insertImported([changed])
        _ = await ask(app, at: at(12, 16))
        app.engagement.closed()
        let kept = String(decoding: try XCTUnwrap(store.data(forKey: EngagementStore.historyKey)), as: UTF8.self)
        for secret in ["987", "Synthetic", id.uuidString, "USD"] { XCTAssertFalse(kept.localizedCaseInsensitiveContains(secret), "\(secret) in \(kept)") }
    }

    #if DEBUG
    // MARK: The states behind the screenshots

    /// Every picture state shows what it says, on the real store and with the real rules.
    func testEveryDemoStateAsksWhatItSays() async throws {
        let expected: [DemoEngagement: CheckInKind?] = [
            .dailyEmpty: .nothingYet, .dailySome: .anythingElse, .evening: .wrapUp, .inbox: .inbox, .changed: .changedActivity, .welcomeBack: .catchUp,
            .weekly: .weeklyReview, .monthly: .monthlyReview, .balances: .balances, .smartTime: .smartTime, .locked: .nothingYet, .everything: .monthlyReview,
            .fixed: nil, .smart: nil, .paused: nil, .notification: nil,
        ]
        XCTAssertEqual(Set(expected.keys), Set(DemoEngagement.allCases))
        // An ordinary day in the middle of a month, and the first of January.
        for now in [at(12, 16, 10), at(1, 1, 10, year: 2027)] {
            for state in DemoEngagement.allCases {
                let app = try ScreenshotDemo.makeContainer(now: now, engagement: state)
                let shown = await ask(app, at: state.shownAt(now, calendar: calendar))
                XCTAssertEqual(shown?.kind, expected[state] ?? nil, "\(state) on \(now)")
            }
            let plain = try ScreenshotDemo.makeContainer(now: now, engagement: nil)
            let shown = await ask(plain, at: now)
            XCTAssertNil(shown, "other tests aren't interrupted")
        }
    }

    /// The pictures of the monthly review have something on each of its main pages, whatever the day.
    func testTheMonthlyDemoHasEveryPage() throws {
        for now in [at(12, 16, 10), at(12, 31, 10), at(1, 1, 10, year: 2027), at(3, 2, 10, year: 2027)] {
            let app = try ScreenshotDemo.makeContainer(now: now, engagement: .monthly)
            let review = try WrappedLoader.monthlyReview(context: app.persistence.context, achievements: app.achievements.store, now: now, calendar: calendar)
            let pages = WrappedSlides.make(review, calendar: calendar)
            let progress = try XCTUnwrap(pages.first { $0.eyebrow == "Your progress" }, "\(now)")
            XCTAssertEqual(progress.rows.count, 2, "two achievements in the month, \(now)")
            XCTAssertGreaterThan(review.story.reviewedDays, 15, "\(now)")
            for name in ["Recorded income", "Recorded expenses", "Net cash flow", "Where it went", "Savings goals", "Bills and subscriptions"] {
                XCTAssertTrue(pages.contains { $0.eyebrow == name }, "\(name) on \(now)")
            }
            XCTAssertEqual(pages.map(\.id), Array(pages.indices))
        }
    }
    #endif
}

private actor QuietScheduler: NotificationScheduling {
    func authorization() -> ReminderAuthorization { .allowed }
    func requestAuthorization() -> Bool { true }
    func pendingIdentifiers() -> [String] { [] }
    func removePending(_ identifiers: [String]) {}
    func deliveredIdentifiers() -> [String] { [] }
    func removeDelivered(_ identifiers: [String]) {}
    func add(_ reminder: PlannedReminder, calendar: Calendar) throws {}
}
