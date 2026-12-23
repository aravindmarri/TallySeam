import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// The widgets' copy of today: made by the app's own services for today and the next mornings, written only when it says
/// something new, rewritten at once for the app lock, and gone after Delete All Data. Synthetic data only.
@MainActor
final class WidgetRefreshTests: XCTestCase {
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

    private func defaults() throws -> UserDefaults {
        let name = "widget-refresh-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func folder(create: Bool = true) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "WidgetRefresh-\(UUID().uuidString)", directoryHint: .isDirectory)
        if create { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        folders.append(url)
        return url
    }

    private func makeApp(budget: Int64? = 310_000) throws -> AppContainer {
        let persistence = try PersistenceService(inMemory: true)
        try persistence.seedDefaultsIfNeeded()
        try persistence.settings().preferredCurrencyCode = "USD"
        if let budget {
            persistence.context.insert(Budget(categoryId: nil, amountMinorUnits: budget, currencyCode: "USD", effectiveStartMonth: at(1, 1)))
        }
        try persistence.context.save()
        let app = AppContainer(persistence: persistence, receiptStorage: ReceiptStorageService(rootURL: try folder()),
                               finance: FinanceCalculationService(calendar: calendar), authenticator: WidgetStubAuthenticator(),
                               onboardingStore: OnboardingStore(defaults: try defaults()), notificationScheduler: WidgetFakeScheduler(),
                               inboxDismissals: FinancialInboxDismissals(defaults: try defaults()),
                               catchUpPreferences: CatchUpPreferences(defaults: try defaults()),
                               achievementPreferences: TallyAchievementPreferences(defaults: try defaults()),
                               paymentCaptures: PaymentCaptureCenter())
        try spend(2_000, on: at(3, 30, 9), in: app)
        return app
    }

    private func spend(_ amount: Int64, on date: Date, in app: AppContainer) throws {
        try app.transactions.insertImported([TransactionRecord(transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: amount,
                                                               currencyCode: "USD", merchant: "Synthetic Shop", title: "Synthetic", transactionType: .expense)])
    }

    private func setLock(_ on: Bool, in app: AppContainer) throws {
        try app.persistence.settings().requireBiometricUnlock = on
        try app.persistence.context.save()
    }

    /// One widget setup: where it writes, what is chosen, and how often iOS was asked to redraw.
    @MainActor
    private final class Widgets {
        let store: TallyGlanceStore
        let preferences: WidgetPreferences
        let privacy: DisplayPrivacy
        var redraws = 0

        init(folder: URL?, defaults: UserDefaults, showsAmounts: Bool = true) {
            store = TallyGlanceStore(folder: folder)
            preferences = WidgetPreferences(defaults: defaults)
            privacy = DisplayPrivacy(defaults: defaults)
            preferences.setShowAmounts(showsAmounts)
        }

        func refresh(_ app: AppContainer, now: Date, timeZone: TimeZone) -> TallyGlanceWriter.Outcome {
            TallyGlanceWriter.refresh(app: app, store: store, preferences: preferences, privacy: privacy, now: now, timeZone: timeZone,
                                      redraw: { self.redraws += 1 })
        }
    }

    // MARK: The coming mornings

    func testTheNextMorningsAreWhatTallySeamWouldShowThen() throws {
        let app = try makeApp()
        let glance = TallyGlanceWriter.current(app: app, amountsShown: true, now: at(3, 30, 15), timeZone: zone)
        XCTAssertEqual(glance.day, "2027-03-30")
        XCTAssertEqual(glance.allowance?.daysLeft, 2)
        XCTAssertEqual(glance.allowance?.dailyAllowanceMinorUnits, 155_000, "310,000 over two days")
        XCTAssertEqual(glance.allowance?.leftTodayMinorUnits, 153_000)
        XCTAssertEqual(glance.upcoming?.map(\.day), ["2027-03-31", "2027-04-01"])
        let next = try XCTUnwrap(glance.upcoming)
        XCTAssertEqual(next[0].allowance?.leftTodayMinorUnits, 308_000, "the last day of March has everything that is left")
        XCTAssertEqual(next[1].allowance?.leftTodayMinorUnits, 10_333, "April starts with its own budget over thirty days")
        XCTAssertEqual(next[1].allowance?.daysLeft, 30)
        XCTAssertEqual(next[1].rings.count, 3)
        // The same as asking on that morning.
        let onTheDay = TallyGlanceWriter.current(app: app, amountsShown: true, now: at(3, 31, 7), timeZone: zone)
        XCTAssertEqual(onTheDay.allowance, next[0].allowance)
        XCTAssertEqual(onTheDay.rings, next[0].rings)
    }

    func testTodayIsWhereTheIPhoneIs() throws {
        let app = try makeApp()
        let kolkata = TimeZone(identifier: "Asia/Kolkata")!
        XCTAssertEqual(TallyGlanceWriter.current(app: app, amountsShown: false, now: at(3, 30, 23), timeZone: kolkata).day, "2027-03-31")
    }

    func testAMissingBudgetIsSaidAndNotGuessed() throws {
        let app = try makeApp(budget: nil)
        let glance = TallyGlanceWriter.current(app: app, amountsShown: true, now: at(3, 30, 15), timeZone: zone)
        XCTAssertNil(glance.allowance)
        XCTAssertEqual(AllowanceFace(.ready(glance)).headline, "Set an overall budget")
        XCTAssertEqual(glance.rings.count, 3, "the rings don't need one")
    }

    // MARK: Writing only what is new

    func testNothingIsWrittenOrRedrawnWithoutAChange() throws {
        let app = try makeApp()
        let w = Widgets(folder: try folder(), defaults: try defaults())
        XCTAssertEqual(w.refresh(app, now: at(3, 30, 15), timeZone: zone), .written)
        XCTAssertEqual(w.refresh(app, now: at(3, 30, 16), timeZone: zone), .unchanged)
        XCTAssertEqual(w.redraws, 1)
        XCTAssertEqual(w.store.read()?.generatedAt, at(3, 30, 15))
        try spend(500, on: at(3, 30, 16), in: app)
        XCTAssertEqual(w.refresh(app, now: at(3, 30, 17), timeZone: zone), .written)
        XCTAssertEqual(w.store.read()?.allowance?.leftTodayMinorUnits, 152_500)
        XCTAssertEqual(w.redraws, 2)
        XCTAssertEqual(w.refresh(app, now: at(3, 31, 8), timeZone: zone), .written, "a new day is a change too")
    }

    func testTheAppLockIsFollowedAtOnce() throws {
        let app = try makeApp()
        let w = Widgets(folder: try folder(), defaults: try defaults())
        _ = w.refresh(app, now: at(3, 30, 15), timeZone: zone)
        try setLock(true, in: app)
        XCTAssertEqual(w.refresh(app, now: at(3, 30, 15), timeZone: zone), .written)
        let locked = try XCTUnwrap(w.store.read())
        XCTAssertTrue(locked.appLockOn)
        XCTAssertNil(locked.allowance)
        XCTAssertNil(locked.upcoming)
        XCTAssertTrue(locked.rings.isEmpty)
        try setLock(false, in: app)
        XCTAssertEqual(w.refresh(app, now: at(3, 30, 15), timeZone: zone), .written)
        XCTAssertNotNil(w.store.read()?.allowance?.leftTodayMinorUnits)
        XCTAssertEqual(w.redraws, 3)
    }

    func testHidingAmountsInTheAppTakesThemOutOfTheWidgets() throws {
        let app = try makeApp()
        let d = try defaults()
        let w = Widgets(folder: try folder(), defaults: d)
        _ = w.refresh(app, now: at(3, 30, 15), timeZone: zone)
        for key in [DisplayPrivacy.hideIncomeKey, DisplayPrivacy.hideNetWorthKey, DisplayPrivacy.hideInBackgroundKey] {
            d.set(true, forKey: key)
            XCTAssertEqual(w.refresh(app, now: at(3, 30, 15), timeZone: zone), .written, key)
            XCTAssertNil(w.store.read()?.allowance?.leftTodayMinorUnits, key)
            XCTAssertNil(w.store.read()?.upcoming?.first?.allowance?.leftTodayMinorUnits, key)
            d.removeObject(forKey: key)
            _ = w.refresh(app, now: at(3, 30, 15), timeZone: zone)
            XCTAssertNotNil(w.store.read()?.allowance?.leftTodayMinorUnits, key)
        }
        w.preferences.setShowAmounts(false)
        XCTAssertEqual(w.refresh(app, now: at(3, 30, 15), timeZone: zone), .written)
        XCTAssertNil(w.store.read()?.allowance?.leftTodayMinorUnits)
    }

    func testHidingAmountsInTheAppTakesThemOffTheWatchToo() throws {
        let app = try makeApp()
        let d = try defaults()
        let watch = WatchPreferences(defaults: d), privacy = DisplayPrivacy(defaults: d)
        func glance() -> TallyGlance? {
            TallyGlanceWriter.watchGlance(app: app, preferences: watch, privacy: privacy, now: at(3, 30, 15), timeZone: zone)
        }
        XCTAssertNil(glance()?.allowance?.leftTodayMinorUnits, "off until it is turned on")
        watch.setShowAmounts(true)
        XCTAssertNotNil(glance()?.allowance?.leftTodayMinorUnits)
        for key in [DisplayPrivacy.hideIncomeKey, DisplayPrivacy.hideNetWorthKey, DisplayPrivacy.hideInBackgroundKey] {
            d.set(true, forKey: key)
            let hidden = try XCTUnwrap(glance(), key)
            XCTAssertFalse(hidden.amountsShown, key)
            XCTAssertNotNil(hidden.allowance, "the state stays")
            XCTAssertNil(hidden.allowance?.leftTodayMinorUnits, key)
            XCTAssertNil(hidden.upcoming?.first?.allowance?.leftTodayMinorUnits, key)
            d.removeObject(forKey: key)
        }
        XCTAssertNotNil(glance()?.allowance?.leftTodayMinorUnits)
        watch.setPaused(true)
        XCTAssertNil(glance(), "sharing is off")
    }

    func testWithoutTheAppGroupItSaysSo() throws {
        let app = try makeApp()
        let w = Widgets(folder: nil, defaults: try defaults())
        XCTAssertEqual(w.refresh(app, now: at(3, 30, 15), timeZone: zone), .unavailable)
        XCTAssertEqual(w.redraws, 0)
        XCTAssertFalse(try w.store.write(.placeholder(now: at(3, 30))), "and doesn't pretend to have written")
    }

    func testACopyThatCannotBeReplacedIsRemoved() throws {
        let app = try makeApp()
        let w = Widgets(folder: try folder(create: false), defaults: try defaults())
        XCTAssertEqual(w.refresh(app, now: at(3, 30, 15), timeZone: zone), .failed)
        XCTAssertEqual(w.redraws, 1, "widgets are told, so they stop showing the old copy")
        XCTAssertNil(w.store.read())
    }

    // MARK: Delete All Data

    func testDeleteAllDataLeavesNothingForTheWidgets() throws {
        let app = try makeApp()
        let dir = try folder()
        let w = Widgets(folder: dir, defaults: try defaults())
        _ = w.refresh(app, now: at(3, 30, 15), timeZone: zone)
        _ = try app.backup.deleteAllData()
        TallyGlanceWriter.erase(store: w.store, redraw: { w.redraws += 1 })
        w.preferences.reset()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
        XCTAssertEqual(w.redraws, 2)
        XCTAssertEqual(GlanceState.at(at(3, 30, 16), glance: w.store.read(), isAvailable: true, calendar: calendar), .notReady)
        // The next copy is an empty start.
        XCTAssertEqual(w.refresh(app, now: at(3, 30, 16), timeZone: zone), .written)
        let fresh = try XCTUnwrap(w.store.read())
        XCTAssertNil(fresh.allowance)
        XCTAssertFalse(fresh.amountsShown)
        XCTAssertEqual(fresh.inboxCount, 0)
    }
}

private struct WidgetStubAuthenticator: DeviceAuthenticating {
    func canAuthenticate() -> Bool { true }
    func authenticate(reason: String) async -> Bool { false }
    var biometryName: String { "Face ID" }
}

private actor WidgetFakeScheduler: NotificationScheduling {
    func authorization() -> ReminderAuthorization { .notDetermined }
    func requestAuthorization() -> Bool { false }
    func pendingIdentifiers() -> [String] { [] }
    func removePending(_ identifiers: [String]) {}
    func deliveredIdentifiers() -> [String] { [] }
    func removeDelivered(_ identifiers: [String]) {}
    func add(_ reminder: PlannedReminder, calendar: Calendar) throws {}
}

#if DEBUG
/// The demo states behind the pictures. They use the same code as everyone's widgets.
@MainActor
final class WidgetDemoTests: XCTestCase {
    func testEachDemoStateIsWhatItsPictureClaims() throws {
        defer {
            WidgetPreferences().reset()
            DisplayPrivacy().reset()
        }
        for state in DemoWidgets.allCases {
            let app = try ScreenshotDemo.makeContainer(engagement: nil, widgets: state)
            let amounts = WidgetAmounts(preferences: WidgetPreferences(), privacy: DisplayPrivacy())
            let glance = TallyGlanceWriter.current(app: app, amountsShown: amounts == .shown)
            XCTAssertEqual(glance.appLockOn, state == .locked, state.rawValue)
            XCTAssertEqual(glance.allowance == nil, state == .locked || state == .noBudget, state.rawValue)
            XCTAssertEqual(glance.allowance?.leftTodayMinorUnits != nil, state == .amounts, state.rawValue)
            XCTAssertEqual(amounts == .hiddenByPrivacyOptions, state == .hidden, state.rawValue)
        }
        _ = try ScreenshotDemo.makeContainer(engagement: nil, widgets: nil)
        XCTAssertFalse(WidgetPreferences().showAmounts, "an ordinary demo launch starts from the defaults")
    }
}
#endif
