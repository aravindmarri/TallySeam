import Foundation

// Tally Rings (Momentum Phase 4): three rings for recurring review habits.
//
//   Daily Review      (teal)     days reviewed this week, from Tally Daily (Phase 3)
//   Statements        (lavender) recent imported statements fully reconciled
//   Balance Check-In  (gold)     this month's balance check-in, per tracked currency
//
// Everything here is pure and deterministic. It never looks at how much was earned, spent, owed or
// saved, so the rings can't reward spending or penalise low income or debt. A ring with nothing to
// measure says so explicitly; a zero denominator is never shown as complete. The rings are not a
// score, are never added together, and are separate from Tally Confidence.

// MARK: Model

enum TallyRingKind: String, CaseIterable, Identifiable, Sendable, Codable {
    case dailyReview, statementReconciliation, balanceReview
    var id: String { rawValue }

    var title: String {
        switch self {
        case .dailyReview: "Daily Review"
        case .statementReconciliation: "Statements"
        case .balanceReview: "Balance Check-In"
        }
    }

    /// Shown next to every ring so it's recognisable without colour.
    var systemImage: String {
        switch self {
        case .dailyReview: "sun.horizon.fill"
        case .statementReconciliation: "doc.text.magnifyingglass"
        case .balanceReview: "scalemass.fill"
        }
    }

    var completionMessage: String {
        switch self {
        case .dailyReview: "Your daily review is complete."
        case .statementReconciliation: "Your imported statements are reconciled."
        case .balanceReview: "Your balance review is up to date."
        }
    }
}

/// Whether a ring can be measured right now.
enum TallyRingAvailability: Equatable, Sendable {
    case measured
    /// Applies, but there's nothing to measure yet (for example no daily review so far).
    case awaiting(String)
    /// Doesn't apply to how this person uses TallySeam (for example no statements imported).
    case notApplicable(String)

    var isMeasured: Bool { self == .measured }
    var reason: String? {
        switch self {
        case .measured: nil
        case .awaiting(let r), .notApplicable(let r): r
        }
    }
}

/// The days a ring covers (inclusive).
struct TallyRingPeriod: Equatable, Sendable {
    enum Kind: String, Sendable { case week, recentWindow, month }
    var kind: Kind
    var start: DayKey
    var end: DayKey
}

/// One fact behind a ring, in words ("Lines reviewed", "14 of 16").
struct TallyRingEvidence: Equatable, Sendable, Identifiable {
    var label: String
    var value: String
    var id: String { label }
}

/// Where a ring's next step leads. Every destination is an existing screen.
enum TallyRingAction: Equatable, Sendable {
    case reviewDay(DayKey)
    case openStatement(UUID)
    case reconciliationOverview
    case importStatement
    case recordBalanceCheckIn
}

struct TallyRingRecommendation: Equatable, Sendable {
    var action: TallyRingAction
    var title: String
    var detail: String
}

/// The optional personal weekly goal for the Daily Review ring. Kept apart from coverage: meeting
/// the goal never makes the week "reviewed".
struct TallyRingGoal: Equatable, Sendable {
    /// The goal as chosen (1–7 days).
    var target: Int
    /// The goal for this week: lower in the first week if fewer days were tracked (never above `target`).
    var effectiveTarget: Int
    var achieved: Bool
    /// Days left this week that could still be reviewed (today, if not reviewed yet, and later days).
    var remainingDays: Int
    /// Reviews still needed to meet the goal (0 once achieved).
    var remainingNeeded: Int
    var canStillBeMet: Bool { achieved || remainingDays >= remainingNeeded }
}

struct TallyRingProgress: Equatable, Sendable, Identifiable {
    var kind: TallyRingKind
    var availability: TallyRingAvailability
    var period: TallyRingPeriod
    /// Units done. Never more than `total`.
    var completed: Int
    /// Units that apply. 0 only when the ring isn't measured.
    var total: Int
    /// Short label for Home ("3 of 4 days so far").
    var summary: String
    var explanation: String
    var evidence: [TallyRingEvidence]
    var recommendation: TallyRingRecommendation?
    /// Daily Review only.
    var goal: TallyRingGoal?
    /// Why a ring that could be complete isn't (a day changed after review), in words.
    var reopenedReason: String?

