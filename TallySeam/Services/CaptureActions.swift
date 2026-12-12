import Foundation

// Momentum Phase 8 (shared with Phase 9 voice entry): the only ways a reviewed capture changes stored data. Each one is a single
// user action on a single item (there is no "approve all"), goes through the existing repository and
// its validation, and reports success only after the saved record is read back.

enum CaptureActionError: Error, Equatable, LocalizedError {
    case notReady(String)
    case notSaved

    var errorDescription: String? {
        switch self {
        case .notReady(let message): message
        case .notSaved: "It couldn't be confirmed that the transaction was saved. Nothing is marked as recorded."
        }
    }
}

@MainActor
enum CaptureActions {
    /// Records the reviewed payment as one transaction. Refused while anything blocks it (a failed or
    /// pending payment, an unsettled amount, currency, date, status or type, or an unreviewed possible
    /// duplicate). The screenshot is stored with it only when the user chose to keep it.
    static func record(_ review: CaptureReview, image: Data?, fingerprint: String?, transactions: TransactionRepository,
                       receipts: ReceiptRepository, categoryKinds: [UUID: CategoryKind], now: Date = .now) throws -> TransactionRecord {
        if let blocker = review.blockers.first { throw CaptureActionError.notReady(blocker.message) }
        let draft = review.recordingDraft
        let saved: TransactionRecord
        if review.keepImage, let image {
            // Recognized text isn't stored with the image: only the image and its fingerprint.
            saved = try receipts.saveNewTransaction(from: draft, receipt: ReceiptImport(jpegData: image, fingerprint: fingerprint,
                                                                                         recognizedText: nil, parsed: nil),
                                                    categoryKinds: categoryKinds, now: now, source: .screenshot)
        } else {
            saved = try transactions.save(draft, categoryKinds: categoryKinds, now: now)
        }
        guard let stored = try transactions.fetch(id: saved.id), stored.record.amountMinorUnits == saved.amountMinorUnits else {
            throw CaptureActionError.notSaved
        }
        return saved
    }

    /// Saves an expense, refund or income as an unfinished inbox entry (schema 9 `InboxDraft`, source
    /// screenshot or voice). It isn't counted anywhere until the user finishes it.
    static func saveToInbox(_ review: CaptureReview, drafts: InboxDraftRepository, now: Date = .now) throws -> InboxDraftRecord {
        if let blocker = review.inboxBlocker { throw CaptureActionError.notReady(blocker.message) }
        let source = review.extraction.source.inboxSource ?? .screenshot
        let record = try drafts.saveDraft(review.inboxDraft, replacing: nil, source: source, now: now)
        guard try drafts.draft(id: record.id) != nil else { throw CaptureActionError.notSaved }
        return record
    }

    /// Attaches the screenshot to a transaction the user already recorded (after they confirmed the
    /// match). The transaction's amount and details stay exactly as they are.
    static func attach(image: Data, fingerprint: String?, to transactionId: UUID, receipts: ReceiptRepository, now: Date = .now) throws {
        try receipts.link(receipt: ReceiptImport(jpegData: image, fingerprint: fingerprint, recognizedText: nil, parsed: nil),
                          toTransaction: transactionId, now: now)
    }
}
