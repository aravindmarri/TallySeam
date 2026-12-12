import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Schema 10.0.0 (approved 2026-12-11): achievement history kept in SwiftData
/// (`TallyAchievementRecord` through `SwiftDataAchievementRecordStore`), the V9 → V10 migration, the
/// optional `achievements` backup section, restore and Delete All Data. Synthetic data only.
@MainActor
final class TallyAchievementHistoryTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var roots: [URL] = []
    private var suites: [String] = []

    override func tearDown() async throws {
        for r in roots { try? FileManager.default.removeItem(at: r) }
        for s in suites { UserDefaults(suiteName: s)?.removePersistentDomain(forName: s) }
        roots = []
        suites = []
    }

    private func at(_ m: Int, _ d: Int, _ h: Int = 12, year: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: year, month: m, day: d, hour: h))!
    }
    private func key(_ m: Int, _ d: Int, year: Int = 2026) -> DayKey { DayKey(year: year, month: m, day: d)! }
    /// Thursday 10 December 2026.
    private var today: DayKey { key(12, 10) }
    /// 9 PM on 10 December, Chicago.
    private var now: Date { at(12, 10, 21) }

    // MARK: Helpers

    private struct History {
        var persistence: PersistenceService
        var store: SwiftDataAchievementRecordStore
        var center: TallyAchievementCenter
        var preferences: TallyAchievementPreferences
        var backup: BackupService
        @MainActor var context: ModelContext { persistence.context }
    }

    /// Keep the returned value for the whole test: a context traps once its container is released.
    private func setup(persistence: PersistenceService? = nil, preferencesNamed name: String? = nil,
                       existingUser: Bool = true) throws -> History {
        let p = try persistence ?? PersistenceService(inMemory: true)
        if persistence == nil { try p.seedDefaultsIfNeeded() }
        let prefs = try preferences(named: name, existingUser: existingUser)
        let root = FileManager.default.temporaryDirectory.appending(path: "AchievementHistory-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(root)
        let store = SwiftDataAchievementRecordStore(context: p.context)
        return History(persistence: p, store: store, center: TallyAchievementCenter(store: store, preferences: prefs), preferences: prefs,
                       backup: BackupService(context: p.context, storage: ReceiptStorageService(rootURL: root)))
    }

    private func preferences(named name: String?, existingUser: Bool) throws -> TallyAchievementPreferences {
        let suite = name ?? "TallyAchievementHistory-\(UUID().uuidString)"
        if !suites.contains(suite) { suites.append(suite) }
        let prefs = TallyAchievementPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        if existingUser { prefs.setBaselineRuleVersion(TallyAchievementService.ruleVersion) }
        return prefs
    }

    private func newStoreURL() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AchievementHistoryStore-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        roots.append(folder)
        return folder.appending(path: "TallySeam.store")
    }

    /// The user's own "no financial activity" confirmation, made in the evening of the day.
    private func review(_ h: History, _ day: DayKey) throws {
        _ = try DailyReviewRepository(context: h.context).confirm(.noActivity, day: day, today: today, calendar: cal,
                                                                  now: day.noon(in: cal).addingTimeInterval(8 * 3_600))
    }

    private func load(_ h: History) throws -> TallyAchievementLoad {
        try TallyAchievementLoader.load(context: h.context, dailyReviews: DailyReviewRepository(context: h.context),
                                        statementRepository: StatementRepository(context: h.context), store: h.store,
                                        now: now, calendar: cal, firstWeekday: 1, weeklyGoal: 5)
    }

    @discardableResult
    private func evaluate(_ h: History) throws -> TallyAchievementSnapshot {
        h.center.apply(try load(h), now: now)
        return try XCTUnwrap(h.center.snapshot)
    }

    private func earned(_ id: TallyAchievementID, at date: Date? = nil, celebrated: Date? = nil) -> TallyAchievementFact {
        TallyAchievementFact(key: TallyAchievementKeys.earned(id), kind: .earned, achievementId: id.rawValue, occurredAt: date ?? now,
                             celebratedAt: celebrated)
    }

    private func week(_ start: DayKey, goal: Int = 5) -> TallyAchievementFact {
        TallyAchievementFact(key: TallyAchievementKeys.week(start), kind: .qualifyingWeek, occurredAt: start.adding(days: 4).noon(in: cal),
                             evidenceDay: start, evidenceCount: goal)
    }

    private func comeback(_ session: UUID, at date: Date) -> TallyAchievementFact {
        TallyAchievementFact(key: TallyAchievementKeys.comeback(session), kind: .comeback, occurredAt: date, evidenceId: session, evidenceCount: 4)
    }

    private func backupFact(_ day: DayKey) -> TallyAchievementFact {
        TallyAchievementService.backupFact(day: day, now: day.noon(in: cal))
    }

    private func count(_ h: History) throws -> Int {
        try h.context.fetchCount(FetchDescriptor<TallyAchievementRecord>())
    }

    // MARK: The store

    func testTheStoreWritesEachKeyOnceAndSavesIt() throws {
        let h = try setup()
        XCTAssertTrue(h.store.isDurable)
        let facts = [earned(.firstStitch), week(key(12, 6)), backupFact(today)]
        XCTAssertEqual(try h.store.insert(facts), 3)
        XCTAssertFalse(h.context.hasChanges, "every insert is saved")
        XCTAssertEqual(try h.store.insert(facts), 0, "the same keys change nothing")
        XCTAssertEqual(try h.store.insert([earned(.firstStitch, at: at(12, 1))]), 0)
        let stored = try h.store.allFacts()
        XCTAssertEqual(stored.sorted { $0.key < $1.key }, facts.sorted { $0.key < $1.key }, "every field comes back as written")
        XCTAssertEqual(stored.first { $0.achievement == .firstStitch }?.occurredAt, now, "the first write wins")
        XCTAssertEqual(try count(h), 3)
    }

    func testTheStoreKeepsRoomForEveryEarnedAchievementAtTheCap() throws {
        let h = try setup()
        let first = key(1, 1, year: 2000)
        let events = (0..<TallyAchievementService.maximumEventFacts).map { backupFact(first.adding(days: $0)) }
        XCTAssertEqual(try h.store.insert(events), events.count)
        XCTAssertEqual(try h.store.insert([comeback(UUID(), at: now)]), 0, "event facts stop at the cap")
        XCTAssertEqual(try h.store.insert(TallyAchievementID.allCases.map { earned($0) }), TallyAchievementID.allCases.count,
                       "an earned achievement is always kept")
        XCTAssertEqual(try count(h), TallyAchievementService.maximumFacts, "never more than the cap in all")
    }

    func testARepeatedIdGetsItsOwnRowInsteadOfReplacingOne() throws {
        let h = try setup()
        let a = earned(.firstStitch)
        var b = week(key(12, 6))
        b.id = a.id
        var c = backupFact(today)
        c.id = a.id
        XCTAssertEqual(try h.store.insert([a]), 1)
        XCTAssertEqual(try h.store.insert([b, c]), 2)
        let stored = try h.store.allFacts()
        XCTAssertEqual(Set(stored.map(\.key)), [a.key, b.key, c.key])
        XCTAssertEqual(Set(stored.map(\.id)).count, 3)
        XCTAssertEqual(stored.first { $0.key == a.key }?.id, a.id)
    }

    func testRowsThisBuildCannotReadAreLeftOutNotGuessed() throws {
        let h = try setup()
        let futureKind = TallyAchievementRecord(fact: week(key(12, 6)))
        futureKind.kindRaw = "somethingNewer"
        let badDay = TallyAchievementRecord(fact: backupFact(today))
        badDay.evidenceDay = "2026-13-40"
        let unknownOrigin = TallyAchievementRecord(fact: earned(.momentum))
        unknownOrigin.originRaw = "somethingNewer"
        for row in [futureKind, badDay, unknownOrigin] { h.context.insert(row) }
        try h.context.save()
        let stored = try h.store.allFacts()
        XCTAssertEqual(stored.map(\.key), ["earned.momentum"])
        XCTAssertEqual(stored.first?.origin, .restored, "an unknown origin is never celebrated as news")
    }

    func testCelebratedMarksAndRemovingEverythingAreSaved() throws {
        let h = try setup()
        try h.store.insert([earned(.firstStitch), earned(.momentum), week(key(12, 6))])
        try h.store.markCelebrated([.momentum], at: now)
        try h.store.markCelebrated([.momentum], at: at(12, 11))
        XCTAssertFalse(h.context.hasChanges)
        let stored = try h.store.allFacts()
        XCTAssertEqual(stored.first { $0.achievement == .momentum }?.celebratedAt, now, "the first time it was shown is kept")
        XCTAssertNil(stored.first { $0.achievement == .firstStitch }?.celebratedAt)
        try h.store.removeAll()
        XCTAssertEqual(try count(h), 0)
    }

    func testTheRecordHoldsNoFinancialDetails() throws {
        let schema = Schema(versionedSchema: TallySeamCurrentSchema.self)
        let entity = try XCTUnwrap(schema.entities.first { $0.name == "TallyAchievementRecord" })
        let names = Set(entity.attributes.map(\.name))
        XCTAssertEqual(names, ["id", "key", "kindRaw", "achievementId", "occurredAt", "ruleVersion", "celebratedAt", "originRaw",
                               "evidenceDay", "evidenceId", "evidenceCount"])
        for word in ["amount", "balance", "merchant", "title", "note", "name", "account", "file", "image", "currency", "income"] {
            XCTAssertFalse(names.contains { $0.localizedCaseInsensitiveContains(word) }, word)
        }
        XCTAssertTrue(entity.relationships.isEmpty)
    }

    // MARK: Durability

    func testAchievementsAndAnUnshownUnlockSurviveARestart() throws {
        let url = try newStoreURL()
        let prefs = "TallyAchievementHistoryRestart-\(UUID().uuidString)"
        do {
            let first = try setup(persistence: try PersistenceService(storeURL: url), preferencesNamed: prefs)
            for d in 1...3 { try review(first, key(12, d)) }
            try evaluate(first)
            XCTAssertEqual(first.center.pending, [.firstStitch, .gettingStarted])
            first.center.presentIfReady(isIdle: true)
            first.center.finishCelebration(now: now)
            first.center.didExportEncryptedBackup(now: now, calendar: cal)
            try evaluate(first)
            XCTAssertEqual(first.center.pending, [.dataGuardian], "closed before it was shown")
        }
        do {
            let second = try setup(persistence: try PersistenceService(storeURL: url), preferencesNamed: prefs)
            let snap = try evaluate(second)
            XCTAssertEqual(Set(snap.achievements.filter(\.isEarned).map(\.definition.id)), [.firstStitch, .gettingStarted, .dataGuardian])
            XCTAssertEqual(second.center.pending, [.dataGuardian], "an unlock not yet shown waits for the next launch")
            second.center.presentIfReady(isIdle: true)
            second.center.finishCelebration(now: now)
        }
        let third = try setup(persistence: try PersistenceService(storeURL: url), preferencesNamed: prefs)
        let snap = try evaluate(third)
        XCTAssertTrue(third.center.pending.isEmpty, "each unlock is shown once")
        XCTAssertEqual(snap.progress(.dataGuardian)?.isEarned, true)
        XCTAssertEqual(snap.progress(.dataGuardian)?.origin, .live)
    }

    func testAnEarnedAchievementStaysEarnedWhenItsRecordIsDeleted() throws {
        let h = try setup()
        let checkIn = MonthlySnapshot(month: 202612, currencyCode: "USD", cashMinorUnits: 1_000, bankMinorUnits: 25_000, investmentsMinorUnits: 0,
                                      creditCardDebtMinorUnits: 4_000, recordedAt: at(12, 9))
        h.context.insert(checkIn)
        try h.context.save()
        XCTAssertEqual(try evaluate(h).progress(.financialClarity)?.isEarned, true)
        h.context.delete(checkIn)
        try h.context.save()
        let after = try XCTUnwrap(try evaluate(h).progress(.financialClarity))
        XCTAssertTrue(after.isEarned, "deleting the check-in never takes the achievement away")
        XCTAssertEqual(after.earnedAt, at(12, 9))
        XCTAssertEqual(after.evidence.first?.value, "0", "the months shown follow the records")
    }

    func testTheFirstLaunchSavesEarlierHistorySilentlyAndOnlyOnce() throws {
        let h = try setup(existingUser: false)
        for d in 1...7 { try review(h, key(12, d)) }
        XCTAssertEqual(try evaluate(h).earnedCount, 3)
        XCTAssertTrue(h.center.pending.isEmpty, "no burst of celebrations after updating")
        let rows = try h.store.allFacts().filter { $0.kind == .earned }
        XCTAssertEqual(rows.count, 3)
        XCTAssertTrue(rows.allSatisfy { $0.origin == .existingHistory && $0.celebratedAt != nil })
        let relaunched = TallyAchievementCenter(store: SwiftDataAchievementRecordStore(context: h.context), preferences: h.preferences)
        relaunched.apply(try load(h), now: now)
        XCTAssertTrue(relaunched.pending.isEmpty)
        XCTAssertEqual(try h.store.allFacts().filter { $0.kind == .earned }.count, 3, "nothing is written twice")
    }

    func testTurningCelebrationsOffMarksWaitingUnlocksAsShownForGood() throws {
        let h = try setup()
        for d in 1...3 { try review(h, key(12, d)) }
        try evaluate(h)
        XCTAssertEqual(h.center.pending, [.firstStitch, .gettingStarted])
        h.center.setCelebrationsEnabled(false, now: now)
        h.center.setCelebrationsEnabled(true, now: now)
        let relaunched = TallyAchievementCenter(store: SwiftDataAchievementRecordStore(context: h.context), preferences: h.preferences)
        relaunched.apply(try load(h), now: now)
        XCTAssertTrue(relaunched.pending.isEmpty)
        XCTAssertTrue(try h.store.allFacts().filter { $0.kind == .earned }.allSatisfy { $0.celebratedAt != nil })
    }

    // MARK: Migration

    func testVersion9StoreMigratesWithEveryRecordKept() throws {
        let url = try newStoreURL()
        do {
            let schema = Schema(versionedSchema: TallySeamSchemaV9.self)
            let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let context = ModelContext(old)
            context.insert(MoneyTransaction(record: TransactionRecord(transactionDate: at(11, 30), amountMinorUnits: 4_321, currencyCode: "USD",
                                                                      title: "Synthetic", transactionType: .expense)))
            context.insert(DailyFinancialReview(record: DailyReviewRecord(
                id: UUID(), dayKey: key(12, 1), status: .reviewed, declaration: .noActivity, timeZoneIdentifier: "America/Chicago",
                firstReviewedAt: at(12, 1, 20), reviewedAt: at(12, 1, 20), updatedAt: at(12, 1, 20), revision: 1,
                activityFingerprint: DailyActivityFingerprint.make([]), reviewedRecordCount: 0)))
            context.insert(InboxDraft(record: InboxDraftRecord(
                id: UUID(), createdAt: at(12, 2), updatedAt: at(12, 2), type: .expense, amountMinorUnits: 550, currencyCode: "USD",
                title: "Synthetic draft", merchant: "", notes: "", date: nil, categoryId: nil, paymentMethodId: nil, isRefund: false,
                source: .quickCapture)))
            context.insert(AppSettings())
            try context.save()
        }
        let h = try setup(persistence: try PersistenceService(storeURL: url), existingUser: false)
        XCTAssertEqual(try h.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 1)
        XCTAssertEqual(try h.context.fetchCount(FetchDescriptor<DailyFinancialReview>()), 1)
        XCTAssertEqual(try h.context.fetchCount(FetchDescriptor<InboxDraft>()), 1)
        XCTAssertEqual(try count(h), 0, "the update adds an empty table and invents no history")
        let snap = try evaluate(h)
        XCTAssertEqual(snap.progress(.firstStitch)?.isEarned, true, "a review from before the update counts")
        XCTAssertEqual(snap.progress(.firstStitch)?.origin, .existingHistory)
        XCTAssertEqual(snap.progress(.weeklyRhythm)?.isEarned, false, "earlier weeks aren't counted: their goal isn't known")
        XCTAssertTrue(h.center.pending.isEmpty, "the update starts calm")
        XCTAssertEqual(try count(h), 1)
    }

    // MARK: Backup and restore

    func testRestoreAddsMissingFactsAsRestoredAndAlreadyCelebrated() throws {
        let source = try setup()
        let session = UUID()
        try source.store.insert([earned(.firstStitch, at: at(11, 20)), earned(.theComeback, at: at(12, 6)), week(key(11, 22)),
                                 comeback(session, at: at(12, 6)), backupFact(key(12, 9))])
        let payload = try source.backup.makePayload(now: now)
        XCTAssertEqual(payload.achievements?.facts.count, 5)
        let data = try BackupService.encode(payload)

        let target = try setup()
        let local = earned(.firstStitch, at: at(12, 1), celebrated: at(12, 1))
        try target.store.insert([local])
        target.center.prepareForRestore()
        let summary = try target.backup.restore(try BackupService.decode(data))
        XCTAssertEqual(summary.achievementFactsAdded, 4, "a key already on this iPhone keeps the local copy")
        let stored = try target.store.allFacts()
        XCTAssertEqual(stored.first { $0.key == local.key }, local)
        let added = stored.filter { $0.key != local.key }
        XCTAssertEqual(added.count, 4)
        XCTAssertTrue(added.allSatisfy { $0.origin == .restored })
        XCTAssertNotNil(stored.first { $0.achievement == .theComeback }?.celebratedAt, "a restored unlock never replays")
        XCTAssertEqual(stored.first { $0.kind == .comeback }?.evidenceId, session)
        XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "facts never create records")
        XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<DailyFinancialReview>()), 0)

        let snap = try evaluate(target)
        XCTAssertTrue(target.center.pending.isEmpty, "achievements earned from restored facts are quiet too")
        XCTAssertEqual(snap.progress(.theComeback)?.isEarned, true)
        XCTAssertEqual(snap.progress(.weeklyRhythm)?.isEarned, true)
        XCTAssertEqual(snap.progress(.dataGuardian)?.isEarned, true)
        XCTAssertEqual(snap.progress(.dataGuardian)?.origin, .restored)
    }

    func testRestoreSkipsAchievementsThisBuildDoesNotKnow() throws {
        let target = try setup()
        var payload = BackupPayload(exportedAt: now)
        payload.achievements = BackupAchievementData(facts: [
            TallyAchievementFact(key: "earned.future-medal", kind: .earned, achievementId: "future-medal", occurredAt: at(12, 9)),
            earned(.momentum, at: at(12, 9)),
        ])
        let summary = try target.backup.restore(payload)
        XCTAssertEqual(summary.achievementFactsAdded, 1)
        XCTAssertEqual(try target.store.allFacts().map(\.key), ["earned.momentum"])
    }

    func testABackupWithImpossibleAchievementFactsIsRefusedWhole() throws {
        let base = earned(.momentum, at: at(12, 9))
        var repeatedKey = base
        repeatedKey.id = UUID()
        var repeatedId = week(key(12, 6))
        repeatedId.id = base.id
        var future = base
        future.occurredAt = now.addingTimeInterval(3 * 86_400)
        var ancient = base
        ancient.occurredAt = Date(timeIntervalSince1970: 0)
        var newerRule = base
        newerRule.ruleVersion = TallyAchievementService.ruleVersion + 1
        var spaced = backupFact(key(12, 9))
        spaced.key = "backup. 2026-12-09"
        var mismatched = week(key(12, 6))
        mismatched.evidenceDay = key(11, 29)
        let many = (0...TallyAchievementService.maximumFacts).map { _ in comeback(UUID(), at: at(12, 9)) }
        XCTAssertNoThrow(try BackupAchievementData(facts: Array(many.prefix(TallyAchievementService.maximumFacts))).validate(exportedAt: now))

        let cases: [(String, [TallyAchievementFact])] = [
            ("repeated key", [base, repeatedKey]), ("repeated id", [base, repeatedId]), ("after the export", [future]),
            ("before 2000", [ancient]), ("newer rule", [newerRule]), ("malformed key", [spaced]), ("evidence for another key", [mismatched]),
            ("too many", many),
        ]
        let target = try setup()
        for (name, facts) in cases {
            var payload = BackupPayload(exportedAt: now)
            payload.transactions = [TransactionRecord(transactionDate: at(12, 9), amountMinorUnits: 1_250, currencyCode: "USD", title: "Synthetic",
                                                      transactionType: .expense)]
            payload.achievements = BackupAchievementData(facts: facts)
            XCTAssertThrowsError(try target.backup.restore(payload), name) { XCTAssertEqual($0 as? BackupError, .invalidContents, name) }
        }
        XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "nothing is imported")
        XCTAssertEqual(try count(target), 0)
    }

    func testAnUnknownKindOfFactCannotBeRestored() throws {
        var payload = BackupPayload(exportedAt: now)
        payload.achievements = BackupAchievementData(facts: [backupFact(key(12, 9))])
        let json = String(decoding: try BackupService.encode(payload), as: UTF8.self)
        XCTAssertTrue(json.contains("\"encryptedBackup\""))
        let altered = json.replacingOccurrences(of: "\"encryptedBackup\"", with: "\"somethingNewer\"")
        XCTAssertThrowsError(try BackupService.decode(Data(altered.utf8)))
    }

    func testABackupWithoutAchievementsStillRestoresAndKeepsLocalHistory() throws {
        let target = try setup()
        try target.store.insert([earned(.firstStitch)])
        let payload = BackupPayload(exportedAt: now)
        XCTAssertNil(payload.achievements)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try BackupService.encode(payload)) as? [String: Any])
        XCTAssertNil(object["achievements"], "an empty history adds no section")
        let summary = try target.backup.restore(try BackupService.decode(try BackupService.encode(payload)))
        XCTAssertEqual(summary.achievementFactsAdded, 0)
        XCTAssertEqual(try target.store.allFacts().map(\.key), ["earned.first-stitch"])
    }

    func testDeleteAllDataRemovesAchievementHistory() throws {
        let h = try setup()
        try h.store.insert([earned(.firstStitch), week(key(12, 6)), backupFact(today), comeback(UUID(), at: now)])
        try h.backup.deleteAllData()
        XCTAssertEqual(try count(h), 0)
        h.center.reset()
        XCTAssertEqual(h.preferences.baselineRuleVersion, 0, "celebration preferences are cleared too")
    }
}
