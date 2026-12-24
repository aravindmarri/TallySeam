import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Tally Global (Momentum Phase 15): per-currency totals, the user's own rates, conversion, transfers abroad,
/// storage, backup and Delete All. Synthetic data only.
@MainActor
final class TallyGlobalTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var folders: [URL] = []

    override func tearDown() {
        for url in folders { try? FileManager.default.removeItem(at: url) }
        folders = []
        super.tearDown()
    }

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, year: Int = 2027) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private var now: Date { at(3, 10, 15) }

    private func rate(_ from: String, _ to: String, _ text: String, _ date: Date, created: Date? = nil) -> ExchangeRateRecord {
        ExchangeRateRecord(fromCurrency: from, toCurrency: to, rateText: text, effectiveDate: date, createdAt: created ?? date)
    }

    private func record(_ amount: Int64, _ date: Date, _ type: TransactionType = .expense, currency: String = "USD",
                        refund: Bool = false) -> TransactionRecord {
        TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: currency, title: "Synthetic", transactionType: type,
                          isRefund: refund)
    }

    private func sent(_ recipient: String = "Synthetic family", country: String = "IN", sent: Int64 = 50_000, currency: String = "USD",
                      fee: Int64 = 0, received: Int64 = 4_100_000, receivedCurrency: String = "INR", date: Date? = nil) -> RemittanceRecord {
        RemittanceRecord(date: date ?? at(3, 1), recipient: recipient, countryCode: country, sentMinorUnits: sent, sentCurrency: currency,
                         feeMinorUnits: fee, receivedMinorUnits: received, receivedCurrency: receivedCurrency, createdAt: date ?? at(3, 1))
    }

    private func entry(fee: Int64 = 499, expenses: Bool = true, category: UUID? = nil) -> RemittanceEntry {
        RemittanceEntry(date: at(3, 2), recipient: "  Synthetic family ", countryCode: "IN", sentMinorUnits: 50_000, sentCurrency: "USD",
                        feeMinorUnits: fee, receivedMinorUnits: 4_100_000, receivedCurrency: "INR", recordExpenses: expenses, categoryId: category)
    }

    // MARK: Rates

    func testRatesAreReadExactlyAndOnlyAsPlainDecimals() {
        XCTAssertEqual(ExchangeRateRules.parseRate("83.25"), Decimal(string: "83.25", locale: Locale(identifier: "en_US_POSIX")))
        XCTAssertEqual(ExchangeRateRules.parseRate(" 0.0123 "), Decimal(string: "0.0123", locale: Locale(identifier: "en_US_POSIX")))
        XCTAssertEqual(ExchangeRateRules.parseRate("150"), 150)
        // Digits of another script are read since 2.4.1, but never a mixture of two.
        XCTAssertEqual(ExchangeRateRules.parseRate("１.５"), Decimal(string: "1.5", locale: Locale(identifier: "en_US_POSIX")))
        for bad in ["", "0", "0.000", "-1", "1,5", "1.2.3", ".5", "5.", "abc", "1e3", "1.５", "1234567890123", "1.12345678901"] {
            XCTAssertNil(ExchangeRateRules.parseRate(bad), bad)
        }
    }

    func testTheLatestRateByThatDayIsUsedAndNeverAGuess() throws {
        let rates = [rate("EUR", "USD", "1.05", at(1, 1)), rate("EUR", "USD", "1.10", at(3, 1)), rate("EUR", "USD", "1.20", at(4, 1))]
        XCTAssertEqual(TallyGlobalService.rate(from: "EUR", to: "USD", on: at(3, 5), rates: rates, calendar: calendar)?.rate, Decimal(string: "1.10"))
        XCTAssertEqual(TallyGlobalService.rate(from: "EUR", to: "USD", on: at(2, 1), rates: rates, calendar: calendar)?.rate, Decimal(string: "1.05"))
        // A rate dated later the same day counts for that day.
        XCTAssertEqual(TallyGlobalService.rate(from: "EUR", to: "USD", on: at(4, 1, 0), rates: rates, calendar: calendar)?.rate, Decimal(string: "1.20"))
        XCTAssertNil(TallyGlobalService.rate(from: "EUR", to: "USD", on: at(12, 31, year: 2026), rates: rates, calendar: calendar),
                     "no rate before the first one entered")
        XCTAssertNil(TallyGlobalService.rate(from: "GBP", to: "USD", on: now, rates: rates, calendar: calendar))
        XCTAssertNil(TallyGlobalService.rate(from: "USD", to: "USD", on: now, rates: rates, calendar: calendar))
        // Same date: the one entered last wins.
        let tie = [rate("EUR", "USD", "1.01", at(3, 1), created: at(3, 1, 8)), rate("EUR", "USD", "1.02", at(3, 1), created: at(3, 1, 9))]
        XCTAssertEqual(TallyGlobalService.rate(from: "EUR", to: "USD", on: now, rates: tie, calendar: calendar)?.rate, Decimal(string: "1.02"))
    }

    func testTheOppositeRateIsInvertedAndMarked() throws {
        let used = try XCTUnwrap(TallyGlobalService.rate(from: "USD", to: "EUR", on: now, rates: [rate("EUR", "USD", "1.25", at(3, 1))],
                                                         calendar: calendar))
        XCTAssertTrue(used.inverted)
        XCTAssertEqual(used.rate, Decimal(string: "0.8"))
        XCTAssertEqual(used.fromCurrency, "USD")
    }

    func testConversionRoundsToTheTargetCurrencysMinorUnits() {
        XCTAssertEqual(TallyGlobalService.convert(10_000, from: "USD", to: "INR", rate: Decimal(string: "83.255")!), 832_550)
        XCTAssertEqual(TallyGlobalService.convert(1_000, from: "USD", to: "JPY", rate: Decimal(string: "151.678")!), 1_517, "rounded to whole yen")
        XCTAssertEqual(TallyGlobalService.convert(1_500, from: "JPY", to: "USD", rate: Decimal(string: "0.0066")!), 990)
        XCTAssertEqual(TallyGlobalService.convert(-10_000, from: "USD", to: "EUR", rate: Decimal(string: "0.9")!), -9_000)
        XCTAssertEqual(TallyGlobalService.convert(0, from: "USD", to: "EUR", rate: 2), 0)
        XCTAssertEqual(TallyGlobalService.convert(CurrencyMath.maximumMinorUnits, from: "USD", to: "EUR", rate: 1_000_000),
                       CurrencyMath.maximumMinorUnits, "clamped to the app's limit")
        XCTAssertEqual(TallyGlobalService.convert(Int64.min, from: "USD", to: "EUR", rate: 1_000_000), -CurrencyMath.maximumMinorUnits)
    }

    // MARK: Totals

    func testEachCurrencyIsTotalledOnItsOwn() {
        let records = [
            record(10_000, at(3, 1)), record(2_000, at(3, 2), refund: true), record(500_000, at(3, 3), .income),
            record(4_000, at(3, 4), currency: "EUR"), record(9_999, at(3, 4), .transfer, currency: "EUR"),
            record(7_000, at(2, 28)), // last month
        ]
        let totals = TallyGlobalService.currencyTotals(records: records, in: calendar.monthRange(containing: now), calendar: calendar)
        XCTAssertEqual(totals.map(\.currencyCode), ["USD", "EUR"], "largest spending first")
        XCTAssertEqual(totals[0].expenseMinorUnits, 8_000, "refunds subtract")
        XCTAssertEqual(totals[0].incomeMinorUnits, 500_000)
        XCTAssertEqual(totals[0].netMinorUnits, 492_000)
        XCTAssertEqual(totals[1].expenseMinorUnits, 4_000, "transfers are left out")
        XCTAssertEqual(totals[1].transactionCount, 1)
    }

    func testConvertedTotalsNameTheRatesAndAnyMissingCurrency() {
        let totals = [
            CurrencyTotals(currencyCode: "USD", incomeMinorUnits: 100_000, expenseMinorUnits: 50_000, transactionCount: 2),
            CurrencyTotals(currencyCode: "EUR", incomeMinorUnits: 0, expenseMinorUnits: 10_000, transactionCount: 1),
            CurrencyTotals(currencyCode: "GBP", incomeMinorUnits: 0, expenseMinorUnits: 3_000, transactionCount: 1),
        ]
        let c = TallyGlobalService.converted(totals, to: "USD", on: now, rates: [rate("EUR", "USD", "1.10", at(3, 1))], calendar: calendar)
        XCTAssertEqual(c.incomeMinorUnits, 100_000)
        XCTAssertEqual(c.expenseMinorUnits, 61_000, "GBP is left out, never guessed")
        XCTAssertEqual(c.missingCurrencies, ["GBP"])
        XCTAssertFalse(c.isComplete)
        XCTAssertEqual(c.usedRates.map(\.fromCurrency), ["EUR"])
        XCTAssertEqual(c.netMinorUnits, 39_000)
    }

    // MARK: Money sent

    func testWhatArrivedGivesTheRateAndTheShortfall() throws {
        let r = sent(fee: 500)
        let line = TallyGlobalService.line(r, rates: [rate("USD", "INR", "83.00", at(2, 1))], calendar: calendar)
        XCTAssertEqual(line.effectiveRate, 82)
        XCTAssertEqual(line.feePercent, 1)
        XCTAssertEqual(line.yourRate?.rate, 83)
        let shortfall = try XCTUnwrap(line.shortfallPercent)
        XCTAssertEqual(NSDecimalNumber(decimal: shortfall).doubleValue, 1.2048, accuracy: 0.0001)
        // Same currency: no rate to compare.
        let local = TallyGlobalService.line(sent(received: 50_000, receivedCurrency: "USD"), rates: [], calendar: calendar)
        XCTAssertEqual(local.effectiveRate, 1)
        XCTAssertNil(local.yourRate)
        XCTAssertNil(local.feePercent)
        // Yen to dollars uses each currency's own minor units.
        let yen = TallyGlobalService.effectiveRate(sent(sent: 10_000, currency: "JPY", received: 6_600, receivedCurrency: "USD"))
        XCTAssertEqual(yen, Decimal(string: "0.0066"))
    }

    func testTheReportGroupsByCountryAndPersonWithinEachCurrency() {
        let rows = [
            sent("Mom", fee: 300, date: at(3, 1)), sent("mom", sent: 20_000, received: 1_650_000, date: at(3, 5)),
            sent("Brother", country: "PH", sent: 10_000, received: 560_000, receivedCurrency: "PHP", date: at(3, 7)),
            sent("Mom", sent: 30_000, currency: "EUR", fee: 200, date: at(3, 8)),
            sent("Mom", date: at(1, 5)), // outside the month
        ]
        let report = TallyGlobalService.report(rows, in: calendar.monthRange(containing: now), rates: [], calendar: calendar)
        XCTAssertEqual(report.lines.count, 4)
        XCTAssertEqual(report.lines.first?.remittance.date, at(3, 8), "newest first")
        XCTAssertEqual(report.totalSent, [MoneyAmount(currencyCode: "EUR", minorUnits: 30_000), MoneyAmount(currencyCode: "USD", minorUnits: 80_000)])
        XCTAssertEqual(report.totalFees, [MoneyAmount(currencyCode: "EUR", minorUnits: 200), MoneyAmount(currencyCode: "USD", minorUnits: 300)])
        XCTAssertEqual(report.countries.map(\.key), ["IN", "PH"])
        XCTAssertEqual(report.countries.first?.count, 3)
        XCTAssertEqual(report.recipients.map(\.key), ["Mom", "Brother"], "names group regardless of case")
        XCTAssertEqual(report.recipients.first?.received, [MoneyAmount(currencyCode: "INR", minorUnits: 4_100_000 * 2 + 1_650_000)])
        XCTAssertEqual(TallyGlobalService.report(rows, in: nil, rates: [], calendar: calendar).lines.count, 5)
    }

    func testRemittancesAreChecked() {
        let bad: [(RemittanceRecord, TallyGlobalError)] = [
            (sent(" "), .missingRecipient), (sent(String(repeating: "x", count: 41)), .recipientTooLong), (sent(country: "QQ"), .invalidCountry),
            (sent(country: "in"), .invalidCountry), (sent(country: "001"), .invalidCountry), (sent(currency: "usd"), .invalidCurrency),
            (sent(sent: 0), .invalidAmount), (sent(received: -1), .invalidAmount), (sent(sent: CurrencyMath.maximumMinorUnits + 1), .invalidAmount),
            (sent(fee: -1), .invalidFee),
        ]
        for (r, expected) in bad {
            XCTAssertThrowsError(try ExchangeRateRules.validate(r)) { XCTAssertEqual($0 as? TallyGlobalError, expected) }
        }
        XCTAssertNoThrow(try ExchangeRateRules.validate(sent()))
    }

    // MARK: Storage

    private struct Store {
        let persistence: PersistenceService
        let global: TallyGlobalRepository
        let backup: BackupService
        @MainActor var context: ModelContext { persistence.context }
    }

    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        let folder = FileManager.default.temporaryDirectory.appending(path: "GlobalReceipts-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        return Store(persistence: p, global: TallyGlobalRepository(context: p.context),
                     backup: BackupService(context: p.context, storage: ReceiptStorageService(rootURL: folder)))
    }

    func testSavingRatesChecksThemAndKeepsWhenTheyWereMade() throws {
        let s = try makeStore()
        let saved = try s.global.saveRate(rate("eur", "usd", " 1.10 ", at(3, 1)), now: at(3, 2))
        XCTAssertEqual(saved.fromCurrency, "EUR")
        XCTAssertEqual(saved.rateText, "1.10")
        XCTAssertEqual(saved.createdAt, at(3, 2))
        var edited = saved
        edited.rateText = "1.12"
        edited.createdAt = at(3, 9)
        try s.global.saveRate(edited, now: at(3, 5))
        XCTAssertEqual(try s.global.rates().map(\.rateText), ["1.12"])
        XCTAssertEqual(try s.global.rates().first?.createdAt, at(3, 2))
        for (candidate, expected) in [(rate("EUR", "EUR", "1", now), TallyGlobalError.sameCurrency), (rate("EUR", "USD", "0", now), .invalidRate),
                                      (rate("EURO", "USD", "1", now), .invalidCurrency)] {
            XCTAssertThrowsError(try s.global.saveRate(candidate, now: now)) { XCTAssertEqual($0 as? TallyGlobalError, expected) }
        }
        try s.global.deleteRate(id: saved.id)
        XCTAssertTrue(try s.global.rates().isEmpty)
        XCTAssertThrowsError(try s.global.deleteRate(id: saved.id)) { XCTAssertEqual($0 as? TallyGlobalError, .notFound) }
    }

    func testRecordingMoneySentSavesTheExpensesTogether() throws {
        let s = try makeStore()
        try s.persistence.seedDefaultsIfNeeded()
        let category = try XCTUnwrap(try s.context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.kind == .expense })
        let kinds = Dictionary(uniqueKeysWithValues: try s.context.fetch(FetchDescriptor<SpendingCategory>()).map { ($0.id, $0.kind) })
        let r = try s.global.record(entry(category: category.id), categoryKinds: kinds, now: now, calendar: calendar)
        XCTAssertEqual(r.recipient, "Synthetic family")
        let transactions = try s.context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record)
        XCTAssertEqual(transactions.count, 2)
        let main = try XCTUnwrap(transactions.first { $0.id == r.transactionId })
        let fee = try XCTUnwrap(transactions.first { $0.id == r.feeTransactionId })
        XCTAssertEqual(main.amountMinorUnits, 50_000)
        XCTAssertEqual(main.transactionType, .expense)
        XCTAssertEqual(main.currencyCode, "USD")
        XCTAssertEqual(main.categoryId, category.id)
        XCTAssertEqual(main.title, "Money sent to Synthetic family")
        XCTAssertEqual(main.transactionDate, at(3, 2))
        XCTAssertEqual(fee.amountMinorUnits, 499)
        XCTAssertEqual(fee.title, "Transfer fee")
        XCTAssertEqual(try s.global.remittances(), [r])
    }

    func testMoneySentCanBeNotedWithoutExpensesAndWithoutAFee() throws {
        let s = try makeStore()
        let noted = try s.global.record(entry(expenses: false), categoryKinds: [:], now: now, calendar: calendar)
        XCTAssertNil(noted.transactionId)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0)
        let noFee = try s.global.record(entry(fee: 0), categoryKinds: [:], now: now, calendar: calendar)
        XCTAssertNotNil(noFee.transactionId)
        XCTAssertNil(noFee.feeTransactionId)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 1)
    }

    func testAnInvalidTransferSavesNothing() throws {
        let s = try makeStore()
        try s.persistence.seedDefaultsIfNeeded()
        var e = entry()
        e.countryCode = "QQ"
        XCTAssertThrowsError(try s.global.record(e, categoryKinds: [:], now: now, calendar: calendar))
        let income = try XCTUnwrap(try s.context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.kind == .income })
        let kinds = Dictionary(uniqueKeysWithValues: try s.context.fetch(FetchDescriptor<SpendingCategory>()).map { ($0.id, $0.kind) })
        XCTAssertThrowsError(try s.global.record(entry(category: income.id), categoryKinds: kinds, now: now, calendar: calendar),
                             "an income category can't hold an expense")
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<Remittance>()), 0)
    }

    func testDeletingATransferCanKeepOrRemoveItsExpenses() throws {
        let s = try makeStore()
        let keep = try s.global.record(entry(), categoryKinds: [:], now: now, calendar: calendar)
        try s.global.deleteRemittance(id: keep.id, alsoDeleteExpenses: false)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 2)
        let remove = try s.global.record(entry(), categoryKinds: [:], now: now, calendar: calendar)
        // One of its expenses was already deleted by hand: the rest still goes.
        try TransactionRepository(context: s.context).delete(id: try XCTUnwrap(remove.feeTransactionId))
        try s.global.deleteRemittance(id: remove.id, alsoDeleteExpenses: true)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 2, "only the first transfer's expenses are left")
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<Remittance>()), 0)
        XCTAssertThrowsError(try s.global.deleteRemittance(id: remove.id, alsoDeleteExpenses: true)) {
            XCTAssertEqual($0 as? TallyGlobalError, .notFound)
        }
    }

    // MARK: Backup and Delete All

    func testRatesAndTransfersRoundTripThroughABackupOnce() throws {
        let source = try makeStore()
        try source.global.saveRate(rate("USD", "INR", "83.2512", at(3, 1)), now: now)
        let r = try source.global.record(entry(), categoryKinds: [:], now: now, calendar: calendar)
        let data = try BackupService.encode(try source.backup.makePayload(now: now))

        let target = try makeStore()
        let summary = try target.backup.restore(try BackupService.decode(data))
        XCTAssertEqual(summary.exchangeRatesAdded, 1)
        XCTAssertEqual(summary.remittancesAdded, 1)
        XCTAssertEqual(try target.global.rates(), try source.global.rates())
        XCTAssertEqual(try target.global.remittances(), [r])
        XCTAssertEqual(Set(try target.context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.id)),
                       Set([r.transactionId, r.feeTransactionId].compactMap { $0 }), "the expenses come back with the transactions")
        let again = try target.backup.restore(try BackupService.decode(data))
        XCTAssertEqual(again.exchangeRatesAdded, 0)
        XCTAssertEqual(again.remittancesAdded, 0)
        XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 2)
    }

    func testHostileGlobalSectionsAreRefusedWhole() throws {
        let good = rate("USD", "INR", "83", at(3, 1))
        let bad: [BackupGlobalData] = [
            BackupGlobalData(rates: [good, good]),
            BackupGlobalData(rates: [rate("USD", "INR", "-1", at(3, 1))]),
            BackupGlobalData(rates: [rate("USD", "USD", "1", at(3, 1))]),
            BackupGlobalData(remittances: [sent(country: "QQ")]),
            BackupGlobalData(remittances: [sent(sent: -5)]),
            BackupGlobalData(rates: (0...ExchangeRateRecord.maximumRates).map { _ in good }),
        ]
        for section in bad {
            XCTAssertThrowsError(try section.validate())
            let target = try makeStore()
            var payload = try target.backup.makePayload(now: now)
            payload.global = section
            XCTAssertThrowsError(try target.backup.restore(payload))
            XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<ExchangeRate>()), 0)
            XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<Remittance>()), 0)
        }
    }

    func testABackupWithoutRatesOrTransfersHasNoGlobalKey() throws {
        let s = try makeStore()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try BackupService.encode(try s.backup.makePayload(now: now))) as? [String: Any])
        XCTAssertNil(object["global"])
    }

    func testDeleteAllRemovesRatesAndTransfers() throws {
        let s = try makeStore()
        try s.global.saveRate(rate("USD", "INR", "83", at(3, 1)), now: now)
        try s.global.record(entry(), categoryKinds: [:], now: now, calendar: calendar)
        _ = try s.backup.deleteAllData()
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<ExchangeRate>()), 0)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<Remittance>()), 0)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0)
    }

    // MARK: Performance

    func testTotalsAndReportsStayQuickAtScale() {
        for count in [1_000, 10_000, 50_000] {
            let records = (0..<count).map { i in
                record(Int64(100 + i % 9_000), at(1 + i % 3, 1 + i % 28), i % 7 == 0 ? .income : .expense,
                       currency: ["USD", "EUR", "INR", "JPY"][i % 4])
            }
            let transfers = (0..<min(count, RemittanceRecord.maximumRemittances)).map { i in
                sent(i % 2 == 0 ? "Mom" : "Brother", country: i % 3 == 0 ? "PH" : "IN", sent: Int64(1_000 + i), date: at(1 + i % 3, 1 + i % 28))
            }
            let rates = [rate("EUR", "USD", "1.1", at(1, 1)), rate("USD", "INR", "83", at(1, 1)), rate("USD", "JPY", "150", at(1, 1))]
            let start = Date()
            let totals = TallyGlobalService.currencyTotals(records: records, in: DateRange(start: at(1, 1, 0), end: at(4, 1, 0)), calendar: calendar)
            let converted = TallyGlobalService.converted(totals, to: "USD", on: now, rates: rates, calendar: calendar)
            let report = TallyGlobalService.report(transfers, in: nil, rates: rates, calendar: calendar)
            let seconds = Date().timeIntervalSince(start)
            print("PERF tallyGlobal records=\(count) seconds=\(String(format: "%.3f", seconds))")
            XCTAssertEqual(totals.count, 4)
            XCTAssertTrue(converted.isComplete)
            XCTAssertEqual(report.lines.count, transfers.count)
            XCTAssertLessThan(seconds, 30)
        }
    }
}
