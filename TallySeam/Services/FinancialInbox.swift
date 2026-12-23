import Foundation

// Momentum Phase 5: Tally Financial Inbox. "Capture now. Review later. Record once."
//
// The inbox is derived, not stored: it gathers things that are already waiting somewhere in the app
// (receipts saved for later, unfinished Quick Capture drafts, saved statements with lines to review,
// files and screenshots picked this session, and possible duplicate transactions) into one queue. Nothing here writes data, and opening the inbox
// never creates, changes or deletes a financial record. Pure value types and rules only: no
// SwiftData, no clock (the caller passes `now`).

// MARK: Sources

/// What an inbox item is.
enum FinancialInboxSource: String, CaseIterable, Sendable, Codable {
    /// A receipt image saved for later review (camera, photo library or an image file).
    case receipt
    /// A saved statement with lines or balance checks still to look at. One item per statement,
    /// however many lines are open: the lines are its parts, not separate tasks.
    case statement
    /// A file picked this session that hasn't been saved yet (PDF, CSV, text or image). Kept in
    /// memory only, until TallySeam closes.
    case importedFile
    /// Two transactions that look like the same purchase recorded twice.
    case possibleDuplicate
    /// An unfinished Quick Capture entry (schema 9.0.0). Not a transaction until the user confirms it.
    case draft
    /// A financial screenshot picked this session (Momentum Phase 8), read on this iPhone and waiting
    /// for review. Kept in memory only, until TallySeam closes.
    case screenshot
    /// A file shared from Photos, Files or another app, not opened yet. Kept protected on this iPhone, for up to 7 days.
    case sharedFile

    var title: String {
        switch self {
        case .receipt: "Receipt"
        case .statement: "Statement"
        case .importedFile: "File"
        case .possibleDuplicate: "Possible duplicate"
        case .draft: "Unfinished entry"
        case .screenshot: "Screenshot"
        case .sharedFile: "Shared file"
        }
    }

    var systemImage: String {
        switch self {
        case .receipt: "receipt"
        case .statement: "doc.text.magnifyingglass"
        case .importedFile: "doc"
        case .possibleDuplicate: "square.on.square"
        case .draft: "square.and.pencil"
        case .screenshot: "rectangle.on.rectangle"
        case .sharedFile: "square.and.arrow.down.on.square"
        }
    }
}

/// Ways to add something to the inbox. Only `isAvailable` methods are ever offered; the others are
/// placeholders for later Momentum phases and must not appear as working actions.
enum FinancialInboxCaptureMethod: String, CaseIterable, Sendable {
    case camera, photoLibrary, files
    case quickCaptureDraft, bankingScreenshot, voice, shortcutsPayment, appIntent, watch, shareSheet

    var isAvailable: Bool {
        switch self {
        case .camera, .photoLibrary, .files, .quickCaptureDraft, .bankingScreenshot, .voice, .shortcutsPayment, .appIntent, .watch, .shareSheet: true
        }
    }

    static var available: [FinancialInboxCaptureMethod] { allCases.filter(\.isAvailable) }

    var title: String {
        switch self {
        case .camera: "Take Photo of a Receipt"
        case .photoLibrary: "Choose Receipt Photo"
        case .files: "Choose Statement or File"
        case .quickCaptureDraft: "Start an Entry to Finish Later"
        case .bankingScreenshot: "Import Financial Screenshot"
        case .voice: "Speak or Type an Entry"
        case .shortcutsPayment: "Set Up Tally Tap Payment Capture"
        case .appIntent: "Add with Siri or Shortcuts"
        case .watch: "Add from Apple Watch"
        case .shareSheet: "Share from Photos or Files"
        }
    }

    var systemImage: String {
        switch self {
        case .camera: "camera"
        case .photoLibrary: "photo.on.rectangle"
        case .files: "folder"
        case .quickCaptureDraft: "bolt"
        case .bankingScreenshot: "rectangle.on.rectangle"
        case .voice: "mic"
        case .shortcutsPayment: "wave.3.right.circle"
        case .appIntent: "waveform"
        case .watch: "applewatch"
        case .shareSheet: "square.and.arrow.up"
        }
    }
}

// MARK: Status

enum FinancialInboxStatus: String, CaseIterable, Sendable, Codable {
    /// Saved, but no text could be read from it.
    case captured
    /// Being read right now.
    case processing
    case readyForReview
    /// Read, but something needed (amount, date, unread statement lines) is missing.
    case missingInformation
    /// An existing transaction may be the same payment. Never linked without the user.
    case possibleMatch
    /// Statement lines to decide, deleted matches, or a balance difference.
    case needsReconciliation
    case passwordRequired
    case processingFailed
    /// Looked at; nothing left to do (for example every statement line decided).
    case reviewed
    /// A transaction was saved for it, or it was attached to an existing one.
    case recorded
    /// The user set the suggestion aside (for example "Not a duplicate").
    case dismissed
    /// Read from a screenshot, but the amount, currency, date, status or type needs the user (Phase 8); or a payment a
    /// Shortcuts automation captured, which nobody has confirmed yet (Phase 10).
    case needsConfirmation
    /// A screenshot of a payment that hasn't finished (pending, scheduled or requested). Never counted.
    case paymentPending

    var title: String {
        switch self {
        case .captured: "Captured"
        case .processing: "Reading"
        case .readyForReview: "Ready for review"
        case .missingInformation: "Missing information"
        case .possibleMatch: "Possible match"
        case .needsReconciliation: "Needs reconciliation"
        case .passwordRequired: "Password required"
        case .processingFailed: "Couldn't be read"
        case .reviewed: "Reviewed"
        case .recorded: "Recorded"
        case .dismissed: "Dismissed"
        case .needsConfirmation: "Needs confirmation"
        case .paymentPending: "Payment pending"
        }
    }

