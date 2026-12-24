import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Tally Daily Allowance (Momentum Phase 11): the calculation, money set aside (schema 11.0.0), backup,
/// Delete All, the 10 -> 11 update and larger stores. Synthetic data only.
@MainActor
final class TallyDailyAllowanceTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var roots: [URL] = []

    override func tearDown() {
        for url in roots { try? FileManager.default.removeItem(at: url) }
        roots = []
        super.tearDown()
    }

    /// March 2027 has 31 days, so on the 10th there are 22 days left including today.
    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0, year: Int = 2027) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private var now: Date { at(3, 10, 15) }

    private func record(_ amount: Int64, _ date: Date, _ type: TransactionType = .expense, currency: String = "USD",
                        refund: Bool = false, countedMonth: Int? = nil) -> TransactionRecord {
        TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: currency, title: "Synthetic",
                          transactionType: type, isRefund: refund, countedMonth: countedMonth)
    }

    private func bill(_ title: String, _ amount: Int64?, due: Date, rule: RecurrenceRule = .monthly, custom: Int? = nil,
                      currency: String = "USD", active: Bool = true) -> AllowanceBillInput {
        AllowanceBillInput(id: UUID(), title: title, expectedAmountMinorUnits: amount, currencyCode: currency, rule: rule,
                           customIntervalDays: custom, nextDueDate: due, isActive: active)
    }

    private func reserve(_ amount: Int64, month: Int = 202_703, currency: String = "USD", title: String = "Birthday dinner") -> SpendingReserveRecord {
        SpendingReserveRecord(title: title, amountMinorUnits: amount, currencyCode: currency, monthKey: month, createdAt: at(3, 1))
    }

    private func evaluate(budget: Int64? = 310_000, previousBudget: Int64? = nil, records: [TransactionRecord] = [],
                          bills: [AllowanceBillInput] = [], reserves: [SpendingReserveRecord] = [],
                          rollover: AllowanceRolloverMode = .off, includeBills: Bool = true, now: Date? = nil,
                          currency: String = "USD") -> DailyAllowanceReport {
        DailyAllowanceService.evaluate(DailyAllowanceInput(
            now: now ?? self.now, calendar: calendar, currencyCode: currency, monthlyBudgetMinorUnits: budget,
            previousMonthBudgetMinorUnits: previousBudget, records: records, bills: bills, reserves: reserves,
            rollover: rollover, includeBills: includeBills))
    }

    // MARK: The calculation

    func testWithoutAnOverallBudgetNothingIsDivided() {
        let r = evaluate(budget: nil, records: [record(1_000, at(3, 2))])
        XCTAssertEqual(r.state, .needsBudget)
        XCTAssertEqual(r.dailyAllowanceMinorUnits, 0)
        XCTAssertTrue(r.steps.isEmpty)
        XCTAssertEqual(r.spentBeforeTodayMinorUnits, 1_000)
        XCTAssertEqual(r.projection?.differenceFromBudgetMinorUnits, 0, "no budget, so nothing to compare with")
    }

    func testWhatIsLeftIsSpreadOverTheDaysLeftAndRoundedDown() {
        let r = evaluate(records: [record(50_000, at(3, 2)), record(2_000, at(3, 10, 9))])
        XCTAssertEqual(r.state, .measured)
        XCTAssertEqual(r.daysInMonth, 31)
        XCTAssertEqual(r.daysLeft, 22)
        XCTAssertEqual(r.spentBeforeTodayMinorUnits, 50_000)
        XCTAssertEqual(r.spentTodayMinorUnits, 2_000)
        XCTAssertEqual(r.availableMinorUnits, 260_000)
        XCTAssertEqual(r.dailyAllowanceMinorUnits, 11_818, "260,000 / 22 = 11,818.18, rounded down")
        XCTAssertLessThanOrEqual(r.dailyAllowanceMinorUnits * 22, r.availableMinorUnits, "never promises more than there is")
        XCTAssertGreaterThan((r.dailyAllowanceMinorUnits + 1) * 22, r.availableMinorUnits)
        XCTAssertEqual(r.leftTodayMinorUnits, 9_818)
        XCTAssertEqual(r.status, .onTrack)
    }

    func testRefundsSubtractAndIncomeTransfersAndAdjustmentsNeverCount() {
        let r = evaluate(records: [record(10_000, at(3, 3)), record(4_000, at(3, 4), refund: true), record(500_000, at(3, 1), .income),
                                   record(20_000, at(3, 5), .transfer), record(7_000, at(3, 6), .adjustment)])
        XCTAssertEqual(r.spentBeforeTodayMinorUnits, 6_000)
        XCTAssertEqual(r.availableMinorUnits, 304_000)
    }

    func testOtherCurrenciesAreCountedButNeverConverted() {
        let r = evaluate(records: [record(5_000, at(3, 3), currency: "EUR"), record(1_000, at(3, 3))])
        XCTAssertEqual(r.spentBeforeTodayMinorUnits, 1_000)
        XCTAssertEqual(r.otherCurrencyExpenseCount, 1)
        let eur = evaluate(budget: 100_000, records: [record(5_000, at(3, 3), currency: "EUR")], currency: "EUR")
        XCTAssertEqual(eur.spentBeforeTodayMinorUnits, 5_000)
        XCTAssertEqual(eur.otherCurrencyExpenseCount, 0)
    }

    func testTodayStartsAtLocalMidnight() {
        let r = evaluate(records: [record(1_000, at(3, 9, 23, 30)), record(300, at(3, 10, 0, 10)), record(700, at(2, 28, 23, 59))])
        XCTAssertEqual(r.spentBeforeTodayMinorUnits, 1_000, "February isn't this month")
        XCTAssertEqual(r.spentTodayMinorUnits, 300)
    }

    func testExpensesRecordedForLaterThisMonthAreTakenOff() {
        let r = evaluate(records: [record(90_000, at(3, 25)), record(1_000, at(4, 2))])
        XCTAssertEqual(r.spentLaterThisMonthMinorUnits, 90_000, "next month's entry isn't this month's")
        XCTAssertEqual(r.availableMinorUnits, 220_000)
        XCTAssertEqual(r.dailyAllowanceMinorUnits, 10_000)
        XCTAssertEqual(r.steps.first { $0.kind == .spentLater }?.value, -90_000)
        XCTAssertEqual(r.spentThisMonthMinorUnits, 90_000)
    }

    func testCountedMonthMovesSpendingToTheMonthItCountsIn() {
        let intoMarch = record(4_000, at(2, 27), countedMonth: CountedMonth.key(year: 2027, month: 3))
        let outOfMarch = record(6_000, at(3, 2), countedMonth: CountedMonth.key(year: 2027, month: 2))
        let r = evaluate(records: [intoMarch, outOfMarch])
        XCTAssertEqual(r.spentBeforeTodayMinorUnits, 4_000)
    }

    func testBillsStillDueThisMonthAreSetAside() {
        let r = evaluate(bills: [
            bill("Rent", 150_000, due: at(3, 20)),
            bill("Gym", 2_500, due: at(3, 12), rule: .weekly),
            bill("Next month", 9_999, due: at(4, 2)),
            bill("No amount", nil, due: at(3, 15)),
            bill("Paused", 4_444, due: at(3, 18), active: false),
        ])
        XCTAssertEqual(r.upcomingBills.map(\.title), ["Gym", "No amount", "Gym", "Rent", "Gym"])
        XCTAssertEqual(r.billsMinorUnits, 157_500, "rent plus three gym weeks; a bill without an amount can't be counted")
        XCTAssertEqual(r.billsWithoutAmount.map(\.title), ["No amount"])
        XCTAssertEqual(r.availableMinorUnits, 152_500)
        XCTAssertEqual(r.dailyAllowanceMinorUnits, 6_931)
        XCTAssertTrue(r.upcomingBills.allSatisfy { !$0.isOverdue })
    }

    func testOverdueBillsThisMonthCountButOlderOnesAreOnlyListed() {
        let r = evaluate(bills: [bill("Phone", 10_000, due: at(3, 5)), bill("Old", 9_000, due: at(2, 20))])
        XCTAssertEqual(r.upcomingBills.map(\.title), ["Phone"])
        XCTAssertEqual(r.upcomingBills.first?.isOverdue, true)
        XCTAssertEqual(r.billsMinorUnits, 10_000)
        XCTAssertEqual(r.staleOverdueBills.map(\.title), ["Old"], "overdue since last month: probably paid but not marked")
    }

    func testBillsCanBeLeftOut() {
        let r = evaluate(bills: [bill("Rent", 150_000, due: at(3, 20))], includeBills: false)
        XCTAssertEqual(r.billsMinorUnits, 0)
        XCTAssertEqual(r.upcomingBills.count, 1, "still listed")
        XCTAssertNil(r.steps.first { $0.kind == .bills })
        XCTAssertEqual(r.availableMinorUnits, 310_000)
    }

    func testBillsInAnotherCurrencyAreCountedNotIncluded() {
        let r = evaluate(bills: [bill("Abroad", 5_000, due: at(3, 20), currency: "EUR")])
        XCTAssertEqual(r.billsMinorUnits, 0)
        XCTAssertEqual(r.otherCurrencyBillCount, 1)
        XCTAssertTrue(r.upcomingBills.isEmpty)
    }

    func testADailyBillListsAtMostOneMonthOfOccurrences() {
        let r = evaluate(bills: [bill("Daily", 100, due: at(3, 1), rule: .custom, custom: 1)])
        XCTAssertEqual(r.upcomingBills.count, 31)
        XCTAssertEqual(r.billsMinorUnits, 3_100)
        XCTAssertEqual(r.upcomingBills.filter(\.isOverdue).count, 9)
        let broken = evaluate(bills: [bill("No interval", 100, due: at(3, 12), rule: .custom, custom: nil)])
        XCTAssertEqual(broken.upcomingBills.count, 1, "a custom bill without an interval is listed once")
    }

    func testOnlyThisMonthsReservesInThisCurrencyCount() {
        let r = evaluate(reserves: [reserve(20_000), reserve(5_000, month: 202_702), reserve(7_000, currency: "EUR"), reserve(1_000, title: "Gift")])
        XCTAssertEqual(r.reservedMinorUnits, 21_000)
        XCTAssertEqual(r.reserves.count, 2)
        XCTAssertEqual(r.availableMinorUnits, 289_000)
        XCTAssertEqual(r.steps.first { $0.kind == .reserves }?.value, -21_000)
    }

    func testCarryOverModes() {
        let underspent = [record(80_000, at(2, 10))]
        let overspent = [record(120_000, at(2, 10))]
        XCTAssertEqual(evaluate(previousBudget: 100_000, records: underspent, rollover: .off).rolloverMinorUnits, 0)
        XCTAssertEqual(evaluate(previousBudget: 100_000, records: underspent, rollover: .unspentOnly).rolloverMinorUnits, 20_000)
        XCTAssertEqual(evaluate(previousBudget: 100_000, records: overspent, rollover: .unspentOnly).rolloverMinorUnits, 0)
        XCTAssertEqual(evaluate(previousBudget: 100_000, records: overspent, rollover: .unspentAndOverspending).rolloverMinorUnits, -20_000)
        XCTAssertEqual(evaluate(previousBudget: 100_000, records: underspent, rollover: .unspentAndOverspending).rolloverMinorUnits, 20_000)
        XCTAssertEqual(evaluate(previousBudget: nil, records: underspent, rollover: .unspentOnly).rolloverMinorUnits, 0,
                       "no budget last month, nothing to carry")
        let carried = evaluate(previousBudget: 100_000, records: underspent, rollover: .unspentOnly)
        XCTAssertEqual(carried.availableMinorUnits, 330_000)
        XCTAssertEqual(carried.steps.first { $0.kind == .rollover }?.label, "Left over from last month")
    }

    // MARK: Paying a bill (RA-24)

    private func payment(_ amount: Int64, _ date: Date, currency: String = "USD") -> TransactionRecord {
        TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: currency, title: "Synthetic", transactionType: .expense,
                          recurringBillId: UUID())
    }

    func testPayingABillThatWasSetAsideChangesNothingForToday() {
        // $3,100 budget, a $1,000 bill due on the 20th, $20 of ordinary spending today.
        let coffee = record(2_000, at(3, 10, 9))
        let before = evaluate(records: [coffee], bills: [bill("Rent", 100_000, due: at(3, 20))])
        let after = evaluate(records: [coffee, payment(100_000, at(3, 10, 14))], bills: [bill("Rent", 100_000, due: at(4, 20))])
        XCTAssertEqual(before.availableMinorUnits, 210_000)
        XCTAssertEqual(after.availableMinorUnits, 210_000, "the reserve goes and the payment comes, once")
        XCTAssertEqual(after.dailyAllowanceMinorUnits, before.dailyAllowanceMinorUnits)
        XCTAssertEqual(after.leftTodayMinorUnits, before.leftTodayMinorUnits)
        XCTAssertEqual(after.status, .onTrack)
        XCTAssertEqual(after.spentTodayMinorUnits, 2_000)
        XCTAssertEqual(after.billsPaidTodayMinorUnits, 100_000)
        XCTAssertEqual(after.spentThisMonthMinorUnits, 102_000, "the month still has every cent")
        XCTAssertEqual(after.steps.first { $0.kind == .billsPaidToday }?.value, -100_000)
        // And tomorrow nothing jumps: the payment only moves from "paid today" to "spent before today".
        let tomorrow = evaluate(records: [coffee, payment(100_000, at(3, 10, 14))], bills: [bill("Rent", 100_000, due: at(4, 20))], now: at(3, 11))
        XCTAssertEqual(tomorrow.availableMinorUnits, 208_000)
        XCTAssertEqual(tomorrow.billsPaidTodayMinorUnits, 0)
        XCTAssertNil(tomorrow.steps.first { $0.kind == .billsPaidToday })
    }

    func testADifferentAmountIsSpreadOverTheDaysLeft() {
        let next = [bill("Power", 10_000, due: at(4, 12))]
        let more = evaluate(records: [payment(12_200, at(3, 10))], bills: next), less = evaluate(records: [payment(7_800, at(3, 10))], bills: next)
        let asExpected = evaluate(bills: [bill("Power", 10_000, due: at(3, 12))])
        XCTAssertEqual(asExpected.dailyAllowanceMinorUnits, 13_636)
        XCTAssertEqual(more.dailyAllowanceMinorUnits, 13_536, "22.00 more is 1.00 a day over 22 days")
        XCTAssertEqual(less.dailyAllowanceMinorUnits, 13_736)
        XCTAssertEqual(more.leftTodayMinorUnits, 13_536)
    }

    func testLateEarlyVariableAndNextMonthsBillsNeverMakeTodayLookOverspent() {
        for (title, nextDue, expected) in [("overdue this month", at(4, 5), Int64?.some(150_000)), ("overdue from February", at(3, 28), 150_000),
                                           ("April's, paid early", at(5, 1), 150_000), ("no expected amount", at(4, 10), nil)] {
            let r = evaluate(records: [payment(150_000, at(3, 10))], bills: [bill("Rent", expected, due: nextDue)])
            XCTAssertEqual(r.spentTodayMinorUnits, 0, title)
            XCTAssertEqual(r.leftTodayMinorUnits, r.dailyAllowanceMinorUnits, title)
            XCTAssertEqual(r.status, .onTrack, title)
            XCTAssertEqual(r.spentThisMonthMinorUnits, 150_000, title)
        }
    }

    func testSeveralBillsOnOneDay() {
        let before = evaluate(bills: [bill("Rent", 100_000, due: at(3, 10)), bill("Phone", 6_000, due: at(3, 9)), bill("Video", 1_600, due: at(3, 25))])
        let after = evaluate(records: [payment(100_000, at(3, 10)), payment(6_000, at(3, 10))],
                             bills: [bill("Rent", 100_000, due: at(4, 10)), bill("Phone", 6_000, due: at(4, 9)), bill("Video", 1_600, due: at(3, 25))])
        XCTAssertEqual(after.billsPaidTodayMinorUnits, 106_000)
        XCTAssertEqual(after.billsMinorUnits, 1_600)
        XCTAssertEqual(after.dailyAllowanceMinorUnits, before.dailyAllowanceMinorUnits)
    }

    func testAWeeklySubscriptionReleasesOnlyThePeriodThatWasPaid() {
        let before = evaluate(bills: [bill("Class", 2_500, due: at(3, 10), rule: .weekly)])
        let after = evaluate(records: [payment(2_500, at(3, 10))], bills: [bill("Class", 2_500, due: at(3, 17), rule: .weekly)])
        XCTAssertEqual(before.billsMinorUnits, 10_000)
        XCTAssertEqual(after.billsMinorUnits, 7_500)
        XCTAssertEqual(after.leftTodayMinorUnits, before.leftTodayMinorUnits)
    }

    func testWithoutBillsSetAsideAPaymentIsOrdinarySpending() {
        let r = evaluate(records: [payment(100_000, at(3, 10))], bills: [bill("Rent", 100_000, due: at(4, 20))], includeBills: false)
        XCTAssertEqual(r.spentTodayMinorUnits, 100_000)
        XCTAssertEqual(r.billsPaidTodayMinorUnits, 0)
        XCTAssertEqual(r.status, .overToday, "nothing was set aside for it")
    }

    func testAPaymentInAnotherCurrencyBelongsToThatCurrency() {
        let abroad = payment(9_000, at(3, 10), currency: "EUR")
        let usd = evaluate(records: [abroad]), eur = evaluate(budget: 100_000, records: [abroad], currency: "EUR")
        XCTAssertEqual(usd.billsPaidTodayMinorUnits, 0)
        XCTAssertEqual(usd.availableMinorUnits, 310_000)
        XCTAssertEqual(eur.billsPaidTodayMinorUnits, 9_000)
        XCTAssertEqual(eur.leftTodayMinorUnits, 4_136)
    }

    func testRentPaidOnTheLastDayOfTheMonth() {
        let r = evaluate(records: [record(200_000, at(3, 5)), payment(100_000, at(3, 31, 22))], bills: [bill("Rent", 100_000, due: at(4, 30))], now: at(3, 31, 23))
        XCTAssertEqual(r.availableMinorUnits, 10_000)
        XCTAssertEqual(r.leftTodayMinorUnits, 10_000)
        let april = evaluate(records: [record(200_000, at(3, 5)), payment(100_000, at(3, 31, 22))], bills: [bill("Rent", 100_000, due: at(4, 30))], now: at(4, 1))
        XCTAssertEqual(april.spentBeforeTodayMinorUnits, 0)
        XCTAssertEqual(april.billsMinorUnits, 100_000, "April's rent is set aside from the first day")
    }

    func testABillThatDoesNotFitTheBudgetStillSaysSo() {
        let r = evaluate(budget: 90_000, records: [payment(100_000, at(3, 10))])
        XCTAssertEqual(r.availableMinorUnits, -10_000)
        XCTAssertEqual(r.status, .budgetUsedUp)
    }

    func testThePaceLeavesBillsOut() throws {
        let r = evaluate(records: [record(9_000, at(3, 2)), payment(150_000, at(3, 3)), payment(20_000, at(3, 10))], bills: [bill("Phone", 5_000, due: at(3, 25))])
        let p = try XCTUnwrap(r.projection)
        XCTAssertEqual(p.averagePerDayMinorUnits, 1_000, "90.00 in nine days; rent isn't paid every day")
        XCTAssertEqual(p.projectedMonthMinorUnits, 159_000 + 22 * 1_000 + 20_000 + 5_000)
    }

    /// The same through the store: pay, change, delete, unlink, and the glance widgets and the watch get.
    func testPayingEditingAndDeletingThroughTheStore() throws {
        let s = try makeStore()
        try s.persistence.seedDefaultsIfNeeded()
        s.context.insert(Budget(categoryId: nil, amountMinorUnits: 310_000, currencyCode: "USD", effectiveStartMonth: at(3, 1, 0)))
        let bills = BillRepository(context: s.context, calendar: calendar), transactions = TransactionRepository(context: s.context)
        var draft = BillDraft(currencyCode: "USD", nextDueDate: at(3, 20))
        draft.title = "Rent"; draft.amountText = "1000"
        let rent = try bills.save(draft, now: now)
        func report(_ now: Date? = nil) throws -> DailyAllowanceReport {
            let reports = try DailyAllowanceLoader.reports(context: s.context, records: try DailyAllowanceLoader.personalRecords(context: s.context),
                                                           preferredCurrency: "USD", now: now ?? self.now, calendar: calendar,
                                                           preferences: AllowancePreferences(defaults: UserDefaults(suiteName: "allowance-\(UUID().uuidString)")!))
            return try XCTUnwrap(reports.first)
        }
        let before = try report()
        XCTAssertEqual(before.dailyAllowanceMinorUnits, 9_545, "210,000 / 22")
        let paid = try bills.markPaid(billId: rent.id, payment: .newTransaction(amountMinorUnits: 100_000, date: now, paymentMethodId: nil), now: now)
        let after = try report()
        XCTAssertEqual(after.leftTodayMinorUnits, before.leftTodayMinorUnits)
        XCTAssertEqual(after.billsPaidTodayMinorUnits, 100_000)
        let glance = TallyGlanceBuilder.make(now: now, calendar: calendar, appLockOn: false, amountsShown: true, allowance: after, rings: nil, inboxCount: nil)
        XCTAssertEqual(glance.allowance?.leftTodayMinorUnits, 9_545)
        XCTAssertEqual(glance.allowance?.status, "onTrack")

        var edited = TransactionDraft(editing: paid)
        edited.amountText = "1220"
        try transactions.save(edited, categoryKinds: [:], now: now)
        XCTAssertEqual(try report().leftTodayMinorUnits, 8_545, "220.00 more over 22 days")

        try transactions.delete(id: paid.id)
        let deleted = try report()
        XCTAssertEqual(deleted.billsPaidTodayMinorUnits, 0)
        XCTAssertEqual(deleted.billsMinorUnits, 100_000, "due again, so set aside again")
        XCTAssertEqual(deleted.leftTodayMinorUnits, before.leftTodayMinorUnits)

        // A smaller payment, once confirmed, finishes the period: the rest is released.
        try bills.markPaid(billId: rent.id, payment: .newTransaction(amountMinorUnits: 40_000, date: now, paymentMethodId: nil), allowing: [.amount], now: now)
        let partly = try report()
        XCTAssertEqual(partly.billsMinorUnits, 0)
        XCTAssertEqual(partly.availableMinorUnits, 270_000)
    }

    func testAUsedUpBudgetNeverShowsANegativeAllowance() {
        let r = evaluate(budget: 10_000, records: [record(12_000, at(3, 2)), record(500, at(3, 10, 8))])
        XCTAssertEqual(r.availableMinorUnits, -2_000)
        XCTAssertEqual(r.dailyAllowanceMinorUnits, 0)
        XCTAssertEqual(r.leftTodayMinorUnits, -500)
        XCTAssertEqual(r.status, .budgetUsedUp)
        XCTAssertEqual(AllowanceText.headline(r), "Over budget this month")
        XCTAssertEqual(AllowanceText.headline(evaluate(budget: 10_000, records: [record(10_000, at(3, 2))])), "Budget used up")
    }

    func testSpendingMoreThanTodaysShareIsOverToday() {
        let r = evaluate(budget: 22_000, records: [record(1_500, at(3, 10, 8))])
        XCTAssertEqual(r.dailyAllowanceMinorUnits, 1_000)
        XCTAssertEqual(r.leftTodayMinorUnits, -500)
        XCTAssertEqual(r.status, .overToday)
    }

    func testTheLastDayOfTheMonthHasOneDayLeft() {
        let r = evaluate(budget: 31_000, records: [record(30_000, at(3, 5))], now: at(3, 31, 20))
        XCTAssertEqual(r.daysLeft, 1)
        XCTAssertEqual(r.dailyAllowanceMinorUnits, 1_000)
        XCTAssertEqual(r.steps.first { $0.kind == .days }?.label, "Day left, including today")
        let leap = evaluate(now: at(2, 29, 12, year: 2028))
        XCTAssertEqual(leap.daysInMonth, 29)
        XCTAssertEqual(leap.daysLeft, 1)
    }

    func testTheProjectionNeedsThreeFinishedDays() throws {
        XCTAssertNil(evaluate(records: [record(3_000, at(3, 1))], now: at(3, 3)).projection)
        let r = evaluate(records: [record(3_000, at(3, 1))], bills: [bill("Rent", 100_000, due: at(3, 20))], now: at(3, 4))
        let p = try XCTUnwrap(r.projection)
        XCTAssertEqual(p.basedOnDays, 3)
        XCTAssertEqual(p.averagePerDayMinorUnits, 1_000)
        XCTAssertEqual(p.projectedMonthMinorUnits, 3_000 + 28 * 1_000 + 100_000)
        XCTAssertEqual(p.differenceFromBudgetMinorUnits, 131_000 - 310_000)
    }

    func testTheStepsAddUpToWhatIsAvailable() {
        let r = evaluate(previousBudget: 100_000,
                         records: [record(80_000, at(2, 10)), record(12_345, at(3, 4)), record(678, at(3, 10, 9)), record(4_000, at(3, 28))],
                         bills: [bill("Rent", 150_000, due: at(3, 20))], reserves: [reserve(9_000)], rollover: .unspentOnly)
        let deductions: Set<AllowanceStep.Kind> = [.budget, .rollover, .spentBeforeToday, .spentLater, .bills, .reserves]
        let total = r.steps.filter { deductions.contains($0.kind) }.map(\.value).reduce(0, +)
        XCTAssertEqual(total, r.availableMinorUnits)
        XCTAssertEqual(r.steps.first { $0.kind == .available }?.value, r.availableMinorUnits)
        XCTAssertEqual(r.steps.first { $0.kind == .allowance }?.value, r.dailyAllowanceMinorUnits)
        XCTAssertEqual(r.steps.last?.kind, .leftToday)
        XCTAssertEqual(r.steps.last?.value, r.dailyAllowanceMinorUnits - 678)
    }

    func testHugeAmountsNeverTrap() {
        let r = evaluate(budget: Int64.max, previousBudget: Int64.max,
                         records: [record(Int64.max, at(3, 2)), record(Int64.max, at(3, 3), refund: true), record(Int64.max, at(3, 10, 9)),
                                   record(Int64.max, at(2, 3))],
                         bills: [bill("Big", Int64.max, due: at(3, 12), rule: .custom, custom: 1)], reserves: [reserve(Int64.max)],
                         rollover: .unspentAndOverspending)
        XCTAssertEqual(r.state, .measured)
        XCTAssertGreaterThanOrEqual(r.dailyAllowanceMinorUnits, 0)
    }

    // MARK: Which budget applies

    func testTheOverallBudgetThatAppliesThisMonthIsUsed() {
        let budgets = [
            BudgetRecord(categoryId: nil, amountMinorUnits: 100_000, currencyCode: "USD", effectiveStartMonth: at(1, 1)),
            BudgetRecord(categoryId: nil, amountMinorUnits: 200_000, currencyCode: "USD", effectiveStartMonth: at(3, 1)),
            BudgetRecord(categoryId: nil, amountMinorUnits: 999, currencyCode: "USD", effectiveStartMonth: at(4, 1)),
            BudgetRecord(categoryId: UUID(), amountMinorUnits: 5, currencyCode: "USD", effectiveStartMonth: at(1, 1)),
            BudgetRecord(categoryId: nil, amountMinorUnits: 7, currencyCode: "USD", effectiveStartMonth: at(3, 1), isActive: false),
            BudgetRecord(categoryId: nil, amountMinorUnits: 50_000, currencyCode: "EUR", effectiveStartMonth: at(2, 1)),
            BudgetRecord(categoryId: nil, amountMinorUnits: 70_000, currencyCode: "GBP", effectiveStartMonth: at(4, 1)),
        ]
        XCTAssertEqual(DailyAllowanceService.overallBudget(budgets, currencyCode: "USD", month: now, calendar: calendar), 200_000)
        XCTAssertEqual(DailyAllowanceService.overallBudget(budgets, currencyCode: "USD", month: at(2, 14), calendar: calendar), 100_000)
        XCTAssertEqual(DailyAllowanceService.overallBudget(budgets, currencyCode: "EUR", month: now, calendar: calendar), 50_000)
        XCTAssertNil(DailyAllowanceService.overallBudget(budgets, currencyCode: "GBP", month: now, calendar: calendar), "starts next month")
        XCTAssertEqual(DailyAllowanceService.budgetCurrencies(budgets, preferred: "EUR", month: now, calendar: calendar), ["EUR", "USD"])
        XCTAssertEqual(DailyAllowanceService.budgetCurrencies(budgets, preferred: "GBP", month: now, calendar: calendar), ["EUR", "USD"])
        XCTAssertEqual(DailyAllowanceService.budgetCurrencies(budgets, preferred: "USD", month: now, calendar: calendar), ["USD", "EUR"])

        let reports = DailyAllowanceService.reports(records: [], budgets: budgets, bills: [], reserves: [], preferredCurrency: "USD",
                                                    now: now, calendar: calendar, rollover: .off, includeBills: true)
        XCTAssertEqual(reports.map(\.currencyCode), ["USD", "EUR"])
        XCTAssertEqual(reports.map(\.budgetMinorUnits), [200_000, 50_000])
    }

    func testWithoutAnyBudgetThereIsOneReportThatAsksForOne() {
        let reports = DailyAllowanceService.reports(records: [record(100, at(3, 2))], budgets: [], bills: [], reserves: [],
                                                    preferredCurrency: "INR", now: now, calendar: calendar, rollover: .unspentOnly,
                                                    includeBills: true)
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports.first?.currencyCode, "INR")
        XCTAssertEqual(reports.first?.state, .needsBudget)
    }

    // MARK: Money set aside

    private struct Store {
        let persistence: PersistenceService
        let reserves: SpendingReserveRepository
        let backup: BackupService
        @MainActor var context: ModelContext { persistence.context }
    }

    private func makeStore(persistence: PersistenceService? = nil) throws -> Store {
        let p = try persistence ?? PersistenceService(inMemory: true)
        let folder = FileManager.default.temporaryDirectory.appending(path: "AllowanceReceipts-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(folder)
        return Store(persistence: p, reserves: SpendingReserveRepository(context: p.context),
                     backup: BackupService(context: p.context, storage: ReceiptStorageService(rootURL: folder)))
    }

    func testSavingAReserveTrimsChecksAndKeepsWhenItWasMade() throws {
        let s = try makeStore()
        let saved = try s.reserves.save(reserve(5_000, title: "  Birthday dinner \n"), now: at(3, 2))
        XCTAssertEqual(saved.title, "Birthday dinner")
        XCTAssertEqual(saved.createdAt, at(3, 2))
        var edited = saved
        edited.amountMinorUnits = 6_500
        try s.reserves.save(edited, now: at(3, 5))
        let all = try s.reserves.reserves()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.amountMinorUnits, 6_500)
        XCTAssertEqual(all.first?.createdAt, at(3, 2), "editing keeps when it was made")
        XCTAssertEqual(all.first?.updatedAt, at(3, 5))
        XCTAssertEqual(try s.reserves.reserves(monthKey: 202_703).count, 1)
        XCTAssertEqual(try s.reserves.reserves(monthKey: 202_704).count, 0)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "a reserve is never a transaction")
    }

    func testInvalidReservesAreRefusedAndNothingIsSaved() throws {
        let s = try makeStore()
        let cases: [(SpendingReserveRecord, SpendingReserveError)] = [
            (reserve(5_000, title: "   "), .missingTitle),
            (reserve(5_000, title: String(repeating: "a", count: 61)), .titleTooLong),
            (reserve(0), .invalidAmount),
            (reserve(-5), .invalidAmount),
            (reserve(CurrencyMath.maximumMinorUnits + 1), .invalidAmount),
            (reserve(5_000, currency: "usd"), .invalidCurrency),
            (reserve(5_000, currency: "US"), .invalidCurrency),
            (reserve(5_000, month: 202_713), .invalidMonth),
            (reserve(5_000, month: 202_700), .invalidMonth),
        ]
        for (candidate, expected) in cases {
            XCTAssertThrowsError(try s.reserves.save(candidate, now: now)) { XCTAssertEqual($0 as? SpendingReserveError, expected) }
        }
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<SpendingReserve>()), 0)
        XCTAssertNoThrow(try s.reserves.save(reserve(5_000, title: String(repeating: "a", count: 60)), now: now))
    }

    func testRemovingAReserve() throws {
        let s = try makeStore()
        let saved = try s.reserves.save(reserve(5_000), now: now)
        try s.reserves.delete(id: saved.id)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<SpendingReserve>()), 0)
        XCTAssertThrowsError(try s.reserves.delete(id: saved.id)) { XCTAssertEqual($0 as? SpendingReserveError, .notFound) }
    }

    func testTheReserveLimitStopsNewOnesButNotEdits() throws {
        let s = try makeStore()
        var first: SpendingReserveRecord?
        for i in 0..<SpendingReserveRecord.maximumReserves {
            let r = reserve(Int64(i + 1), title: "Synthetic \(i)")
            if first == nil { first = r }
            s.context.insert(SpendingReserve(record: r))
        }
        try s.context.save()
        XCTAssertThrowsError(try s.reserves.save(reserve(1), now: now)) { XCTAssertEqual($0 as? SpendingReserveError, .tooMany) }
        var edit = try XCTUnwrap(first)
        edit.amountMinorUnits = 99
        XCTAssertNoThrow(try s.reserves.save(edit, now: now))
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<SpendingReserve>()), SpendingReserveRecord.maximumReserves)
    }

    func testTheLoaderReadsTheStoreLikeTheCalculation() throws {
        let s = try makeStore()
        s.context.insert(Budget(categoryId: nil, amountMinorUnits: 310_000, currencyCode: "USD", effectiveStartMonth: at(1, 1)))
        s.context.insert(RecurringBill(title: "Rent", expectedAmountMinorUnits: 150_000, currencyCode: "USD", recurrenceRule: .monthly,
                                       nextDueDate: at(3, 20)))
        s.context.insert(RecurringBill(title: "Paused", expectedAmountMinorUnits: 4_000, currencyCode: "USD", recurrenceRule: .monthly,
                                       nextDueDate: at(3, 21), isActive: false))
        s.context.insert(MoneyTransaction(record: record(12_000, at(3, 3))))
        try s.context.save()
        try s.reserves.save(reserve(8_000), now: at(3, 2))
        try s.reserves.save(reserve(1_000, month: 202_702), now: at(2, 2))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "allowance-\(UUID().uuidString)"))
        let reports = try DailyAllowanceLoader.reports(context: s.context, records: try DailyAllowanceLoader.personalRecords(context: s.context),
                                                       preferredCurrency: "USD", now: now, calendar: calendar,
                                                       preferences: AllowancePreferences(defaults: defaults))
        let r = try XCTUnwrap(reports.first)
        XCTAssertEqual(r.billsMinorUnits, 150_000, "a paused bill isn't due")
        XCTAssertEqual(r.reservedMinorUnits, 8_000)
        XCTAssertEqual(r.availableMinorUnits, 310_000 - 12_000 - 150_000 - 8_000)
    }

    func testAllowanceChoicesDefaultAndReset() throws {
        let suite = "allowance-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = AllowancePreferences(defaults: defaults)
        XCTAssertEqual(prefs.rollover, .off)
        XCTAssertTrue(prefs.includeBills)
        XCTAssertTrue(prefs.showOnHome)
        prefs.setRollover(.unspentAndOverspending)
        prefs.setIncludeBills(false)
        prefs.setShowOnHome(false)
        XCTAssertEqual(prefs.rollover, .unspentAndOverspending)
        XCTAssertFalse(prefs.includeBills)
        XCTAssertFalse(prefs.showOnHome)
        defaults.set("not a mode", forKey: AllowancePreferences.rolloverKey)
        XCTAssertEqual(prefs.rollover, .off, "an unknown value falls back to not carrying over")
        prefs.reset()
        XCTAssertNil(defaults.object(forKey: AllowancePreferences.rolloverKey))
        XCTAssertTrue(prefs.includeBills)
        XCTAssertTrue(prefs.showOnHome)
    }

    // MARK: Backup and Delete All

    func testReservesRoundTripThroughABackupAndRestoreOnce() throws {
        let source = try makeStore()
        try source.reserves.save(reserve(5_000), now: at(3, 2))
        try source.reserves.save(reserve(700, month: 202_702, currency: "JPY", title: "Gift"), now: at(2, 2))
        let payload = try source.backup.makePayload(now: now)
        XCTAssertEqual(payload.reserves?.reserves.count, 2)
        let data = try BackupService.encode(payload)

        let target = try makeStore()
        let summary = try target.backup.restore(try BackupService.decode(data))
        XCTAssertEqual(summary.reservesAdded, 2)
        XCTAssertEqual(Set(try target.reserves.reserves()), Set(try source.reserves.reserves()))
        let again = try target.backup.restore(try BackupService.decode(data))
        XCTAssertEqual(again.reservesAdded, 0, "restoring twice doesn't duplicate")
        XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<SpendingReserve>()), 2)
        XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "reserves never create transactions")
    }

    func testABackupWithoutReservesStillRestores() throws {
        let source = try makeStore()
        source.context.insert(MoneyTransaction(record: record(1_234, at(3, 3))))
        try source.context.save()
        var payload = try source.backup.makePayload(now: now)
        payload.reserves = nil
        let data = try BackupService.encode(payload)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(json["reserves"], "a backup from before 11.0.0 has no reserves key")
        let target = try makeStore()
        let summary = try target.backup.restore(try BackupService.decode(data))
        XCTAssertEqual(summary.reservesAdded, 0)
        XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 1)
    }

    func testHostileReserveSectionsAreRefusedWhole() throws {
        let duplicate = reserve(5_000)
        let bad: [BackupReserveData] = [
            BackupReserveData(reserves: [duplicate, duplicate]),
            BackupReserveData(reserves: [reserve(0)]),
            BackupReserveData(reserves: [reserve(5_000, title: "")]),
            BackupReserveData(reserves: [reserve(5_000, month: 13)]),
            BackupReserveData(reserves: (0...SpendingReserveRecord.maximumReserves).map { _ in reserve(1) }),
        ]
        for section in bad {
            XCTAssertThrowsError(try section.validate())
            let target = try makeStore()
            var payload = try target.backup.makePayload(now: now)
            payload.reserves = section
            XCTAssertThrowsError(try target.backup.restore(payload))
            XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<SpendingReserve>()), 0)
        }
    }

    func testRestoreStopsAtTheReserveLimit() throws {
        let target = try makeStore()
        for i in 0..<(SpendingReserveRecord.maximumReserves - 1) {
            target.context.insert(SpendingReserve(record: reserve(1, title: "Local \(i)")))
        }
        try target.context.save()
        var payload = try target.backup.makePayload(now: now)
        payload.reserves = BackupReserveData(reserves: [reserve(2, title: "A"), reserve(3, title: "B")])
        let summary = try target.backup.restore(payload)
        XCTAssertEqual(summary.reservesAdded, 1)
        XCTAssertEqual(summary.reservesSkipped, 1)
        XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<SpendingReserve>()), SpendingReserveRecord.maximumReserves)
    }

    func testDeleteAllRemovesReserves() throws {
        let s = try makeStore()
        try s.reserves.save(reserve(5_000), now: now)
        _ = try s.backup.deleteAllData()
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<SpendingReserve>()), 0)
    }

    // MARK: Update from 10.0.0

    func testVersion10StoreMigratesTo11AndKeepsEverything() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "AllowanceStore-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        roots.append(folder)
        let url = folder.appending(path: "TallySeam.store")
        do {
            let schema = Schema(versionedSchema: TallySeamSchemaV10.self)
            let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let context = ModelContext(old)
            context.insert(MoneyTransaction(record: record(4_321, at(3, 2))))
            context.insert(Budget(categoryId: nil, amountMinorUnits: 310_000, currencyCode: "USD", effectiveStartMonth: at(1, 1)))
            context.insert(RecurringBill(title: "Rent", expectedAmountMinorUnits: 150_000, currencyCode: "USD", recurrenceRule: .monthly,
                                         nextDueDate: at(3, 20)))
            context.insert(AppSettings())
            try context.save()
        }
        let s = try makeStore(persistence: try PersistenceService(storeURL: url))
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 1)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<Budget>()), 1)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<RecurringBill>()), 1)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<AppSettings>()), 1)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<SpendingReserve>()), 0, "the update adds an empty table")
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<SavingsGoal>()), 0)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<GoalContribution>()), 0)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<ExchangeRate>()), 0)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<Remittance>()), 0)
        try s.reserves.save(reserve(5_000), now: now)
        let reports = try DailyAllowanceLoader.reports(context: s.context, records: try DailyAllowanceLoader.personalRecords(context: s.context),
                                                       preferredCurrency: "USD", now: now, calendar: calendar,
                                                       preferences: AllowancePreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: "allowance-\(UUID().uuidString)"))))
        XCTAssertEqual(reports.first?.availableMinorUnits, 310_000 - 4_321 - 150_000 - 5_000)
    }

    // MARK: Larger stores

    func testTheCalculationStaysExactAndQuickAt1kTo50kTransactions() {
        for count in [1_000, 10_000, 50_000] {
            var records: [TransactionRecord] = []
            records.reserveCapacity(count)
            var expectedBefore: Int64 = 0, expectedToday: Int64 = 0
            let monthStart = at(3, 1, 0)
            let todayStart = at(3, 10, 0)
            let todayEnd = at(3, 11, 0)
            for i in 0..<count {
                // Spread over 1 January to 31 March, all four types, some refunds and some euros.
                let date = calendar.date(byAdding: .minute, value: (i * 131) % (89 * 24 * 60), to: at(1, 1, 0))!
                let type: TransactionType = [.expense, .expense, .expense, .income, .transfer, .adjustment][i % 6]
                let currency = i % 17 == 0 ? "EUR" : "USD"
                let refund = type == .expense && i % 23 == 0
                let amount = Int64(100 + (i * 37) % 9_900)
                records.append(record(amount, date, type, currency: currency, refund: refund))
                guard type == .expense, currency == "USD", date >= monthStart else { continue }
                let signed = refund ? -amount : amount
                if date < todayStart { expectedBefore += signed } else if date < todayEnd { expectedToday += signed }
            }
            let started = Date()
            let r = evaluate(previousBudget: 300_000, records: records, bills: [bill("Rent", 150_000, due: at(3, 20))],
                             reserves: [reserve(1_000)], rollover: .unspentAndOverspending)
            let elapsed = Date().timeIntervalSince(started)
            print("PERF dailyAllowance records=\(count) seconds=\(String(format: "%.3f", elapsed))")
            XCTAssertEqual(r.spentBeforeTodayMinorUnits, expectedBefore, "\(count) records")
            XCTAssertEqual(r.spentTodayMinorUnits, expectedToday, "\(count) records")
            XCTAssertLessThan(elapsed, 10, "\(count) records")
        }
    }
}
