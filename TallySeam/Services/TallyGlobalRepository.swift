import Foundation
import SwiftData

/// What the user typed in "Record Money Sent".
struct RemittanceEntry: Equatable, Sendable {
    var date: Date
    var recipient: String
    var countryCode: String
    var sentMinorUnits: Int64
    var sentCurrency: String
    var feeMinorUnits: Int64 = 0
    var receivedMinorUnits: Int64
    var receivedCurrency: String
    /// Also record the amount sent, and the fee, as expenses. On by default, so totals include money sent.
    var recordExpenses = true
    var categoryId: UUID?
    var paymentMethodId: UUID?
}

/// Exchange rates and transfers abroad (schema 11.0.0, Momentum Phase 15).
@MainActor
final class TallyGlobalRepository {
    private let context: ModelContext

    init(context: ModelContext) { self.context = context }

    // MARK: Rates

    func rates() throws -> [ExchangeRateRecord] {
        try context.fetch(FetchDescriptor<ExchangeRate>(sortBy: [SortDescriptor(\.effectiveDate, order: .reverse)])).map(\.record)
    }

    /// Adds or updates a rate after checking it. The rate text is stored trimmed, exactly as typed otherwise.
    @discardableResult
    func saveRate(_ rate: ExchangeRateRecord, now: Date) throws -> ExchangeRateRecord {
        var r = rate
        r.rateText = r.rateText.trimmingCharacters(in: .whitespacesAndNewlines)
        r.fromCurrency = r.fromCurrency.uppercased()
        r.toCurrency = r.toCurrency.uppercased()
        try ExchangeRateRules.validate(r)
        let id = r.id
        if let existing = try context.fetch(FetchDescriptor<ExchangeRate>(predicate: #Predicate { $0.id == id })).first {
            r.createdAt = existing.createdAt
            existing.fromCurrency = r.fromCurrency
            existing.toCurrency = r.toCurrency
            existing.rateText = r.rateText
            existing.effectiveDate = r.effectiveDate
        } else {
            guard try context.fetchCount(FetchDescriptor<ExchangeRate>()) < ExchangeRateRecord.maximumRates else { throw TallyGlobalError.tooMany }
            r.createdAt = now
            context.insert(ExchangeRate(record: r))
        }
        try commit()
        return r
    }

    func deleteRate(id: UUID) throws {
        guard let r = try context.fetch(FetchDescriptor<ExchangeRate>(predicate: #Predicate { $0.id == id })).first else {
            throw TallyGlobalError.notFound
        }
        context.delete(r)
        try commit()
    }

    // MARK: Money sent

    func remittances() throws -> [RemittanceRecord] {
        try context.fetch(FetchDescriptor<Remittance>(sortBy: [SortDescriptor(\.date, order: .reverse)])).map(\.record)
    }

    /// Records a transfer abroad. When `recordExpenses` is on, the amount sent and any fee are saved as ordinary
    /// expenses in the same save, so either everything is kept or nothing is. Only ever called from the user's Save.
    @discardableResult
    func record(_ entry: RemittanceEntry, categoryKinds: [UUID: CategoryKind], now: Date, calendar: Calendar) throws -> RemittanceRecord {
        let recipient = entry.recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        var r = RemittanceRecord(date: entry.date, recipient: recipient, countryCode: entry.countryCode.uppercased(),
                                 sentMinorUnits: entry.sentMinorUnits, sentCurrency: entry.sentCurrency.uppercased(),
                                 feeMinorUnits: entry.feeMinorUnits, receivedMinorUnits: entry.receivedMinorUnits,
                                 receivedCurrency: entry.receivedCurrency.uppercased(), createdAt: now)
        try ExchangeRateRules.validate(r)
        guard try context.fetchCount(FetchDescriptor<Remittance>()) < RemittanceRecord.maximumRemittances else { throw TallyGlobalError.tooMany }
        var expenses: [TransactionRecord] = []
        if entry.recordExpenses {
            let sent = try expense(title: "Money sent to \(recipient)", minor: r.sentMinorUnits, entry: entry, currency: r.sentCurrency,
                                   categoryKinds: categoryKinds, now: now, calendar: calendar)
            r.transactionId = sent.id
            expenses.append(sent)
            if r.feeMinorUnits > 0 {
                let fee = try expense(title: "Transfer fee", minor: r.feeMinorUnits, entry: entry, currency: r.sentCurrency,
                                      categoryKinds: categoryKinds, now: now, calendar: calendar)
                r.feeTransactionId = fee.id
                expenses.append(fee)
            }
        }
        for e in expenses { context.insert(MoneyTransaction(record: e)) }
        context.insert(Remittance(record: r))
        try commit()
        return r
    }

    /// Deletes a transfer record. With `alsoDeleteExpenses`, the linked expenses are deleted too (the user confirms
    /// this first); otherwise they stay as ordinary expenses.
    func deleteRemittance(id: UUID, alsoDeleteExpenses: Bool) throws {
        guard let r = try context.fetch(FetchDescriptor<Remittance>(predicate: #Predicate { $0.id == id })).first else {
            throw TallyGlobalError.notFound
        }
        if alsoDeleteExpenses {
            // Expenses first: if one can't be deleted, the transfer record (and its links) is still there to retry.
            let transactions = TransactionRepository(context: context)
            for t in [r.transactionId, r.feeTransactionId].compactMap({ $0 }) {
                if try transactions.fetch(id: t) != nil { try transactions.delete(id: t) }
            }
        }
        context.delete(r)
        try commit()
    }

    private func expense(title: String, minor: Int64, entry: RemittanceEntry, currency: String, categoryKinds: [UUID: CategoryKind],
                         now: Date, calendar: Calendar) throws -> TransactionRecord {
        var d = TransactionDraft(currencyCode: currency, date: entry.date)
        d.type = .expense
        d.amountText = TransactionDraft.editableAmount(minor, currencyCode: currency)
        d.title = title
        d.categoryId = entry.categoryId
        d.paymentMethodId = entry.paymentMethodId
        return try d.makeRecord(categoryKinds: categoryKinds, now: now, calendar: calendar)
    }

    private func commit() throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}

// MARK: Backup

/// The optional `global` section of a backup (schema 11.0.0): the user's rates and transfers abroad. The linked
/// expenses travel in the transactions section as usual. An older build skips it, so the payload version stays 1.
struct BackupGlobalData: Codable, Equatable, Sendable {
    var rates: [ExchangeRateRecord] = []
    var remittances: [RemittanceRecord] = []

    var isEmpty: Bool { rates.isEmpty && remittances.isEmpty }

    @MainActor
    static func make(from context: ModelContext) throws -> BackupGlobalData {
        let repo = TallyGlobalRepository(context: context)
        return BackupGlobalData(rates: try repo.rates(), remittances: try repo.remittances())
    }

    /// Rejects anything the app could never have written.
    func validate() throws {
        guard rates.count <= ExchangeRateRecord.maximumRates, remittances.count <= RemittanceRecord.maximumRemittances,
              Set(rates.map(\.id)).count == rates.count, Set(remittances.map(\.id)).count == remittances.count else {
            throw BackupError.invalidContents
        }
        do {
            for r in rates { try ExchangeRateRules.validate(r) }
            for r in remittances { try ExchangeRateRules.validate(r) }
        } catch {
            throw BackupError.invalidContents
        }
    }

    /// Adds rates and transfer records this iPhone doesn't have. Never creates, changes or deletes a transaction: a
    /// link to an expense that isn't here is kept, and the app shows it as no longer recorded.
    @MainActor
    func restore(into context: ModelContext) throws -> (rates: Int, remittances: Int, skipped: Int) {
        let existingRates = Set(try context.fetch(FetchDescriptor<ExchangeRate>()).map(\.id))
        let existingRemittances = Set(try context.fetch(FetchDescriptor<Remittance>()).map(\.id))
        var rateCount = existingRates.count
        var remittanceCount = existingRemittances.count
        var addedRates = 0
        var addedRemittances = 0
        var skipped = 0
        for r in rates where !existingRates.contains(r.id) {
            guard rateCount < ExchangeRateRecord.maximumRates else { skipped += 1; continue }
            var copy = r
            copy.rateText = copy.rateText.trimmingCharacters(in: .whitespacesAndNewlines)
            context.insert(ExchangeRate(record: copy))
            rateCount += 1
            addedRates += 1
        }
        for r in remittances where !existingRemittances.contains(r.id) {
            guard remittanceCount < RemittanceRecord.maximumRemittances else { skipped += 1; continue }
            var copy = r
            copy.recipient = copy.recipient.trimmingCharacters(in: .whitespacesAndNewlines)
            context.insert(Remittance(record: copy))
            remittanceCount += 1
            addedRemittances += 1
        }
        return (addedRates, addedRemittances, skipped)
    }
}
