import Foundation
import SwiftData

/// Money set aside inside a month's budget (schema 11.0.0). Never a transaction: nothing that totals
/// money reads it except the daily allowance, which subtracts it from what's left to spend.
@MainActor
final class SpendingReserveRepository {
    private let context: ModelContext

    init(context: ModelContext) { self.context = context }

    func reserves() throws -> [SpendingReserveRecord] {
        try context.fetch(FetchDescriptor<SpendingReserve>(sortBy: [SortDescriptor(\.createdAt)])).map(\.record)
    }

    func reserves(monthKey: Int) throws -> [SpendingReserveRecord] {
        try context.fetch(FetchDescriptor<SpendingReserve>(predicate: #Predicate { $0.monthKey == monthKey },
                                                           sortBy: [SortDescriptor(\.createdAt)])).map(\.record)
    }

    /// Adds or updates one reserve after checking it. The title is trimmed; nothing else is changed.
    @discardableResult
    func save(_ record: SpendingReserveRecord, now: Date) throws -> SpendingReserveRecord {
        var r = record
        r.title = r.title.trimmingCharacters(in: .whitespacesAndNewlines)
        r.updatedAt = now
        try SpendingReserveRules.validate(r)
        let id = r.id
        if let existing = try context.fetch(FetchDescriptor<SpendingReserve>(predicate: #Predicate { $0.id == id })).first {
            existing.apply(r)
        } else {
            guard try context.fetchCount(FetchDescriptor<SpendingReserve>()) < SpendingReserveRecord.maximumReserves else {
                throw SpendingReserveError.tooMany
            }
            r.createdAt = now
            context.insert(SpendingReserve(record: r))
        }
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return r
    }

    func delete(id: UUID) throws {
        guard let existing = try context.fetch(FetchDescriptor<SpendingReserve>(predicate: #Predicate { $0.id == id })).first else {
            throw SpendingReserveError.notFound
        }
        context.delete(existing)
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}

// MARK: Backup

/// The optional `reserves` section of a backup (schema 11.0.0). A backup made before it simply has no
/// such key; an older build skips it, which loses only reserves, so the payload version stays 1.
struct BackupReserveData: Codable, Equatable, Sendable {
    var reserves: [SpendingReserveRecord] = []

    var isEmpty: Bool { reserves.isEmpty }

    @MainActor
    static func make(from context: ModelContext) throws -> BackupReserveData {
        BackupReserveData(reserves: try SpendingReserveRepository(context: context).reserves())
    }

    /// Rejects anything the app could never have written.
    func validate() throws {
        guard reserves.count <= SpendingReserveRecord.maximumReserves, Set(reserves.map(\.id)).count == reserves.count else {
            throw BackupError.invalidContents
        }
        do {
            for r in reserves { try SpendingReserveRules.validate(r) }
        } catch {
            throw BackupError.invalidContents
        }
    }

    /// Adds reserves this iPhone doesn't have. Never creates, changes or deletes a transaction or budget.
    /// Reserves past the device limit are skipped and counted.
    @MainActor
    func restore(into context: ModelContext) throws -> (added: Int, skipped: Int) {
        let existing = try context.fetch(FetchDescriptor<SpendingReserve>())
        var ids = Set(existing.map(\.id))
        var total = existing.count
        var added = 0, skipped = 0
        for r in reserves where !ids.contains(r.id) {
            guard total < SpendingReserveRecord.maximumReserves else { skipped += 1; continue }
            var copy = r
            copy.title = copy.title.trimmingCharacters(in: .whitespacesAndNewlines)
            context.insert(SpendingReserve(record: copy))
            ids.insert(r.id)
            total += 1
            added += 1
        }
        return (added, skipped)
    }
}
