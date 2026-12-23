import Foundation
import XCTest
@testable import TallySeam

/// The monthly review: the right month, only what was recorded, fair comparisons, and hidden amounts that stay hidden.
/// Synthetic data only.
final class MonthlyReviewTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        c.firstWeekday = 2
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, year: Int = 2026) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private let groceries = UUID(), travel = UUID(), dining = UUID()

    private func record(_ amount: Int64, _ date: Date, _ type: TransactionType = .expense, category: UUID? = nil, currency: String = "USD",
                        bill: UUID? = nil, refund: Bool = false) -> TransactionRecord {
        TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: currency, title: "Synthetic", transactionType: type,
                          categoryId: category, recurringBillId: bill, isRefund: refund)
    }

    /// November and December 2026, seen from January 1, 2027.
    private var twoMonths: [TransactionRecord] {
        [record(300_000, at(11, 1), .income), record(20_000, at(11, 2), category: groceries), record(5_000, at(11, 9), category: dining),
         record(9_000, at(11, 14), category: dining), record(1_000, at(11, 20), category: groceries), record(7_000, at(11, 25), category: travel),
         record(310_000, at(12, 1), .income), record(24_000, at(12, 3), category: groceries), record(6_000, at(12, 10), category: dining),
         record(50_000, at(12, 18), category: travel), record(60_000, at(12, 20), .transfer), record(2_500, at(12, 31, 23), category: groceries)]
    }

    private func input(_ records: [TransactionRecord], now: Date? = nil, reviewed: [DayKey] = [], goals: [SavingsGoalRecord] = [],
                       contributions: [GoalContributionRecord] = [], bills: [InsightBillInput] = [], snapshots: [SnapshotBalances] = [],
                       earned: [(name: String, at: Date)] = [], currency: String = "USD") -> MonthlyReviewInput {
        MonthlyReviewInput(wrapped: WrappedInput(records: records, categoryNames: [groceries: "Groceries", travel: "Travel", dining: "Dining"],
                                                 reviewedDays: Set(reviewed), contributions: contributions,
                                                 goalCurrencies: Dictionary(uniqueKeysWithValues: goals.map { ($0.id, $0.currencyCode) }),
                                                 currencyCode: currency, now: now ?? at(1, 1, 9, year: 2027), calendar: calendar),
                           goals: goals, bills: bills, snapshots: snapshots, earned: earned)
    }

    private func snapshot(_ month: Int, bank: Int64, debt: Int64 = 0, currency: String = "USD") -> SnapshotBalances {
        SnapshotBalances(month: month, currencyCode: currency, cashMinorUnits: 0, bankMinorUnits: bank, investmentsMinorUnits: 0, creditCardDebtMinorUnits: debt,
                         recordedAt: at(1, 1))
    }

    private func text(_ slides: [WrappedSlide]) -> String {
        slides.flatMap { [$0.eyebrow, $0.headline, $0.spokenHeadline] + $0.detail + $0.rows.flatMap { [$0.name, $0.value, $0.spokenValue ?? ""] } }.joined(separator: "\n")
    }

    // MARK: The right month

    func testTheMonthIsTheLastFullOne() {
        let cases: [(Date, Date, Date)] = [
            (at(1, 1, 0, year: 2027), at(12, 1, 0), at(1, 1, 0, year: 2027)),
            (at(1, 28, year: 2027), at(12, 1, 0), at(1, 1, 0, year: 2027)),
            (at(3, 1, year: 2028), at(2, 1, 0, year: 2028), at(3, 1, 0, year: 2028)),
            (at(3, 1, year: 2027), at(2, 1, 0, year: 2027), at(3, 1, 0, year: 2027)),
            (at(4, 5), at(3, 1, 0), at(4, 1, 0)),
        ]
        for (now, start, end) in cases {
            let range = MonthlyReviewBuilder.make(input([], now: now)).story.range
            XCTAssertEqual(range, DateRange(start: start, end: end), "\(now)")
        }
        XCTAssertEqual(MonthlyReviewBuilder.make(input([record(1, at(2, 29, year: 2028))], now: at(3, 1, year: 2028))).story.elapsedDays, 29, "a leap year")
        XCTAssertEqual(MonthlyReviewBuilder.make(input([record(1, at(3, 31, 23))], now: at(4, 1))).story.entryCount, 1, "the last evening counts")
    }

    // MARK: What was recorded

    func testDecembersFigures() {
        let r = MonthlyReviewBuilder.make(input(twoMonths))
        XCTAssertEqual(r.story.incomeMinorUnits, 310_000)
        XCTAssertEqual(r.story.spentMinorUnits, 82_500, "a transfer is neither income nor spending")
        XCTAssertTrue(r.hasCashFlow)
        XCTAssertEqual(r.categories.map(\.name), ["Travel", "Groceries", "Dining"])
        XCTAssertEqual(r.categories.map(\.percent), [60, 32, 7])
        XCTAssertEqual(r.previousSpentMinorUnits, 42_000)
        XCTAssertEqual(r.changes.map(\.name), ["Travel", "Dining", "Groceries"], "the largest change first, up or down")
        XCTAssertEqual(r.changes.map(\.differenceMinorUnits), [43_000, -8_000, 5_500])
    }

    func testTotalsMatchReports() {
        let r = MonthlyReviewBuilder.make(input(twoMonths))
        let summary = FinanceCalculationService(calendar: calendar).summary(of: twoMonths, in: r.story.range, currencyCode: "USD")
        XCTAssertEqual(r.story.incomeMinorUnits, summary.incomeMinorUnits)
        XCTAssertEqual(r.story.spentMinorUnits, summary.expenseMinorUnits)
        XCTAssertEqual(r.story.netMinorUnits, summary.netCashFlowMinorUnits)
        XCTAssertEqual(r.categories.map(\.amountMinorUnits).reduce(0, +) + r.otherCategoriesMinorUnits, summary.expenseMinorUnits)
    }

    func testAMonthNeedsEnoughInIt() {
        func meaningful(_ records: [TransactionRecord]) -> Bool { MonthlyReviewBuilder.isMeaningful(MonthlyReviewBuilder.make(input(records)).story) }
        XCTAssertFalse(meaningful([]))
        XCTAssertFalse(meaningful((0..<20).map { _ in record(100, at(12, 5)) }), "one afternoon isn't a month")
        XCTAssertFalse(meaningful([1, 8, 15, 22].map { record(100, at(12, $0)) }))
        XCTAssertTrue(meaningful([1, 8, 15, 22, 23].map { record(100, at(12, $0)) }))
        XCTAssertFalse(meaningful([1, 8, 15, 22, 23].map { record(100, at(12, $0), .transfer) }), "moving money isn't activity to look back on")
    }

    func testNothingRecordedIsLeftOutNotShownAsZero() {
        let onlySpending = MonthlyReviewBuilder.make(input([1, 8, 15, 22, 23].map { record(1_000, at(12, $0), category: groceries) }))
        XCTAssertFalse(onlySpending.hasIncome)
        XCTAssertFalse(onlySpending.hasCashFlow, "without income it would only be the spending again")
        let slides = WrappedSlides.make(onlySpending, calendar: calendar)
        XCTAssertFalse(slides.contains { ["Recorded income", "Net cash flow", "Bills and subscriptions", "Savings goals", "Net worth", "Your progress"].contains($0.eyebrow) })
        XCTAssertFalse(text(slides).contains("0.00\n0.00"))
        XCTAssertNil(onlySpending.previousSpentMinorUnits)
        XCTAssertTrue(onlySpending.changes.isEmpty)
    }

    func testAMonthBeforeThatIsOnlyPartlyRecordedIsNotCompared() {
        // Plenty of entries, but only from November 9 on.
        let startedLate = twoMonths.filter { $0.transactionDate >= at(11, 9) } + (15...19).map { record(1_000, at(11, $0), category: groceries) }
        let r = MonthlyReviewBuilder.make(input(startedLate))
        XCTAssertNil(r.previousSpentMinorUnits)
        XCTAssertTrue(r.changes.isEmpty)
        XCTAssertFalse(WrappedSlides.make(r, calendar: calendar).contains { $0.eyebrow == "Compared with the month before" })
        XCTAssertFalse(text(WrappedSlides.make(r, calendar: calendar)).contains("than in November"))
        XCTAssertTrue(text(WrappedSlides.make(MonthlyReviewBuilder.make(input(twoMonths)), calendar: calendar)).contains("more than in November"))
    }

    func testCurrenciesAreNeverAdded() {
        let r = MonthlyReviewBuilder.make(input(twoMonths + [record(99_999, at(12, 5), category: travel, currency: "EUR"), record(5_000_000, at(12, 6), .income, currency: "INR")]))
        XCTAssertEqual(r.story.spentMinorUnits, 82_500)
        XCTAssertEqual(r.story.incomeMinorUnits, 310_000)
        XCTAssertEqual(r.story.otherCurrencyEntries, 2)
        XCTAssertTrue(text(WrappedSlides.make(r, calendar: calendar)).contains("2 entries in other currencies, not added here"))
    }

    // MARK: Bills, goals, net worth, progress

    func testBillsAndSubscriptions() {
        let rent = UUID()
        let bills = [
            InsightBillInput(id: UUID(), title: "Synthetic Stream", expectedAmountMinorUnits: 1_200, currencyCode: "USD", rule: .monthly, isActive: true, isSubscription: true),
            InsightBillInput(id: UUID(), title: "Synthetic Music", expectedAmountMinorUnits: nil, currencyCode: "USD", rule: .monthly, isActive: true, isSubscription: true),
            InsightBillInput(id: UUID(), title: "Synthetic Euro", expectedAmountMinorUnits: 900, currencyCode: "EUR", rule: .monthly, isActive: true, isSubscription: true),
        ]
        let r = MonthlyReviewBuilder.make(input(twoMonths + [record(90_000, at(12, 2), bill: rent), record(90_000, at(11, 2), bill: rent)], bills: bills))
        XCTAssertEqual(r.bills, MonthlyReview.Bills(payments: 1, paidMinorUnits: 90_000, subscriptions: 2, subscriptionsWithoutAmount: 1, monthlyCostMinorUnits: 1_200))
        let page = WrappedSlides.make(r, calendar: calendar).first { $0.eyebrow == "Bills and subscriptions" }
        XCTAssertEqual(page?.headline, "1 payment recorded")
        XCTAssertTrue(page?.detail.last?.contains("1 without an amount isn't counted") ?? false)
    }

    func testGoalsShowTheMonthsProgressAsItWas() {
        let goal = SavingsGoalRecord(title: "Synthetic trip", targetMinorUnits: 100_000, currencyCode: "USD", createdAt: at(10, 1))
        let euro = SavingsGoalRecord(title: "Synthetic euro", targetMinorUnits: 100_000, currencyCode: "EUR", createdAt: at(10, 1))
        let contributions = [(goal.id, Int64(20_000), at(11, 5)), (goal.id, 15_000, at(12, 5)), (goal.id, 40_000, at(1, 1, 8, year: 2027)), (euro.id, 5_000, at(12, 6))]
            .map { GoalContributionRecord(goalId: $0.0, amountMinorUnits: $0.1, date: $0.2, createdAt: $0.2) }
        let r = MonthlyReviewBuilder.make(input(twoMonths, goals: [goal, euro], contributions: contributions))
        XCTAssertEqual(r.goals.map(\.title), ["Synthetic trip"])
        XCTAssertEqual(r.goals.first?.addedMinorUnits, 15_000)
        XCTAssertEqual(r.goals.first?.percent, 35, "January's contribution isn't December's")
    }

    func testNetWorthComparesTwoCheckInsInARow() {
        let both = MonthlyReviewBuilder.make(input(twoMonths, snapshots: [snapshot(202_611, bank: 500_000), snapshot(202_612, bank: 560_000, debt: 10_000)]))
        XCTAssertEqual(both.netWorth, MonthlyReview.NetWorthChange(fromMonth: 202_611, toMonth: 202_612, changeMinorUnits: 50_000))
        XCTAssertTrue(text(WrappedSlides.make(both, calendar: calendar)).contains("From your November check-in to your December one."))
        for gap in [[snapshot(202_610, bank: 1), snapshot(202_612, bank: 2)], [snapshot(202_612, bank: 2)], [snapshot(202_611, bank: 1), snapshot(202_612, bank: 2, currency: "EUR")]] {
            XCTAssertNil(MonthlyReviewBuilder.make(input(twoMonths, snapshots: gap)).netWorth)
        }
    }

    func testProgressAndNextSteps() {
        let reviewed = (1...20).map { DayKey(year: 2026, month: 12, day: $0)! }
        let r = MonthlyReviewBuilder.make(input(twoMonths + [record(700, at(12, 6))], reviewed: reviewed, snapshots: [snapshot(202_612, bank: 5)],
                                                earned: [("Momentum", at(12, 7)), ("First Stitch", at(11, 7))]))
        XCTAssertEqual(r.achievements, ["Momentum"], "earned in December")
        XCTAssertEqual(r.nextSteps.count, 3)
        XCTAssertTrue(r.nextSteps[0].hasPrefix("1 expense has no category"))
        XCTAssertTrue(r.nextSteps[1].hasPrefix("11 days are still open"))
        for step in r.nextSteps { XCTAssertFalse(DailyTallyLanguage.containsShame(step), step) }
        XCTAssertTrue(MonthlyReviewBuilder.make(input(twoMonths)).nextSteps.isEmpty, "no lecture for someone who doesn't use reviews or check-ins")
    }

    // MARK: Hidden amounts

    private var full: MonthlyReview {
        MonthlyReviewBuilder.make(input(twoMonths, snapshots: [snapshot(202_611, bank: 500_000), snapshot(202_612, bank: 577_700)]))
    }

    func testHiddenIncomeIsNowhere() {
        let slides = WrappedSlides.make(full, calendar: calendar, privacy: WrappedPrivacy(hidesIncome: true))
        let all = text(slides)
        let income = CurrencyMath.format(310_000, currencyCode: "USD"), net = CurrencyMath.format(227_500, currencyCode: "USD")
        XCTAssertFalse(all.contains(income))
        XCTAssertFalse(all.contains(net), "with the spending beside it, the cash flow would tell")
        XCTAssertTrue(text(WrappedSlides.make(full, calendar: calendar)).contains(income))
        for page in slides where page.isHidden {
            XCTAssertEqual(page.headline, DisplayPrivacy.mask)
            XCTAssertEqual(page.spokenHeadline, "hidden", "VoiceOver too")
            XCTAssertNil(page.amount, "nothing to count up to")
        }
        XCTAssertEqual(slides.filter(\.isHidden).map(\.eyebrow), ["Recorded income", "Net cash flow"])
        XCTAssertTrue(all.contains(CurrencyMath.format(82_500, currencyCode: "USD")), "spending is shown, as on Home")
    }

    func testHiddenNetWorthIsNowhere() {
        let slides = WrappedSlides.make(full, calendar: calendar, privacy: WrappedPrivacy(hidesNetWorth: true))
        XCTAssertFalse(text(slides).contains(CurrencyMath.format(77_700, currencyCode: "USD")))
        XCTAssertEqual(slides.filter(\.isHidden).map(\.eyebrow), ["Net worth"])
    }

    func testHiddenIncomeIsHiddenInTheShortStoriesToo() {
        let story = MoneyWrappedService.story(.month, input: input(twoMonths).wrapped)
        XCTAssertTrue(text(WrappedSlides.make(story, calendar: calendar)).contains("Income"))
        XCTAssertFalse(text(WrappedSlides.make(story, calendar: calendar, privacy: WrappedPrivacy(hidesIncome: true))).contains("Income"))
    }

    func testTheShareCardStartsWithoutAnyAmount() {
        let lines = MoneyWrappedService.shareLines(full.story, options: .init()) { CurrencyMath.format($0, currencyCode: $1) }
        for line in lines {
            XCTAssertNil(line.rangeOfCharacter(from: CharacterSet(charactersIn: "$€£¥₹")), line)
            for name in ["Groceries", "Travel", "Dining", "Synthetic"] { XCTAssertFalse(line.contains(name)) }
        }
    }

    // MARK: Pages

    func testPagesComeInOrder() {
        let slides = WrappedSlides.make(full, calendar: calendar)
        XCTAssertEqual(slides.map(\.id), Array(0..<slides.count))
        XCTAssertEqual(slides.first?.headline, "Your December story")
        XCTAssertEqual(slides.map(\.eyebrow).dropFirst().prefix(5), ["Recorded income", "Recorded expenses", "Net cash flow", "Where it went", "Compared with the month before"])
        XCTAssertEqual(slides.last?.eyebrow, "That was December")
    }

    func testTwoGoalsWithTheSameNameAreTwoRows() {
        let goals = [UUID(), UUID()].map { SavingsGoalRecord(id: $0, title: "Trip", targetMinorUnits: 100_000, currencyCode: "USD", createdAt: at(11, 1)) }
        let review = MonthlyReviewBuilder.make(input(twoMonths, goals: goals, contributions: goals.enumerated().map {
            GoalContributionRecord(goalId: $1.id, amountMinorUnits: Int64($0 + 1) * 10_000, date: self.at(12, 9), createdAt: self.at(12, 9))
        }))
        let page = WrappedSlides.make(review, calendar: calendar).first { $0.eyebrow == "Savings goals" }
        XCTAssertEqual(page?.rows.map(\.name), ["Trip", "Trip"])
        XCTAssertEqual(page?.rows.map(\.share), [0.2, 0.1])
    }

    func testDaysFromBeforeTallySeamAreNotCalledOpen() {
        let days = (20...24).map { record(1_000, at(12, $0)) }
        let reviewed = [DayKey(year: 2026, month: 12, day: 20)!, DayKey(year: 2026, month: 12, day: 21)!]
        XCTAssertTrue(MonthlyReviewBuilder.make(input(days, reviewed: reviewed)).nextSteps.contains("10 days are still open to review, whenever it suits you."),
                      "December 22 to 31, not the whole month")
        XCTAssertTrue(MonthlyReviewBuilder.make(input(twoMonths, reviewed: reviewed)).nextSteps.contains("29 days are still open to review, whenever it suits you."))
        let all = (20...31).map { DayKey(year: 2026, month: 12, day: $0)! }
        XCTAssertFalse(MonthlyReviewBuilder.make(input(days, reviewed: all)).nextSteps.contains { $0.contains("open to review") })
    }

    func testTheWeekFollowsTheChosenFirstDay() {
        // Friday, January 1, 2027. Weeks from Monday here; from Sunday below.
        let now = at(1, 1, year: 2027)
        XCTAssertEqual(MoneyWrappedService.range(.week, now: now, calendar: calendar).start, at(12, 21, 0))
        var sunday = calendar
        sunday.firstWeekday = 1
        XCTAssertEqual(MoneyWrappedService.range(.week, now: now, calendar: sunday).start, at(12, 20, 0))
    }
}
