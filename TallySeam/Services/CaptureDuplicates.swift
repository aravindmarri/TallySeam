import Foundation
import CryptoKit

// Momentum Phase 8: has this screenshot, or this payment, been seen before? Evidence only: nothing is
// merged, deleted, linked or changed automatically. The same image file is recognized exactly; a
// cropped, recompressed or slightly different screenshot is only a suggestion; and a real repeat
// payment (two coffees) is never hidden.

enum ScreenshotImageHash {
    /// SHA-256 of the file as picked, in hex. Kept in memory for this session only, never stored.
    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

/// What was found that may be the same screenshot or the same payment.
struct CaptureDuplicateReport: Equatable, Sendable {
    /// The very same image file was already picked this session.
    var sameFileAs: UUID?
    /// Screenshots in this session whose images look alike (cropped, recompressed, another status bar).
    var similarSessionItems: [UUID] = []
    /// Saved receipts whose images look alike.
    var similarReceipts: [UUID] = []
    /// Existing transactions that may be this payment, with evidence. Different known accounts never match.
    var transactionMatches: [FinancialInboxMatch] = []
    /// Unfinished inbox entries with the same amount, currency and day.
    var draftMatches: [UUID] = []
    /// Other screenshots in this session with the same amount, currency and day.
    var sessionMatches: [UUID] = []

    var isEmpty: Bool {
        sameFileAs == nil && similarSessionItems.isEmpty && similarReceipts.isEmpty && transactionMatches.isEmpty
            && draftMatches.isEmpty && sessionMatches.isEmpty
    }

    /// Recording waits until the user has compared and decided (it may be the same payment).
    var needsDecision: Bool {
        sameFileAs != nil || !transactionMatches.isEmpty || !draftMatches.isEmpty || !sessionMatches.isEmpty || !similarSessionItems.isEmpty
    }

    /// One plain sentence per finding.
    var summaries: [String] {
        var lines: [String] = []
        if sameFileAs != nil { lines.append("You already picked this exact screenshot in this session.") }
        if !similarSessionItems.isEmpty { lines.append("Another screenshot in this session looks very similar (it may be cropped or saved again).") }
        if !similarReceipts.isEmpty { lines.append("A saved receipt image looks very similar.") }
        if !transactionMatches.isEmpty {
            lines.append(transactionMatches.count == 1 ? "1 transaction you already recorded may be this payment."
                                                       : "\(transactionMatches.count) transactions you already recorded may be this payment.")
        }
        if !draftMatches.isEmpty { lines.append("An unfinished inbox entry has the same amount and day.") }
        if !sessionMatches.isEmpty { lines.append("Another screenshot in this session has the same amount and day.") }
        return lines
    }
}

/// What duplicate checks know about another screenshot in this session.
struct ScreenshotSessionEvidence: Equatable, Sendable {
    var id: UUID
    var fileHash: String?
    var fingerprint: String?
    var amountMinorUnits: Int64?
    var currencyCode: String?
    var date: Date?
}

enum CaptureDuplicateFinder {
    static let maximumSuggestions = 3

    /// - Parameters:
    ///   - transactions: only those near the screenshot's date (one range fetch by the caller).
    static func report(for review: CaptureReview, itemId: UUID, fileHash: String?, fingerprint: String?,
                       seenFiles: [String: UUID], session: [ScreenshotSessionEvidence], receipts: [ReceiptFingerprintEntry],
                       transactions: [TransactionRecord], drafts: [InboxDraftRecord], calendar: Calendar,
                       config: ReconciliationConfig = ReconciliationConfig()) -> CaptureDuplicateReport {
        var report = CaptureDuplicateReport()
        if let fileHash, let other = seenFiles[fileHash], other != itemId { report.sameFileAs = other }

        if let own = fingerprint.flatMap(ImageFingerprint.parse) {
            let threshold = DuplicateDetectionService.similarImageThreshold
            report.similarSessionItems = session.filter { s in
                s.id != itemId && s.id != report.sameFileAs
                    && (s.fingerprint.flatMap(ImageFingerprint.parse).map { ImageFingerprint.distance(own, $0) <= threshold } ?? false)
            }.map(\.id)
            report.similarReceipts = receipts.filter { r in
                r.fingerprint.flatMap(ImageFingerprint.parse).map { ImageFingerprint.distance(own, $0) <= threshold } ?? false
            }.map(\.id)
        }

        let amount = review.draft.amountMinorUnits
        let currency = review.draft.currencyCode
        let dated = review.isSettled(.date) ? review.draft.date : review.extraction.date.value
        if let amount, amount > 0, let date = dated {
            report.transactionMatches = transactionMatches(for: review, amount: amount, currency: currency, date: date,
                                                           candidates: transactions, calendar: calendar, config: config)
            report.draftMatches = drafts.filter { d in
                d.amountMinorUnits == amount && d.currencyCode == currency && (d.date.map { calendar.isDate($0, inSameDayAs: date) } ?? false)
            }.map(\.id)
            report.sessionMatches = session.filter { s in
                s.id != itemId && s.id != report.sameFileAs && s.amountMinorUnits == amount && s.currencyCode == currency
                    && (s.date.map { calendar.isDate($0, inSameDayAs: date) } ?? false)
            }.map(\.id)
        }
        return report
    }

