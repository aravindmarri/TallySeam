import Foundation
import Observation
import SwiftData

// MARK: Record store

/// Where achievement facts are kept. Every write is idempotent by key.
///
/// `isDurable` is false for the in-memory store: its facts last only until TallySeam closes, so
/// achievements that need recorded facts are shown as "coming later" rather than earned and then lost.
@MainActor
protocol TallyAchievementRecordStore: AnyObject {
    var isDurable: Bool { get }
    func allFacts() throws -> [TallyAchievementFact]
    /// Adds the facts whose key isn't stored yet, in one save, and returns how many were added.
    /// Event facts stop at `TallyAchievementService.maximumEventFacts`; earned facts are always added.
    @discardableResult func insert(_ facts: [TallyAchievementFact]) throws -> Int
    func markCelebrated(_ ids: [TallyAchievementID], at date: Date) throws
    func removeAll() throws
}

/// Facts in memory only (previews and tests). The app uses `SwiftDataAchievementRecordStore`.
@MainActor
final class InMemoryAchievementRecordStore: TallyAchievementRecordStore {
    let isDurable: Bool
    private var facts: [String: TallyAchievementFact] = [:]

    init(isDurable: Bool = false) { self.isDurable = isDurable }

    func allFacts() -> [TallyAchievementFact] { facts.values.sorted { $0.occurredAt < $1.occurredAt } }

    @discardableResult
    func insert(_ new: [TallyAchievementFact]) -> Int {
        var added = 0
        var events = facts.values.filter { $0.kind != .earned }.count
        for f in new where facts[f.key] == nil {
            if f.kind != .earned {
                guard events < TallyAchievementService.maximumEventFacts else { continue }
                events += 1
            }
            facts[f.key] = f
            added += 1
        }
        return added
    }

    func markCelebrated(_ ids: [TallyAchievementID], at date: Date) {
        for id in ids {
            let key = TallyAchievementKeys.earned(id)
            if var f = facts[key], f.celebratedAt == nil { f.celebratedAt = date; facts[key] = f }
        }
    }

    func removeAll() { facts = [:] }
}

// MARK: Preferences

/// Celebration preferences, kept in UserDefaults like other device preferences. They hold no
/// financial data, aren't part of backups, and are cleared by Delete All Data.
struct TallyAchievementPreferences: @unchecked Sendable {
    static let celebrationsKey = "tallyAchievements.celebrations"
    static let hapticsKey = "tallyAchievements.haptics"
    /// The rule version achievements were last worked out with on this iPhone. Achievements first
    /// found when this is behind are saved without a celebration (history, not news).
    static let baselineKey = "tallyAchievements.baselineRuleVersion"

    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    var celebrationsEnabled: Bool { defaults.object(forKey: Self.celebrationsKey) as? Bool ?? true }
    var hapticsEnabled: Bool { defaults.object(forKey: Self.hapticsKey) as? Bool ?? true }
    var baselineRuleVersion: Int { defaults.integer(forKey: Self.baselineKey) }

    func setCelebrationsEnabled(_ on: Bool) { defaults.set(on, forKey: Self.celebrationsKey) }
    func setHapticsEnabled(_ on: Bool) { defaults.set(on, forKey: Self.hapticsKey) }
    func setBaselineRuleVersion(_ v: Int) { defaults.set(v, forKey: Self.baselineKey) }

    func removeAll() {
        for key in [Self.celebrationsKey, Self.hapticsKey, Self.baselineKey] { defaults.removeObject(forKey: key) }
    }
}

// MARK: Loader

/// Everything one evaluation needs. Counts, days and dates only.
struct TallyAchievementLoad: Sendable {
    var achievements: TallyAchievementInput
    var streaks: TallyStreakInput
    /// This week's Daily Review ring (Tally Rings), used to record a week whose goal is reached.
    var weekRing: TallyRingProgress
}

