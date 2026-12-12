import Foundation

// Tally Achievements (Momentum Phase 7): medals for financial awareness habits.
//
// Everything in this file is pure and deterministic: no SwiftData, no clock, no UserDefaults.
// Achievements celebrate looking after your records (reviewing days, keeping a weekly rhythm,
// catching up, reconciling, checking in, backing up). They never look at how much was earned,
// spent, saved or owed, or at how many purchases were made, so nothing here can reward spending or
// penalise low income or debt. An achievement is a milestone the user reached once; it is never
// proof that today's records are complete or accurate.
//
// Evidence comes from records TallySeam already keeps (Tally Daily reviews, monthly check-ins,
// statements, judged with Tally Rings' rule) and from facts recorded at the moment they happen
// (`TallyAchievementFact`: a week whose goal was reached, a finished catch-up session, a changed day
// reviewed again, an encrypted backup exported). Facts hold no amounts, names or documents.

// MARK: Catalog types

enum TallyAchievementCategory: String, CaseIterable, Identifiable, Sendable, Codable {
    case consistency, awareness, recovery, accuracy, protection
    var id: String { rawValue }

    var title: String {
        switch self {
        case .consistency: "Consistency"
        case .awareness: "Financial Awareness"
        case .recovery: "Recovery"
        case .accuracy: "Financial Accuracy"
        case .protection: "Data Protection"
        }
    }

    var systemImage: String {
        switch self {
        case .consistency: "calendar"
        case .awareness: "eye"
        case .recovery: "arrow.uturn.backward"
        case .accuracy: "checkmark.seal"
        case .protection: "lock.shield"
        }
    }
}

enum TallyAchievementID: String, CaseIterable, Identifiable, Sendable, Codable {
    case firstStitch = "first-stitch"
    case gettingStarted = "getting-started"
    case momentum = "momentum"
    case steadySteps = "steady-steps"
    case centuryClub = "century-club"
    case halfwayThere = "halfway-there"
    case yearOfClarity = "year-of-clarity"
    case weeklyRhythm = "weekly-rhythm"
    case inTheGroove = "in-the-groove"
    case unstoppable = "unstoppable"
    case theComeback = "the-comeback"
    case backOnTrack = "back-on-track"
    case perfectMatch = "perfect-match"
    case reconciliationPro = "reconciliation-pro"
    case financialClarity = "financial-clarity"
    case monthlyMomentum = "monthly-momentum"
    case dataGuardian = "data-guardian"
    case fullTally = "the-full-tally"

    var id: String { rawValue }
}

/// What an achievement counts. Never money, and never how many purchases were made.
enum TallyAchievementMetric: Equatable, Sendable {
    /// Calendar days the user has confirmed at least once with Daily Tally.
    case reviewedDays
    /// Weeks in which the weekly goal in force at the time was reached during that week.
    case qualifyingWeeks
    /// Catch-up sessions finished with at least `TallyAchievementService.comebackMinimumDays` days reviewed.
    case comebacks
    /// Days that changed after their review and were reviewed again.
    case changedDaysReviewed
    /// Different statements (by document) seen fully reconciled.
    case reconciledStatements
    /// Different months with a balance check-in.
    case checkInMonths
    /// Encrypted backups exported successfully (counted once per day).
    case encryptedBackups
    /// Earned when every listed achievement is earned.
    case combination([TallyAchievementID])
}

/// Where an achievement's next step leads. Every destination is an existing screen, and none of
/// them creates, edits or deletes a transaction by itself.
enum TallyAchievementAction: Equatable, Sendable {
    case reviewToday
    case reviewDay(DayKey)
    case openReviewHistory
    case openCatchUp
    case setWeeklyGoal
    case reconciliationOverview
    case importStatement
    case recordCheckIn
    case exportBackup

    var title: String {
        switch self {
        case .reviewToday: "Open Daily Tally"
        case .reviewDay: "Review the changed day"
        case .openReviewHistory: "Open review history"
        case .openCatchUp: "Open Catch-Up"
        case .setWeeklyGoal: "Choose a weekly goal"
        case .reconciliationOverview: "Review a statement"
        case .importStatement: "Import a statement"
        case .recordCheckIn: "Record a monthly check-in"
        case .exportBackup: "Open Backup & Data"
        }
    }
}

enum TallyMedalShape: String, CaseIterable, Sendable { case round, hexagon, rosette, diamond, shield }
enum TallyMedalTone: String, CaseIterable, Sendable { case bronze, silver, gold, teal, lavender }

/// How a medal is drawn (SwiftUI vectors, see `TallyMedalView`). Original geometric artwork: a
/// stitched border, a tone, an SF Symbol and an optional short label. Never shows financial details.
struct TallyMedalArtwork: Equatable, Sendable {
    var id: String
    var shape: TallyMedalShape
    var tone: TallyMedalTone
    var symbol: String?
    var glyph: String?
}