    var id: TallyRingKind { kind }

    /// Completed over total, 0…1; nil when not measured. Never derived from a zero denominator.
    var coverageFraction: Double? {
        guard availability.isMeasured, total > 0 else { return nil }
        return Double(min(max(completed, 0), total)) / Double(total)
    }

    /// What the ring draws: progress toward the personal goal when there is one, otherwise coverage.
    var ringFraction: Double? {
        guard availability.isMeasured else { return nil }
        if let g = goal, g.effectiveTarget > 0 { return Double(min(completed, g.effectiveTarget)) / Double(g.effectiveTarget) }
        return coverageFraction
    }

    var isComplete: Bool {
        guard availability.isMeasured, total > 0 else { return false }
        if let g = goal { return g.achieved }
        return completed >= total
    }

    /// Spoken by VoiceOver: never colour or shape alone.
    var accessibilityValue: String {
        guard availability.isMeasured else { return availability.reason ?? "Not measured" }
        var text = summary
        if let g = goal { text += g.achieved ? ". Weekly goal of \(g.target) days reached" : ". Weekly goal \(g.effectiveTarget) days" }
        if isComplete { text += ". Complete" }
        return text
    }
}

struct TallyRingSnapshot: Equatable, Sendable {
    var asOf: DayKey
    var rings: [TallyRingProgress]

    func ring(_ kind: TallyRingKind) -> TallyRingProgress? { rings.first { $0.kind == kind } }

    /// What future widgets, App Intents or a Watch app could show: counts and states only. No
    /// amounts, names, merchants, accounts or dates beyond the day it describes.
    var privacySafeSummary: TallyRingSummary {
        TallyRingSummary(asOf: asOf.string, rings: rings.map {
            TallyRingSummary.Ring(kind: $0.kind, completed: $0.availability.isMeasured ? $0.completed : nil,
                                  total: $0.availability.isMeasured ? $0.total : nil, isComplete: $0.isComplete)
        })
    }
}

/// Privacy-safe ring progress for other clients (Phase 12 widgets, Phase 16 Watch). Not stored or
/// shared anywhere yet.
struct TallyRingSummary: Codable, Equatable, Sendable {
    struct Ring: Codable, Equatable, Sendable {
        var kind: TallyRingKind
        var completed: Int?
        var total: Int?
        var isComplete: Bool
    }
    var asOf: String
    var rings: [Ring]
}

// MARK: Inputs

/// One imported statement, as the Statements ring needs it. Counts and verdicts only.
struct RingStatementInput: Equatable, Sendable {
    var id: UUID
    var displayName: String
    /// The day the statement's balance describes (period end, or import day without one).
    var balanceDay: DayKey
    var lineCount: Int
    /// Lines still unmatched or with suggestions waiting.
    var openLineCount: Int
    /// Lines confirmed against a transaction or added as one.
    var confirmedLineCount: Int
    var skippedLineCount: Int
    /// Confirmed or added lines whose transaction no longer exists.
    var missingTransactionCount: Int
    /// From `StatementBalanceValidator`, never re-implemented.
    var balanceVerdict: BalanceVerdict
    var hasOpeningAndClosingBalance: Bool
    var unreadLineCount: Int
}

/// One monthly balance check-in (`MonthlySnapshot`): an aggregate for the month and currency, not an
/// account balance. Amounts aren't needed and aren't passed in.
struct RingCheckInInput: Equatable, Sendable {
    /// yyyymm.
    var month: Int
    var currencyCode: String
    var recordedAt: Date
}

struct TallyRingsInput: Sendable {
    var today: DayKey
    /// 1 = Sunday … 7 = Saturday.
    var firstWeekday: Int
    /// Personal weekly goal in days (1–7); nil for no goal.
    var weeklyGoal: Int?
    /// The first day the user reviewed (Tally Daily); days before it are never counted as missed.
    var trackingStart: DayKey?
    /// Day states from Tally Daily for every day of the current week.
    var weekStates: [DayKey: DailyDayState]
    var statements: [RingStatementInput]
    var checkIns: [RingCheckInInput]
    var preferredCurrency: String
}

