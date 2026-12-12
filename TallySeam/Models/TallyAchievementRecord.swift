import Foundation
import SwiftData

/// One stored achievement fact: an achievement earned, or a habit event that achievements count (a week
/// whose goal was reached, a finished catch-up session, a changed day reviewed again, a fully reconciled
/// statement, an encrypted backup saved). Added in schema 10.0.0 (approved 2026-12-11).
///
/// Ids, days, dates and small counts only. No amount, balance, income, merchant, title, note, account
/// or institution name, file name, image or document content is ever stored here, and nothing that
/// totals money reads this model. A row never authorizes a change to a transaction, review, statement
/// or balance. `key` makes every write idempotent; rows are removed only by Delete All Data.
@Model
final class TallyAchievementRecord {
    @Attribute(.unique) var id: UUID
    /// `earned.<id>`, `week.<YYYY-MM-DD>`, `comeback.<session>`, `recheck.<YYYY-MM-DD>`,
    /// `statement.<document SHA-256>` or `backup.<YYYY-MM-DD>` (`TallyAchievementKeys`).
    @Attribute(.unique) var key: String
    var kindRaw: String
    /// `earned` rows only: a catalog id.
    var achievementId: String?
    var occurredAt: Date
    var ruleVersion: Int
    /// `earned` rows: when the unlock was shown, or deliberately not shown.
    var celebratedAt: Date?
    var originRaw: String
    /// "YYYY-MM-DD": a week's first day, or the day reviewed again or backed up.
    var evidenceDay: String?
    /// A catch-up session id or a statement id.
    var evidenceId: UUID?
    /// The weekly goal in force that week, or the days reviewed in a session.
    var evidenceCount: Int?

    init(fact f: TallyAchievementFact) {
        id = f.id
        key = f.key
        kindRaw = f.kind.rawValue
        achievementId = f.achievementId
        occurredAt = f.occurredAt
        ruleVersion = f.ruleVersion
        celebratedAt = f.celebratedAt
        originRaw = f.origin.rawValue
        evidenceDay = f.evidenceDay?.string
        evidenceId = f.evidenceId
        evidenceCount = f.evidenceCount
    }

    /// nil for a row that can't be read (an unknown kind or a malformed day, as a newer build might
    /// write): it is then left out, never guessed. An unknown origin reads as restored, so it is never
    /// celebrated as news.
    var fact: TallyAchievementFact? {
        guard let kind = TallyAchievementFactKind(rawValue: kindRaw) else { return nil }
        var day: DayKey?
        if let text = evidenceDay {
            guard let parsed = DayKey(string: text) else { return nil }
            day = parsed
        }
        return TallyAchievementFact(id: id, key: key, kind: kind, achievementId: achievementId, occurredAt: occurredAt,
                                    ruleVersion: ruleVersion, celebratedAt: celebratedAt,
                                    origin: TallyAchievementOrigin(rawValue: originRaw) ?? .restored,
                                    evidenceDay: day, evidenceId: evidenceId, evidenceCount: evidenceCount)
    }
}
