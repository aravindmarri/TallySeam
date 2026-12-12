import Foundation
import XCTest
@testable import TallySeam

/// Tally Intelligence (Momentum Phase 13): every insight is a total, difference or ratio of the user's own records.
/// Synthetic data only.
final class TallyInsightsTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, year: Int = 2027) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// Wednesday 17 March 2027. With Sunday first, last week is 7–13 March.
    private var now: Date { at(3, 17, 15) }
    private let food = UUID(), travel = UUID(), tech = UUID()

    private func expense(_ amount: Int64, _ date: Date, category: UUID? = nil, merchant: String? = nil, currency: String = "USD",
                         refund: Bool = false, bill: UUID? = nil) -> TransactionRecord {
        TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: currency, merchant: merchant, title: "Synthetic",
                          transactionType: .expense, categoryId: category, recurringBillId: bill, isRefund: refund)
    }

    private func evaluate(_ records: [TransactionRecord], bills: [InsightBillInput] = [], now: Date? = nil,
                          firstWeekday: Int = 1) -> TallyInsightsReport {
        TallyInsightsService.evaluate(TallyInsightsInput(now: now ?? self.now, calendar: calendar, firstWeekday: firstWeekday,
                                                         currencyCode: "USD", records: records, bills: bills))
    }

    // MARK: Weekly report

    func testLastWeekIsTheLastCompletedWeek() {
        let w = evaluate([]).week
        XCTAssertEqual(w.week.start, at(3, 7, 0))
        XCTAssertEqual(w.week.end, at(3, 14, 0))
        let monday = evaluate([], firstWeekday: 2).week
        XCTAssertEqual(monday.week.start, at(3, 8, 0))
    }

    func testTheWeeklyReportAddsUpTheWeek() {
        let records = [
            expense(5_000, at(3, 7), category: food), expense(2_000, at(3, 9), category: food), expense(12_000, at(3, 10), category: travel, merchant: "Rail"),
            expense(1_000, at(3, 11), category: food, refund: true), expense(9_999, at(3, 14), category: food),  // this week
            expense(4_000, at(3, 2), category: food),  // the week before
            expense(800, at(3, 9), currency: "EUR"),
            TransactionRecord(transactionDate: at(3, 9), amountMinorUnits: 70_000, title: "Pay", transactionType: .income),
            TransactionRecord(transactionDate: at(3, 9), amountMinorUnits: 30_000, title: "Card", transactionType: .transfer),
        ]
        let w = evaluate(records).week
        XCTAssertEqual(w.spentMinorUnits, 18_000, "refunds subtract; income, transfers and other currencies never count")
        XCTAssertEqual(w.previousWeekMinorUnits, 4_000)
        XCTAssertEqual(w.changeFromPreviousWeek, 14_000)
        XCTAssertEqual(w.transactionCount, 4)
        XCTAssertEqual(w.daysWithoutSpending, 4, "7, 9 and 10 March had spending; a refund alone isn't spending")
        XCTAssertEqual(w.topCategories.map(\.categoryId), [travel, food])
        XCTAssertEqual(w.topCategories.map(\.minorUnits), [12_000, 6_000])
        XCTAssertEqual(w.topCategories.first?.share ?? 0, 12_000.0 / 18_000.0, accuracy: 0.000_1)
        XCTAssertEqual(w.largestExpense?.minorUnits, 12_000)
        XCTAssertEqual(w.largestExpense?.title, "Rail")
        XCTAssertEqual(w.otherCurrencyCount, 1)
    }

    func testTheFourWeekAverageNeedsSomethingToAverage() {
        XCTAssertNil(evaluate([expense(1_000, at(3, 8))]).week.fourWeekAverageMinorUnits)
        let w = evaluate([expense(1_000, at(3, 2)), expense(2_000, at(2, 22)), expense(3_001, at(2, 15)), expense(4_000, at(2, 8)),
                          expense(99_999, at(2, 1))]).week
        XCTAssertEqual(w.fourWeekAverageMinorUnits, 2_500, "10,001 / 4, rounded down; five weeks back isn't included")
    }

    // MARK: Trends

    func testTrendsCompareTheSameDaysOfLastMonth() {
        let records = [
            expense(30_000, at(3, 5), category: food), expense(10_000, at(2, 5), category: food),
            expense(9_000, at(2, 20), category: food),  // after the 17th of February: not the same days
            expense(5_000, at(3, 3), category: travel), expense(4_900, at(2, 3), category: travel),  // too small a change
            expense(2_500, at(3, 4), category: tech),  // new this month, at least 20 units
        ]
        let trends = evaluate(records).trends
        XCTAssertEqual(trends.map(\.categoryId), [food, tech])
        XCTAssertEqual(trends.first?.lastPeriodMinorUnits, 10_000)
        XCTAssertEqual(trends.first?.differenceMinorUnits, 20_000)
        XCTAssertEqual(trends.first?.change ?? 0, 2.0, accuracy: 0.000_1)
        XCTAssertNil(trends.last?.change)
    }

    func testNoTrendsInTheFirstWeekOfAMonth() {
        XCTAssertTrue(evaluate([expense(90_000, at(3, 2)), expense(1_000, at(2, 2))], now: at(3, 5)).trends.isEmpty)
    }

    // MARK: Unusual expenses

    func testAnExpenseFarAboveTheUsualIsFlagged() {
        var records = (0..<8).map { expense(Int64(4_000 + $0 * 100), at(1, 5 + $0 * 3), category: tech) }
        records.append(expense(40_000, at(3, 12), category: tech, merchant: "Gadget Shop"))
        records.append(expense(9_000, at(3, 13), category: tech))  // only about twice the usual
        let unusual = evaluate(records).unusual
        XCTAssertEqual(unusual.count, 1)
        XCTAssertEqual(unusual.first?.minorUnits, 40_000)
        XCTAssertEqual(unusual.first?.typicalMinorUnits, 4_300, "the lower middle of 4,000...4,700, from before the last two weeks")
        XCTAssertEqual(unusual.first?.multiple, 9)
        XCTAssertEqual(unusual.first?.basedOn, 8)
        XCTAssertEqual(unusual.first?.title, "Gadget Shop")
    }

    func testNothingIsUnusualWithoutEnoughHistory() {
        var records = (0..<5).map { expense(4_000, at(2, 1 + $0), category: tech) }
        records.append(expense(90_000, at(3, 12), category: tech))
        XCTAssertTrue(evaluate(records).unusual.isEmpty)
    }

    func testOldExpensesAreNotFlaggedAgain() {
        var records = (0..<8).map { expense(4_000, at(1, 1 + $0), category: tech) }
        records.append(expense(90_000, at(2, 20), category: tech))
        XCTAssertTrue(evaluate(records).unusual.isEmpty, "only the last two weeks are searched")
    }

    func testMedianNeverInventsAnAmount() {
        XCTAssertEqual(TallyInsightsService.median([]), 0)
        XCTAssertEqual(TallyInsightsService.median([5]), 5)
        XCTAssertEqual(TallyInsightsService.median([9, 1, 5, 7]), 5, "lower middle, a real amount")
        XCTAssertEqual(TallyInsightsService.median([3, 1, 2]), 2)
    }

    // MARK: Recurring charges

    func testMonthlyChargesAtOneMerchantAreFound() {
        let records = [
            expense(1_549, at(11, 3, year: 2026), merchant: "StreamCo"), expense(1_549, at(12, 3, year: 2026), merchant: "streamco "),
            expense(1_599, at(1, 3), merchant: "StreamCo"), expense(1_599, at(2, 3), merchant: "StreamCo"),
            expense(500, at(1, 9), merchant: "Corner Cafe"), expense(450, at(1, 12), merchant: "Corner Cafe"), expense(700, at(2, 25), merchant: "Corner Cafe"),
        ]
        let found = evaluate(records).recurring
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.cadence, .monthly)
        XCTAssertEqual(found.first?.occurrences, 4)
        XCTAssertEqual(found.first?.typicalMinorUnits, 1_549)
    }

    func testChargesAlreadyABillAreLeftOut() {
        let bill = UUID()
        let linked = [expense(999, at(1, 3), merchant: "Gym", bill: bill), expense(999, at(2, 3), merchant: "Gym", bill: bill),
                      expense(999, at(3, 3), merchant: "Gym", bill: bill)]
        XCTAssertTrue(evaluate(linked).recurring.isEmpty)
        let sameName = [expense(999, at(1, 3), merchant: "Gym"), expense(999, at(2, 3), merchant: "Gym"), expense(999, at(3, 3), merchant: "Gym")]
        let gymBill = InsightBillInput(id: bill, title: "gym", expectedAmountMinorUnits: 999, currencyCode: "USD", rule: .monthly,
                                       customIntervalDays: nil, isActive: true, isSubscription: false)
        XCTAssertTrue(evaluate(sameName, bills: [gymBill]).recurring.isEmpty)
        XCTAssertEqual(evaluate(sameName).recurring.count, 1)
    }

    func testCadenceNeedsEveryGapToFit() {
        XCTAssertEqual(TallyInsightsService.cadence([7, 7, 6, 8]), .weekly)
        XCTAssertEqual(TallyInsightsService.cadence([28, 31, 30]), .monthly)
        XCTAssertEqual(TallyInsightsService.cadence([365, 366]), .yearly)
        XCTAssertNil(TallyInsightsService.cadence([30, 60]))
        XCTAssertNil(TallyInsightsService.cadence([]))
        XCTAssertEqual(TallyInsightsService.merchantKey("  Coffee  Shop #0142 "), "coffee shop")
    }

    func testVaryingAmountsAreNotCalledRecurring() {
        let records = [expense(1_000, at(1, 3), merchant: "Shop"), expense(2_000, at(2, 3), merchant: "Shop"), expense(1_000, at(3, 3), merchant: "Shop")]
        XCTAssertTrue(evaluate(records).recurring.isEmpty)
    }

    // MARK: Subscriptions and price changes

    func testSubscriptionCostsComeFromExpectedAmounts() {
        let bills = [
            InsightBillInput(id: UUID(), title: "Music", expectedAmountMinorUnits: 1_099, currencyCode: "USD", rule: .monthly, customIntervalDays: nil,
                             isActive: true, isSubscription: true),
            InsightBillInput(id: UUID(), title: "Cloud", expectedAmountMinorUnits: 12_000, currencyCode: "USD", rule: .yearly, customIntervalDays: nil,
                             isActive: true, isSubscription: true),
            InsightBillInput(id: UUID(), title: "Varies", expectedAmountMinorUnits: nil, currencyCode: "USD", rule: .monthly, customIntervalDays: nil,
                             isActive: true, isSubscription: true),
            InsightBillInput(id: UUID(), title: "Rent", expectedAmountMinorUnits: 150_000, currencyCode: "USD", rule: .monthly, customIntervalDays: nil,
                             isActive: true, isSubscription: false),
            InsightBillInput(id: UUID(), title: "Paused", expectedAmountMinorUnits: 500, currencyCode: "USD", rule: .monthly, customIntervalDays: nil,
                             isActive: false, isSubscription: true),
        ]
        let s = evaluate([], bills: bills).subscriptions
        XCTAssertEqual(s.count, 3)
        XCTAssertEqual(s.withoutAmount, 1)
        XCTAssertEqual(s.monthlyMinorUnits, SubscriptionMath.monthlyAmount(expected: 1_099, rule: .monthly, customDays: nil)!
                       + SubscriptionMath.monthlyAmount(expected: 12_000, rule: .yearly, customDays: nil)!)
        XCTAssertEqual(s.yearlyMinorUnits, SubscriptionMath.yearlyAmount(expected: 1_099, rule: .monthly, customDays: nil)!
                       + SubscriptionMath.yearlyAmount(expected: 12_000, rule: .yearly, customDays: nil)!)
    }

    func testAPriceIncreaseComparesTheLastTwoPayments() {
        let id = UUID()
        let bill = InsightBillInput(id: id, title: "Music", expectedAmountMinorUnits: 1_199, currencyCode: "USD", rule: .monthly,
                                    customIntervalDays: nil, isActive: true, isSubscription: true)
        let paid = [expense(999, at(12, 1, year: 2026), bill: id), expense(1_099, at(1, 1), bill: id), expense(1_199, at(2, 1), bill: id)]
        let increases = evaluate(paid, bills: [bill]).priceIncreases
        XCTAssertEqual(increases.count, 1)
        XCTAssertEqual(increases.first?.previousMinorUnits, 1_099)
        XCTAssertEqual(increases.first?.latestMinorUnits, 1_199)
        XCTAssertEqual(increases.first?.increaseMinorUnits, 100)
        let cheaper = [expense(1_199, at(1, 1), bill: id), expense(999, at(2, 1), bill: id)]
        XCTAssertTrue(evaluate(cheaper, bills: [bill]).priceIncreases.isEmpty)
    }

    // MARK: Optional summary

    func testSummaryFactsNeverContainANumber() {
        let bill = UUID()
        let records = [
            expense(30_000, at(3, 5), category: food), expense(10_000, at(2, 5), category: food),
            expense(5_000, at(3, 8), category: travel), expense(2_000, at(3, 1), category: travel),
            expense(1_549, at(12, 3, year: 2026), merchant: "Stream 24"), expense(1_549, at(1, 3), merchant: "Stream 24"),
            expense(1_549, at(2, 3), merchant: "Stream 24"),
            expense(999, at(1, 1), bill: bill), expense(1_099, at(2, 1), bill: bill),
        ]
        let bills = [InsightBillInput(id: bill, title: "Music 2", expectedAmountMinorUnits: 1_099, currencyCode: "USD", rule: .monthly,
                                      customIntervalDays: nil, isActive: true, isSubscription: true)]
        let report = evaluate(records, bills: bills)
        let facts = InsightExplanationFacts.facts(report) { $0 == self.food ? "Dining 2027" : ($0 == self.travel ? "Travel" : "Other") }
        XCTAssertFalse(facts.isEmpty)
        for fact in facts {
            XCTAssertFalse(fact.contains { $0.isNumber || $0.isCurrencySymbol }, fact)
        }
        XCTAssertTrue(facts.contains { $0.contains("Dining") })
        XCTAssertEqual(InsightExplanationFacts.clean("  2024 "), "one category")
    }

    func testOnlyRepliesWithoutNumbersAreShown() {
        XCTAssertEqual(InsightExplanationFilter.accept("  You spent more on dining this month. Worth a look.  "),
                       "You spent more on dining this month. Worth a look.")
        XCTAssertNil(InsightExplanationFilter.accept("You spent 120 dollars more."))
        XCTAssertNil(InsightExplanationFilter.accept("Dining went up by a third, about $ more."))
        XCTAssertNil(InsightExplanationFilter.accept("Spending rose ٣ times."), "digits in any script are refused")
        XCTAssertNil(InsightExplanationFilter.accept("€ spent"))
        XCTAssertNil(InsightExplanationFilter.accept("   "))
        XCTAssertNil(InsightExplanationFilter.accept(String(repeating: "a", count: InsightExplanationFilter.maximumLength + 1)))
    }

    // MARK: Safety and scale

    func testHugeAmountsNeverTrap() {
        let records = (0..<10).map { expense(Int64.max, at(3, 1 + $0), category: tech, merchant: "Max") }
            + [expense(Int64.max, at(3, 12), category: tech, refund: true)]
        let r = evaluate(records)
        XCTAssertGreaterThanOrEqual(r.week.spentMinorUnits, 0)
    }

    func testAnEmptyHistoryGivesAnEmptyReport() {
        XCTAssertTrue(evaluate([]).isEmpty)
    }

    func testInsightsStayQuickAt1kTo50kTransactions() {
        let categories = [food, travel, tech]
        for count in [1_000, 10_000, 50_000] {
            let records = (0..<count).map { i in
                expense(Int64(200 + (i * 53) % 20_000), calendar.date(byAdding: .minute, value: -(i * 17) % (400 * 24 * 60), to: now)!,
                        category: categories[i % 3], merchant: "Merchant \(i % 300)", refund: i % 41 == 0)
            }
            let started = Date()
            let r = evaluate(records)
            let elapsed = Date().timeIntervalSince(started)
            print("PERF insights records=\(count) seconds=\(String(format: "%.3f", elapsed))")
            XCTAssertLessThanOrEqual(r.trends.count, 5)
            XCTAssertLessThan(elapsed, 20, "\(count) records")
        }
    }
}
