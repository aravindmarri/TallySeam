import Foundation
import SwiftData

enum StatementImportError: Error, Equatable, LocalizedError {
    case duplicateDocument(importedAt: Date)
    case paymentMethodNotFound
    case notAStatement
    case notFound
    case importHasConfirmedLines(Int)

    var errorDescription: String? {
        switch self {
        case .duplicateDocument(let d):
            "This exact file was already imported on \(d.formatted(date: .abbreviated, time: .shortened)). Open it from Saved Statements instead."
        case .paymentMethodNotFound: "Choose the account this statement belongs to."
        case .notAStatement: "Only bank and credit card statements can be saved for matching. Change the document type first."
        case .notFound: "The statement no longer exists."
        case .importHasConfirmedLines(let n):
            "\(n) line(s) from this statement are already confirmed or added as transactions. Undo those first."
        }
    }
}

/// A statement spelling and the merchant it means here, as the person sees it.
struct LearnedMerchantName: Identifiable, Equatable, Sendable {
    let id: UUID
    let statementName: String
    let merchant: String
    let confirmations: Int

    init(_ row: MerchantAlias) {
        id = row.id
        statementName = StatementRepository.displayName(forMerchantKey: row.aliasKey)
        merchant = StatementRepository.displayName(forMerchantKey: row.merchantKey)
        confirmations = max(1, row.confirmations)
    }

    var detail: String { confirmations == 1 ? "Confirmed once" : "Confirmed \(confirmations) times" }
}

/// Saves imported statements and their match suggestions. Never creates, edits or deletes a
/// MoneyTransaction: matching only proposes, and the user confirms in review (Phase C).
@MainActor
final class StatementRepository {
    let context: ModelContext

    init(context: ModelContext) { self.context = context }

    // MARK: Reads

