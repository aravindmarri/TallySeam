import CryptoKit
import Foundation

// Tally Daily (Momentum Phase 3): a short daily review of what was recorded.
//
// Everything in this file is pure and deterministic: no SwiftData, no clock, no notifications.
// A review is the user's own statement ("everything is recorded", "no spending", "no activity").
// It is never evidence from a bank, never marks a transaction verified, and never changes one.

// MARK: Days

/// A calendar date ("2026-12-10"), not an instant. Always Gregorian, whatever calendar the device
/// uses, so a stored day never changes meaning. Which instants belong to a day depends on the time
/// zone it is looked at in (see `DailyDayCalendar`).
struct DayKey: Hashable, Comparable, Sendable, CustomStringConvertible {
    let year: Int
    let month: Int
    let day: Int

    /// Gregorian in UTC: used only for date arithmetic on keys, never to place an instant.
    static let arithmetic: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return c
    }()

    /// nil unless the date exists (no February 30).
    init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
              let date = DayKey.arithmetic.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        let c = DayKey.arithmetic.dateComponents([.year, .month, .day], from: date)
        guard c.year == year, c.month == month, c.day == day else { return nil }
        self.year = year; self.month = month; self.day = day
    }

    /// The day `date` falls on in `calendar`'s time zone.
    init(_ date: Date, calendar: Calendar) {
        let c = DailyDayCalendar.gregorian(in: calendar.timeZone).dateComponents([.year, .month, .day], from: date)
        self.year = c.year ?? 1970; self.month = c.month ?? 1; self.day = c.day ?? 1
    }

    /// Parses exactly "YYYY-MM-DD".
    init?(string: String) {
        let parts = string.split(separator: "-", omittingEmptySubsequences: false)
        guard string.count == 10, parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.allSatisfy(\.isASCII) && $0.allSatisfy(\.isNumber) }),
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        self.init(year: y, month: m, day: d)
    }

    /// "YYYY-MM-DD". Fixed width, so text order is date order.
    var string: String { String(format: "%04d-%02d-%02d", year, month, day) }
    var description: String { string }

    static func < (a: DayKey, b: DayKey) -> Bool { (a.year, a.month, a.day) < (b.year, b.month, b.day) }

    private var arithmeticDate: Date {
        DayKey.arithmetic.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    func adding(days: Int) -> DayKey {
        let d = DayKey.arithmetic.date(byAdding: .day, value: days, to: arithmeticDate) ?? arithmeticDate
        return DayKey(d, calendar: DayKey.arithmetic)
    }

    /// Whole days from `self` to `other` (positive when `other` is later).
    func days(to other: DayKey) -> Int {
        DayKey.arithmetic.dateComponents([.day], from: arithmeticDate, to: other.arithmeticDate).day ?? 0
    }

    /// 1 = Sunday … 7 = Saturday, as `Calendar.firstWeekday` counts.
    var weekday: Int { DayKey.arithmetic.component(.weekday, from: arithmeticDate) }

    var firstOfMonth: DayKey { DayKey(year: year, month: month, day: 1) ?? self }

    func addingMonths(_ months: Int) -> DayKey {
        let d = DayKey.arithmetic.date(byAdding: .month, value: months, to: firstOfMonth.arithmeticDate) ?? arithmeticDate
        return DayKey(d, calendar: DayKey.arithmetic)
    }

    /// The instants of this day in `calendar`'s time zone (start-inclusive, end-exclusive). A
    /// daylight-saving day is 23 or 25 hours long; a day whose midnight is skipped starts at the
    /// first instant that exists.
    func range(in calendar: Calendar) -> DateRange {
        let g = DailyDayCalendar.gregorian(in: calendar.timeZone)
        let noon = g.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? arithmeticDate
        let start = g.startOfDay(for: noon)
        let nextNoon = g.date(byAdding: .day, value: 1, to: noon) ?? noon.addingTimeInterval(86_400)
        return DateRange(start: start, end: g.startOfDay(for: nextNoon))
    }

    /// Noon of this day in `calendar`'s time zone: a safe time for a transaction added to a past day.
    func noon(in calendar: Calendar) -> Date {
        let g = DailyDayCalendar.gregorian(in: calendar.timeZone)
        return g.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? range(in: calendar).start
    }
}

