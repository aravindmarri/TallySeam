import Foundation
import SwiftData

/// Reads and changes `BillTerms` rows. Nothing here saves: every change joins the save of the bill it belongs to.
@MainActor
enum BillTermsStore {
    static func terms(billId: UUID, context: ModelContext) throws -> BillTermsRecord {
        try row(billId, context: context)?.record ?? BillTermsRecord(billId: billId)
    }

    /// Stores the terms, or removes the row when there is nothing left to say.
    static func set(_ terms: BillTermsRecord, context: ModelContext, now: Date) throws {
        guard terms.validate() else { throw ObligationIssue.trialBeforeStart }
        let existing = try row(terms.billId, context: context)
        if terms.isDefault {
            if let existing { context.delete(existing) }
        } else if let existing {
            existing.apply(terms, now: now)
        } else {
            context.insert(BillTerms(record: terms, updatedAt: now))
        }
    }

    static func billDeleted(_ billId: UUID, context: ModelContext) throws {
        try context.fetch(FetchDescriptor<BillTerms>(predicate: #Predicate { $0.billId == billId })).forEach { context.delete($0) }
    }

    static func all(context: ModelContext) throws -> [BillTermsRecord] {
        try context.fetch(FetchDescriptor<BillTerms>(sortBy: [SortDescriptor(\.updatedAt)])).map(\.record)
    }

    static func silencedBillIds(context: ModelContext) throws -> Set<UUID> {
        Set(try context.fetch(FetchDescriptor<BillTerms>(predicate: #Predicate { $0.remindersOff })).map(\.billId))
    }

    private static func row(_ billId: UUID, context: ModelContext) throws -> BillTerms? {
        var d = FetchDescriptor<BillTerms>(predicate: #Predicate { $0.billId == billId })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }
}