struct TallyRingsConfig: Equatable, Sendable {
    /// Statements whose balance day falls in the last this-many days are measured.
    var statementWindowDays = 90
    /// Currencies with a check-in in the last this-many months are expected each month.
    var checkInCurrencyMonths = 3
    static let goalChoices = Array(1...7)
    static let defaultWeeklyGoal = 5
}

// MARK: Statement status

/// Where one statement stands. Only `.reconciled` counts toward the ring.
enum RingStatementStatus: Equatable, Sendable {
    /// Every line decided, at least one line confirmed or added, every linked transaction still
    /// exists, and `StatementBalanceValidator` proves the balance.
    case reconciled
    case linesOpen(Int)
    case missingTransactions(Int)
    case balanceDifferences
    /// The balance can't be proven: missing opening or closing balance, or unread lines.
    case balanceNotProven(String)
    /// Every line was skipped: nothing on it is tied to the user's records.
    case nothingConfirmed

    var title: String {
        switch self {
        case .reconciled: "Reconciled"
        case .linesOpen(let n): n == 1 ? "1 line to review" : "\(n) lines to review"
        case .missingTransactions(let n): n == 1 ? "1 linked transaction was deleted" : "\(n) linked transactions were deleted"
        case .balanceDifferences: "Balance has differences"
        case .balanceNotProven: "Reconciliation not proven"
        case .nothingConfirmed: "No lines confirmed"
        }
    }
}

struct RingStatementRow: Identifiable, Equatable, Sendable {
    var statement: RingStatementInput
    var status: RingStatementStatus
    var id: UUID { statement.id }
}

enum TallyRingsService {
    static func status(of s: RingStatementInput) -> RingStatementStatus {
        if s.openLineCount > 0 { return .linesOpen(s.openLineCount) }
        if s.missingTransactionCount > 0 { return .missingTransactions(s.missingTransactionCount) }
        switch s.balanceVerdict {
        case .differences: return .balanceDifferences
        case .notEnoughInformation:
            if !s.hasOpeningAndClosingBalance { return .balanceNotProven("The statement doesn't show both an opening and a closing balance.") }
            if s.unreadLineCount > 0 { return .balanceNotProven("Some lines couldn't be read, so the document may be incomplete.") }
            return .balanceNotProven("The balance can't be proven from what was read.")
        case .verified: break
        }
        if s.lineCount > 0 && s.confirmedLineCount == 0 { return .nothingConfirmed }
        return .reconciled
    }

    // MARK: Snapshot

    static func snapshot(_ input: TallyRingsInput, config: TallyRingsConfig = TallyRingsConfig()) -> TallyRingSnapshot {
        TallyRingSnapshot(asOf: input.today, rings: [dailyReview(input), statements(input, config: config), balance(input, config: config)])
    }

    // MARK: Daily Review

    /// The calendar week containing `day`, starting on `firstWeekday`.
    static func week(containing day: DayKey, firstWeekday: Int) -> TallyRingPeriod {
        let first = min(max(firstWeekday, 1), 7)
        let back = ((day.weekday - first) % 7 + 7) % 7
        let start = day.adding(days: -back)
        return TallyRingPeriod(kind: .week, start: start, end: start.adding(days: 6))
    }