extension DayKey: Codable {
    init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let key = DayKey(string: s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a YYYY-MM-DD date"))
        }
        self = key
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(string)
    }
}

/// Which time zone a day is looked at in.
///
/// A reviewed day keeps the time zone it was reviewed in, so travelling later never moves records
/// in or out of it (and never reopens it). A day without a review, including today, uses the
/// device's current time zone.
enum DailyDayCalendar {
    static func gregorian(in timeZone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        return c
    }

    static func calendar(for review: DailyReviewRecord?, base: Calendar) -> Calendar {
        guard let id = review?.timeZoneIdentifier, let zone = TimeZone(identifier: id) else { return gregorian(in: base.timeZone) }
        return gregorian(in: zone)
    }
}

// MARK: A day's activity

/// Recorded amounts for one currency on one day. Currencies are never added together.
struct DailyCurrencyTotals: Equatable, Sendable, Identifiable {
    var currencyCode: String
    /// Expenses that aren't refunds.
    var spentMinorUnits: Int64 = 0
    var refundMinorUnits: Int64 = 0
    /// Income that isn't a reversal.
    var incomeMinorUnits: Int64 = 0
    var reversalMinorUnits: Int64 = 0
    /// Moves between the user's own accounts. Never income or spending.
    var transferMinorUnits: Int64 = 0
    var id: String { currencyCode }

    var netSpentMinorUnits: Int64 { DailyMath.subtract(spentMinorUnits, refundMinorUnits) }
    var netIncomeMinorUnits: Int64 { DailyMath.subtract(incomeMinorUnits, reversalMinorUnits) }
}

enum DailyMath {
    /// Adds without overflowing; amounts are already limited, this only guards absurd totals.
    static func add(_ a: Int64, _ b: Int64) -> Int64 {
        let (v, o) = a.addingReportingOverflow(b)
        return o ? (b > 0 ? .max : .min) : v
    }

    static func subtract(_ a: Int64, _ b: Int64) -> Int64 {
        let (v, o) = a.subtractingReportingOverflow(b)
        return o ? (b > 0 ? .min : .max) : v
    }
}

/// What was recorded on one day, worked out from the day's transactions. Uses the real
/// transaction date, never the reporting-month override (`countedMonth`).
struct DailyActivity: Equatable, Sendable {
    var day: DayKey
    var recordCount = 0
    /// Expenses that aren't refunds. A refund isn't spending.
    var expenseCount = 0
    var refundCount = 0
    var incomeCount = 0
    var reversalCount = 0
    var transferCount = 0
    var adjustmentCount = 0
    var totals: [DailyCurrencyTotals] = []
    /// See `DailyActivityFingerprint`.
    var fingerprint: String

    var isEmpty: Bool { recordCount == 0 }
    var hasSpending: Bool { expenseCount > 0 }

    init(day: DayKey, records: [TransactionRecord]) {
        self.day = day
        self.fingerprint = DailyActivityFingerprint.make(records)
        var byCurrency: [String: DailyCurrencyTotals] = [:]
        for r in records {
            recordCount += 1
            var t = byCurrency[r.currencyCode] ?? DailyCurrencyTotals(currencyCode: r.currencyCode)
            switch (r.transactionType, r.isRefund) {
            case (.expense, false): expenseCount += 1; t.spentMinorUnits = DailyMath.add(t.spentMinorUnits, r.amountMinorUnits)
            case (.expense, true): refundCount += 1; t.refundMinorUnits = DailyMath.add(t.refundMinorUnits, r.amountMinorUnits)
            case (.income, false): incomeCount += 1; t.incomeMinorUnits = DailyMath.add(t.incomeMinorUnits, r.amountMinorUnits)
            case (.income, true): reversalCount += 1; t.reversalMinorUnits = DailyMath.add(t.reversalMinorUnits, r.amountMinorUnits)
            case (.transfer, _): transferCount += 1; t.transferMinorUnits = DailyMath.add(t.transferMinorUnits, r.amountMinorUnits)
            case (.adjustment, _): adjustmentCount += 1
            }
            byCurrency[r.currencyCode] = t
        }
        totals = byCurrency.values.sorted { $0.currencyCode < $1.currencyCode }
    }
}

