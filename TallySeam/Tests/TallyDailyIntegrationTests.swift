import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Momentum Phase 3 (Tally Daily) against a real SwiftData store: reviews after adds, edits, moves,
/// deletes and Undo; one review per day; time zones; backup and restore; Delete All Data; the
/// 7.0.0 → 8.0.0 migration; Quick Capture for a chosen day; reminders with a fake notification
/// center; and timing with large synthetic histories. Synthetic data only.
@MainActor
final class TallyDailyIntegrationTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var folders: [URL] = []

    override func tearDown() async throws {
        for f in folders { try? FileManager.default.removeItem(at: f) }
        folders = []
    }

    private func at(_ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, in calendar: Calendar? = nil) -> Date {
        (calendar ?? cal).date(from: DateComponents(year: 2026, month: m, day: d, hour: h, minute: min))!
    }
    private func key(_ m: Int, _ d: Int) -> DayKey { DayKey(year: 2026, month: m, day: d)! }
    private var today: DayKey { key(12, 10) }
    private var now: Date { at(12, 10, 21) }

    private struct Store {
        var persistence: PersistenceService
        var transactions: TransactionRepository
        var reviews: DailyReviewRepository
        @MainActor var context: ModelContext { persistence.context }
    }

    /// Keep the returned store for the whole test: a context traps once its container is released.
    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        return Store(persistence: p, transactions: TransactionRepository(context: p.context), reviews: DailyReviewRepository(context: p.context))
    }

    @discardableResult
    private func add(_ s: Store, _ type: TransactionType = .expense, amount: Int64 = 1_250, currency: String = "USD", at date: Date,
                     refund: Bool = false, countedMonth: Int? = nil) throws -> UUID {
        let r = TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: currency, title: "Synthetic",
                                  transactionType: type, isRefund: refund, countedMonth: countedMonth)
        s.context.insert(MoneyTransaction(record: r))
        try s.context.save()
        return r.id
    }

    private func state(_ s: Store, _ day: DayKey, calendar: Calendar? = nil) throws -> DailyDayState {
        try s.reviews.summary(for: day, today: today, calendar: calendar ?? cal).state
    }

    private func reviewRows(_ s: Store) throws -> Int { try s.context.fetchCount(FetchDescriptor<DailyFinancialReview>()) }

    // MARK: Declarations

    func testEmptyDayIsNotReviewedUntilTheUserSaysSo() throws {
        let s = try makeStore()
        XCTAssertEqual(try state(s, today), .notReviewed)
        XCTAssertThrowsError(try s.reviews.confirm(.allRecorded, day: today, today: today, calendar: cal, now: now))
        XCTAssertThrowsError(try s.reviews.confirm(.noSpending, day: today, today: today, calendar: cal, now: now))
        try s.reviews.confirm(.noActivity, day: today, today: today, calendar: cal, now: now)
        XCTAssertEqual(try state(s, today), .reviewed(.noActivity))
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "no zero-value or placeholder record is created")
    }

    func testNoSpendingDayWithIncomeAndTransfers() throws {
        let s = try makeStore()
        try add(s, .income, amount: 300_000, at: at(12, 10, 9))
        try add(s, .transfer, amount: 50_000, at: at(12, 10, 10))
        XCTAssertThrowsError(try s.reviews.confirm(.noActivity, day: today, today: today, calendar: cal, now: now))
        try s.reviews.confirm(.noSpending, day: today, today: today, calendar: cal, now: now)
        XCTAssertEqual(try state(s, today), .reviewed(.noSpending))
        try add(s, .expense, amount: 450, at: at(12, 10, 18))
        XCTAssertEqual(try state(s, today), .needsAnotherReview(.noSpending, .spendingAfterNoSpending))
    }

    func testCompletedReviewAndReopening() throws {
        let s = try makeStore()
        try add(s, at: at(12, 10, 8))
        let first = try s.reviews.confirm(.allRecorded, day: today, today: today, calendar: cal, now: now)
        XCTAssertEqual(try state(s, today), .reviewed(.allRecorded))
        // Reopening and confirming again updates the same review.
        let again = try s.reviews.confirm(.allRecorded, day: today, today: today, calendar: cal, now: now.addingTimeInterval(60))
        XCTAssertEqual(again.id, first.id)
        XCTAssertEqual(again.revision, 2)
        XCTAssertEqual(try reviewRows(s), 1)
    }

    func testPastDayCanBeReviewedAndFutureDayCannot() throws {
        let s = try makeStore()
        try add(s, at: at(12, 3, 13))
        try s.reviews.confirm(.allRecorded, day: key(12, 3), today: today, calendar: cal, now: now)
        XCTAssertEqual(try state(s, key(12, 3)), .reviewed(.allRecorded))
        XCTAssertThrowsError(try s.reviews.confirm(.noActivity, day: key(12, 11), today: today, calendar: cal, now: now)) {
            XCTAssertEqual($0 as? DailyReviewError, .futureDay)
        }
        try s.reviews.markStarted(day: key(12, 11), today: today, calendar: cal, now: now)
        XCTAssertEqual(try reviewRows(s), 1, "a future day can't be started either")
    }

    func testOneReviewPerDay() throws {
        let s = try makeStore()
        try s.reviews.markStarted(day: today, today: today, calendar: cal, now: now)
        try s.reviews.markStarted(day: today, today: today, calendar: cal, now: now)
        XCTAssertEqual(try state(s, today), .inProgress)
        try s.reviews.confirm(.noActivity, day: today, today: today, calendar: cal, now: now)
        try s.reviews.confirm(.noActivity, day: today, today: today, calendar: cal, now: now)
        try s.reviews.markStarted(day: today, today: today, calendar: cal, now: now)
        XCTAssertEqual(try reviewRows(s), 1)
        XCTAssertEqual(try state(s, today), .reviewed(.noActivity), "Review Later never downgrades a review")
    }

    // MARK: Changes after a review

    func testAddingAfterReviewNeedsAnotherReviewAndKeepsTheOldOne() throws {
        let s = try makeStore()
        try s.reviews.confirm(.noActivity, day: today, today: today, calendar: cal, now: now)
        try add(s, at: at(12, 10, 20))
        XCTAssertEqual(try state(s, today), .needsAnotherReview(.noActivity, .activityAfterNoActivity(1)))
        XCTAssertEqual(try s.reviews.review(for: today)?.declaration, .noActivity, "history is kept, not discarded")
        try s.reviews.confirm(.allRecorded, day: today, today: today, calendar: cal, now: now.addingTimeInterval(120))
        XCTAssertEqual(try state(s, today), .reviewed(.allRecorded))
        XCTAssertEqual(try s.reviews.review(for: today)?.revision, 2)
    }

    func testEditsThatMatterReopenAndMetadataEditsDont() throws {
        let s = try makeStore()
        let id = try add(s, at: at(12, 10, 8))
        try s.reviews.confirm(.allRecorded, day: today, today: today, calendar: cal, now: now)
        let t = try XCTUnwrap(s.transactions.fetch(id: id))
        t.notes = "Synthetic note"; t.title = "Renamed"; t.merchant = "Synthetic Market"; t.countedMonth = 202701
        try s.context.save()
        XCTAssertEqual(try state(s, today), .reviewed(.allRecorded), "notes, title, merchant and reporting month don't matter")
        t.amountMinorUnits = 9_999
        try s.context.save()
        XCTAssertEqual(try state(s, today), .needsAnotherReview(.allRecorded, .changed))
    }

    func testMovingATransactionAffectsBothDays() throws {
        let s = try makeStore()
        let id = try add(s, at: at(12, 9, 12))
        try add(s, at: at(12, 10, 12))
        try s.reviews.confirm(.allRecorded, day: key(12, 9), today: today, calendar: cal, now: now)
        try s.reviews.confirm(.allRecorded, day: today, today: today, calendar: cal, now: now)
        try XCTUnwrap(s.transactions.fetch(id: id)).transactionDate = at(12, 10, 15)
        try s.context.save()
        XCTAssertEqual(try state(s, key(12, 9)), .needsAnotherReview(.allRecorded, .removed(1)))
        XCTAssertEqual(try state(s, today), .needsAnotherReview(.allRecorded, .added(1)))
    }

    func testReportingMonthOverrideDoesNotMoveTheDay() throws {
        let s = try makeStore()
        try add(s, .income, amount: 500_000, at: at(12, 10, 9), countedMonth: 202701)
        let summary = try s.reviews.summary(for: today, today: today, calendar: cal)
        XCTAssertEqual(summary.activity.incomeCount, 1, "daily reviews use the real date, not the reporting month")
    }

    func testDeleteAndUndoThroughQuickCapture() throws {
        let s = try makeStore()
        try add(s, at: at(12, 10, 8))
        try s.reviews.confirm(.allRecorded, day: today, today: today, calendar: cal, now: now)
        let model = QuickCaptureModel(route: .newOnDay(.expense, today), currencyCode: "USD", saver: s.transactions, calendar: cal, now: now)
        model.load(try QuickCaptureLoader.load(context: s.context), now: now)
        let groceries = try XCTUnwrap(try s.context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.name == "Groceries" }?.id)
        model.press(.digit(4))
        model.press(.digit(2))
        model.selectCategory(groceries)
        model.save(now: now)
        guard case .saved = model.phase else { return XCTFail("not saved: \(model.errorMessage ?? "")") }
        XCTAssertEqual(try state(s, today), .needsAnotherReview(.allRecorded, .added(1)))
        model.undo(isMatchedToStatement: { _ in false })
        XCTAssertEqual(try state(s, today), .reviewed(.allRecorded), "after Undo the day matches its review again")
    }

    func testRefundsMultipleCurrenciesAndTransfersOnTheDay() throws {
        let s = try makeStore()
        try add(s, amount: 2_000, at: at(12, 10, 8))
        try add(s, amount: 500, at: at(12, 10, 9), refund: true)
        try add(s, amount: 1_000, currency: "JPY", at: at(12, 10, 10))
        try add(s, .transfer, amount: 7_000, at: at(12, 10, 11))
        let a = try s.reviews.summary(for: today, today: today, calendar: cal).activity
        XCTAssertEqual(a.totals.map(\.currencyCode), ["JPY", "USD"])
        XCTAssertEqual(a.totals[1].netSpentMinorUnits, 1_500)
        XCTAssertEqual(a.totals[1].transferMinorUnits, 7_000)
        XCTAssertEqual(a.totals[0].spentMinorUnits, 1_000)
    }

    // MARK: Time zones

    func testTravellingDoesNotReopenAReviewedDay() throws {
        let s = try makeStore()
        try add(s, at: at(12, 9, 22))   // 10 PM in Chicago is the next day in Tokyo
        try s.reviews.confirm(.allRecorded, day: key(12, 9), today: today, calendar: cal, now: now)
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(try state(s, key(12, 9), calendar: tokyo), .reviewed(.allRecorded), "the day keeps the zone it was reviewed in")
        XCTAssertEqual(try s.reviews.summary(for: key(12, 10), today: today, calendar: tokyo).activity.recordCount, 1,
                       "an unreviewed day uses the current zone")
    }

    func testMidnightRecordsLandOnTheRightDay() throws {
        let s = try makeStore()
        try add(s, at: at(12, 9, 23, 59))
        try add(s, at: at(12, 10, 0, 0))
        let all = try s.reviews.summaries(from: key(12, 9), through: today, today: today, calendar: cal)
        XCTAssertEqual(all[key(12, 9)]?.activity.recordCount, 1)
        XCTAssertEqual(all[today]?.activity.recordCount, 1)
    }

    func testDaylightSavingDayGathersAll25Hours() throws {
        let s = try makeStore()
        try add(s, at: at(11, 1, 0, 30))
        try add(s, at: at(11, 1, 23, 30))
        XCTAssertEqual(try s.reviews.summary(for: key(11, 1), today: today, calendar: cal).activity.recordCount, 2)
    }

    // MARK: Backup, restore, delete

    func testBackupRestoreKeepsReviewsAndNeverTouchesTransactions() throws {
        let s = try makeStore()
        let storage = ReceiptStorageService(rootURL: FileManager.default.temporaryDirectory.appending(path: "TallyDaily-\(UUID().uuidString)"))
        let backup = BackupService(context: s.context, storage: storage)
        try add(s, at: at(12, 9, 12))
        try s.reviews.confirm(.allRecorded, day: key(12, 9), today: today, calendar: cal, now: now)
        try s.reviews.confirm(.noActivity, day: today, today: today, calendar: cal, now: now)
        let payload = try BackupService.decode(try BackupService.encode(try backup.makePayload(now: now)))
        XCTAssertEqual(payload.dailyReviews?.reviews.count, 2)

        try backup.deleteAllData()
        XCTAssertEqual(try reviewRows(s), 0, "Delete All Data removes review history")

        // Restore reviews only: the restored day no longer matches (its record is gone) and says so.
        var reviewsOnly = BackupPayload(exportedAt: payload.exportedAt)
        reviewsOnly.dailyReviews = payload.dailyReviews
        let summary = try backup.restore(reviewsOnly)
        XCTAssertEqual(summary.dailyReviewsAdded, 2)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "a restored review creates no transaction")
        XCTAssertEqual(try state(s, key(12, 9)), .needsAnotherReview(.allRecorded, .removed(1)))

        // The full backup brings the record back, and the day matches again.
        let full = try backup.restore(payload)
        XCTAssertEqual(full.dailyReviewsAdded, 0, "a day already reviewed here keeps its review")
        XCTAssertEqual(try state(s, key(12, 9)), .reviewed(.allRecorded))
        XCTAssertEqual(try reviewRows(s), 2)
    }

    func testRestoreKeepsTheLocalReviewForTheSameDay() throws {
        let s = try makeStore()
        let storage = ReceiptStorageService(rootURL: FileManager.default.temporaryDirectory.appending(path: "TallyDaily-\(UUID().uuidString)"))
        let local = try s.reviews.confirm(.noActivity, day: today, today: today, calendar: cal, now: now)
        var incoming = local
        incoming.id = UUID(); incoming.revision = 9; incoming.timeZoneIdentifier = "Not/AZone"
        var other = incoming
        other.id = UUID(); other.dayKey = key(12, 8)
        var p = BackupPayload(exportedAt: now)
        p.dailyReviews = BackupDailyReviewData(reviews: [incoming, other])
        _ = try BackupService(context: s.context, storage: storage).restore(p)
        XCTAssertEqual(try s.reviews.review(for: today)?.id, local.id)
        XCTAssertEqual(try s.reviews.review(for: today)?.revision, 1)
        XCTAssertEqual(try s.reviews.review(for: key(12, 8))?.timeZoneIdentifier, TimeZone.current.identifier, "an unknown zone becomes the current one")
    }

    func testInvalidReviewSectionRefusesTheWholeBackup() throws {
        let s = try makeStore()
        let storage = ReceiptStorageService(rootURL: FileManager.default.temporaryDirectory.appending(path: "TallyDaily-\(UUID().uuidString)"))
        var bad = try DailyReviewRules.confirming(nil, declaration: .noActivity, activity: DailyActivity(day: today, records: []),
                                                  timeZone: cal.timeZone, today: today, now: now)
        bad.dayKey = key(12, 31)   // after the export date
        var p = BackupPayload(exportedAt: now)
        p.transactions = [TransactionRecord(transactionDate: now, amountMinorUnits: 1, title: "Synthetic", transactionType: .expense)]
        p.dailyReviews = BackupDailyReviewData(reviews: [bad])
        XCTAssertThrowsError(try BackupService(context: s.context, storage: storage).restore(p))
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "nothing is imported")
    }

    // MARK: Migration

    func testVersion7StoreMigratesTo8AndKeepsEverything() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TallyDailyMigration-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        let url = folder.appending(path: "TallySeam.store")
        let id = UUID()
        do {
            let schema = Schema(versionedSchema: TallySeamSchemaV7.self)
            let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let context = ModelContext(old)
            context.insert(MoneyTransaction(record: TransactionRecord(id: id, transactionDate: at(12, 1), amountMinorUnits: 4_321, currencyCode: "EUR",
                                                                      title: "Synthetic", transactionType: .expense)))
            context.insert(AppSettings())
            try context.save()
        }
        let migrated = try PersistenceService(storeURL: url)
        XCTAssertEqual(try TransactionRepository(context: migrated.context).fetch(id: id)?.amountMinorUnits, 4_321)
        XCTAssertEqual(try migrated.context.fetchCount(FetchDescriptor<DailyFinancialReview>()), 0, "the new table starts empty")
        let reviews = DailyReviewRepository(context: migrated.context)
        try reviews.confirm(.allRecorded, day: key(12, 1), today: today, calendar: cal, now: now)
        XCTAssertEqual(try reviews.review(for: key(12, 1))?.reviewedRecordCount, 1)
    }

    // MARK: Quick Capture

    func testQuickCaptureOpensOnTheReviewedDay() throws {
        let s = try makeStore()
        let past = QuickCaptureModel(route: .newOnDay(.expense, key(12, 7)), currencyCode: "USD", saver: s.transactions, calendar: cal, now: now)
        XCTAssertEqual(DayKey(past.draft.date, calendar: cal), key(12, 7))
        XCTAssertEqual(cal.component(.hour, from: past.draft.date), 12, "noon, safely inside the day")
        let todayModel = QuickCaptureModel(route: .newOnDay(.income, today), currencyCode: "USD", saver: s.transactions, calendar: cal, now: now)
        XCTAssertEqual(todayModel.draft.date, now)
        XCTAssertEqual(todayModel.draft.type, .income)

        past.load(QuickCaptureLoader.Snapshot(records: [], categories: [], methods: [], isComplete: true), now: now)
        let earlier = TransactionRecord(transactionDate: at(11, 1), amountMinorUnits: 800, currencyCode: "USD", title: "Synthetic", transactionType: .expense)
        past.applyRepeat(earlier, now: now)
        XCTAssertEqual(DayKey(past.draft.date, calendar: cal), key(12, 7), "repeating keeps the chosen day")
        past.save(now: now)
        guard case .saved = past.phase else { return XCTFail("not saved: \(past.errorMessage ?? "")") }
        XCTAssertEqual(try s.reviews.summary(for: key(12, 7), today: today, calendar: cal).activity.recordCount, 1)
        XCTAssertEqual(try s.reviews.summary(for: today, today: today, calendar: cal).activity.recordCount, 0)
        XCTAssertEqual(QuickCaptureRoute.newOnDay(.expense, key(12, 7)).id, "day-2026-12-07-expense")
    }

    func testFailedQuickCaptureSaveLeavesTheDayAlone() throws {
        let s = try makeStore()
        try s.reviews.confirm(.noActivity, day: today, today: today, calendar: cal, now: now)
        let model = QuickCaptureModel(route: .newOnDay(.expense, today), currencyCode: "USD", saver: DailyFailingSaver(), calendar: cal, now: now)
        model.load(QuickCaptureLoader.Snapshot(records: [], categories: [], methods: [], isComplete: true), now: now)
        model.press(.digit(5))
        model.setMerchant("Synthetic Shop")
        model.save(now: now)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(try state(s, today), .reviewed(.noActivity))
    }

    func testCompletingAReviewNeverCreatesATransaction() throws {
        let s = try makeStore()
        try s.reviews.confirm(.noActivity, day: today, today: today, calendar: cal, now: now)
        try s.reviews.confirm(.noActivity, day: key(12, 9), today: today, calendar: cal, now: now)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0)
    }

    // MARK: App container, lock and onboarding

    func testDailyReviewOpensOnlyOutsideTheGettingStartedGuide() {
        let app = AppContainer.preview()
        app.onboarding = .firstLaunch
        app.presentDailyReview()
        XCTAssertNil(app.dailyReview)
        app.onboarding = nil
        app.presentDailyReview(key(12, 3))
        XCTAssertEqual(app.dailyReview?.day, key(12, 3))
        // Presented by RootTabView, which LockGate shows only after unlocking; opening a review changes nothing about the lock.
        XCTAssertFalse(app.lock.isLocked)
    }

    // MARK: Reminders

    private func reminderService(_ s: Store, _ fake: DailyFakeScheduler, enabled: Bool = true) -> (DailyReminderService, UserDefaults) {
        let defaults = UserDefaults(suiteName: "TallyDailyReminders-\(UUID().uuidString)")!
        DailyReminderSettings(isEnabled: enabled).save(defaults)
        return (DailyReminderService(reviews: s.reviews, scheduler: fake, defaults: defaults, calendar: { self.cal }), defaults)
    }

    func testRemindersNeverAskForPermissionAndScheduleNothingWithoutIt() async throws {
        let s = try makeStore()
        let fake = DailyFakeScheduler(status: .notDetermined)
        let (service, _) = reminderService(s, fake)
        await service.refresh(now: at(12, 10, 9)).value
        let asked = await fake.requested
        let added = await fake.addedIds()
        XCTAssertFalse(asked)
        XCTAssertTrue(added.isEmpty)
    }

    func testRemindersSkipReviewedDaysAndNeverDuplicate() async throws {
        let s = try makeStore()
        try s.reviews.confirm(.noActivity, day: today, today: today, calendar: cal, now: at(12, 10, 9))
        let fake = DailyFakeScheduler(status: .allowed, pending: ["bill-reminder.day.202612150900"])
        let (service, _) = reminderService(s, fake)
        await service.refresh(now: at(12, 10, 9)).value
        await service.refresh(now: at(12, 10, 9)).value
        let pending = await fake.pendingIds()
        let daily = pending.filter { $0.hasPrefix(DailyReminderPlanner.idPrefix) }
        XCTAssertEqual(daily.count, 6, "today is reviewed, so only the next six days")
        XCTAssertFalse(daily.contains("daily-tally.2026-12-10"))
        XCTAssertTrue(pending.contains("bill-reminder.day.202612150900"), "bill reminders are left alone")
    }

    func testTurningRemindersOffCancelsThemAndClearsDelivered() async throws {
        let s = try makeStore()
        let fake = DailyFakeScheduler(status: .allowed, delivered: ["daily-tally.2026-12-09", "bill-reminder.x"])
        let (service, defaults) = reminderService(s, fake)
        await service.refresh(now: at(12, 10, 9)).value
        var settings = DailyReminderSettings.load(defaults)
        settings.isEnabled = false
        settings.save(defaults)
        await service.refresh(now: at(12, 10, 9)).value
        let pending = await fake.pendingIds()
        let shown = await fake.deliveredIds()
        XCTAssertTrue(pending.filter { $0.hasPrefix(DailyReminderPlanner.idPrefix) }.isEmpty)
        XCTAssertEqual(shown, ["bill-reminder.x"])
    }

    func testReviewingADayRemovesItsDeliveredReminder() async throws {
        let s = try makeStore()
        let fake = DailyFakeScheduler(status: .allowed, delivered: ["daily-tally.2026-12-10"])
        let (service, _) = reminderService(s, fake)
        try s.reviews.confirm(.noActivity, day: today, today: today, calendar: cal, now: at(12, 10, 21))
        await service.refresh(now: at(12, 10, 21)).value
        let shown = await fake.deliveredIds()
        XCTAssertTrue(shown.isEmpty)
    }

    // MARK: Large histories

    func testWeekAndMonthSummariesWithLargeHistories() throws {
        for size in [1_000, 10_000, 50_000] {
            let s = try makeStore()
            var generator = SystemRandomNumberGenerator()
            for i in 0..<size {
                let daysBack = Int.random(in: 0..<730, using: &generator)
                let date = cal.date(byAdding: .minute, value: -(daysBack * 1_440 + i % 1_440), to: now)!
                s.context.insert(MoneyTransaction(record: TransactionRecord(transactionDate: date, amountMinorUnits: Int64(100 + i % 9_000),
                                                                            title: "Synthetic \(i % 50)", transactionType: i % 9 == 0 ? .income : .expense)))
            }
            try s.context.save()
            let start = Date()
            let week = try s.reviews.summaries(from: today.adding(days: -7), through: today, today: today, calendar: cal)
            let weekSeconds = Date().timeIntervalSince(start)
            let monthStart = Date()
            let month = try s.reviews.summaries(from: key(11, 1), through: key(11, 30), today: today, calendar: cal)
            let monthSeconds = Date().timeIntervalSince(monthStart)
            XCTAssertEqual(week.count, 8)
            XCTAssertEqual(month.count, 30)
            print("TallyDailyPerf size=\(size) week=\(String(format: "%.4f", weekSeconds))s month=\(String(format: "%.4f", monthSeconds))s")
        }
    }

    func testSummariesAreCappedToAFewWeeks() throws {
        let s = try makeStore()
        let all = try s.reviews.summaries(from: key(1, 1), through: key(12, 31), today: today, calendar: cal)
        XCTAssertEqual(all.count, DailyReviewRepository.maximumDays)
    }
}