    var systemImage: String {
        switch self {
        case .captured: "tray.and.arrow.down"
        case .processing: "hourglass"
        case .readyForReview: "checklist"
        case .missingInformation: "questionmark.circle"
        case .possibleMatch: "link.badge.plus"
        case .needsReconciliation: "arrow.left.arrow.right"
        case .passwordRequired: "lock.doc"
        case .processingFailed: "exclamationmark.triangle"
        case .reviewed: "checkmark.circle"
        case .recorded: "checkmark.circle.fill"
        case .dismissed: "xmark.circle"
        case .needsConfirmation: "exclamationmark.bubble"
        case .paymentPending: "clock"
        }
    }

    /// Still waiting for the user. Processing isn't counted: there's nothing to do yet.
    var isActionable: Bool {
        switch self {
        case .captured, .readyForReview, .missingInformation, .possibleMatch, .needsReconciliation, .passwordRequired, .processingFailed,
             .needsConfirmation, .paymentPending: true
        case .processing, .reviewed, .recorded, .dismissed: false
        }
    }

    var needsAttention: Bool {
        switch self {
        case .missingInformation, .needsReconciliation, .passwordRequired, .processingFailed, .captured, .needsConfirmation: true
        default: false
        }
    }

    /// Lower comes first when sorting by priority.
    var priority: Int {
        switch self {
        case .passwordRequired: 0
        case .processingFailed: 1
        case .possibleMatch: 2
        case .needsConfirmation: 3
        case .needsReconciliation: 4
        case .missingInformation: 5
        case .readyForReview: 6
        case .paymentPending: 7
        case .captured: 8
        case .processing: 9
        case .reviewed: 10
        case .recorded: 11
        case .dismissed: 12
        }
    }
}

/// What may happen to an inbox item. Statuses are derived from stored records, so these rules
/// describe which record change moves an item where; they also check each operation's outcome.
enum FinancialInboxTransitions {
    /// Evidence an operation reports. `.recorded` needs a transaction that was re-read from the
    /// store after the save, never the caller's word.
    enum Evidence: Equatable, Sendable {
        case none
        /// A transaction now exists that carries this item (its receipt id, or a confirmed statement line).
        case transactionVerified(UUID)
        case dismissedByUser
        case allPartsDecided
    }

    static func isAllowed(from: FinancialInboxStatus, to: FinancialInboxStatus, evidence: Evidence) -> Bool {
        if from == to { return true }
        switch to {
        case .recorded:
            // Only from a reviewable state, and only with a verified transaction.
            guard case .transactionVerified = evidence else { return false }
            return [.captured, .readyForReview, .missingInformation, .possibleMatch, .needsReconciliation, .needsConfirmation].contains(from)
        case .dismissed:
            return evidence == .dismissedByUser && from.isActionable
        case .reviewed:
            return evidence == .allPartsDecided
                && [.needsReconciliation, .possibleMatch, .missingInformation, .readyForReview, .needsConfirmation, .paymentPending].contains(from)
        case .processing:
            return [.captured, .processingFailed, .passwordRequired].contains(from)
        case .readyForReview, .missingInformation, .possibleMatch, .needsReconciliation, .captured, .needsConfirmation, .paymentPending:
            // New information (a read finished, a match appeared, a transaction was deleted) can
            // bring an item back. A recorded item comes back only if its transaction is gone.
            return from != .dismissed || to == .possibleMatch
        case .passwordRequired, .processingFailed:
            return from == .processing
        }
    }
}

// MARK: Matching

/// A transaction that may be the same payment as an inbox item. Always a suggestion: linking needs
/// the user's confirmation, and nothing is merged, deleted or overwritten.
struct FinancialInboxMatch: Identifiable, Equatable, Sendable {
    enum Strength: String, Sendable, Comparable {
        case possible, likely, exact
        var title: String {
            switch self {
            case .exact: "Same amount, date and merchant"
            case .likely: "Likely the same payment"
            case .possible: "Possible match"
            }
        }
        private var rank: Int { [.possible: 0, .likely: 1, .exact: 2][self] ?? 0 }
        static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
    }

    var transactionId: UUID
    var strength: Strength
    var score: Int
    /// Plain-language evidence, one fact each.
    var reasons: [String]
    var amountDifferenceMinorUnits: Int64
    var dateDifferenceDays: Int
    var id: UUID { transactionId }
}

/// What the matcher needs from a receipt.
struct InboxReceiptEvidence: Equatable, Sendable {
    var id: UUID
    var merchant: String?
    var date: Date?
    var totalMinorUnits: Int64?
    var currencyCode: String?
}

/// Suggests existing transactions for a receipt, reusing the statement reconciliation scorer, whose
/// hard rules already cover currency, refunds, transfers and card repayments.
enum FinancialInboxMatcher {
    static let maximumSuggestions = 3

