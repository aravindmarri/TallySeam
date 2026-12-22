import Foundation
import SwiftData

enum SubscriptionError: Error, Equatable, LocalizedError {
    case invalidName
    var errorDescription: String? { "Enter a name." }
}

/// Subscription types and the links that put transactions and bills in them.
@MainActor
final class SubscriptionRepository {
    private let context: ModelContext
    init(context: ModelContext) { self.context = context }

    /// Adds the default types when there are none.
    func seedDefaultsIfNeeded() throws {
        guard try context.fetchCount(FetchDescriptor<SubscriptionType>()) == 0 else { return }
        DefaultSubscriptionTypes.makeAll().forEach { context.insert($0) }
        try context.saveOrRollBack()
    }

    @discardableResult
    func addType(name: String, symbol: String = "repeat.circle.fill") throws -> SubscriptionType {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n.count <= 40 else { throw SubscriptionError.invalidName }
        let all = try context.fetch(FetchDescriptor<SubscriptionType>())
        if let same = all.first(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) { return same }
        let t = SubscriptionType(name: n, symbol: symbol, displayOrder: (all.map(\.displayOrder).max() ?? -1) + 1)
        context.insert(t)
        try context.saveOrRollBack()
        return t
    }

    func renameType(_ t: SubscriptionType, to name: String) throws {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, n.count <= 40 else { throw SubscriptionError.invalidName }
        t.name = n
        try context.saveOrRollBack()
    }

    /// Deletes a type. Transactions and bills in it simply lose the sub-group; nothing else changes.
    func deleteType(_ t: SubscriptionType) throws {
        let id = t.id
        try context.fetch(FetchDescriptor<SubscriptionLink>()).filter { $0.typeId == id }.forEach { context.delete($0) }
        context.delete(t)
        try context.saveOrRollBack()
    }

    func typeId(for targetId: UUID) throws -> UUID? {
        try context.fetch(FetchDescriptor<SubscriptionLink>()).first { $0.targetId == targetId }?.typeId
    }

    /// Puts a transaction or bill in a type, or clears it with nil.
    func setType(_ typeId: UUID?, for targetId: UUID) throws {
        try applyType(typeId, for: targetId)
        try context.saveOrRollBack()
    }

    /// The same change without saving, for a caller that saves it with other rows. A type that no longer exists is ignored.
    func applyType(_ typeId: UUID?, for targetId: UUID) throws {
        try context.fetch(FetchDescriptor<SubscriptionLink>(predicate: #Predicate { $0.targetId == targetId })).forEach { context.delete($0) }
        guard let typeId, try context.fetchCount(FetchDescriptor<SubscriptionType>(predicate: #Predicate { $0.id == typeId })) > 0 else { return }
        context.insert(SubscriptionLink(targetId: targetId, typeId: typeId))
    }

    /// Called when a transaction or bill is deleted.
    func targetDeleted(_ id: UUID) throws {
        try context.fetch(FetchDescriptor<SubscriptionLink>()).filter { $0.targetId == id }.forEach { context.delete($0) }
    }
}

/// Subscription types and links in a backup. Restoring adds only what this iPhone doesn't have;
/// a type with the same name as one already here is merged into it.
struct BackupSubscriptionData: Codable, Equatable, Sendable {
    struct TypeItem: Codable, Equatable, Sendable { var id: UUID; var name: String; var symbol: String; var displayOrder: Int; var createdAt: Date }
    struct LinkItem: Codable, Equatable, Sendable { var id: UUID; var targetId: UUID; var typeId: UUID; var createdAt: Date }
    var types: [TypeItem] = []
    var links: [LinkItem] = []

    var isEmpty: Bool { links.isEmpty && types.isEmpty }

    @MainActor
    static func make(from context: ModelContext) throws -> BackupSubscriptionData {
        var d = BackupSubscriptionData()
        d.types = try context.fetch(FetchDescriptor<SubscriptionType>())
            .map { .init(id: $0.id, name: $0.name, symbol: $0.symbol, displayOrder: $0.displayOrder, createdAt: $0.createdAt) }
            .sorted { $0.displayOrder < $1.displayOrder }
        d.links = try context.fetch(FetchDescriptor<SubscriptionLink>())
            .map { .init(id: $0.id, targetId: $0.targetId, typeId: $0.typeId, createdAt: $0.createdAt) }
            .sorted { $0.createdAt < $1.createdAt }
        return d
    }

    func validate() throws {
        let ids = Set(types.map(\.id))
        guard types.allSatisfy({ !$0.name.isEmpty && $0.name.count <= 40 && $0.symbol.count <= 100 }),
              links.allSatisfy({ ids.contains($0.typeId) }),
              ids.count == types.count, Set(links.map(\.id)).count == links.count
        else { throw BackupError.invalidContents }
    }

    @MainActor
    func restore(into context: ModelContext) throws {
        var existing = try context.fetch(FetchDescriptor<SubscriptionType>())
        var map: [UUID: UUID] = [:]
        for t in types {
            if let same = existing.first(where: { $0.id == t.id || $0.name.caseInsensitiveCompare(t.name) == .orderedSame }) {
                map[t.id] = same.id
            } else {
                let new = SubscriptionType(id: t.id, name: t.name, symbol: t.symbol, displayOrder: t.displayOrder, createdAt: t.createdAt)
                context.insert(new)
                existing.append(new)
                map[t.id] = t.id
            }
        }
        let links = try context.fetch(FetchDescriptor<SubscriptionLink>())
        var linkedTargets = Set(links.map(\.targetId))
        let haveIds = Set(links.map(\.id))
        for l in self.links where !haveIds.contains(l.id) && !linkedTargets.contains(l.targetId) {
            guard let type = map[l.typeId] else { continue }
            context.insert(SubscriptionLink(id: l.id, targetId: l.targetId, typeId: type, createdAt: l.createdAt))
            linkedTargets.insert(l.targetId)
        }
    }
}