/// A SHA-256 of the parts of a day's records that a review vouches for: each record's id, amount,
/// currency, type and refund flag. Notes, title, merchant, category, payment method and the
/// reporting month are left out, so tidying those never reopens a reviewed day. Adding,
/// deleting, restoring or moving a record, or changing its amount, currency or type, does.
/// Only the hash is stored: no amount or description.
enum DailyActivityFingerprint {
    static let version = "v1"

    static func make(_ records: [TransactionRecord]) -> String {
        let lines = records
            .map { "\($0.id.uuidString)|\($0.amountMinorUnits)|\($0.currencyCode)|\($0.transactionType.rawValue)|\($0.isRefund ? 1 : 0)" }
            .sorted()
        let text = ([version] + lines).joined(separator: "\n")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func isWellFormed(_ s: String) -> Bool {
        s.count == 64 && s.allSatisfy { $0.isHexDigit && ($0.isNumber || $0.isLowercase) }
    }
}

// MARK: Reviews

enum DailyReviewStatus: String, Codable, Sendable {
    /// Opened and set aside with "Review later". Nothing was confirmed.
    case started
    case reviewed
}

/// What the user said when they closed the day. Always their own statement, never bank evidence.
enum DailyDeclaration: String, Codable, CaseIterable, Sendable {
    /// "Everything is recorded": the day's records are complete.
    case allRecorded
    /// "No spending today": there was no spending. Income or transfers may still be recorded.
    case noSpending
    /// "No financial activity today": nothing happened, so there's nothing to record.
    case noActivity

    var title: String {
        switch self {
        case .allRecorded: "Everything is recorded"
        case .noSpending: "No spending"
        case .noActivity: "No financial activity"
        }
    }
}

/// A stored review, decoupled from SwiftData. One per calendar day.
struct DailyReviewRecord: Equatable, Sendable, Codable, Identifiable {
    var id: UUID
    var dayKey: DayKey
    var status: DailyReviewStatus
    var declaration: DailyDeclaration?
    /// The time zone the day is looked at in once reviewed (see `DailyDayCalendar`).
    var timeZoneIdentifier: String
    var firstReviewedAt: Date?
    var reviewedAt: Date?
    var updatedAt: Date
    /// How many times the day has been confirmed. Never goes down.
    var revision: Int
    /// The day's `DailyActivityFingerprint` when it was last confirmed ("" while only started).
    var activityFingerprint: String
    /// How many records the day had when it was last confirmed (to explain what changed).
    var reviewedRecordCount: Int
}

/// What changed since a day was confirmed, in words the review screen shows.
enum DailyChange: Equatable, Sendable {
    case added(Int)
    case removed(Int)
    /// Same number of records, but an amount, currency, type, refund flag or date changed.
    case changed
    /// The day was declared "no financial activity" and now has records.
    case activityAfterNoActivity(Int)
    /// The day was declared "no spending" and now has spending.
    case spendingAfterNoSpending

