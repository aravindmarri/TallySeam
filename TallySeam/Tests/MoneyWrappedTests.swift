import Foundation
import XCTest
@testable import TallySeam

/// Money Wrapped (Momentum Phase 17): periods, every figure in the story, comparisons, habits, goals and the share
/// card's privacy. Synthetic data only.
final class MoneyWrappedTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        c.firstWeekday = 1
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, year: Int = 2027) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    /// Wednesday, March 17, 2027.
    private var now: Date { at(3, 17, 15) }

    private let groceries = UUID()
    private let travel = UUID()

    private func record(_ amount: Int64, _ date: Date, _ type: TransactionType = .expense, category: UUID? = nil, merchant: String? = nil,
                        currency: String = "USD", refund: Bool = false) -> TransactionRecord {
        TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: currency, merchant: merchant, title: "Synthetic",
                          transactionType: type, categoryId: category, isRefund: refund)
    }

    private func input(_ records: [TransactionRecord], reviewed: [DayKey] = [], contributions: [GoalContributionRecord] = [],
                       goals: [UUID: String] = [:]) -> WrappedInput {
        WrappedInput(records: records, categoryNames: [groceries: "Groceries", travel: "Travel"], reviewedDays: Set(reviewed),
                     contributions: contributions, goalCurrencies: goals, currencyCode: "USD", now: now, calendar: calendar)
    }

    // MARK: Periods

    func testPeriodsAreTheLastFullWeekAndMonthAndThisYearSoFar() {
        let week = MoneyWrappedService.range(.week, now: now, calendar: calendar)
        XCTAssertEqual(week.start, at(3, 7, 0))
        XCTAssertEqual(week.end, at(3, 14, 0))
        let month = MoneyWrappedService.range(.month, now: now, calendar: calendar)
        XCTAssertEqual(month.start, at(2, 1, 0))
        XCTAssertEqual(month.end, at(3, 1, 0))
        let year = MoneyWrappedService.range(.year, now: now, calendar: calendar)
        XCTAssertEqual(year.start, at(1, 1, 0))
        XCTAssertEqual(year.end, at(3, 18, 0))
        XCTAssertEqual(MoneyWrappedService.previousRange(.month, range: month, calendar: calendar).start, at(1, 1, 0))
        let lastYear = MoneyWrappedService.previousRange(.year, range: year, calendar: calendar)
        XCTAssertEqual(lastYear.start, at(1, 1, 0, year: 2026))
        XCTAssertEqual(lastYear.end, at(3, 18, 0, year: 2026))
    }

    // MARK: The story

    func testTheMonthStoryCountsOnlyRecordedFacts() throws {
        let records = [
            record(10_000, at(2, 3), category: groceries, merchant: "Synthetic Market"),
            record(2_500, at(2, 3), category: groceries, merchant: "synthetic market"),
            record(40_000, at(2, 10), category: travel, merchant: "Synthetic Air"),
            record(1_000, at(2, 11), category: travel, refund: true),
            record(300_000, at(2, 1), .income),
            record(9_999, at(2, 12), .transfer),
            record(5_000, at(2, 14), currency: "EUR"),
            record(7_000, at(1, 20)), // January: the month before
            record(1, at(3, 2)), // March: not in February's story
        ]
        let s = MoneyWrappedService.story(.month, input: input(records))
        XCTAssertTrue(s.isComplete)
        XCTAssertEqual(s.entryCount, 6, "income and expenses in every currency; transfers aren't entries here")
        XCTAssertEqual(s.otherCurrencyEntries, 1)
        XCTAssertEqual(s.spentMinorUnits, 51_500, "refunds subtract")
        XCTAssertEqual(s.incomeMinorUnits, 300_000)
        XCTAssertEqual(s.netMinorUnits, 248_500)
        XCTAssertEqual(s.elapsedDays, 28)
        XCTAssertEqual(s.activeDays, 5)
        XCTAssertEqual(s.noSpendDays, 26, "days with an expense: the 3rd and the 10th; a refund alone isn't spending")
        XCTAssertEqual(s.topCategory, WrappedCategory(name: "Travel", amountMinorUnits: 39_000, sharePercent: 75))
        XCTAssertEqual(s.categoriesUsed, 2)
        XCTAssertEqual(s.biggestDay, WrappedDay(date: at(2, 10, 0), amountMinorUnits: 40_000))
        XCTAssertEqual(s.topMerchant, WrappedMerchant(name: "Synthetic Market", count: 2), "merchants group regardless of case")
        XCTAssertEqual(s.previousSpentMinorUnits, 7_000)
        XCTAssertEqual(s.spendingChangePercent, 635)
    }

    func testNoComparisonWithoutAPeriodBeforeAndNoRegularFromOneVisit() {
        let s = MoneyWrappedService.story(.week, input: input([record(1_000, at(3, 8), merchant: "Synthetic Cafe")]))
        XCTAssertNil(s.previousSpentMinorUnits)
        XCTAssertNil(s.spendingChangePercent)
        XCTAssertNil(s.topMerchant)
        XCTAssertNil(s.topCategory, "uncategorised spending has no top category")
        XCTAssertEqual(s.elapsedDays, 7)
        XCTAssertEqual(s.noSpendDays, 6)
    }

    func testLessSpendingShowsAsANegativeChange() {
        let records = [record(8_000, at(3, 8)), record(10_000, at(3, 1))]
        XCTAssertEqual(MoneyWrappedService.story(.week, input: input(records)).spendingChangePercent, -20)
    }

    func testTheYearSoFarCountsOnlyDaysUpToToday() {
        let s = MoneyWrappedService.story(.year, input: input([record(1_000, at(3, 17, 9))]))
        XCTAssertFalse(s.isComplete)
        XCTAssertEqual(s.elapsedDays, 31 + 28 + 17)
        XCTAssertEqual(s.activeDays, 1)
    }

    func testReviewedDaysAndTheLongestRun() throws {
        let days = [at(2, 1), at(2, 2), at(2, 3), at(2, 5), at(2, 6), at(1, 31), at(3, 1)].map { DayKey($0, calendar: calendar) }
        let s = MoneyWrappedService.story(.month, input: input([], reviewed: days))
        XCTAssertEqual(s.reviewedDays, 5)
        XCTAssertEqual(s.longestReviewRun, 3)
        XCTAssertTrue(s.hasData, "a month of reviews is worth a story even without entries")
        XCTAssertEqual(s.entryCount, 0)
    }

    func testGoalContributionsInThisCurrencyOnly() {
        let usdGoal = UUID()
        let eurGoal = UUID()
        let contributions = [
            GoalContributionRecord(goalId: usdGoal, amountMinorUnits: 20_000, date: at(2, 4), note: "", createdAt: at(2, 4)),
            GoalContributionRecord(goalId: usdGoal, amountMinorUnits: -5_000, date: at(2, 20), note: "", createdAt: at(2, 20)),
            GoalContributionRecord(goalId: eurGoal, amountMinorUnits: 9_000, date: at(2, 5), note: "", createdAt: at(2, 5)),
            GoalContributionRecord(goalId: usdGoal, amountMinorUnits: 1_000, date: at(3, 2), note: "", createdAt: at(3, 2)),
        ]
        let s = MoneyWrappedService.story(.month, input: input([], contributions: contributions, goals: [usdGoal: "USD", eurGoal: "EUR"]))
        XCTAssertEqual(s.savedTowardGoalsMinorUnits, 15_000)
    }

    // MARK: Sharing

    func testTheShareCardHoldsHabitsOnlyUnlessTheUserAddsMore() {
        let records = [record(10_000, at(2, 3), category: groceries, merchant: "Synthetic Market"),
                       record(4_000, at(2, 4), category: groceries, merchant: "Synthetic Market")]
        let s = MoneyWrappedService.story(.month, input: input(records, reviewed: [DayKey(at(2, 3), calendar: calendar)]))
        let format: (Int64, String) -> String = { "\($1) \($0)" }
        let plain = MoneyWrappedService.shareLines(s, options: .init(), format: format).joined(separator: "\n")
        XCTAssertTrue(plain.contains("2 entries recorded"))
        XCTAssertTrue(plain.contains("1 day reviewed"))
        XCTAssertTrue(plain.contains("26 no-spend days"))
        for secret in ["Synthetic Market", "Groceries", "USD", "14000", "10000"] {
            XCTAssertFalse(plain.contains(secret), "\(secret) only when the user adds it")
        }
        let full = MoneyWrappedService.shareLines(s, options: .init(includeAmounts: true, includeTopCategory: true), format: format)
            .joined(separator: "\n")
        XCTAssertTrue(full.contains("Most spent on Groceries"))
        XCTAssertTrue(full.contains("Spent USD 14000"))
        XCTAssertFalse(full.contains("Synthetic Market"), "a merchant is never on the card")
    }

    func testTitles() {
        let records = [record(1_000, at(2, 3))]
        XCTAssertEqual(MoneyWrappedService.title(MoneyWrappedService.story(.year, input: input(records)), calendar: calendar), "2027 so far")
        XCTAssertTrue(MoneyWrappedService.title(MoneyWrappedService.story(.month, input: input(records)), calendar: calendar).contains("2027"))
        XCTAssertTrue(MoneyWrappedService.title(MoneyWrappedService.story(.week, input: input(records)), calendar: calendar).hasPrefix("Week of"))
    }

    func testSlidesSkipWhatThereIsNothingFor() {
        let empty = MoneyWrappedService.story(.week, input: input([]))
        XCTAssertFalse(empty.hasData)
        XCTAssertEqual(WrappedSlides.make(empty, calendar: calendar).count, 2, "intro and close only")
        let s = MoneyWrappedService.story(.month, input: input([record(10_000, at(2, 3), category: groceries)]))
        let slides = WrappedSlides.make(s, calendar: calendar)
        XCTAssertEqual(slides.map(\.id), Array(0..<slides.count))
        XCTAssertEqual(slides.first { $0.amount != nil }?.amount, 10_000)
    }

    // MARK: Performance

    func testStoriesStayQuickAtScale() {
        for count in [1_000, 10_000, 50_000] {
            let records = (0..<count).map { i in
                record(Int64(100 + i % 5_000), at(1 + i % 3, 1 + i % 28), i % 9 == 0 ? .income : .expense,
                       category: i % 2 == 0 ? groceries : travel, merchant: "Synthetic \(i % 40)")
            }
            let days = (0..<75).map { DayKey(at(1, 1), calendar: calendar).adding(days: $0) }
            let start = Date()
            let stories = WrappedPeriod.allCases.map { MoneyWrappedService.story($0, input: input(records, reviewed: days)) }
            let seconds = Date().timeIntervalSince(start)
            print("PERF moneyWrapped records=\(count) seconds=\(String(format: "%.3f", seconds))")
            XCTAssertEqual(stories.count, 3)
            XCTAssertGreaterThan(stories[2].entryCount, 0)
            XCTAssertLessThan(seconds, 30)
        }
    }
}