struct TallyAchievementDefinition: Identifiable, Equatable, Sendable {
    var id: TallyAchievementID
    var name: String
    /// What it celebrates, in one sentence.
    var summary: String
    /// The exact rule, in words.
    var requirement: String
    var category: TallyAchievementCategory
    var metric: TallyAchievementMetric
    /// The denominator. Always at least 1.
    var target: Int
    var unit: String
    var unitPlural: String
    var artwork: TallyMedalArtwork
    var ruleVersion: Int
    /// Needs facts that exist only if they're recorded when they happen (schema 10.0.0).
    var needsRecordedFacts: Bool
    /// How it's counted and what doesn't count.
    var evidenceNote: String
    var action: TallyAchievementAction?

    func units(_ n: Int) -> String { "\(n) \(n == 1 ? unit : unitPlural)" }
}

// MARK: Facts

enum TallyAchievementFactKind: String, Codable, CaseIterable, Sendable {
    case earned, qualifyingWeek, comeback, changedDayReviewed, reconciledStatement, encryptedBackup
}

enum TallyAchievementOrigin: String, Codable, CaseIterable, Sendable {
    /// Earned while using this version.
    case live
    /// Already earned from history the first time achievements were worked out on this iPhone.
    case existingHistory
    /// Came from a backup, or was earned from restored records.
    case restored
}

/// One stored achievement fact. Ids, days, dates and small counts only: no amounts, balances,
/// merchants, titles, notes, account names, file names or document contents.
struct TallyAchievementFact: Codable, Equatable, Sendable, Identifiable {
    var id: UUID
    /// Unique. Writing a fact whose key is already stored changes nothing.
    var key: String
    var kind: TallyAchievementFactKind
    /// `earned` facts only.
    var achievementId: String?
    var occurredAt: Date
    var ruleVersion: Int
    /// `earned` facts: when the unlock was shown, or deliberately not shown.
    var celebratedAt: Date?
    var origin: TallyAchievementOrigin
    /// The week's first day, or the day reviewed again.
    var evidenceDay: DayKey?
    /// A catch-up session id or a statement id.
    var evidenceId: UUID?
    /// The weekly goal in force that week, or the days reviewed in a session.
    var evidenceCount: Int?

    init(id: UUID = UUID(), key: String, kind: TallyAchievementFactKind, achievementId: String? = nil, occurredAt: Date,
         ruleVersion: Int = TallyAchievementService.ruleVersion, celebratedAt: Date? = nil, origin: TallyAchievementOrigin = .live,
         evidenceDay: DayKey? = nil, evidenceId: UUID? = nil, evidenceCount: Int? = nil) {
        self.id = id; self.key = key; self.kind = kind; self.achievementId = achievementId; self.occurredAt = occurredAt
        self.ruleVersion = ruleVersion; self.celebratedAt = celebratedAt; self.origin = origin; self.evidenceDay = evidenceDay
        self.evidenceId = evidenceId; self.evidenceCount = evidenceCount
    }

    var achievement: TallyAchievementID? { achievementId.flatMap(TallyAchievementID.init(rawValue:)) }
}

/// The unique key of each kind of fact.
enum TallyAchievementKeys {
    static func earned(_ id: TallyAchievementID) -> String { "earned.\(id.rawValue)" }
    static func week(_ start: DayKey) -> String { "week.\(start.string)" }
    static func comeback(_ session: UUID) -> String { "comeback.\(session.uuidString.lowercased())" }
    static func recheck(_ day: DayKey) -> String { "recheck.\(day.string)" }
    /// By document fingerprint (SHA-256 of the file, already stored with the statement), so importing
    /// the same file again never counts twice.
    static func statement(_ fingerprint: String) -> String { "statement.\(fingerprint.lowercased())" }
    static func backup(_ day: DayKey) -> String { "backup.\(day.string)" }
}

// MARK: Inputs

/// One reviewed day, as achievements and streaks need it. No records and no amounts.
struct AchievementReviewFact: Equatable, Sendable {
    var day: DayKey
    /// When the day was first confirmed (nil for a day only started).
    var firstConfirmedAt: Date?
    /// The days the first and the latest confirmation were made on, in the time zone they were made in.
    var firstConfirmedOn: DayKey?
    var lastConfirmedOn: DayKey?

    var wasConfirmed: Bool { firstConfirmedAt != nil }
}

/// A statement that is fully reconciled right now (Tally Rings' rule, `TallyRingsService.status`).
struct AchievementStatementFact: Equatable, Sendable {
    var statementId: UUID
    var fingerprint: String
}

struct TallyAchievementInput: Sendable {
    var today: DayKey
    var reviews: [AchievementReviewFact]
    var checkIns: [RingCheckInInput]
    /// Statements fully reconciled right now (only those not already recorded need to be passed).
    var reconciledNow: [AchievementStatementFact]
    var hasStatements: Bool
    var facts: [TallyAchievementFact]
    /// false while facts can't be kept between launches: achievements that need them are "coming later".
    var canRecordFacts: Bool
    /// The personal weekly goal (Tally Rings); nil for no goal.
    var weeklyGoal: Int?
    /// A day that needs another look right now, if any (for Back on Track's next step).
    var dayNeedingAnotherLook: DayKey?
}