    func fetchStatement(id: UUID) throws -> ImportedStatement? {
        try context.fetch(FetchDescriptor<ImportedStatement>(predicate: #Predicate { $0.id == id })).first
    }

    func duplicate(fingerprint: String) throws -> ImportedStatement? {
        try context.fetch(FetchDescriptor<ImportedStatement>(predicate: #Predicate { $0.fingerprint == fingerprint })).first
    }

    func fetchLines(statementId: UUID) throws -> [StatementTransaction] {
        try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate { $0.statementId == statementId }))
            .sorted { ($0.sourcePage, $0.sourceLine) < ($1.sourcePage, $1.sourceLine) }
    }

    /// Only the matches of these lines are read: the ones of every statement ever imported stay in the database.
    func fetchMatches(lineIds: Set<UUID>) throws -> [ReconciliationMatch] {
        try Self.inParts(lineIds) { ids in
            try context.fetch(FetchDescriptor<ReconciliationMatch>(predicate: #Predicate { ids.contains($0.statementTransactionId) }))
        }
    }

    /// The transactions with these ids, as values. An id that isn't there is left out.
    func transactions(ids: Set<UUID>) throws -> [UUID: TransactionRecord] {
        let rows = try Self.inParts(ids) { ids in
            try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { ids.contains($0.id) }))
        }
        return Dictionary(rows.map { ($0.id, $0.record) }, uniquingKeysWith: { a, _ in a })
    }

    /// Asks for at most 500 ids at a time, which every version of the database accepts.
    private static func inParts<T>(_ ids: Set<UUID>, _ fetch: ([UUID]) throws -> [T]) rethrows -> [T] {
        let all = Array(ids)
        var found: [T] = []
        for start in stride(from: 0, to: all.count, by: 500) { found += try fetch(Array(all[start..<min(start + 500, all.count)])) }
        return found
    }

    func financialAccount(id: UUID) throws -> FinancialAccount? {
        try context.fetch(FetchDescriptor<FinancialAccount>(predicate: #Predicate { $0.id == id })).first
    }

    /// Statement spellings the user confirmed, e.g. "wm supercenter" → "walmart".
    func learnedAliases() throws -> [String: String] {
        Dictionary(try context.fetch(FetchDescriptor<MerchantAlias>()).map { ($0.aliasKey, $0.merchantKey) }, uniquingKeysWith: { a, _ in a })
    }

    /// The learned spellings, for the person to see and remove. Alphabetical.
    func learnedNames() throws -> [LearnedMerchantName] {
        try context.fetch(FetchDescriptor<MerchantAlias>()).map(LearnedMerchantName.init)
            .sorted { ($0.statementName.lowercased(), $0.id.uuidString) < ($1.statementName.lowercased(), $1.id.uuidString) }
    }

    /// Forgets one learned spelling, or all of them. Later statements are matched without it. Matches already
    /// confirmed, statements and transactions stay as they are.
    func forgetLearnedNames(_ ids: Set<UUID>) throws {
        for row in try context.fetch(FetchDescriptor<MerchantAlias>()) where ids.contains(row.id) { context.delete(row) }
        try context.saveOrRollBack()
    }

    /// Remembers that a statement spelling means a merchant, in a save of its own.
    func learnAlias(statementDescription: String, merchant: String, now: Date = .now) throws {
        try recordAlias(statementDescription: statementDescription, merchant: merchant, now: now)
        try context.saveOrRollBack()
    }

    /// The one place a spelling is learned. One row per spelling: a repeat confirmation updates the existing row
    /// instead of adding another. Joins the caller's save.
    func recordAlias(statementDescription: String, merchant: String, now: Date) throws {
        let key = StatementMerchantNormalizer.normalize(statementDescription)
        let target = StatementMerchantNormalizer.normalize(merchant)
        guard !key.isEmpty, !target.isEmpty, key != target else { return }
        if let existing = try context.fetch(FetchDescriptor<MerchantAlias>(predicate: #Predicate { $0.aliasKey == key })).first {
            existing.merchantKey = target
            existing.confirmations += 1
        } else {
            context.insert(MerchantAlias(aliasKey: key, merchantKey: target, createdAt: now))
        }
    }

    // MARK: Accounts

    /// The financial account linked to a payment method, created on first use.
    func financialAccount(forPaymentMethod paymentMethodId: UUID, header: StatementHeader, kind: FinancialDocumentKind) throws -> FinancialAccount {
        if let existing = try linkedAccount(paymentMethodId) { return existing }
        let pm = try paymentMethod(paymentMethodId)
        let account = FinancialAccount(institutionName: header.institution ?? pm.name, nickname: pm.name, accountType: Self.accountType(of: pm, header: header, kind: kind),
                                       lastFourDigits: pm.lastFourDigits ?? header.lastFour, currencyCode: header.currencyCode,
                                       linkedPaymentMethodId: pm.id)
        context.insert(account)
        return account
    }

    /// What matching needs to know about that account, without creating it: a statement that is cancelled leaves nothing.
    private func accountDetails(forPaymentMethod id: UUID, header: StatementHeader, kind: FinancialDocumentKind) throws -> (id: UUID?, match: ReconciliationAccount) {
        if let a = try linkedAccount(id) {
            return (a.id, ReconciliationAccount(paymentMethodId: a.linkedPaymentMethodId, isCreditCard: a.accountType == .creditCard, displayName: a.nickname))
        }
        let pm = try paymentMethod(id)
        return (nil, ReconciliationAccount(paymentMethodId: pm.id, isCreditCard: Self.accountType(of: pm, header: header, kind: kind) == .creditCard, displayName: pm.name))
    }

    private func linkedAccount(_ paymentMethodId: UUID) throws -> FinancialAccount? {
        try context.fetch(FetchDescriptor<FinancialAccount>()).first { $0.linkedPaymentMethodId == paymentMethodId }
    }

    private func paymentMethod(_ id: UUID) throws -> PaymentMethod {
        guard let pm = try context.fetch(FetchDescriptor<PaymentMethod>(predicate: #Predicate { $0.id == id })).first else { throw StatementImportError.paymentMethodNotFound }
        return pm
    }

    private static func accountType(of pm: PaymentMethod, header: StatementHeader, kind: FinancialDocumentKind) -> FinancialAccountType {
        kind == .creditCardStatement ? .creditCard : (header.accountType == .other ? FinancialAccountType(pm.type) : FinancialAccountType(header.accountType))
    }

    // MARK: Saving

    /// A statement that is ready to be saved: its rows, not in the database yet, and what matching them needs.
    private struct Prepared {
        let statementId: UUID
        let lines: [StatementTransaction]
        let request: StatementMatchRequest
    }

    /// Saves the statement, its lines and match suggestions in one save. Nothing is kept if any
    /// step fails. Refuses a file that was already imported (same SHA-256).
    @discardableResult
    func saveStatement(_ preview: StatementPreview, filename: String, fingerprint: String, paymentMethodId: UUID?,
                       config: ReconciliationConfig, calendar: Calendar = .current, now: Date = .now) throws -> ImportedStatement {
        let p = try prepare(preview, fingerprint: fingerprint, paymentMethodId: paymentMethodId, config: config, calendar: calendar)
        return try store(p, results: try p.request.results(in: context), preview: preview, filename: filename, fingerprint: fingerprint, now: now)
    }

    /// The same, with the matching away from the main actor: a long history is read and compared in a context of its own while
    /// the screen shows `progress` (0 to 1) and stays usable. Cancelling the task before the save keeps nothing.
    @discardableResult
    func importStatement(_ preview: StatementPreview, filename: String, fingerprint: String, paymentMethodId: UUID?, config: ReconciliationConfig,
                         calendar: Calendar = .current, now: Date = .now, progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> ImportedStatement {
        let p = try prepare(preview, fingerprint: fingerprint, paymentMethodId: paymentMethodId, config: config, calendar: calendar)
        let results = try await p.request.resultsInBackground(context.container, progress: progress)
        // The same file may have been saved while this one was compared.
        if let dup = try duplicate(fingerprint: fingerprint) { throw StatementImportError.duplicateDocument(importedAt: dup.importedAt) }
        return try store(p, results: results, preview: preview, filename: filename, fingerprint: fingerprint, now: now)
    }

    private func prepare(_ preview: StatementPreview, fingerprint: String, paymentMethodId: UUID?, config: ReconciliationConfig, calendar: Calendar) throws -> Prepared {
        guard preview.kind.isStatement else { throw StatementImportError.notAStatement }
        if let dup = try duplicate(fingerprint: fingerprint) { throw StatementImportError.duplicateDocument(importedAt: dup.importedAt) }
        guard let paymentMethodId else { throw StatementImportError.paymentMethodNotFound }
        let account = try accountDetails(forPaymentMethod: paymentMethodId, header: preview.header, kind: preview.kind)
        let statementId = UUID()
        let lines = preview.parse.lines.map { (parsed: ParsedStatementLine) -> StatementTransaction in
            var line = parsed
            line.description = String(parsed.description.prefix(StatementLineParser.maximumSavedTextLength))
            return StatementTransaction(statementId: statementId, line: line, currencyCode: preview.header.currencyCode)
        }
        return Prepared(statementId: statementId, lines: lines,
                        request: StatementMatchRequest(lines: lines.map(\.input), accountId: account.id, account: account.match, statementId: statementId,
                                                       config: config, calendar: calendar))
    }

    private func store(_ p: Prepared, results: [LineReconciliation], preview: StatementPreview, filename: String, fingerprint: String, now: Date) throws -> ImportedStatement {
        do {
            guard let paymentMethodId = p.request.account.paymentMethodId else { throw StatementImportError.paymentMethodNotFound }
            let account = try financialAccount(forPaymentMethod: paymentMethodId, header: preview.header, kind: preview.kind)
            let session = ImportSession(startedAt: now)
            session.documentCount = 1
            session.parseIssueCount = preview.parse.issues.count
            session.status = .reviewing
            context.insert(session)

            let h = preview.header
            // Text is kept within the limits a backup restore accepts (1,000 for the file name).
            let statement = ImportedStatement(id: p.statementId, sessionId: session.id, accountId: account.id, originalFilename: String(filename.prefix(1_000)),
                                              fingerprint: fingerprint, documentKind: preview.kind, currencyCode: h.currencyCode, importedAt: now)
            statement.institutionName = h.institution; statement.lastFourDigits = h.lastFour
            statement.periodStart = h.periodStart; statement.periodEnd = h.periodEnd
            statement.openingBalance = h.openingBalance; statement.closingBalance = h.closingBalance
            statement.totalDeposits = h.totalDeposits; statement.totalWithdrawals = h.totalWithdrawals
            statement.totalPaymentsAndCredits = h.totalPaymentsAndCredits; statement.totalPurchases = h.totalPurchases
            statement.totalFees = h.totalFees; statement.totalInterest = h.totalInterest
            statement.paymentDueDate = h.paymentDueDate; statement.minimumPayment = h.minimumPayment
            statement.pageCount = preview.pageCount; statement.unreadLineCount = preview.parse.issues.count
            statement.reconciliationStatus = .inProgress
            context.insert(statement)
            p.lines.forEach { context.insert($0) }
            addSuggestions(results, to: p.lines, rejected: [:])
            try context.save()
            return statement
        } catch {
            context.rollback()
            throw error
        }
    }

    /// Recomputes suggestions for lines still waiting for review, e.g. after changing the date
    /// window. Confirmed, created and skipped lines, and rejected suggestions, are left alone.
    func refreshSuggestions(statementId: UUID, config: ReconciliationConfig, calendar: Calendar = .current) throws {
        let request = try openLinesRequest(statementId: statementId, config: config, calendar: calendar)
        try replaceSuggestions(statementId: statementId, results: try request.results(in: context))
    }

    /// The same, with the matching away from the main actor. A line that was settled in the meantime stays as it is.
    func findMatchesAgain(statementId: UUID, config: ReconciliationConfig, calendar: Calendar = .current,
                          progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        let request = try openLinesRequest(statementId: statementId, config: config, calendar: calendar)
        try replaceSuggestions(statementId: statementId, results: try await request.resultsInBackground(context.container, progress: progress))
    }

    private func openLines(statementId: UUID) throws -> [StatementTransaction] {
        try fetchLines(statementId: statementId).filter { $0.status == .unmatched || $0.status == .suggested }
    }

    private func openLinesRequest(statementId: UUID, config: ReconciliationConfig, calendar: Calendar) throws -> StatementMatchRequest {
        guard let statement = try fetchStatement(id: statementId), let account = try financialAccount(id: statement.accountId) else {
            throw StatementImportError.notFound
        }
        let open = try openLines(statementId: statementId)
        return StatementMatchRequest(lines: open.map(\.input), accountId: account.id,
                                     account: ReconciliationAccount(paymentMethodId: account.linkedPaymentMethodId, isCreditCard: account.accountType == .creditCard,
                                                                    displayName: account.nickname),
                                     statementId: statementId, config: config, calendar: calendar,
                                     mostRejected: try rejectedTransactions(of: open).values.map(\.count).max() ?? 0)
    }

    private func rejectedTransactions(of lines: [StatementTransaction]) throws -> [UUID: Set<UUID>] {
        try fetchMatches(lineIds: Set(lines.map(\.id))).filter { $0.status == .rejected }
            .reduce(into: [:]) { $0[$1.statementTransactionId, default: []].insert($1.transactionId) }
    }

    private func replaceSuggestions(statementId: UUID, results: [LineReconciliation]) throws {
        do {
            guard try fetchStatement(id: statementId) != nil else { throw StatementImportError.notFound }
            let open = try openLines(statementId: statementId)
            let matches = try fetchMatches(lineIds: Set(open.map(\.id)))
            for m in matches where m.status == .suggested { context.delete(m) }
            addSuggestions(results, to: open, rejected: try rejectedTransactions(of: open))
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    private func addSuggestions(_ results: [LineReconciliation], to lines: [StatementTransaction], rejected: [UUID: Set<UUID>]) {
        let byId = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for r in results {
            guard let line = byId[r.lineId] else { continue }
            let refused = rejected[r.lineId] ?? []
            let usable = r.candidates.filter { !refused.contains($0.transactionId) }
            let primary = r.suggestion.flatMap { s in usable.contains(s) ? s : nil }
            if let primary {
                context.insert(ReconciliationMatch(statementTransactionId: line.id, candidate: primary, isAmbiguous: r.isAmbiguous, isPrimary: true))
            }
            for alt in usable.filter({ $0 != primary }).prefix(StatementMatchRequest.alternatives) {
                context.insert(ReconciliationMatch(statementTransactionId: line.id, candidate: alt, isAmbiguous: r.isAmbiguous, isPrimary: false))
            }
            line.status = primary == nil ? .unmatched : .suggested
        }
    }

    // MARK: Privacy

    /// Deletes every imported statement with its lines, suggestions and sessions. Transactions are
    /// kept (including ones added from statements); they simply become unverified. Learned merchant
    /// spellings and accounts are kept too.
    @discardableResult
    func deleteAllStatementData() throws -> Int {
        let count = try context.fetchCount(FetchDescriptor<ImportedStatement>())
        do {
            try context.fetch(FetchDescriptor<ReconciliationMatch>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<StatementTransaction>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<ImportedStatement>()).forEach { context.delete($0) }
            try context.fetch(FetchDescriptor<ImportSession>()).forEach { context.delete($0) }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
        return count
    }

    // MARK: Undo

    /// Removes an imported statement with its lines, suggestions and session. Transactions in the
    /// app are never touched. Refused once any line has been confirmed or added (undo those first).
    func deleteImport(statementId: UUID) throws {
        guard let statement = try fetchStatement(id: statementId) else { throw StatementImportError.notFound }
        let lines = try fetchLines(statementId: statementId)
        let committed = lines.filter { $0.status == .matched || $0.status == .created }.count
        guard committed == 0 else { throw StatementImportError.importHasConfirmedLines(committed) }
        do {
            for m in try fetchMatches(lineIds: Set(lines.map(\.id))) { context.delete(m) }
            lines.forEach { context.delete($0) }
            let sessionId = statement.sessionId
            context.delete(statement)
            let others = try context.fetch(FetchDescriptor<ImportedStatement>()).filter { $0.sessionId == sessionId && $0.id != statementId }
            if others.isEmpty, let session = try context.fetch(FetchDescriptor<ImportSession>(predicate: #Predicate { $0.id == sessionId })).first {
                context.delete(session)
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}

/// The matching window chosen by the user, kept on this device.
enum ReconciliationPreferences {
    static let windowKey = "reconciliation.windowDays"

    static func window(_ defaults: UserDefaults = .standard) -> MatchDateWindow {
        guard defaults.object(forKey: windowKey) != nil else { return .twoDays }
        return MatchDateWindow(rawValue: defaults.integer(forKey: windowKey)) ?? .twoDays
    }

    static func config(_ defaults: UserDefaults = .standard) -> ReconciliationConfig {
        var c = ReconciliationConfig()
        c.window = window(defaults)
        return c
    }
}
