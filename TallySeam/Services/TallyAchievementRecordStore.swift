import Foundation
import SwiftData

/// Achievement facts kept in SwiftData (`TallyAchievementRecord`, schema 10.0.0). Durable: earned
/// achievements, weeks, comebacks, re-checks, statements and backups outlive a restart, are part of
/// encrypted backups and are removed by Delete All Data.
@MainActor
final class SwiftDataAchievementRecordStore: TallyAchievementRecordStore {
    let isDurable = true
    private let context: ModelContext

    init(context: ModelContext) { self.context = context }

    /// Every readable fact, oldest first. Rows a newer build wrote in a form this build can't read are
    /// left out, never guessed.
    func allFacts() throws -> [TallyAchievementFact] {
        try context.fetch(FetchDescriptor<TallyAchievementRecord>(sortBy: [SortDescriptor(\.occurredAt)])).compactMap(\.fact)
    }

    @discardableResult
    func insert(_ facts: [TallyAchievementFact]) throws -> Int {
        guard !facts.isEmpty else { return 0 }
        let existing = try context.fetch(FetchDescriptor<TallyAchievementRecord>())
        var keys = Set(existing.map(\.key))
        var ids = Set(existing.map(\.id))
        var events = existing.filter { $0.kindRaw != TallyAchievementFactKind.earned.rawValue }.count
        var added = 0
        for var f in facts where !keys.contains(f.key) {
            if f.kind != .earned {
                guard events < TallyAchievementService.maximumEventFacts else { continue }
                events += 1
            }
            // A unique id that is already used would replace that row: give the new fact its own.
            if ids.contains(f.id) { f.id = UUID() }
            context.insert(TallyAchievementRecord(fact: f))
            keys.insert(f.key)
            ids.insert(f.id)
            added += 1
        }
        guard added > 0 else { return 0 }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return added
    }

    func markCelebrated(_ achievements: [TallyAchievementID], at date: Date) throws {
        guard !achievements.isEmpty else { return }
        let wanted = Set(achievements.map(TallyAchievementKeys.earned))
        let rows = try context.fetch(FetchDescriptor<TallyAchievementRecord>()).filter { wanted.contains($0.key) && $0.celebratedAt == nil }
        guard !rows.isEmpty else { return }
        rows.forEach { $0.celebratedAt = date }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func removeAll() throws {
        let rows = try context.fetch(FetchDescriptor<TallyAchievementRecord>())
        guard !rows.isEmpty else { return }
        rows.forEach { context.delete($0) }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}

/// The optional `achievements` section of a backup (schema 10.0.0). Absent in backups made before
/// achievement history; an older build skips it and loses only achievement history, so the payload
/// version stays 1. Facts only: ids, days, dates and small counts, never amounts or names.
struct BackupAchievementData: Codable, Equatable, Sendable {
    var facts: [TallyAchievementFact] = []

    var isEmpty: Bool { facts.isEmpty }

    @MainActor
    static func make(from context: ModelContext) throws -> BackupAchievementData {
        BackupAchievementData(facts: try SwiftDataAchievementRecordStore(context: context).allFacts())
    }

    /// Refuses the whole backup if a fact could never have been written: repeated ids or keys, more
    /// than `maximumFacts`, a malformed key, a time before 2000 or more than 2 days after the export,
    /// a rule version this build doesn't know, over-long text or evidence that doesn't fit its kind.
    /// An unknown kind or origin already fails to decode. An earned fact for an achievement this build
    /// doesn't have is allowed here and skipped on restore (a newer build may add achievements).
    func validate(exportedAt: Date) throws {
        guard facts.count <= TallyAchievementService.maximumFacts,
              Set(facts.map(\.id)).count == facts.count,
              Set(facts.map(\.key)).count == facts.count,
              facts.allSatisfy({ TallyAchievementService.isWellFormed($0, exportedAt: exportedAt) })
        else { throw BackupError.invalidContents }
    }

    /// Adds the facts whose key isn't on this iPhone and returns how many were added. A fact already
    /// here keeps its local copy. Restored facts are marked restored, and earned ones celebrated, so
    /// nothing is celebrated again. Event facts stop at the cap. Nothing here changes any other record.
    @MainActor
    func restore(into context: ModelContext, now: Date = .now) throws -> Int {
        let existing = try context.fetch(FetchDescriptor<TallyAchievementRecord>())
        var keys = Set(existing.map(\.key))
        var ids = Set(existing.map(\.id))
        var events = existing.filter { $0.kindRaw != TallyAchievementFactKind.earned.rawValue }.count
        var added = 0
        for var f in facts where !keys.contains(f.key) {
            if f.kind == .earned {
                guard f.achievement != nil else { continue }
                f.celebratedAt = f.celebratedAt ?? now
            } else {
                guard events < TallyAchievementService.maximumEventFacts else { continue }
                events += 1
            }
            if ids.contains(f.id) { f.id = UUID() }
            f.origin = .restored
            context.insert(TallyAchievementRecord(fact: f))
            keys.insert(f.key)
            ids.insert(f.id)
            added += 1
        }
        return added
    }
}