// MARK: Progress

enum TallyAchievementAvailability: Equatable, Sendable {
    case available
    /// Doesn't apply to how TallySeam is used yet (no weekly goal, no statements). Never a failure.
    case needsSetup(String)
    /// Needs history this build can't keep yet.
    case comingLater(String)

    var isAvailable: Bool { self == .available }
    var note: String? {
        switch self {
        case .available: nil
        case .needsSetup(let s), .comingLater(let s): s
        }
    }
}

struct TallyAchievementEvidenceLine: Equatable, Sendable, Identifiable {
    var label: String
    var value: String
    var id: String { label }
}

struct TallyAchievementProgress: Identifiable, Equatable, Sendable {
    var definition: TallyAchievementDefinition
    /// Progress toward the target, 0…target.
    var count: Int
    var isEarned: Bool
    /// When it was earned, when reliably known.
    var earnedAt: Date?
    var origin: TallyAchievementOrigin?
    var availability: TallyAchievementAvailability
    var evidence: [TallyAchievementEvidenceLine]
    /// The next step, if one helps.
    var action: TallyAchievementAction?

    var id: TallyAchievementID { definition.id }
    var target: Int { definition.target }
    var remaining: Int { max(0, target - count) }
    /// 0…1. Never from a zero denominator.
    var fraction: Double { target <= 0 ? 0 : Double(min(max(count, 0), target)) / Double(target) }

    var progressText: String {
        if isEarned { return "Earned" }
        if case .comingLater = availability { return "Coming later" }
        return "\(count) of \(definition.units(target))"
    }

    /// Spoken by VoiceOver: state in words, never colour or shape alone.
    var accessibilityValue: String {
        if isEarned { return "Earned. \(definition.summary)" }
        switch availability {
        case .comingLater(let note): return "Not available yet. \(note)"
        case .needsSetup(let note): return "Locked. \(note)"
        case .available: return "Locked. \(count) of \(definition.units(target)). \(definition.requirement)"
        }
    }
}

struct TallyAchievementSnapshot: Equatable, Sendable {
    var asOf: DayKey
    /// Catalog order.
    var achievements: [TallyAchievementProgress]

    var earnedCount: Int { achievements.filter(\.isEarned).count }
    var total: Int { achievements.count }

    func progress(_ id: TallyAchievementID) -> TallyAchievementProgress? { achievements.first { $0.id == id } }

    func filtered(_ category: TallyAchievementCategory?) -> [TallyAchievementProgress] {
        guard let category else { return achievements }
        return achievements.filter { $0.definition.category == category }
    }

    /// Most recently earned first; ones without a known date last.
    var recent: [TallyAchievementProgress] {
        Array(achievements.filter(\.isEarned).sorted { a, b in
            switch (a.earnedAt, b.earnedAt) {
            case let (x?, y?): return x != y ? x > y : a.definition.target > b.definition.target
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return false
            }
        }.prefix(3))
    }

    /// Closest to being earned first. Only achievements that can be worked toward now.
    var upcoming: [TallyAchievementProgress] {
        Array(achievements.filter { !$0.isEarned && $0.availability.isAvailable }
            .sorted { a, b in a.fraction != b.fraction ? a.fraction > b.fraction : a.remaining < b.remaining }
            .prefix(3))
    }

    /// Earned now but not yet saved as earned: the caller records them (and may celebrate them).
    var unrecordedEarned: [TallyAchievementProgress] = []

    /// Nothing to show yet (a new user).
    var isEmpty: Bool { earnedCount == 0 && achievements.allSatisfy { $0.count == 0 } }
}

// MARK: Service

enum TallyAchievementService {
    /// The rule version saved with every fact. Bump it when a rule changes meaning; earlier facts keep theirs.
    static let ruleVersion = 1
    /// Days reviewed during a catch-up session for it to count as a comeback.
    static let comebackMinimumDays = 3
    /// At most this many facts are kept in all. Event facts stop at `maximumEventFacts`, which leaves
    /// room for one earned fact per achievement, so earned facts are always written.
    static let maximumFacts = 10_000
    static var maximumEventFacts: Int { maximumFacts - TallyAchievementID.allCases.count }

    static let reviewedDaysNote = "Counts each calendar day you closed with Daily Tally at least once: everything recorded, no spending, or no activity. Days reviewed in a catch-up count. A day that changes later stays counted. Opening a screen never counts."