    var explanation: String {
        switch self {
        case .added(let n): n == 1 ? "1 record was added after you reviewed this day." : "\(n) records were added after you reviewed this day."
        case .removed(let n): n == 1 ? "1 record was removed after you reviewed this day." : "\(n) records were removed after you reviewed this day."
        case .changed: "A record's amount, type or date changed after you reviewed this day."
        case .activityAfterNoActivity(let n):
            n == 1 ? "You said there was no activity, and 1 record has been added since."
                : "You said there was no activity, and \(n) records have been added since."
        case .spendingAfterNoSpending: "You said there was no spending, and spending has been recorded since."
        }
    }
}

enum DailyDayState: Equatable, Sendable {
    case future
    case notReviewed
    /// Opened and set aside ("Review later").
    case inProgress
    case reviewed(DailyDeclaration)
    /// Reviewed earlier, and the day's records have changed since. The earlier review is kept.
    case needsAnotherReview(DailyDeclaration, DailyChange)

    var isReviewed: Bool { if case .reviewed = self { true } else { false } }
    var needsAnotherReview: Bool { if case .needsAnotherReview = self { true } else { false } }
    var isOutstanding: Bool {
        switch self {
        case .notReviewed, .inProgress, .needsAnotherReview: true
        case .future, .reviewed: false
        }
    }

    var title: String {
        switch self {
        case .future: "Upcoming"
        case .notReviewed: "Not reviewed"
        case .inProgress: "Started"
        case .reviewed(.noActivity): "No activity declared"
        case .reviewed(.noSpending): "Reviewed · no spending"
        case .reviewed: "Reviewed"
        case .needsAnotherReview: "Needs another look"
        }
    }
}

enum DailyReviewError: Error, Equatable, LocalizedError {
    case futureDay
    case dayHasActivity
    case dayHasSpending
    case dayIsEmpty

    var errorDescription: String? {
        switch self {
        case .futureDay: "A day can be reviewed once it has started."
        case .dayHasActivity: "This day has records, so it can't be marked as having no activity. Choose “Everything is recorded” instead."
        case .dayHasSpending: "This day has spending recorded, so it can't be marked as a no-spending day."
        case .dayIsEmpty: "Nothing is recorded for this day. Add what's missing, or choose “No financial activity”."
        }
    }
}

/// The rules for reviewing a day.
enum DailyReviewRules {
    /// Which statements fit a day's records. An empty day is never read as "no spending" by itself:
    /// the user has to say so.
    static func allowedDeclarations(for activity: DailyActivity) -> [DailyDeclaration] {
        if activity.isEmpty { return [.noActivity] }
        return activity.hasSpending ? [.allRecorded] : [.allRecorded, .noSpending]
    }

    static func validate(_ declaration: DailyDeclaration, activity: DailyActivity, today: DayKey) throws {
        guard activity.day <= today else { throw DailyReviewError.futureDay }
        switch declaration {
        case .noActivity where !activity.isEmpty: throw DailyReviewError.dayHasActivity
        case .noSpending where activity.hasSpending: throw DailyReviewError.dayHasSpending
        case .noSpending where activity.isEmpty, .allRecorded where activity.isEmpty: throw DailyReviewError.dayIsEmpty
        default: break
        }
    }

    /// The review after the user confirms the day. Updates the day's one review (same id, first
    /// review time kept, revision up by one), or makes the first one. Never creates a transaction.
    static func confirming(_ existing: DailyReviewRecord?, declaration: DailyDeclaration, activity: DailyActivity,
                           timeZone: TimeZone, today: DayKey, now: Date, newId: () -> UUID = UUID.init) throws -> DailyReviewRecord {
        try validate(declaration, activity: activity, today: today)
        // A day already reviewed keeps the time zone it was first reviewed in.
        let zone = existing?.reviewedAt != nil ? (existing?.timeZoneIdentifier ?? timeZone.identifier) : timeZone.identifier
        return DailyReviewRecord(id: existing?.id ?? newId(), dayKey: activity.day, status: .reviewed, declaration: declaration,
                                 timeZoneIdentifier: zone, firstReviewedAt: existing?.firstReviewedAt ?? now, reviewedAt: now,
                                 updatedAt: now, revision: (existing?.revision ?? 0) + 1, activityFingerprint: activity.fingerprint,
                                 reviewedRecordCount: activity.recordCount)
    }

