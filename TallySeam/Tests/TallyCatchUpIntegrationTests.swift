import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Momentum Phase 6 (Tally Catch-Up) against a real SwiftData store: the tracking start for new,
/// returning and importing users; days reopened by adds, moves and Quick Capture; sessions that
/// survive a restart and never mark a day reviewed; Start Fresh; inbox items by their own date;
/// statement-assisted catch-up; failed files and duplicates counted once; currencies, transfers,
/// refunds and card repayments; time zones, daylight saving and midnight; backup, restore and
/// Delete All Data; the 7.0.0 → 9.0.0 migration; Tally Confidence, Daily and Rings; attribution;
/// and timing with large synthetic histories. Synthetic data only.
@MainActor
final class TallyCatchUpIntegrationTests: XCTestCase {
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
    private func range(_ a: DayKey, _ b: DayKey) -> CatchUpRange { CatchUpRange(first: a, last: b)! }
    /// Thursday 10 December 2026.
    private var today: DayKey { key(12, 10) }
    /// 9 PM on 10 December, Chicago.
    private var now: Date { at(12, 10, 21) }
    /// When the sessions in these tests begin (before any review made during them).
    private var sessionStart: Date { at(12, 10, 9) }

    private struct CatchUpStore {
        var persistence: PersistenceService
        var storage: ReceiptStorageService
        var transactions: TransactionRepository
        var reviews: DailyReviewRepository
        var receipts: ReceiptRepository
        var drafts: InboxDraftRepository
        var statements: StatementRepository
        var backup: BackupService
        var preferences: CatchUpPreferences
        @MainActor var context: ModelContext { persistence.context }
    }

    /// Keep the returned store for the whole test: a context traps once its container is released.
    private func makeStore() throws -> CatchUpStore {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let root = FileManager.default.temporaryDirectory.appending(path: "TallyCatchUp-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(root)
        let storage = ReceiptStorageService(rootURL: root)
        let name = "TallyCatchUpIntegration-\(UUID().uuidString)"
        suites.append(name)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        return CatchUpStore(persistence: p, storage: storage, transactions: TransactionRepository(context: p.context),
                            reviews: DailyReviewRepository(context: p.context), receipts: ReceiptRepository(context: p.context, storage: storage),
                            drafts: InboxDraftRepository(context: p.context), statements: StatementRepository(context: p.context),
                            backup: BackupService(context: p.context, storage: storage), preferences: CatchUpPreferences(defaults: defaults))
    }

    /// A transaction dated `date` and entered at `entered` (the date itself unless given).
    @discardableResult
    private func add(_ s: CatchUpStore, _ type: TransactionType = .expense, amount: Int64 = 1_250, currency: String = "USD", on date: Date,
                     entered: Date? = nil, refund: Bool = false, method: UUID? = nil, destination: UUID? = nil) throws -> UUID {
        let created = entered ?? date
        let r = TransactionRecord(transactionDate: date, createdAt: created, updatedAt: created, amountMinorUnits: amount, currencyCode: currency,
                                  title: "Synthetic", transactionType: type, paymentMethodId: method, isRefund: refund,
                                  transferDestinationPaymentMethodId: destination)
        s.context.insert(MoneyTransaction(record: r))
        try s.context.save()
        return r.id
    }

    /// The user's own confirmation of a day: "Everything is recorded" when it has records, "No
    /// financial activity" when it has none. The test chooses it; TallySeam never does.
    @discardableResult
    private func review(_ s: CatchUpStore, _ day: DayKey, at time: Date? = nil) throws -> DailyReviewRecord {
        let activity = try s.reviews.summary(for: day, today: today, calendar: cal).activity
        return try s.reviews.confirm(activity.isEmpty ? .noActivity : .allRecorded, day: day, today: today, calendar: cal, now: time ?? now)
    }

    private func inbox(_ s: CatchUpStore, documents: [ImportedDocument] = []) throws -> FinancialInboxSnapshot {
        FinancialInboxService.snapshot(try FinancialInboxLoader.input(context: s.context, documents: documents, readingMessage: nil, dismissed: [],
                                                                     statementRepository: s.statements, now: now, calendar: cal))
    }

    private func input(_ s: CatchUpStore, range: CatchUpRange? = nil, inbox: FinancialInboxSnapshot? = nil, now date: Date? = nil,
                       calendar: Calendar? = nil) throws -> CatchUpInput {
        try TallyCatchUpLoader.input(context: s.context, dailyReviews: s.reviews, inbox: inbox, preferences: s.preferences, range: range,
                                     now: date ?? now, calendar: calendar ?? cal, preferredCurrency: "USD")
    }

    private func snapshot(_ s: CatchUpStore, range: CatchUpRange? = nil, inbox: FinancialInboxSnapshot? = nil) throws -> CatchUpSnapshot {
        TallyCatchUpService.snapshot(try input(s, range: range, inbox: inbox))
    }

    private func days(_ s: CatchUpStore, _ r: CatchUpRange) throws -> [CatchUpDay] {
        try TallyCatchUpLoader.days(in: r, dailyReviews: s.reviews, today: today, calendar: cal)
    }

    private func count<T: PersistentModel>(_ s: CatchUpStore, _ type: T.Type) throws -> Int { try s.context.fetchCount(FetchDescriptor<T>()) }

    private func kinds(_ s: CatchUpStore) throws -> [UUID: CategoryKind] { try ReferenceDataRepository(context: s.context).categoryKinds() }

    /// Everything catch-up must never change, in a form that compares.
    private func storeState(_ s: CatchUpStore) throws -> [String] {
        let transactions = try s.context.fetch(FetchDescriptor<MoneyTransaction>())
            .map { "t \($0.id) \($0.transactionDate.timeIntervalSince1970) \($0.amountMinorUnits) \($0.currencyCode) \($0.transactionTypeRaw)" }
        let reviews = try s.reviews.allReviews().map { "r \($0.dayKey) \($0.status) \($0.declaration?.rawValue ?? "-") \($0.revision)" }
        let lines = try s.context.fetch(FetchDescriptor<StatementTransaction>()).map { "l \($0.id) \($0.statusRaw)" }
        let receipts = try count(s, Receipt.self), drafts = try count(s, InboxDraft.self), statements = try count(s, ImportedStatement.self)
        return (transactions + reviews + lines).sorted() + ["receipts \(receipts)", "drafts \(drafts)", "statements \(statements)"]
    }

    /// A returning user: started on 20 November, entered a record and reviewed every day through the
    /// 30th, then took a break. 1–9 December have a record on odd days and no reviews.
    @discardableResult
    private func seedReturningUser(_ s: CatchUpStore) throws -> [DayKey: UUID] {
        var ids: [DayKey: UUID] = [:]
        for day in range(key(11, 20), key(12, 9)).days {
            if day <= key(11, 30) || day.day % 2 == 1 { ids[day] = try add(s, on: day.noon(in: cal)) }
            if day <= key(11, 30) { try review(s, day, at: day.noon(in: cal).addingTimeInterval(8 * 3_600)) }
        }
        return ids
    }

    private func receiptImport(date: Date?) -> ReceiptImport {
        let parsed = ParsedReceipt(merchant: ParsedValue(value: "Synthetic Cafe", confidence: .high),
                                   date: date.map { ParsedValue(value: $0, confidence: .high) },
                                   total: ParsedValue(value: 549, confidence: .high),
                                   currencyCode: ParsedValue(value: "USD", confidence: .high))
        return ReceiptImport(jpegData: Data([0xFF, 0xD8, 0xFF, 0xE0, 0x01, 0x02]), fingerprint: nil,
                             recognizedText: "SYNTHETIC CAFE\nTOTAL 5.49", parsed: parsed)
    }

    private func form(_ amount: String = "5.49", date: Date) -> TransactionDraft {
        var d = TransactionDraft(currencyCode: "USD", date: date)
        d.amountText = amount
        d.merchant = "Synthetic Cafe"
        return d
    }

    /// A saved statement for `period` (nil = unknown), with one line per status dated `lineDate`.
    /// Confirmed lines get a matching transaction.
    @discardableResult
    private func seedStatement(_ s: CatchUpStore, period: (Date, Date)?, lineDate: Date, statuses: [StatementLineStatus]) throws -> (id: UUID, lines: [UUID]) {
        let account = FinancialAccount(institutionName: "Synthetic Bank", nickname: "Synthetic Checking", accountType: .checking,
                                       lastFourDigits: nil, currencyCode: "USD", linkedPaymentMethodId: nil)
        s.context.insert(account)
        let session = ImportSession(startedAt: at(12, 2))
        s.context.insert(session)
        let statement = ImportedStatement(sessionId: session.id, accountId: account.id, originalFilename: "synthetic-statement.pdf",
                                          fingerprint: UUID().uuidString, documentKind: .bankStatement, currencyCode: "USD", importedAt: at(12, 2))
        statement.periodStart = period?.0
        statement.periodEnd = period?.1
        statement.openingBalance = 10_000
        statement.closingBalance = 10_000 - Int64(statuses.count) * 100
        s.context.insert(statement)
        var lines: [UUID] = []
        for (i, status) in statuses.enumerated() {
            let line = StatementTransaction(statementId: statement.id, line: ParsedStatementLine(
                page: 1, line: i + 1, transactionDate: lineDate, description: "SYNTHETIC SHOP", amountMinorUnits: 100,
                direction: .moneyOut, kind: .purchase, isPending: false, confidence: .high), currencyCode: "USD")
            line.status = status
            if status == .matched || status == .created {
                line.matchedTransactionId = try add(s, amount: 100, on: lineDate, entered: at(12, 2))
            }
            s.context.insert(line)
            lines.append(line.id)
        }
        try s.context.save()
        return (id: statement.id, lines: lines)
    }

    // MARK: Opening catch-up

    func testEmptyStoreHasNothingToCatchUpOn() throws {
        let s = try makeStore()
        let snap = try snapshot(s, inbox: try inbox(s))
        XCTAssertNil(snap.trackingStart)
        XCTAssertNil(snap.range)
        XCTAssertTrue(snap.days.isEmpty)
        XCTAssertFalse(snap.hasWork)
        XCTAssertEqual(snap.headline, "Nothing is waiting")
        XCTAssertNil(TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: false, postponedUntil: nil, session: nil))
        XCTAssertNil(s.preferences.session(today: today, now: now))
    }