/// Reads what achievements and streaks need. Reads only, never the whole transaction history:
/// review rows (one per reviewed day), this week's and this month's Tally Daily states, the states
/// of the current run of reviewed days (in bounded batches), check-ins, and statements not yet
/// recorded as reconciled.
@MainActor
enum TallyAchievementLoader {
    static func load(context: ModelContext, dailyReviews: DailyReviewRepository, statementRepository: StatementRepository,
                     store: any TallyAchievementRecordStore, now: Date, calendar: Calendar, firstWeekday: Int,
                     weeklyGoal: Int?) throws -> TallyAchievementLoad {
        let today = DayKey(now, calendar: calendar)
        let rows = try dailyReviews.allReviews()
        let reviews = rows.map { reviewFact($0, calendar: calendar) }
        // The same tracking start as Tally Rings: the first day with a review, started or confirmed.
        let trackingStart = rows.map(\.dayKey).min().map { min($0, today) }

        // This week, with Tally Rings' own rule and goal.
        let week = TallyRingsService.week(containing: today, firstWeekday: firstWeekday)
        var states = try dailyReviews.summaries(from: week.start, through: week.end, today: today, calendar: calendar).mapValues(\.state)
        let ring = TallyRingsService.dailyReview(TallyRingsInput(today: today, firstWeekday: firstWeekday, weeklyGoal: weeklyGoal,
                                                                 trackingStart: trackingStart, weekStates: states, statements: [],
                                                                 checkIns: [], preferredCurrency: ""))

        // The current streak: states only for the run of confirmed days ending today or yesterday.
        let confirmed = TallyStreakService.confirmedDays(reviews)
        let end = TallyStreakService.streakEnd(today: today, todayState: states[today])
        if let run = TallyStreakService.candidateRun(confirmed: confirmed, end: end) {
            try fill(&states, from: run.start, through: end, dailyReviews: dailyReviews, today: today, calendar: calendar)
        }
        // This month, from the tracking start.
        var monthStates: [DayKey: DailyDayState] = [:]
        if let start = trackingStart {
            let first = max(today.firstOfMonth, start)
            if first <= today {
                try fill(&states, from: first, through: today, dailyReviews: dailyReviews, today: today, calendar: calendar)
                var d = first
                while d <= today { monthStates[d] = states[d]; d = d.adding(days: 1) }
            }
        }

        let checkIns = try context.fetch(FetchDescriptor<MonthlySnapshot>()).map {
            RingCheckInInput(month: $0.month, currencyCode: $0.currencyCode, recordedAt: $0.recordedAt)
        }
        let facts = try store.allFacts()

        // Statements: once recorded as reconciled, a statement isn't read again.
        let statements = try context.fetch(FetchDescriptor<ImportedStatement>())
        let recorded = store.isDurable ? Set(facts.filter { $0.kind == .reconciledStatement }.map(\.key)) : []
        let pending = statements.filter { !$0.fingerprint.isEmpty && !recorded.contains(TallyAchievementKeys.statement($0.fingerprint)) }
        let fingerprints = Dictionary(pending.map { ($0.id, $0.fingerprint) }, uniquingKeysWith: { a, _ in a })
        let inputs = try TallyRingsLoader.statementInputs(pending, measuring: Set(pending.map(\.id)), context: context,
                                                          statementRepository: statementRepository, calendar: calendar)
        let reconciled = inputs.filter { TallyRingsService.status(of: $0) == .reconciled }
            .compactMap { i in fingerprints[i.id].map { AchievementStatementFact(statementId: i.id, fingerprint: $0) } }

        let changedDay = states.filter { $0.value.needsAnotherReview }.keys.max()
        let achievements = TallyAchievementInput(today: today, reviews: reviews, checkIns: checkIns, reconciledNow: reconciled,
                                                 hasStatements: !statements.isEmpty, facts: facts, canRecordFacts: store.isDurable,
                                                 weeklyGoal: weeklyGoal, dayNeedingAnotherLook: changedDay)
        let streaks = TallyStreakInput(today: today, trackingStart: trackingStart, reviews: reviews, states: states,
                                       monthStates: monthStates, weekRing: ring, qualifyingWeeks: nil, comebacks: nil)
        return TallyAchievementLoad(achievements: achievements, streaks: streaks, weekRing: ring)
    }

    /// A review row as achievements see it. A day only started has no confirmation. The days a
    /// confirmation was made on use the time zone the day was reviewed in.
    static func reviewFact(_ r: DailyReviewRecord, calendar: Calendar) -> AchievementReviewFact {
        guard r.status == .reviewed, let first = r.firstReviewedAt ?? r.reviewedAt else {
            return AchievementReviewFact(day: r.dayKey, firstConfirmedAt: nil, firstConfirmedOn: nil, lastConfirmedOn: nil)
        }
        let zone = DailyDayCalendar.calendar(for: r, base: calendar)
        return AchievementReviewFact(day: r.dayKey, firstConfirmedAt: first, firstConfirmedOn: DayKey(first, calendar: zone),
                                     lastConfirmedOn: r.reviewedAt.map { DayKey($0, calendar: zone) })
    }