    /// "Review later": remembers that the day was opened. nil when there's nothing to record (the day
    /// is already reviewed, or it hasn't started), so a finished review is never downgraded.
    static func starting(_ existing: DailyReviewRecord?, day: DayKey, timeZone: TimeZone, today: DayKey, now: Date,
                         newId: () -> UUID = UUID.init) -> DailyReviewRecord? {
        guard day <= today, existing == nil else { return nil }
        return DailyReviewRecord(id: newId(), dayKey: day, status: .started, declaration: nil, timeZoneIdentifier: timeZone.identifier,
                                 firstReviewedAt: nil, reviewedAt: nil, updatedAt: now, revision: 0, activityFingerprint: "",
                                 reviewedRecordCount: 0)
    }
}

enum DailyReviewEvaluator {
    static func state(of activity: DailyActivity, review: DailyReviewRecord?, today: DayKey) -> DailyDayState {
        guard activity.day <= today else { return .future }
        guard let review else { return .notReviewed }
        guard review.status == .reviewed else { return .inProgress }
        let declaration = review.declaration ?? .allRecorded
        if review.activityFingerprint == activity.fingerprint { return .reviewed(declaration) }
        return .needsAnotherReview(declaration, change(since: review, declaration: declaration, now: activity))
    }

    static func change(since review: DailyReviewRecord, declaration: DailyDeclaration, now activity: DailyActivity) -> DailyChange {
        if declaration == .noActivity && !activity.isEmpty { return .activityAfterNoActivity(activity.recordCount) }
        if declaration == .noSpending && activity.hasSpending { return .spendingAfterNoSpending }
        let difference = activity.recordCount - review.reviewedRecordCount
        if difference > 0 { return .added(difference) }
        if difference < 0 { return .removed(-difference) }
        return .changed
    }
}

// MARK: Home card

enum DailyCardStatus: Equatable, Sendable {
    case notStarted
    case inProgress
    case reviewed
    case noActivityDeclared
    case needsAnotherReview
    case previousDayNotReviewed

    var title: String {
        switch self {
        case .notStarted: "Ready when you are"
        case .inProgress: "Review started"
        case .reviewed: "Your day is reviewed"
        case .noActivityDeclared: "No activity declared"
        case .needsAnotherReview: "Something changed"
        case .previousDayNotReviewed: "Yesterday is still open"
        }
    }

    var systemImage: String {
        switch self {
        case .notStarted: "sun.max"
        case .inProgress: "circle.lefthalf.filled"
        case .reviewed: "checkmark.circle.fill"
        case .noActivityDeclared: "moon.zzz.fill"
        case .needsAnotherReview: "arrow.triangle.2.circlepath"
        case .previousDayNotReviewed: "calendar.badge.clock"
        }
    }

    /// One line for the card. Neutral: missing a day is never a failure.
    var message: String {
        switch self {
        case .notStarted: "Take a few seconds to check today's records."
        case .inProgress: "Pick up where you left off."
        case .reviewed: "Your records are up to date."
        case .noActivityDeclared: "You said there was no financial activity today."
        case .needsAnotherReview: "Records changed after your review. Have a quick look."
        case .previousDayNotReviewed: "You can review yesterday too, whenever suits you."
        }
    }