    func testReadingCatchUpNeverWritesAnything() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        _ = try s.receipts.savePending(receiptImport(date: at(12, 8)), now: now)
        try s.drafts.saveDraft(form(date: at(12, 7)), replacing: nil, now: now)
        try seedStatement(s, period: (at(12, 1), at(12, 8)), lineDate: at(12, 4, 10), statuses: [.matched, .unmatched])
        s.context.processPendingChanges()
        XCTAssertFalse(s.context.hasChanges)
        let before = try storeState(s)
        let r = range(key(11, 20), key(12, 9))
        for _ in 0..<3 {
            let box = try inbox(s)
            let i = try input(s, range: r, inbox: box)
            let snap = TallyCatchUpService.snapshot(i)
            _ = TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: i.hasReviewHistory, postponedUntil: nil, session: nil)
            _ = try TallyCatchUpLoader.statementCoverage(context: s.context, statements: i.statements, range: r, calendar: cal)
            let base = try TallyCatchUpLoader.baseline(sessionId: UUID(), context: s.context, inbox: box, range: r, dailyReviews: s.reviews,
                                                       startedAt: sessionStart, calendar: cal)
            _ = try TallyCatchUpLoader.attribution(context: s.context, baseline: base, finishedDrafts: s.drafts.finishedDrafts, since: sessionStart)
            _ = try TallyCatchUpLoader.recordsAdded(context: s.context, since: sessionStart, range: r, calendar: cal)
        }
        XCTAssertFalse(s.context.hasChanges, "reading catch-up leaves nothing to save")
        XCTAssertEqual(try storeState(s), before)
        XCTAssertNil(s.preferences.session(today: today, now: now), "looking doesn't start a session")
    }

    // MARK: Tracking start

    func testNewUserWithRecordsButNoReviewsIsNotNudged() throws {
        let s = try makeStore()
        for d in 1...9 { try add(s, on: at(12, d)) }
        let i = try input(s)
        let snap = TallyCatchUpService.snapshot(i)
        XCTAssertEqual(snap.trackingStart, CatchUpTrackingStart(day: key(12, 1), source: .firstRecord))
        XCTAssertEqual(snap.range, range(key(12, 1), key(12, 9)), "never before the start, and never today")
        XCTAssertEqual(snap.toReviewDays, 9, "the days are there to review if the user wants to")
        XCTAssertFalse(i.hasReviewHistory)
        XCTAssertNil(TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: i.hasReviewHistory, postponedUntil: nil, session: nil),
                     "someone who doesn't use Daily Tally isn't told they are behind")
    }

    func testOlderRecordsImportedLaterCreateNoBacklog() throws {
        let s = try makeStore()
        try add(s, on: at(12, 1, 9))
        try review(s, key(12, 1), at: at(12, 1, 21))
        // Two years of older records, imported on 5 December.
        let imported = (0..<730).map { i in
            TransactionRecord(transactionDate: cal.date(byAdding: .day, value: -(i + 10), to: at(12, 1))!, createdAt: at(12, 5, 10),
                              updatedAt: at(12, 5, 10), amountMinorUnits: 500, title: "Synthetic", transactionType: .expense)
        }
        XCTAssertEqual(try s.transactions.insertImported(imported), 730)
        let snap = try snapshot(s)
        XCTAssertEqual(snap.trackingStart?.day, key(12, 1), "counted from when the user began, not the oldest imported date")
        XCTAssertEqual(snap.range, range(key(12, 1), key(12, 9)))
        XCTAssertEqual(snap.toReviewDays, 8, "2–9 December, not hundreds of imported days")
        XCTAssertEqual(snap.reviewedDays, 1)

        // A restored backup can carry an old entry time; Home still looks back 30 days at most.
        try add(s, on: at(1, 5, year: 2025), entered: at(1, 5, year: 2025))
        let restored = try snapshot(s)
        XCTAssertEqual(restored.trackingStart?.day, key(1, 5, year: 2025))
        XCTAssertEqual(restored.range, range(key(11, 10), key(12, 9)))
        XCTAssertEqual(restored.openDays, 29, "30 days less the one reviewed")
    }

    func testReturningUserGetsOneCalmSuggestion() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let i = try input(s)
        let snap = TallyCatchUpService.snapshot(i)
        XCTAssertEqual(snap.trackingStart?.day, key(11, 20))
        XCTAssertEqual(snap.range, range(key(11, 20), key(12, 9)))
        XCTAssertEqual(snap.reviewedDays, 11)
        XCTAssertEqual(snap.toReviewDays, 9)
        XCTAssertEqual(snap.lookAgainDays, 0)
        XCTAssertEqual(snap.stretches.map(\.range), [range(key(12, 1), key(12, 9))])
        XCTAssertEqual(snap.recommendations.map(\.action), [.reviewDays(range(key(12, 1), key(12, 9))), .importStatement])
        XCTAssertEqual(snap.message, "You have 9 days that could use a review. Let's make catching up simple.")
        let home = try XCTUnwrap(TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: i.hasReviewHistory, postponedUntil: nil, session: nil))
        XCTAssertEqual(home.kind, .start)
        XCTAssertEqual(home.title, "Ready to catch up?")
        XCTAssertEqual(home.detail, "9 days to look at")
    }

    // MARK: Days

    func testDeclarationsFollowDailyTallyRules() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        try add(s, .income, amount: 300_000, on: at(12, 6, 9))
        let records = try count(s, MoneyTransaction.self)
        try s.reviews.confirm(.allRecorded, day: key(12, 3), today: today, calendar: cal, now: now)
        try s.reviews.confirm(.noActivity, day: key(12, 4), today: today, calendar: cal, now: now)
        try s.reviews.confirm(.noSpending, day: key(12, 6), today: today, calendar: cal, now: now)
        try s.reviews.markStarted(day: key(12, 8), today: today, calendar: cal, now: now)
        XCTAssertThrowsError(try s.reviews.confirm(.noSpending, day: key(12, 5), today: today, calendar: cal, now: now),
                             "a day with spending can't be declared as no spending")
        XCTAssertThrowsError(try s.reviews.confirm(.noActivity, day: key(12, 7), today: today, calendar: cal, now: now))
        let snap = try snapshot(s, range: range(key(12, 1), key(12, 9)))
        XCTAssertEqual(snap.reviewedDays, 3)
        XCTAssertEqual(snap.toReviewDays, 6)
        XCTAssertEqual(snap.startedDays, 1, "a day set aside with Review Later is still open")
        XCTAssertFalse(snap.openDayKeys.contains(key(12, 3)))
        XCTAssertTrue(snap.openDayKeys.contains(key(12, 8)))
        XCTAssertEqual(try count(s, MoneyTransaction.self), records, "no declaration creates a transaction")
    }

    func testChangesAfterAReviewReopenDaysAndTheyComeFirst() throws {
        let s = try makeStore()
        let ids = try seedReturningUser(s)
        try add(s, on: at(11, 25, 18), entered: now)
        let moving = try XCTUnwrap(try s.transactions.fetch(id: try XCTUnwrap(ids[key(11, 22)])))
        moving.transactionDate = at(12, 2, 15)
        try s.context.save()
        let window = range(key(11, 20), key(12, 9))
        let snap = try snapshot(s, range: window)
        XCTAssertEqual(snap.lookAgainDays, 2)
        XCTAssertEqual(snap.days.first { $0.day == key(11, 22) }?.state, .needsAnotherReview(.allRecorded, .removed(1)))
        XCTAssertEqual(snap.days.first { $0.day == key(11, 25) }?.state, .needsAnotherReview(.allRecorded, .added(1)))
        XCTAssertEqual(snap.days.first { $0.day == key(12, 2) }?.recordCount, 1, "the moved record belongs to its new day")
        XCTAssertEqual(snap.recommendations.first?.action, .reviewDays(range(key(11, 22), key(11, 25))), "changed days come first")
        XCTAssertEqual(snap.tasks.first { $0.kind == .daysToLookAgain }?.count, 2)
        XCTAssertEqual(snap.tasks.first { $0.kind == .daysToReview }?.count, 9, "each day is counted once")
        XCTAssertEqual(try s.reviews.review(for: key(11, 22))?.declaration, .allRecorded, "the earlier review is kept")
        try review(s, key(11, 22))
        XCTAssertEqual(try snapshot(s, range: window).lookAgainDays, 1)
    }

    func testQuickCaptureForAPastDayDuringASession() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let r = range(key(12, 3), key(12, 9))
        let controller = CatchUpSessionController(preferences: s.preferences)
        controller.start(range: r, days: try days(s, r), baseline: nil, now: sessionStart)
        try review(s, key(12, 3), at: sessionStart.addingTimeInterval(60))
        let groceries = try XCTUnwrap(try s.context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.name == "Groceries" }?.id)
        let addAt = sessionStart.addingTimeInterval(120)

        // Add Missing Transaction on 4 December, an empty day.
        let model = QuickCaptureModel(route: .newOnDay(.expense, key(12, 4)), currencyCode: "USD", saver: s.transactions, calendar: cal, now: addAt)
        model.load(try QuickCaptureLoader.load(context: s.context), now: addAt)
        model.press(.digit(4))
        model.press(.digit(2))
        model.selectCategory(groceries)
        model.save(now: addAt)
        guard case .saved(let saved) = model.phase else { return XCTFail("not saved: \(model.errorMessage ?? "")") }
        XCTAssertEqual(DayKey(saved.transactionDate, calendar: cal), key(12, 4), "saved on the day being reviewed, not today")
        var current = try days(s, r)
        XCTAssertEqual(current.first { $0.day == key(12, 4) }?.recordCount, 1)
        XCTAssertEqual(current.first { $0.day == key(12, 4) }?.state, .notReviewed, "adding a record doesn't review the day")
        XCTAssertEqual(try TallyCatchUpLoader.recordsAdded(context: s.context, since: sessionStart, range: r, calendar: cal), 1)
        model.undo { _ in false }
        current = try days(s, r)
        XCTAssertEqual(current.first { $0.day == key(12, 4) }?.recordCount, 0)
        XCTAssertEqual(try TallyCatchUpLoader.recordsAdded(context: s.context, since: sessionStart, range: r, calendar: cal), 0, "undone, so not counted")

        // Adding to a day reviewed in this session reopens it, and progress follows at once.
        let session = try XCTUnwrap(controller.session)
        XCTAssertEqual(TallyCatchUpService.progress(session, days: current).reviewedThisSession, 1)
        let again = QuickCaptureModel(route: .newOnDay(.expense, key(12, 3)), currencyCode: "USD", saver: s.transactions, calendar: cal, now: addAt)
        again.load(try QuickCaptureLoader.load(context: s.context), now: addAt)
        again.press(.digit(7))
        again.selectCategory(groceries)
        again.save(now: addAt)
        let after = TallyCatchUpService.progress(session, days: try days(s, r))
        XCTAssertEqual(after.reviewedThisSession, 0)
        XCTAssertEqual(after.remaining, 7)
        XCTAssertEqual(try count(s, DailyFinancialReview.self), 12, "the review is kept, not removed")
    }

    // MARK: Sessions

    func testSessionSurvivesARestartAndNeverMarksDaysReviewed() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let reviewsBefore = try count(s, DailyFinancialReview.self)
        let r = try XCTUnwrap(TallyCatchUpService.presetRange(days: 7, today: today))
        XCTAssertEqual(r, range(key(12, 3), key(12, 9)))
        let id = UUID()
        let baseline = try TallyCatchUpLoader.baseline(sessionId: id, context: s.context, inbox: try inbox(s), range: r, dailyReviews: s.reviews,
                                                       startedAt: sessionStart, calendar: cal)
        XCTAssertEqual(baseline.daysAway, 10, "last review on 30 November, session on 10 December")

        s.preferences.postpone(until: today.adding(days: 1))
        let controller = CatchUpSessionController(preferences: s.preferences)
        controller.start(range: r, days: try days(s, r), baseline: baseline, now: sessionStart, id: id)
        XCTAssertNil(s.preferences.postponedUntil, "starting a session is a fresh choice to catch up")
        XCTAssertEqual(controller.baseline, baseline)
        XCTAssertEqual(controller.session?.currentDay, key(12, 3))
        XCTAssertEqual(try count(s, DailyFinancialReview.self), reviewsBefore, "starting marks nothing reviewed")

        try review(s, key(12, 3), at: sessionStart.addingTimeInterval(60))
        controller.next(days: try days(s, r))
        XCTAssertEqual(controller.session?.currentDay, key(12, 4))
        controller.skip(key(12, 4), days: try days(s, r))
        XCTAssertEqual(controller.session?.currentDay, key(12, 5))
        XCTAssertEqual(try days(s, r).first { $0.day == key(12, 4) }?.state, .notReviewed, "skipping leaves the day open")
        controller.pause(now: sessionStart.addingTimeInterval(300))

        // TallySeam closes and opens again: the session comes back; the in-memory baseline doesn't.
        let reopened = CatchUpSessionController(preferences: s.preferences)
        reopened.load(today: today, now: now)
        let session = try XCTUnwrap(reopened.session)
        XCTAssertEqual(session.id, id)
        XCTAssertEqual(session.currentDay, key(12, 5))
        XCTAssertEqual(session.skipped, [key(12, 4)])
        XCTAssertNotNil(session.pausedAt)
        XCTAssertNil(reopened.baseline, "what was waiting at the start isn't guessed after a restart")
        XCTAssertEqual(TallyCatchUpService.progress(session, days: try days(s, r)),
                       CatchUpSessionProgress(selectedDays: 7, reviewedThisSession: 1, reviewedEarlier: 0, skipped: 1, remaining: 5))

        let home = TallyCatchUpModel()
        home.refresh(key: TallyCatchUpModel.Key(generation: 1, day: today, inbox: 0, preferences: s.preferences.version), session: session,
                     postponedUntil: s.preferences.postponedUntil, makeInput: { try? self.input(s) }, sessionDays: { try? self.days(s, $0.range) })
        XCTAssertEqual(home.suggestion?.kind, .resume)
        XCTAssertEqual(home.suggestion?.detail, "6 days left")

        reopened.resume()
        XCTAssertNil(reopened.session?.pausedAt)
        for d in [key(12, 5), key(12, 6), key(12, 7), key(12, 8), key(12, 9)] {
            reopened.select(d)
            try review(s, d, at: sessionStart.addingTimeInterval(600))
        }
        XCTAssertTrue(TallyCatchUpService.progress(try XCTUnwrap(reopened.session), days: try days(s, r)).isFinished)
        let partial = TallyCatchUpService.completion(session: try XCTUnwrap(reopened.session), days: try days(s, r), recordsAdded: 0,
                                                     attribution: nil, remainingTasks: [])
        XCTAssertEqual(partial.daysReviewed, 6)
        XCTAssertEqual(partial.skippedDays, 1)
        XCTAssertFalse(partial.isFullyReviewed, "the skipped day is still there")

        reopened.clearSkipped(days: try days(s, r))
        XCTAssertEqual(reopened.session?.currentDay, key(12, 4))
        try review(s, key(12, 4), at: sessionStart.addingTimeInterval(900))
        let full = TallyCatchUpService.completion(session: try XCTUnwrap(reopened.session), days: try days(s, r), recordsAdded: 0,
                                                  attribution: nil, remainingTasks: [])
        XCTAssertEqual(full.daysReviewed, 7)
        XCTAssertTrue(full.isFullyReviewed)
        XCTAssertEqual(full.recordsLookedOver, 4, "the records on 3, 5, 7 and 9 December")
        reopened.end()
        XCTAssertNil(s.preferences.session(today: today, now: now))
        XCTAssertEqual(try count(s, DailyFinancialReview.self), reviewsBefore + 7, "ending keeps every review made")
    }

    func testSessionControlsNeverChangeRecordsAndDamagedStateIsDropped() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let before = try storeState(s)
        let r = range(key(12, 3), key(12, 9))
        let c = CatchUpSessionController(preferences: s.preferences)
        c.start(range: r, days: try days(s, r), baseline: nil, now: sessionStart)
        c.select(key(12, 6))
        c.skip(key(12, 6), days: try days(s, r))
        c.next(days: try days(s, r))
        c.pause(now: now)
        c.resume()
        c.clearSkipped(days: try days(s, r))
        c.end()
        c.start(range: r, days: try days(s, r), baseline: nil, now: sessionStart)
        c.startFresh(today: today)
        c.reset()
        XCTAssertEqual(try storeState(s), before, "session controls only move between days")

        s.preferences.defaults.set(Data("not json".utf8), forKey: CatchUpPreferences.sessionKey)
        XCTAssertNil(s.preferences.session(today: today, now: now))
        XCTAssertNil(s.preferences.defaults.data(forKey: CatchUpPreferences.sessionKey), "a damaged session is removed")
        s.preferences.save(CatchUpSession(range: range(key(12, 20), key(12, 25)), currentDay: key(12, 20), startedAt: sessionStart))
        XCTAssertNil(s.preferences.session(today: today, now: now), "a range in the future is refused")
        XCTAssertEqual(try storeState(s), before)

        // Only days and times are kept: no amounts, names or records.
        c.start(range: r, days: try days(s, r), baseline: nil, now: sessionStart)
        let data = try XCTUnwrap(s.preferences.defaults.data(forKey: CatchUpPreferences.sessionKey))
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertTrue(Set(object.keys).isSubset(of: ["id", "range", "currentDay", "skipped", "startedAt", "pausedAt"]))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("Synthetic"))
        let written = s.preferences.defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("catchUp") }
        XCTAssertEqual(Set(written), [CatchUpPreferences.sessionKey])
    }

    func testStartFreshKeepsEverythingAndOnlyMovesTheStart() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let before = try storeState(s)
        let controller = CatchUpSessionController(preferences: s.preferences)
        let r = range(key(12, 3), key(12, 9))
        controller.start(range: r, days: try days(s, r), baseline: nil, now: sessionStart)
        controller.startFresh(today: today)
        XCTAssertNil(controller.session)
        XCTAssertNil(s.preferences.session(today: today, now: now))
        XCTAssertEqual(s.preferences.chosenStartDay, today)
        XCTAssertEqual(try storeState(s), before, "nothing is deleted and no day is marked reviewed")

        let i = try input(s)
        XCTAssertEqual(i.trackingStart, CatchUpTrackingStart(day: today, source: .chosen))
        XCTAssertNil(i.range, "nothing before today is suggested")
        XCTAssertNil(TallyCatchUpService.homeSuggestion(TallyCatchUpService.snapshot(i), hasReviewHistory: i.hasReviewHistory,
                                                        postponedUntil: nil, session: nil))
        // The earlier days are untouched and can still be reviewed on purpose.
        XCTAssertEqual(try snapshot(s, range: range(key(12, 1), key(12, 9))).toReviewDays, 9)
        XCTAssertEqual(try s.reviews.summary(for: key(12, 5), today: today, calendar: cal).state, .notReviewed)
        // Tomorrow, today becomes a day catch-up can look at.
        XCTAssertEqual(try input(s, now: at(12, 11, 21)).range, range(today, today))
        s.preferences.setChosenStartDay(nil)
        XCTAssertEqual(try input(s).trackingStart?.day, key(11, 20), "Use Automatic Start goes back to the first review")
    }

    func testYearLongRangeIsReadInBatches() throws {
        let s = try makeStore()
        try add(s, on: at(12, 15, 12, year: 2025))
        try add(s, on: at(6, 30, 23, 30))
        try review(s, key(3, 1))
        let r = try XCTUnwrap(TallyCatchUpService.presetRange(days: 365, today: today))
        XCTAssertEqual(r.dayCount, 365)
        XCTAssertEqual(TallyCatchUpService.presetRange(days: 400, today: today)?.dayCount, 365, "a year at most")
        let all = try days(s, r)
        XCTAssertEqual(all.map(\.day), r.days, "every day once, oldest first, across several bounded reads")
        XCTAssertEqual(all.filter { $0.recordCount > 0 }.map(\.day), [key(12, 15, year: 2025), key(6, 30)])
        XCTAssertEqual(all.filter { $0.state.isReviewed }.map(\.day), [key(3, 1)])
    }

    // MARK: Financial Inbox

    func testInboxItemsAreCountedOnceByTheirOwnDate() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let records = try count(s, MoneyTransaction.self)
        _ = try s.receipts.savePending(receiptImport(date: at(12, 8)), now: now)
        _ = try s.receipts.savePending(receiptImport(date: nil), now: now)
        try s.drafts.saveDraft(form(date: at(12, 7)), replacing: nil, now: now)
        let box = try inbox(s)
        let snap = try snapshot(s, inbox: box)
        XCTAssertEqual(snap.inbox.receipts, 2)
        XCTAssertEqual(snap.inbox.drafts, 1)
        XCTAssertEqual(snap.inbox.byDay, [key(12, 8): 1, key(12, 7): 1])
        XCTAssertEqual(snap.inbox.undated, 1, "a receipt without a date isn't put on the day it was scanned")
        XCTAssertNil(snap.inbox.byDay[today])
        XCTAssertEqual(snap.tasks.first { $0.kind == .receipts }?.count, 2)
        XCTAssertEqual(snap.tasks.first { $0.kind == .drafts }?.count, 1)
        XCTAssertTrue(snap.recommendations.contains { $0.action == .openInbox(.drafts) })
        XCTAssertTrue(snap.recommendations.contains { $0.action == .openInbox(.receipts) })
        XCTAssertEqual(box.items(on: key(12, 8)).count, 1, "the guided day lists the receipt dated that day")
        let home = try XCTUnwrap(TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: true, postponedUntil: nil, session: nil))
        XCTAssertEqual(home.detail, "9 days to look at · 3 inbox items")
        XCTAssertEqual(snap.days.first { $0.day == key(12, 8) }?.recordCount, 0, "a receipt or an unfinished entry is not a record")
        XCTAssertEqual(try count(s, MoneyTransaction.self), records)
    }

    func testFailedFilesAreATaskAndNothingIsSaved() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let failed = ImportedDocument(filename: "unreadable.xlsx", format: .xlsx, byteCount: 0, fingerprint: "", content: .failed("Synthetic reason"))
        let locked = ImportedDocument(filename: "locked.pdf", format: .pdf, byteCount: 10, fingerprint: "lockedprint", content: .needsPassword(Data([1])))
        let snap = try snapshot(s, inbox: try inbox(s, documents: [failed, locked]))
        XCTAssertEqual(snap.inbox.files, 2)
        XCTAssertEqual(snap.tasks.first { $0.kind == .files }?.count, 2)
        XCTAssertEqual(snap.inbox.undated, 2, "a file has no payment date")
        XCTAssertEqual(try count(s, ImportedStatement.self), 0)
        XCTAssertEqual(try count(s, StatementTransaction.self), 0)
    }

    func testDuplicatesAreCountedOnceAndCrossAccountPurchasesAreKept() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        try add(s, amount: 2_500, on: at(12, 8, 9))
        try add(s, amount: 2_500, on: at(12, 8, 18))
        try add(s, amount: 2_500, on: at(12, 6, 9), method: UUID())
        try add(s, amount: 2_500, on: at(12, 6, 18), method: UUID())
        let snap = try snapshot(s, inbox: try inbox(s))
        XCTAssertEqual(snap.inbox.duplicates, 1, "a pair is one item; two different accounts are two payments")
        XCTAssertEqual(snap.inbox.byDay[key(12, 8)], 1)
        XCTAssertNil(snap.inbox.byDay[key(12, 6)])
        XCTAssertEqual(snap.tasks.first { $0.kind == .duplicates }?.count, 1)
        XCTAssertEqual(snap.days.first { $0.day == key(12, 8) }?.recordCount, 2, "both records stay and count on the day")
        XCTAssertEqual(snap.days.first { $0.day == key(12, 6) }?.recordCount, 2)
    }

    // MARK: Statements

    func testStatementAssistedCatchUpUsesOnlySavedStatements() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let saved = try seedStatement(s, period: (at(12, 1), at(12, 8)), lineDate: at(12, 4, 10), statuses: [.matched, .skipped, .unmatched])
        let before = try storeState(s)
        let r = range(key(12, 1), key(12, 9))
        let i = try input(s, range: r, inbox: try inbox(s))
        let snap = TallyCatchUpService.snapshot(i)
        XCTAssertEqual(snap.stretches.map(\.range), [r])
        XCTAssertEqual(snap.inbox.statements, 1)
        XCTAssertEqual(snap.inbox.openStatementLines, 1, "only the undecided line is open")
        XCTAssertTrue(snap.recommendations.contains { $0.action == .openStatement(saved.id) })
        XCTAssertFalse(snap.recommendations.contains { $0.action == .importStatement }, "never suggests importing what is already saved")

        let coverage = try TallyCatchUpLoader.statementCoverage(context: s.context, statements: i.statements, range: r, calendar: cal)
        XCTAssertEqual(coverage.statements.map(\.id), [saved.id])
        let day = try XCTUnwrap(coverage.byDay[key(12, 4)])
        XCTAssertEqual(day.total, 3)
        XCTAssertEqual(day.confirmed, 1)
        XCTAssertEqual(day.skipped, 1)
        XCTAssertEqual(day.open, 1)
        XCTAssertNil(coverage.byDay[key(12, 3)])
        XCTAssertEqual(try s.reviews.summary(for: key(12, 4), today: today, calendar: cal).state, .notReviewed, "a statement never reviews a day")
        XCTAssertEqual(try storeState(s), before, "no match is confirmed and no line is decided")

        // No statement for these dates: importing one is offered, worded as an option.
        let other = try makeStore()
        try seedReturningUser(other)
        try seedStatement(other, period: nil, lineDate: at(12, 4, 10), statuses: [.matched])
        try seedStatement(other, period: (at(10, 1), at(10, 31)), lineDate: at(10, 15), statuses: [.matched])
        let offered = try snapshot(other, range: r, inbox: try inbox(other))
        let rec = try XCTUnwrap(offered.recommendations.first { $0.action == .importStatement })
        XCTAssertTrue(rec.reason.hasPrefix("If you have a bank or card statement"), "a statement without a period is never assumed to cover a day")
    }

    // MARK: Money

    func testCurrenciesTransfersRefundsAndCardRepayments() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let bank = PaymentMethod(name: "Synthetic Bank", type: .debitCard)
        let card = PaymentMethod(name: "Synthetic Card", type: .creditCard)
        s.context.insert(bank)
        s.context.insert(card)
        try s.context.save()
        try add(s, amount: 2_000, on: at(12, 8, 8))
        try add(s, amount: 500, on: at(12, 8, 9), refund: true)
        try add(s, amount: 1_000, currency: "JPY", on: at(12, 8, 10))
        try add(s, .transfer, amount: 7_000, on: at(12, 8, 11), method: bank.id, destination: card.id)
        try add(s, .transfer, amount: 30_000, on: at(12, 6, 11), method: bank.id, destination: card.id)
        let r = range(key(12, 1), key(12, 9))
        XCTAssertEqual(try days(s, r).first { $0.day == key(12, 8) }?.recordCount, 4)
        let totals = try s.reviews.summary(for: key(12, 8), today: today, calendar: cal).activity.totals
        XCTAssertEqual(totals.map(\.currencyCode), ["JPY", "USD"], "each currency on its own, never converted")
        XCTAssertEqual(totals[1].netSpentMinorUnits, 1_500, "the refund reduces spending")
        XCTAssertEqual(totals[1].transferMinorUnits, 7_000, "the card repayment is a transfer, not spending")
        XCTAssertEqual(totals[0].spentMinorUnits, 1_000)
        let repaymentDay = try s.reviews.summary(for: key(12, 6), today: today, calendar: cal).activity
        XCTAssertEqual(DailyReviewRules.allowedDeclarations(for: repaymentDay), [.allRecorded, .noSpending], "a repayment is activity, not spending")
        try s.reviews.confirm(.noSpending, day: key(12, 6), today: today, calendar: cal, now: now)
        let snap = try snapshot(s, range: r)
        XCTAssertEqual(snap.reviewedDays, 1)
        let recommendationText: [String] = snap.recommendations.flatMap { [$0.title, $0.reason] }
        let taskText: [String] = snap.tasks.flatMap { [$0.title, $0.detail] }
        for text in recommendationText + taskText {
            XCTAssertFalse(text.contains("$") || text.contains("¥") || text.contains("€"), "no amount is shown or estimated: \(text)")
        }
    }

    // MARK: Time

    func testTimeZoneChangeKeepsReviewedDaysAndMovesToday() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        try add(s, on: at(12, 2, 22))
        try review(s, key(12, 2))
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let home = try input(s)
        let away = try input(s, calendar: tokyo)
        XCTAssertEqual(home.range?.last, key(12, 9))
        XCTAssertEqual(away.today, key(12, 11), "9 PM in Chicago is the next day in Tokyo")
        XCTAssertEqual(away.range?.last, key(12, 10))
        XCTAssertEqual(away.trackingStart?.day, key(11, 20))
        XCTAssertEqual(away.days.first { $0.day == key(12, 2) }?.state, .reviewed(.allRecorded), "a reviewed day keeps the zone it was reviewed in")
    }

    func testDaylightSavingWeeksCountCalendarDays() throws {
        let s = try makeStore()
        try add(s, on: at(11, 1, 0, 30), entered: at(10, 1))
        try add(s, on: at(11, 1, 23, 30), entered: at(10, 1))
        try add(s, on: at(3, 8, 23, 30), entered: at(3, 1))
        let autumn = try XCTUnwrap(TallyCatchUpService.customRange(from: key(11, 4), through: key(10, 29), today: today))
        XCTAssertEqual(autumn, range(key(10, 29), key(11, 4)))
        let fall = try days(s, autumn)
        XCTAssertEqual(fall.map(\.day), autumn.days)
        XCTAssertEqual(fall.count, 7, "the 25-hour day is still one day")
        XCTAssertEqual(fall.first { $0.day == key(11, 1) }?.recordCount, 2)
        XCTAssertEqual(fall.filter { $0.recordCount > 0 }.count, 1)
        let spring = try days(s, range(key(3, 6), key(3, 10)))
        XCTAssertEqual(spring.count, 5, "the 23-hour day is still one day")
        XCTAssertEqual(spring.first { $0.day == key(3, 8) }?.recordCount, 1)
    }

    func testMidnightBoundary() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        try add(s, on: at(12, 9, 23, 59))
        try add(s, on: at(12, 10, 0, 0))
        let lateNight = try input(s, now: at(12, 10, 23, 59))
        let justAfter = try input(s, now: at(12, 11, 0, 1))
        XCTAssertEqual(lateNight.range?.last, key(12, 9), "today belongs to the normal daily review")
        XCTAssertEqual(justAfter.range?.last, key(12, 10))
        XCTAssertEqual(lateNight.days.first { $0.day == key(12, 9) }?.recordCount, 2, "a record at 11:59 PM stays on its day")
        XCTAssertEqual(justAfter.days.first { $0.day == key(12, 10) }?.recordCount, 1)
        XCTAssertFalse(lateNight.days.contains { $0.day == key(12, 10) })
        XCTAssertFalse(justAfter.days.contains { $0.state == .future })
    }

    // MARK: Backup, Delete All, migration

    func testBackupRestoreBringsReviewsBackAndNeverCarriesCatchUpState() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let controller = CatchUpSessionController(preferences: s.preferences)
        let r = range(key(12, 3), key(12, 9))
        controller.start(range: r, days: try days(s, r), baseline: nil, now: sessionStart)
        try review(s, key(12, 3), at: sessionStart.addingTimeInterval(60))
        s.preferences.setChosenStartDay(key(11, 25))
        let data = try BackupService.encode(try s.backup.makePayload(now: now))
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(json.contains("catchUp"), "catch-up keeps nothing in backups")
        XCTAssertFalse(json.contains(try XCTUnwrap(controller.session).id.uuidString))

        let target = try makeStore()
        try target.backup.restore(try BackupService.decode(data))
        let window = range(key(11, 20), key(12, 9))
        let original = try snapshot(s, range: window)
        let restored = try snapshot(target, range: window)
        XCTAssertEqual(restored.days.map(\.state), original.days.map(\.state), "restored reviews give the same days to catch up on")
        XCTAssertEqual(restored.reviewedDays, 12)
        XCTAssertEqual(restored.toReviewDays, 8)
        XCTAssertNil(target.preferences.session(today: today, now: now), "a restore doesn't start or change a session")
        XCTAssertNil(target.preferences.chosenStartDay)
    }

    func testDeleteAllDataAndResetLeaveNothingBehind() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let controller = CatchUpSessionController(preferences: s.preferences)
        let r = range(key(12, 3), key(12, 9))
        controller.start(range: r, days: try days(s, r), baseline: nil, now: sessionStart)
        s.preferences.postpone(until: today.adding(days: 7))
        s.preferences.setChosenStartDay(key(12, 1))
        try s.backup.deleteAllData()
        controller.reset()
        XCTAssertNil(controller.session)
        for k in [CatchUpPreferences.sessionKey, CatchUpPreferences.postponedUntilKey, CatchUpPreferences.startDayKey] {
            XCTAssertNil(s.preferences.defaults.object(forKey: k), k)
        }
        let snap = try snapshot(s, inbox: try inbox(s))
        XCTAssertNil(snap.trackingStart)
        XCTAssertFalse(snap.hasWork)
    }

    func testVersion7StoreMigratesTo9AndCatchUpStartsCalm() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "CatchUpMigration-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        roots.append(folder)
        let url = folder.appending(path: "TallySeam.store")
        do {
            let schema = Schema(versionedSchema: TallySeamSchemaV7.self)
            let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let context = ModelContext(old)
            for d in 1...9 {
                context.insert(MoneyTransaction(record: TransactionRecord(transactionDate: at(11, d), createdAt: at(11, d), updatedAt: at(11, d),
                                                                          amountMinorUnits: 4_321, currencyCode: "EUR", title: "Synthetic",
                                                                          transactionType: .expense)))
            }
            context.insert(AppSettings())
            try context.save()
        }
        let migrated = try PersistenceService(storeURL: url)
        let name = "TallyCatchUpMigration-\(UUID().uuidString)"
        suites.append(name)
        let preferences = CatchUpPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
        let i = try TallyCatchUpLoader.input(context: migrated.context, dailyReviews: DailyReviewRepository(context: migrated.context), inbox: nil,
                                             preferences: preferences, now: now, calendar: cal, preferredCurrency: "USD")
        XCTAssertFalse(i.hasReviewHistory)
        XCTAssertEqual(i.trackingStart, CatchUpTrackingStart(day: key(11, 1), source: .firstRecord))
        XCTAssertNil(TallyCatchUpService.homeSuggestion(TallyCatchUpService.snapshot(i), hasReviewHistory: i.hasReviewHistory, postponedUntil: nil,
                                                        session: nil), "an update never greets anyone with a backlog")
        XCTAssertEqual(try migrated.context.fetchCount(FetchDescriptor<DailyFinancialReview>()), 0, "the update marks nothing reviewed")
        XCTAssertEqual(try migrated.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 9)
        XCTAssertEqual(Set(TallySeamCurrentSchema.models.map { String(describing: $0) }).subtracting(TallySeamSchemaV9.models.map { String(describing: $0) }),
                       ["TallyAchievementRecord"], "Catch-Up adds no model (10.0.0 adds only achievement history)")
    }

    // MARK: Phases 1–5

    func testConfidenceIsUnchangedByCatchingUp() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let period = cal.monthRange(containing: now)
        func report() throws -> TallyConfidenceReport {
            TallyConfidenceService().evaluate(try TallyConfidenceLoader.input(context: s.context, period: period, today: now, calendar: cal,
                                                                              currencyCode: "USD"))
        }
        let before = try report()
        let controller = CatchUpSessionController(preferences: s.preferences)
        let r = range(key(12, 3), key(12, 9))
        controller.start(range: r, days: try days(s, r), baseline: nil, now: sessionStart)
        controller.skip(key(12, 3), days: try days(s, r))
        controller.pause(now: now)
        for d in r.days { try review(s, d) }
        controller.startFresh(today: today)
        XCTAssertEqual(try report(), before, "sessions, reviews and Start Fresh don't change Tally Confidence")
    }

    func testRingsMoveOnlyForTheWeekThatWasReviewed() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        func rings() throws -> [TallyRingProgress] {
            TallyRingsService.snapshot(try TallyRingsLoader.input(context: s.context, dailyReviews: s.reviews, statementRepository: s.statements,
                                                                  now: now, calendar: cal, firstWeekday: 1, weeklyGoal: 5, preferredCurrency: "USD")).rings
        }
        let before = try rings()
        try review(s, key(12, 1))
        XCTAssertEqual(try rings(), before, "catching up on last week leaves this week's rings alone")
        let ring = try XCTUnwrap(before.first { $0.kind == .dailyReview })
        try review(s, key(12, 7))
        let after = try XCTUnwrap(try rings().first { $0.kind == .dailyReview })
        XCTAssertEqual(after.completed, ring.completed + 1, "a day this week counts by the ring's own rule")
        XCTAssertEqual(after.total, ring.total)
    }

    func testCheckInIsSuggestedOnlyToPeopleWhoUseIt() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        XCTAssertNil(try input(s).checkInDue, "never suggested to someone who doesn't use check-ins")
        s.context.insert(MonthlySnapshot(month: 202611, currencyCode: "USD", cashMinorUnits: 10_000, bankMinorUnits: 20_000, investmentsMinorUnits: 0,
                                         creditCardDebtMinorUnits: 0, recordedAt: at(11, 30)))
        try s.context.save()
        let due = try input(s)
        XCTAssertEqual(due.checkInDue, "USD isn't checked in for this month yet.")
        let snap = TallyCatchUpService.snapshot(due)
        XCTAssertTrue(snap.tasks.contains { $0.kind == .balanceCheckIn })
        XCTAssertTrue(snap.recommendations.contains { $0.action == .recordCheckIn })
        s.context.insert(MonthlySnapshot(month: 202612, currencyCode: "USD", cashMinorUnits: 10_000, bankMinorUnits: 20_000, investmentsMinorUnits: 0,
                                         creditCardDebtMinorUnits: 0, recordedAt: at(12, 2)))
        try s.context.save()
        XCTAssertNil(try input(s).checkInDue)
    }

    // MARK: Home

    func testHomeSuggestionFollowsTheStoreAndCanBePostponed() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let model = TallyCatchUpModel()
        var reads = 0
        func refresh(_ generation: Int, on day: DayKey, at time: Date) {
            model.refresh(key: TallyCatchUpModel.Key(generation: generation, day: day, inbox: 0, preferences: s.preferences.version), session: nil,
                          postponedUntil: s.preferences.postponedUntil, makeInput: { reads += 1; return try? self.input(s, now: time) },
                          sessionDays: { _ in nil })
        }
        refresh(1, on: today, at: now)
        XCTAssertEqual(model.suggestion?.title, "Ready to catch up?")
        XCTAssertEqual(model.suggestion?.detail, "9 days to look at")
        refresh(1, on: today, at: now)
        XCTAssertEqual(reads, 1, "an ordinary redraw reads nothing")

        for d in 1...6 { try review(s, key(12, d)) }
        refresh(2, on: today, at: now)
        XCTAssertEqual(model.suggestion?.title, "A few days could use a review.")
        XCTAssertEqual(model.suggestion?.detail, "3 days to look at")

        s.preferences.postpone(until: today.adding(days: 1))
        refresh(2, on: today, at: now)
        XCTAssertNil(model.suggestion, "Not Now hides it until tomorrow")
        refresh(2, on: key(12, 11), at: at(12, 11, 9))
        XCTAssertEqual(model.suggestion?.detail, "4 days to look at", "tomorrow it is back, with 10 December added")

        for d in 7...9 { try review(s, key(12, d)) }
        refresh(3, on: key(12, 11), at: at(12, 11, 9))
        XCTAssertNil(model.suggestion, "one day is left to Daily Tally's own card")
    }

    func testCatchUpOpensOnlyOutsideTheGettingStartedGuide() {
        let app = AppContainer.preview()
        app.onboarding = .firstLaunch
        app.presentCatchUp()
        XCTAssertNil(app.catchUpRoute)
        app.onboarding = nil
        app.presentCatchUp(CatchUpRoute(start: .resume))
        XCTAssertEqual(app.catchUpRoute?.start, .resume)
        XCTAssertFalse(app.lock.isLocked, "opening catch-up changes nothing about the lock")
    }

    // MARK: Attribution

    func testCompletionCountsOnlyWorkDoneDuringTheSession() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        let kept = try s.receipts.savePending(receiptImport(date: at(12, 8)), now: now)
        let thrownAway = try s.receipts.savePending(receiptImport(date: at(12, 7)), now: now)
        let finished = try s.drafts.saveDraft(form("3.25", date: at(12, 6)), replacing: nil, now: now)
        let discarded = try s.drafts.saveDraft(form("4.75", date: at(12, 4)), replacing: nil, now: now)
        let statement = try seedStatement(s, period: (at(12, 1), at(12, 8)), lineDate: at(12, 4, 10), statuses: [.unmatched, .unmatched, .suggested])
        let r = range(key(12, 3), key(12, 9))
        let id = UUID()
        let baseline = try TallyCatchUpLoader.baseline(sessionId: id, context: s.context, inbox: try inbox(s), range: r, dailyReviews: s.reviews,
                                                       startedAt: sessionStart, calendar: cal)
        XCTAssertEqual(baseline.waitingReceiptIds, [kept, thrownAway])
        XCTAssertEqual(baseline.draftIds, [finished.id, discarded.id])
        XCTAssertEqual(baseline.openLineIds, Set(statement.lines))
        XCTAssertEqual(baseline.inboxActionable, 5, "two receipts, two unfinished entries and one statement")

        let during = sessionStart.addingTimeInterval(120)
        _ = try s.receipts.record(receiptId: kept, from: form(date: at(12, 8)), categoryKinds: try kinds(s), now: during)
        try s.receipts.discardUnattached(receiptId: thrownAway)
        _ = try s.drafts.confirmDraft(id: finished.id, as: finished.transactionDraft(now: during), categoryKinds: try kinds(s), now: during)
        try s.drafts.discard(id: discarded.id)
        let line = try XCTUnwrap(try s.context.fetch(FetchDescriptor<StatementTransaction>()).first { $0.id == statement.lines[0] })
        line.status = .skipped
        try s.context.save()

        let credit = try TallyCatchUpLoader.attribution(context: s.context, baseline: baseline, finishedDrafts: s.drafts.finishedDrafts, since: sessionStart)
        XCTAssertEqual(credit, CatchUpAttribution(receiptsRecorded: 1, draftsFinished: 1, statementLinesResolved: 1),
                       "a discarded receipt or entry is never counted as done")
        XCTAssertEqual(try TallyCatchUpLoader.recordsAdded(context: s.context, since: sessionStart, range: r, calendar: cal), 2,
                       "the recorded receipt and the finished entry, both dated inside the session")
        XCTAssertEqual(try TallyCatchUpLoader.attribution(context: s.context, baseline: baseline, finishedDrafts: s.drafts.finishedDrafts,
                                                          since: during.addingTimeInterval(1)).draftsFinished, 0, "work before the session isn't credited")

        for d in r.days { try review(s, d, at: during) }
        let session = CatchUpSession(id: id, range: r, currentDay: r.last, startedAt: sessionStart)
        let box = try inbox(s)
        let completion = TallyCatchUpService.completion(session: session, days: try days(s, r), recordsAdded: 2, attribution: credit,
                                                        remainingTasks: TallyCatchUpService.snapshot(try input(s, range: r, inbox: box)).tasks)
        XCTAssertEqual(completion.daysReviewed, 7)
        XCTAssertTrue(completion.optionalTasks.contains { $0.kind == .statements }, "the statement still has open lines, and that's optional")
        XCTAssertEqual(TallyCatchUpService.completionEvents(completion, daysAway: baseline.daysAway, inboxBefore: baseline.inboxActionable,
                                                            inboxAfter: box.summary.actionable),
                       [.catchUpSessionFinished(daysReviewed: 7), .returnedAfterBreak(daysAway: 10), .reviewedSevenDays])
    }

    // MARK: Performance

    /// Synthetic histories of 1,000, 10,000 and 50,000 transactions over 400 days in three currencies,
    /// with transfers and refunds, reviews until two weeks ago and a waiting inbox. Times Home's
    /// suggestion and a 365-day range, and reports them as "TallyCatchUpPerf". The bound is generous:
    /// it catches a pathological regression, not a tuning target.
    func testCatchUpWithLargeHistories() throws {
        for size in [1_000, 10_000, 50_000] {
            let s = try makeStore()
            let step = max(1, 400 * 1_440 / size)
            let currencies = ["USD", "EUR", "JPY"]
            for i in 0..<size {
                let date = cal.date(byAdding: .minute, value: -(i * step + 60), to: now)!
                let type: TransactionType = i % 13 == 0 ? .transfer : (i % 9 == 0 ? .income : .expense)
                s.context.insert(MoneyTransaction(record: TransactionRecord(
                    transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: Int64(100 + i % 9_000), currencyCode: currencies[i % 3],
                    title: "Synthetic \(i % 50)", transactionType: type, isRefund: type == .expense && i % 17 == 0)))
            }
            try s.context.save()
            for back in stride(from: 15, through: 120, by: 2) { try review(s, today.adding(days: -back)) }
            for i in 0..<50 { _ = try s.receipts.savePending(receiptImport(date: at(12, 1 + i % 9)), now: now) }
            for i in 0..<50 { try s.drafts.saveDraft(form("\(i + 1).00", date: at(12, 1 + i % 9)), replacing: nil, now: now) }

            let homeStart = Date()
            let box = try inbox(s)
            let home = try input(s, inbox: box)
            let homeSnap = TallyCatchUpService.snapshot(home)
            _ = TallyCatchUpService.homeSuggestion(homeSnap, hasReviewHistory: home.hasReviewHistory, postponedUntil: nil, session: nil)
            let homeSeconds = Date().timeIntervalSince(homeStart)

            let year = try XCTUnwrap(TallyCatchUpService.presetRange(days: 365, today: today))
            let yearStart = Date()
            let yearInput = try input(s, range: year, inbox: box)
            let yearSnap = TallyCatchUpService.snapshot(yearInput)
            let coverage = try TallyCatchUpLoader.statementCoverage(context: s.context, statements: yearInput.statements, range: year, calendar: cal)
            let yearSeconds = Date().timeIntervalSince(yearStart)

            print("TallyCatchUpPerf transactions=\(size) home=\(String(format: "%.3f", homeSeconds))s range365=\(String(format: "%.3f", yearSeconds))s"
                  + " openHome=\(homeSnap.openDays) openYear=\(yearSnap.openDays)")
            XCTAssertEqual(yearSnap.days.count, 365)
            XCTAssertEqual(yearSnap.toReviewDays + yearSnap.lookAgainDays + yearSnap.reviewedDays, 365)
            XCTAssertEqual(homeSnap.range?.dayCount, 30)
            XCTAssertEqual(homeSnap.inbox.receipts, 50)
            XCTAssertEqual(homeSnap.inbox.drafts, 50)
            XCTAssertTrue(coverage.statements.isEmpty)
            XCTAssertLessThan(homeSeconds, 20, "Home for \(size) transactions")
            XCTAssertLessThan(yearSeconds, 20, "a year for \(size) transactions")
        }
    }

    /// A large inbox: 1,000 receipts waiting (100 without a date), 1,000 unfinished entries and a
    /// statement with 2,000 open lines.
    func testCatchUpWithALargeInbox() throws {
        let s = try makeStore()
        try seedReturningUser(s)
        for i in 0..<1_000 {
            let rid = UUID()
            let r = Receipt(id: rid, imageRelativePath: ReceiptStorageService.relativePath(for: rid), importedAt: now, imageFingerprint: nil)
            r.extractedMerchant = "Synthetic \(i)"
            r.extractedTotalMinorUnits = Int64(100 + i)
            r.extractedDate = i % 10 == 0 ? nil : cal.date(byAdding: .day, value: -(1 + i % 30), to: now)
            r.currencyCode = "USD"
            r.extractedText = "SYNTHETIC"
            r.reviewStatus = .pending
            s.context.insert(r)
            let date = cal.date(byAdding: .day, value: -(1 + i % 30), to: now)!
            s.context.insert(InboxDraft(record: InboxDraftRecord(createdAt: now, updatedAt: now, type: .expense, amountMinorUnits: Int64(i + 1),
                                                                 currencyCode: "USD", title: "Synthetic \(i)", merchant: "", notes: "", date: date,
                                                                 categoryId: nil, paymentMethodId: nil, isRefund: false, source: .quickCapture)))
        }
        try s.context.save()
        try seedStatement(s, period: (at(11, 1), at(11, 30)), lineDate: at(11, 15), statuses: Array(repeating: .unmatched, count: 2_000))

        let start = Date()
        let box = try inbox(s)
        let november = range(key(11, 1), key(11, 30))
        let i = try input(s, range: november, inbox: box)
        let snap = TallyCatchUpService.snapshot(i)
        let coverage = try TallyCatchUpLoader.statementCoverage(context: s.context, statements: i.statements, range: november, calendar: cal)
        let home = TallyCatchUpService.snapshot(try input(s, inbox: box))
        let elapsed = Date().timeIntervalSince(start)
        print("TallyCatchUpPerf largeInbox items=\(box.items.count) seconds=\(String(format: "%.3f", elapsed))")
        XCTAssertEqual(snap.inbox.receipts, 1_000)
        XCTAssertEqual(snap.inbox.drafts, 1_000)
        XCTAssertEqual(snap.inbox.statements, 1)
        XCTAssertEqual(snap.inbox.openStatementLines, 2_000)
        XCTAssertEqual(snap.inbox.byDay.values.reduce(0, +) + snap.inbox.undated, snap.inbox.total, "every item once: on its own day, or with no day")
        XCTAssertEqual(snap.inbox.undated, 101, "100 receipts without a date, and the statement")
        XCTAssertEqual(coverage.byDay[key(11, 15)]?.open, 2_000)
        XCTAssertEqual(home.tasks.first { $0.kind == .receipts }?.count, 1_000)
        XCTAssertLessThan(elapsed, 20)
    }
}
