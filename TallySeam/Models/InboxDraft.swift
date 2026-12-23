import Foundation
import SwiftData

/// Where a saved draft came from: Quick Capture, a reviewed screenshot (Momentum Phase 8), a reviewed
/// spoken or typed sentence (Phase 9) or a Shortcuts payment automation (Phase 10, Tally Tap). Stored as a
/// String, so the new values need no schema change; an older build reads them as Quick Capture.
enum InboxDraftSource: String, Codable, Sendable {
    case quickCapture
    case screenshot
    case voice
    /// Captured by the user's own Shortcuts automation (Tally Tap). Never confirmed: nobody has said the
    /// payment went through or that the amount is final. That follows from the source itself, a validated
    /// column, so nothing is read from notes or hidden fields. Such a draft is finished only through the
    /// Tally Tap review, which asks first; `InboxDraftRepository.confirmDraft` refuses it.
    case shortcutsPayment
    /// Noted on Apple Watch (Momentum Phase 16) and saved by the iPhone while TallySeam was unlocked. An ordinary
    /// unfinished draft: the user finishes it on the iPhone. A String column, so no schema change.
    case watch
    /// Given to the "Add an Entry" action in Siri or Shortcuts, then saved by the user from its review to finish later. An
    /// ordinary unfinished draft. A String column, so no schema change.
    case siri

    /// Whether finishing it needs the user to confirm that the payment went through and its final values.
    var needsPaymentConfirmation: Bool { self == .shortcutsPayment }
}

/// An unfinished transaction the user saved to the Financial Inbox to finish later. Added in schema
/// 9.0.0 (approved 2026-12-10).
///
/// A draft is **not** a transaction. Every total, budget, report, balance, reconciliation and
/// confidence figure reads `MoneyTransaction` only, so a draft can never be counted. It becomes a
/// transaction only when the user confirms it, through the same validation as any other entry, and
/// that save removes the draft in the same step. Category and payment method ids are hints: they are
/// checked again when the draft is opened and dropped if they no longer fit.
@Model
final class InboxDraft {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var updatedAt: Date
    var typeRaw: String
    var amountMinorUnits: Int64?
    var currencyCode: String
    var title: String
    var merchant: String
    var notes: String
    /// nil when the user hasn't chosen a day. An undated draft is never assigned to a day.
    var date: Date?
    var categoryId: UUID?
    var paymentMethodId: UUID?
    var isRefund: Bool
    var sourceRaw: String

    init(record r: InboxDraftRecord) {
        id = r.id
        createdAt = r.createdAt
        updatedAt = r.updatedAt
        typeRaw = r.type.rawValue
        amountMinorUnits = r.amountMinorUnits
        currencyCode = r.currencyCode
        title = r.title
        merchant = r.merchant
        notes = r.notes
        date = r.date
        categoryId = r.categoryId
        paymentMethodId = r.paymentMethodId
        isRefund = r.isRefund
        sourceRaw = r.source.rawValue
    }

    /// nil for a row that can't be read (an unknown type): it is then left out, never guessed.
    var record: InboxDraftRecord? {
        guard let type = TransactionType(rawValue: typeRaw), InboxDraftRecord.allowedTypes.contains(type) else { return nil }
        return InboxDraftRecord(id: id, createdAt: createdAt, updatedAt: updatedAt, type: type, amountMinorUnits: amountMinorUnits,
                                currencyCode: currencyCode, title: title, merchant: merchant, notes: notes, date: date,
                                categoryId: categoryId, paymentMethodId: paymentMethodId, isRefund: isRefund,
                                source: InboxDraftSource(rawValue: sourceRaw) ?? .quickCapture)
    }

    func apply(_ r: InboxDraftRecord) {
        updatedAt = r.updatedAt
        typeRaw = r.type.rawValue
        amountMinorUnits = r.amountMinorUnits
        currencyCode = r.currencyCode
        title = r.title
        merchant = r.merchant
        notes = r.notes
        date = r.date
        categoryId = r.categoryId
        paymentMethodId = r.paymentMethodId
        isRefund = r.isRefund
    }
}