    static func dailyReview(_ input: TallyRingsInput) -> TallyRingProgress {
        let period = week(containing: input.today, firstWeekday: input.firstWeekday)
        let days = (0..<7).map { period.start.adding(days: $0) }
        let explanation = "Days this week you closed with Daily Tally (everything recorded, no spending, or no activity). A day that changed after its review counts again once you look at it. Days before you started, and days still to come, aren't counted."
        guard let started = input.trackingStart.map({ min($0, input.today) }) else {
            return TallyRingProgress(kind: .dailyReview, availability: .awaiting("Review a day to start this ring."), period: period,
                                     completed: 0, total: 0, summary: "Not started", explanation: explanation, evidence: [],
                                     recommendation: TallyRingRecommendation(action: .reviewDay(input.today), title: "Review today",
                                                                             detail: "Takes a few seconds."),
                                     goal: nil, reopenedReason: nil)
        }
        let tracked = days.filter { $0 >= started }
        let elapsed = tracked.filter { $0 <= input.today }
        func state(_ d: DayKey) -> DailyDayState { input.weekStates[d] ?? .notReviewed }
        // Counted with Tally Daily's own coverage rules (the same ones Tally Confidence shows), not a second engine.
        let coverage = DailyReviewCoverage(states: elapsed.map(state))
        let reviewedCount = coverage.reviewedDays
        let total = coverage.eligibleDays
        let reopened = elapsed.filter { state($0).needsAnotherReview }
        let startedOnly = elapsed.filter { state($0) == .inProgress }
        let isLastDay = input.today == period.end
        let summary = isLastDay || total == 7
            ? "\(reviewedCount) of \(total) days reviewed"
            : "\(reviewedCount) of \(total) \(total == 1 ? "day" : "days") so far"

        var goal: TallyRingGoal?
        if let target = input.weeklyGoal.map({ min(max($0, 1), 7) }) {
            let effective = min(target, tracked.count)
            let todayOpen = !state(input.today).isReviewed && tracked.contains(input.today)
            let remaining = tracked.filter { $0 > input.today }.count + (todayOpen ? 1 : 0)
            let needed = max(0, effective - reviewedCount)
            goal = TallyRingGoal(target: target, effectiveTarget: effective, achieved: needed == 0, remainingDays: remaining, remainingNeeded: needed)
        }

        var evidence = [TallyRingEvidence(label: "Days reviewed this week", value: "\(reviewedCount) of \(total) so far")]
        if let g = goal {
            let goalText = g.effectiveTarget < g.target ? "\(g.effectiveTarget) days (first week; usually \(g.target))" : "\(g.target) days"
            evidence.append(TallyRingEvidence(label: "Personal weekly goal", value: goalText))
            evidence.append(TallyRingEvidence(label: "Goal", value: g.achieved ? "Reached" : (g.canStillBeMet ? "\(g.remainingNeeded) more to go" : "Not this week")))
        }
        if !reopened.isEmpty { evidence.append(TallyRingEvidence(label: "Changed after review", value: "\(reopened.count)")) }
        if !startedOnly.isEmpty { evidence.append(TallyRingEvidence(label: "Started, not finished", value: "\(startedOnly.count)")) }
        if tracked.count < 7 { evidence.append(TallyRingEvidence(label: "Counting from", value: started.string)) }

        var reopenedReason: String?
        if let first = reopened.first, case .needsAnotherReview(_, let change) = state(first) { reopenedReason = change.explanation }

        let recommendation: TallyRingRecommendation?
        if let r = reopened.last {
            recommendation = TallyRingRecommendation(action: .reviewDay(r), title: "Have another look", detail: reopenedReason ?? "A day changed after its review.")
        } else if !state(input.today).isReviewed {
            recommendation = TallyRingRecommendation(action: .reviewDay(input.today), title: "Review today", detail: "Takes a few seconds.")
        } else if let open = elapsed.last(where: { !state($0).isReviewed }) {
            recommendation = TallyRingRecommendation(action: .reviewDay(open), title: "Review an earlier day", detail: "Any day this week can still be reviewed.")
        } else {
            recommendation = nil
        }

        return TallyRingProgress(kind: .dailyReview, availability: .measured, period: period, completed: reviewedCount, total: total,
                                 summary: summary, explanation: explanation, evidence: evidence, recommendation: recommendation, goal: goal,
                                 reopenedReason: reopenedReason)
    }

    // MARK: Statements