    /// The card's status. "Yesterday is still open" shows only to people who already use daily
    /// reviews, so it never greets someone who hasn't tried the feature.
    static func make(today: DailyDayState, yesterday: DailyDayState, hasReviewHistory: Bool) -> DailyCardStatus {
        switch today {
        case .needsAnotherReview: return .needsAnotherReview
        case .reviewed(.noActivity): return .noActivityDeclared
        case .reviewed: return .reviewed
        case .inProgress: return .inProgress
        case .notReviewed, .future:
            return hasReviewHistory && yesterday.isOutstanding ? .previousDayNotReviewed : .notStarted
        }
    }
}

// MARK: Coverage (Tally Confidence and future Tally Rings)

/// How many days in a period were reviewed. Deterministic, from day states alone, and independent
/// of what was spent: a day with large spending and a day with none count the same.
struct DailyReviewCoverage: Equatable, Sendable {
    /// Days in the period that have started (today included, future days never).
    var eligibleDays = 0
    /// Reviewed, and the records haven't changed since.
    var reviewedDays = 0
    var noActivityDays = 0
    var noSpendingDays = 0
    var needsAnotherReviewDays = 0
    /// Days the user looked at: reviewed (current or changed since) or started.
    var awareDays = 0

    init(states: [DailyDayState]) {
        for s in states {
            switch s {
            case .future: continue
            case .notReviewed: eligibleDays += 1
            case .inProgress: eligibleDays += 1; awareDays += 1
            case .reviewed(let d):
                eligibleDays += 1; reviewedDays += 1; awareDays += 1
                if d == .noActivity { noActivityDays += 1 }
                if d == .noSpending { noSpendingDays += 1 }
            case .needsAnotherReview: eligibleDays += 1; needsAnotherReviewDays += 1; awareDays += 1
            }
        }
    }

    /// As a Tally Confidence measure. Not part of the overall figure (see docs/MOMENTUM.md).
    var measure: ConfidenceMeasure {
        eligibleDays == 0 ? .insufficient("No days to review yet in this period.") : .measured(numerator: reviewedDays, denominator: eligibleDays)
    }
}

/// Deterministic inputs Phase 4 (Tally Rings) can draw. Nothing here is a ring, streak or reward,
/// and nothing depends on how much was spent or how many purchases were made.
struct DailyRingSignals: Equatable, Sendable {
    struct Progress: Equatable, Sendable {
        var numerator: Int
        var denominator: Int
    }

    /// Days reviewed out of days that have started in the period.
    var dailyRecordReview: Progress
    /// Days looked at (reviewed or started) out of days that have started.
    var dailyAwareness: Progress
    /// Statement lines from the week that have been reviewed, out of all lines from the week; nil
    /// when no statement lines fall in the week.
    var weeklyStatementReconciliation: Progress?

    init(coverage: DailyReviewCoverage, weekStatementLines: [ConfidenceStatementLine]) {
        dailyRecordReview = Progress(numerator: coverage.reviewedDays, denominator: coverage.eligibleDays)
        dailyAwareness = Progress(numerator: coverage.awareDays, denominator: coverage.eligibleDays)
        let reviewed = weekStatementLines.filter { $0.status != .unmatched && $0.status != .suggested }.count
        weeklyStatementReconciliation = weekStatementLines.isEmpty ? nil : Progress(numerator: reviewed, denominator: weekStatementLines.count)
    }
}

// MARK: Calendar layout

enum DailyCalendarGrid {
    /// The seven days ending `today`, oldest first.
    static func lastSevenDays(endingOn today: DayKey) -> [DayKey] {
        (0..<7).map { today.adding(days: $0 - 6) }
    }

    /// The month containing `day`, as weeks of seven. Cells outside the month are nil.
    /// `firstWeekday`: 1 = Sunday … 7 = Saturday.
    static func month(containing day: DayKey, firstWeekday: Int) -> [[DayKey?]] {
        let first = day.firstOfMonth
        let next = first.addingMonths(1)
        let count = first.days(to: next)
        let lead = ((first.weekday - min(max(firstWeekday, 1), 7)) % 7 + 7) % 7
        var cells: [DayKey?] = Array(repeating: nil, count: lead)
        cells += (0..<count).map { Optional(first.adding(days: $0)) }
        while cells.count % 7 != 0 { cells.append(nil) }
        return stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<($0 + 7)]) }
    }
}
