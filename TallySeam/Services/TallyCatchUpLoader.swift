import Foundation
import Observation
import SwiftData

// Momentum Phase 6: reading catch-up from the store, and the little it keeps on the device.
// Reads only. Nothing here creates, changes or deletes a transaction, receipt, statement or review.

/// Catch-up's device preferences, kept in UserDefaults like other preferences: a session's range,
/// current day and skipped days, a "not now" day, and a chosen start day. Days and a start time only:
/// no amounts, names or records. Nothing here can change or delete a record, and none of it is in
/// backups (like every preference).
struct CatchUpPreferences: @unchecked Sendable {
    static let sessionKey = "catchUp.session"
    static let postponedUntilKey = "catchUp.postponedUntil"
    static let startDayKey = "catchUp.startDay"
    static let didChange = Notification.Name("CatchUpPreferencesDidChange")

    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// The stored session, checked first; a damaged or impossible one is removed, never trusted.
    func session(today: DayKey, now: Date) -> CatchUpSession? {
        guard let data = defaults.data(forKey: Self.sessionKey) else { return nil }
        guard let decoded = try? JSONDecoder().decode(CatchUpSession.self, from: data), let valid = decoded.validated(today: today, now: now) else {
            defaults.removeObject(forKey: Self.sessionKey)
            return nil
        }
        return valid
    }