    static func matches(for receipt: InboxReceiptEvidence, candidates: [TransactionRecord], calendar: Calendar,
                        config: ReconciliationConfig = ReconciliationConfig()) -> [FinancialInboxMatch] {
        // A receipt without an amount, a date or a currency can't be compared fairly.
        guard let amount = receipt.totalMinorUnits, amount > 0, let date = receipt.date, let currency = receipt.currencyCode else { return [] }
        let merchant = receipt.merchant?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let line = StatementLineInput(id: receipt.id, transactionDate: date, postingDate: nil, description: merchant,
                                      amountMinorUnits: amount, currencyCode: currency, direction: .moneyOut, kind: .purchase)
        // A receipt says nothing about the card used: unknown, which lowers confidence.
        let account = ReconciliationAccount(paymentMethodId: nil, isCreditCard: false, displayName: "")
        let service = StatementReconciliationService(config: config, calendar: calendar)
        let found = candidates
            // Only an expense without a receipt can take this one (one receipt per transaction).
            .filter { $0.receiptId == nil && $0.transactionType == .expense && !$0.isRefund && $0.currencyCode == currency }
            .compactMap { service.candidate(line: line, transaction: $0, account: account) }
            .filter { $0.strength != .weak }
            .sorted { ($0.score, -abs($0.dateDifferenceDays), $0.transactionId.uuidString) > ($1.score, -abs($1.dateDifferenceDays), $1.transactionId.uuidString) }
        return found.prefix(maximumSuggestions).map { c in
            let exact = c.amountDifferenceMinorUnits == 0 && c.dateDifferenceDays == 0 && c.merchantSimilarity >= 99
            let strength: FinancialInboxMatch.Strength = exact ? .exact : (c.strength == .strong ? .likely : .possible)
            var reasons = c.reasons.map { $0.replacingOccurrences(of: "Statement is", with: "Receipt is") }
            if merchant.isEmpty, let i = reasons.firstIndex(of: "Merchant names differ") {
                reasons[i] = "The receipt has no merchant name to compare"
            }
            if let i = reasons.firstIndex(of: "No payment method to compare") {
                reasons[i] = "A receipt doesn't show which card or account paid, so that can't be compared"
            }
            reasons.removeAll { $0 == "Money out matches an expense" }
            return FinancialInboxMatch(transactionId: c.transactionId, strength: strength, score: c.score, reasons: reasons,
                                       amountDifferenceMinorUnits: c.amountDifferenceMinorUnits, dateDifferenceDays: c.dateDifferenceDays)
        }
    }
}

/// Two transactions that may be one purchase recorded twice.
struct InboxDuplicatePair: Equatable, Sendable {
    var first: TransactionRecord
    var second: TransactionRecord

    /// Order-independent, so dismissing a pair holds whichever way it is found.
    var key: String {
        let ids = [first.id.uuidString, second.id.uuidString].sorted()
        return "duplicate:\(ids[0]):\(ids[1])"
    }
}

/// Finds possible duplicates with `DuplicateDetectionService`'s rule (same amount, same day,
/// overlapping name) plus the safeguards Quick Capture already uses. Never deletes or merges anything.
enum DuplicatePairFinder {
    /// Expenses only; refunds pair only with refunds. Two records that each have their own confirmed
    /// statement line are separate purchases. Two different known payment methods are two payments.
    static func pairs(_ records: [TransactionRecord], supportedIds: Set<UUID>, calendar: Calendar) -> [InboxDuplicatePair] {
        struct Key: Hashable { var day: Date; var amount: Int64; var currency: String; var refund: Bool }
        var groups: [Key: [TransactionRecord]] = [:]
        for r in records where r.transactionType == .expense && r.amountMinorUnits > 0 {
            groups[Key(day: calendar.startOfDay(for: r.transactionDate), amount: r.amountMinorUnits, currency: r.currencyCode, refund: r.isRefund),
                   default: []].append(r)
        }
        var result: [InboxDuplicatePair] = []
        for group in groups.values where group.count > 1 {
            let sorted = group.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
            for (i, a) in sorted.enumerated() {
                for b in sorted[(i + 1)...] {
                    if supportedIds.contains(a.id) && supportedIds.contains(b.id) { continue }
                    if let pa = a.paymentMethodId, let pb = b.paymentMethodId, pa != pb { continue }
                    let found = DuplicateDetectionService.findDuplicates(fingerprint: nil, amountMinorUnits: a.amountMinorUnits, date: a.transactionDate,
                                                                         merchant: a.merchant ?? a.title, receipts: [], transactions: [b], calendar: calendar)
                    if !found.isEmpty { result.append(InboxDuplicatePair(first: a, second: b)) }
                }
            }
        }
        return result.sorted { ($0.first.transactionDate, $0.key) > ($1.first.transactionDate, $1.key) }
    }

    /// Plain-language evidence for a pair.
    static func reasons(_ p: InboxDuplicatePair) -> [String] {
        var r = ["Same amount and currency", "Same day"]
        let a = MerchantName.normalize(p.first.merchant ?? p.first.title), b = MerchantName.normalize(p.second.merchant ?? p.second.title)
        r.append(a.isEmpty || b.isEmpty ? "One has no merchant name" : (a == b ? "Same merchant" : "Similar merchant names"))
        switch (p.first.paymentMethodId, p.second.paymentMethodId) {
        case let (x?, y?) where x == y: r.append("Same payment method")
        case (nil, nil): r.append("No payment method on either")
        default: r.append("Only one has a payment method")
        }
        if p.first.receiptId != nil || p.second.receiptId != nil { r.append("One came from a receipt") }
        r.append("They may both be right, for example two identical purchases.")
        return r
    }
}

// MARK: Items

/// The stored or in-memory record an item points to.
enum FinancialInboxReference: Hashable, Sendable {
    case receipt(UUID)
    case statement(UUID)
    case importedFile(UUID)
    case duplicatePair(UUID, UUID)
    case draft(UUID)
    /// A screenshot in this session's list (Phase 8). Memory only.
    case screenshot(UUID)
    /// A file shared from another app that hasn't been opened yet.
    case sharedFile(UUID)
    case processing
}

/// What the user can do with an item. Only actions that fit the item's source and state are offered.
enum FinancialInboxAction: String, CaseIterable, Sendable {
    case reviewReceipt, linkToExisting, leaveForLater, discardReceipt
    case reviewStatement
    case resumeImport, mapColumns, readAsReceipt, enterPassword, retry, removeFromList
    case compareDuplicates, notADuplicate
    case finishDraft, discardDraft
    case reviewScreenshot, readScreenshotAgain, removeScreenshot
    case reviewSharedFile, removeSharedFile