    /// Adds Tally Daily states for the days from `first` through `last` that aren't known yet, in
    /// batches of at most `DailyReviewRepository.maximumDays` (one date-range fetch each).
    static func fill(_ states: inout [DayKey: DailyDayState], from first: DayKey, through last: DayKey,
                     dailyReviews: DailyReviewRepository, today: DayKey, calendar: Calendar) throws {
        var start = first
        while start <= last {
            let batchEnd = min(last, start.adding(days: DailyReviewRepository.maximumDays - 1))
            var missing = false
            var d = start
            while d <= batchEnd { if states[d] == nil { missing = true; break }; d = d.adding(days: 1) }
            if missing {
                for (day, s) in try dailyReviews.summaries(from: start, through: batchEnd, today: today, calendar: calendar) where states[day] == nil {
                    states[day] = s.state
                }
            }
            start = batchEnd.adding(days: 1)
        }
    }
}

// MARK: Celebration

/// Unlocks shown together, once. A replay (from an achievement's detail) never changes anything.
struct TallyCelebrationDigest: Identifiable, Equatable, Sendable {
    var id = UUID()
    var achievements: [TallyAchievementID]
    var isReplay = false

    var definitions: [TallyAchievementDefinition] { achievements.map(TallyAchievementService.definition) }

    var headline: String {
        achievements.count == 1 ? "Achievement earned" : "\(achievements.count) achievements earned"
    }

    var message: String {
        guard let first = definitions.first else { return "" }
        if achievements.count == 1 { return "\(first.name): \(first.summary)" }
        return "Including \(first.name). Small habits, a clearer picture."
    }
}

// MARK: Center

/// Achievements and streaks for the whole app. Recalculated only when its key changes (a save, a
/// new day, a recorded fact, a different goal), never on an ordinary redraw. Records facts as they
/// happen and queues unlocks; a digest is shown only when nothing else is on screen.
@MainActor
@Observable
final class TallyAchievementCenter {
    struct Key: Equatable {
        var saveGeneration: Int
        var factGeneration: Int
        var day: DayKey
        var transactionCount: Int
        var weeklyGoal: Int?
        var firstWeekday: Int
    }

    let store: any TallyAchievementRecordStore
    let preferences: TallyAchievementPreferences
    private(set) var snapshot: TallyAchievementSnapshot?
    private(set) var streaks: TallyStreakSummary?
    /// Earned and not yet celebrated, oldest first.
    private(set) var pending: [TallyAchievementID] = []
    /// The digest on screen, if any.
    private(set) var presented: TallyCelebrationDigest?
    /// Bumped when a fact is recorded, so the next refresh reads it.
    private(set) var factGeneration = 0
    /// Opens the achievements screen on Home (from a celebration).
    var showGallery = false
    private(set) var celebrationsEnabled: Bool
    private(set) var hapticsEnabled: Bool
    private var lastKey: Key?
    /// Whether achievements were worked out yet in this launch (see `apply`).
    private var evaluatedThisLaunch = false
    /// Set before a restore: the next evaluation saves what it finds as restored, without celebrations.
    private var silentOrigin: TallyAchievementOrigin?

    init(store: any TallyAchievementRecordStore, preferences: TallyAchievementPreferences) {
        self.store = store
        self.preferences = preferences
        self.celebrationsEnabled = preferences.celebrationsEnabled
        self.hapticsEnabled = preferences.hapticsEnabled
    }

    var canRecordFacts: Bool { store.isDurable }

    func refresh(key: Key, now: Date, load: () throws -> TallyAchievementLoad) {
        guard key != lastKey else { return }
        // A read that fails changes nothing; the next save or day tries again.
        guard let loaded = try? load() else { return }
        lastKey = key
        apply(loaded, now: now)
    }

    /// Records facts seen in this load (a week whose goal is reached, statements reconciled now),
    /// evaluates, saves newly earned achievements and queues the ones to celebrate.
    func apply(_ load: TallyAchievementLoad, now: Date) {
        var input = load.achievements
        if store.isDurable {
            var observed: [TallyAchievementFact] = []
            if let week = TallyAchievementService.weekFact(ring: load.weekRing, now: now) { observed.append(week) }
            observed += TallyAchievementService.statementFacts(input.reconciledNow, now: now)
            let known = Set(input.facts.map(\.key))
            observed = observed.filter { !known.contains($0.key) }
            if !observed.isEmpty, (try? store.insert(observed)) != nil, let all = try? store.allFacts() { input.facts = all }
        }

        var snap = TallyAchievementService.evaluate(input)
        // Achievements found the first time they're worked out are history, not news, so they're saved
        // without a celebration. With a store that doesn't outlive the launch, that's every launch's
        // first evaluation, so nothing earned earlier is celebrated twice.
        let firstRun = preferences.baselineRuleVersion < TallyAchievementService.ruleVersion || (!store.isDurable && !evaluatedThisLaunch)
        evaluatedThisLaunch = true
        let origin: TallyAchievementOrigin = silentOrigin ?? (firstRun ? .existingHistory : .live)
        let earned = TallyAchievementService.earnedFacts(for: snap, now: now, origin: origin, celebrate: celebrationsEnabled)
        if !earned.isEmpty, (try? store.insert(earned)) != nil, let all = try? store.allFacts() {
            input.facts = all
            snap = TallyAchievementService.evaluate(input)
        }
        if firstRun { preferences.setBaselineRuleVersion(TallyAchievementService.ruleVersion) }
        silentOrigin = nil

        var streakInput = load.streaks
        if store.isDurable {
            streakInput.qualifyingWeeks = Set(input.facts.filter { $0.kind == .qualifyingWeek }.map(\.key)).count
            streakInput.comebacks = Set(input.facts.filter { $0.kind == .comeback }.map(\.key)).count
        }
        snapshot = snap
        streaks = TallyStreakService.summary(streakInput)
        pending = celebrationsEnabled ? Self.uncelebrated(input.facts) : []
    }