    static func statements(_ input: TallyRingsInput, config: TallyRingsConfig) -> TallyRingProgress {
        let start = input.today.adding(days: -(config.statementWindowDays - 1))
        let period = TallyRingPeriod(kind: .recentWindow, start: start, end: input.today)
        let explanation = "Imported statements from the last \(config.statementWindowDays) days that are fully reconciled: every line decided, at least one line tied to your records, every linked transaction still there, and the balance proven. Importing, reviewing or skipping lines alone doesn't make a statement reconciled."
        guard !input.statements.isEmpty else {
            return TallyRingProgress(kind: .statementReconciliation, availability: .notApplicable("Not applicable — no statements imported."),
                                     period: period, completed: 0, total: 0, summary: "Not applicable", explanation: explanation,
                                     evidence: [], recommendation: nil, goal: nil, reopenedReason: nil)
        }
        let recent = input.statements.filter { $0.balanceDay >= start && $0.balanceDay <= input.today }
        guard !recent.isEmpty else {
            return TallyRingProgress(kind: .statementReconciliation,
                                     availability: .notApplicable("No statements from the last \(config.statementWindowDays) days."),
                                     period: period, completed: 0, total: 0, summary: "No recent statements", explanation: explanation,
                                     evidence: [TallyRingEvidence(label: "Older statements", value: "\(input.statements.count)")],
                                     recommendation: TallyRingRecommendation(action: .importStatement, title: "Import a recent statement",
                                                                             detail: "Optional: whenever a new statement arrives."),
                                     goal: nil, reopenedReason: nil)
        }
        let statuses = recent.map { ($0, status(of: $0)) }
        let reconciled = statuses.filter { $0.1 == .reconciled }.count
        let lines = recent.reduce(0) { $0 + $1.lineCount }
        let decided = recent.reduce(0) { $0 + $1.lineCount - $1.openLineCount }
        let confirmed = recent.reduce(0) { $0 + $1.confirmedLineCount }
        let verified = recent.filter { $0.balanceVerdict == .verified }.count
        let evidence = [
            TallyRingEvidence(label: "Statements imported", value: "\(recent.count)"),
            TallyRingEvidence(label: "Lines reviewed", value: "\(decided) of \(lines)"),
            TallyRingEvidence(label: "Lines confirmed or added", value: "\(confirmed)"),
            TallyRingEvidence(label: "Balance proven", value: "\(verified) of \(recent.count)"),
            TallyRingEvidence(label: "Fully reconciled", value: "\(reconciled) of \(recent.count)"),
        ]

        let open = statuses.filter { if case .linesOpen = $0.1 { true } else { false } }
        let broken = statuses.filter { if case .missingTransactions = $0.1 { true } else { false } }
        let differences = statuses.filter { $0.1 == .balanceDifferences }
        let unproven = statuses.filter { if case .balanceNotProven = $0.1 { true } else { false } }
        let nothing = statuses.filter { $0.1 == .nothingConfirmed }
        func target(_ list: [(RingStatementInput, RingStatementStatus)]) -> TallyRingAction {
            list.count == 1 ? .openStatement(list[0].0.id) : .reconciliationOverview
        }
        let recommendation: TallyRingRecommendation?
        if !broken.isEmpty {
            recommendation = TallyRingRecommendation(action: target(broken), title: "Re-check deleted matches",
                                                     detail: "A transaction a statement line was matched to has been deleted.")
        } else if !differences.isEmpty {
            recommendation = TallyRingRecommendation(action: target(differences), title: "Look at a balance difference",
                                                     detail: "The lines don't add up to the balance printed on the statement.")
        } else if !open.isEmpty {
            let n = open.reduce(0) { total, item in if case .linesOpen(let k) = item.1 { total + k } else { total } }
            recommendation = TallyRingRecommendation(action: target(open), title: n == 1 ? "Review 1 statement line" : "Review \(n) statement lines",
                                                     detail: "Confirm, add or skip each line.")
        } else if !nothing.isEmpty {
            recommendation = TallyRingRecommendation(action: target(nothing), title: "Confirm a statement's lines",
                                                     detail: "Every line was skipped, so nothing is tied to your records yet.")
        } else if !unproven.isEmpty {
            recommendation = TallyRingRecommendation(action: target(unproven), title: "See why a balance isn't proven",
                                                     detail: "Missing balances or unread lines keep it from being reconciled.")
        } else {
            recommendation = nil
        }
        return TallyRingProgress(kind: .statementReconciliation, availability: .measured, period: period, completed: reconciled,
                                 total: recent.count, summary: "\(reconciled) of \(recent.count) reconciled", explanation: explanation,
                                 evidence: evidence, recommendation: recommendation, goal: nil, reopenedReason: nil)
    }