    var title: String {
        switch self {
        case .reviewReceipt: "Review Receipt"
        case .linkToExisting: "Attach to Existing Transaction"
        case .leaveForLater: "Leave for Later"
        case .discardReceipt: "Discard Receipt"
        case .reviewStatement: "Review Statement"
        case .resumeImport: "Check and Save Statement"
        case .mapColumns: "Map Columns and Import"
        case .readAsReceipt: "Read as Receipt"
        case .enterPassword: "Enter Password"
        case .retry: "Choose the File Again"
        case .removeFromList: "Remove from Inbox"
        case .compareDuplicates: "Compare Transactions"
        case .notADuplicate: "Not a Duplicate"
        case .finishDraft: "Finish Entry"
        case .discardDraft: "Discard Entry"
        case .reviewScreenshot: "Review Screenshot"
        case .readScreenshotAgain: "Read Again"
        case .removeScreenshot: "Remove from List"
        case .reviewSharedFile: "Review Shared Files"
        case .removeSharedFile: "Remove Shared File"
        }
    }

    /// Changes nothing financial, but the user still confirms (it can't be undone).
    var needsConfirmation: Bool { self == .discardReceipt || self == .notADuplicate || self == .discardDraft }
}

struct FinancialInboxItem: Identifiable, Equatable, Sendable {
    var id: String
    var source: FinancialInboxSource
    var status: FinancialInboxStatus
    var title: String
    var detail: String
    /// When it was captured or imported.
    var captureDate: Date?
    /// The day the payment happened, when known. Undated items are never assigned to a day.
    var transactionDay: DayKey?
    var amountMinorUnits: Int64?
    var currencyCode: String?
    var reference: FinancialInboxReference
    var matches: [FinancialInboxMatch] = []
    var actions: [FinancialInboxAction] = []
    var notes: [String] = []
    /// Parts still to decide inside this one item (open statement lines). Never counted as separate items.
    var openParts = 0
    /// Held in memory only, until TallySeam closes.
    var isSessionOnly = false
    /// Searchable text that isn't shown as the title (a file name, for example).
    var searchText = ""
    /// Read from a screenshot: a session screenshot, or an unfinished entry saved from one.
    var fromScreenshot = false
    /// What the person said a shared file is.
    var sharedAs: SharedFileKind?

    var isActionable: Bool { status.isActionable }
}

// MARK: Inputs

struct InboxReceiptInput: Equatable, Sendable {
    var id: UUID
    var importedAt: Date
    var merchant: String?
    var date: Date?
    var totalMinorUnits: Int64?
    var currencyCode: String?
    var hasText: Bool
    /// Another receipt has the same or a very similar image.
    var looksLikeImageAlreadyImported = false
    /// It was saved with a transaction that has since been deleted. Its old "reviewed" status is not
    /// trusted: without a transaction it is back in the inbox.
    var transactionWasDeleted = false
    var matches: [FinancialInboxMatch] = []

    var evidence: InboxReceiptEvidence {
        InboxReceiptEvidence(id: id, merchant: merchant, date: date, totalMinorUnits: totalMinorUnits, currencyCode: currencyCode)
    }
}

struct InboxStatementInput: Equatable, Sendable {
    /// Counts and verdict, exactly as Tally Rings reads them, so both use one reconciliation rule.
    var counts: RingStatementInput
    var filename: String
    var periodStart: Date?
    var periodEnd: Date?
    var importedAt: Date
    var suggestedLineCount: Int
    var pageCount: Int
}

struct InboxFileInput: Equatable, Sendable {
    enum State: Equatable, Sendable {
        case statementRead(transactions: Int, toCheck: Int, kind: String)
        case csvRead(rows: Int)
        case imageRead
        case passwordRequired
        case failed(String)
    }
    var id: UUID
    var filename: String
    var format: DocumentFormat
    var addedAt: Date
    var state: State
}

/// An unfinished Quick Capture entry, as the inbox needs it. No category or account names: only
/// what the list shows.
struct InboxDraftInput: Equatable, Sendable {
    var id: UUID
    var type: TransactionType
    var title: String
    var amountMinorUnits: Int64?
    var currencyCode: String
    var date: Date?
    var createdAt: Date
    var updatedAt: Date
    var isRefund: Bool
    var source: InboxDraftSource = .quickCapture
    /// Whether a payment method is set (Phase 10 shows a captured payment without one as needing confirmation).
    var hasPaymentMethod = false

    init(_ r: InboxDraftRecord) {
        id = r.id; type = r.type; title = r.displayTitle; amountMinorUnits = r.amountMinorUnits; currencyCode = r.currencyCode
        date = r.date; createdAt = r.createdAt; updatedAt = r.updatedAt; isRefund = r.isRefund; source = r.source
        hasPaymentMethod = r.paymentMethodId != nil
    }
}

/// A screenshot from this session's list, as the inbox needs it (Phase 8). Values only; the date is
/// given only when it is reliable (clearly printed or chosen by the user), so an item is never put on a
/// day by a guess.
struct InboxScreenshotInput: Equatable, Sendable {
    enum State: Equatable, Sendable { case waiting, reading, failed(String), ready, recorded }
    var id: UUID
    var addedAt: Date
    var position: Int
    var state: State
    var title: String?
    var amountMinorUnits: Int64?
    var currencyCode: String?
    var reliableDate: Date?
    var classification: CaptureClassification?
    var status: CapturePaymentStatus?
    /// Amount, currency, date, status or type still waits for the user.
    var needsConfirmation = false
    var possibleMatches = 0
    var canRetry = false
}

/// A file shared with TallySeam that waits to be opened. Nothing in it has been read, so only its name, size and what the
/// person said it is are known.
struct InboxSharedFileInput: Equatable, Sendable {
    var id: UUID
    var name: String
    var format: String
    var byteCount: Int
    var kind: SharedFileKind
    var sharedAt: Date
    var expiresAt: Date
    var problem: String?
}

