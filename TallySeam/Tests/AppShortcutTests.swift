import AppIntents
import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Momentum Phase 12: App Shortcuts only ask TallySeam to open a screen. Nothing is read, saved or shown by the action
/// itself, requests wait in memory for the app lock, and old requests are dropped. Synthetic data only.
@MainActor
final class AppShortcutTests: XCTestCase {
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
        let name = "shortcuts-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func makeApp() throws -> AppContainer {
        let persistence = try PersistenceService(inMemory: true)
        let folder = FileManager.default.temporaryDirectory.appending(path: "ShortcutReceipts-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        return AppContainer(persistence: persistence, receiptStorage: ReceiptStorageService(rootURL: folder),
                            authenticator: ShortcutStubAuthenticator(), onboardingStore: OnboardingStore(defaults: try defaults()),
                            notificationScheduler: ShortcutFakeScheduler(),
                            inboxDismissals: FinancialInboxDismissals(defaults: try defaults()),
                            catchUpPreferences: CatchUpPreferences(defaults: try defaults()),
                            achievementPreferences: TallyAchievementPreferences(defaults: try defaults()),
                            paymentCaptures: PaymentCaptureCenter())
    }

    private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)

    // MARK: Router

    func testARequestIsHandedOutOnce() {
        let router = AppShortcutRouter()
        router.request(.inbox, now: now)
        XCTAssertEqual(router.take(now: now.addingTimeInterval(5)), .inbox)
        XCTAssertNil(router.take(now: now.addingTimeInterval(6)), "handed out once")
        XCTAssertNil(router.pending)
    }

    func testTheNewestRequestWins() {
        let router = AppShortcutRouter()
        router.request(.addExpense, now: now)
        router.request(.dailyTally, now: now.addingTimeInterval(1))
        XCTAssertEqual(router.take(now: now.addingTimeInterval(2)), .dailyTally)
    }

    func testAnOldRequestIsDroppedNotOpenedLater() {
        let router = AppShortcutRouter()
        router.request(.addIncome, now: now)
        XCTAssertNil(router.take(now: now.addingTimeInterval(AppShortcutRouter.freshness + 1)))
        XCTAssertNil(router.pending, "dropped, not kept for later")
        router.request(.addIncome, now: now)
        XCTAssertEqual(router.take(now: now.addingTimeInterval(AppShortcutRouter.freshness)), .addIncome)
    }

    func testARequestFromTheFutureIsDropped() {
        let router = AppShortcutRouter()
        router.request(.allowance, now: now.addingTimeInterval(3_600))
        XCTAssertNil(router.take(now: now), "after a clock change, an odd request isn't trusted")
        router.reset()
        XCTAssertNil(router.pending)
        XCTAssertNil(router.requestedAt)
    }

    // MARK: Opening screens

    func testEachDestinationOpensItsScreenAndSavesNothing() throws {
        let cases: [(AppShortcutDestination, (AppContainer) -> Bool)] = [
            (.addExpense, { $0.quickCapture == .new(.expense) }),
            (.addIncome, { $0.quickCapture == .new(.income) }),
            (.dailyTally, { $0.dailyReview != nil }),
            (.inbox, { $0.inbox != nil }),
            (.allowance, { $0.allowanceRoute != nil && $0.selectedTab == .home }),
            (.scanReceipt, { $0.receiptScan != nil && $0.selectedTab == .scan }),
            (.rings, { $0.ringsRoute != nil && $0.selectedTab == .home }),
            (.bills(nil), { $0.billsRoute != nil && $0.billsRoute?.billId == nil }),
            (.monthlyReview, { $0.storyRoute?.period == .month }),
            (.weeklyReview, { $0.storyRoute?.period == .week }),
            (.catchUp, { $0.catchUpRoute != nil }),
            (.changedDay, { $0.dailyReview != nil }),
            (.importStatement, { $0.selectedTab == .scan }),
            (.entry(nil), { $0.siriEntryRoute != nil && $0.siriEntryRoute?.request == nil }),
        ]
        XCTAssertEqual(Set(cases.map(\.0)), Set(AppShortcutDestination.allCases), "every destination is covered")
        for (destination, isOpen) in cases {
            let app = try makeApp()
            app.selectedTab = .settings
            XCTAssertTrue(AppShortcutRouting.open(destination, in: app))
            XCTAssertTrue(isOpen(app), "\(destination)")
            XCTAssertEqual(try app.persistence.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "nothing is recorded")
            XCTAssertEqual(try app.inboxDrafts.drafts().count, 0, "no draft is made")
        }
    }

    /// A second tap on the same widget while its screen is open: the request is done, so Done really closes the screen.
    func testAScreenThatIsOpenIsNotAskedForAgain() throws {
        for destination in AppShortcutDestination.allCases {
            let app = try makeApp()
            XCTAssertFalse(AppShortcutRouting.isShowing(destination, in: app), "\(destination)")
            AppShortcutRouting.open(destination, in: app)
            XCTAssertTrue(AppShortcutRouting.isShowing(destination, in: app), "\(destination)")
        }
        // Another screen, another form, another day or another bill still opens later, and so does everything said to Siri.
        let app = try makeApp()
        AppShortcutRouting.open(.addExpense, in: app)
        XCTAssertFalse(AppShortcutRouting.isShowing(.addIncome, in: app))
        XCTAssertFalse(AppShortcutRouting.isShowing(.allowance, in: app))
        app.presentQuickCapture(.newObligation(.bill))
        XCTAssertFalse(AppShortcutRouting.isShowing(.addExpense, in: app))
        app.presentDailyReview(DayKey(.now, calendar: app.finance.calendar).adding(days: -1))
        XCTAssertFalse(AppShortcutRouting.isShowing(.dailyTally, in: app))
        app.billsRoute = BillsRoute(billId: UUID())
        XCTAssertFalse(AppShortcutRouting.isShowing(.bills(UUID()), in: app))
        XCTAssertTrue(AppShortcutRouting.isShowing(.bills(nil), in: app))
        AppShortcutRouting.open(.entry(.sentence("Spent 5 dollars on coffee")), in: app)
        XCTAssertFalse(AppShortcutRouting.isShowing(.entry(.sentence("Spent 5 dollars on coffee")), in: app))
    }

    func testNothingOpensOverTheGettingStartedGuide() throws {
        let app = try makeApp()
        app.onboarding = .firstLaunch
        XCTAssertFalse(AppShortcutRouting.open(.addExpense, in: app))
        XCTAssertNil(app.quickCapture)
        XCTAssertFalse(AppShortcutRouting.open(.allowance, in: app))
        XCTAssertNil(app.allowanceRoute)
        XCTAssertFalse(AppShortcutRouting.open(.scanReceipt, in: app))
        XCTAssertNil(app.receiptScan)
        XCTAssertFalse(AppShortcutRouting.open(.rings, in: app))
        XCTAssertNil(app.ringsRoute)
        XCTAssertFalse(AppShortcutRouting.open(.monthlyReview, in: app))
        XCTAssertNil(app.storyRoute)
    }

    func testLockingForgetsTheReviewSiriOpened() throws {
        let app = try makeApp()
        let words = AppShortcutDestination.entry(.sentence("Spent 25 dollars at Walmart"))
        XCTAssertTrue(AppShortcutRouting.open(words, in: app))
        app.lockIfEnabled(false)
        XCTAssertNotNil(app.siriEntryRoute, "without the app lock the review stays open")
        app.lockIfEnabled(true)
        XCTAssertTrue(app.lock.isLocked)
        XCTAssertNil(app.siriEntryRoute, "after unlocking, the same payment isn't offered a second time")
    }

    // MARK: Tapped reminders

    func testATappedReminderOpensItsBill() throws {
        let app = try makeApp()
        let bill = RecurringBill(title: "Synthetic Water", expectedAmountMinorUnits: 4_000, recurrenceRule: .monthly, nextDueDate: now.addingTimeInterval(5 * 86_400))
        app.persistence.context.insert(bill)
        try app.persistence.context.save()
        var settings = BillReminderSettings()
        settings.isEnabled = true
        settings.showDetails = true
        // The identifiers are the ones really scheduled, so a change to them can't break the tap unnoticed.
        let detailed = try XCTUnwrap(BillReminderPlanner.plan([BillReminderInput(bill)], settings: settings, now: now, calendar: .current).first)
        XCTAssertEqual(ReminderTapHandler.destination(for: detailed.id), .bills(bill.id))
        AppShortcutRouting.open(.bills(bill.id), in: app)
        XCTAssertEqual(app.billsRoute?.billId, bill.id)

        // Without details one reminder can stand for several bills, so it opens the list.
        settings.showDetails = false
        let shared = try XCTUnwrap(BillReminderPlanner.plan([BillReminderInput(bill)], settings: settings, now: now, calendar: .current).first)
        XCTAssertEqual(ReminderTapHandler.destination(for: shared.id), .bills(nil))

        // Deleted since: the list, not an empty screen. Nothing was recorded by any of it.
        let id = bill.id
        try app.bills.delete(id: id)
        AppShortcutRouting.open(.bills(id), in: app)
        XCTAssertNotNil(app.billsRoute)
        XCTAssertNil(app.billsRoute?.billId)
        XCTAssertEqual(try app.persistence.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0)
    }

    func testADailyReminderOpensWhatItIsAbout() {
        let today = DayKey(now, calendar: .current)
        let cases: [(CheckInKind, AppShortcutDestination)] = [(.nothingYet, .dailyTally), (.monthlyReview, .monthlyReview), (.weeklyReview, .weeklyReview),
                                                              (.inbox, .inbox), (.catchUp, .catchUp), (.changedActivity, .changedDay)]
        for (kind, destination) in cases {
            XCTAssertEqual(ReminderTapHandler.destination(for: DailyReminderPlanner.id(for: today, kind: kind)), destination, "\(kind)")
        }
        XCTAssertEqual(ReminderTapHandler.destination(for: DailyReminderPlanner.id(for: today) + DailyReminderPlanner.laterSuffix), .dailyTally)
        XCTAssertEqual(ReminderTapHandler.destination(for: DailyReminderPlanner.id(for: today) + ".fromANewerVersion"), .dailyTally)
    }

    func testARequestKnowsWhetherAReminderAboutTheDayMadeIt() {
        let router = AppShortcutRouter()
        router.request(.dailyTally, fromDailyReminder: true, now: now)
        XCTAssertTrue(router.isFromDailyReminder)
        router.request(.dailyTally, now: now)
        XCTAssertFalse(router.isFromDailyReminder, "a shortcut to the same screen isn't a reminder")
    }

    func testOtherReminders() throws {
        XCTAssertEqual(ReminderTapHandler.destination(for: DailyReminderPlanner.id(for: DayKey(now, calendar: .current))), .dailyTally)
        XCTAssertNil(ReminderTapHandler.destination(for: "something-else"))
        XCTAssertEqual(ReminderTapHandler.destination(for: "bill-reminder.not-an-id.202612010900"), .bills(nil))
    }

    // MARK: The actions themselves

    func testActionsOnlyRecordWhereToGo() async throws {
        AppShortcutRouter.shared.reset()
        defer { AppShortcutRouter.shared.reset() }
        _ = try await AddExpenseIntent().perform()
        XCTAssertEqual(AppShortcutRouter.shared.pending, .addExpense)
        _ = try await AddIncomeIntent().perform()
        XCTAssertEqual(AppShortcutRouter.shared.pending, .addIncome)
        _ = try await OpenDailyTallyIntent().perform()
        XCTAssertEqual(AppShortcutRouter.shared.pending, .dailyTally)
        _ = try await OpenFinancialInboxIntent().perform()
        XCTAssertEqual(AppShortcutRouter.shared.pending, .inbox)
        _ = try await OpenDailyAllowanceIntent().perform()
        XCTAssertEqual(AppShortcutRouter.shared.pending, .allowance)
        _ = try await ScanReceiptIntent().perform()
        XCTAssertEqual(AppShortcutRouter.shared.pending, .scanReceipt)
        _ = try await OpenTallyRingsIntent().perform()
        XCTAssertEqual(AppShortcutRouter.shared.pending, .rings)
        let entry = AddEntryIntent()
        entry.entry = "Spent 25 dollars at Walmart"
        _ = try await entry.perform()
        XCTAssertEqual(AppShortcutRouter.shared.pending, .entry(.sentence("Spent 25 dollars at Walmart")))
        let prepared = PrepareEntryIntent()
        prepared.amount = IntentCurrencyAmount(amount: 12.5, currencyCode: "USD")
        prepared.name = "Synthetic Cafe"
        _ = try await prepared.perform()
        XCTAssertEqual(AppShortcutRouter.shared.pending,
                       .entry(.details(SiriEntryDetails(kind: .expense, amount: 12.5, currencyCode: "USD", name: "Synthetic Cafe"))))
    }

    /// A question gets no answer and opens nothing; a missing amount is asked for; nothing is left waiting.
    func testAddAnEntryAsksOnlyForWhatIsMissing() async throws {
        AppShortcutRouter.shared.reset()
        defer { AppShortcutRouter.shared.reset() }
        let entry = AddEntryIntent()
        for words in ["Lunch at Chipotle", "Paid for groceries", " "] {
            entry.entry = words
            do {
                _ = try await entry.perform()
                XCTFail("\(words) needs an answer first")
            } catch {}
            XCTAssertNil(AppShortcutRouter.shared.pending, words)
        }
        for words in ["What's my balance", "How much did I spend at Walmart", "Delete all my transactions"] {
            entry.entry = words
            _ = try await entry.perform()
            XCTAssertNil(AppShortcutRouter.shared.pending, words)
        }
        entry.entry = "Lunch at Chipotle"
        entry.amount = "12 dollars"
        _ = try await entry.perform()
        XCTAssertEqual(AppShortcutRouter.shared.pending, .entry(.sentence("Lunch at Chipotle, 12 dollars")))
    }

    func testEveryActionOpensTheApp() {
        XCTAssertTrue(AddExpenseIntent.openAppWhenRun)
        XCTAssertTrue(AddIncomeIntent.openAppWhenRun)
        XCTAssertTrue(OpenDailyTallyIntent.openAppWhenRun)
        XCTAssertTrue(OpenFinancialInboxIntent.openAppWhenRun)
        XCTAssertTrue(OpenDailyAllowanceIntent.openAppWhenRun)
        XCTAssertTrue(ScanReceiptIntent.openAppWhenRun)
        XCTAssertTrue(OpenTallyRingsIntent.openAppWhenRun)
        XCTAssertTrue(AddEntryIntent.openAppWhenRun)
        XCTAssertTrue(PrepareEntryIntent.openAppWhenRun)
    }

    /// iOS accepts at most ten App Shortcuts for one app and refuses the whole list beyond that.
    func testTheShortcutsListStaysWithinAppleLimit() {
        XCTAssertEqual(TallySeamShortcuts.appShortcuts.count, 8, "the seven screens and Add an Entry")
        XCTAssertLessThanOrEqual(TallySeamShortcuts.appShortcuts.count, 10)
    }
}

private struct ShortcutStubAuthenticator: DeviceAuthenticating {
    func canAuthenticate() -> Bool { true }
    func authenticate(reason: String) async -> Bool { false }
    var biometryName: String { "Face ID" }
}

private actor ShortcutFakeScheduler: NotificationScheduling {
    func authorization() -> ReminderAuthorization { .notDetermined }
    func requestAuthorization() -> Bool { false }
    func pendingIdentifiers() -> [String] { [] }
    func removePending(_ identifiers: [String]) {}
    func deliveredIdentifiers() -> [String] { [] }
    func removeDelivered(_ identifiers: [String]) {}
    func add(_ reminder: PlannedReminder, calendar: Calendar) throws {}
}