    static func uncelebrated(_ facts: [TallyAchievementFact]) -> [TallyAchievementID] {
        var seen = Set<TallyAchievementID>()
        return facts.filter { $0.kind == .earned && $0.celebratedAt == nil }
            .sorted { $0.occurredAt < $1.occurredAt }
            .compactMap(\.achievement)
            .filter { seen.insert($0).inserted }
    }

    // MARK: Events (recorded when they happen; never from opening a screen)

    /// A day was confirmed. Counts toward Back on Track only if Daily Tally showed it as changed.
    func didConfirmReview(_ confirmation: DailyConfirmation, now: Date) {
        guard let fact = TallyAchievementService.recheckFact(day: confirmation.day, previous: confirmation.previous, now: now) else { return }
        record([fact])
    }

    /// A catch-up session ended with its summary. The same session never counts twice.
    func didFinishCatchUp(sessionId: UUID, events: [MomentumCompletionEvent], now: Date) {
        guard let fact = TallyAchievementService.comebackFact(sessionId: sessionId, events: events, now: now) else { return }
        record([fact])
    }

    /// An encrypted backup file was saved (not a CSV export, and not a cancelled export).
    func didExportEncryptedBackup(now: Date, calendar: Calendar) {
        record([TallyAchievementService.backupFact(day: DayKey(now, calendar: calendar), now: now)])
    }

    /// Call before a restore: achievements found from restored records are saved without celebrations.
    func prepareForRestore() {
        silentOrigin = .restored
        factGeneration &+= 1
    }

    private func record(_ facts: [TallyAchievementFact]) {
        guard store.isDurable else { return }
        if ((try? store.insert(facts)) ?? 0) > 0 { factGeneration &+= 1 }
    }

    // MARK: Celebrations

    /// Turning celebrations off also marks anything waiting as shown, so nothing pops up later.
    func setCelebrationsEnabled(_ on: Bool, now: Date) {
        celebrationsEnabled = on
        preferences.setCelebrationsEnabled(on)
        if !on { markPendingCelebrated(now: now) }
    }

    func setHapticsEnabled(_ on: Bool) {
        hapticsEnabled = on
        preferences.setHapticsEnabled(on)
    }

    /// Shows waiting unlocks as one digest, only when the caller says nothing else is on screen
    /// (no sheet, no editor, no guide, unlocked, on Home).
    func presentIfReady(isIdle: Bool) {
        guard isIdle, presented == nil, celebrationsEnabled, !pending.isEmpty else { return }
        presented = TallyCelebrationDigest(achievements: pending)
    }

    /// Continue: the digest's unlocks are never shown again (unless replayed).
    func finishCelebration(now: Date) {
        guard let digest = presented else { return }
        presented = nil
        guard !digest.isReplay else { return }
        try? store.markCelebrated(digest.achievements, at: now)
        pending.removeAll { digest.achievements.contains($0) }
    }

    private func markPendingCelebrated(now: Date) {
        guard !pending.isEmpty else { return }
        try? store.markCelebrated(pending, at: now)
        pending = []
    }

    /// Delete All Data: achievement history and celebration preferences go with everything else.
    func reset() {
        try? store.removeAll()
        preferences.removeAll()
        snapshot = nil
        streaks = nil
        pending = []
        presented = nil
        silentOrigin = nil
        lastKey = nil
        evaluatedThisLaunch = false
        celebrationsEnabled = preferences.celebrationsEnabled
        hapticsEnabled = preferences.hapticsEnabled
        factGeneration &+= 1
    }
}

/// A day the user just confirmed, and how Daily Tally showed it just before.
struct DailyConfirmation: Equatable, Sendable {
    var day: DayKey
    var previous: DailyDayState?
}