    func save(_ session: CatchUpSession?) {
        if let session, let data = try? JSONEncoder().encode(session) {
            defaults.set(data, forKey: Self.sessionKey)
        } else {
            defaults.removeObject(forKey: Self.sessionKey)
        }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// Home hides its catch-up row until this day.
    var postponedUntil: DayKey? { defaults.string(forKey: Self.postponedUntilKey).flatMap(DayKey.init(string:)) }

    func postpone(until day: DayKey?) {
        if let day { defaults.set(day.string, forKey: Self.postponedUntilKey) } else { defaults.removeObject(forKey: Self.postponedUntilKey) }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// The start day the user chose (nil = automatic, see `TallyCatchUpService.trackingStart`).
    var chosenStartDay: DayKey? { defaults.string(forKey: Self.startDayKey).flatMap(DayKey.init(string:)) }

    func setChosenStartDay(_ day: DayKey?) {
        if let day { defaults.set(day.string, forKey: Self.startDayKey) } else { defaults.removeObject(forKey: Self.startDayKey) }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// Changes whenever a stored value changes, so cached views follow it.
    var version: Int {
        var h = Hasher()
        h.combine(defaults.data(forKey: Self.sessionKey))
        h.combine(defaults.string(forKey: Self.postponedUntilKey))
        h.combine(defaults.string(forKey: Self.startDayKey))
        return h.finalize()
    }

    /// Delete All Data.
    func removeAll() {
        for key in [Self.sessionKey, Self.postponedUntilKey, Self.startDayKey] { defaults.removeObject(forKey: key) }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}

/// Statement lines dated on one day, by status. Assigned by the line's transaction date (never the
/// posting or import date), in the device's time zone.
struct CatchUpDayStatementLines: Equatable, Sendable {
    var total = 0
    /// Confirmed against a transaction or added as one.
    var confirmed = 0
    var skipped = 0
    /// Unmatched, or with a suggestion waiting.
    var open = 0
    var statementIds: Set<UUID> = []
}

/// A statement's lines inside a session's range.
struct CatchUpStatementCoverage: Equatable, Sendable, Identifiable {
    var statement: CatchUpStatementInput
    var lines: CatchUpDayStatementLines
    var id: UUID { statement.id }
}

/// What was waiting when a session began, so its summary can say what was done during it. Memory
/// only, ids only: after TallySeam closes those counts aren't shown rather than guessed.
struct CatchUpBaseline: Equatable, Sendable {
    var sessionId: UUID
    var waitingReceiptIds: Set<UUID>
    var draftIds: Set<UUID>
    var openLineIds: Set<UUID>
    var inboxActionable: Int
    /// Days between the last review before the session and its start.
    var daysAway: Int?
}

@MainActor
enum TallyCatchUpLoader {
    /// Days read per date-range fetch: Tally Daily's own limit, so a long range is read in bounded batches.
    static let batchDays = DailyReviewRepository.maximumDays

    /// The day the first transaction was entered (its creation time, not its date). One row read.
    static func firstRecordDay(context: ModelContext, calendar: Calendar) throws -> DayKey? {
        var d = FetchDescriptor<MoneyTransaction>(sortBy: [SortDescriptor(\.createdAt)])
        d.fetchLimit = 1
        return try context.fetch(d).first.map { DayKey($0.createdAt, calendar: calendar) }
    }

    static func trackingStart(context: ModelContext, dailyReviews: DailyReviewRepository, preferences: CatchUpPreferences,
                              today: DayKey, calendar: Calendar) throws -> CatchUpTrackingStart? {
        TallyCatchUpService.trackingStart(firstReviewDay: try dailyReviews.firstReviewDay(),
                                          firstRecordDay: try firstRecordDay(context: context, calendar: calendar),
                                          chosenStartDay: preferences.chosenStartDay, today: today)
    }

    /// Tally Daily's state for every day of the range, read in batches; each day keeps only its
    /// state, record count and review time, so a year-long range never holds every record at once.
    static func days(in range: CatchUpRange, dailyReviews: DailyReviewRepository, today: DayKey, calendar: Calendar) throws -> [CatchUpDay] {
        var result: [CatchUpDay] = []
        result.reserveCapacity(range.dayCount)
        var start = range.first
        while start <= range.last {
            let end = min(range.last, start.adding(days: batchDays - 1))
            let batch = try dailyReviews.summaries(from: start, through: end, today: today, calendar: calendar)
            result += batch.values.map {
                CatchUpDay(day: $0.day, state: $0.state, recordCount: $0.activity.recordCount,
                           reviewedAt: $0.review?.status == .reviewed ? $0.review?.reviewedAt : nil)
            }
            start = end.adding(days: 1)
        }
        return result.sorted { $0.day < $1.day }
    }

    /// Saved statements with their periods, and whether the inbox lists them as having work.
    static func statements(context: ModelContext, inbox: FinancialInboxSnapshot?, calendar: Calendar) throws -> [CatchUpStatementInput] {
        let items: [UUID: FinancialInboxItem] = Dictionary((inbox?.items ?? []).compactMap { item in
            if case .statement(let id) = item.reference { return (id, item) }
            return nil
        }, uniquingKeysWith: { a, _ in a })
        return try context.fetch(FetchDescriptor<ImportedStatement>()).map { s in
            let item = items[s.id]
            return CatchUpStatementInput(id: s.id, displayName: item?.title ?? s.institutionName ?? "Statement",
                                         periodStart: s.periodStart.map { DayKey($0, calendar: calendar) },
                                         periodEnd: s.periodEnd.map { DayKey($0, calendar: calendar) },
                                         hasOpenWork: item?.isActionable ?? false, openLineCount: item?.openParts ?? 0)
        }
    }

    /// This month's check-in, by Tally Rings' rule: due only for someone who already uses check-ins.
    static func checkInDue(context: ModelContext, today: DayKey, preferredCurrency: String) throws -> String? {
        let checkIns = try context.fetch(FetchDescriptor<MonthlySnapshot>()).map {
            RingCheckInInput(month: $0.month, currencyCode: $0.currencyCode, recordedAt: $0.recordedAt)
        }
        guard !checkIns.isEmpty else { return nil }
        let input = TallyRingsInput(today: today, firstWeekday: 1, weeklyGoal: nil, trackingStart: nil, weekStates: [:], statements: [],
                                    checkIns: checkIns, preferredCurrency: preferredCurrency)
        let ring = TallyRingsService.balance(input, config: TallyRingsConfig())
        guard ring.availability.isMeasured, let r = ring.recommendation else { return nil }
        return r.detail
    }

    /// Everything a catch-up snapshot needs for `range` (nil = Home's suggestion window).
    static func input(context: ModelContext, dailyReviews: DailyReviewRepository, inbox: FinancialInboxSnapshot?,
                      preferences: CatchUpPreferences, range: CatchUpRange? = nil, now: Date, calendar: Calendar,
                      preferredCurrency: String, config: TallyCatchUpConfig = TallyCatchUpConfig()) throws -> CatchUpInput {
        let today = DayKey(now, calendar: calendar)
        let start = try trackingStart(context: context, dailyReviews: dailyReviews, preferences: preferences, today: today, calendar: calendar)
        let looked = range ?? TallyCatchUpService.suggestionRange(start: start, today: today, config: config)
        let days = try looked.map { try self.days(in: $0, dailyReviews: dailyReviews, today: today, calendar: calendar) } ?? []
        return CatchUpInput(today: today, trackingStart: start, hasReviewHistory: try dailyReviews.hasReviewHistory(), range: looked,
                            days: days, inbox: inbox.map(CatchUpInboxCounts.init) ?? CatchUpInboxCounts(),
                            statements: try statements(context: context, inbox: inbox, calendar: calendar),
                            checkInDue: try checkInDue(context: context, today: today, preferredCurrency: preferredCurrency))
    }

    // MARK: Statement-assisted catch-up

    /// Statement lines in the range, by day and by statement, from one bounded fetch (the range plus
    /// a day each side, then assigned by transaction date). Statements whose period overlaps the range
    /// are listed even with no lines in it.
    static func statementCoverage(context: ModelContext, statements: [CatchUpStatementInput], range: CatchUpRange,
                                  calendar: Calendar) throws -> (byDay: [DayKey: CatchUpDayStatementLines], statements: [CatchUpStatementCoverage]) {
        let start = range.first.adding(days: -1).range(in: calendar).start
        let end = range.last.adding(days: 1).range(in: calendar).end
        let rows = try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate { $0.transactionDate >= start && $0.transactionDate < end }))
        var byDay: [DayKey: CatchUpDayStatementLines] = [:]
        var byStatement: [UUID: CatchUpDayStatementLines] = [:]
        for line in rows {
            let day = DayKey(line.transactionDate, calendar: calendar)
            guard range.contains(day) else { continue }
            add(line.status, statement: line.statementId, to: &byDay[day, default: CatchUpDayStatementLines()])
            add(line.status, statement: line.statementId, to: &byStatement[line.statementId, default: CatchUpDayStatementLines()])
        }
        let covering = statements
            .filter { byStatement[$0.id] != nil || $0.overlaps(range) }
            .map { CatchUpStatementCoverage(statement: $0, lines: byStatement[$0.id] ?? CatchUpDayStatementLines()) }
            .sorted { ($0.statement.periodEnd?.string ?? "", $0.id.uuidString) > ($1.statement.periodEnd?.string ?? "", $1.id.uuidString) }
        return (byDay, covering)
    }

    private static func add(_ status: StatementLineStatus, statement: UUID, to d: inout CatchUpDayStatementLines) {
        d.total += 1
        d.statementIds.insert(statement)
        switch status {
        case .matched, .created: d.confirmed += 1
        case .skipped: d.skipped += 1
        case .unmatched, .suggested: d.open += 1
        }
    }

    // MARK: Attribution

    /// Transactions entered since `since` and dated inside the range (counted, not read).
    static func recordsAdded(context: ModelContext, since: Date, range: CatchUpRange, calendar: Calendar) throws -> Int {
        let start = range.first.range(in: calendar).start
        let end = range.last.range(in: calendar).end
        return try context.fetchCount(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.createdAt >= since && $0.transactionDate >= start && $0.transactionDate < end
        }))
    }

