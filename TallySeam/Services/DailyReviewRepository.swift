import Foundation
import SwiftData

/// One day as Tally Daily shows it.
struct DailyDaySummary: Equatable, Sendable, Identifiable {
    var activity: DailyActivity
    var review: DailyReviewRecord?
    var state: DailyDayState
    /// The day's records, newest first.
    var records: [TransactionRecord]
    var day: DayKey { activity.day }
    var id: DayKey { activity.day }
}

/// Reads and writes daily reviews, and gathers each day's records with a date-range fetch (never
/// the whole history). Every write goes through here, so a day can only ever have one review.
@MainActor
final class DailyReviewRepository {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    // MARK: Reading

    private func row(for day: DayKey) throws -> DailyFinancialReview? {
        let key = day.string
        var d = FetchDescriptor<DailyFinancialReview>(predicate: #Predicate { $0.dayKey == key })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    func review(for day: DayKey) throws -> DailyReviewRecord? {
        try row(for: day)?.record
    }

    /// Reviews for the days from `first` through `last`. Review rows are few (at most one a day),
    /// so they are read and filtered here rather than with a text-range query.
    func reviews(from first: DayKey, through last: DayKey) throws -> [DayKey: DailyReviewRecord] {
        let lower = first.string, upper = last.string
        var result: [DayKey: DailyReviewRecord] = [:]
        for row in try context.fetch(FetchDescriptor<DailyFinancialReview>()) where row.dayKey >= lower && row.dayKey <= upper {
            if let r = row.record { result[r.dayKey] = r }
        }
        return result
    }

    func allReviews() throws -> [DailyReviewRecord] {
        try context.fetch(FetchDescriptor<DailyFinancialReview>()).compactMap(\.record).sorted { $0.dayKey < $1.dayKey }
    }

    /// The earliest day with a review (started or reviewed): when the user began using Tally Daily.
    /// Tally Rings never counts days before it as missed.
    func firstReviewDay() throws -> DayKey? {
        var d = FetchDescriptor<DailyFinancialReview>(sortBy: [SortDescriptor(\.dayKey)])
        d.fetchLimit = 5
        return try context.fetch(d).compactMap { DayKey(string: $0.dayKey) }.min()
    }

    func hasReviewHistory() throws -> Bool {
        var d = FetchDescriptor<DailyFinancialReview>()
        d.fetchLimit = 1
        return try context.fetchCount(d) > 0
    }

    /// The days from `first` through `last` (at most `maximumDays`), each with its records,
    /// review and state. One transaction fetch covers the whole span.
    static let maximumDays = 62

    func summaries(from first: DayKey, through last: DayKey, today: DayKey, calendar: Calendar) throws -> [DayKey: DailyDaySummary] {
        let lastDay = min(last, first.adding(days: DailyReviewRepository.maximumDays - 1))
        guard first <= lastDay else { return [:] }
        let byDay = try self.reviews(from: first, through: lastDay)
        // Two days of margin either side: a reviewed day may use another time zone (up to 26 hours apart).
        let start = first.adding(days: -2).range(in: calendar).start
        let end = lastDay.adding(days: 2).range(in: calendar).end
        let descriptor = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.transactionDate >= start && $0.transactionDate < end },
                                                           sortBy: [SortDescriptor(\.transactionDate, order: .reverse)])
        let records = try context.fetch(descriptor).map(\.record)
        var result: [DayKey: DailyDaySummary] = [:]
        var day = first
        while day <= lastDay {
            let review = byDay[day]
            let range = day.range(in: DailyDayCalendar.calendar(for: review, base: calendar))
            let dayRecords = records.filter { range.contains($0.transactionDate) }
            let activity = DailyActivity(day: day, records: dayRecords)
            result[day] = DailyDaySummary(activity: activity, review: review,
                                          state: DailyReviewEvaluator.state(of: activity, review: review, today: today), records: dayRecords)
            day = day.adding(days: 1)
        }
        return result
    }

    func summary(for day: DayKey, today: DayKey, calendar: Calendar) throws -> DailyDaySummary {
        if let s = try summaries(from: day, through: day, today: today, calendar: calendar)[day] { return s }
        let activity = DailyActivity(day: day, records: [])
        return DailyDaySummary(activity: activity, review: nil, state: DailyReviewEvaluator.state(of: activity, review: nil, today: today), records: [])
    }

    // MARK: Writing

    /// Confirms a day ("Everything is recorded", "No spending", "No financial activity"). Checks the
    /// day's current records first, then updates its one review or adds it. Creates no transaction.
    @discardableResult
    func confirm(_ declaration: DailyDeclaration, day: DayKey, today: DayKey, calendar: Calendar, now: Date) throws -> DailyReviewRecord {
        let current = try self.summary(for: day, today: today, calendar: calendar)
        let existingRow = try row(for: day)
        let record = try DailyReviewRules.confirming(existingRow?.record, declaration: declaration, activity: current.activity,
                                                     timeZone: calendar.timeZone, today: today, now: now)
        try write(record, into: existingRow)
        return record
    }

    /// "Review later". Does nothing if the day already has a review or hasn't started.
    func markStarted(day: DayKey, today: DayKey, calendar: Calendar, now: Date) throws {
        let existing = try row(for: day)
        guard existing == nil,
              let record = DailyReviewRules.starting(nil, day: day, timeZone: calendar.timeZone, today: today, now: now) else { return }
        try write(record, into: nil)
    }

    private func write(_ record: DailyReviewRecord, into row: DailyFinancialReview?) throws {
        if let row { row.apply(record) } else { context.insert(DailyFinancialReview(record: record)) }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Days whose review is current (reviewed, nothing changed since), for reminder planning.
    func currentlyReviewedDays(from first: DayKey, through last: DayKey, today: DayKey, calendar: Calendar) -> Set<DayKey> {
        let found = (try? self.summaries(from: first, through: last, today: today, calendar: calendar)) ?? [:]
        return Set(found.values.filter { $0.state.isReviewed }.map(\.day))
    }
}