    static let catalog: [TallyAchievementDefinition] = [
        day(.firstStitch, "First Stitch", 1, "You reviewed your first day.", "Review one day with Daily Tally.",
            TallyMedalArtwork(id: "stitched-t", shape: .round, tone: .teal, symbol: nil, glyph: "T")),
        day(.gettingStarted, "Getting Started", 3, "Three days looked over.", "Review 3 different days with Daily Tally.",
            TallyMedalArtwork(id: "sunrise-3", shape: .round, tone: .bronze, symbol: "sunrise.fill", glyph: "3")),
        day(.momentum, "Momentum", 7, "A week's worth of days reviewed.", "Review 7 different days with Daily Tally.",
            TallyMedalArtwork(id: "flame-7", shape: .hexagon, tone: .bronze, symbol: "flame.fill", glyph: "7")),
        day(.steadySteps, "Steady Steps", 30, "A month's worth of days reviewed.", "Review 30 different days with Daily Tally.",
            TallyMedalArtwork(id: "rising-path-30", shape: .hexagon, tone: .silver, symbol: "chart.line.uptrend.xyaxis", glyph: "30")),
        day(.centuryClub, "Century Club", 100, "One hundred days reviewed.", "Review 100 different days with Daily Tally.",
            TallyMedalArtwork(id: "centennial-100", shape: .rosette, tone: .silver, symbol: nil, glyph: "100")),
        day(.halfwayThere, "Halfway There", 180, "Half a year of days reviewed.", "Review 180 different days with Daily Tally.",
            TallyMedalArtwork(id: "half-sun-180", shape: .rosette, tone: .gold, symbol: "circle.lefthalf.filled", glyph: "180")),
        day(.yearOfClarity, "A Year of Clarity", 365, "A full year of days reviewed.", "Review 365 different days with Daily Tally.",
            TallyMedalArtwork(id: "sun-365", shape: .rosette, tone: .gold, symbol: "sun.max.fill", glyph: "365")),
        week(.weeklyRhythm, "Weekly Rhythm", 1, "You reached your weekly goal.", "Reach your Tally Rings weekly goal in one week.",
             TallyMedalArtwork(id: "calendar-week", shape: .round, tone: .teal, symbol: "calendar", glyph: nil)),
        week(.inTheGroove, "In the Groove", 4, "Four weeks on rhythm.", "Reach your weekly goal in 4 different weeks.",
             TallyMedalArtwork(id: "waves-4", shape: .hexagon, tone: .teal, symbol: "waveform.path", glyph: "4")),
        week(.unstoppable, "Unstoppable", 12, "Twelve weeks on rhythm.", "Reach your weekly goal in 12 different weeks.",
             TallyMedalArtwork(id: "infinity-12", shape: .rosette, tone: .teal, symbol: "infinity", glyph: "12")),
        TallyAchievementDefinition(
            id: .theComeback, name: "The Comeback", summary: "You caught up after time away.",
            requirement: "Finish a Catch-Up session with at least \(comebackMinimumDays) days reviewed during it. Days you skip stay skipped and don't count.",
            category: .recovery, metric: .comebacks, target: 1, unit: "session", unitPlural: "sessions",
            artwork: TallyMedalArtwork(id: "recovery-arrow", shape: .round, tone: .lavender, symbol: "arrow.uturn.backward", glyph: nil),
            ruleVersion: 1, needsRecordedFacts: true,
            evidenceNote: "Recorded when a Catch-Up session ends with every day reviewed or skipped, and at least \(comebackMinimumDays) reviewed during it. The same session never counts twice.",
            action: .openCatchUp),
        TallyAchievementDefinition(
            id: .backOnTrack, name: "Back on Track", summary: "You looked again at a day that changed.",
            requirement: "Review a day again after its records changed (a day marked “Needs another look”).",
            category: .recovery, metric: .changedDaysReviewed, target: 1, unit: "day", unitPlural: "days",
            artwork: TallyMedalArtwork(id: "circle-path", shape: .round, tone: .lavender, symbol: "arrow.triangle.2.circlepath", glyph: nil),
            ruleVersion: 1, needsRecordedFacts: true,
            evidenceNote: "Recorded when you confirm a day that Daily Tally showed as changed since its review. Confirming an unchanged day again doesn't count.",
            action: .openReviewHistory),
        TallyAchievementDefinition(
            id: .perfectMatch, name: "Perfect Match", summary: "A statement fully reconciled.",
            requirement: "Fully reconcile one imported statement: every line decided, at least one tied to your records, every linked transaction still there, and the balance proven.",
            category: .accuracy, metric: .reconciledStatements, target: 1, unit: "statement", unitPlural: "statements",
            artwork: TallyMedalArtwork(id: "connected-records", shape: .diamond, tone: .lavender, symbol: "link", glyph: nil),
            ruleVersion: 1, needsRecordedFacts: false,
            evidenceNote: "Uses Tally Rings' reconciliation rule. Importing, or skipping every line, isn't enough. The same document imported again counts once.",
            action: .reconciliationOverview),
        TallyAchievementDefinition(
            id: .reconciliationPro, name: "Reconciliation Pro", summary: "Ten statements fully reconciled.",
            requirement: "Fully reconcile 10 different imported statements.",
            category: .accuracy, metric: .reconciledStatements, target: 10, unit: "statement", unitPlural: "statements",
            artwork: TallyMedalArtwork(id: "statement-10", shape: .diamond, tone: .gold, symbol: "doc.text.magnifyingglass", glyph: "10"),
            ruleVersion: 1, needsRecordedFacts: false,
            evidenceNote: "Each different document counts once, using Tally Rings' reconciliation rule.",
            action: .reconciliationOverview),
        TallyAchievementDefinition(
            id: .financialClarity, name: "Financial Clarity", summary: "Your first monthly check-in.",
            requirement: "Record one monthly balance check-in.",
            category: .awareness, metric: .checkInMonths, target: 1, unit: "month", unitPlural: "months",
            artwork: TallyMedalArtwork(id: "balance-scale", shape: .round, tone: .gold, symbol: "scalemass.fill", glyph: nil),
            ruleVersion: 1, needsRecordedFacts: false,
            evidenceNote: "Counts check-ins you enter yourself. What they say doesn't matter: a check-in with debt counts the same as one without.",
            action: .recordCheckIn),
        TallyAchievementDefinition(
            id: .monthlyMomentum, name: "Monthly Momentum", summary: "Check-ins for six different months.",
            requirement: "Record monthly check-ins for 6 different months.",
            category: .awareness, metric: .checkInMonths, target: 6, unit: "month", unitPlural: "months",
            artwork: TallyMedalArtwork(id: "months-6", shape: .hexagon, tone: .gold, symbol: "circle.grid.3x3.fill", glyph: "6"),
            ruleVersion: 1, needsRecordedFacts: false,
            evidenceNote: "Each month counts once, whatever the number of currencies. Amounts are never read.",
            action: .recordCheckIn),
        TallyAchievementDefinition(
            id: .dataGuardian, name: "Data Guardian", summary: "You saved an encrypted backup.",
            requirement: "Export an encrypted backup from Backup & Data and save the file.",
            category: .protection, metric: .encryptedBackups, target: 1, unit: "backup", unitPlural: "backups",
            artwork: TallyMedalArtwork(id: "shield-lock", shape: .shield, tone: .teal, symbol: "lock.fill", glyph: nil),
            ruleVersion: 1, needsRecordedFacts: true,
            evidenceNote: "Recorded only after the file is saved. CSV exports aren't encrypted, so they don't count. TallySeam can't check later where the file went.",
            action: .exportBackup),
        TallyAchievementDefinition(
            id: .fullTally, name: "The Full Tally", summary: "Every rhythm: daily, weekly, monthly and a backup.",
            requirement: "Earn First Stitch, Weekly Rhythm, Financial Clarity and Data Guardian.",
            category: .awareness, metric: .combination([.firstStitch, .weeklyRhythm, .financialClarity, .dataGuardian]), target: 4,
            unit: "achievement", unitPlural: "achievements",
            artwork: TallyMedalArtwork(id: "full-tally", shape: .rosette, tone: .gold, symbol: "sparkles", glyph: "T"),
            ruleVersion: 1, needsRecordedFacts: true,
            evidenceNote: "Statements aren't required, because importing them is optional.",
            action: nil),
    ]

