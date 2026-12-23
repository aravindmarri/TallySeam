import Foundation
import Observation
import SwiftData

// Momentum Phase 5: reading the Financial Inbox from the store and the session's files. Reads only:
// opening the inbox never creates, changes or deletes anything.

/// "Not a duplicate" decisions, kept in UserDefaults like other device preferences. Only pair keys
/// made of two transaction ids are stored: no amounts, names or dates. A decision only hides a
/// suggestion; it never changes, merges or deletes a transaction, and it isn't part of a backup.
struct FinancialInboxDismissals: @unchecked Sendable {
    static let key = "financialInbox.notDuplicatePairs"
    /// Oldest decisions are forgotten past this many (the pair may then be suggested again).
    static let maximumStored = 500
    static let didChange = Notification.Name("FinancialInboxDismissalsDidChange")

    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Stored keys that are well formed; anything else (a damaged or hand-edited value) is ignored.
    var all: Set<String> { Set(ordered) }

    private var ordered: [String] {
        (defaults.stringArray(forKey: Self.key) ?? []).filter(Self.isWellFormed)
    }

    /// "duplicate:<uuid>:<uuid>", the ids in sorted order, as `InboxDuplicatePair.key` builds it.
    static func isWellFormed(_ key: String) -> Bool {
        let parts = key.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "duplicate", let a = UUID(uuidString: String(parts[1])), let b = UUID(uuidString: String(parts[2])) else {
            return false
        }
        return a != b && a.uuidString == String(parts[1]) && b.uuidString == String(parts[2]) && parts[1] < parts[2]
    }