// MARK: Backup

/// Daily reviews in a backup. Absent in backups made before Tally Daily; older builds skip it.
/// Restoring only adds review rows: it never edits, deletes, matches or reconciles a transaction.
struct BackupDailyReviewData: Codable, Equatable, Sendable {
    var reviews: [DailyReviewRecord] = []

    var isEmpty: Bool { reviews.isEmpty }

    @MainActor
    static func make(from context: ModelContext) throws -> BackupDailyReviewData {
        BackupDailyReviewData(reviews: try DailyReviewRepository(context: context).allReviews())
    }

    /// Rejects anything the app could never have written. `exportedAt` bounds the newest day
    /// (with two days' margin for time zones).
    func validate(exportedAt: Date) throws {
        let newest = DayKey(exportedAt, calendar: DayKey.arithmetic).adding(days: 2)
        let oldest = DayKey(year: 2000, month: 1, day: 1) ?? newest
        guard Set(reviews.map(\.id)).count == reviews.count,
              Set(reviews.map(\.dayKey)).count == reviews.count,
              reviews.allSatisfy({ r in
                  let fingerprintOK = r.status == .started ? r.activityFingerprint.isEmpty : DailyActivityFingerprint.isWellFormed(r.activityFingerprint)
                  let declarationOK = r.status == .started ? r.declaration == nil : r.declaration != nil
                  return r.dayKey >= oldest && r.dayKey <= newest && r.revision >= 0 && r.revision <= 1_000_000
                      && r.reviewedRecordCount >= 0 && fingerprintOK && declarationOK && r.timeZoneIdentifier.count <= 100
                      && (r.status == .started || r.reviewedAt != nil)
              })
        else { throw BackupError.invalidContents }
    }

    /// Adds reviews for days that have none on this device. A day already reviewed here keeps its
    /// local review. An unknown time zone becomes the current one.
    @MainActor
    func restore(into context: ModelContext, currentTimeZone: TimeZone = .current) throws {
        let existing = try context.fetch(FetchDescriptor<DailyFinancialReview>())
        var days = Set(existing.map(\.dayKey))
        var ids = Set(existing.map(\.id))
        for var r in reviews where !days.contains(r.dayKey.string) && !ids.contains(r.id) {
            if TimeZone(identifier: r.timeZoneIdentifier) == nil { r.timeZoneIdentifier = currentTimeZone.identifier }
            context.insert(DailyFinancialReview(record: r))
            days.insert(r.dayKey.string)
            ids.insert(r.id)
        }
    }
}
