import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Investments and savings in reports and holdings: contributions appear in the cash flow, a backdated trade keeps a
/// newer valuation, and a price typed for one currency is never read in another. Synthetic data only.
@MainActor
final class InvestmentIntegrityTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    private func transfer(_ amount: Int64, _ date: Date, from: UUID, to: UUID) -> TransactionRecord {
        TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: "USD", title: "Move", transactionType: .transfer,
                          paymentMethodId: from, transferDestinationPaymentMethodId: to)
    }

    // MARK: 10. Cash flow

    func testInvestmentAndSavingsContributionsAppearInTheCashFlow() {
        let checking = UUID(), brokerage = UUID(), savings = UUID(), card = UUID()
        let groceries = TransactionRecord(transactionDate: at(3, 2), amountMinorUnits: 40_000, currencyCode: "USD", title: "Groceries",
                                          transactionType: .expense)
        let salary = TransactionRecord(transactionDate: at(3, 1), amountMinorUnits: 300_000, currencyCode: "USD", title: "Salary",
                                       transactionType: .income)
        let invest = transfer(50_000, at(3, 5), from: checking, to: brokerage)
        let save = transfer(20_000, at(3, 6), from: checking, to: savings)
        let back = transfer(7_500, at(3, 20), from: brokerage, to: checking)
        let ownMove = transfer(9_999, at(3, 21), from: checking, to: card)
        var ledger = LiabilityLedger()
        ledger.classifications = [
            TransactionClassificationRecord(transactionId: invest.id, purpose: .investmentContribution, confirmedAt: at(3, 5)),
            TransactionClassificationRecord(transactionId: save.id, purpose: .savingsContribution, confirmedAt: at(3, 6)),
            TransactionClassificationRecord(transactionId: back.id, purpose: .investmentWithdrawal, confirmedAt: at(3, 20)),
            TransactionClassificationRecord(transactionId: ownMove.id, purpose: .internalTransfer, confirmedAt: at(3, 21)),
        ]
        let march = DateRange(start: at(3, 1, 0), end: at(4, 1, 0))
        let flow = LedgerReporting.cashFlow([groceries, salary, invest, save, back, ownMove], ledger: ledger, in: march,
                                            currencyCode: "USD", calendar: calendar)
        // Before: contributions recorded as transfers were skipped, so the report said nothing was invested or saved.
        XCTAssertEqual(flow.movedOrLentMinorUnits, 70_000)
        XCTAssertEqual(flow.cashOutMinorUnits, 110_000, "groceries plus the money moved to investments and savings")
        XCTAssertEqual(flow.spendingMinorUnits, 40_000, "a contribution is never spending")
        XCTAssertEqual(flow.otherNotSpendingMinorUnits, 0)
        XCTAssertEqual(flow.cashInMinorUnits, 307_500)
        XCTAssertEqual(flow.incomeMinorUnits, 300_000, "money taken out of an investment account is not income")
        XCTAssertTrue(flow.hasDetail)
        XCTAssertEqual(flow.spendingMinorUnits + flow.debtPrincipalMinorUnits + flow.movedOrLentMinorUnits + flow.otherNotSpendingMinorUnits,
                       flow.cashOutMinorUnits, "every unit of cash out is in exactly one line")
        // Spending and income totals are unchanged by any of the transfers.
        let counted = FinanceCalculationService(calendar: calendar)
            .summary(of: LedgerReporting.reportingRecords([groceries, salary, invest, save, back, ownMove], ledger: ledger), in: march, currencyCode: "USD")
        XCTAssertEqual(counted.expenseMinorUnits, 40_000)
        XCTAssertEqual(counted.incomeMinorUnits, 300_000)
    }

    // MARK: 11. Backdated trades

    func testABackdatedTradeKeepsTheNewerValuationTypedByHand() throws {
        let p = try PersistenceService(inMemory: true)
        let repo = InvestmentRepository(context: p.context)
        let fund = try repo.add(ticker: "SYNF", name: "Synthetic Fund", kind: .etf, shareMicros: 10_000_000, purchasePriceMinorUnits: 10_000,
                                currentPriceMinorUnits: 10_000, currencyCode: "USD", now: at(3, 1))
        try repo.updatePrice(fund, currentPriceMinorUnits: 13_000, now: at(3, 20))
        // A purchase made on March 10 is entered late, after the March 20 valuation.
        let trade = InvestmentTrade(side: .buy, ticker: "SYNF", quantityMicros: 5_000_000, priceMinorUnits: 11_000, currencyCode: "USD")
        let after = try XCTUnwrap(try repo.recordTrade(trade, holding: fund, name: "", kind: .etf, now: at(3, 10), calendar: calendar))
        XCTAssertEqual(after.shareMicros, 15_000_000, "the shares still change")
        XCTAssertEqual(after.purchasePriceMinorUnits, 10_333, "and the average cost")
        // Before: the March 10 price replaced the newer March 20 valuation.
        XCTAssertEqual(after.currentPriceMinorUnits, 13_000)
        XCTAssertEqual(after.priceUpdatedAt, at(3, 20))

        // A trade on or after the valuation's day still updates the price.
        let later = InvestmentTrade(side: .buy, ticker: "SYNF", quantityMicros: 1_000_000, priceMinorUnits: 14_000, currencyCode: "USD")
        let latest = try XCTUnwrap(try repo.recordTrade(later, holding: after, name: "", kind: .etf, now: at(3, 25), calendar: calendar))
        XCTAssertEqual(latest.currentPriceMinorUnits, 14_000)
        XCTAssertEqual(latest.priceUpdatedAt, at(3, 25))
    }

    func testTheSameDayCountsAsRecent() {
        XCTAssertTrue(InvestmentRepository.tradeUpdatesPrice(tradeDate: at(3, 20, 9), priceUpdatedAt: at(3, 20, 18), calendar: calendar))
        XCTAssertFalse(InvestmentRepository.tradeUpdatesPrice(tradeDate: at(3, 19, 23), priceUpdatedAt: at(3, 20, 1), calendar: calendar))
    }

    // MARK: 12. Currency of typed prices

    func testAPriceTypedForOneCurrencyIsClearedForAHoldingInAnother() {
        var entry = TradePriceEntry(currencyCode: "USD")
        entry.priceText = "150.00"
        entry.feesText = "1.00"
        // Before: choosing a yen holding read "150.00" as yen, and a euro holding as 150 euros.
        XCTAssertTrue(entry.use(currencyCode: "JPY"))
        XCTAssertEqual(entry.priceText, "")
        XCTAssertEqual(entry.feesText, "")
        XCTAssertEqual(entry.currencyCode, "JPY")
        // The same currency keeps what was typed.
        entry.priceText = "15000"
        XCTAssertFalse(entry.use(currencyCode: "JPY"))
        XCTAssertEqual(entry.priceText, "15000")
        // Nothing typed: nothing to warn about.
        var empty = TradePriceEntry(currencyCode: "USD")
        XCTAssertFalse(empty.use(currencyCode: "EUR"))
    }

    func testATradeInAnotherCurrencyThanTheHoldingIsRefused() throws {
        let p = try PersistenceService(inMemory: true)
        let repo = InvestmentRepository(context: p.context)
        let fund = try repo.add(ticker: "SYNE", name: "Synthetic Euro Fund", kind: .etf, shareMicros: 1_000_000, purchasePriceMinorUnits: 5_000,
                                currentPriceMinorUnits: 5_000, currencyCode: "EUR", now: at(3, 1))
        let dollars = InvestmentTrade(side: .buy, ticker: "SYNE", quantityMicros: 1_000_000, priceMinorUnits: 5_000, currencyCode: "USD")
        XCTAssertThrowsError(try repo.recordTrade(dollars, holding: fund, name: "", kind: .etf, now: at(3, 2), calendar: calendar)) {
            XCTAssertEqual($0 as? InvestmentTradeError, .currencyMismatch)
        }
        XCTAssertEqual(fund.shareMicros, 1_000_000)
        XCTAssertEqual(fund.currencyCode, "EUR")
    }
}
