import Foundation
import SwiftData

/// One reviewed (or started) calendar day for Tally Daily. Added in schema 8.0.0.
///
/// Holds no amounts, merchants, titles, notes or account names: only the day, what the user said,
/// when, and a SHA-256 fingerprint of the day's records at that time (see `DailyActivityFingerprint`).
/// "Needs another review" is not stored; it is worked out by comparing the fingerprint with the
/// day's current records, so the earlier review is never overwritten by a change.
/// A review never authorizes or performs any change to a transaction.
@Model
final class DailyFinancialReview {
    @Attribute(.unique) var id: UUID
    /// "YYYY-MM-DD". One row per day.
    @Attribute(.unique) var dayKey: String
    var statusRaw: String
    var declarationRaw: String?
    var timeZoneIdentifier: String
    var firstReviewedAt: Date?
    var reviewedAt: Date?
    var updatedAt: Date
    var revision: Int
    var activityFingerprint: String
    var reviewedRecordCount: Int

    init(record r: DailyReviewRecord) {
        id = r.id
        dayKey = r.dayKey.string
        statusRaw = r.status.rawValue
        declarationRaw = r.declaration?.rawValue
        timeZoneIdentifier = r.timeZoneIdentifier
        firstReviewedAt = r.firstReviewedAt
        reviewedAt = r.reviewedAt
        updatedAt = r.updatedAt
        revision = r.revision
        activityFingerprint = r.activityFingerprint
        reviewedRecordCount = r.reviewedRecordCount
    }

    /// nil for a row that can't be read (an unknown day or status): it is then ignored, never guessed.
    var record: DailyReviewRecord? {
        guard let day = DayKey(string: dayKey), let status = DailyReviewStatus(rawValue: statusRaw) else { return nil }
        return DailyReviewRecord(id: id, dayKey: day, status: status, declaration: declarationRaw.flatMap(DailyDeclaration.init(rawValue:)),
                                 timeZoneIdentifier: timeZoneIdentifier, firstReviewedAt: firstReviewedAt, reviewedAt: reviewedAt,
                                 updatedAt: updatedAt, revision: revision, activityFingerprint: activityFingerprint,
                                 reviewedRecordCount: reviewedRecordCount)
    }

    /// Updates this row in place. The id and day never change.
    func apply(_ r: DailyReviewRecord) {
        statusRaw = r.status.rawValue
        declarationRaw = r.declaration?.rawValue
        timeZoneIdentifier = r.timeZoneIdentifier
        firstReviewedAt = r.firstReviewedAt
        reviewedAt = r.reviewedAt
        updatedAt = r.updatedAt
        revision = r.revision
        activityFingerprint = r.activityFingerprint
        reviewedRecordCount = r.reviewedRecordCount
    }
}