/// A saver that always fails, for the "failed save" path.
@MainActor
private final class DailyFailingSaver: TransactionSaving {
    struct Failure: LocalizedError { var errorDescription: String? { "Synthetic failure." } }
    func save(_ draft: TransactionDraft, categoryKinds: [UUID: CategoryKind], now: Date) throws -> TransactionRecord { throw Failure() }
    func delete(id: UUID) throws { throw Failure() }
}

/// Stands in for the notification center.
private actor DailyFakeScheduler: NotificationScheduling {
    var status: ReminderAuthorization
    var pending: Set<String>
    var delivered: Set<String>
    var requested = false

    init(status: ReminderAuthorization, pending: Set<String> = [], delivered: Set<String> = []) {
        self.status = status
        self.pending = pending
        self.delivered = delivered
    }

    func authorization() -> ReminderAuthorization { status }
    func requestAuthorization() -> Bool { requested = true; status = .allowed; return true }
    func pendingIdentifiers() -> [String] { Array(pending) }
    func removePending(_ identifiers: [String]) { pending.subtract(identifiers) }
    func deliveredIdentifiers() -> [String] { Array(delivered) }
    func removeDelivered(_ identifiers: [String]) { delivered.subtract(identifiers) }
    func add(_ reminder: PlannedReminder, calendar: Calendar) { pending.insert(reminder.id) }
    func pendingIds() -> Set<String> { pending }
    func addedIds() -> Set<String> { pending.filter { $0.hasPrefix(DailyReminderPlanner.idPrefix) } }
    func deliveredIds() -> Set<String> { delivered }
}