struct FinancialInboxInput: Sendable {
    var now: Date
    var calendar: Calendar
    var receipts: [InboxReceiptInput] = []
    var statements: [InboxStatementInput] = []
    var files: [InboxFileInput] = []
    var drafts: [InboxDraftInput] = []
    /// Screenshots picked this session (Phase 8). Memory only.
    var screenshots: [InboxScreenshotInput] = []
    /// Files shared from another app and not opened yet.
    var sharedFiles: [InboxSharedFileInput] = []
    /// "Reading 2 of 5: name", while the import center is reading.
    var processingMessage: String?
    var duplicates: [InboxDuplicatePair] = []
    /// Keys of suggestions the user set aside.
    var dismissed: Set<String> = []
}

// MARK: Snapshot

struct FinancialInboxSummary: Equatable, Sendable {
    var actionable = 0
    var ready = 0
    var possibleMatches = 0
    var needsAttention = 0
    var isProcessing = false
    /// Open lines across all statement items, explained as parts of those statements.
    var openStatementLines = 0
    var statementsWithOpenLines = 0

    var isCaughtUp: Bool { actionable == 0 && !isProcessing }

    /// One calm line for Home.
    var headline: String {
        if isCaughtUp { return "You're all caught up." }
        if actionable == 0 { return "Reading your files…" }
        return actionable == 1 ? "1 item waiting" : "\(actionable) items waiting"
    }