    func dismiss(_ key: String) {
        guard Self.isWellFormed(key) else { return }
        var list = ordered.filter { $0 != key }
        list.append(key)
        defaults.set(Array(list.suffix(Self.maximumStored)), forKey: Self.key)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func restore(_ key: String) {
        defaults.set(ordered.filter { $0 != key }, forKey: Self.key)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    func removeAll() {
        defaults.removeObject(forKey: Self.key)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}

/// How the inbox is opened.
struct FinancialInboxRoute: Identifiable, Equatable {
    var id = UUID()
    var filter: FinancialInboxService.Filter = .all
}

@MainActor
enum FinancialInboxLoader {
    /// Possible duplicates are looked for among transactions from this many days back.
    static let duplicateWindowDays = 60

    /// Everything the inbox needs. Reads: receipts no transaction carries; expenses without a receipt
    /// near those receipts' dates (one range fetch); statements and their lines; drafts; recent
    /// transactions for duplicates; and the session's files. Never the whole history at once.
    static func input(context: ModelContext, documents: [ImportedDocument], readingMessage: String?, dismissed: Set<String>,
                      statementRepository: StatementRepository, now: Date, calendar: Calendar,
                      screenshots: [ScreenshotImportItem] = [], shared: [SharedItemsCenter.Item] = [],
                      config: ReconciliationConfig = ReconciliationConfig()) throws -> FinancialInboxInput {
        var input = FinancialInboxInput(now: now, calendar: calendar)
        input.receipts = try receipts(context: context, calendar: calendar, config: config)
        let statements = try context.fetch(FetchDescriptor<ImportedStatement>())
        input.statements = try statementInputs(statements, context: context, statementRepository: statementRepository, calendar: calendar)
        let savedFingerprints = Set(statements.map(\.fingerprint))
        input.files = documents.compactMap { fileInput($0, savedFingerprints: savedFingerprints) }
        input.processingMessage = readingMessage
        input.drafts = try InboxDraftRepository(context: context).drafts().map(InboxDraftInput.init)
        input.duplicates = try duplicatePairs(context: context, now: now, calendar: calendar)
        input.dismissed = dismissed
        input.screenshots = screenshots.map(screenshotInput)
        input.sharedFiles = shared.map(sharedFileInput)
        return input
    }

    /// A shared file that waits. One that is open already is in the session's files or screenshots, so it isn't passed in.
    static func sharedFileInput(_ item: SharedItemsCenter.Item) -> InboxSharedFileInput {
        InboxSharedFileInput(id: item.id, name: item.file.name, format: item.file.format.title, byteCount: item.file.byteCount, kind: item.file.kind,
                             sharedAt: item.file.sharedAt, expiresAt: item.file.expiresAt, problem: item.problem)
    }

    // MARK: Screenshots (Phase 8)

    /// A session screenshot as the inbox shows it. The date is passed on only when it is reliable.
    static func screenshotInput(_ item: ScreenshotImportItem) -> InboxScreenshotInput {
        let state: InboxScreenshotInput.State
        var canRetry = false
        switch item.phase {
        case .waiting: state = .waiting
        case .reading: state = .reading
        case .failed(let failure):
            state = .failed(failure.message)
            canRetry = failure.canRetry
        case .ready: state = .ready
        case .recorded, .alreadyRecorded: state = .recorded
        }
        var input = InboxScreenshotInput(id: item.id, addedAt: item.addedAt, position: item.position, state: state)
        input.canRetry = canRetry
        if let review = item.review {
            let name = review.draft.resolvedTitle
            input.title = name.isEmpty ? nil : name
            input.amountMinorUnits = review.draft.amountMinorUnits
            input.currencyCode = review.draft.amountMinorUnits == nil ? nil : review.draft.currencyCode
            input.reliableDate = review.isSettled(.date) ? review.draft.date : nil
            input.classification = review.classification
            input.status = review.status
            input.needsConfirmation = !review.fieldsNeedingAttention.isEmpty || review.extraction.isMultiTransaction
            input.possibleMatches = review.duplicatesReviewed ? 0 : review.duplicates.transactionMatches.count + review.duplicates.draftMatches.count
                + (review.duplicates.sameFileAs == nil ? 0 : 1)
        }
        return input
    }

    // MARK: Receipts

    static func receipts(context: ModelContext, calendar: Calendar, config: ReconciliationConfig) throws -> [InboxReceiptInput] {
        let carried = Set(try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.receiptId != nil })).compactMap(\.receiptId))
        let all = try context.fetch(FetchDescriptor<Receipt>())
        let waiting = all.filter { !carried.contains($0.id) }
        guard !waiting.isEmpty else { return [] }

        // One range fetch of expenses without a receipt around every waiting receipt's date.
        let radius = config.window.rawValue + config.extendedSearchDays + 1
        let dated = waiting.compactMap(\.extractedDate)
        var candidatesByDay: [Date: [TransactionRecord]] = [:]
        if let first = dated.min(), let last = dated.max(),
           let start = calendar.date(byAdding: .day, value: -radius, to: calendar.startOfDay(for: first)),
           let end = calendar.date(byAdding: .day, value: radius + 1, to: calendar.startOfDay(for: last)) {
            let expense = TransactionType.expense.rawValue
            let fetched = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
                $0.receiptId == nil && $0.transactionTypeRaw == expense && $0.transactionDate >= start && $0.transactionDate < end
            }))
            for t in fetched { candidatesByDay[calendar.startOfDay(for: t.transactionDate), default: []].append(t.record) }
        }

        // Parsed once; the same rule as `DuplicateDetectionService` (same or very similar image).
        let hashes: [(id: UUID, hash: UInt64)] = all.compactMap { r in r.imageFingerprint.flatMap(ImageFingerprint.parse).map { (r.id, $0) } }
        return waiting.map { r in
            var input = InboxReceiptInput(id: r.id, importedAt: r.importedAt, merchant: r.extractedMerchant, date: r.extractedDate,
                                          totalMinorUnits: r.extractedTotalMinorUnits, currencyCode: r.currencyCode,
                                          hasText: !(r.extractedText ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            input.transactionWasDeleted = r.reviewStatus == .reviewed
            if let own = r.imageFingerprint.flatMap(ImageFingerprint.parse) {
                input.looksLikeImageAlreadyImported = hashes.contains {
                    $0.id != r.id && ImageFingerprint.distance(own, $0.hash) <= DuplicateDetectionService.similarImageThreshold
                }
            }
            if let date = r.extractedDate {
                let day = calendar.startOfDay(for: date)
                let nearby = (-radius...radius).flatMap { offset in
                    calendar.date(byAdding: .day, value: offset, to: day).flatMap { candidatesByDay[$0] } ?? []
                }
                input.matches = FinancialInboxMatcher.matches(for: input.evidence, candidates: nearby, calendar: calendar, config: config)
            }
            return input
        }
    }

    // MARK: Statements

    /// Statements with the same counts Tally Rings uses. Every statement is read, because an old
    /// statement with open lines is still a task.
    static func statementInputs(_ statements: [ImportedStatement], context: ModelContext,
                                statementRepository: StatementRepository, calendar: Calendar) throws -> [InboxStatementInput] {
        guard !statements.isEmpty else { return [] }
        let lines = try context.fetch(FetchDescriptor<StatementTransaction>())
        let linkedIds = Array(Set(lines.filter { $0.status == .matched || $0.status == .created }.compactMap(\.matchedTransactionId)))
        let existing = linkedIds.isEmpty ? Set<UUID>()
            : Set(try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { linkedIds.contains($0.id) })).map(\.id))
        let byStatement = Dictionary(grouping: lines, by: \.statementId)
        let accounts = Dictionary(try context.fetch(FetchDescriptor<FinancialAccount>()).map { ($0.id, $0.nickname) }, uniquingKeysWith: { a, _ in a })
        return statements.map { s in
            let own = byStatement[s.id] ?? []
            let confirmed = own.filter { $0.status == .matched || $0.status == .created }
            let verdict = StatementBalanceValidator.validate(statementRepository.balanceInput(s, lines: own)).verdict
            let counts = RingStatementInput(
                id: s.id, displayName: accounts[s.accountId] ?? s.institutionName ?? "Statement",
                balanceDay: DayKey(s.periodEnd ?? s.importedAt, calendar: calendar),
                lineCount: own.count, openLineCount: own.filter { $0.status == .unmatched || $0.status == .suggested }.count,
                confirmedLineCount: confirmed.count, skippedLineCount: own.filter { $0.status == .skipped }.count,
                missingTransactionCount: confirmed.filter { $0.matchedTransactionId.map { !existing.contains($0) } ?? true }.count,
                balanceVerdict: verdict, hasOpeningAndClosingBalance: s.openingBalance != nil && s.closingBalance != nil,
                unreadLineCount: s.unreadLineCount)
            return InboxStatementInput(counts: counts, filename: s.originalFilename, periodStart: s.periodStart, periodEnd: s.periodEnd,
                                       importedAt: s.importedAt, suggestedLineCount: own.filter { $0.status == .suggested }.count,
                                       pageCount: s.pageCount)
        }
    }

    // MARK: Session files

    /// nil once a statement from the same file has been saved: it is then a statement item, never both.
    static func fileInput(_ d: ImportedDocument, savedFingerprints: Set<String>) -> InboxFileInput? {
        if !d.fingerprint.isEmpty, savedFingerprints.contains(d.fingerprint) { return nil }
        let state: InboxFileInput.State
        switch d.content {
        case .statement(let p): state = .statementRead(transactions: p.parse.lines.count, toCheck: p.parse.issues.count, kind: p.kind.displayName)
        case .csv(let table): state = .csvRead(rows: max(0, table.rows.count - 1))
        case .image: state = .imageRead
        case .needsPassword: state = .passwordRequired
        case .failed(let reason): state = .failed(reason)
        }
        return InboxFileInput(id: d.id, filename: d.filename, format: d.format, addedAt: d.addedAt, state: state)
    }

    // MARK: Duplicates

    static func duplicatePairs(context: ModelContext, now: Date, calendar: Calendar) throws -> [InboxDuplicatePair] {
        guard let start = calendar.date(byAdding: .day, value: -duplicateWindowDays, to: calendar.startOfDay(for: now)) else { return [] }
        let expense = TransactionType.expense.rawValue
        let records = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.transactionTypeRaw == expense && $0.transactionDate >= start
        })).map(\.record)
        guard records.count > 1 else { return [] }
        let ids = records.map(\.id)
        let matched = StatementLineStatus.matched.rawValue, created = StatementLineStatus.created.rawValue
        let supported = Set(try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate {
            $0.statusRaw == matched || $0.statusRaw == created
        })).compactMap(\.matchedTransactionId)).intersection(ids)
        return DuplicatePairFinder.pairs(records, supportedIds: supported, calendar: calendar)
    }
}

