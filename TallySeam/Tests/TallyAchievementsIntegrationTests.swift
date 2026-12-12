import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Momentum Phase 7 (Tally Achievements and Flexible Streaks) against a real SwiftData store:
/// achievements and streaks from real reviews, a changed day reviewed again through Daily Tally's
/// own model, the weekly goal, statements judged with Tally Rings' rule, check-ins, catch-up
/// completion, backups, restore, Delete All Data, the migration, and that amounts, transactions,
/// Quick Capture and the inbox never earn anything. Timing with large synthetic histories.
/// Synthetic data only.
@MainActor
final class TallyAchievementsIntegrationTests: XCTestCase {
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

    private func at(_ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, year: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: year, month: m, day: d, hour: h, minute: min))!
    }
    private func key(_ m: Int, _ d: Int, year: Int = 2026) -> DayKey { DayKey(year: year, month: m, day: d)! }
    /// Thursday 10 December 2026.
    private var today: DayKey { key(12, 10) }
    /// 9 PM on 10 December, Chicago.
    private var now: Date { at(12, 10, 21) }

    private struct AchievementStore {
        var persistence: PersistenceService
        var storage: ReceiptStorageService
        var reviews: DailyReviewRepository
        var statements: StatementRepository
        var backup: BackupService
        var records: any TallyAchievementRecordStore
        var center: TallyAchievementCenter
        var preferences: TallyAchievementPreferences
        @MainActor var context: ModelContext { persistence.context }
    }

    /// Keep the returned store for the whole test: a context traps once its container is released.
    /// `durable` keeps facts in SwiftData (`TallyAchievementRecord`, schema 10.0.0) as the app does;
    /// otherwise they are kept in memory only. `existingUser` skips the first-run "history" pass.
    private func makeStore(durable: Bool = true, existingUser: Bool = true) throws -> AchievementStore {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let root = FileManager.default.temporaryDirectory.appending(path: "TallyAchievements-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(root)
        let storage = ReceiptStorageService(rootURL: root)
        let name = "TallyAchievementsIntegration-\(UUID().uuidString)"
        suites.append(name)
        let prefs = TallyAchievementPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
        if existingUser { prefs.setBaselineRuleVersion(TallyAchievementService.ruleVersion) }
        let records: any TallyAchievementRecordStore = durable ? SwiftDataAchievementRecordStore(context: p.context)
                                                               : InMemoryAchievementRecordStore(isDurable: false)
        return AchievementStore(persistence: p, storage: storage, reviews: DailyReviewRepository(context: p.context),
                                statements: StatementRepository(context: p.context), backup: BackupService(context: p.context, storage: storage),
                                records: records, center: TallyAchievementCenter(store: records, preferences: prefs), preferences: prefs)
    }

    @discardableResult
    private func add(_ s: AchievementStore, _ type: TransactionType = .expense, amount: Int64 = 1_250, currency: String = "USD", on date: Date) throws -> UUID {
        let r = TransactionRecord(transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: amount, currencyCode: currency,
                                  title: "Synthetic", transactionType: type)
        s.context.insert(MoneyTransaction(record: r))
        try s.context.save()
        return r.id
    }

    /// The user's own confirmation, made at `time` (default: the day itself, in the evening).
    @discardableResult
    private func review(_ s: AchievementStore, _ day: DayKey, at time: Date? = nil) throws -> DailyReviewRecord {
        let activity = try s.reviews.summary(for: day, today: today, calendar: cal).activity
        return try s.reviews.confirm(activity.isEmpty ? .noActivity : .allRecorded, day: day, today: today, calendar: cal,
                                     now: time ?? day.noon(in: cal).addingTimeInterval(8 * 3_600))
    }

    private func load(_ s: AchievementStore, goal: Int? = 5, now date: Date? = nil, calendar: Calendar? = nil) throws -> TallyAchievementLoad {
        try TallyAchievementLoader.load(context: s.context, dailyReviews: s.reviews, statementRepository: s.statements, store: s.records,
                                        now: date ?? now, calendar: calendar ?? cal, firstWeekday: 1, weeklyGoal: goal)
    }

    @discardableResult
    private func evaluate(_ s: AchievementStore, goal: Int? = 5, now date: Date? = nil) throws -> TallyAchievementSnapshot {
        s.center.apply(try load(s, goal: goal, now: date), now: date ?? now)
        return try XCTUnwrap(s.center.snapshot)
    }

    private func streakSummary(_ s: AchievementStore) throws -> TallyStreakSummary {
        _ = try evaluate(s)
        return try XCTUnwrap(s.center.streaks)
    }

    /// Confirms `count` days from `first` with Daily Tally's own rules, reading and saving in batches
    /// of 62 days (much faster than one day at a time for long synthetic histories).
    private func bulkReview(_ s: AchievementStore, from first: DayKey, count: Int) throws {
        var start = first
        let last = first.adding(days: count - 1)
        while start <= last {
            let end = min(last, start.adding(days: DailyReviewRepository.maximumDays - 1))
            let summaries = try s.reviews.summaries(from: start, through: end, today: today, calendar: cal)
            for (day, summary) in summaries {
                let declaration: DailyDeclaration = summary.activity.isEmpty ? .noActivity : .allRecorded
                let record = try DailyReviewRules.confirming(nil, declaration: declaration, activity: summary.activity, timeZone: cal.timeZone,
                                                             today: today, now: day.noon(in: cal).addingTimeInterval(3_600))
                s.context.insert(DailyFinancialReview(record: record))
            }
            try s.context.save()
            start = end.adding(days: 1)
        }
    }

    private func checkIn(_ s: AchievementStore, month: Int, currency: String = "USD", recordedAt: Date) throws {
        s.context.insert(MonthlySnapshot(month: month, currencyCode: currency, cashMinorUnits: 43_210, bankMinorUnits: 1_234_500,
                                         investmentsMinorUnits: 0, creditCardDebtMinorUnits: 98_760, recordedAt: recordedAt))
        try s.context.save()
    }

    /// A bank statement with one line that adds up (100.00 − 12.50 = 87.50), linked to a synthetic
    /// expense when the status is matched. Returns the statement, line and transaction ids.
    @discardableResult
    private func seedStatement(_ s: AchievementStore, fingerprint: String = UUID().uuidString, status: StatementLineStatus = .matched,
                               closing: Int64 = 8_750) throws -> (statement: UUID, line: UUID, transaction: UUID) {
        let end = at(12, 1)
        let spent = at(11, 28)
        let t = MoneyTransaction(record: TransactionRecord(transactionDate: spent, amountMinorUnits: 1_250, currencyCode: "USD",
                                                           title: "Synthetic Grocer", transactionType: .expense))
        s.context.insert(t)
        let account = FinancialAccount(institutionName: "Synthetic Bank", nickname: "Synthetic Checking", accountType: .checking,
                                       lastFourDigits: nil, currencyCode: "USD", linkedPaymentMethodId: nil)
        s.context.insert(account)
        let session = ImportSession(startedAt: end)
        s.context.insert(session)
        let statement = ImportedStatement(sessionId: session.id, accountId: account.id, originalFilename: "synthetic.pdf",
                                          fingerprint: fingerprint, documentKind: .bankStatement, currencyCode: "USD", importedAt: end)
        statement.periodStart = at(11, 2)
        statement.periodEnd = end
        statement.openingBalance = 10_000
        statement.closingBalance = closing
        s.context.insert(statement)
        let line = StatementTransaction(statementId: statement.id, line: ParsedStatementLine(
            page: 1, line: 1, transactionDate: spent, description: "SYNTHETIC GROCER", amountMinorUnits: 1_250,
            direction: .moneyOut, kind: .purchase, isPending: false, confidence: .high), currencyCode: "USD")
        line.status = status
        if status == .matched { line.matchedTransactionId = t.id }
        s.context.insert(line)
        try s.context.save()
        return (statement.id, line.id, t.id)
    }

    /// Everything achievements must never change, in a form that compares.
    private func storeState(_ s: AchievementStore) throws -> [String] {
        let transactions = try s.context.fetch(FetchDescriptor<MoneyTransaction>())
            .map { "t \($0.id) \($0.transactionDate.timeIntervalSince1970) \($0.amountMinorUnits) \($0.currencyCode) \($0.isVerified)" }
        let reviews = try s.reviews.allReviews().map { "r \($0.dayKey) \($0.status) \($0.revision) \($0.activityFingerprint)" }
        let lines = try s.context.fetch(FetchDescriptor<StatementTransaction>()).map { "l \($0.id) \($0.statusRaw) \($0.matchedTransactionId?.uuidString ?? "-")" }
        let snapshots = try s.context.fetchCount(FetchDescriptor<MonthlySnapshot>())
        return (transactions + reviews + lines).sorted() + ["snapshots \(snapshots)"]
    }

    // MARK: Reading

    func testEmptyStoreEarnsNothingAndReadingWritesNothing() throws {
        let s = try makeStore()
        let before = try storeState(s)
        let snap = try evaluate(s)
        XCTAssertEqual(snap.earnedCount, 0)
        XCTAssertTrue(snap.isEmpty)
        XCTAssertFalse(try XCTUnwrap(s.center.streaks).hasHistory)
        XCTAssertFalse(s.context.hasChanges)
        XCTAssertEqual(try storeState(s), before)
        XCTAssertTrue(try s.records.allFacts().isEmpty, "opening achievements earns and records nothing")
    }

    func testRealReviewsEarnDayMilestonesDatedByTheirReviews() throws {
        let s = try makeStore()
        for d in 1...7 { try add(s, on: at(12, d)); try review(s, key(12, d)) }
        let before = try storeState(s)
        let snap = try evaluate(s)
        XCTAssertEqual(snap.progress(.firstStitch)?.earnedAt, key(12, 1).noon(in: cal).addingTimeInterval(8 * 3_600))
        XCTAssertEqual(snap.progress(.momentum)?.earnedAt, key(12, 7).noon(in: cal).addingTimeInterval(8 * 3_600))
        XCTAssertEqual(snap.progress(.steadySteps)?.count, 7)
        XCTAssertEqual(try storeState(s), before, "achievements never change records, reviews or statements")
        XCTAssertEqual(Set(s.center.pending), [.firstStitch, .gettingStarted, .momentum])
    }

    func testAStartedReviewEarnsNothing() throws {
        let s = try makeStore()
        try s.reviews.markStarted(day: key(12, 9), today: today, calendar: cal, now: now)
        let snap = try evaluate(s)
        XCTAssertEqual(snap.earnedCount, 0)
        XCTAssertEqual(try XCTUnwrap(s.center.streaks).lifetimeReviewedDays, 0)
    }

    // MARK: Recovery

    func testReviewingAChangedDayAgainEarnsBackOnTrack() throws {
        let s = try makeStore()
        try add(s, on: at(12, 8))
        try review(s, key(12, 8))
        try add(s, on: at(12, 8, 15))  // the day changes after its review
        let model = DailyReviewModel(day: key(12, 8), today: today)
        model.load(repository: s.reviews, calendar: cal, now: now)
        XCTAssertEqual(model.summary?.state.needsAnotherReview, true)
        var snap = try evaluate(s)
        XCTAssertEqual(snap.progress(.backOnTrack)?.action, .reviewDay(key(12, 8)), "the next step opens the changed day")
        let confirmation = try XCTUnwrap(model.confirm(.allRecorded, repository: s.reviews, calendar: cal, now: now))
        XCTAssertTrue(confirmation.previous?.needsAnotherReview ?? false)
        s.center.didConfirmReview(confirmation, now: now)
        snap = try evaluate(s)
        XCTAssertEqual(snap.progress(.backOnTrack)?.isEarned, true)
        XCTAssertEqual(snap.progress(.backOnTrack)?.earnedAt, now)
    }

    func testConfirmingAnUnchangedDayAgainEarnsNothingNew() throws {
        let s = try makeStore()
        try add(s, on: at(12, 8))
        try review(s, key(12, 8))
        let model = DailyReviewModel(day: key(12, 8), today: today)
        model.load(repository: s.reviews, calendar: cal, now: now)
        let confirmation = try XCTUnwrap(model.confirm(.allRecorded, repository: s.reviews, calendar: cal, now: now))
        s.center.didConfirmReview(confirmation, now: now)
        XCTAssertEqual(try s.reviews.review(for: key(12, 8))?.revision, 2, "the revision goes up on every confirmation")
        XCTAssertFalse(try evaluate(s).progress(.backOnTrack)?.isEarned ?? true, "so revision alone isn't evidence")
    }

    func testAFinishedCatchUpSessionCountsOnceAsAComeback() throws {
        let s = try makeStore()
        for d in 1...5 { try add(s, on: at(12, d)) }
        let range = try XCTUnwrap(CatchUpRange(first: key(12, 1), last: key(12, 5)))
        let days = try TallyCatchUpLoader.days(in: range, dailyReviews: s.reviews, today: today, calendar: cal)
        let session = TallyCatchUpService.startSession(range: range, days: days, now: at(12, 10, 18))
        for d in 1...5 { try review(s, key(12, d), at: at(12, 10, 19, d)) }
        let after = try TallyCatchUpLoader.days(in: range, dailyReviews: s.reviews, today: today, calendar: cal)
        let completion = TallyCatchUpService.completion(session: session, days: after, recordsAdded: 0, attribution: nil, remainingTasks: [])
        XCTAssertEqual(completion.daysReviewed, 5)
        let events = TallyCatchUpService.completionEvents(completion, daysAway: nil, inboxBefore: nil, inboxAfter: 0)
        s.center.didFinishCatchUp(sessionId: session.id, events: events, now: now)
        s.center.didFinishCatchUp(sessionId: session.id, events: events, now: now)
        let snap = try evaluate(s)
        XCTAssertEqual(snap.progress(.theComeback)?.isEarned, true)
        XCTAssertEqual(try XCTUnwrap(s.center.streaks).comebacks, 1, "the same session never counts twice")
        XCTAssertEqual(try XCTUnwrap(s.center.streaks).reviewActivityDays, 1, "a catch-up evening is one day of use")
        XCTAssertEqual(try XCTUnwrap(s.center.streaks).lifetimeReviewedDays, 5, "but five reviewed days")
    }

    // MARK: Weekly goal

    func testReachingTheWeeklyGoalRecordsTheWeekOnce() throws {
        let s = try makeStore()
        for d in 6...8 { try add(s, on: at(12, d)); try review(s, key(12, d)) }
        XCTAssertFalse(try evaluate(s, goal: 5).progress(.weeklyRhythm)?.isEarned ?? true)
        for d in 9...10 { try add(s, on: at(12, d)); try review(s, key(12, d)) }
        XCTAssertEqual(try evaluate(s, goal: 5).progress(.weeklyRhythm)?.isEarned, true)
        _ = try evaluate(s, goal: 5)
        let weeks = try s.records.allFacts().filter { $0.kind == .qualifyingWeek }
        XCTAssertEqual(weeks.map(\.key), ["week.2026-12-06"])
        XCTAssertEqual(weeks.first?.evidenceCount, 5, "the goal in force is kept with the week")
        _ = try evaluate(s, goal: 2)
        XCTAssertEqual(try s.records.allFacts().filter { $0.kind == .qualifyingWeek }.count, 1, "a new goal doesn't add or re-score weeks")
    }

    func testCatchingUpLastWeekLaterDoesNotMakeItAQualifyingWeek() throws {
        let s = try makeStore()
        for d in 29...30 { try add(s, on: at(11, d)) }
        for d in 1...5 { try add(s, on: at(12, d)) }
        // Last week (Nov 29 – Dec 5) reviewed today, in this week.
        for d in [key(11, 29), key(11, 30)] + (1...5).map({ key(12, $0) }) { try review(s, d, at: at(12, 10, 19)) }
        let snap = try evaluate(s, goal: 5)
        XCTAssertFalse(snap.progress(.weeklyRhythm)?.isEarned ?? true, "only a week whose goal was reached during it counts")
        XCTAssertEqual(snap.progress(.momentum)?.isEarned, true, "the days still count as reviewed days")
    }

    // MARK: Statements, check-ins and backups

    func testAReconciledStatementEarnsPerfectMatchOnceAndKeepsIt() throws {
        let s = try makeStore()
        let seed = try seedStatement(s, fingerprint: "AA11")
        var snap = try evaluate(s)
        XCTAssertEqual(snap.progress(.perfectMatch)?.isEarned, true)
        XCTAssertEqual(snap.progress(.perfectMatch)?.earnedAt, now)
        // The matched transaction is deleted: the statement isn't reconciled now, the milestone stays.
        let id = seed.transaction
        try s.context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.id == id })).forEach { s.context.delete($0) }
        try s.context.save()
        snap = try evaluate(s)
        XCTAssertEqual(snap.progress(.perfectMatch)?.isEarned, true, "an achievement isn't proof the statement is reconciled today")
        XCTAssertEqual(snap.progress(.reconciliationPro)?.count, 1)
    }

    func testOnlyAFullyReconciledStatementCountsAndADocumentCountsOnce() throws {
        let s = try makeStore()
        try seedStatement(s, status: .unmatched)
        try seedStatement(s, status: .skipped)
        try seedStatement(s, closing: 9_000)  // the balance doesn't add up
        XCTAssertFalse(try evaluate(s).progress(.perfectMatch)?.isEarned ?? true, "importing, skipping or a difference isn't reconciled")

        let first = try seedStatement(s, fingerprint: "bb22")
        _ = try evaluate(s)
        // The saved statement is removed (as "Delete Saved Statements" does), then the same file comes back.
        let statementId = first.statement
        try s.context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate { $0.statementId == statementId })).forEach { s.context.delete($0) }
        try s.context.fetch(FetchDescriptor<ImportedStatement>(predicate: #Predicate { $0.id == statementId })).forEach { s.context.delete($0) }
        try s.context.save()
        try seedStatement(s, fingerprint: "BB22")  // the same file imported again
        let snap = try evaluate(s)
        XCTAssertEqual(snap.progress(.reconciliationPro)?.count, 1, "the same document counts once")
    }

    func testWithoutStoredHistoryStatementsAreLive() throws {
        let s = try makeStore(durable: false)
        let seed = try seedStatement(s)
        XCTAssertEqual(try evaluate(s).progress(.perfectMatch)?.isEarned, true)
        let lineId = seed.line
        let line = try XCTUnwrap(try s.context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate { $0.id == lineId })).first)
        line.status = .unmatched
        line.matchedTransactionId = nil
        try s.context.save()
        XCTAssertFalse(try evaluate(s).progress(.perfectMatch)?.isEarned ?? true, "live only, until history can be stored")
        if case .comingLater = try evaluate(s).progress(.dataGuardian)?.availability {} else { XCTFail("needs stored history") }
    }

    func testCheckInsFromTheStore() throws {
        let s = try makeStore()
        for (i, m) in [202607, 202608, 202609, 202610, 202611].enumerated() { try checkIn(s, month: m, recordedAt: at(7 + i, 27)) }
        try checkIn(s, month: 202611, currency: "EUR", recordedAt: at(11, 28))
        var snap = try evaluate(s)
        XCTAssertEqual(snap.progress(.financialClarity)?.isEarned, true)
        XCTAssertEqual(snap.progress(.monthlyMomentum)?.count, 5, "currencies count once per month")
        try checkIn(s, month: 202612, recordedAt: at(12, 9))
        snap = try evaluate(s)
        XCTAssertEqual(snap.progress(.monthlyMomentum)?.isEarned, true)
        XCTAssertEqual(snap.progress(.monthlyMomentum)?.earnedAt, at(12, 9))
    }

    func testDataGuardianOnlyAfterASavedEncryptedBackup() throws {
        let s = try makeStore()
        try add(s, on: at(12, 9))
        _ = try s.backup.makeExportJob(now: now)
        _ = try s.backup.makePayload(now: now)
        _ = CSVTransactionExporter.csv(records: try TransactionRepository(context: s.context).allRecords(), categoryNames: [:],
                                       paymentMethodNames: [:], calendar: cal)
        XCTAssertFalse(try evaluate(s).progress(.dataGuardian)?.isEarned ?? true, "preparing a backup or a CSV isn't saving one")
        s.center.didExportEncryptedBackup(now: now, calendar: cal)
        XCTAssertEqual(try evaluate(s).progress(.dataGuardian)?.isEarned, true)
    }

    // MARK: Nothing else earns anything

    func testAmountsAndTransactionCountsNeverChangeAchievements() throws {
        let s = try makeStore()
        for d in 1...3 { try add(s, on: at(12, d)); try review(s, key(12, d)) }
        let baseline = try evaluate(s)
        for i in 0..<200 {
            try add(s, i.isMultiple(of: 3) ? .income : .expense, amount: Int64(1 + i * 9_999_999), currency: i.isMultiple(of: 2) ? "USD" : "JPY",
                    on: at(11, 1 + i % 28))
        }
        let after = try evaluate(s)
        XCTAssertEqual(after.achievements.map(\.isEarned), baseline.achievements.map(\.isEarned))
        XCTAssertEqual(after.achievements.map(\.count), baseline.achievements.map(\.count), "spending, income and amounts are never read")
    }

    func testQuickCaptureAndTheInboxEarnNothing() throws {
        let s = try makeStore()
        var draft = TransactionDraft(currencyCode: "USD", date: at(12, 9))
        draft.amountText = "5.49"
        draft.merchant = "Synthetic Cafe"
        let drafts = InboxDraftRepository(context: s.context)
        let saved = try drafts.saveDraft(draft, replacing: nil, now: now)
        try drafts.discard(id: saved.id)
        _ = try drafts.saveDraft(draft, replacing: nil, now: now)
        // A quick entry saved straight away (what Quick Capture's save does) is just a record.
        try add(s, on: at(12, 9, 13))
        let snap = try evaluate(s)
        XCTAssertEqual(snap.earnedCount, 0, "capturing, saving for later and discarding earn nothing")
        XCTAssertTrue(try s.records.allFacts().isEmpty)
    }

    func testConfidenceAndRingsAreUnchanged() throws {
        let s = try makeStore()
        for d in 6...9 { try add(s, on: at(12, d)); try review(s, key(12, d)) }
        try seedStatement(s)
        try checkIn(s, month: 202612, recordedAt: at(12, 2))
        let period = cal.monthRange(containing: now)
        func confidence() throws -> TallyConfidenceReport {
            TallyConfidenceService().evaluate(try TallyConfidenceLoader.input(context: s.context, period: period, today: now, calendar: cal, currencyCode: "USD"))
        }
        func rings() throws -> TallyRingSnapshot {
            TallyRingsService.snapshot(try TallyRingsLoader.input(context: s.context, dailyReviews: s.reviews, statementRepository: s.statements,
                                                                  now: now, calendar: cal, firstWeekday: 1, weeklyGoal: 5, preferredCurrency: "USD"))
        }
        let c = try confidence(), r = try rings()
        _ = try evaluate(s)
        s.center.didExportEncryptedBackup(now: now, calendar: cal)
        _ = try evaluate(s)
        XCTAssertEqual(try confidence(), c, "achievements never feed the Confidence formula")
        XCTAssertEqual(try rings(), r, "or the rings")
        let snap = try evaluate(s)
        XCTAssertEqual(snap.progress(.perfectMatch)?.isEarned, r.ring(.statementReconciliation)?.isComplete, "one reconciliation rule")
    }

    // MARK: Streaks

    func testCurrentStreakFollowsDailyTallyStates() throws {
        let s = try makeStore()
        for d in 1...9 { try add(s, on: at(12, d)); try review(s, key(12, d)) }
        var streaks = try streakSummary(s)
        XCTAssertEqual(streaks.currentStreak, 9)
        XCTAssertTrue(streaks.todayStillOpen)
        try add(s, on: at(12, 7, 16))  // Dec 7 changes after its review
        streaks = try streakSummary(s)
        XCTAssertEqual(streaks.currentStreak, 2, "Dec 8–9")
        XCTAssertEqual(streaks.gap, .needsAnotherLook(key(12, 7)))
        XCTAssertEqual(streaks.longestStreak, 9)
        XCTAssertEqual(s.center.snapshot?.progress(.momentum)?.isEarned, true)
        try review(s, key(12, 7), at: now)
        streaks = try streakSummary(s)
        XCTAssertEqual(streaks.currentStreak, 9, "looking again reconnects it")
        try add(s, on: at(12, 10, 9)); try review(s, today, at: now)
        streaks = try streakSummary(s)
        XCTAssertEqual(streaks.currentStreak, 10)
        XCTAssertFalse(streaks.todayStillOpen)
        XCTAssertEqual(streaks.monthCoverage.reviewedDays, 10)
    }

    func testStreakAcrossDaylightSavingAndTravel() throws {
        let s = try makeStore()
        // 1–3 November 2026: daylight saving ends in Chicago on the 1st.
        for d in 1...3 { try add(s, on: at(11, d)); try review(s, key(11, d)) }
        let tokyo: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Tokyo")!; return c }()
        let load = try TallyAchievementLoader.load(context: s.context, dailyReviews: s.reviews, statementRepository: s.statements, store: s.records,
                                                   now: at(11, 3, 21), calendar: tokyo, firstWeekday: 1, weeklyGoal: nil)
        let streaks = TallyStreakService.summary(load.streaks)
        XCTAssertEqual(streaks.lifetimeReviewedDays, 3, "reviewed days keep the time zone they were reviewed in")
        XCTAssertEqual(streaks.longestStreak, 3)
        XCTAssertEqual(load.achievements.reviews.compactMap(\.firstConfirmedOn), [key(11, 1), key(11, 2), key(11, 3)])
    }

    func testLongStreakIsReadInBoundedBatches() throws {
        let s = try makeStore()
        let first = key(12, 10).adding(days: -199)
        for i in 0..<200 {
            let d = first.adding(days: i)
            try s.reviews.confirm(.noActivity, day: d, today: today, calendar: cal, now: d.noon(in: cal).addingTimeInterval(3_600))
        }
        let streaks = try streakSummary(s)
        XCTAssertEqual(streaks.currentStreak, 200, "more than three batches of 62 days")
        XCTAssertEqual(s.center.snapshot?.progress(.centuryClub)?.isEarned, true)
        XCTAssertEqual(s.center.snapshot?.progress(.halfwayThere)?.isEarned, true)
    }

    // MARK: Restore, Delete All and updates

    func testRestoreBringsReviewsBackWithoutCelebrations() throws {
        let s = try makeStore()
        for d in 1...7 { try add(s, on: at(12, d)); try review(s, key(12, d)) }
        let data = try BackupService.encode(try s.backup.makePayload(now: now))
        let target = try makeStore()
        target.center.prepareForRestore()
        _ = try target.backup.restore(try BackupService.decode(data))
        let snap = try evaluate(target)
        XCTAssertEqual(snap.progress(.momentum)?.isEarned, true)
        XCTAssertEqual(snap.progress(.momentum)?.origin, .restored)
        XCTAssertTrue(target.center.pending.isEmpty, "restored achievements don't replay")
    }

    func testDeleteAllDataAndResetLeaveNothingBehind() throws {
        let s = try makeStore()
        for d in 1...3 { try add(s, on: at(12, d)); try review(s, key(12, d)) }
        s.center.didExportEncryptedBackup(now: now, calendar: cal)
        _ = try evaluate(s)
        try s.backup.deleteAllData()
        s.center.reset()
        XCTAssertTrue(try s.records.allFacts().isEmpty)
        let snap = try evaluate(s)
        XCTAssertEqual(snap.earnedCount, 0)
        XCTAssertFalse(try XCTUnwrap(s.center.streaks).hasHistory)
    }

    func testAnUpdateStartsCalmWithHistoryAlreadyEarned() throws {
        let s = try makeStore(existingUser: false)
        for d in 1...7 { try add(s, on: at(12, d)); try review(s, key(12, d)) }
        let snap = try evaluate(s)
        XCTAssertEqual(snap.earnedCount, 3)
        XCTAssertTrue(s.center.pending.isEmpty, "no burst of celebrations after updating")
        XCTAssertEqual(snap.progress(.momentum)?.origin, .existingHistory)
        try add(s, on: at(12, 8)); try review(s, key(12, 8))
        try add(s, on: at(12, 9)); try review(s, key(12, 9))
        s.center.didExportEncryptedBackup(now: now, calendar: cal)
        _ = try evaluate(s)
        XCTAssertEqual(s.center.pending, [.dataGuardian], "something new is celebrated")
    }

    func testVersion7StoreMigratesAndAchievementsStartFromItsRecords() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AchievementsMigration-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        roots.append(folder)
        let url = folder.appending(path: "TallySeam.store")
        do {
            let schema = Schema(versionedSchema: TallySeamSchemaV7.self)
            let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let context = ModelContext(old)
            context.insert(MoneyTransaction(record: TransactionRecord(transactionDate: at(11, 3), amountMinorUnits: 4_321, currencyCode: "EUR",
                                                                      title: "Synthetic", transactionType: .expense)))
            context.insert(MonthlySnapshot(month: 202611, currencyCode: "EUR", cashMinorUnits: 1, bankMinorUnits: 2, investmentsMinorUnits: 0,
                                           creditCardDebtMinorUnits: 0, recordedAt: at(11, 30)))
            context.insert(AppSettings())
            try context.save()
        }
        let migrated = try PersistenceService(storeURL: url)
        XCTAssertEqual(try migrated.context.fetchCount(FetchDescriptor<TallyAchievementRecord>()), 0, "the update adds an empty table")
        let records = SwiftDataAchievementRecordStore(context: migrated.context)
        let load = try TallyAchievementLoader.load(context: migrated.context, dailyReviews: DailyReviewRepository(context: migrated.context),
                                                   statementRepository: StatementRepository(context: migrated.context), store: records,
                                                   now: now, calendar: cal, firstWeekday: 1, weeklyGoal: 5)
        let snap = TallyAchievementService.evaluate(load.achievements)
        XCTAssertEqual(snap.progress(.financialClarity)?.isEarned, true, "a check-in from before the update counts")
        XCTAssertFalse(snap.progress(.firstStitch)?.isEarned ?? true, "the update marks no day reviewed")
        XCTAssertEqual(try migrated.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 1)
    }

    /// Schema 10.0.0 (approved 2026-12-11) adds only `TallyAchievementRecord`, and backups carry the
    /// facts (never amounts or names) while the celebration preferences stay on the device.
    func testAchievementHistoryIsInTheSchemaAndBackups() throws {
        let s = try makeStore()
        for d in 1...3 { try add(s, amount: 987_654, on: at(12, d)); try review(s, key(12, d)) }
        s.center.didExportEncryptedBackup(now: now, calendar: cal)
        _ = try evaluate(s)
        let payload = try s.backup.makePayload(now: now)
        let facts = try XCTUnwrap(payload.achievements?.facts)
        XCTAssertEqual(Set(facts.map(\.key)), ["earned.first-stitch", "earned.getting-started", "backup.2026-12-10", "earned.data-guardian"])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try BackupService.encode(payload)) as? [String: Any])
        let section = try XCTUnwrap(object["achievements"] as? [String: Any])
        let rows = try XCTUnwrap(section["facts"] as? [[String: Any]])
        let allowed: Set<String> = ["id", "key", "kind", "achievementId", "occurredAt", "ruleVersion", "celebratedAt", "origin",
                                    "evidenceDay", "evidenceId", "evidenceCount"]
        XCTAssertTrue(rows.allSatisfy { Set($0.keys).isSubset(of: allowed) }, "facts only: no amount, name or document")
        let json = String(decoding: try JSONSerialization.data(withJSONObject: section), as: UTF8.self)
        XCTAssertFalse(json.contains("987654") || json.contains("9876.54") || json.contains("Synthetic"))
        XCTAssertFalse(String(decoding: try BackupService.encode(payload), as: UTF8.self).contains("tallyAchievements"),
                       "celebration preferences are device settings")
        XCTAssertEqual(TallySeamCurrentSchema.versionIdentifier, Schema.Version(10, 0, 0))
        XCTAssertEqual(Set(TallySeamCurrentSchema.models.map { String(describing: $0) })
            .subtracting(TallySeamSchemaV9.models.map { String(describing: $0) }), ["TallyAchievementRecord"])
    }

    // MARK: Performance

    func testAchievementsWithLargeHistories() throws {
        for size in [1_000, 10_000, 50_000] {
            let s = try makeStore()
            var ids: [UUID] = []
            ids.reserveCapacity(size)
            for i in 0..<size {
                let minutesBack = (i * 37) % (730 * 1_440)
                let r = TransactionRecord(transactionDate: now.addingTimeInterval(-Double(minutesBack + 1_440 * 400) * 60),
                                          amountMinorUnits: Int64(100 + i % 9_000), currencyCode: "USD", title: "Synthetic \(i % 50)",
                                          transactionType: i % 9 == 0 ? .income : .expense)
                s.context.insert(MoneyTransaction(record: r))
                ids.append(r.id)
            }
            try s.context.save()
            // Two years of reviews, every day, so the current streak is two years long.
            try bulkReview(s, from: today.adding(days: -729), count: 730)
            // A large statement collection: 120 statements of 40 lines.
            for n in 0..<120 {
                let end = cal.date(byAdding: .day, value: -(n * 6), to: at(12, 1))!
                let session = ImportSession(startedAt: end)
                s.context.insert(session)
                let statement = ImportedStatement(sessionId: session.id, accountId: UUID(), originalFilename: "synthetic.pdf",
                                                  fingerprint: UUID().uuidString, documentKind: .bankStatement, currencyCode: "USD", importedAt: end)
                statement.periodEnd = end
                statement.openingBalance = 1_000_000
                statement.closingBalance = 960_000
                s.context.insert(statement)
                for l in 0..<40 {
                    let line = StatementTransaction(statementId: statement.id, line: ParsedStatementLine(
                        page: 1, line: l + 1, transactionDate: end, description: "SYNTHETIC \(l)", amountMinorUnits: 1_000,
                        direction: .moneyOut, kind: .purchase, isPending: false, confidence: .high), currencyCode: "USD")
                    line.status = .matched
                    line.matchedTransactionId = ids[(n * 40 + l) % ids.count]
                    s.context.insert(line)
                }
            }
            for m in 0..<24 {
                let month = cal.date(byAdding: .month, value: -m, to: now)!
                let c = cal.dateComponents([.year, .month], from: month)
                s.context.insert(MonthlySnapshot(month: c.year! * 100 + c.month!, currencyCode: "USD", cashMinorUnits: 1_000, bankMinorUnits: 2_000,
                                                 investmentsMinorUnits: 0, creditCardDebtMinorUnits: 0, recordedAt: month))
            }
            try s.context.save()

            let start = Date()
            let snap = try evaluate(s)
            let firstRun = Date().timeIntervalSince(start)
            let again = Date()
            _ = try evaluate(s)
            let secondRun = Date().timeIntervalSince(again)
            XCTAssertEqual(snap.progress(.yearOfClarity)?.isEarned, true)
            XCTAssertEqual(snap.progress(.reconciliationPro)?.isEarned, true)
            XCTAssertEqual(snap.progress(.monthlyMomentum)?.isEarned, true)
            XCTAssertEqual(try XCTUnwrap(s.center.streaks).lifetimeReviewedDays, 730)
            XCTAssertLessThan(firstRun, 20, "size \(size)")
            print("TallyAchievementsPerf size=\(size) first=\(String(format: "%.4f", firstRun))s again=\(String(format: "%.4f", secondRun))s")
        }
    }
}