    var detail: String? {
        var parts: [String] = []
        if ready > 0 { parts.append("\(ready) ready") }
        if possibleMatches > 0 { parts.append(possibleMatches == 1 ? "1 possible match" : "\(possibleMatches) possible matches") }
        if needsAttention > 0 { parts.append("\(needsAttention) need\(needsAttention == 1 ? "s" : "") attention") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

struct FinancialInboxSnapshot: Equatable, Sendable {
    var items: [FinancialInboxItem]
    var summary: FinancialInboxSummary

    func item(id: String) -> FinancialInboxItem? { items.first { $0.id == id } }

    /// Items whose payment happened on `day` (for Tally Daily).
    func items(on day: DayKey) -> [FinancialInboxItem] { items.filter { $0.transactionDay == day && $0.isActionable } }
}

/// Builds the inbox from its inputs.
enum FinancialInboxService {
    static func snapshot(_ input: FinancialInboxInput) -> FinancialInboxSnapshot {
        var items: [FinancialInboxItem] = []
        items += input.receipts.map { receiptItem($0, calendar: input.calendar) }
        items += input.statements.compactMap { statementItem($0) }
        items += input.files.map(fileItem)
        items += input.drafts.map { draftItem($0, calendar: input.calendar) }
        items += input.screenshots.map { screenshotItem($0, calendar: input.calendar) }
        items += input.sharedFiles.map { sharedFileItem($0, calendar: input.calendar) }
        items += input.duplicates.filter { !input.dismissed.contains($0.key) }.map { duplicateItem($0, calendar: input.calendar) }
        if let message = input.processingMessage {
            items.append(FinancialInboxItem(id: "processing", source: .importedFile, status: .processing, title: "Reading files",
                                            detail: message, captureDate: input.now, reference: .processing, isSessionOnly: true))
        }
        let active = items.filter { $0.isActionable || $0.status == .processing }
        return FinancialInboxSnapshot(items: sort(active, by: .priority), summary: summarize(active))
    }

    static func summarize(_ items: [FinancialInboxItem]) -> FinancialInboxSummary {
        var s = FinancialInboxSummary()
        for i in items {
            if i.status == .processing { s.isProcessing = true }
            guard i.isActionable else { continue }
            s.actionable += 1
            if i.status == .readyForReview { s.ready += 1 }
            if i.status == .possibleMatch { s.possibleMatches += 1 }
            if i.status.needsAttention { s.needsAttention += 1 }
            if i.source == .statement && i.openParts > 0 {
                s.openStatementLines += i.openParts
                s.statementsWithOpenLines += 1
            }
        }
        return s
    }

    // MARK: Receipts

    static func receiptItem(_ r: InboxReceiptInput, calendar: Calendar) -> FinancialInboxItem {
        let status: FinancialInboxStatus
        var notes: [String] = []
        if !r.hasText {
            status = .captured
            notes.append("No text could be read. You can still enter the details yourself.")
        } else if r.totalMinorUnits == nil || r.date == nil || r.currencyCode == nil {
            status = .missingInformation
            var missing: [String] = []
            if r.totalMinorUnits == nil { missing.append("total") }
            if r.date == nil { missing.append("date") }
            if r.currencyCode == nil { missing.append("currency") }
            notes.append("No \(missing.joined(separator: " or ")) was found on the receipt.")
        } else if !r.matches.isEmpty {
            status = .possibleMatch
        } else {
            status = .readyForReview
        }
        if r.transactionWasDeleted { notes.append("It was saved with a transaction that has since been deleted. Record it again, attach it, or discard it.") }
        if r.looksLikeImageAlreadyImported { notes.append("This image looks like one that was already imported.") }
        notes.append("Values read from a receipt can be wrong. Check them before saving.")
        var detailParts: [String] = []
        if let total = r.totalMinorUnits, let currency = r.currencyCode { detailParts.append(CurrencyMath.format(total, currencyCode: currency)) }
        if let date = r.date { detailParts.append(DayKey(date, calendar: calendar).string) }
        if status == .possibleMatch { detailParts.append(r.matches.count == 1 ? "1 possible match" : "\(r.matches.count) possible matches") }
        var actions: [FinancialInboxAction] = [.reviewReceipt]
        if !r.matches.isEmpty { actions.append(.linkToExisting) }
        actions += [.leaveForLater, .discardReceipt]
        return FinancialInboxItem(
            id: "receipt:\(r.id.uuidString)", source: .receipt, status: status,
            title: nonEmpty(r.merchant) ?? "Receipt", detail: detailParts.isEmpty ? "Saved for later" : detailParts.joined(separator: " · "),
            captureDate: r.importedAt, transactionDay: r.date.map { DayKey($0, calendar: calendar) },
            amountMinorUnits: r.totalMinorUnits, currencyCode: r.currencyCode, reference: .receipt(r.id), matches: r.matches,
            actions: actions, notes: notes)
    }

    // MARK: Statements

    /// nil when there's nothing left to do: every line decided and nothing contradicts it. A balance
    /// that can't be proven from the document alone (no opening or closing balance printed) isn't a
    /// task, because the user can't fix the document.
    static func statementItem(_ s: InboxStatementInput) -> FinancialInboxItem? {
        let c = s.counts
        let ringStatus = TallyRingsService.status(of: c)
        let status: FinancialInboxStatus
        var notes: [String] = []
        switch ringStatus {
        case .linesOpen(let n):
            status = s.suggestedLineCount > 0 ? .possibleMatch : .needsReconciliation
            notes.append(n == 1 ? "1 line still to confirm, add or skip." : "\(n) lines still to confirm, add or skip.")
            if s.suggestedLineCount > 0 {
                notes.append(s.suggestedLineCount == 1 ? "1 line has a suggested match waiting for you." : "\(s.suggestedLineCount) lines have suggested matches waiting for you.")
            }
        case .missingTransactions(let n):
            status = .needsReconciliation
            notes.append(n == 1 ? "1 line was matched to a transaction that has since been deleted." : "\(n) lines were matched to transactions that have since been deleted.")
        case .balanceDifferences:
            status = .needsReconciliation
            notes.append("The lines don't add up to the balance printed on the statement.")
        case .balanceNotProven:
            guard c.unreadLineCount > 0 else { return nil }
            status = .missingInformation
            notes.append(c.unreadLineCount == 1 ? "1 line couldn't be read, so the statement may be incomplete." : "\(c.unreadLineCount) lines couldn't be read, so the statement may be incomplete.")
        case .nothingConfirmed, .reconciled:
            return nil
        }
        let decided = max(0, c.lineCount - c.openLineCount)
        let detail = "\(c.lineCount) transactions read · \(decided) of \(c.lineCount) reviewed"
        notes.append("Reading a statement, reviewing its lines and reconciling it are separate steps. It is reconciled only when every line is decided, at least one is tied to your records, and the balance is proven.")
        return FinancialInboxItem(
            id: "statement:\(c.id.uuidString)", source: .statement, status: status, title: c.displayName, detail: detail,
            captureDate: s.importedAt, transactionDay: nil, reference: .statement(c.id), actions: [.reviewStatement], notes: notes,
            openParts: c.openLineCount, searchText: s.filename)
    }

    // MARK: Files picked this session

    static func fileItem(_ f: InboxFileInput) -> FinancialInboxItem {
        let status: FinancialInboxStatus
        let detail: String
        var actions: [FinancialInboxAction]
        switch f.state {
        case .statementRead(let n, let toCheck, let kind):
            status = .readyForReview
            detail = toCheck > 0 ? "\(kind) · \(n) transactions read · \(toCheck) to check" : "\(kind) · \(n) transactions read"
            actions = [.resumeImport]
        case .csvRead(let rows):
            status = .readyForReview
            detail = "Transaction export · \(rows) rows"
            actions = [.mapColumns]
        case .imageRead:
            status = .readyForReview
            detail = "Image · read it as a receipt"
            actions = [.readAsReceipt]
        case .passwordRequired:
            status = .passwordRequired
            detail = "Password protected. The password is used once and never saved."
            actions = [.enterPassword]
        case .failed(let reason):
            status = .processingFailed
            detail = reason
            actions = [.retry]
        }
        actions.append(.removeFromList)
        return FinancialInboxItem(
            id: "file:\(f.id.uuidString)", source: .importedFile, status: status, title: f.filename, detail: detail, captureDate: f.addedAt,
            reference: .importedFile(f.id), actions: actions,
            notes: ["Picked this session and not saved yet. It stays here only until TallySeam closes."], isSessionOnly: true,
            searchText: f.format.displayName)
    }

    // MARK: Drafts

    static func draftItem(_ d: InboxDraftInput, calendar: Calendar) -> FinancialInboxItem {
        var detail: [String] = [d.type == .income ? (d.isRefund ? "Income reversal" : "Income") : (d.isRefund ? "Refund" : "Expense")]
        var notes = ["Not recorded yet, so it isn't in any total. It becomes a transaction only when you finish it."]
        var status: FinancialInboxStatus
        if let amount = d.amountMinorUnits {
            detail.append(CurrencyMath.format(amount, currencyCode: d.currencyCode))
            status = .readyForReview
        } else {
            detail.append("no amount yet")
            notes.insert("Add the amount to finish it.", at: 0)
            status = .missingInformation
        }
        if d.source == .screenshot {
            detail.append("from a screenshot")
            notes.append("Saved from a screenshot. Only the values you reviewed were kept, not the image or its text.")
        } else if d.source == .voice {
            detail.append("from voice")
            notes.append("Saved from Tally Voice. Only the values you reviewed were kept, not the recording or what was said.")
        } else if d.source == .siri {
            detail.append("from Siri or Shortcuts")
            notes.append("Saved from the Add an Entry action. Only the values you reviewed were kept, not what was said.")
        } else if d.source == .watch {
            detail.append("from Apple Watch")
            notes.append("Noted on your Apple Watch. Check it and add anything missing before you finish it.")
        } else if d.source == .shortcutsPayment {
            // Phase 10: captured by the user's own automation and never confirmed. Its state follows from the source.
            detail.append("from Tally Tap")
            let state = TallyTapCaptureState.forDraft(amountMinorUnits: d.amountMinorUnits, hasPaymentMethod: d.hasPaymentMethod)
            status = state.inboxStatus
            if state != .missingInformation { notes.insert(state.explanation, at: 0) }
            notes.append("Captured by your Shortcuts payment automation. Nobody has confirmed it went through yet: you confirm the payment and its final amount before it's recorded.")
        }
        return FinancialInboxItem(
            id: "draft:\(d.id.uuidString)", source: .draft, status: status, title: d.title, detail: detail.joined(separator: " · "),
            captureDate: d.updatedAt, transactionDay: d.date.map { DayKey($0, calendar: calendar) }, amountMinorUnits: d.amountMinorUnits,
            currencyCode: d.currencyCode, reference: .draft(d.id), actions: [.finishDraft, .discardDraft], notes: notes,
            fromScreenshot: d.source == .screenshot)
    }

    // MARK: Screenshots (Phase 8)

    static func screenshotItem(_ s: InboxScreenshotInput, calendar: Calendar) -> FinancialInboxItem {
        let status: FinancialInboxStatus
        var detail: [String] = []
        var notes: [String] = []
        var actions: [FinancialInboxAction] = []
        switch s.state {
        case .waiting:
            status = .captured
            detail.append("Waiting to be read")
            actions = [.removeScreenshot]
        case .reading:
            status = .processing
            detail.append("Reading on this iPhone")
        case .failed(let reason):
            status = .processingFailed
            detail.append(reason)
            actions = (s.canRetry ? [.readScreenshotAgain] : []) + [.removeScreenshot]
        case .recorded:
            status = .recorded
            detail.append("Recorded")
        case .ready:
            if let amount = s.amountMinorUnits, let currency = s.currencyCode { detail.append(CurrencyMath.format(amount, currencyCode: currency)) }
            if let c = s.classification { detail.append(c.title) }
            if s.status?.neverRecorded == true {
                status = .needsConfirmation
                detail.append("nothing to record")
                notes.append(s.status?.explanation ?? "This payment didn't go through.")
            } else if s.status?.isWaiting == true {
                status = .paymentPending
                notes.append(s.status?.explanation ?? "This payment hasn't finished yet.")
            } else if s.possibleMatches > 0 {
                status = .possibleMatch
                detail.append(s.possibleMatches == 1 ? "1 possible match" : "\(s.possibleMatches) possible matches")
            } else if s.needsConfirmation {
                status = .needsConfirmation
            } else {
                status = .readyForReview
                detail.append("extraction completed")
            }
            actions = [.reviewScreenshot, .removeScreenshot]
        }
        notes.append("Picked this session and read on this iPhone. Nothing is saved until you review it; the list is gone when TallySeam closes.")
        notes.append("Values read from a screenshot can be wrong. Check them before recording.")
        return FinancialInboxItem(
            id: "screenshot:\(s.id.uuidString)", source: .screenshot, status: status,
            title: s.title ?? "Screenshot \(s.position)", detail: detail.joined(separator: " · "), captureDate: s.addedAt,
            transactionDay: s.reliableDate.map { DayKey($0, calendar: calendar) }, amountMinorUnits: s.amountMinorUnits,
            currencyCode: s.currencyCode, reference: .screenshot(s.id), actions: actions, notes: notes, isSessionOnly: true,
            searchText: "screenshot", fromScreenshot: true)
    }

    // MARK: Shared files

    static func sharedFileItem(_ f: InboxSharedFileInput, calendar: Calendar) -> FinancialInboxItem {
        let status: FinancialInboxStatus = f.problem != nil ? .processingFailed : (f.kind == .undecided ? .needsConfirmation : .readyForReview)
        let size = ByteCountFormatter.string(fromByteCount: Int64(f.byteCount), countStyle: .file)
        var notes = ["Shared with TallySeam and not opened yet. Nothing has been read from it and nothing is recorded until you review it."]
        if f.kind == .undecided { notes.insert("Choose whether it's a receipt or a screenshot, then review it.", at: 0) }
        notes.append("It waits protected on this iPhone until \(DayKey(f.expiresAt, calendar: calendar).string), then it's deleted.")
        return FinancialInboxItem(
            id: "shared:\(f.id.uuidString)", source: .sharedFile, status: status, title: f.name,
            detail: f.problem ?? [f.kind == .undecided ? "Shared, not sorted yet" : f.kind.title, f.format, size].joined(separator: " · "),
            captureDate: f.sharedAt, transactionDay: nil, reference: .sharedFile(f.id), actions: [.reviewSharedFile, .removeSharedFile], notes: notes,
            searchText: "shared share sheet", fromScreenshot: f.kind == .screenshot, sharedAs: f.kind)
    }

    // MARK: Duplicates

    static func duplicateItem(_ p: InboxDuplicatePair, calendar: Calendar) -> FinancialInboxItem {
        let name = nonEmpty(p.first.merchant) ?? nonEmpty(p.first.title) ?? "Expense"
        return FinancialInboxItem(
            id: p.key, source: .possibleDuplicate, status: .possibleMatch, title: name,
            detail: "\(CurrencyMath.format(p.first.amountMinorUnits, currencyCode: p.first.currencyCode)) · recorded twice?",
            captureDate: max(p.first.createdAt, p.second.createdAt), transactionDay: DayKey(p.first.transactionDate, calendar: calendar),
            amountMinorUnits: p.first.amountMinorUnits, currencyCode: p.first.currencyCode, reference: .duplicatePair(p.first.id, p.second.id),
            actions: [.compareDuplicates, .notADuplicate], notes: DuplicatePairFinder.reasons(p))
    }

    private static func nonEmpty(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    // MARK: Filtering and sorting

    enum Filter: String, CaseIterable, Identifiable, Sendable {
        case all, ready, possibleMatches, receipts, statements, drafts, screenshots, needsAttention
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "All"
            case .ready: "Ready"
            case .possibleMatches: "Possible matches"
            case .receipts: "Receipts"
            case .statements: "Statements"
            case .drafts: "Unfinished entries"
            case .screenshots: "Screenshots"
            case .needsAttention: "Needs attention"
            }
        }

        func includes(_ i: FinancialInboxItem) -> Bool {
            switch self {
            case .all: true
            case .ready: i.status == .readyForReview
            case .possibleMatches: i.status == .possibleMatch
            case .receipts: i.source == .receipt || (i.source == .importedFile && i.actions.contains(.readAsReceipt)) || i.sharedAs == .receipt
            case .statements: i.source == .statement || (i.source == .importedFile && !i.actions.contains(.readAsReceipt)) || i.sharedAs == .statement
            case .drafts: i.source == .draft
            case .screenshots: i.fromScreenshot
            case .needsAttention: i.status.needsAttention
            }
        }
    }

    enum Sort: String, CaseIterable, Identifiable, Sendable {
        case priority, newest
        var id: String { rawValue }
        var title: String { self == .priority ? "Review priority" : "Newest first" }
    }

    /// "All" plus every filter that would show something.
    static func applicableFilters(_ items: [FinancialInboxItem]) -> [Filter] {
        Filter.allCases.filter { $0 == .all || items.contains(where: $0.includes) }
    }

    static func sort(_ items: [FinancialInboxItem], by sort: Sort) -> [FinancialInboxItem] {
        items.sorted { a, b in
            switch sort {
            case .priority:
                if a.status.priority != b.status.priority { return a.status.priority < b.status.priority }
                return (a.captureDate ?? .distantPast, a.id) > (b.captureDate ?? .distantPast, b.id)
            case .newest:
                return (a.captureDate ?? .distantPast, a.id) > (b.captureDate ?? .distantPast, b.id)
            }
        }
    }

    static func filter(_ items: [FinancialInboxItem], filter: Filter, search: String) -> [FinancialInboxItem] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { i in
            filter.includes(i) && (q.isEmpty || [i.title, i.detail, i.searchText, i.source.title, i.status.title].contains { $0.lowercased().contains(q) })
        }
    }

    /// Splits into items from the last 7 days (or undated) and older ones.
    static func recentAndOlder(_ items: [FinancialInboxItem], now: Date, calendar: Calendar) -> (recent: [FinancialInboxItem], older: [FinancialInboxItem]) {
        let cutoff = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        return (items.filter { ($0.captureDate ?? now) >= cutoff }, items.filter { ($0.captureDate ?? now) < cutoff })
    }

    /// The next actionable item after `id` in the given order, for "Review Next".
    static func next(after id: String, in items: [FinancialInboxItem]) -> FinancialInboxItem? {
        let actionable = items.filter(\.isActionable)
        guard let i = actionable.firstIndex(where: { $0.id == id }) else { return actionable.first }
        return actionable.indices.contains(i + 1) ? actionable[i + 1] : nil
    }
}

// MARK: Batch operations

/// The outcome of one operation on several items. Each item is reported on its own: a failure never
/// marks the others as done, and a success is reported only after its save completed.
struct FinancialInboxBatchResult: Equatable, Sendable {
    var succeeded: [String] = []
    var failed: [String: String] = [:]