    private static func day(_ id: TallyAchievementID, _ name: String, _ target: Int, _ summary: String, _ requirement: String,
                            _ art: TallyMedalArtwork) -> TallyAchievementDefinition {
        TallyAchievementDefinition(id: id, name: name, summary: summary, requirement: requirement, category: .consistency,
                                   metric: .reviewedDays, target: target, unit: "day", unitPlural: "days", artwork: art, ruleVersion: 1,
                                   needsRecordedFacts: false, evidenceNote: reviewedDaysNote, action: .reviewToday)
    }

    private static func week(_ id: TallyAchievementID, _ name: String, _ target: Int, _ summary: String, _ requirement: String,
                             _ art: TallyMedalArtwork) -> TallyAchievementDefinition {
        TallyAchievementDefinition(id: id, name: name, summary: summary, requirement: requirement, category: .consistency,
                                   metric: .qualifyingWeeks, target: target, unit: "week", unitPlural: "weeks", artwork: art, ruleVersion: 1,
                                   needsRecordedFacts: true,
                                   evidenceNote: "A week counts when the goal in force at the time was reached during that week. Changing the goal never changes which earlier weeks count, and weeks before this version aren't counted because their goal isn't known.",
                                   action: .reviewToday)
    }

    static func definition(_ id: TallyAchievementID) -> TallyAchievementDefinition {
        catalog.first { $0.id == id } ?? catalog[0]
    }

    // MARK: Evaluation

    /// Counts and the dates each count was reached, per metric.
    private struct Tally {
        var dates: [Date?]
        var count: Int { dates.count }
        /// The date the `n`th unit was reached, when known.
        func date(ofNth n: Int) -> Date? { n >= 1 && n <= dates.count ? dates[n - 1] : nil }
    }