    /// Days between the last confirmation made before `date` and `date`.
    static func daysAway(dailyReviews: DailyReviewRepository, before date: Date, calendar: Calendar) throws -> Int? {
        let last = try dailyReviews.allReviews().compactMap(\.reviewedAt).filter { $0 < date }.max()
        return last.map { DayKey($0, calendar: calendar).days(to: DayKey(date, calendar: calendar)) }
    }

    static func baseline(sessionId: UUID, context: ModelContext, inbox: FinancialInboxSnapshot?, range: CatchUpRange,
                         dailyReviews: DailyReviewRepository, startedAt: Date, calendar: Calendar) throws -> CatchUpBaseline {
        var receipts = Set<UUID>(), drafts = Set<UUID>()
        for item in inbox?.items ?? [] where item.isActionable {
            switch item.reference {
            case .receipt(let id): receipts.insert(id)
            case .draft(let id): drafts.insert(id)
            default: break
            }
        }
        let start = range.first.range(in: calendar).start
        let end = range.last.range(in: calendar).end
        let unmatched = StatementLineStatus.unmatched.rawValue, suggested = StatementLineStatus.suggested.rawValue
        let open = try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate {
            $0.transactionDate >= start && $0.transactionDate < end && ($0.statusRaw == unmatched || $0.statusRaw == suggested)
        })).map(\.id)
        return CatchUpBaseline(sessionId: sessionId, waitingReceiptIds: receipts, draftIds: drafts, openLineIds: Set(open),
                               inboxActionable: inbox?.summary.actionable ?? 0,
                               daysAway: try daysAway(dailyReviews: dailyReviews, before: startedAt, calendar: calendar))
    }

    /// What can be credited to the session: receipts that were waiting and are now on a transaction,
    /// drafts finished (not discarded) since it began, and open lines now decided.
    static func attribution(context: ModelContext, baseline: CatchUpBaseline, finishedDrafts: [UUID: Date], since: Date) throws -> CatchUpAttribution {
        let receiptIds = Array(baseline.waitingReceiptIds)
        let recorded = receiptIds.isEmpty ? 0 : try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.receiptId != nil
        })).compactMap(\.receiptId).filter { baseline.waitingReceiptIds.contains($0) }.count
        let drafts = baseline.draftIds.filter { finishedDrafts[$0].map { $0 >= since } ?? false }.count
        let lineIds = Array(baseline.openLineIds)
        let resolved = lineIds.isEmpty ? 0 : try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate {
            lineIds.contains($0.id)
        })).filter { $0.status == .matched || $0.status == .created || $0.status == .skipped }.count
        return CatchUpAttribution(receiptsRecorded: recorded, draftsFinished: drafts, statementLinesResolved: resolved)
    }
}

