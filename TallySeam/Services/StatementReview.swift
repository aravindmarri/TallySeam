import Foundation
import SwiftData

enum StatementReviewError: Error, Equatable, LocalizedError {
    case lineNotFound
    case transactionNotFound
    case lineAlreadyResolved
    case transactionAlreadyMatched
    case currencyMismatch
    case directionMismatch
    case notCreatedByImport
    case invalidAmount
    case categoryKindMismatch
    case notATransfer

    var errorDescription: String? {
        switch self {
        case .lineNotFound: "The statement line no longer exists."
        case .transactionNotFound: "The transaction no longer exists."
        case .lineAlreadyResolved: "This line is already confirmed, added or skipped. Undo it first."
        case .transactionAlreadyMatched: "That transaction is already confirmed against another statement line."
        case .currencyMismatch: "The transaction is in a different currency from the statement."
        case .directionMismatch: "Money in can't be matched to money out (or a card payment to a purchase). Choose another transaction."
        case .notCreatedByImport: "Only transactions added from a statement can be removed by undo."
        case .invalidAmount: "The amount must be greater than zero."
        case .categoryKindMismatch: "The category doesn't match the transaction type."
        case .notATransfer: "Only a transfer can be linked to the matching line on the other account's statement."
        }
    }
}

/// What to create for a statement line that isn't in the app yet. Starts as a suggestion the user edits.
struct NewTransactionDecision: Equatable, Sendable {
    var type: TransactionType
    var title: String
    var merchant: String?
    var categoryId: UUID?
    var categorySuggested = false
    var paymentMethodId: UUID?
    var transferDestinationPaymentMethodId: UUID?
    var isRefund = false
    var notes: String?
}

/// A strong, unambiguous, exact-amount suggestion that bulk confirmation would apply.
struct BulkConfirmItem: Identifiable, Equatable {
    var lineId: UUID
    var transactionId: UUID
    var id: UUID { lineId }
}

/// User review of a saved statement (Phase C). Every action is one all-or-nothing save, and every
/// action can be undone. MoneyTransactions are created only from explicit user decisions, an
/// existing transaction's amount changes only when the user asks for it, and dates never change.
extension StatementRepository {

    // MARK: Lookups