    static func evaluate(_ input: TallyAchievementInput) -> TallyAchievementSnapshot {
        // Facts that don't outlive the launch never keep an achievement earned: it then follows the
        // records alone, so it can't be earned now and gone after a restart.
        let earnedFacts = input.canRecordFacts ? earnedFactsById(input.facts) : [:]
        var tallies: [String: Tally] = [:]
        tallies["days"] = Tally(dates: input.reviews.compactMap(\.firstConfirmedAt).sorted())
        func factDates(_ kind: TallyAchievementFactKind) -> Tally {
            var seen = Set<String>()
            let list = input.facts.filter { $0.kind == kind && seen.insert($0.key).inserted }.map(\.occurredAt).sorted()
            return Tally(dates: list)
        }
        tallies["weeks"] = input.canRecordFacts ? factDates(.qualifyingWeek) : Tally(dates: [])
        tallies["comebacks"] = input.canRecordFacts ? factDates(.comeback) : Tally(dates: [])
        tallies["rechecks"] = input.canRecordFacts ? factDates(.changedDayReviewed) : Tally(dates: [])
        tallies["backups"] = input.canRecordFacts ? factDates(.encryptedBackup) : Tally(dates: [])
        tallies["statements"] = statementTally(input)
        tallies["months"] = checkInTally(input.checkIns)

        var results: [TallyAchievementID: TallyAchievementProgress] = [:]
        for d in catalog {
            if case .combination = d.metric { continue }
            let tally: Tally
            switch d.metric {
            case .reviewedDays: tally = tallies["days"] ?? Tally(dates: [])
            case .qualifyingWeeks: tally = tallies["weeks"] ?? Tally(dates: [])
            case .comebacks: tally = tallies["comebacks"] ?? Tally(dates: [])
            case .changedDaysReviewed: tally = tallies["rechecks"] ?? Tally(dates: [])
            case .reconciledStatements: tally = tallies["statements"] ?? Tally(dates: [])
            case .checkInMonths: tally = tallies["months"] ?? Tally(dates: [])
            case .encryptedBackups: tally = tallies["backups"] ?? Tally(dates: [])
            case .combination: continue
            }
            results[d.id] = progress(d, tally: tally, fact: earnedFacts[d.id], input: input)
        }
        for d in catalog {
            guard case .combination(let parts) = d.metric else { continue }
            results[d.id] = combination(d, parts: parts, results: results, fact: earnedFacts[d.id], input: input)
        }
        let ordered = catalog.compactMap { results[$0.id] }
        var snapshot = TallyAchievementSnapshot(asOf: input.today, achievements: ordered)
        snapshot.unrecordedEarned = ordered.filter { $0.isEarned && earnedFacts[$0.id] == nil }
        return snapshot
    }

    /// The earliest earned fact for each known achievement. Unknown ids (from a newer build) are ignored.
    static func earnedFactsById(_ facts: [TallyAchievementFact]) -> [TallyAchievementID: TallyAchievementFact] {
        var result: [TallyAchievementID: TallyAchievementFact] = [:]
        for f in facts where f.kind == .earned {
            guard let id = f.achievement else { continue }
            if let existing = result[id], existing.occurredAt <= f.occurredAt { continue }
            result[id] = f
        }
        return result
    }

    /// Different statements seen reconciled: recorded facts plus any reconciled now and not yet
    /// recorded (dated when they're recorded). Without facts, only what is reconciled now (live).
    private static func statementTally(_ input: TallyAchievementInput) -> Tally {
        var seen = Set<String>()
        var dates: [Date?] = []
        if input.canRecordFacts {
            for f in input.facts.filter({ $0.kind == .reconciledStatement }).sorted(by: { $0.occurredAt < $1.occurredAt }) where seen.insert(f.key).inserted {
                dates.append(f.occurredAt)
            }
        }
        for s in input.reconciledNow where seen.insert(TallyAchievementKeys.statement(s.fingerprint)).inserted {
            dates.append(nil)
        }
        return Tally(dates: dates)
    }

    /// Different months with a check-in, each dated by its earliest recording (currencies count once).
    private static func checkInTally(_ checkIns: [RingCheckInInput]) -> Tally {
        var firstByMonth: [Int: Date] = [:]
        for c in checkIns where (1...12).contains(c.month % 100) {
            if let d = firstByMonth[c.month], d <= c.recordedAt { continue }
            firstByMonth[c.month] = c.recordedAt
        }
        return Tally(dates: firstByMonth.values.sorted())
    }