// MARK: Home model

/// Home's catch-up state. Rebuilt only when its key changes (a save, a new day, the inbox, or a
/// catch-up preference), never on an ordinary redraw.
@MainActor
@Observable
final class TallyCatchUpModel {
    struct Key: Hashable {
        var generation: Int
        var day: DayKey
        var inbox: Int
        var preferences: Int
    }

    private(set) var snapshot: CatchUpSnapshot?
    private(set) var hasReviewHistory = false
    private(set) var sessionProgress: CatchUpSessionProgress?
    /// The row Home shows, or nil when catch-up has nothing useful to offer.
    private(set) var suggestion: CatchUpHomeSuggestion?
    var generation = 0
    private var lastKey: Key?

    /// `sessionDays` reads the session's days (only called when there is a session).
    func refresh(key: Key, session: CatchUpSession?, postponedUntil: DayKey?, makeInput: () -> CatchUpInput?,
                 sessionDays: (CatchUpSession) -> [CatchUpDay]?) {
        guard key != lastKey, let input = makeInput() else { return }
        lastKey = key
        let snap = TallyCatchUpService.snapshot(input)
        let progress = session.flatMap { s in sessionDays(s).map { TallyCatchUpService.progress(s, days: $0) } }
        hasReviewHistory = input.hasReviewHistory
        snapshot = snap
        sessionProgress = progress
        suggestion = TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: input.hasReviewHistory, postponedUntil: postponedUntil, session: progress)
    }
}

