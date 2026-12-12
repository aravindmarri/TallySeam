import Foundation

// Tally Global (Momentum Phase 15). Pure calculations over the user's own records and the rates they typed in.
// Nothing is fetched, estimated or guessed: a total in one currency is shown only with the rates it used, and a
// currency without a rate is listed as missing rather than left out silently.

struct MoneyAmount: Hashable, Sendable {
    var currencyCode: String
    var minorUnits: Int64
}

/// Income and spending in one currency over a period, never converted.
struct CurrencyTotals: Equatable, Sendable, Identifiable {
    var currencyCode: String
    var incomeMinorUnits: Int64 = 0
    var expenseMinorUnits: Int64 = 0
    var transactionCount = 0

    var id: String { currencyCode }
    var netMinorUnits: Int64 { incomeMinorUnits.subtractingClamped(expenseMinorUnits) }
}

/// A rate the user entered, as used for one conversion. `inverted` when only the opposite pair was entered.
struct UsedRate: Equatable, Sendable {
    var fromCurrency: String
    var toCurrency: String
    var rate: Decimal
    var effectiveDate: Date
    var inverted: Bool
}

/// Totals in one currency, using the user's own rates.
struct ConvertedTotals: Equatable, Sendable {
    var targetCurrency: String
    var incomeMinorUnits: Int64 = 0
    var expenseMinorUnits: Int64 = 0
    var usedRates: [UsedRate] = []
    /// Currencies with records but no rate to `targetCurrency`. Their amounts are NOT in the totals.
    var missingCurrencies: [String] = []

    var netMinorUnits: Int64 { incomeMinorUnits.subtractingClamped(expenseMinorUnits) }
    var isComplete: Bool { missingCurrencies.isEmpty }
}

/// One transfer abroad with what can be worked out from the numbers the user entered.
struct RemittanceLine: Equatable, Sendable, Identifiable {
    var remittance: RemittanceRecord
    /// Received ÷ sent (fee not included), in major units. nil when it can't be worked out.
    var effectiveRate: Decimal?
    /// Fee ÷ sent × 100. nil when there's no fee.
    var feePercent: Decimal?
    /// The user's own rate for the same pair on that day, if they entered one.
    var yourRate: UsedRate?
    /// How much less arrived than the user's rate would give, as a percentage of it. Positive means less arrived.
    var shortfallPercent: Decimal?

    var id: UUID { remittance.id }
}

struct RemittanceGroup: Equatable, Sendable, Identifiable {
    /// A country code, or a recipient's name.
    var key: String
    var count = 0
    var sent: [MoneyAmount] = []
    var fees: [MoneyAmount] = []
    var received: [MoneyAmount] = []

    var id: String { key }
}

struct RemittanceReport: Equatable, Sendable {
    var lines: [RemittanceLine] = []
    var countries: [RemittanceGroup] = []
    var recipients: [RemittanceGroup] = []
    var totalSent: [MoneyAmount] = []
    var totalFees: [MoneyAmount] = []

    var isEmpty: Bool { lines.isEmpty }
}

enum TallyGlobalService {
    /// Income and spending for each currency used in `range`, largest spending first. Transfers and adjustments
    /// are left out, and refunds subtract, as everywhere else in the app.
    static func currencyTotals(records: [TransactionRecord], in range: DateRange, calendar: Calendar) -> [CurrencyTotals] {
        var byCode: [String: CurrencyTotals] = [:]
        for r in records where range.contains(r.reportingDate(in: calendar)) {
            guard r.transactionType == .income || r.transactionType == .expense else { continue }
            var t = byCode[r.currencyCode] ?? CurrencyTotals(currencyCode: r.currencyCode)
            t.transactionCount += 1
            let signed = r.clampedSignedMinorUnits
            if r.transactionType == .income {
                t.incomeMinorUnits = t.incomeMinorUnits.addingClamped(signed)
            } else {
                t.expenseMinorUnits = t.expenseMinorUnits.addingClamped(signed)
            }
            byCode[r.currencyCode] = t
        }
        return byCode.values.sorted {
            if $0.expenseMinorUnits != $1.expenseMinorUnits { return $0.expenseMinorUnits > $1.expenseMinorUnits }
            return $0.currencyCode < $1.currencyCode
        }
    }