    // MARK: Balance check-in

    static func monthKey(_ day: DayKey) -> Int { day.year * 100 + day.month }

    static func balance(_ input: TallyRingsInput, config: TallyRingsConfig) -> TallyRingProgress {
        let monthStart = input.today.firstOfMonth
        let period = TallyRingPeriod(kind: .month, start: monthStart, end: monthStart.addingMonths(1).adding(days: -1))
        let current = monthKey(input.today)
        let explanation = "Whether this month's balance check-in is recorded for each currency you track. A check-in is the total cash, bank, investments and card debt you enter yourself; TallySeam doesn't store balances per account, so none are shown here. Once a month is enough."
        guard !input.checkIns.isEmpty else {
            return TallyRingProgress(kind: .balanceReview, availability: .awaiting("No balance check-ins yet."), period: period,
                                     completed: 0, total: 0, summary: "Not started", explanation: explanation, evidence: [],
                                     recommendation: TallyRingRecommendation(action: .recordBalanceCheckIn, title: "Record a balance check-in",
                                                                             detail: "Optional: once a month, in about a minute."),
                                     goal: nil, reopenedReason: nil)
        }
        let earliestTracked = monthKey(monthStart.addingMonths(-(max(config.checkInCurrencyMonths, 1) - 1)))
        var currencies = Set(input.checkIns.filter { $0.month >= earliestTracked && $0.month <= current }.map(\.currencyCode))
        currencies.insert(input.preferredCurrency)
        let done = currencies.filter { c in input.checkIns.contains { $0.currencyCode == c && $0.month == current } }
        let ordered = currencies.sorted()
        var evidence = ordered.map { c -> TallyRingEvidence in
            let latest = input.checkIns.filter { $0.currencyCode == c && $0.month <= current }.max { $0.month < $1.month }
            let value = latest.map { $0.month == current ? "This month" : "Last: \(Self.monthText($0.month))" } ?? "None yet"
            return TallyRingEvidence(label: "\(c) check-in", value: value)
        }
        evidence.append(TallyRingEvidence(label: "Source", value: "Monthly check-in (entered by you)"))
        let missing = ordered.filter { !done.contains($0) }
        let recommendation = missing.isEmpty ? nil
            : TallyRingRecommendation(action: .recordBalanceCheckIn, title: "Record this month's check-in",
                                      detail: missing.count == 1 ? "\(missing[0]) isn't checked in for this month yet." : "\(missing.joined(separator: ", ")) aren't checked in for this month yet.")
        return TallyRingProgress(kind: .balanceReview, availability: .measured, period: period, completed: done.count, total: currencies.count,
                                 summary: currencies.count == 1 ? (done.isEmpty ? "Due this month" : "Done this month") : "\(done.count) of \(currencies.count) currencies",
                                 explanation: explanation, evidence: evidence, recommendation: recommendation, goal: nil, reopenedReason: nil)
    }

    /// "November 2026" for 202611 (English month names; the screens format dates with the user's locale).
    static func monthText(_ yyyymm: Int) -> String {
        let names = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        let m = yyyymm % 100
        return (1...12).contains(m) ? "\(names[m - 1]) \(yyyymm / 100)" : "\(yyyymm)"
    }

    // MARK: Milestones

    /// Rings that became complete between two snapshots (for a single light haptic). A ring that
    /// reopens is never counted, and nothing earned is taken away.
    static func newlyCompleted(from old: TallyRingSnapshot?, to new: TallyRingSnapshot) -> [TallyRingKind] {
        guard let old, old.asOf == new.asOf else { return [] }
        return new.rings.filter { r in r.isComplete && !(old.ring(r.kind)?.isComplete ?? false) }.map(\.kind)
    }
}