extension CatchUpInboxCounts {
    /// A stable number for cache keys.
    var keyValue: Int {
        var h = Hasher()
        h.combine(receipts); h.combine(drafts); h.combine(files); h.combine(duplicates); h.combine(statements); h.combine(openStatementLines)
        return h.finalize()
    }
}

// MARK: Session controller

/// How the catch-up screens are opened.
struct CatchUpRoute: Identifiable, Equatable {
    enum Start: Equatable { case welcome, resume }
    var id = UUID()
    var start: Start = .welcome
}

/// The catch-up session, if any. Only navigation is kept (see `CatchUpPreferences`); every count is
/// worked out from the store each time, so changes made anywhere (Quick Capture, an edit, an
/// import, a match) show up at once, and a day reopened by Tally Daily's rules shows as open again.
@MainActor
@Observable
final class CatchUpSessionController {
    let preferences: CatchUpPreferences
    private(set) var session: CatchUpSession?
    private(set) var baseline: CatchUpBaseline?
    /// Bumped whenever the session changes.
    private(set) var version = 0

    init(preferences: CatchUpPreferences = CatchUpPreferences()) {
        self.preferences = preferences
    }

    /// Reads the stored session (after a restart, for example). Keeps the in-memory baseline only
    /// for the same session.
    func load(today: DayKey, now: Date) {
        let stored = preferences.session(today: today, now: now)
        if stored?.id != baseline?.sessionId { baseline = nil }
        if stored != session { session = stored; version &+= 1 }
    }

    func start(range: CatchUpRange, days: [CatchUpDay], baseline: CatchUpBaseline?, now: Date, id: UUID = UUID()) {
        let new = TallyCatchUpService.startSession(range: range, days: days, now: now, id: id)
        self.baseline = baseline?.sessionId == new.id ? baseline : nil
        store(new)
        // A new session is a fresh choice to catch up: Home's "not now" no longer applies.
        preferences.postpone(until: nil)
    }

    func select(_ day: DayKey) {
        guard let s = session else { return }
        store(TallyCatchUpService.selecting(day, in: s))
    }

    func skip(_ day: DayKey, days: [CatchUpDay]) {
        guard let s = session else { return }
        store(TallyCatchUpService.skipping(day, in: s, days: days))
    }

    func next(days: [CatchUpDay]) {
        guard var s = session else { return }
        s.currentDay = TallyCatchUpService.nextDay(after: s.currentDay, session: s, days: days) ?? s.currentDay
        store(s)
    }

    func clearSkipped(days: [CatchUpDay]) {
        guard let s = session else { return }
        store(TallyCatchUpService.clearingSkipped(s, days: days))
    }

    func pause(now: Date) {
        guard var s = session else { return }
        s.pausedAt = now
        store(s)
    }

    func resume() {
        guard var s = session, s.pausedAt != nil else { return }
        s.pausedAt = nil
        store(s)
    }

    /// Ends the session. Reviews made during it stay; nothing else changes.
    func end() {
        session = nil
        baseline = nil
        version &+= 1
        preferences.save(nil)
    }

    /// "Start fresh today": catch-up counts from today. Earlier days are not marked reviewed, their
    /// reviews (if any) are kept, and they can still be reviewed at any time.
    func startFresh(today: DayKey) {
        end()
        preferences.setChosenStartDay(today)
        preferences.postpone(until: nil)
    }

    /// Delete All Data.
    func reset() {
        session = nil
        baseline = nil
        version &+= 1
        preferences.removeAll()
    }

    private func store(_ s: CatchUpSession) {
        session = s
        version &+= 1
        preferences.save(s)
    }
}
