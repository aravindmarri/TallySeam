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
            (.bills(nil), { $0.billsRoute != nil && $0.billsRoute?.billId == nil }),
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

    func testNothingOpensOverTheGettingStartedGuide() throws {
        let app = try makeApp()
        app.onboarding = .firstLaunch
        XCTAssertFalse(AppShortcutRouting.open(.addExpense, in: app))
        XCTAssertNil(app.quickCapture)
        XCTAssertFalse(AppShortcutRouting.open(.allowance, in: app))
        XCTAssertNil(app.allowanceRoute)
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
    }

    func testEveryActionOpensTheApp() {
        XCTAssertTrue(AddExpenseIntent.openAppWhenRun)
        XCTAssertTrue(AddIncomeIntent.openAppWhenRun)
        XCTAssertTrue(OpenDailyTallyIntent.openAppWhenRun)
        XCTAssertTrue(OpenFinancialInboxIntent.openAppWhenRun)
        XCTAssertTrue(OpenDailyAllowanceIntent.openAppWhenRun)
    }

    func testTheShortcutsListOffersFiveActions() {
        XCTAssertEqual(TallySeamShortcuts.appShortcuts.count, 5)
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