    /// The user's latest rate from `from` to `to` that took effect by the end of `day`. When only the opposite pair
    /// was entered, its inverse is used and marked. nil when there is none: a rate is never assumed.
    static func rate(from: String, to: String, on day: Date, rates: [ExchangeRateRecord], calendar: Calendar) -> UsedRate? {
        guard from != to else { return nil }
        let end = calendar.dayRange(containing: day).end
        func latest(_ a: String, _ b: String) -> (ExchangeRateRecord, Decimal)? {
            rates.compactMap { r -> (ExchangeRateRecord, Decimal)? in
                guard r.fromCurrency == a, r.toCurrency == b, r.effectiveDate < end, let value = r.rate else { return nil }
                return (r, value)
            }
            .max { lhs, rhs in
                lhs.0.effectiveDate != rhs.0.effectiveDate ? lhs.0.effectiveDate < rhs.0.effectiveDate : lhs.0.createdAt < rhs.0.createdAt
            }
        }
        if let found = latest(from, to) {
            return UsedRate(fromCurrency: from, toCurrency: to, rate: found.1, effectiveDate: found.0.effectiveDate, inverted: false)
        }
        if let found = latest(to, from), found.1 > 0 {
            return UsedRate(fromCurrency: from, toCurrency: to, rate: 1 / found.1, effectiveDate: found.0.effectiveDate, inverted: true)
        }
        return nil
    }

    /// Converts minor units with a rate, rounding to the nearest minor unit of `to`, and clamping to the app's limit.
    static func convert(_ minor: Int64, from: String, to: String, rate: Decimal) -> Int64 {
        guard minor != 0, rate > 0 else { return 0 }
        let magnitude = Int64(clamping: minor.magnitude)
        let major = CurrencyMath.decimal(fromMinorUnits: magnitude, currencyCode: from)
        var scaled = major * rate * pow(Decimal(10), CurrencyMath.exponent(for: to))
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        let limit = Decimal(CurrencyMath.maximumMinorUnits)
        let value: Int64 = rounded >= limit ? CurrencyMath.maximumMinorUnits : NSDecimalNumber(decimal: rounded).int64Value
        return minor < 0 ? -value : value
    }

    /// Adds every currency's totals into `target` with the user's rates on `day`. A currency without a rate is listed
    /// in `missingCurrencies` and left out of the totals.
    static func converted(_ totals: [CurrencyTotals], to target: String, on day: Date, rates: [ExchangeRateRecord],
                          calendar: Calendar) -> ConvertedTotals {
        var result = ConvertedTotals(targetCurrency: target)
        for t in totals.sorted(by: { $0.currencyCode < $1.currencyCode }) {
            if t.currencyCode == target {
                result.incomeMinorUnits = result.incomeMinorUnits.addingClamped(t.incomeMinorUnits)
                result.expenseMinorUnits = result.expenseMinorUnits.addingClamped(t.expenseMinorUnits)
                continue
            }
            guard let used = rate(from: t.currencyCode, to: target, on: day, rates: rates, calendar: calendar) else {
                result.missingCurrencies.append(t.currencyCode)
                continue
            }
            result.usedRates.append(used)
            result.incomeMinorUnits = result.incomeMinorUnits.addingClamped(convert(t.incomeMinorUnits, from: t.currencyCode, to: target, rate: used.rate))
            result.expenseMinorUnits = result.expenseMinorUnits.addingClamped(convert(t.expenseMinorUnits, from: t.currencyCode, to: target, rate: used.rate))
        }
        return result
    }

    /// Received ÷ sent in major units, from the two amounts the user entered.
    static func effectiveRate(_ r: RemittanceRecord) -> Decimal? {
        guard r.sentMinorUnits > 0, r.receivedMinorUnits > 0 else { return nil }
        let sent = CurrencyMath.decimal(fromMinorUnits: r.sentMinorUnits, currencyCode: r.sentCurrency)
        let received = CurrencyMath.decimal(fromMinorUnits: r.receivedMinorUnits, currencyCode: r.receivedCurrency)
        guard sent > 0 else { return nil }
        return received / sent
    }