    /// Existing transactions that may be this payment, scored by the statement reconciliation rules
    /// (amount, date, merchant, account and direction). A transaction recorded on a different known
    /// payment method is never suggested; an unknown account lowers confidence.
    static func transactionMatches(for review: CaptureReview, amount: Int64, currency: String, date: Date,
                                   candidates: [TransactionRecord], calendar: Calendar,
                                   config: ReconciliationConfig = ReconciliationConfig()) -> [FinancialInboxMatch] {
        let event = review.event
        let type = event?.transactionType
        let direction: StatementDirection
        let kind: StatementLineKind
        switch event {
        case .refund?: direction = .moneyIn; kind = .refund
        case .income?: direction = .moneyIn; kind = .deposit
        case .cardRepayment?: direction = .moneyOut; kind = .cardPayment
        case .internalTransfer?: direction = .moneyOut; kind = .transfer
        case .expense?, .familySupport?: direction = .moneyOut; kind = .purchase
        default:
            direction = review.extraction.direction == .moneyIn ? .moneyIn : .moneyOut
            kind = .unknown
        }
        let merchant = review.draft.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = StatementLineInput(id: UUID(), transactionDate: date, postingDate: nil, description: merchant,
                                      amountMinorUnits: amount, currencyCode: currency, direction: direction, kind: kind)
        let accountId = review.knownAccountId
        let account = ReconciliationAccount(paymentMethodId: accountId, isCreditCard: event == .cardRepayment, displayName: "the same payment method")
        let service = StatementReconciliationService(config: config, calendar: calendar)
        let found = candidates
            .filter { t in
                guard t.currencyCode == currency else { return false }
                if let type, t.transactionType != type { return false }
                if type == .expense || type == .income, t.isRefund != (event == .refund) { return false }
                // Two different known accounts are two payments.
                if let accountId {
                    let methods = [t.paymentMethodId, t.transferDestinationPaymentMethodId].compactMap { $0 }
                    if !methods.isEmpty && !methods.contains(accountId) { return false }
                }
                return true
            }
            .compactMap { service.candidate(line: line, transaction: $0, account: account) }
            .filter { $0.strength != .weak }
            .sorted { ($0.score, -abs($0.dateDifferenceDays), $0.transactionId.uuidString) > ($1.score, -abs($1.dateDifferenceDays), $1.transactionId.uuidString) }
        return found.prefix(maximumSuggestions).map { c in
            let exact = c.amountDifferenceMinorUnits == 0 && c.dateDifferenceDays == 0 && c.merchantSimilarity >= 99
            let strength: FinancialInboxMatch.Strength = exact ? .exact : (c.strength == .strong ? .likely : .possible)
            let noun = review.extraction.source.evidenceNoun
            var reasons = c.reasons.map { $0.replacingOccurrences(of: "Statement is", with: "\(noun) is") }
            if merchant.isEmpty, let i = reasons.firstIndex(of: "Merchant names differ") {
                reasons[i] = "\(noun) has no name to compare"
            }
            if let i = reasons.firstIndex(of: "No payment method to compare") {
                reasons[i] = "The account isn't known on both, so that can't be compared"
            }
            return FinancialInboxMatch(transactionId: c.transactionId, strength: strength, score: c.score, reasons: reasons,
                                       amountDifferenceMinorUnits: c.amountDifferenceMinorUnits, dateDifferenceDays: c.dateDifferenceDays)
        }
    }

    /// Days either side of the screenshot's date that transactions are fetched for.
    static func searchRadiusDays(_ config: ReconciliationConfig = ReconciliationConfig()) -> Int {
        config.window.rawValue + config.extendedSearchDays + 1
    }
}
