import Foundation
import SwiftData

// Tally Global (Momentum Phase 15, schema 11.0.0): exchange rates the user types in, and money sent abroad.
// Nothing here is fetched from anywhere: TallySeam stays offline, and every rate is the user's own.

/// One exchange rate the user entered: 1 `fromCurrency` = `rate` `toCurrency`, from `effectiveDate`.
@Model
final class ExchangeRate {
    @Attribute(.unique) var id: UUID
    var fromCurrency: String
    var toCurrency: String
    /// The rate as typed, as a plain decimal string ("83.25"), so it's kept exactly.
    var rateText: String
    var effectiveDate: Date
    var createdAt: Date

    init(record r: ExchangeRateRecord) {
        id = r.id
        fromCurrency = r.fromCurrency
        toCurrency = r.toCurrency
        rateText = r.rateText
        effectiveDate = r.effectiveDate
        createdAt = r.createdAt
    }

    var record: ExchangeRateRecord {
        ExchangeRateRecord(id: id, fromCurrency: fromCurrency, toCurrency: toCurrency, rateText: rateText, effectiveDate: effectiveDate,
                           createdAt: createdAt)
    }
}

/// Money sent to someone abroad, such as family support. The amount sent and any fee are recorded as ordinary
/// expenses (linked here), so every total stays as before; this row adds what arrived and where.
@Model
final class Remittance {
    @Attribute(.unique) var id: UUID
    var date: Date
    var recipient: String
    /// ISO 3166-1 alpha-2, such as "IN".
    var countryCode: String
    var sentMinorUnits: Int64
    var sentCurrency: String
    /// In `sentCurrency`. 0 when there was none.
    var feeMinorUnits: Int64
    var receivedMinorUnits: Int64
    var receivedCurrency: String
    /// The expense recorded for the amount sent, if it was recorded.
    var transactionId: UUID?
    /// The expense recorded for the fee, if any.
    var feeTransactionId: UUID?
    var createdAt: Date

    init(record r: RemittanceRecord) {
        id = r.id
        date = r.date
        recipient = r.recipient
        countryCode = r.countryCode
        sentMinorUnits = r.sentMinorUnits
        sentCurrency = r.sentCurrency
        feeMinorUnits = r.feeMinorUnits
        receivedMinorUnits = r.receivedMinorUnits
        receivedCurrency = r.receivedCurrency
        transactionId = r.transactionId
        feeTransactionId = r.feeTransactionId
        createdAt = r.createdAt
    }

    var record: RemittanceRecord {
        RemittanceRecord(id: id, date: date, recipient: recipient, countryCode: countryCode, sentMinorUnits: sentMinorUnits,
                         sentCurrency: sentCurrency, feeMinorUnits: feeMinorUnits, receivedMinorUnits: receivedMinorUnits,
                         receivedCurrency: receivedCurrency, transactionId: transactionId, feeTransactionId: feeTransactionId, createdAt: createdAt)
    }
}

struct ExchangeRateRecord: Codable, Hashable, Sendable, Identifiable {
    static let maximumRates = 2_000

    var id: UUID
    var fromCurrency: String
    var toCurrency: String
    var rateText: String
    var effectiveDate: Date
    var createdAt: Date

    init(id: UUID = UUID(), fromCurrency: String, toCurrency: String, rateText: String, effectiveDate: Date, createdAt: Date) {
        self.id = id
        self.fromCurrency = fromCurrency
        self.toCurrency = toCurrency
        self.rateText = rateText
        self.effectiveDate = effectiveDate
        self.createdAt = createdAt
    }

    /// The rate as a Decimal, or nil when the text isn't a positive plain decimal.
    var rate: Decimal? { ExchangeRateRules.parseRate(rateText) }
}

struct RemittanceRecord: Codable, Hashable, Sendable, Identifiable {
    static let maximumRecipientLength = 40
    static let maximumRemittances = 10_000

    var id: UUID
    var date: Date
    var recipient: String
    var countryCode: String
    var sentMinorUnits: Int64
    var sentCurrency: String
    var feeMinorUnits: Int64
    var receivedMinorUnits: Int64
    var receivedCurrency: String
    var transactionId: UUID?
    var feeTransactionId: UUID?
    var createdAt: Date