/// Holds the latest inbox for Home and the inbox screen. It is rebuilt only when its key changes: a
/// database save, a change to the session's files, a "Not a duplicate" decision, or a new day.
@MainActor
@Observable
final class FinancialInboxModel {
    struct Key: Hashable {
        var generation: Int
        var day: Date
        var documentsVersion: Int
        var isReading: Bool
        /// The session's screenshot list (Phase 8).
        var screenshotsVersion = 0
        /// Files shared from another app.
        var sharedVersion = 0
    }

    private(set) var snapshot: FinancialInboxSnapshot?
    private(set) var lastKey: Key?
    private(set) var loadFailed = false
    /// Bumped on every database save and every dismissal change.
    var generation = 0

    /// `makeInput` returns nil when the data couldn't be read; the previous inbox is kept and the
    /// failure is shown, and the next change tries again.
    func refresh(key: Key, makeInput: () -> FinancialInboxInput?) {
        guard key != lastKey else { return }
        guard let input = makeInput() else {
            loadFailed = true
            return
        }
        snapshot = DiagnosticsService.shared.measure(.calculation) { FinancialInboxService.snapshot(input) }
        loadFailed = false
        lastKey = key
    }

    /// Forces the next refresh to read again (Retry).
    func invalidate() { lastKey = nil }
}

extension ImportCenterModel {
    /// Changes whenever a file is added, removed, unlocked or read differently, so the inbox key follows it.
    var inboxVersion: Int {
        var h = Hasher()
        for d in documents {
            h.combine(d.id)
            switch d.content {
            case .statement(let p): h.combine(1); h.combine(p.parse.lines.count); h.combine(p.parse.issues.count); h.combine(p.kind.rawValue)
            case .csv(let t): h.combine(2); h.combine(t.rows.count)
            case .image: h.combine(3)
            case .needsPassword: h.combine(4)
            case .failed(let r): h.combine(5); h.combine(r)
            }
        }
        return h.finalize()
    }
}
