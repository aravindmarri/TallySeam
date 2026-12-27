import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// The widgets' and the watch's copies made from real records at every privacy level, as they are written to disk. The records
/// have words and amounts that must never be found there. Synthetic data only.
@MainActor
final class WidgetFactsTests: XCTestCase {
    private var suites: [String] = []
    private var folders: [URL] = []

    override func tearDown() {
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        for url in folders { try? FileManager.default.removeItem(at: url) }
        suites = []
        folders = []
        super.tearDown()
    }

    private let zone = TimeZone(identifier: "America/Chicago")!
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))!
    }

    private func key(_ date: Date) -> DayKey { DayKey(date, calendar: calendar) }

    private func defaults() throws -> UserDefaults {
        let name = "widget-facts-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "WidgetFacts-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    private struct Authenticator: DeviceAuthenticating {
        func canAuthenticate() -> Bool { true }
        func authenticate(reason: String) async -> Bool { false }
        var biometryName: String { "Face ID" }
    }

    private actor Scheduler: NotificationScheduling {
        func authorization() -> ReminderAuthorization { .notDetermined }
        func requestAuthorization() -> Bool { false }
        func pendingIdentifiers() -> [String] { [] }
        func removePending(_ identifiers: [String]) {}
        func deliveredIdentifiers() -> [String] { [] }
        func removeDelivered(_ identifiers: [String]) {}
        func add(_ reminder: PlannedReminder, calendar: Calendar) throws {}
    }

    private func makeApp(budget: Bool = true) throws -> AppContainer {
        let persistence = try PersistenceService(inMemory: true)
        try persistence.seedDefaultsIfNeeded()
        try persistence.settings().preferredCurrencyCode = "USD"
        let context = persistence.context
        if budget { context.insert(Budget(categoryId: nil, amountMinorUnits: 311_111, currencyCode: "USD", effectiveStartMonth: at(1, 1))) }
        try context.save()
        let app = AppContainer(persistence: persistence, receiptStorage: ReceiptStorageService(rootURL: try folder()),
                               finance: FinanceCalculationService(calendar: calendar), authenticator: Authenticator(),
                               onboardingStore: OnboardingStore(defaults: try defaults()), notificationScheduler: Scheduler(),
                               inboxDismissals: FinancialInboxDismissals(defaults: try defaults()),
                               catchUpPreferences: CatchUpPreferences(defaults: try defaults()),
                               achievementPreferences: TallyAchievementPreferences(defaults: try defaults()), paymentCaptures: PaymentCaptureCenter())
        try spend(2_345, on: at(3, 10, 9), in: app)
        return app
    }

    private func spend(_ amount: Int64, on date: Date, in app: AppContainer, type: TransactionType = .expense) throws {
        try app.transactions.insertImported([TransactionRecord(transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: amount, currencyCode: "USD",
                                                               merchant: "Zebra Bakery", title: "Zebra Cake", notes: "Zebra note", transactionType: type)])
    }

    private func bill(_ title: String, due: Date, category: UUID? = nil, in app: AppContainer) {
        let bill = RecurringBill(title: title, expectedAmountMinorUnits: 77_777, currencyCode: "USD", recurrenceRule: .monthly, nextDueDate: due)
        bill.categoryId = category
        app.persistence.context.insert(bill)
    }

    private func lock(_ on: Bool, _ app: AppContainer) throws {
        try app.persistence.settings().requireBiometricUnlock = on
        try app.persistence.context.save()
    }

    private struct Setup {
        let store: TallyGlanceStore, folder: URL, preferences: WidgetPreferences, privacy: DisplayPrivacy
        @MainActor func refresh(_ app: AppContainer, _ now: Date, _ zone: TimeZone) -> TallyGlanceWriter.Outcome {
            TallyGlanceWriter.refresh(app: app, store: store, preferences: preferences, privacy: privacy, now: now, timeZone: zone, redraw: {})
        }
        func text() throws -> String { try String(contentsOf: folder.appending(path: TallyGlanceStore.fileName), encoding: .utf8) }
    }

    private func setup() throws -> Setup {
        let url = try folder(), d = try defaults()
        return Setup(store: TallyGlanceStore(folder: url), folder: url, preferences: WidgetPreferences(defaults: d), privacy: DisplayPrivacy(defaults: d))
    }

    private func glance(_ app: AppContainer, _ level: WidgetPrivacyLevel = .status, now: Date) -> TallyGlance {
        TallyGlanceWriter.current(app: app, privacy: GlancePrivacy(level: level), now: now, timeZone: zone)
    }

    // MARK: The file on disk

    func testTheFileHoldsOnlyWhatIsAllowedWithTheLockOffAndOn() throws {
        let app = try makeApp()
        bill("Zebra Rent", due: at(3, 12), in: app)
        try spend(543_210, on: at(3, 10, 8), in: app, type: .income)
        for lockIsOn in [false, true] {
            try lock(lockIsOn, app)
            for level in WidgetPrivacyLevel.allCases {
                let s = try setup()
                s.preferences.privacy.choose(level, lockIsOn: lockIsOn)
                XCTAssertEqual(s.refresh(app, at(3, 10, 15), zone), .written)
                let text = try s.text(), name = "\(level), lock \(lockIsOn)"
                let counts = lockIsOn ? min(level, .status) : level
                XCTAssertEqual(s.store.read()?.level, counts, name)
                for word in ["Zebra", "77777", "543210", "2345", "311111", "merchant", "income", "account"] { XCTAssertFalse(text.contains(word), "\(word): \(name)") }
                for word in ["MinorUnits"] { XCTAssertEqual(text.contains(word), counts == .amounts, "\(word): \(name)") }
                for word in ["\"allowance\"", "\"budget\"", "billsDue", "onTrack"] { XCTAssertEqual(text.contains(word), counts >= .status, "\(word): \(name)") }
                for word in ["\"review\"", "\"inboxCount\"", "\"upcoming\"", "dailyReview"] { XCTAssertEqual(text.contains(word), counts >= .progress, "\(word): \(name)") }
            }
        }
    }

    func testTurningTheLockOnClearsTheFileAndOffBringsTheChoiceBack() throws {
        let app = try makeApp(), s = try setup()
        s.preferences.privacy.choose(.amounts, lockIsOn: false)
        _ = s.refresh(app, at(3, 10, 15), zone)
        XCTAssertTrue(try s.text().contains("MinorUnits"))
        try lock(true, app)
        XCTAssertEqual(s.refresh(app, at(3, 10, 15), zone), .written)
        XCTAssertEqual(s.store.read()?.level, .maximum)
        XCTAssertFalse(try s.text().contains("Units"))
        s.preferences.privacy.choose(.progress, lockIsOn: true)
        XCTAssertEqual(s.refresh(app, at(3, 10, 15), zone), .written)
        XCTAssertEqual(s.store.read()?.level, .progress)
        try lock(false, app)
        _ = s.refresh(app, at(3, 10, 15), zone)
        XCTAssertEqual(s.store.read()?.level, .progress, "what was chosen last counts, so nobody is switched to amounts")
    }

    func testAWriterAskedForTooMuchLooksAtTheLockAgain() throws {
        let app = try makeApp()
        try lock(true, app)
        for level in WidgetPrivacyLevel.allCases { XCTAssertEqual(glance(app, level, now: at(3, 10)).level, .maximum) }
    }

    func testAStricterChoiceIsWrittenAtOnceAndNothingElseIs() throws {
        let app = try makeApp(), s = try setup()
        s.preferences.privacy.choose(.amounts, lockIsOn: false)
        XCTAssertEqual(s.refresh(app, at(3, 10, 15), zone), .written)
        XCTAssertEqual(s.refresh(app, at(3, 10, 16), zone), .unchanged)
        for level in [WidgetPrivacyLevel.status, .progress, .maximum] {
            s.preferences.privacy.choose(level, lockIsOn: false)
            XCTAssertEqual(s.refresh(app, at(3, 10, 16), zone), .written, "\(level)")
            XCTAssertEqual(s.refresh(app, at(3, 10, 16), zone), .unchanged, "\(level)")
        }
        s.preferences.setQuickAction(.scanReceipt)
        XCTAssertEqual(s.refresh(app, at(3, 10, 16), zone), .written)
        XCTAssertEqual(WidgetAction.chosen(in: s.store.read()), .scanReceipt)
    }

    func testTheLockScreenChoiceIsPartOfTheFile() throws {
        let app = try makeApp(), s = try setup()
        s.preferences.privacy.choose(.status, lockIsOn: false)
        _ = s.refresh(app, at(3, 10, 15), zone)
        XCTAssertEqual(s.store.read()?.forWidget(onLockScreen: true).level, .maximum)
        s.preferences.setLockScreenShowsProgress(true)
        _ = s.refresh(app, at(3, 10, 15), zone)
        XCTAssertEqual(s.store.read()?.forWidget(onLockScreen: true).level, .progress)
    }

    func testTheWatchGetsItsOwnLevel() throws {
        let app = try makeApp()
        let d = try defaults()
        let widgets = WidgetPreferences(defaults: d), watch = WatchPreferences(defaults: d), display = DisplayPrivacy(defaults: d)
        widgets.privacy.choose(.amounts, lockIsOn: false)
        func sent() throws -> (TallyGlance, String) {
            let g = try XCTUnwrap(TallyGlanceWriter.watchGlance(app: app, preferences: watch, privacy: display, now: at(3, 10, 15), timeZone: zone))
            let context = WatchBridge.context(glance: g, currencyCode: "USD", preferences: watch)
            let data = context.values.compactMap { $0 as? Data }.map { String(decoding: $0, as: UTF8.self) }.joined()
            return (g, data)
        }
        XCTAssertEqual(try sent().0.level, .progress, "conservative until it is chosen, whatever the widgets show")
        for level in WidgetPrivacyLevel.allCases {
            watch.privacy.choose(level, lockIsOn: false)
            let (g, text) = try sent()
            XCTAssertEqual(g.level, level)
            XCTAssertNil(g.lockScreen, "that is the iPhone's")
            XCTAssertEqual(text.contains("MinorUnits"), level == .amounts)
            XCTAssertEqual(text.contains("\"allowance\""), level >= .status)
            XCTAssertFalse(text.contains("Zebra"))
        }
        try lock(true, app)
        XCTAssertEqual(try sent().0.level, .maximum)
        watch.privacy.choose(.status, lockIsOn: true)
        XCTAssertEqual(try sent().0.level, .status)
        XCTAssertEqual(widgets.privacy.level, .amounts)
        XCTAssertNil(widgets.privacy.levelWithLock)
        watch.setPaused(true)
        XCTAssertNil(TallyGlanceWriter.watchGlance(app: app, preferences: watch, privacy: display, now: at(3, 10, 15), timeZone: zone))
    }

    // MARK: Facts

    func testReviewsAndStreaksAreThoseOfTheApp() throws {
        let app = try makeApp()
        for day in 7...9 { try spend(500, on: at(3, day, 9), in: app) }
        for day in 7...9 { try app.dailyReviews.confirm(.allRecorded, day: key(at(3, day)), today: key(at(3, day)), calendar: calendar, now: at(3, day, 20)) }
        var g = glance(app, .progress, now: at(3, 10, 15))
        XCTAssertEqual(g.review?.state, .open)
        XCTAssertEqual(g.review?.streak, 3, "today is still open, so the run isn't broken")
        XCTAssertEqual(g.upcoming?.first?.review?.state, .open)
        try app.dailyReviews.confirm(.allRecorded, day: key(at(3, 10)), today: key(at(3, 10)), calendar: calendar, now: at(3, 10, 15))
        g = glance(app, .progress, now: at(3, 10, 16))
        XCTAssertEqual(g.review?.state, .reviewed)
        XCTAssertEqual(g.review?.streak, 4)
        XCTAssertEqual(g.upcoming?.first?.review?.state, .open, "tomorrow has its own review")
        XCTAssertEqual(g.upcoming?.first?.review?.streak, 4)
        XCTAssertNotEqual(g.upcoming?.last?.review?.streak, 4, "with tomorrow missing, the run is over")
        try spend(100, on: at(3, 10, 17), in: app)
        XCTAssertEqual(glance(app, .progress, now: at(3, 10, 18)).review?.state, .changed)
    }

    func testBillsAndRenewalsOfTheNextSevenDays() throws {
        let app = try makeApp()
        let categories = try app.persistence.context.fetch(FetchDescriptor<SpendingCategory>())
        let subscriptions = try XCTUnwrap(categories.first { SubscriptionMath.isSubscriptionCategory(name: $0.name, symbol: $0.symbol, kind: $0.kind) })
        XCTAssertEqual(glance(app, now: at(3, 10)).outlook, .init(billsDue: 0, billsLate: 0, nextDueInDays: nil, renewals: 0, statementExpected: false))
        bill("Late", due: at(3, 8), in: app)
        bill("Soon", due: at(3, 13), in: app)
        bill("Sooner", due: at(3, 11), in: app)
        bill("Later", due: at(3, 25), in: app)
        bill("Stream", due: at(3, 12), category: subscriptions.id, in: app)
        try app.persistence.context.save()
        let g = glance(app, now: at(3, 10))
        XCTAssertEqual(g.outlook, .init(billsDue: 2, billsLate: 1, nextDueInDays: 1, renewals: 1, statementExpected: false))
        XCTAssertEqual(g.upcoming?.first?.outlook?.nextDueInDays, 0, "tomorrow it is due that day")
        XCTAssertNil(glance(app, .progress, now: at(3, 10)).outlook)
    }

    func testTheInboxCountIsTheInboxs() throws {
        let app = try makeApp()
        func inbox() throws -> Int {
            try FinancialInboxService.snapshot(FinancialInboxLoader.input(context: app.persistence.context, documents: [], readingMessage: nil, dismissed: [],
                                                                          statementRepository: app.statements, now: at(3, 10), calendar: calendar)).summary.actionable
        }
        XCTAssertEqual(glance(app, .progress, now: at(3, 10)).inboxCount, try inbox())
        for i in 0..<3 {
            var draft = TransactionDraft(currencyCode: "USD", date: at(3, 10, i))
            draft.type = .expense
            draft.merchant = "Zebra \(i)"
            draft.amountText = "\(i + 4).50"
            _ = try app.inboxDrafts.saveDraft(draft, replacing: nil, now: at(3, 10, i))
        }
        let g = glance(app, .progress, now: at(3, 10))
        XCTAssertEqual(g.inboxCount, try inbox())
        XCTAssertEqual(g.inboxCount, 3)
    }

    func testTheMonthlyReviewIsOfferedForAWeekAndOnlyWithSomethingInIt() throws {
        let app = try makeApp(budget: false)
        XCTAssertNil(glance(app, .progress, now: at(3, 2)).review?.ready, "nothing in February")
        for day in 1...20 { try spend(1_000, on: at(3, day, 10), in: app) }
        for day in 1...7 { XCTAssertEqual(glance(app, .progress, now: at(4, day)).review?.ready, .month, "April \(day)") }
        XCTAssertNotEqual(glance(app, .progress, now: at(4, 8)).review?.ready, .month)
    }

    func testTheBudgetsStateIsThatOfTheMonth() throws {
        let app = try makeApp()
        var g = glance(app, .amounts, now: at(3, 10, 15))
        XCTAssertEqual(g.budget?.leftMinorUnits, 311_111 - 2_345)
        XCTAssertEqual(g.budget?.spentTenths, 0)
        try spend(200_000, on: at(3, 10, 11), in: app)
        g = glance(app, .status, now: at(3, 10, 15))
        XCTAssertEqual(g.budget, .init(spentTenths: 6, isOver: false, leftMinorUnits: nil, currencyCode: "USD"))
        XCTAssertEqual(g.allowance?.status, "overToday")
        try spend(200_000, on: at(3, 10, 12), in: app)
        g = glance(app, .status, now: at(3, 10, 15))
        XCTAssertEqual(g.budget?.isOver, true)
        XCTAssertEqual(BudgetFace(try XCTUnwrap(g.budget), amountsShown: false).headline, "Your budget needs attention")
    }

    func testWithoutABudgetNothingIsSaidAboutOne() throws {
        let g = glance(try makeApp(budget: false), .status, now: at(3, 10))
        XCTAssertNil(g.allowance)
        XCTAssertNil(g.budget)
        XCTAssertEqual(AllowanceFace(.ready(g)).headline, "Set an overall budget")
        XCTAssertFalse(ActionFace.today(.ready(g), at: at(3, 10), calendar: calendar).lines.contains { $0.text.contains("track") })
    }

    func testTenthsAreNeverRoundedUp() {
        for (part, whole, tenths) in [(0, 100, 0), (9, 100, 0), (99, 100, 9), (999_999, 1_000_000, 9), (100, 100, 10), (500, 100, 10), (-5, 100, 0), (5, 0, 0)] {
            XCTAssertEqual(TallyGlanceBuilder.tenths(Int64(part), of: Int64(whole)), tenths, "\(part) of \(whole)")
        }
        XCTAssertEqual(TallyGlanceBuilder.tenths(.max, of: .max), 10)
    }

    #if DEBUG
    func testEachDemoStateHasItsLevel() throws {
        defer {
            WidgetPreferences().reset()
            DisplayPrivacy().reset()
        }
        let expected: [DemoWidgets: WidgetPrivacyLevel] = [.states: .status, .progress: .progress, .maximum: .maximum, .amounts: .amounts, .hidden: .status, .locked: .maximum,
                                                           .lockedProgress: .progress, .lockedStatus: .status, .noBudget: .status]
        for state in DemoWidgets.allCases {
            let app = try ScreenshotDemo.makeContainer(engagement: nil, widgets: state)
            let privacy = GlancePrivacy.resolve(lock: AppLockPreference(reading: app.reads.settings), choice: WidgetPreferences().privacy, display: DisplayPrivacy())
            XCTAssertEqual(privacy.level, expected[state], state.rawValue)
            XCTAssertEqual(privacy.lockIsOn, state.isLocked, state.rawValue)
        }
    }
    #endif
}