    static func feePercent(_ r: RemittanceRecord) -> Decimal? {
        guard r.feeMinorUnits > 0, r.sentMinorUnits > 0 else { return nil }
        return Decimal(r.feeMinorUnits) / Decimal(r.sentMinorUnits) * 100
    }

    static func line(_ r: RemittanceRecord, rates: [ExchangeRateRecord], calendar: Calendar) -> RemittanceLine {
        var line = RemittanceLine(remittance: r, effectiveRate: effectiveRate(r), feePercent: feePercent(r))
        if r.sentCurrency != r.receivedCurrency,
           let yours = rate(from: r.sentCurrency, to: r.receivedCurrency, on: r.date, rates: rates, calendar: calendar) {
            line.yourRate = yours
            if let effective = line.effectiveRate, yours.rate > 0 {
                line.shortfallPercent = (yours.rate - effective) / yours.rate * 100
            }
        }
        return line
    }

    /// Transfers abroad in `range` (all of them when nil), newest first, with totals by country and by recipient.
    /// Amounts are only ever added within the same currency.
    static func report(_ remittances: [RemittanceRecord], in range: DateRange?, rates: [ExchangeRateRecord],
                       calendar: Calendar) -> RemittanceReport {
        let picked = remittances.filter { range?.contains($0.date) ?? true }
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.createdAt > $1.createdAt }
        var report = RemittanceReport()
        report.lines = picked.map { line($0, rates: rates, calendar: calendar) }
        report.countries = groups(picked) { $0.countryCode }
        report.recipients = groups(picked) { $0.recipient.trimmingCharacters(in: .whitespacesAndNewlines) }
        report.totalSent = sum(picked.map { MoneyAmount(currencyCode: $0.sentCurrency, minorUnits: $0.sentMinorUnits) })
        report.totalFees = sum(picked.filter { $0.feeMinorUnits > 0 }.map { MoneyAmount(currencyCode: $0.sentCurrency, minorUnits: $0.feeMinorUnits) })
        return report
    }

    /// The country's name in the user's language, or the code itself.
    static func countryName(_ code: String, locale: Locale = .current) -> String {
        locale.localizedString(forRegionCode: code) ?? code
    }

    // MARK: Helpers

    private static func groups(_ items: [RemittanceRecord], key: (RemittanceRecord) -> String) -> [RemittanceGroup] {
        var byKey: [String: [RemittanceRecord]] = [:]
        var lowered: [String: String] = [:]
        for r in items {
            let k = key(r)
            // Recipients are grouped without regard to case ("Mom" and "mom" are one person); the first spelling is kept.
            let folded = k.lowercased()
            let display = lowered[folded] ?? k
            lowered[folded] = display
            byKey[display, default: []].append(r)
        }
        return byKey.map { k, rows in
            RemittanceGroup(key: k, count: rows.count,
                            sent: sum(rows.map { MoneyAmount(currencyCode: $0.sentCurrency, minorUnits: $0.sentMinorUnits) }),
                            fees: sum(rows.filter { $0.feeMinorUnits > 0 }.map { MoneyAmount(currencyCode: $0.sentCurrency, minorUnits: $0.feeMinorUnits) }),
                            received: sum(rows.map { MoneyAmount(currencyCode: $0.receivedCurrency, minorUnits: $0.receivedMinorUnits) }))
        }
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0.key < $1.key }
    }

    /// Sums amounts per currency, sorted by currency code.
    static func sum(_ amounts: [MoneyAmount]) -> [MoneyAmount] {
        var totals: [String: Int64] = [:]
        for a in amounts { totals[a.currencyCode] = (totals[a.currencyCode] ?? 0).addingClamped(a.minorUnits) }
        return totals.map { MoneyAmount(currencyCode: $0.key, minorUnits: $0.value) }.sorted { $0.currencyCode < $1.currencyCode }
    }
}
