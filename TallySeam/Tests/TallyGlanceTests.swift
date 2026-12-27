import Foundation
import XCTest
@testable import TallySeam

/// Momentum Phase 12: what widgets may show. The app lock hides everything, amounts need the user's choice, nothing
/// identifying is ever included, and the file is written only where the App Group exists. Synthetic data only.
@MainActor
final class TallyGlanceTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var folders: [URL] = []

    override func tearDown() {
        for url in folders { try? FileManager.default.removeItem(at: url) }
        folders = []
        super.tearDown()
    }

    private var now: Date { calendar.date(from: DateComponents(year: 2027, month: 3, day: 10, hour: 15))! }

    private func allowance(budget: Int64? = 310_000) -> DailyAllowanceReport {
        DailyAllowanceService.evaluate(DailyAllowanceInput(
            now: now, calendar: calendar, currencyCode: "USD", monthlyBudgetMinorUnits: budget, previousMonthBudgetMinorUnits: nil,
            records: [TransactionRecord(transactionDate: calendar.date(from: DateComponents(year: 2027, month: 3, day: 10, hour: 9))!,
                                        amountMinorUnits: 2_000, currencyCode: "USD", merchant: "Synthetic Merchant", title: "Synthetic",
                                        transactionType: .expense)],
            bills: [], reserves: []))
    }

    private func rings() -> TallyRingSnapshot {
        let today = DayKey(now, calendar: calendar)
        return TallyRingsService.snapshot(TallyRingsInput(today: today, firstWeekday: 1, weeklyGoal: 5, trackingStart: today.adding(days: -20),
                                                          weekStates: [:], statements: [], checkIns: [], preferredCurrency: "USD"))
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "Glance-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        folders.append(url)
        return url
    }

    func testTheAppLockHidesEverything() {
        let g = TallyGlanceBuilder.make(now: now, calendar: calendar, appLockOn: true, amountsShown: true, allowance: allowance(),
                                        rings: rings(), inboxCount: 4)
        XCTAssertTrue(g.appLockOn)
        XCTAssertNil(g.allowance)
        XCTAssertTrue(g.rings.isEmpty)
        XCTAssertNil(g.inboxCount)
        XCTAssertFalse(g.amountsShown)
        XCTAssertEqual(g.day, "2027-03-10")
    }

    func testAmountsNeedTheUsersChoice() throws {
        let hidden = TallyGlanceBuilder.make(now: now, calendar: calendar, appLockOn: false, amountsShown: false, allowance: allowance(),
                                             rings: rings(), inboxCount: 2)
        let a = try XCTUnwrap(hidden.allowance)
        XCTAssertNil(a.leftTodayMinorUnits)
        XCTAssertNil(a.dailyAllowanceMinorUnits)
        XCTAssertEqual(a.status, "onTrack")
        XCTAssertEqual(a.daysLeft, 22)
        XCTAssertEqual(hidden.inboxCount, 2)
        XCTAssertEqual(hidden.rings.count, 3)

        let shown = TallyGlanceBuilder.make(now: now, calendar: calendar, appLockOn: false, amountsShown: true, allowance: allowance(),
                                            rings: rings(), inboxCount: 2)
        XCTAssertEqual(shown.allowance?.dailyAllowanceMinorUnits, 14_090, "310,000 / 22, rounded down")
        XCTAssertEqual(shown.allowance?.leftTodayMinorUnits, 12_090)
    }

    func testNoBudgetMeansNoAllowanceInTheGlance() {
        let g = TallyGlanceBuilder.make(now: now, calendar: calendar, appLockOn: false, amountsShown: true, allowance: allowance(budget: nil),
                                        rings: nil, inboxCount: nil)
        XCTAssertNil(g.allowance)
        XCTAssertTrue(g.rings.isEmpty)
    }

    func testNothingIdentifyingIsEverEncoded() throws {
        let g = TallyGlanceBuilder.make(now: now, calendar: calendar, appLockOn: false, amountsShown: true, allowance: allowance(),
                                        rings: rings(), inboxCount: 1)
        let json = String(decoding: try JSONEncoder().encode(g), as: UTF8.self)
        XCTAssertFalse(json.contains("Synthetic Merchant"))
        XCTAssertFalse(json.contains("Synthetic\""))
        let keys = Set((try JSONSerialization.jsonObject(with: try JSONEncoder().encode(g)) as? [String: Any])?.keys.map { $0 } ?? [])
        XCTAssertEqual(keys, ["version", "generatedAt", "day", "appLockOn", "amountsShown", "allowance", "rings", "inboxCount", "privacy", "budget"])
    }

    func testTheWidgetReappliesTheRulesToWhatItReads() {
        var tampered = TallyGlance(generatedAt: now, day: "2027-03-10", appLockOn: true, amountsShown: true,
                                   allowance: .init(currencyCode: "USD", status: "onTrack", daysLeft: 3, leftTodayMinorUnits: 5,
                                                    dailyAllowanceMinorUnits: 9),
                                   rings: [.init(id: "a", title: "A", symbol: "circle", completed: 1, total: 2, isComplete: false)], inboxCount: 3)
        var safe = tampered.applyingPrivacyRules()
        XCTAssertNil(safe.allowance)
        XCTAssertTrue(safe.rings.isEmpty)
        tampered.appLockOn = false
        tampered.amountsShown = false
        tampered.inboxCount = 5_000
        safe = tampered.applyingPrivacyRules()
        XCTAssertNil(safe.allowance?.leftTodayMinorUnits)
        XCTAssertNil(safe.allowance?.dailyAllowanceMinorUnits)
        XCTAssertEqual(safe.inboxCount, 999)
    }

    func testRingFractionsStayBetweenZeroAndOne() {
        XCTAssertNil(TallyGlance.Ring(id: "a", title: "A", symbol: "s", completed: nil, total: nil, isComplete: false).fraction)
        XCTAssertNil(TallyGlance.Ring(id: "a", title: "A", symbol: "s", completed: 1, total: 0, isComplete: false).fraction)
        XCTAssertEqual(TallyGlance.Ring(id: "a", title: "A", symbol: "s", completed: 9, total: 3, isComplete: true).fraction, 1)
        XCTAssertEqual(TallyGlance.Ring(id: "a", title: "A", symbol: "s", completed: 1, total: 4, isComplete: false).fraction, 0.25)
    }

    func testStaleWhenFromAnotherDay() {
        let g = TallyGlance(generatedAt: now, day: "2027-03-10", appLockOn: false, amountsShown: false, allowance: nil, rings: [], inboxCount: nil)
        XCTAssertFalse(g.isStale(today: "2027-03-10"))
        XCTAssertTrue(g.isStale(today: "2027-03-11"))
    }

    // MARK: Store

    func testWithoutTheAppGroupNothingIsWritten() throws {
        let store = TallyGlanceStore(folder: nil)
        XCTAssertFalse(store.isAvailable)
        XCTAssertNoThrow(try store.write(.placeholder(now: now)))
        XCTAssertNil(store.read())
        store.delete()
    }

    func testTheAppGroupCopyRoundTripsAndIsErased() throws {
        let store = TallyGlanceStore(folder: try folder())
        let g = TallyGlanceBuilder.make(now: now, calendar: calendar, appLockOn: false, amountsShown: false, allowance: allowance(),
                                        rings: rings(), inboxCount: 1)
        try store.write(g)
        XCTAssertEqual(store.read(), g)
        #if canImport(Darwin)
        let file = try XCTUnwrap(store.folder).appending(path: TallyGlanceStore.fileName)
        XCTAssertEqual(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true, "The iPhone's own backup leaves it out")
        #endif
        TallyGlanceWriter.erase(store: store)
        XCTAssertNil(store.read())
    }

    func testOversizedOrUnknownFilesAreIgnored() throws {
        let dir = try folder()
        let store = TallyGlanceStore(folder: dir)
        let url = dir.appending(path: TallyGlanceStore.fileName)
        try Data(repeating: 0x20, count: TallyGlanceStore.maximumBytes + 1).write(to: url)
        XCTAssertNil(store.read())
        try Data("{\"version\": 99}".utf8).write(to: url)
        XCTAssertNil(store.read())
        try Data("not json".utf8).write(to: url)
        XCTAssertNil(store.read())
    }

    func testTheWidgetChoiceIsOffByDefaultAndResets() throws {
        let suite = "widgets-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = WidgetPreferences(defaults: defaults)
        XCTAssertFalse(prefs.showAmounts)
        prefs.setShowAmounts(true)
        XCTAssertTrue(prefs.showAmounts)
        prefs.reset()
        XCTAssertFalse(prefs.showAmounts)
    }
}
