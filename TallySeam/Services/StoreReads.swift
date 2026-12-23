import Foundation
import SwiftData

/// The reads that must never be mistaken for "nothing there" when they fail: the settings with the app lock, and every
/// record the Daily Allowance is worked out from. Each throws when the store can't be read. Tests put a failing read in
/// the place of one of them.
@MainActor
struct StoreReads {
    /// nil when there is no settings row yet, as in a new installation.
    var settings: @MainActor () throws -> AppSettings?
    var transactions: @MainActor () throws -> [TransactionRecord]
    var splits: @MainActor () throws -> [SplitShare]
    var splitLedger: @MainActor () throws -> [SplitLedgerValue]
    var reportingLedger: @MainActor () throws -> LiabilityLedger

    static func live(_ context: ModelContext) -> StoreReads {
        StoreReads(settings: { try context.fetch(FetchDescriptor<AppSettings>()).first },
                   transactions: { try context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record) },
                   splits: { try context.fetch(FetchDescriptor<TransactionSplit>()).map(\.value) },
                   splitLedger: { try context.fetch(FetchDescriptor<SplitLedgerEntry>()).map(\.value) },
                   reportingLedger: { try LiabilityRepository.reportingLedger(context: context) })
    }
}