    init(id: UUID = UUID(), date: Date, recipient: String, countryCode: String, sentMinorUnits: Int64, sentCurrency: String,
         feeMinorUnits: Int64 = 0, receivedMinorUnits: Int64, receivedCurrency: String, transactionId: UUID? = nil,
         feeTransactionId: UUID? = nil, createdAt: Date) {
        self.id = id
        self.date = date
        self.recipient = recipient
        self.countryCode = countryCode
        self.sentMinorUnits = sentMinorUnits
        self.sentCurrency = sentCurrency
        self.feeMinorUnits = feeMinorUnits
        self.receivedMinorUnits = receivedMinorUnits
        self.receivedCurrency = receivedCurrency
        self.transactionId = transactionId
        self.feeTransactionId = feeTransactionId
        self.createdAt = createdAt
    }
}

enum TallyGlobalError: Error, Equatable, LocalizedError {
    case invalidCurrency, sameCurrency, invalidRate, invalidAmount, invalidFee, missingRecipient, recipientTooLong, invalidCountry, tooMany, notFound

    var errorDescription: String? {
        switch self {
        case .invalidCurrency: "Use a three-letter currency code, such as USD."
        case .sameCurrency: "Choose two different currencies."
        case .invalidRate: "Enter a rate greater than zero, such as 83.25."
        case .invalidAmount: "Enter an amount greater than zero."
        case .invalidFee: "Enter a fee of zero or more."
        case .missingRecipient: "Add who it was for, such as Mom."
        case .recipientTooLong: "Use up to \(RemittanceRecord.maximumRecipientLength) characters."
        case .invalidCountry: "Choose a country."
        case .tooMany: "You've reached the most TallySeam keeps here. Remove some you no longer need."
        case .notFound: "This no longer exists."
        }
    }
}

enum ExchangeRateRules {
    static func isCurrency(_ code: String) -> Bool { code.count == 3 && code.allSatisfy { $0.isASCII && $0.isUppercase } }

    /// A plain positive decimal with at most 12 digits before and 10 after the point ("83.25", "0.012"). Commas aren't
    /// accepted, so a rate can't be misread between locales.
    static func parseRate(_ text: String) -> Decimal? {
        guard let t = NumberText.western(text, fractionDigits: 10)?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let whole = parts.first, !whole.isEmpty, whole.count <= 12,
              whole.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        if parts.count == 2 {
            let fraction = parts[1]
            guard !fraction.isEmpty, fraction.count <= 10, fraction.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        }
        guard let value = Decimal(string: t, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
        return value
    }

    /// The text of the rate field while a person types. Where a comma is the decimal separator, the number pad has a
    /// comma and no point, so the comma is read as the point. Elsewhere a comma stays and the rate is refused.
    static func typed(_ text: String, locale: Locale = .current) -> String {
        guard let text = NumberText.western(text, fractionDigits: 10) else { return text }
        return locale.decimalSeparator == "," ? text.replacingOccurrences(of: ",", with: ".") : text
    }

    static func validate(_ r: ExchangeRateRecord) throws {
        guard isCurrency(r.fromCurrency), isCurrency(r.toCurrency) else { throw TallyGlobalError.invalidCurrency }
        guard r.fromCurrency != r.toCurrency else { throw TallyGlobalError.sameCurrency }
        guard r.rate != nil else { throw TallyGlobalError.invalidRate }
    }

    static func isCountry(_ code: String) -> Bool {
        code.count == 2 && code.allSatisfy { $0.isASCII && $0.isUppercase } && Locale.Region.isoRegions.contains { $0.identifier == code }
    }

    static func validate(_ r: RemittanceRecord) throws {
        let recipient = r.recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !recipient.isEmpty else { throw TallyGlobalError.missingRecipient }
        guard recipient.count <= RemittanceRecord.maximumRecipientLength else { throw TallyGlobalError.recipientTooLong }
        guard isCountry(r.countryCode) else { throw TallyGlobalError.invalidCountry }
        guard isCurrency(r.sentCurrency), isCurrency(r.receivedCurrency) else { throw TallyGlobalError.invalidCurrency }
        guard r.sentMinorUnits > 0, r.sentMinorUnits <= CurrencyMath.maximumMinorUnits,
              r.receivedMinorUnits > 0, r.receivedMinorUnits <= CurrencyMath.maximumMinorUnits else { throw TallyGlobalError.invalidAmount }
        guard r.feeMinorUnits >= 0, r.feeMinorUnits <= CurrencyMath.maximumMinorUnits else { throw TallyGlobalError.invalidFee }
    }
}