    var message: String {
        if failed.isEmpty { return succeeded.count == 1 ? "1 item done." : "\(succeeded.count) items done." }
        if succeeded.isEmpty { return failed.count == 1 ? "That couldn't be done." : "None of the \(failed.count) items could be done." }
        return "\(succeeded.count) done, \(failed.count) couldn't be done."
    }
}

enum FinancialInboxBatch {
    /// Operations allowed on several items at once. Each changes no financial record: creating or
    /// linking transactions always goes through the one-item review.
    enum Operation: Sendable { case discardReceipts, removeFiles, notDuplicates, discardDrafts, removeScreenshots, removeSharedFiles }

    static func isEligible(_ item: FinancialInboxItem, for operation: Operation) -> Bool {
        switch operation {
        case .discardReceipts: item.source == .receipt && item.actions.contains(.discardReceipt)
        case .removeFiles: item.source == .importedFile && item.actions.contains(.removeFromList)
        case .notDuplicates: item.source == .possibleDuplicate
        case .discardDrafts: item.source == .draft && item.actions.contains(.discardDraft)
        case .removeScreenshots: item.source == .screenshot && item.actions.contains(.removeScreenshot)
        case .removeSharedFiles: item.source == .sharedFile
        }
    }

    /// Runs `perform` for each eligible item and records each outcome separately.
    @MainActor
    static func run(_ items: [FinancialInboxItem], operation: Operation, perform: (FinancialInboxItem) throws -> Void) -> FinancialInboxBatchResult {
        var result = FinancialInboxBatchResult()
        for item in items {
            guard isEligible(item, for: operation) else {
                result.failed[item.id] = "Not available for this item."
                continue
            }
            do {
                try perform(item)
                result.succeeded.append(item.id)
            } catch {
                result.failed[item.id] = (error as? LocalizedError)?.errorDescription ?? "It couldn't be done."
            }
        }
        return result
    }
}

// MARK: Phase 6 hand-off

/// What a future Catch-Up Mode needs: inbox items grouped by the day the payment happened. Items
/// without a known date are listed apart and never assigned to a day.
struct FinancialInboxCatchUpIndex: Equatable, Sendable {
    var byDay: [DayKey: [String]]
    var undated: [String]

    init(_ snapshot: FinancialInboxSnapshot) {
        var byDay: [DayKey: [String]] = [:]
        var undated: [String] = []
        for i in snapshot.items where i.isActionable {
            if let d = i.transactionDay { byDay[d, default: []].append(i.id) } else { undated.append(i.id) }
        }
        self.byDay = byDay
        self.undated = undated
    }

    var days: [DayKey] { byDay.keys.sorted() }
}