    private static func progress(_ d: TallyAchievementDefinition, tally: Tally, fact: TallyAchievementFact?,
                                 input: TallyAchievementInput) -> TallyAchievementProgress {
        let count = min(tally.count, d.target)
        let reached = tally.count >= d.target
        var availability = TallyAchievementAvailability.available
        if d.needsRecordedFacts && !input.canRecordFacts {
            availability = .comingLater("This needs achievement history, which this version of TallySeam doesn't keep yet.")
        } else if d.metric == .qualifyingWeeks && input.weeklyGoal == nil {
            availability = .needsSetup("Choose a weekly goal in Tally Rings to work toward this.")
        } else if d.metric == .reconciledStatements && !input.hasStatements && tally.count == 0 {
            availability = .needsSetup("Import a statement to work toward this. Statements are optional.")
        }
        let isEarned = fact != nil || (availability.isAvailable && reached)
        let earnedAt = fact?.occurredAt ?? (reached ? tally.date(ofNth: d.target) : nil)
        return TallyAchievementProgress(definition: d, count: isEarned ? d.target : count, isEarned: isEarned, earnedAt: earnedAt,
                                        origin: fact?.origin, availability: isEarned ? .available : availability,
                                        evidence: evidence(d, tally: tally, input: input),
                                        action: isEarned ? nil : action(d, input: input, availability: availability))
    }

    private static func combination(_ d: TallyAchievementDefinition, parts: [TallyAchievementID],
                                    results: [TallyAchievementID: TallyAchievementProgress], fact: TallyAchievementFact?,
                                    input: TallyAchievementInput) -> TallyAchievementProgress {
        let partResults = parts.compactMap { results[$0] }
        let earnedParts = partResults.filter(\.isEarned)
        let reached = !partResults.isEmpty && earnedParts.count == partResults.count
        let comingLater = partResults.contains { if case .comingLater = $0.availability { true } else { false } }
        let availability: TallyAchievementAvailability = comingLater
            ? .comingLater("Part of this needs achievement history, which this version of TallySeam doesn't keep yet.") : .available
        let dates = earnedParts.compactMap(\.earnedAt)
        let derivedDate = reached && dates.count == earnedParts.count ? dates.max() : nil
        let isEarned = fact != nil || (reached && availability.isAvailable)
        let evidence = partResults.map { TallyAchievementEvidenceLine(label: $0.definition.name, value: $0.isEarned ? "Earned" : "Not yet") }
        let next = partResults.first { !$0.isEarned && $0.availability.isAvailable }?.action
        return TallyAchievementProgress(definition: d, count: isEarned ? d.target : min(earnedParts.count, d.target), isEarned: isEarned,
                                        earnedAt: fact?.occurredAt ?? derivedDate, origin: fact?.origin,
                                        availability: isEarned ? .available : availability, evidence: evidence,
                                        action: isEarned ? nil : next)
    }

    private static func evidence(_ d: TallyAchievementDefinition, tally: Tally, input: TallyAchievementInput) -> [TallyAchievementEvidenceLine] {
        switch d.metric {
        case .reviewedDays:
            return [TallyAchievementEvidenceLine(label: "Days reviewed so far", value: "\(tally.count)")]
        case .qualifyingWeeks:
            var lines = [TallyAchievementEvidenceLine(label: "Weeks with the goal reached", value: "\(tally.count)")]
            lines.append(TallyAchievementEvidenceLine(label: "Weekly goal now", value: input.weeklyGoal.map { "\($0) \($0 == 1 ? "day" : "days")" } ?? "None"))
            return lines
        case .comebacks:
            return [TallyAchievementEvidenceLine(label: "Catch-up sessions counted", value: "\(tally.count)")]
        case .changedDaysReviewed:
            return [TallyAchievementEvidenceLine(label: "Changed days reviewed again", value: "\(tally.count)")]
        case .reconciledStatements:
            return [TallyAchievementEvidenceLine(label: "Statements reconciled", value: "\(tally.count)")]
        case .checkInMonths:
            return [TallyAchievementEvidenceLine(label: "Months with a check-in", value: "\(tally.count)")]
        case .encryptedBackups:
            return [TallyAchievementEvidenceLine(label: "Days with an encrypted backup saved", value: "\(tally.count)")]
        case .combination:
            return []
        }
    }

    private static func action(_ d: TallyAchievementDefinition, input: TallyAchievementInput,
                               availability: TallyAchievementAvailability) -> TallyAchievementAction? {
        if case .comingLater = availability { return nil }
        switch d.metric {
        case .qualifyingWeeks where input.weeklyGoal == nil: return .setWeeklyGoal
        case .reconciledStatements where !input.hasStatements: return .importStatement
        case .changedDaysReviewed: return input.dayNeedingAnotherLook.map { .reviewDay($0) } ?? .openReviewHistory
        default: return d.action
        }
    }

    // MARK: Facts to record

