import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Momentum Phase 4 (Tally Rings) against a real in-memory SwiftData store: the rings read from
/// Tally Daily reviews, imported statements with the existing balance validator, and monthly
/// check-ins; refresh after Quick Capture, edits, moves, deletes and Undo; backup restore;
/// no ring models in the schema; Tally Confidence untouched; and timing with large synthetic histories.
/// Synthetic data only.
@MainActor
final class TallyRingsIntegrationTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var roots: [URL] = []

    override func tearDown() async throws {
        for r in roots { try? FileManager.default.removeItem(at: r) }
        roots = []
    }

    private func at(_ m: Int, _ d: Int, _ h: Int = 12, year: Int = 2026) -> Date {
        cal.date(from: DateComponents(year: year, month: m, day: d, hour: h))!
    }
    private func key(_ m: Int, _ d: Int) -> DayKey { DayKey(year: 2026, month: m, day: d)! }
    /// Thursday 10 December 2026. With Sunday as the first weekday, the week is 6–12 December.
    private var today: DayKey { key(12, 10) }
    private var now: Date { at(12, 10, 21) }

    private struct RingsStore {
        var persistence: PersistenceService
        var transactions: TransactionRepository
        var reviews: DailyReviewRepository
        var statements: StatementRepository
        @MainActor var context: ModelContext { persistence.context }
    }

    /// Keep the returned store for the whole test: a context traps once its container is released.
    private func makeStore() throws -> RingsStore {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        return RingsStore(persistence: p, transactions: TransactionRepository(context: p.context),
                          reviews: DailyReviewRepository(context: p.context), statements: StatementRepository(context: p.context))
    }

    private func storage() -> ReceiptStorageService {
        let root = FileManager.default.temporaryDirectory.appending(path: "TallyRings-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(root)
        return ReceiptStorageService(rootURL: root)
    }

    private func input(_ s: RingsStore, now: Date? = nil, calendar: Calendar? = nil, goal: Int? = nil,
                       currency: String = "USD") throws -> TallyRingsInput {
        try TallyRingsLoader.input(context: s.context, dailyReviews: s.reviews, statementRepository: s.statements, now: now ?? self.now,
                                   calendar: calendar ?? cal, firstWeekday: 1, weeklyGoal: goal, preferredCurrency: currency)
    }

    private func snapshot(_ s: RingsStore, now: Date? = nil, calendar: Calendar? = nil, goal: Int? = nil,
                          currency: String = "USD") throws -> TallyRingSnapshot {
        TallyRingsService.snapshot(try input(s, now: now, calendar: calendar, goal: goal, currency: currency))
    }

    private func ring(_ s: RingsStore, _ kind: TallyRingKind, goal: Int? = nil, currency: String = "USD") throws -> TallyRingProgress {
        try XCTUnwrap(try snapshot(s, goal: goal, currency: currency).ring(kind))
    }

    @discardableResult
    private func add(_ s: RingsStore, _ type: TransactionType = .expense, amount: Int64 = 1_250, at date: Date) throws -> UUID {
        let r = TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: "USD", title: "Synthetic", transactionType: type)
        s.context.insert(MoneyTransaction(record: r))
        try s.context.save()
        return r.id
    }

    /// Reviews each day with one synthetic expense on it, so "everything recorded" is the honest answer.
    private func reviewDays(_ s: RingsStore, _ days: [DayKey]) throws {
        for d in days {
            try add(s, at: d.noon(in: cal))
            try s.reviews.confirm(.allRecorded, day: d, today: today, calendar: cal, now: now)
        }
    }

    private var weekSoFar: [DayKey] { (6...10).map { key(12, $0) } }

    private struct RingsStatementSeed {
        var statement: UUID
        var line: UUID
        var transaction: UUID
    }

    /// One bank statement with one read line that adds up: opening 100.00 − 12.50 = closing 87.50.
    /// The line is linked to an existing synthetic expense when its status is matched or created.
    @discardableResult
    private func seedStatement(_ s: RingsStore, end: Date? = nil, status: StatementLineStatus = .matched, opening: Int64? = 10_000,
                               closing: Int64? = 8_750, unread: Int = 0, withPeriodEnd: Bool = true) throws -> RingsStatementSeed {
        let end = end ?? at(12, 1)
        let spent = cal.date(byAdding: .day, value: -3, to: end)!
        let t = MoneyTransaction(record: TransactionRecord(transactionDate: spent, amountMinorUnits: 1_250, currencyCode: "USD",
                                                           title: "Synthetic Grocer", transactionType: .expense))
        s.context.insert(t)
        let account = FinancialAccount(institutionName: "Synthetic Bank", nickname: "Synthetic Checking", accountType: .checking,
                                       lastFourDigits: nil, currencyCode: "USD", linkedPaymentMethodId: nil)
        s.context.insert(account)
        let session = ImportSession(startedAt: end)
        s.context.insert(session)
        let statement = ImportedStatement(sessionId: session.id, accountId: account.id, originalFilename: "synthetic.pdf",
                                          fingerprint: UUID().uuidString, documentKind: .bankStatement, currencyCode: "USD", importedAt: end)
        if withPeriodEnd {
            statement.periodStart = cal.date(byAdding: .day, value: -29, to: end)
            statement.periodEnd = end
        }
        statement.openingBalance = opening
        statement.closingBalance = closing
        statement.unreadLineCount = unread
        s.context.insert(statement)
        let line = StatementTransaction(statementId: statement.id, line: ParsedStatementLine(
            page: 1, line: 1, transactionDate: spent, description: "SYNTHETIC GROCER", amountMinorUnits: 1_250,
            direction: .moneyOut, kind: .purchase, isPending: false, confidence: .high), currencyCode: "USD")
        line.status = status
        if status == .matched || status == .created { line.matchedTransactionId = t.id }
        s.context.insert(line)
        try s.context.save()
        return RingsStatementSeed(statement: statement.id, line: line.id, transaction: t.id)
    }

    private func checkIn(_ s: RingsStore, month: Int, currency: String = "USD", recordedAt: Date? = nil) throws {
        s.context.insert(MonthlySnapshot(month: month, currencyCode: currency, cashMinorUnits: 43_210, bankMinorUnits: 1_234_500,
                                         investmentsMinorUnits: 0, creditCardDebtMinorUnits: 98_760, recordedAt: recordedAt ?? at(12, 2)))
        try s.context.save()
    }

    // MARK: Empty store

    func testEmptyDatabaseLeavesEveryRingUnavailable() throws {
        let s = try makeStore()
        let snap = try snapshot(s, goal: 5)
        XCTAssertEqual(snap.rings.map(\.kind), [.dailyReview, .statementReconciliation, .balanceReview])
        XCTAssertEqual(snap.ring(.dailyReview)?.availability, .awaiting("Review a day to start this ring."))
        XCTAssertEqual(snap.ring(.statementReconciliation)?.availability, .notApplicable("Not applicable — no statements imported."))
        XCTAssertEqual(snap.ring(.balanceReview)?.availability, .awaiting("No balance check-ins yet."))
        for r in snap.rings {
            XCTAssertNil(r.ringFraction, "\(r.kind) has nothing to measure, so it draws no progress")
            XCTAssertFalse(r.isComplete)
            XCTAssertEqual(r.total, 0)
        }
        XCTAssertNil(snap.ring(.statementReconciliation)?.recommendation, "importing statements is never required")
    }

    // MARK: Daily Review ring

    func testDailyRingCountsRealReviews() throws {
        let s = try makeStore()
        try reviewDays(s, [key(12, 6), key(12, 7), key(12, 9)])
        let daily = try ring(s, .dailyReview)
        XCTAssertEqual(daily.availability, .measured)
        XCTAssertEqual(daily.period.start, key(12, 6))
        XCTAssertEqual(daily.period.end, key(12, 12))
        XCTAssertEqual(daily.completed, 3)
        XCTAssertEqual(daily.total, 5, "Friday and Saturday haven't happened yet, so they aren't counted")
        XCTAssertEqual(daily.summary, "3 of 5 days so far")
        XCTAssertEqual(daily.recommendation?.action, .reviewDay(today))
    }

    func testFirstUseMidWeekCountsOnlyFromTheFirstReview() throws {
        let s = try makeStore()
        try reviewDays(s, [key(12, 9)])
        let daily = try ring(s, .dailyReview)
        XCTAssertEqual(daily.completed, 1)
        XCTAssertEqual(daily.total, 2, "Sunday to Tuesday came before the first review and aren't missed")
        XCTAssertTrue(daily.evidence.contains { $0.label == "Counting from" && $0.value == "2026-12-09" })
    }

    func testAStartedReviewIsNotCountedAsReviewed() throws {
        let s = try makeStore()
        try s.reviews.markStarted(day: today, today: today, calendar: cal, now: now)
        let daily = try ring(s, .dailyReview)
        XCTAssertEqual(daily.availability, .measured)
        XCTAssertEqual(daily.completed, 0)
        XCTAssertEqual(daily.total, 1)
        XCTAssertTrue(daily.evidence.contains { $0.label == "Started, not finished" })
    }

    func testNoSpendingAndNoActivityDaysCount() throws {
        let s = try makeStore()
        try add(s, .income, amount: 250_000, at: at(12, 7, 9))
        try s.reviews.confirm(.noSpending, day: key(12, 7), today: today, calendar: cal, now: now)
        try s.reviews.confirm(.noActivity, day: key(12, 8), today: today, calendar: cal, now: now)
        let daily = try ring(s, .dailyReview)
        XCTAssertEqual(daily.completed, 2)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 1, "a review never creates a transaction")
    }

    func testAddingAfterAReviewReopensTheDayUntilItIsSeenAgain() throws {
        let s = try makeStore()
        try reviewDays(s, weekSoFar)
        XCTAssertEqual(try ring(s, .dailyReview).completed, 5)
        XCTAssertTrue(try ring(s, .dailyReview).isComplete)

        try add(s, at: at(12, 8, 18))
        let reopened = try ring(s, .dailyReview)
        XCTAssertEqual(reopened.completed, 4)
        XCTAssertFalse(reopened.isComplete)
        XCTAssertEqual(reopened.recommendation?.action, .reviewDay(key(12, 8)))
        XCTAssertEqual(reopened.recommendation?.title, "Have another look")
        XCTAssertNotNil(reopened.reopenedReason)
        XCTAssertTrue(reopened.evidence.contains { $0.label == "Changed after review" && $0.value == "1" })

        try s.reviews.confirm(.allRecorded, day: key(12, 8), today: today, calendar: cal, now: now.addingTimeInterval(60))
        XCTAssertEqual(try ring(s, .dailyReview).completed, 5)
        XCTAssertNil(try ring(s, .dailyReview).reopenedReason)
    }

    func testEditsDeletesAndMovesReopenTheRightDays() throws {
        let s = try makeStore()
        try reviewDays(s, weekSoFar)
        let movable = try add(s, at: at(12, 9, 10))
        try s.reviews.confirm(.allRecorded, day: key(12, 9), today: today, calendar: cal, now: now)
        XCTAssertEqual(try ring(s, .dailyReview).completed, 5)

        // Moving a transaction to another day reopens both days.
        try XCTUnwrap(s.transactions.fetch(id: movable)).transactionDate = at(12, 10, 15)
        try s.context.save()
        XCTAssertEqual(try ring(s, .dailyReview).completed, 3)

        // Deleting it puts today back the way it was reviewed; the 9th still lost a record.
        try s.transactions.delete(id: movable)
        XCTAssertEqual(try ring(s, .dailyReview).completed, 4)
    }

    func testQuickCaptureAddAndUndoUpdateTheRing() throws {
        let s = try makeStore()
        try reviewDays(s, [today])
        XCTAssertEqual(try ring(s, .dailyReview).completed, 1)
        let model = QuickCaptureModel(route: .newOnDay(.expense, today), currencyCode: "USD", saver: s.transactions, calendar: cal, now: now)
        model.load(try QuickCaptureLoader.load(context: s.context), now: now)
        let groceries = try XCTUnwrap(try s.context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.name == "Groceries" }?.id)
        model.press(.digit(7))
        model.selectCategory(groceries)
        model.save(now: now)
        guard case .saved = model.phase else { return XCTFail("not saved: \(model.errorMessage ?? "")") }
        let afterAdd = try ring(s, .dailyReview)
        XCTAssertEqual(afterAdd.completed, 0, "a new transaction on a reviewed day reopens it instead of adding progress")
        XCTAssertEqual(afterAdd.recommendation?.action, .reviewDay(today))

        model.undo(isMatchedToStatement: { _ in false })
        XCTAssertEqual(try ring(s, .dailyReview).completed, 1, "after Undo the day matches its review again")
    }

    func testRecordingTransactionsNeverAddsRingProgress() throws {
        let s = try makeStore()
        try reviewDays(s, [key(12, 6)])
        try seedStatement(s)
        try checkIn(s, month: 202611)
        let before = try snapshot(s)
        for i in 0..<200 {
            try add(s, i % 5 == 0 ? .income : .expense, amount: Int64(100 + i), at: at(12, 6 + i % 5, 8 + i % 12))
        }
        let after = try snapshot(s)
        for kind in TallyRingKind.allCases {
            XCTAssertLessThanOrEqual(try XCTUnwrap(after.ring(kind)).completed, try XCTUnwrap(before.ring(kind)).completed,
                                     "\(kind): recording or spending more never fills a ring")
        }
        XCTAssertEqual(after.ring(.statementReconciliation), before.ring(.statementReconciliation))
        XCTAssertEqual(after.ring(.balanceReview), before.ring(.balanceReview))
    }

    func testWeeklyGoalIsSeparateFromCoverage() throws {
        let s = try makeStore()
        try reviewDays(s, [key(12, 6), key(12, 7), key(12, 8)])
        let withGoal = try ring(s, .dailyReview, goal: 3)
        XCTAssertEqual(withGoal.completed, 3)
        XCTAssertEqual(withGoal.total, 5, "coverage still counts every elapsed day")
        XCTAssertEqual(withGoal.goal?.achieved, true)
        XCTAssertEqual(withGoal.ringFraction, 1)
        XCTAssertEqual(withGoal.coverageFraction, 0.6)
        XCTAssertTrue(withGoal.isComplete)

        let higher = try ring(s, .dailyReview, goal: 7)
        XCTAssertEqual(higher.goal?.remainingNeeded, 4)
        XCTAssertEqual(higher.goal?.remainingDays, 3, "today and the two days still to come")
        XCTAssertEqual(higher.goal?.canStillBeMet, false)
        XCTAssertFalse(higher.isComplete)

        let none = try ring(s, .dailyReview, goal: nil)
        XCTAssertNil(none.goal)
        XCTAssertEqual(none.ringFraction, 0.6)
    }

    func testTravellingKeepsReviewedDaysCounted() throws {
        let s = try makeStore()
        try reviewDays(s, weekSoFar)
        try add(s, at: at(12, 8, 22))   // 10 PM in Chicago is the next morning in Tokyo
        try s.reviews.confirm(.allRecorded, day: key(12, 8), today: today, calendar: cal, now: now)
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let daily = try XCTUnwrap(try snapshot(s, calendar: tokyo).ring(.dailyReview))
        XCTAssertEqual(daily.total, 6, "it's already Friday in Tokyo")
        XCTAssertEqual(daily.completed, 5, "days reviewed in Chicago stay reviewed")
    }

    func testDaylightSavingWeek() throws {
        let s = try makeStore()
        try add(s, at: at(11, 1, 0))
        try add(s, at: at(11, 1, 23))
        let wednesday = at(11, 4, 21)
        try s.reviews.confirm(.allRecorded, day: key(11, 1), today: key(11, 4), calendar: cal, now: wednesday)
        let daily = try XCTUnwrap(try snapshot(s, now: wednesday).ring(.dailyReview))
        XCTAssertEqual(daily.period.start, key(11, 1))
        XCTAssertEqual(daily.period.end, key(11, 7))
        XCTAssertEqual(daily.completed, 1)
        XCTAssertEqual(daily.total, 4)
    }

    // MARK: Statements ring

    func testReconciledStatementFromTheStore() throws {
        let s = try makeStore()
        let seed = try seedStatement(s)
        XCTAssertEqual(try s.statements.balanceReport(statementId: seed.statement).verdict, .verified)
        let r = try ring(s, .statementReconciliation)
        XCTAssertEqual(r.availability, .measured)
        XCTAssertEqual(r.completed, 1)
        XCTAssertEqual(r.total, 1)
        XCTAssertEqual(r.summary, "1 of 1 reconciled")
        XCTAssertNil(r.recommendation)
        XCTAssertTrue(r.isComplete)
    }

    func testLineTurnedIntoATransactionCountsAsConfirmed() throws {
        let s = try makeStore()
        try seedStatement(s, status: .created)
        XCTAssertEqual(try ring(s, .statementReconciliation).completed, 1)
    }

    func testOpenLinesKeepAStatementOpenWhateverItsStoredStatusSays() throws {
        let s = try makeStore()
        let seed = try seedStatement(s, status: .unmatched)
        let stored = try XCTUnwrap(try s.statements.fetchStatement(id: seed.statement))
        stored.reconciliationStatus = .reconciled
        try s.context.save()
        let r = try ring(s, .statementReconciliation)
        XCTAssertEqual(r.completed, 0)
        XCTAssertEqual(r.recommendation?.action, .openStatement(seed.statement))
        XCTAssertEqual(r.recommendation?.title, "Review 1 statement line")
        let rows = TallyRingsLoader.statementStatuses(try input(s))
        XCTAssertEqual(rows.map(\.status), [.linesOpen(1)])
    }

    func testAllLinesSkippedIsNotReconciled() throws {
        let s = try makeStore()
        try seedStatement(s, status: .skipped)
        let r = try ring(s, .statementReconciliation)
        XCTAssertEqual(r.completed, 0)
        XCTAssertEqual(TallyRingsLoader.statementStatuses(try input(s)).map(\.status), [.nothingConfirmed])
    }

    func testDeletedMatchedTransactionBreaksReconciliation() throws {
        let s = try makeStore()
        let seed = try seedStatement(s)
        XCTAssertEqual(try ring(s, .statementReconciliation).completed, 1)
        try s.transactions.delete(id: seed.transaction)
        let r = try ring(s, .statementReconciliation)
        XCTAssertEqual(r.completed, 0)
        XCTAssertEqual(r.recommendation?.title, "Re-check deleted matches")
        XCTAssertEqual(TallyRingsLoader.statementStatuses(try input(s)).map(\.status), [.missingTransactions(1)])
    }

    func testMissingBalancesOrUnreadLinesAreNotProven() throws {
        let s = try makeStore()
        try seedStatement(s, opening: nil)
        try seedStatement(s, end: at(11, 1), unread: 2)
        let rows = TallyRingsLoader.statementStatuses(try input(s))
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].status, .balanceNotProven("The statement doesn't show both an opening and a closing balance."))
        XCTAssertEqual(rows[1].status, .balanceNotProven("Some lines couldn't be read, so the document may be incomplete."))
        XCTAssertEqual(try ring(s, .statementReconciliation).completed, 0)
    }

    func testBalanceDifferenceIsNotReconciled() throws {
        let s = try makeStore()
        try seedStatement(s, closing: 9_000)
        let r = try ring(s, .statementReconciliation)
        XCTAssertEqual(r.completed, 0)
        XCTAssertEqual(r.recommendation?.title, "Look at a balance difference")
    }

    func testPartialReconciliationAcrossStatements() throws {
        let s = try makeStore()
        try seedStatement(s, end: at(12, 1))
        try seedStatement(s, end: at(11, 1))
        try seedStatement(s, end: at(10, 1), status: .unmatched)
        let r = try ring(s, .statementReconciliation)
        XCTAssertEqual(r.completed, 2)
        XCTAssertEqual(r.total, 3)
        XCTAssertEqual(r.summary, "2 of 3 reconciled")
    }

    func testOnlyOldStatementsAreNotMeasured() throws {
        let s = try makeStore()
        try seedStatement(s, end: at(8, 1))
        let r = try ring(s, .statementReconciliation)
        XCTAssertEqual(r.availability, .notApplicable("No statements from the last 90 days."))
        XCTAssertEqual(r.recommendation?.action, .importStatement)
        XCTAssertNil(r.ringFraction)
    }

    func testStatementWithoutAPeriodUsesItsImportDate() throws {
        let s = try makeStore()
        try seedStatement(s, end: at(12, 3), withPeriodEnd: false)
        XCTAssertEqual(try input(s).statements.first?.balanceDay, key(12, 3))
        XCTAssertEqual(try ring(s, .statementReconciliation).completed, 1)
    }

    // MARK: Balance ring

    func testThisMonthsCheckInCompletesTheBalanceRing() throws {
        let s = try makeStore()
        try checkIn(s, month: 202612)
        let r = try ring(s, .balanceReview)
        XCTAssertEqual(r.availability, .measured)
        XCTAssertEqual(r.summary, "Done this month")
        XCTAssertTrue(r.isComplete)
        XCTAssertTrue(r.evidence.contains { $0.label == "Source" && $0.value == "Monthly check-in (entered by you)" })
    }

    func testLastMonthsCheckInIsDueAgain() throws {
        let s = try makeStore()
        try checkIn(s, month: 202611, recordedAt: at(11, 2))
        let r = try ring(s, .balanceReview)
        XCTAssertEqual(r.summary, "Due this month")
        XCTAssertEqual(r.recommendation?.action, .recordBalanceCheckIn)
        XCTAssertTrue(r.evidence.contains { $0.label == "USD check-in" && $0.value == "Last: November 2026" })
    }

    func testCheckInsPerCurrencyAndNoAmountsShown() throws {
        let s = try makeStore()
        try checkIn(s, month: 202612, currency: "USD")
        try checkIn(s, month: 202611, currency: "EUR")
        let r = try ring(s, .balanceReview)
        XCTAssertEqual(r.completed, 1)
        XCTAssertEqual(r.total, 2)
        XCTAssertEqual(r.summary, "1 of 2 currencies")
        let text = ([r.summary, r.explanation, r.recommendation?.detail ?? ""] + r.evidence.map { $0.label + $0.value }).joined()
        for amount in ["432", "12,345", "12345", "987"] {
            XCTAssertFalse(text.contains(amount), "the balance r never shows check-in amounts")
        }
    }

    // MARK: Backup, schema, Confidence

    func testRestoredReviewsCountTowardTheRingAndTheGoalIsNotBackedUp() throws {
        let s = try makeStore()
        let backup = BackupService(context: s.context, storage: storage())
        try reviewDays(s, [key(12, 8), key(12, 9), today])
        let encoded = try BackupService.encode(try backup.makePayload(now: now))
        let json = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(json.contains(TallyRingsPreferences.weeklyGoalKey), "the weekly goal is a device preference, not backed up")
        XCTAssertFalse(json.contains("tallyRings"), "nothing about rings is stored or exported")
        XCTAssertFalse(json.localizedCaseInsensitiveContains("weeklyGoal"))

        try backup.deleteAllData()
        XCTAssertEqual(try ring(s, .dailyReview).availability, .awaiting("Review a day to start this ring."))

        _ = try backup.restore(try BackupService.decode(encoded))
        let daily = try ring(s, .dailyReview)
        XCTAssertEqual(daily.completed, 3)
        XCTAssertEqual(daily.total, 3, "counting starts from the first restored review")
    }

    /// Rings added nothing to the schema in Phase 4 (8.0.0, 21 models). Phase 5's approved 9.0.0 adds
    /// only `InboxDraft` and Phase 7's approved 10.0.0 only `TallyAchievementRecord`, so the current
    /// schema has 23 models and still no ring model.
    func testRingsAddNoStoredModels() {
        XCTAssertEqual(TallySeamSchemaV8.models.count, 21)
        XCTAssertEqual(ObjectIdentifier(TallySeamCurrentSchema.self), ObjectIdentifier(TallySeamSchemaV10.self))
        XCTAssertEqual(TallySeamCurrentSchema.versionIdentifier, Schema.Version(10, 0, 0))
        let names = TallySeamCurrentSchema.models.map { String(describing: $0) }
        XCTAssertEqual(names.count, 23)
        XCTAssertEqual(Set(names).subtracting(TallySeamSchemaV8.models.map { String(describing: $0) }), ["InboxDraft", "TallyAchievementRecord"])
        // By word, not by letters: "RecurringBill" contains the letters "ring".
        XCTAssertFalse(names.contains { $0.hasPrefix("Ring") || $0.hasPrefix("TallyRing") || $0.hasSuffix("Ring") || $0.contains("RingProgress") },
                       "rings are derived, never stored")
    }

    func testRingsDoNotChangeTallyConfidence() throws {
        let s = try makeStore()
        try seedStatement(s)
        try add(s, at: at(12, 4))
        let period = cal.monthRange(containing: now)
        func report() throws -> TallyConfidenceReport {
            TallyConfidenceService().evaluate(try TallyConfidenceLoader.input(context: s.context, period: period, today: now, calendar: cal,
                                                                              currencyCode: "USD"))
        }
        func lineStatuses() throws -> [String] { try s.context.fetch(FetchDescriptor<StatementTransaction>()).map(\.statusRaw).sorted() }
        let before = try report()
        let linesBefore = try lineStatuses()
        try s.reviews.confirm(.noActivity, day: key(12, 9), today: today, calendar: cal, now: now)
        try checkIn(s, month: 202612)
        _ = try snapshot(s, goal: 5)
        var after = try report()
        XCTAssertEqual(after.balances.latestCheckIn, at(12, 2), "the detail screen lists the latest check-in")
        after.balances.latestCheckIn = before.balances.latestCheckIn
        XCTAssertEqual(after, before, "reviews, check-ins and rings never feed the Confidence formula")
        XCTAssertEqual(try lineStatuses(), linesBefore, "a ring never confirms, verifies or changes a statement line")
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<ReconciliationMatch>()), 0)
    }

    // MARK: Cached model

    func testModelRecalculatesOnlyWhenItsKeyChangesAndMarksCompletion() throws {
        let s = try makeStore()
        try reviewDays(s, [key(12, 9)])
        let model = TallyRingsModel()
        var loads = 0
        func modelKey(_ generation: Int) -> TallyRingsModel.Key {
            TallyRingsModel.Key(generation: generation, day: today, transactionCount: 0, weeklyGoal: nil, firstWeekday: 1, preferredCurrency: "USD")
        }
        let make: () -> TallyRingsInput? = { loads += 1; return try? self.input(s) }
        model.refresh(key: modelKey(0), makeInput: make)
        XCTAssertEqual(model.snapshot?.ring(.dailyReview)?.completed, 1)
        XCTAssertEqual(model.milestoneCount, 0)
        model.refresh(key: modelKey(0), makeInput: make)
        XCTAssertEqual(loads, 1, "a redraw with the same key doesn't reload")

        try reviewDays(s, [today])
        model.refresh(key: modelKey(1), makeInput: make)
        XCTAssertEqual(loads, 2)
        XCTAssertEqual(model.snapshot?.ring(.dailyReview)?.isComplete, true)
        XCTAssertEqual(model.milestoneCount, 1)
        XCTAssertEqual(model.lastMilestone, .dailyReview)

        // Reopening takes nothing away and triggers nothing; finishing the day again is one new transition.
        try add(s, at: at(12, 10, 20))
        model.refresh(key: modelKey(2), makeInput: make)
        XCTAssertEqual(model.snapshot?.ring(.dailyReview)?.isComplete, false)
        XCTAssertEqual(model.milestoneCount, 1)
        try s.reviews.confirm(.allRecorded, day: today, today: today, calendar: cal, now: now.addingTimeInterval(60))
        model.refresh(key: modelKey(3), makeInput: make)
        XCTAssertEqual(model.milestoneCount, 2)
        model.refresh(key: modelKey(4), makeInput: make)
        XCTAssertEqual(model.milestoneCount, 2, "staying complete never triggers again")
    }

    func testChangingTheGoalUpdatesAtOnceWithoutAMilestone() throws {
        let s = try makeStore()
        try reviewDays(s, [key(12, 6), key(12, 7), key(12, 8)])
        let model = TallyRingsModel()
        var loads = 0
        let goalKey = TallyRingsModel.Key(generation: 0, day: today, transactionCount: 0, weeklyGoal: 5, firstWeekday: 1, preferredCurrency: "USD")
        model.refresh(key: goalKey) { loads += 1; return try? self.input(s, goal: 5) }
        XCTAssertEqual(model.snapshot?.ring(.dailyReview)?.isComplete, false)

        model.updateGoal(3)
        XCTAssertEqual(model.snapshot?.ring(.dailyReview)?.goal?.target, 3)
        XCTAssertEqual(model.snapshot?.ring(.dailyReview)?.isComplete, true)
        XCTAssertEqual(model.milestoneCount, 0, "lowering a goal is not an achievement")

        // Home then refreshes with the new goal in its key: nothing is reloaded or celebrated.
        var lowered = goalKey
        lowered.weeklyGoal = 3
        model.refresh(key: lowered) { loads += 1; return try? self.input(s, goal: 3) }
        XCTAssertEqual(loads, 1)
        XCTAssertEqual(model.milestoneCount, 0)
        XCTAssertNil(TallyRingsPreferences.goal(fromStored: 0))
        XCTAssertEqual(TallyRingsPreferences.goal(fromStored: 9), TallyRingsConfig.defaultWeeklyGoal)
        XCTAssertEqual(TallyRingsPreferences.goal(fromStored: nil), TallyRingsConfig.defaultWeeklyGoal)
    }

    // MARK: Large histories

    func testRingsWithLargeHistories() throws {
        for size in [1_000, 10_000, 50_000] {
            let s = try makeStore()
            var ids: [UUID] = []
            ids.reserveCapacity(size)
            for i in 0..<size {
                let minutesBack = (i * 37) % (730 * 1_440)
                let r = TransactionRecord(transactionDate: now.addingTimeInterval(-Double(minutesBack + 1_440 * 6) * 60),
                                          amountMinorUnits: Int64(100 + i % 9_000), currencyCode: "USD", title: "Synthetic \(i % 50)",
                                          transactionType: i % 9 == 0 ? .income : .expense)
                s.context.insert(MoneyTransaction(record: r))
                ids.append(r.id)
            }
            try s.context.save()
            try reviewDays(s, weekSoFar)
            // Twelve monthly statements of 40 lines each; three fall within the 90-day window.
            for month in 0..<12 {
                let end = cal.date(byAdding: .month, value: -month, to: at(12, 1))!
                let session = ImportSession(startedAt: end)
                s.context.insert(session)
                let statement = ImportedStatement(sessionId: session.id, accountId: UUID(), originalFilename: "synthetic.pdf",
                                                  fingerprint: UUID().uuidString, documentKind: .bankStatement, currencyCode: "USD", importedAt: end)
                statement.periodEnd = end
                statement.openingBalance = 1_000_000
                statement.closingBalance = 960_000
                s.context.insert(statement)
                for n in 0..<40 {
                    let line = StatementTransaction(statementId: statement.id, line: ParsedStatementLine(
                        page: 1, line: n + 1, transactionDate: end, description: "SYNTHETIC \(n)", amountMinorUnits: 1_000,
                        direction: .moneyOut, kind: .purchase, isPending: false, confidence: .high), currencyCode: "USD")
                    if n < 30 {
                        line.status = .matched
                        line.matchedTransactionId = ids[(month * 40 + n) % ids.count]
                    } else {
                        line.status = .skipped
                    }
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
            let snap = try snapshot(s, goal: 5)
            let seconds = Date().timeIntervalSince(start)
            XCTAssertEqual(snap.ring(.dailyReview)?.completed, 5)
            XCTAssertEqual(snap.ring(.statementReconciliation)?.total, 3)
            XCTAssertEqual(snap.ring(.statementReconciliation)?.completed, 3)
            XCTAssertEqual(snap.ring(.balanceReview)?.summary, "Done this month")
            print("TallyRingsPerf size=\(size) snapshot=\(String(format: "%.4f", seconds))s")
        }
    }
}
