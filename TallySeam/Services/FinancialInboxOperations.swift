import Foundation

/// Why an inbox action was refused. The item was handled or changed somewhere else since it was shown.
enum FinancialInboxOperationError: Error, Equatable, LocalizedError {
    case changedSinceShown
    case notRecorded

    var errorDescription: String? {
        switch self {
        case .changedSinceShown: "This item changed since it was shown. Go back to the inbox and look again. Nothing was changed."
        case .notRecorded: "The receipt couldn't be confirmed on the transaction. Open the transaction to check it."
        }
    }
}

/// The inbox's own actions that settle an item: attaching a receipt to a transaction and setting a possible duplicate
/// aside. Each one is checked by `FinancialInboxTransitions` for the item as it is now, so an item that is still being
/// read, or was settled already, is never recorded or dismissed. The saving itself stays in the repositories.
@MainActor
struct FinancialInboxOperations {
    let receipts: ReceiptRepository
    let dismissals: FinancialInboxDismissals

    /// Attaches the item's receipt to an existing transaction. It counts as recorded only once the transaction, read
    /// again after the save, carries the receipt.
    func attach(_ item: FinancialInboxItem, toTransaction transactionId: UUID, now: Date = .now) throws {
        guard case .receipt(let receiptId) = item.reference else { throw FinancialInboxOperationError.changedSinceShown }
        try check(item, becomes: .recorded, because: .transactionVerified(transactionId))
        try receipts.attach(receiptId: receiptId, toTransaction: transactionId, now: now)
        guard try receipts.transactionId(carrying: receiptId) == transactionId else { throw FinancialInboxOperationError.notRecorded }
    }

    /// "Not a duplicate": the pair isn't suggested again. Both transactions stay exactly as they are.
    func setAside(_ item: FinancialInboxItem) throws {
        guard case .duplicatePair = item.reference else { throw FinancialInboxOperationError.changedSinceShown }
        try check(item, becomes: .dismissed, because: .dismissedByUser)
        dismissals.dismiss(item.id)
    }

    private func check(_ item: FinancialInboxItem, becomes status: FinancialInboxStatus, because evidence: FinancialInboxTransitions.Evidence) throws {
        guard item.status != status, FinancialInboxTransitions.isAllowed(from: item.status, to: status, evidence: evidence) else {
            throw FinancialInboxOperationError.changedSinceShown
        }
    }
}

extension AppContainer {
    var inboxOperations: FinancialInboxOperations { FinancialInboxOperations(receipts: receipts, dismissals: inboxDismissals) }
}
