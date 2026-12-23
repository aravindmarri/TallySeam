import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Update Price: only the price and its date change, everything that is worked out from the price follows, and nothing
/// else in the store moves. Synthetic data only.
@MainActor
final class InvestmentPriceUpdateTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private let us = Locale(identifier: "en_US")

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private struct Store {
        let persistence: PersistenceService
        let investments: InvestmentRepository
        @MainActor var context: ModelContext { persistence.context }
    }

    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        return Store(persistence: p, investments: InvestmentRepository(context: p.context))
    }

    /// 12 shares bought at $214.50, last priced at $248.10 on March 1.
    private func addFund(_ s: Store, ticker: String = "TOTL", currency: String = "USD", bought: Int64 = 21_450, now price: Int64 = 24_810,
                         shareMicros: Int64 = 12_000_000) throws -> Investment {
        try s.investments.add(ticker: ticker, name: "Total Market Fund", kind: .etf, shareMicros: shareMicros, purchasePriceMinorUnits: bought,
                              currentPriceMinorUnits: price, currencyCode: currency, now: at(3, 1))
    }

    private func holding(currency: String = "USD", bought: Int64 = 21_450, price: Int64 = 24_810, shareMicros: Int64 = 12_000_000) -> InvestmentHolding {
        InvestmentHolding(id: UUID(), ticker: "TOTL", name: "Total Market Fund", kind: .etf, shareMicros: shareMicros, purchasePriceMinorUnits: bought,
                          currentPriceMinorUnits: price, currencyCode: currency, priceUpdatedAt: at(3, 1))
    }

    private func fetch<T: PersistentModel>(_ type: T.Type, in s: Store) throws -> [T] { try s.context.fetch(FetchDescriptor<T>()) }

    // MARK: What is saved

    func testOnlyThePriceAndItsDateChange() throws {
        let s = try makeStore()
        let fund = try addFund(s), other = try addFund(s, ticker: "WRLD", currency: "EUR", bought: 8_920, now: 9_640)
        let before = fund.holding, untouched = other.holding, created = fund.createdAt
        try s.investments.updatePrice(fund, currentPriceMinorUnits: 25_500, now: at(3, 20))

        let saved = try XCTUnwrap(try fetch(Investment.self, in: s).first { $0.id == before.id })
        var expected = before
        expected.currentPriceMinorUnits = 25_500
        expected.priceUpdatedAt = at(3, 20)
        XCTAssertEqual(saved.holding, expected, "Shares, purchase price, name, type and currency are the ones there were.")
        XCTAssertEqual(saved.createdAt, created)
        XCTAssertEqual(InvestmentMath.valuation(saved.holding).investedMinorUnits, 257_400, "The cost is unchanged.")
        XCTAssertEqual(InvestmentMath.valuation(saved.holding).currentValueMinorUnits, 306_000)
        XCTAssertEqual(InvestmentMath.valuation(saved.holding).gainMinorUnits, 48_600)
        XCTAssertEqual(other.holding, untouched, "No other holding is touched.")
        XCTAssertFalse(s.context.hasChanges)
    }

    func testNoTransactionAndNoCheckInComesFromAPrice() throws {
        let s = try makeStore()
        let fund = try addFund(s)
        let february = try s.investments.recordSnapshot(month: 202602, currencyCode: "USD", cash: 10_000, bank: 500_000, investments: 280_000, creditCardDebt: 40_000,
                                                        now: at(2, 28))
        let march = try s.investments.recordSnapshot(month: 202603, currencyCode: "USD", cash: 12_000, bank: 510_000, investments: 297_720, creditCardDebt: 41_000,
                                                     now: at(3, 1))
        let paid = TransactionRecord(transactionDate: at(3, 2), createdAt: at(3, 2), updatedAt: at(3, 2), amountMinorUnits: 4_000, currencyCode: "USD", title: "Groceries",
                                     transactionType: .expense)
        s.context.insert(MoneyTransaction(record: paid))
        try s.context.save()
        let months = [february, march].map(\.balances)

        for price: Int64 in [25_500, 20_000, 0, 24_810] { try s.investments.updatePrice(fund, currentPriceMinorUnits: price, now: at(3, 20)) }

        XCTAssertEqual(try fetch(MoneyTransaction.self, in: s).map(\.record), [paid], "Neither a gain is income nor a loss an expense.")
        XCTAssertEqual(try fetch(TransactionClassification.self, in: s).count, 0)
        let after = try fetch(MonthlySnapshot.self, in: s).sorted { $0.month < $1.month }
        XCTAssertEqual(after.map(\.balances), months, "A recorded month keeps its balances and its day.")
        XCTAssertEqual(try fetch(Investment.self, in: s).count, 1)
    }

    func testTheSamePriceIsAConfirmationForToday() throws {
        let s = try makeStore()
        let fund = try addFund(s)
        try s.investments.updatePrice(fund, currentPriceMinorUnits: 24_810, now: at(3, 20))
        XCTAssertEqual(fund.currentPriceMinorUnits, 24_810)
        XCTAssertEqual(fund.priceUpdatedAt, at(3, 20), "The person said it is still right, so it isn't an old price any more.")
        // Editing other details without a new price says nothing about the price, so its date stays.
        try s.investments.update(fund, ticker: "TOTL", name: "Total Fund", kind: .etf, shareMicros: 12_000_000, purchasePriceMinorUnits: 21_450,
                                 currentPriceMinorUnits: 24_810, now: at(4, 2))
        XCTAssertEqual(fund.priceUpdatedAt, at(3, 20))
    }

    func testARefusedPriceLeavesTheHoldingAsItWas() throws {
        let s = try makeStore()
        let fund = try addFund(s)
        let before = fund.holding
        for price: Int64 in [-1, .min, CurrencyMath.maximumMinorUnits + 1, .max] {
            XCTAssertThrowsError(try s.investments.updatePrice(fund, currentPriceMinorUnits: price, now: at(3, 20))) {
                XCTAssertEqual($0 as? InvestmentError, .invalidPrice)
            }
            XCTAssertEqual(fund.holding, before)
            XCTAssertFalse(s.context.hasChanges, "Nothing waits for the next save.")
        }
        // The largest price that is taken can also be backed up and restored.
        try s.investments.updatePrice(fund, currentPriceMinorUnits: CurrencyMath.maximumMinorUnits, now: at(3, 20))
        let backup = try BackupInvestmentData.make(from: s.context)
        XCTAssertNoThrow(try backup.validate())
        XCTAssertEqual(backup.investments.first?.currentPriceMinorUnits, CurrencyMath.maximumMinorUnits)
    }

    // MARK: What follows from the price

    func testThePortfolioAndTodaysNetWorthFollowAndPastMonthsDoNot() throws {
        let s = try makeStore()
        let fund = try addFund(s)
        _ = try addFund(s, ticker: "WRLD", currency: "EUR", bought: 8_920, now: 9_640)
        for (month, invested) in [(202601, Int64(250_000)), (202602, 280_000)] {
            _ = try s.investments.recordSnapshot(month: month, currencyCode: "USD", cash: 10_000, bank: 500_000, investments: invested, creditCardDebt: 40_000,
                                                 now: at(month % 100, 28))
        }
        func overview() throws -> NetWorthOverview {
            NetWorthOverview.make(snapshots: try fetch(MonthlySnapshot.self, in: s).map(\.balances), holdings: try fetch(Investment.self, in: s).map(\.holding),
                                  ledger: .empty, currencyCode: "USD", now: at(3, 20), calendar: calendar)
        }
        let before = try overview()
        XCTAssertEqual(before.netWorthMinorUnits, 10_000 + 500_000 + 297_720 - 40_000)
        try s.investments.updatePrice(fund, currentPriceMinorUnits: 25_500, now: at(3, 20))
        let after = try overview()
        XCTAssertEqual(after.netWorthMinorUnits - before.netWorthMinorUnits, 12 * 690, "Twelve shares, $6.90 more each. The euro fund isn't added to dollars.")
        XCTAssertEqual(after.history, before.history)
        let portfolio = InvestmentMath.portfolio(try fetch(Investment.self, in: s).map(\.holding), currencyCode: "USD")
        XCTAssertEqual(portfolio, InvestmentValuation(investedMinorUnits: 257_400, currentValueMinorUnits: 306_000))
    }

    func testATradeEnteredLateKeepsThePriceTypedSince() throws {
        let s = try makeStore()
        let fund = try addFund(s)
        try s.investments.updatePrice(fund, currentPriceMinorUnits: 25_500, now: at(3, 20))
        let trade = InvestmentTrade(side: .buy, ticker: "TOTL", quantityMicros: 1_000_000, priceMinorUnits: 24_000, currencyCode: "USD")
        let after = try XCTUnwrap(try s.investments.recordTrade(trade, holding: fund, name: "", kind: .etf, now: at(3, 10), calendar: calendar))
        XCTAssertEqual(after.currentPriceMinorUnits, 25_500)
        XCTAssertEqual(after.priceUpdatedAt, at(3, 20))
    }

    // MARK: The preview

    func testThePreviewIsWhatSavingGives() throws {
        let s = try makeStore()
        let fund = try addFund(s, shareMicros: 3_333_333)
        for text in ["255.00", "255", "0", "0.01", "1,234.56", "198.7"] {
            let preview = try XCTUnwrap(PriceEntry.read(text, for: fund.holding, locale: us).preview, text)
            let old = InvestmentMath.valuation(fund.holding)
            XCTAssertEqual(preview.before, old)
            try s.investments.updatePrice(fund, currentPriceMinorUnits: preview.newPriceMinorUnits, now: at(3, 20))
            XCTAssertEqual(InvestmentMath.valuation(fund.holding), preview.after, text)
            XCTAssertEqual(preview.changeMinorUnits, preview.after.currentValueMinorUnits - old.currentValueMinorUnits)
            XCTAssertEqual(preview.after.investedMinorUnits, old.investedMinorUnits)
        }
    }

    func testAGainALossAndNeither() throws {
        func gain(_ text: String) throws -> InvestmentValuation { try XCTUnwrap(PriceEntry.read(text, for: holding(), locale: us).preview).after }
        XCTAssertEqual(try gain("255.00").gainMinorUnits, 48_600)
        XCTAssertEqual(try gain("200.00").gainMinorUnits, -17_400)
        XCTAssertEqual(try gain("214.50").gainMinorUnits, 0)
        XCTAssertEqual(try gain("0").gainMinorUnits, -257_400, "A holding can be worth nothing.")
        // Shares that cost nothing have no percentage to show.
        let free = try XCTUnwrap(PriceEntry.read("10", for: holding(bought: 0), locale: us).preview)
        XCTAssertEqual(free.after.gainMinorUnits, 12_000)
        XCTAssertNil(free.after.gainFraction)
    }

    func testWhatIsNotAPriceIsRefusedWithTheReason() {
        XCTAssertEqual(PriceEntry.read("", for: holding(), locale: us), .empty)
        XCTAssertEqual(PriceEntry.read("   ", for: holding(), locale: us), .empty)
        for text in ["-5", "−5.00", "abc", "12.3456", "1e5", "(5.00)", "12.345", ".", "100000000000000"] {
            XCTAssertEqual(PriceEntry.read(text, for: holding(), locale: us), .invalid("Enter a price of zero or more, with up to 2 decimals."), text)
        }
        XCTAssertEqual(PriceEntry.read("150.5", for: holding(currency: "JPY"), locale: us), .invalid("Enter a price of zero or more, without decimals."))
        XCTAssertEqual(PriceEntry.read("1.2345", for: holding(currency: "KWD"), locale: us), .invalid("Enter a price of zero or more, with up to 3 decimals."))
    }

    func testEachCurrencyKeepsItsOwnDecimals() {
        XCTAssertEqual(PriceEntry.read("15000", for: holding(currency: "JPY"), locale: us).preview?.newPriceMinorUnits, 15_000)
        XCTAssertEqual(PriceEntry.read("1.234", for: holding(currency: "KWD"), locale: us).preview?.newPriceMinorUnits, 1_234)
        XCTAssertEqual(PriceEntry.read("96,40", for: holding(currency: "EUR"), locale: Locale(identifier: "de_DE")).preview?.newPriceMinorUnits, 9_640)
    }

    func testTheSamePriceAndASlippedDecimalPointArePointedOut() throws {
        func preview(_ text: String) throws -> PriceUpdatePreview { try XCTUnwrap(PriceEntry.read(text, for: holding(), locale: us).preview) }
        XCTAssertTrue(try preview("248.10").isSamePrice)
        XCTAssertFalse(try preview("248.11").isSamePrice)
        XCTAssertEqual(try preview("248.10").changeMinorUnits, 0)
        XCTAssertTrue(try preview("2481.00").isFarFromLastPrice)
        XCTAssertTrue(try preview("24.81").isFarFromLastPrice)
        XCTAssertFalse(try preview("300.00").isFarFromLastPrice)
        XCTAssertFalse(try preview("124.05").isFarFromLastPrice)
        XCTAssertFalse(try preview("0").isFarFromLastPrice, "A worthless holding isn't a slip.")
        XCTAssertFalse(try XCTUnwrap(PriceEntry.read("10", for: holding(price: 0), locale: us).preview).isFarFromLastPrice)
    }

    func testTheSamePriceButtonFillsInTheStoredPriceExactly() {
        for (currency, price) in [("USD", Int64(24_810)), ("JPY", 15_000), ("KWD", 1_234), ("EUR", 0), ("USD", CurrencyMath.maximumMinorUnits)] {
            let h = holding(currency: currency, price: price)
            let text = TransactionDraft.editableAmount(price, currencyCode: currency)
            XCTAssertEqual(PriceEntry.read(text, for: h, locale: us).preview?.newPriceMinorUnits, price, "\(currency) \(text)")
        }
    }
}