    /// The earned facts to save for achievements earned now. Dated when the milestone was reached,
    /// when known, otherwise `now`. Silent ones (history found on first run, restored, celebrations
    /// off) are saved as already celebrated, so they're never shown as new.
    static func earnedFacts(for snapshot: TallyAchievementSnapshot, now: Date, origin: TallyAchievementOrigin,
                            celebrate: Bool, newId: () -> UUID = UUID.init) -> [TallyAchievementFact] {
        snapshot.unrecordedEarned.map { p in
            let when = min(p.earnedAt ?? now, now)
            return TallyAchievementFact(id: newId(), key: TallyAchievementKeys.earned(p.id), kind: .earned, achievementId: p.id.rawValue,
                                        occurredAt: when, ruleVersion: p.definition.ruleVersion,
                                        celebratedAt: (origin == .live && celebrate) ? nil : now, origin: origin)
        }
    }

    /// A week whose goal is reached right now (Tally Rings' daily review ring for the current week).
    /// nil unless the ring is measured, has a goal, and the goal is reached.
    static func weekFact(ring: TallyRingProgress, now: Date, newId: () -> UUID = UUID.init) -> TallyAchievementFact? {
        guard ring.kind == .dailyReview, ring.availability.isMeasured, let goal = ring.goal, goal.achieved, goal.effectiveTarget >= 1 else { return nil }
        return TallyAchievementFact(id: newId(), key: TallyAchievementKeys.week(ring.period.start), kind: .qualifyingWeek, occurredAt: now,
                                    evidenceDay: ring.period.start, evidenceCount: goal.effectiveTarget)
    }

    /// A finished catch-up session that counts as a comeback: every day reviewed or skipped, and at
    /// least `comebackMinimumDays` reviewed during it (`MomentumCompletionEvent.catchUpSessionFinished`).
    static func comebackFact(sessionId: UUID, events: [MomentumCompletionEvent], now: Date, newId: () -> UUID = UUID.init) -> TallyAchievementFact? {
        for case .catchUpSessionFinished(let reviewed) in events where reviewed >= comebackMinimumDays {
            return TallyAchievementFact(id: newId(), key: TallyAchievementKeys.comeback(sessionId), kind: .comeback, occurredAt: now,
                                        evidenceId: sessionId, evidenceCount: reviewed)
        }
        return nil
    }

    /// A day confirmed while Daily Tally showed it as changed since its review.
    static func recheckFact(day: DayKey, previous: DailyDayState?, now: Date, newId: () -> UUID = UUID.init) -> TallyAchievementFact? {
        guard previous?.needsAnotherReview == true else { return nil }
        return TallyAchievementFact(id: newId(), key: TallyAchievementKeys.recheck(day), kind: .changedDayReviewed, occurredAt: now, evidenceDay: day)
    }

    static func backupFact(day: DayKey, now: Date, newId: () -> UUID = UUID.init) -> TallyAchievementFact {
        TallyAchievementFact(id: newId(), key: TallyAchievementKeys.backup(day), kind: .encryptedBackup, occurredAt: now, evidenceDay: day)
    }

    static func statementFacts(_ reconciled: [AchievementStatementFact], now: Date, newId: () -> UUID = UUID.init) -> [TallyAchievementFact] {
        var seen = Set<String>()
        return reconciled.compactMap { s in
            let key = TallyAchievementKeys.statement(s.fingerprint)
            guard !s.fingerprint.isEmpty, seen.insert(key).inserted else { return nil }
            return TallyAchievementFact(id: newId(), key: key, kind: .reconciledStatement, occurredAt: now, evidenceId: s.statementId)
        }
    }

    // MARK: Validation (restore)

    /// Whether a fact could have been written by TallySeam. Anything else is refused, never trusted.
    static func isWellFormed(_ f: TallyAchievementFact, exportedAt: Date) -> Bool {
        let oldest = Date(timeIntervalSince1970: 946_684_800) // 2000-01-01
        let newest = exportedAt.addingTimeInterval(2 * 86_400)
        guard f.key.count <= 120, !f.key.isEmpty, f.key.allSatisfy({ $0.isASCII && !$0.isWhitespace }),
              f.occurredAt >= oldest, f.occurredAt <= newest,
              f.celebratedAt.map({ $0 >= oldest && $0 <= newest }) ?? true,
              (1...ruleVersion).contains(f.ruleVersion),
              (f.achievementId?.count ?? 0) <= 60,
              (f.evidenceCount ?? 0) >= 0, (f.evidenceCount ?? 0) <= 100_000 else { return false }
        switch f.kind {
        case .earned: return f.achievementId != nil && f.key == "earned.\(f.achievementId ?? "")"
        case .qualifyingWeek: return f.evidenceDay.map { f.key == TallyAchievementKeys.week($0) } ?? false
        case .comeback: return f.evidenceId.map { f.key == TallyAchievementKeys.comeback($0) } ?? false
        case .changedDayReviewed: return f.evidenceDay.map { f.key == TallyAchievementKeys.recheck($0) } ?? false
        case .reconciledStatement: return f.key.hasPrefix("statement.") && f.key.count > "statement.".count
        case .encryptedBackup: return f.evidenceDay.map { f.key == TallyAchievementKeys.backup($0) } ?? false
        }
    }
}