    func fetchLine(id: UUID) throws -> StatementTransaction {
        guard let l = try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate { $0.id == id })).first else {
            throw StatementReviewError.lineNotFound
        }
        return l
    }

    func moneyTransaction(id: UUID) throws -> MoneyTransaction {
        guard let t = try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.id == id })).first else {
            throw StatementReviewError.transactionNotFound
        }
        return t
    }

    private func moneyTransactions(ids: Set<UUID>) throws -> [UUID: MoneyTransaction] {
        let all = Array(ids)
        var found: [UUID: MoneyTransaction] = [:]
        for start in stride(from: 0, to: all.count, by: 500) {
            let part = Array(all[start..<min(start + 500, all.count)])
            for t in try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { part.contains($0.id) })) { found[t.id] = t }
        }
        return found
    }

    private func accountFor(_ line: StatementTransaction) throws -> FinancialAccount {
        guard let s = try fetchStatement(id: line.statementId), let a = try financialAccount(id: s.accountId) else {
            throw StatementImportError.notFound
        }
        return a
    }

    private func reconciliationAccount(_ a: FinancialAccount) -> ReconciliationAccount {
        ReconciliationAccount(paymentMethodId: a.linkedPaymentMethodId, isCreditCard: a.accountType == .creditCard, displayName: a.nickname)
    }

    /// Transactions a line in `accountId` may not use: anything already confirmed against a line in
    /// the same account, and non-transfers confirmed anywhere. A transfer may back one line on each
    /// side (the bank's payment out and the card's payment in) because it is one financial event.
    func blockedTransactionIds(forAccount accountId: UUID, excludingLine: UUID? = nil) throws -> Set<UUID> {
        try Self.blockedTransactionIds(forAccount: accountId, excludingLine: excludingLine, in: context)
    }

    /// The same for any context. `accountId` is nil for an account that isn't saved yet.
    nonisolated static func blockedTransactionIds(forAccount accountId: UUID?, excludingStatement: UUID? = nil, excludingLine: UUID? = nil,
                                                  in context: ModelContext) throws -> Set<UUID> {
        // Only settled lines are read: most lines ever imported may be, but none of the others are.
        let matched = StatementLineStatus.matched.rawValue, created = StatementLineStatus.created.rawValue
        let used = try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate { $0.statusRaw == matched || $0.statusRaw == created }))
            .filter { $0.statementId != excludingStatement && $0.id != excludingLine }
        let ids = Set(used.compactMap(\.matchedTransactionId))
        // Only transfers are read, and only when a line is confirmed: reading every transaction took seconds in a long history.
        guard !ids.isEmpty else { return [] }
        let statements = Dictionary(try context.fetch(FetchDescriptor<ImportedStatement>()).map { ($0.id, $0.accountId) }, uniquingKeysWith: { a, _ in a })
        let transfer = TransactionType.transfer.rawValue
        let transfers = Set(try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.transactionTypeRaw == transfer }))
            .map(\.id).filter { ids.contains($0) })
        var blocked = Set<UUID>()
        var transferUses: [UUID: Int] = [:]
        for l in used {
            guard let t = l.matchedTransactionId else { continue }
            if !transfers.contains(t) || (accountId != nil && statements[l.statementId] == accountId) { blocked.insert(t) }
            else { transferUses[t, default: 0] += 1 }
        }
        for (t, n) in transferUses where n >= 2 { blocked.insert(t) }
        return blocked
    }

    /// The lines of one statement and what goes with them, read once for a review step that settles one line or hundreds.
    /// Looking all of it up again for every line made confirming a long statement take minutes.
    private final class ReviewWork {
        let statement: ImportedStatement
        let account: FinancialAccount
        let session: ImportSession?
        let lines: [UUID: StatementTransaction]
        /// By line, and the lines each transaction is suggested for or confirmed with.
        var matches: [UUID: [ReconciliationMatch]]
        let linesByTransaction: [UUID: [UUID]]
        /// Transactions other lines use. Every line that is confirmed adds its own.
        var blocked: Set<UUID>
        /// The transactions about to be confirmed, when there are many.
        var transactions: [UUID: MoneyTransaction] = [:]

        init(statement: ImportedStatement, account: FinancialAccount, session: ImportSession?, lines: [StatementTransaction], matches: [ReconciliationMatch],
             blocked: Set<UUID>) {
            self.statement = statement; self.account = account; self.session = session; self.blocked = blocked
            self.lines = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            self.matches = Dictionary(grouping: matches, by: \.statementTransactionId)
            linesByTransaction = Dictionary(grouping: matches, by: \.transactionId).mapValues { $0.map(\.statementTransactionId) }
        }
    }

    private func reviewWork(statementId: UUID) throws -> ReviewWork {
        guard let s = try fetchStatement(id: statementId), let a = try financialAccount(id: s.accountId) else { throw StatementImportError.notFound }
        let lines = try fetchLines(statementId: statementId), sid = s.sessionId
        return ReviewWork(statement: s, account: a, session: try context.fetch(FetchDescriptor<ImportSession>(predicate: #Predicate { $0.id == sid })).first,
                          lines: lines, matches: try fetchMatches(lineIds: Set(lines.map(\.id))), blocked: try blockedTransactionIds(forAccount: a.id))
    }

    // MARK: Confirm

    /// Confirms that a statement line is an existing transaction. With `useStatementAmount`, the
    /// transaction's amount is changed to the statement's (the old amount is kept for undo).
    func confirm(lineId: UUID, transactionId: UUID, useStatementAmount: Bool = false, now: Date = .now) throws {
        try transactional {
            let work = try reviewWork(statementId: try fetchLine(id: lineId).statementId)
            try applyConfirm(lineId: lineId, transactionId: transactionId, useStatementAmount: useStatementAmount, in: work, now: now)
            try updateStatus(statementId: work.statement.id)
        }
    }

    /// One line, without the statement's own status: the caller updates that once, at the end.
    private func applyConfirm(lineId: UUID, transactionId: UUID, useStatementAmount: Bool, in work: ReviewWork, now: Date) throws {
        guard let line = work.lines[lineId] else { throw StatementReviewError.lineNotFound }
        guard line.status != .matched, line.status != .created, line.status != .skipped else { throw StatementReviewError.lineAlreadyResolved }
        let t = try work.transactions[transactionId] ?? moneyTransaction(id: transactionId)
        let account = work.account
        guard t.currencyCode == line.currencyCode else { throw StatementReviewError.currencyMismatch }
        let service = StatementReconciliationService()
        guard service.directionCompatibility(line: line.input, transaction: t.record, account: reconciliationAccount(account)) != nil else {
            throw StatementReviewError.directionMismatch
        }
        guard !work.blocked.contains(transactionId) else {
            throw StatementReviewError.transactionAlreadyMatched
        }
        // The statement amount can't go below what other people owe on a split of this expense.
        if useStatementAmount, t.amountMinorUnits != line.amountMinorUnits {
            var changed = t.record
            changed.amountMinorUnits = line.amountMinorUnits
            let shares = try SplitRepository(context: context).shares(for: transactionId).map(\.shareMinorUnits)
            guard TransactionRepository.splitStillFits(shares: shares, record: changed, previousCurrencyCode: t.currencyCode) else {
                throw RepositoryError.splitNoLongerFits
            }
        }

        let matches = work.matches[line.id] ?? []
        let match: ReconciliationMatch
        if let existing = matches.first(where: { $0.transactionId == transactionId }) {
            match = existing
        } else {
            let c = service.candidate(line: line.input, transaction: t.record, account: reconciliationAccount(account))
                ?? MatchCandidate(transactionId: transactionId, score: 0, strength: .weak, reasons: ["Chosen by you"],
                                  dateDifferenceDays: service.calendarDays(from: t.transactionDate, to: line.transactionDate),
                                  amountDifferenceMinorUnits: line.amountMinorUnits.subtractingClamped(t.amountMinorUnits), merchantSimilarity: 0)
            match = ReconciliationMatch(statementTransactionId: line.id, candidate: c, isAmbiguous: false, isPrimary: true)
            context.insert(match)
            work.matches[line.id, default: []].append(match)
        }
        for other in matches where other.id != match.id && other.status == .suggested { other.status = .unresolved }
        match.status = .confirmed
        match.confirmedAt = now
        if useStatementAmount, t.amountMinorUnits != line.amountMinorUnits {
            match.previousAmountMinorUnits = t.amountMinorUnits
            try changeAmount(of: t, to: line.amountMinorUnits, now: now)
        }
        line.status = .matched
        line.matchedTransactionId = transactionId
        work.blocked.insert(transactionId)

        // The same purchase can't also be suggested for another line in this account.
        if t.transactionType != .transfer {
            for id in work.linesByTransaction[transactionId] ?? [] {
                guard id != line.id, let sibling = work.lines[id], sibling.status == .suggested, let theirs = work.matches[id] else { continue }
                for m in theirs where m.transactionId == transactionId && m.status == .suggested { m.status = .unresolved }
                if !theirs.contains(where: { $0.status == .suggested }) { sibling.status = .unmatched }
            }
        }
        // Remember the statement spelling for this merchant. A title TallySeam filled in ("Groceries") names no merchant.
        let merchant = try learnableName(of: t)
        if t.transactionType != .transfer, let merchant, StatementMerchantNormalizer.similarity(line.normalizedMerchant, StatementMerchantNormalizer.normalize(merchant)) < 1 {
            try recordAlias(statementDescription: line.originalDescription, merchant: merchant, now: now)
        }
        work.session?.confirmedMatchCount += 1
    }

    // MARK: Reject

    /// Rejects one suggestion. The next best candidate, if any, becomes the suggestion.
    func reject(matchId: UUID) throws {
        try transactional {
            guard let m = try context.fetch(FetchDescriptor<ReconciliationMatch>(predicate: #Predicate { $0.id == matchId })).first else { return }
            let line = try fetchLine(id: m.statementTransactionId)
            guard m.status == .suggested else { return }
            m.status = .rejected
            if m.isPrimary {
                m.isPrimary = false
                let next = try fetchMatches(lineIds: [line.id]).filter { $0.status == .suggested }.max { $0.score < $1.score }
                next?.isPrimary = true
            }
            let stillOpen = try fetchMatches(lineIds: [line.id]).contains { $0.status == .suggested }
            if !stillOpen { line.status = .unmatched }
            if let s = try session(for: line) { s.rejectedSuggestionCount += 1 }
        }
    }

    // MARK: Create

    /// A starting point for adding a statement line as a new transaction.
    func proposedNewTransaction(lineId: UUID, categories: [CategoryOption], paymentMethods: [PaymentMethod],
                                suggester: any CategorySuggesting) throws -> NewTransactionDecision {
        let line = try fetchLine(id: lineId)
        let account = try accountFor(line)
        let merchant = Self.displayName(forMerchantKey: line.normalizedMerchant)
        let accountPM = account.linkedPaymentMethodId
        var d: NewTransactionDecision
        switch line.kind {
        case .cardPayment, .transfer:
            if line.direction == .moneyOut {
                // Bank → card (or another own account). Guess the card from the description.
                d = NewTransactionDecision(type: .transfer, title: line.kind == .cardPayment ? "Credit card payment" : "Transfer", merchant: nil,
                                           paymentMethodId: accountPM, transferDestinationPaymentMethodId: Self.guessAccount(in: line.originalDescription, from: paymentMethods, excluding: accountPM))
            } else {
                d = NewTransactionDecision(type: .transfer, title: line.kind == .cardPayment ? "Credit card payment" : "Transfer", merchant: nil,
                                           paymentMethodId: Self.guessAccount(in: line.originalDescription, from: paymentMethods.filter { $0.type != .creditCard }, excluding: accountPM),
                                           transferDestinationPaymentMethodId: accountPM)
            }
        case .cashWithdrawal:
            d = NewTransactionDecision(type: .transfer, title: "Cash withdrawal", merchant: nil, paymentMethodId: accountPM,
                                       transferDestinationPaymentMethodId: paymentMethods.first { $0.type == .cash && $0.isActive }?.id)
        case .refund:
            d = NewTransactionDecision(type: .expense, title: merchant, merchant: merchant, paymentMethodId: accountPM, isRefund: true)
        case .deposit:
            d = NewTransactionDecision(type: .income, title: merchant, merchant: merchant, paymentMethodId: accountPM)
        case .purchase, .withdrawal, .fee, .interest, .unknown:
            d = line.direction == .moneyIn
                ? NewTransactionDecision(type: .income, title: merchant, merchant: merchant, paymentMethodId: accountPM)
                : NewTransactionDecision(type: .expense, title: merchant, merchant: merchant, paymentMethodId: accountPM)
            if line.kind == .interest { d.title = "Interest charge" }
            if line.kind == .fee { d.title = "Bank fee" }
        }
        d.notes = "From statement: \(line.originalDescription)"
        if let kind = d.type.categoryKind {
            let history = try context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record)
            if line.kind == .interest || line.kind == .fee {
                d.categoryId = categories.first { $0.kind == .expense && $0.name.caseInsensitiveCompare("Other") == .orderedSame }?.id
            } else if let s = suggester.suggest(merchant: merchant, receiptText: line.originalDescription, kind: kind, categories: categories, history: history) {
                d.categoryId = s.categoryId
                d.categorySuggested = true
            }
        }
        return d
    }

    /// Adds a statement line as a new transaction, dated with the statement's transaction date
    /// (never the posting date).
    @discardableResult
    func createTransaction(lineId: UUID, decision d: NewTransactionDecision, now: Date = .now) throws -> UUID {
        var createdId = UUID()
        try transactional {
            let line = try fetchLine(id: lineId)
            guard line.status != .matched, line.status != .created, line.status != .skipped else { throw StatementReviewError.lineAlreadyResolved }
            guard line.amountMinorUnits > 0 else { throw StatementReviewError.invalidAmount }
            if let c = d.categoryId, let kind = d.type.categoryKind,
               let cat = try context.fetch(FetchDescriptor<SpendingCategory>(predicate: #Predicate { $0.id == c })).first, cat.kind != kind {
                throw StatementReviewError.categoryKindMismatch
            }
            // Text is kept within the backup's per-field limit, so an export can always be restored.
            let limit = StatementLineParser.maximumSavedTextLength
            let title = String(d.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
            let merchant = d.merchant.map { String($0.prefix(limit)) }
            let record = TransactionRecord(
                transactionDate: line.transactionDate, createdAt: now, updatedAt: now, amountMinorUnits: line.amountMinorUnits,
                currencyCode: line.currencyCode, merchant: merchant?.isEmpty == false ? merchant : nil,
                title: title.isEmpty ? String(line.originalDescription.prefix(CSVTransactionImporter.maximumTitleLength)) : title,
                notes: d.notes.map { String($0.prefix(limit)) }, transactionType: d.type,
                categoryId: d.type.categoryKind == nil ? nil : d.categoryId, paymentMethodId: d.paymentMethodId,
                source: .statementImport, isVerified: true, isRefund: (d.type == .income || d.type == .expense) && d.isRefund,
                transferDestinationPaymentMethodId: d.type == .transfer ? d.transferDestinationPaymentMethodId : nil)
            context.insert(MoneyTransaction(record: record))
            createdId = record.id
            for m in try fetchMatches(lineIds: [line.id]) where m.status == .suggested { m.status = .unresolved }
            let match = ReconciliationMatch(statementTransactionId: line.id,
                                            candidate: MatchCandidate(transactionId: record.id, score: 100, strength: .strong,
                                                                      reasons: ["Added from the statement"], dateDifferenceDays: 0,
                                                                      amountDifferenceMinorUnits: 0, merchantSimilarity: 100),
                                            isAmbiguous: false, isPrimary: true)
            match.status = .confirmed
            match.confirmedAt = now
            context.insert(match)
            line.status = .created
            line.matchedTransactionId = record.id
            if let s = try session(for: line) { s.newTransactionCount += 1 }
            try updateStatus(statementId: line.statementId)
        }
        return createdId
    }

    // MARK: Skip and undo

    /// Leaves a line out (outside what the user tracks, or a duplicate of a line already reconciled).
    func skip(lineId: UUID) throws {
        try transactional {
            let line = try fetchLine(id: lineId)
            guard line.status == .unmatched || line.status == .suggested else { throw StatementReviewError.lineAlreadyResolved }
            for m in try fetchMatches(lineIds: [line.id]) where m.status == .suggested { m.status = .unresolved }
            line.status = .skipped
            try updateStatus(statementId: line.statementId)
        }
    }

    /// Undoes a confirm, create or skip. A transaction added from the statement is deleted; an
    /// amount changed on confirm is restored. Other transactions are never touched.
    func undo(lineId: UUID) throws {
        try transactional {
            let line = try fetchLine(id: lineId)
            try applyUndo(line, matches: try fetchMatches(lineIds: [line.id]))
            try updateStatus(statementId: line.statementId)
        }
    }

    /// One line, without the statement's own status: the caller updates that once, at the end.
    private func applyUndo(_ line: StatementTransaction, matches: [ReconciliationMatch]) throws {
        var deleted = Set<UUID>()
        switch line.status {
        case .matched:
            if let m = matches.first(where: { $0.status == .confirmed }) {
                // Only an amount the app could have stored is written back; data restored before the cap existed
                // may hold anything, and then the amount is left as it is.
                // Like confirm, putting back an amount the split's shares no longer fit is refused (and rolled back).
                if let old = m.previousAmountMinorUnits, (0...CurrencyMath.maximumMinorUnits).contains(old),
                   let t = try? moneyTransaction(id: m.transactionId) {
                    if old != t.amountMinorUnits {
                        var restored = t.record
                        restored.amountMinorUnits = old
                        let shares = try SplitRepository(context: context).shares(for: t.id).map(\.shareMinorUnits)
                        guard TransactionRepository.splitStillFits(shares: shares, record: restored,
                                                                   previousCurrencyCode: t.currencyCode) else {
                            throw RepositoryError.splitNoLongerFits
                        }
                    }
                    try changeAmount(of: t, to: old, now: .now)
                }
                m.previousAmountMinorUnits = nil
                m.status = .suggested
                m.confirmedAt = nil
                m.isPrimary = true
            }
            if let s = try session(for: line) { s.confirmedMatchCount = max(0, s.confirmedMatchCount - 1) }
        case .created:
            guard let id = line.matchedTransactionId else { break }
            if let t = try? moneyTransaction(id: id) {
                guard t.source == .statementImport else { throw StatementReviewError.notCreatedByImport }
                // A transfer added here may also back the other account's line: release that too.
                let key: UUID? = id, own = line.id
                for other in try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate { $0.matchedTransactionId == key && $0.id != own })) {
                    other.matchedTransactionId = nil
                    for m in try fetchMatches(lineIds: [other.id]) where m.transactionId == id { context.delete(m) }
                    let open = try fetchMatches(lineIds: [other.id]).filter { $0.transactionId != id && $0.status == .suggested }
                    other.status = open.isEmpty ? .unmatched : .suggested
                    try updateStatus(statementId: other.statementId)
                }
                // Remove its split shares and subscription link too, as deleting it anywhere else does.
                try SplitRepository(context: context).transactionDeleted(id)
                try SubscriptionRepository(context: context).targetDeleted(id)
                try LiabilityRepository(context: context).transactionDeleted(id)
                // A bill it paid is owed again, as when it is deleted anywhere else.
                if let bill = t.recurringBillId { try BillRepository(context: context).paymentRemoved(id: id, billId: bill, paidOn: t.transactionDate) }
                context.delete(t)
            }
            for m in matches where m.transactionId == id { deleted.insert(m.id); context.delete(m) }
            if let s = try session(for: line) { s.newTransactionCount = max(0, s.newTransactionCount - 1) }
        case .skipped, .unmatched, .suggested:
            break
        }
        for m in matches where !deleted.contains(m.id) && m.status == .unresolved { m.status = .suggested }
        line.matchedTransactionId = nil
        let remaining = matches.filter { !deleted.contains($0.id) && $0.status == .suggested }
        if !remaining.isEmpty, !remaining.contains(where: \.isPrimary) { remaining.max { $0.score < $1.score }?.isPrimary = true }
        line.status = remaining.isEmpty ? .unmatched : .suggested
    }

    /// Changes a transaction's amount the way an edit in the transaction editor does: a loan payment's breakdown that
    /// no longer adds up is cleared (the payment waits for a new one), a personal debt entry follows the amount, and a
    /// change that would pay back more than an expense or a debt is refused. Inside the caller's save.
    private func changeAmount(of t: MoneyTransaction, to amount: Int64, now: Date) throws {
        guard t.amountMinorUnits != amount else { return }
        let before = t.record
        var after = before
        after.amountMinorUnits = amount
        after.updatedAt = now
        try LiabilityRepository(context: context).transactionEdited(from: before, to: after, now: now)
        t.amountMinorUnits = amount
        t.updatedAt = now
    }

    // MARK: Bulk

    /// Strong, unambiguous suggestions with exactly the same amount, each using a different transaction.
    func bulkConfirmCandidates(statementId: UUID) throws -> [BulkConfirmItem] {
        let lines = try fetchLines(statementId: statementId).filter { $0.status == .suggested }
        let primaries = Dictionary(try fetchMatches(lineIds: Set(lines.map(\.id))).filter { $0.isPrimary && $0.status == .suggested }
            .map { ($0.statementTransactionId, $0) }, uniquingKeysWith: { a, _ in a })
        var used = Set<UUID>()
        var items: [BulkConfirmItem] = []
        for line in lines {
            guard let m = primaries[line.id],
                  m.strength == .strong, !m.isAmbiguous, m.amountDifferenceMinorUnits == 0, used.insert(m.transactionId).inserted else { continue }
            items.append(BulkConfirmItem(lineId: line.id, transactionId: m.transactionId))
        }
        return items
    }

    /// Confirms the given items together. If any fails, none is saved.
    @discardableResult
    func bulkConfirm(_ items: [BulkConfirmItem], now: Date = .now) throws -> Int {
        try transactional {
            var works: [UUID: ReviewWork] = [:]
            for item in items {
                // The lines come from one statement. Should they ever not, each has its own.
                let work = try works.values.first { $0.lines[item.lineId] != nil } ?? reviewWork(statementId: try fetchLine(id: item.lineId).statementId)
                if works.updateValue(work, forKey: work.statement.id) == nil { work.transactions = try moneyTransactions(ids: Set(items.map(\.transactionId))) }
                try applyConfirm(lineId: item.lineId, transactionId: item.transactionId, useStatementAmount: false, in: work, now: now)
            }
            for id in works.keys { try updateStatus(statementId: id) }
        }
        return items.count
    }

    // MARK: Transfers across accounts

    /// Lines on other accounts' statements that look like the other side of this transfer (a bank's
    /// card payment out ↔ the card's payment credit in): opposite direction, same amount and
    /// currency, within 5 days, not yet resolved.
    func transferCounterparts(lineId: UUID, calendar: Calendar = .current) throws -> [StatementTransaction] {
        let line = try fetchLine(id: lineId)
        guard [.cardPayment, .transfer].contains(line.kind) else { return [] }
        let account = try accountFor(line).id
        let statements = Dictionary(try context.fetch(FetchDescriptor<ImportedStatement>()).map { ($0.id, $0.accountId) }, uniquingKeysWith: { a, _ in a })
        let amount = line.amountMinorUnits
        let candidates = try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate { $0.amountMinorUnits == amount }))
        let service = StatementReconciliationService(calendar: calendar)
        return candidates.filter {
            $0.id != line.id && statements[$0.statementId] != account && statements[$0.statementId] != nil
                && $0.direction != line.direction && $0.currencyCode == line.currencyCode
                && ($0.status == .unmatched || $0.status == .suggested)
                && abs(service.calendarDays(from: line.transactionDate, to: $0.transactionDate)) <= 5
        }
        .sorted { abs(service.calendarDays(from: line.transactionDate, to: $0.transactionDate)) < abs(service.calendarDays(from: line.transactionDate, to: $1.transactionDate)) }
    }

    /// Links the other account's line to the same transfer, so one transfer is backed by both
    /// statements and counted once (as a transfer, never as spending).
    func pairTransfer(lineId: UUID, counterpartId: UUID, now: Date = .now) throws {
        try transactional {
            let line = try fetchLine(id: lineId)
            guard let tid = line.matchedTransactionId, line.status == .matched || line.status == .created else { throw StatementReviewError.lineAlreadyResolved }
            let t = try moneyTransaction(id: tid)
            guard t.transactionType == .transfer else { throw StatementReviewError.notATransfer }
            let other = try fetchLine(id: counterpartId)
            let otherAccount = try accountFor(other)
            // Fill in the side of the transfer the other statement proves, if it was unknown.
            if other.direction == .moneyIn, t.transferDestinationPaymentMethodId == nil { t.transferDestinationPaymentMethodId = otherAccount.linkedPaymentMethodId }
            if other.direction == .moneyOut, t.paymentMethodId == nil { t.paymentMethodId = otherAccount.linkedPaymentMethodId }
            try applyConfirm(lineId: other.id, transactionId: tid, useStatementAmount: false, in: try reviewWork(statementId: other.statementId), now: now)
            try updateStatus(statementId: other.statementId)
        }
    }

    // MARK: Duplicates and gaps

    /// Lines that repeat a line already reconciled (or skipped) on another statement of the same
    /// account, as happens when statement periods overlap. Keyed by this statement's line id.
    func overlappingDuplicates(statementId: UUID, calendar: Calendar = .current) throws -> [UUID: StatementTransaction] {
        guard let statement = try fetchStatement(id: statementId) else { return [:] }
        let accountId = statement.accountId
        let otherStatements = Set(try context.fetch(FetchDescriptor<ImportedStatement>()).filter { $0.accountId == accountId && $0.id != statementId }.map(\.id))
        guard !otherStatements.isEmpty else { return [:] }
        let matched = StatementLineStatus.matched.rawValue, created = StatementLineStatus.created.rawValue, skipped = StatementLineStatus.skipped.rawValue
        let others = try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate {
            $0.statusRaw == matched || $0.statusRaw == created || $0.statusRaw == skipped
        })).filter { otherStatements.contains($0.statementId) }
        var pool = Dictionary(grouping: others) { Self.lineKey($0, calendar) }
        var result: [UUID: StatementTransaction] = [:]
        for l in try fetchLines(statementId: statementId) where l.status == .unmatched || l.status == .suggested {
            let k = Self.lineKey(l, calendar)
            if var list = pool[k], !list.isEmpty { result[l.id] = list.removeFirst(); pool[k] = list }
        }
        return result
    }

    /// Groups of identical lines (same day, amount, direction and merchant) within one statement.
    /// They're kept as separate purchases unless the user skips one.
    func identicalLineGroups(statementId: UUID, calendar: Calendar = .current) throws -> [[UUID]] {
        Dictionary(grouping: try fetchLines(statementId: statementId)) { Self.lineKey($0, calendar) }
            .values.filter { $0.count > 1 }.map { $0.map(\.id) }.sorted { $0[0].uuidString < $1[0].uuidString }
    }

    /// Transactions recorded on this statement's account during its period that no line accounts
    /// for. The last 3 days of the period are left out, because those may post on the next statement.
    func appTransactionsMissingFromStatement(statementId: UUID, calendar: Calendar = .current) throws -> [TransactionRecord] {
        guard let s = try fetchStatement(id: statementId), let start = s.periodStart, let end = s.periodEnd,
              let account = try financialAccount(id: s.accountId), let pm = account.linkedPaymentMethodId else { return [] }
        let from = calendar.startOfDay(for: start)
        guard let until = calendar.date(byAdding: .day, value: -2, to: calendar.startOfDay(for: end)) else { return [] }
        let accounted = Set(try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate { $0.matchedTransactionId != nil })).compactMap(\.matchedTransactionId))
        return try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.transactionDate >= from && $0.transactionDate < until }))
            .map(\.record)
            .filter { ($0.paymentMethodId == pm || $0.transferDestinationPaymentMethodId == pm) && $0.currencyCode == s.currencyCode
                && $0.transactionType != .adjustment && !accounted.contains($0.id) }
            .sorted { $0.transactionDate < $1.transactionDate }
    }

    // MARK: Undo a whole import

    /// Undoes everything this import did (transactions it added are deleted, confirmed matches are
    /// released, changed amounts restored) and removes the import. Nothing else is touched.
    func rollbackImport(statementId: UUID) throws {
        try transactional {
            let settled = try fetchLines(statementId: statementId).filter { $0.status != .unmatched && $0.status != .suggested }
            let matches = Dictionary(grouping: try fetchMatches(lineIds: Set(settled.map(\.id))), by: \.statementTransactionId)
            // A line of this statement can be released while another is undone (both sides of one transfer).
            for l in settled where l.status != .unmatched && l.status != .suggested {
                try applyUndo(l, matches: (matches[l.id] ?? []).filter { !$0.isDeleted })
            }
            try updateStatus(statementId: statementId)
        }
        try deleteImport(statementId: statementId)
    }

    // MARK: Balance

    func balanceInput(_ s: ImportedStatement, lines: [StatementTransaction]) -> StatementBalanceInput {
        StatementBalanceInput(
            isCreditCard: s.documentKind == .creditCardStatement, currencyCode: s.currencyCode,
            openingBalance: s.openingBalance, closingBalance: s.closingBalance, totalDeposits: s.totalDeposits,
            totalWithdrawals: s.totalWithdrawals, totalPaymentsAndCredits: s.totalPaymentsAndCredits, totalPurchases: s.totalPurchases,
            totalFees: s.totalFees, totalInterest: s.totalInterest,
            lines: lines.map { StatementBalanceInput.Line(amountMinorUnits: $0.amountMinorUnits, direction: $0.direction,
                                                          runningBalance: $0.runningBalance, page: $0.sourcePage, line: $0.sourceLine,
                                                          isPending: $0.isPending) },
            unreadLineCount: s.unreadLineCount)
    }

    func balanceReport(statementId: UUID) throws -> StatementBalanceReport {
        guard let s = try fetchStatement(id: statementId) else { throw StatementImportError.notFound }
        return StatementBalanceValidator.validate(balanceInput(s, lines: try fetchLines(statementId: statementId)))
    }

    /// Transactions backed by a confirmed or created statement line.
    func verifiedTransactionIds() throws -> Set<UUID> {
        let matched = StatementLineStatus.matched.rawValue, created = StatementLineStatus.created.rawValue
        return Set(try context.fetch(FetchDescriptor<StatementTransaction>(predicate: #Predicate { $0.statusRaw == matched || $0.statusRaw == created }))
            .compactMap(\.matchedTransactionId))
    }

    // MARK: Helpers

    private static func lineKey(_ l: StatementTransaction, _ calendar: Calendar) -> String {
        "\(calendar.startOfDay(for: l.transactionDate).timeIntervalSince1970)|\(l.amountMinorUnits)|\(l.directionRaw)|\(l.normalizedMerchant)"
    }

    /// "blue bottle" → "Blue Bottle".
    nonisolated static func displayName(forMerchantKey key: String) -> String {
        key.split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// A payment method whose name appears in the description (e.g. "CHASE CREDIT CRD AUTOPAY" → Chase Credit).
    static func guessAccount(in description: String, from methods: [PaymentMethod], excluding: UUID?) -> UUID? {
        let d = MerchantName.normalize(description)
        return methods.filter { $0.id != excluding && $0.isActive }.first { m in
            let words = MerchantName.normalize(m.name).split(separator: " ").filter { !["debit", "credit", "card", "checking", "savings"].contains($0) }
            guard let first = words.first else { return false }
            return MerchantName.containsPhrase(d, words.prefix(2).joined(separator: " ")) || MerchantName.containsPhrase(d, String(first))
                || (first == "american" && MerchantName.containsPhrase(d, "amex"))
        }?.id
    }

    /// The merchant a confirmed match teaches, or nil when the transaction doesn't name one.
    private func learnableName(of t: MoneyTransaction) throws -> String? {
        if let m = t.merchant?.trimmingCharacters(in: .whitespacesAndNewlines), !m.isEmpty { return m }
        var category: String?
        if let id = t.categoryId {
            category = try context.fetch(FetchDescriptor<SpendingCategory>(predicate: #Predicate { $0.id == id })).first?.name
        }
        return MovementTitle.isFilledIn(t.title, type: t.transactionType, isRefund: t.isRefund, categoryName: category) ? nil : t.title
    }

    private func session(for line: StatementTransaction) throws -> ImportSession? {
        guard let s = try fetchStatement(id: line.statementId) else { return nil }
        let sid = s.sessionId
        return try context.fetch(FetchDescriptor<ImportSession>(predicate: #Predicate { $0.id == sid })).first
    }

    /// Reviewed when every line is confirmed, added or skipped. A statement with unread lines is
    /// never called reconciled (Phase D adds balance checks).
    private func updateStatus(statementId: UUID) throws {
        guard let s = try fetchStatement(id: statementId) else { return }
        let lines = try fetchLines(statementId: statementId)
        let open = lines.contains { $0.status == .unmatched || $0.status == .suggested }
        // Reconciled only when every line is reviewed AND the balance is proven; otherwise incomplete.
        let verdict = StatementBalanceValidator.validate(balanceInput(s, lines: lines)).verdict
        s.reconciliationStatus = open ? .inProgress : (verdict == .verified ? .reconciled : .incomplete)
        if let session = try context.fetch(FetchDescriptor<ImportSession>()).first(where: { $0.id == s.sessionId }) {
            session.status = open ? .reviewing : .completed
            session.finishedAt = open ? nil : .now
        }
    }

    private func transactional(_ body: () throws -> Void) throws {
        do {
            try body()
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}

/// A saved suggestion as plain values: a screen may still show it for a moment after the row was replaced or deleted.
struct StatementSuggestion: Equatable, Sendable {
    var transactionId: UUID
    var score: Int
    var strength: MatchStrength
    var isAmbiguous: Bool
    var dateDifferenceDays: Int
    var amountDifferenceMinorUnits: Int64
    private var reasonsText: String

    @MainActor
    init(_ m: ReconciliationMatch) {
        transactionId = m.transactionId; score = m.score; strength = m.strength; isAmbiguous = m.isAmbiguous
        dateDifferenceDays = m.dateDifferenceDays; amountDifferenceMinorUnits = m.amountDifferenceMinorUnits; reasonsText = m.reasonsText
    }

    var reasons: [String] { reasonsText.split(separator: "\n").map(String.init) }
}

/// The suggestions for the lines of one statement, grouped once so that finding a line's suggestion doesn't look through
/// every saved match again.
struct StatementSuggestions: Equatable, Sendable {
    private var primaries: [UUID: StatementSuggestion] = [:]
    private var others: [UUID: [StatementSuggestion]] = [:]

    init() {}

    @MainActor
    init(_ matches: [ReconciliationMatch], lineIds: Set<UUID>) {
        for m in matches {
            let line = m.statementTransactionId
            guard lineIds.contains(line), m.status == .suggested else { continue }
            if !m.isPrimary { others[line, default: []].append(StatementSuggestion(m)) } else if primaries[line] == nil { primaries[line] = StatementSuggestion(m) }
        }
    }

    func primary(_ lineId: UUID) -> StatementSuggestion? { primaries[lineId] }
    /// The other possible transactions, best first.
    func alternatives(_ lineId: UUID) -> [StatementSuggestion] { (others[lineId] ?? []).sorted { $0.score > $1.score } }
    var transactionIds: Set<UUID> { Set(primaries.values.map(\.transactionId)).union(others.values.joined().map(\.transactionId)) }
}

/// What the screen of one statement shows beside its lines.
struct StatementReview: Equatable, Sendable {
    var suggestions = StatementSuggestions()
    /// The suggested and the confirmed transactions, and no others.
    var transactions: [UUID: TransactionRecord] = [:]
    var bulkCount = 0
    /// Lines that repeat a line of an earlier statement.
    var duplicateLineIds: [UUID] = []
    var identicalGroups: [[UUID]] = []
    var missing: [TransactionRecord] = []
}

extension StatementRepository {
    func review(statementId: UUID, calendar: Calendar = .current) throws -> StatementReview {
        let lines = try fetchLines(statementId: statementId), ids = Set(lines.map(\.id))
        var r = StatementReview()
        r.suggestions = StatementSuggestions(try fetchMatches(lineIds: ids), lineIds: ids)
        r.transactions = try transactions(ids: r.suggestions.transactionIds.union(lines.compactMap(\.matchedTransactionId)))
        r.bulkCount = try bulkConfirmCandidates(statementId: statementId).count
        let repeated = try overlappingDuplicates(statementId: statementId, calendar: calendar)
        r.duplicateLineIds = lines.map(\.id).filter { repeated[$0] != nil }
        r.identicalGroups = try identicalLineGroups(statementId: statementId, calendar: calendar)
        r.missing = try appTransactionsMissingFromStatement(statementId: statementId, calendar: calendar)
        return r
    }

    /// Transactions a person can choose for a line: up to 10 days away, the same currency, a direction that fits and not
    /// confirmed for another line. Newest first.
    func fittingTransactions(lineId: UUID, calendar: Calendar = .current) throws -> [TransactionRecord] {
        let line = try fetchLine(id: lineId), account = reconciliationAccount(try accountFor(line))
        let blocked = try blockedTransactionIds(forAccount: try accountFor(line).id, excludingLine: line.id)
        let service = StatementReconciliationService(calendar: calendar), input = line.input, currency = line.currencyCode
        let from = calendar.date(byAdding: .day, value: -11, to: line.transactionDate) ?? .distantPast
        let to = calendar.date(byAdding: .day, value: 11, to: line.transactionDate) ?? .distantFuture
        return try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate {
            $0.transactionDate >= from && $0.transactionDate <= to && $0.currencyCode == currency
        }, sortBy: [SortDescriptor(\.transactionDate, order: .reverse)]))
            .map(\.record)
            .filter { t in
                !blocked.contains(t.id) && abs(service.calendarDays(from: t.transactionDate, to: input.transactionDate)) <= 10
                    && service.directionCompatibility(line: input, transaction: t, account: account) != nil
            }
    }
}
