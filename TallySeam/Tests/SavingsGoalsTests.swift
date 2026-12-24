import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Savings Goals and Forecasting (Momentum Phase 14): progress, plans, projections, the forecast, storage, backup
/// and Delete All. Synthetic data only.
@MainActor
final class SavingsGoalsTests: XCTestCase {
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

    private func goal(_ target: Int64 = 120_000, date: Date? = nil, title: String = "Trip", symbol: String = "airplane",
                      currency: String = "USD") -> SavingsGoalRecord {
        SavingsGoalRecord(title: title, targetMinorUnits: target, currencyCode: currency, targetDate: date, symbol: symbol, createdAt: at(1, 1))
    }

    private func put(_ g: SavingsGoalRecord, _ amount: Int64, _ date: Date, note: String = "") -> GoalContributionRecord {
        GoalContributionRecord(goalId: g.id, amountMinorUnits: amount, date: date, note: note, createdAt: date)
    }

    private func record(_ amount: Int64, _ date: Date, _ type: TransactionType = .expense, bill: UUID? = nil, currency: String = "USD") -> TransactionRecord {
        TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: currency, title: "Synthetic", transactionType: type,
                          recurringBillId: bill)
    }

    // MARK: Progress

    func testSavedIsContributionsMinusWithdrawals() {
        let g = goal()
        let other = goal(title: "Other")
        let p = SavingsPlanService.progress(g, contributions: [put(g, 50_000, at(1, 5)), put(g, -10_000, at(2, 5)), put(other, 99_999, at(2, 1))],
                                            now: now, calendar: calendar)
        XCTAssertEqual(p.savedMinorUnits, 40_000)
        XCTAssertEqual(p.remainingMinorUnits, 80_000)
        XCTAssertEqual(p.contributionCount, 2)
        XCTAssertEqual(p.fraction, 1.0 / 3.0, accuracy: 0.000_1)
        XCTAssertFalse(p.isReached)
        XCTAssertEqual(p.lastContribution, at(2, 5))
    }

    func testThePlanRoundsUpAndCountsThisMonth() {
        let g = goal(100_000, date: at(5, 20))
        let p = SavingsPlanService.progress(g, contributions: [put(g, 1_000, at(1, 5))], now: now, calendar: calendar)
        XCTAssertEqual(p.monthsLeft, 3, "March, April and May")
        XCTAssertEqual(p.neededPerMonthMinorUnits, 33_000, "99,000 / 3")
        let odd = SavingsPlanService.progress(goal(100_000, date: at(5, 20)), contributions: [], now: now, calendar: calendar)
        XCTAssertEqual(odd.neededPerMonthMinorUnits, 33_334, "100,000 / 3 rounded up so the plan reaches the target")
    }

    func testAPassedTargetDateIsSaidPlainly() {
        let g = goal(100_000, date: at(1, 31))
        let p = SavingsPlanService.progress(g, contributions: [], now: now, calendar: calendar)
        XCTAssertEqual(p.monthsLeft, 0)
        XCTAssertTrue(p.isPastTargetDate)
        XCTAssertNil(p.neededPerMonthMinorUnits)
        XCTAssertNotNil(GoalText.plan(p, calendar: calendar))
    }

    func testAReachedGoalNeedsNothingMore() {
        let g = goal(10_000, date: at(6, 1))
        let p = SavingsPlanService.progress(g, contributions: [put(g, 12_000, at(3, 1))], now: now, calendar: calendar)
        XCTAssertTrue(p.isReached)
        XCTAssertEqual(p.remainingMinorUnits, 0)
        XCTAssertEqual(p.neededPerMonthMinorUnits, 0)
        XCTAssertNil(p.projectedCompletion)
        XCTAssertEqual(p.fraction, 1)
    }

    func testThePaceProjectionUsesTheLastThreeMonths() {
        let g = goal(120_000)
        let p = SavingsPlanService.progress(g, contributions: [put(g, 30_000, at(10, 5, year: 2026)), put(g, 10_000, at(1, 15)),
                                                               put(g, 10_000, at(2, 15)), put(g, 10_000, at(3, 5))], now: now, calendar: calendar)
        XCTAssertEqual(p.recentMonthlyPaceMinorUnits, 10_000, "January to March; October is older")
        XCTAssertEqual(p.remainingMinorUnits, 60_000)
        XCTAssertEqual(p.projectedCompletion, at(9, 1, 0), "six more months from March")
        XCTAssertNotNil(GoalText.projection(p, calendar: calendar))
        let idle = SavingsPlanService.progress(g, contributions: [put(g, 30_000, at(10, 5, year: 2026))], now: now, calendar: calendar)
        XCTAssertNil(idle.recentMonthlyPaceMinorUnits)
        XCTAssertNil(idle.projectedCompletion)
    }

    func testWithdrawalsNeverMakeSavedNegative() {
        let g = goal()
        let p = SavingsPlanService.progress(g, contributions: [put(g, 5_000, at(1, 5)), put(g, -9_000, at(1, 6))], now: now, calendar: calendar)
        XCTAssertEqual(p.savedMinorUnits, 0)
    }

    // MARK: Emergency fund

    func testTheEmergencyFundSuggestionComesFromRecordedSpending() throws {
        let records = [record(200_000, at(12, 10, year: 2026)), record(100_000, at(1, 10)), record(150_000, at(2, 10)),
                       record(999_999, at(3, 2)), record(50_000, at(2, 11), .transfer), record(70_000, at(2, 12), .income)]
        let s = try XCTUnwrap(SavingsPlanService.emergencyFund(records: records, currencyCode: "USD", now: now, calendar: calendar))
        XCTAssertEqual(s.monthsUsed, 3, "this month isn't complete; transfers and income never count")
        XCTAssertEqual(s.averageMonthlySpendingMinorUnits, 150_000)
        XCTAssertEqual(s.threeMonthsMinorUnits, 450_000)
        XCTAssertEqual(s.sixMonthsMinorUnits, 900_000)
        XCTAssertNil(SavingsPlanService.emergencyFund(records: Array(records.prefix(2)), currencyCode: "USD", now: now, calendar: calendar))
    }

    // MARK: Forecast

    private func bill(_ amount: Int64?, due: Date, rule: RecurrenceRule = .monthly, currency: String = "USD") -> ForecastBillInput {
        ForecastBillInput(id: UUID(), expectedAmountMinorUnits: amount, currencyCode: currency, rule: rule, customIntervalDays: nil,
                          nextDueDate: due, isActive: true)
    }

    private var history: [TransactionRecord] {
        let rent = UUID()
        return [
            record(300_000, at(12, 1, year: 2026), .income), record(300_000, at(1, 1), .income), record(330_000, at(2, 1), .income),
            record(90_000, at(12, 9, year: 2026)), record(120_000, at(1, 9)), record(90_000, at(2, 9)),
            record(150_000, at(1, 3), bill: rent), record(150_000, at(2, 3), bill: rent),
        ]
    }

    func testTheForecastUsesRecentAveragesAndScheduledBills() {
        let f = CashFlowForecastService.forecast(records: history, bills: [bill(150_000, due: at(3, 3)), bill(2_000, due: at(3, 4), rule: .weekly),
                                                                          bill(nil, due: at(3, 5)), bill(5_000, due: at(3, 6), currency: "EUR")],
                                                 goalPlansPerMonthMinorUnits: 25_000, currencyCode: "USD", now: now, calendar: calendar, monthsAhead: 3)
        XCTAssertEqual(f.basedOnMonths, 3)
        XCTAssertEqual(f.averageIncomeMinorUnits, 310_000)
        XCTAssertEqual(f.averageEverydaySpendingMinorUnits, 100_000, "bill payments aren't everyday spending")
        XCTAssertEqual(f.months.count, 3)
        XCTAssertEqual(f.months[0].billsMinorUnits, 150_000 + 4 * 2_000, "rent plus the weekly bill on 4, 11, 18 and 25 March")
        XCTAssertEqual(f.months[1].billsMinorUnits, 150_000 + 5 * 2_000, "rent plus the weekly bill on 1, 8, 15, 22 and 29 April")
        XCTAssertEqual(f.months[0].netMinorUnits, 310_000 - 100_000 - 158_000)
        XCTAssertEqual(f.months[0].goalsMinorUnits, 0, "goals only when chosen")
        XCTAssertEqual(f.otherCurrencyBillCount, 1)
        XCTAssertEqual(f.billsWithoutAmount, 1)
        XCTAssertEqual(f.months[2].cumulativeMinorUnits, f.months.map(\.netMinorUnits).reduce(0, +))
    }

    func testWeeklyBillsAreCountedPerMonth() {
        let weekly = bill(2_000, due: at(3, 4), rule: .weekly)
        XCTAssertEqual(CashFlowForecastService.occurrences(weekly, in: calendar.monthRange(containing: at(3, 1)), calendar: calendar), 4)
        XCTAssertEqual(CashFlowForecastService.occurrences(weekly, in: calendar.monthRange(containing: at(4, 1)), calendar: calendar), 5)
        let overdue = bill(1_000, due: at(1, 15))
        XCTAssertEqual(CashFlowForecastService.occurrences(overdue, in: calendar.monthRange(containing: at(3, 1)), calendar: calendar), 1,
                       "the schedule rolls on")
    }

    // MARK: Overdue bills (RA-29)

    private func billForecast(_ bills: [ForecastBillInput], records: [TransactionRecord] = [], now: Date? = nil, months: Int = 3) -> CashFlowForecast {
        CashFlowForecastService.forecast(records: records, bills: bills, goalPlansPerMonthMinorUnits: 0, currencyCode: "USD", now: now ?? self.now,
                                         calendar: calendar, monthsAhead: months)
    }

    func testDueDatesOfEarlierMonthsAreOwedThisMonthOnce() {
        // Due on January 15 and never paid: January, February and (on March 10 not yet due) March.
        let rent = bill(10_000, due: at(1, 15))
        let f = billForecast([rent], now: at(3, 10))
        XCTAssertEqual(f.months.map(\.billsMinorUnits), [30_000, 10_000, 10_000], "two that passed and one to come, then one a month")
        XCTAssertEqual(f.months.map(\.overdueBillsMinorUnits), [20_000, 0, 0])
        XCTAssertEqual(f.overdueBills, [ForecastOverdueBill(billId: rent.id, since: at(1, 15), occurrences: 2, amountMinorUnits: 20_000)])
        let later = billForecast([rent], now: at(3, 16))
        XCTAssertEqual(later.months[0].overdueBillsMinorUnits, 30_000, "March's date has passed too")
        XCTAssertEqual(later.months[0].billsMinorUnits, 30_000, "the same total: a date that passes is not a new amount")
    }

    func testABillDueTodayIsNotOverdue() {
        XCTAssertTrue(billForecast([bill(10_000, due: at(3, 10, 8))], now: at(3, 10, 20)).overdueBills.isEmpty)
        XCTAssertEqual(billForecast([bill(10_000, due: at(3, 10, 8))], now: at(3, 11, 0)).overdueBills.count, 1)
    }

    func testAnOverdueBillAcrossTheYear() {
        let insurance = bill(60_000, due: at(12, 20, year: 2026), rule: .yearly), phone = bill(5_000, due: at(11, 30, year: 2026)), once = bill(7_500, due: at(12, 31, year: 2026), rule: .once)
        let f = billForecast([insurance, phone, once], now: at(1, 5), months: 12)
        XCTAssertEqual(f.overdueBills.map(\.occurrences), [2, 1, 1], "November and December, then the yearly one and the one-time one")
        XCTAssertEqual(f.months[0].overdueBillsMinorUnits, 77_500)
        XCTAssertEqual(f.months[0].billsMinorUnits, 82_500)
        XCTAssertEqual(f.months[11].billsMinorUnits, 65_000, "the yearly bill comes back in December")
        let year: Int64 = f.months.map(\.billsMinorUnits).clampedSum()
        XCTAssertEqual(year, 197_500, "two yearly payments, fourteen monthly ones and the one-time bill")
    }

    func testPayingAnOverdueBillLeavesTheForecastUnchanged() {
        let id = UUID()
        func rent(_ due: Date) -> ForecastBillInput {
            ForecastBillInput(id: id, expectedAmountMinorUnits: 10_000, currencyCode: "USD", rule: .monthly, customIntervalDays: 15, nextDueDate: due, isActive: true)
        }
        let paid = TransactionRecord(transactionDate: at(3, 10), amountMinorUnits: 10_000, currencyCode: "USD", title: "Synthetic", transactionType: .expense,
                                     recurringBillId: id)
        let before = billForecast([rent(at(2, 15))], now: at(3, 10)), after = billForecast([rent(at(3, 15))], records: [paid], now: at(3, 10))
        XCTAssertEqual(before.months.map(\.cumulativeMinorUnits), after.months.map(\.cumulativeMinorUnits))
        XCTAssertEqual(after.months[0].paidBillsMinorUnits, 10_000)
        XCTAssertEqual(after.months[0].overdueBillsMinorUnits, 0)
        XCTAssertTrue(after.overdueBills.isEmpty)
    }

    func testCancelledFinishedAndForeignBillsAreNotOwed() {
        var cancelled = bill(9_000, due: at(1, 15)), finished = bill(8_000, due: at(1, 20), rule: .once)
        cancelled.isActive = false; finished.isActive = false
        let unknown = bill(nil, due: at(2, 1))
        let f = billForecast([cancelled, finished, bill(4_000, due: at(2, 3), currency: "EUR"), unknown], now: at(3, 10))
        XCTAssertEqual(f.months[0].billsMinorUnits, 0)
        XCTAssertEqual(f.overdueBills.map(\.billId), [unknown.id], "still found, although it can't be counted")
        XCTAssertNil(f.overdueBills.first?.amountMinorUnits)
        XCTAssertEqual(f.billsWithoutAmount, 1)
        XCTAssertEqual(f.otherCurrencyBillCount, 1)
    }

    func testWhatIfChangesOnlyTheForecast() {
        let base = CashFlowForecastService.forecast(records: history, bills: [], goalPlansPerMonthMinorUnits: 25_000, currencyCode: "USD", now: now,
                                                    calendar: calendar, monthsAhead: 3)
        let scenario = ForecastScenario(spendLessPercent: 10, extraIncomePerMonthMinorUnits: 20_000, oneOffExpenseMinorUnits: 50_000,
                                        oneOffMonthIndex: 1, includeGoalPlans: true)
        let what = CashFlowForecastService.forecast(records: history, bills: [], goalPlansPerMonthMinorUnits: 25_000, currencyCode: "USD", now: now,
                                                    calendar: calendar, monthsAhead: 3, scenario: scenario)
        XCTAssertEqual(what.months[0].everydaySpendingMinorUnits, 90_000)
        XCTAssertEqual(what.months[0].incomeMinorUnits, 330_000)
        XCTAssertEqual(what.months[0].goalsMinorUnits, 25_000)
        XCTAssertEqual(what.months[0].oneOffMinorUnits, 0)
        XCTAssertEqual(what.months[1].oneOffMinorUnits, 50_000)
        XCTAssertEqual(what.months[1].netMinorUnits, 330_000 - 90_000 - 25_000 - 50_000)
        XCTAssertEqual(what.averageIncomeMinorUnits, base.averageIncomeMinorUnits, "the averages from records don't change")
        let capped = ForecastScenario(spendLessPercent: 500, extraIncomePerMonthMinorUnits: -5, oneOffExpenseMinorUnits: -5)
        let safe = CashFlowForecastService.forecast(records: history, bills: [], goalPlansPerMonthMinorUnits: 0, currencyCode: "USD", now: now,
                                                    calendar: calendar, monthsAhead: 99, scenario: capped)
        XCTAssertEqual(safe.months.count, CashFlowForecastService.maximumMonths)
        XCTAssertEqual(safe.months[0].everydaySpendingMinorUnits, 10_000, "at most 90% less")
        XCTAssertEqual(safe.months[0].incomeMinorUnits, 310_000, "negative extras are ignored")
    }

    func testWithoutHistoryOnlyBillsAreForecast() {
        let f = CashFlowForecastService.forecast(records: [], bills: [bill(10_000, due: at(3, 20))], goalPlansPerMonthMinorUnits: 0,
                                                 currencyCode: "USD", now: now, calendar: calendar, monthsAhead: 1)
        XCTAssertFalse(f.hasHistory)
        XCTAssertEqual(f.months.first?.netMinorUnits, -10_000)
    }

    func testTheForecastStaysQuickAt1kTo50kTransactions() {
        for count in [1_000, 10_000, 50_000] {
            let records = (0..<count).map { i in
                record(Int64(100 + (i * 31) % 50_000), calendar.date(byAdding: .hour, value: -(i * 3) % (365 * 24), to: now)!,
                       i % 9 == 0 ? .income : .expense)
            }
            let started = Date()
            let f = CashFlowForecastService.forecast(records: records, bills: [bill(150_000, due: at(3, 3))], goalPlansPerMonthMinorUnits: 0,
                                                     currencyCode: "USD", now: now, calendar: calendar, monthsAhead: 12)
            let elapsed = Date().timeIntervalSince(started)
            print("PERF forecast records=\(count) seconds=\(String(format: "%.3f", elapsed))")
            XCTAssertEqual(f.months.count, 12)
            XCTAssertLessThan(elapsed, 10, "\(count) records")
        }
    }

    // MARK: Storage

    private struct Store {
        let persistence: PersistenceService
        let goals: SavingsGoalRepository
        let backup: BackupService
        @MainActor var context: ModelContext { persistence.context }
    }

    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        let folder = FileManager.default.temporaryDirectory.appending(path: "GoalReceipts-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        return Store(persistence: p, goals: SavingsGoalRepository(context: p.context),
                     backup: BackupService(context: p.context, storage: ReceiptStorageService(rootURL: folder)))
    }

    func testSavingAGoalChecksItAndKeepsWhenItWasMade() throws {
        let s = try makeStore()
        let saved = try s.goals.save(goal(title: "  Summer trip "), now: at(2, 1))
        XCTAssertEqual(saved.title, "Summer trip")
        XCTAssertEqual(saved.createdAt, at(2, 1))
        var edited = saved
        edited.targetMinorUnits = 200_000
        edited.createdAt = at(3, 9)
        try s.goals.save(edited, now: at(3, 1))
        let all = try s.goals.goals()
        XCTAssertEqual(all.count, 1)
        XCTAssertEqual(all.first?.targetMinorUnits, 200_000)
        XCTAssertEqual(all.first?.createdAt, at(2, 1), "an edit can't change when it was made")
        let bad: [(SavingsGoalRecord, SavingsGoalError)] = [
            (goal(title: " "), .missingTitle), (goal(title: String(repeating: "x", count: 61)), .titleTooLong), (goal(0), .invalidTarget),
            (goal(CurrencyMath.maximumMinorUnits + 1), .invalidTarget), (goal(currency: "usd"), .invalidCurrency), (goal(symbol: "trash"), .invalidSymbol),
        ]
        for (candidate, expected) in bad {
            XCTAssertThrowsError(try s.goals.save(candidate, now: now)) { XCTAssertEqual($0 as? SavingsGoalError, expected) }
        }
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "a goal is never a transaction")
    }

    func testContributionsAreCheckedAndNeverOverdrawn() throws {
        let s = try makeStore()
        let g = try s.goals.save(goal(), now: now)
        try s.goals.addContribution(put(g, 5_000, at(3, 1), note: "  first  "), now: now)
        XCTAssertEqual(try s.goals.contributions(goalId: g.id).first?.note, "first")
        XCTAssertThrowsError(try s.goals.addContribution(put(g, -6_000, at(3, 2)), now: now)) {
            XCTAssertEqual($0 as? SavingsGoalError, .withdrawalTooLarge)
        }
        XCTAssertNoThrow(try s.goals.addContribution(put(g, -5_000, at(3, 2)), now: now))
        XCTAssertThrowsError(try s.goals.addContribution(put(g, 0, at(3, 2)), now: now)) { XCTAssertEqual($0 as? SavingsGoalError, .invalidAmount) }
        XCTAssertThrowsError(try s.goals.addContribution(put(g, 1, at(3, 2), note: String(repeating: "n", count: 121)), now: now)) {
            XCTAssertEqual($0 as? SavingsGoalError, .noteTooLong)
        }
        XCTAssertThrowsError(try s.goals.addContribution(put(goal(), 100, at(3, 2)), now: now)) { XCTAssertEqual($0 as? SavingsGoalError, .notFound) }
        XCTAssertEqual(try s.goals.contributions().count, 2)
    }

    func testArchivingAndDeletingAGoal() throws {
        let s = try makeStore()
        let g = try s.goals.save(goal(), now: now)
        let keep = try s.goals.save(goal(title: "Keep"), now: now)
        try s.goals.addContribution(put(g, 5_000, at(3, 1)), now: now)
        try s.goals.addContribution(put(keep, 7_000, at(3, 1)), now: now)
        try s.goals.setArchived(true, goalId: g.id, now: at(3, 9))
        XCTAssertEqual(try s.goals.goals().first { $0.id == g.id }?.archivedAt, at(3, 9))
        try s.goals.setArchived(false, goalId: g.id, now: at(3, 10))
        XCTAssertNil(try s.goals.goals().first { $0.id == g.id }?.archivedAt)
        try s.goals.delete(goalId: g.id)
        XCTAssertEqual(try s.goals.goals().map(\.id), [keep.id])
        XCTAssertEqual(try s.goals.contributions().map(\.goalId), [keep.id], "its contributions go with it, others stay")
        XCTAssertThrowsError(try s.goals.delete(goalId: g.id)) { XCTAssertEqual($0 as? SavingsGoalError, .notFound) }
    }

    func testGoalsRoundTripThroughABackupOnce() throws {
        let source = try makeStore()
        let g = try source.goals.save(goal(date: at(9, 1)), now: now)
        try source.goals.addContribution(put(g, 5_000, at(3, 1), note: "Synthetic"), now: now)
        try source.goals.addContribution(put(g, -1_000, at(3, 2)), now: now)
        let data = try BackupService.encode(try source.backup.makePayload(now: now))

        let target = try makeStore()
        let summary = try target.backup.restore(try BackupService.decode(data))
        XCTAssertEqual(summary.goalsAdded, 1)
        XCTAssertEqual(summary.goalContributionsAdded, 2)
        XCTAssertEqual(try target.goals.goals(), try source.goals.goals())
        XCTAssertEqual(Set(try target.goals.contributions()), Set(try source.goals.contributions()))
        let again = try target.backup.restore(try BackupService.decode(data))
        XCTAssertEqual(again.goalsAdded, 0)
        XCTAssertEqual(again.goalContributionsAdded, 0)
        XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0)
    }

    func testHostileGoalSectionsAreRefusedWhole() throws {
        let g = goal()
        let bad: [BackupGoalData] = [
            BackupGoalData(goals: [g, g]),
            BackupGoalData(goals: [goal(0)]),
            BackupGoalData(goals: [goal(symbol: "not.a.symbol")]),
            BackupGoalData(goals: [g], contributions: [put(goal(), 100, at(3, 1))]),
            BackupGoalData(goals: [g], contributions: [put(g, 0, at(3, 1))]),
            BackupGoalData(goals: (0...SavingsGoalRecord.maximumGoals).map { _ in goal() }),
        ]
        for section in bad {
            XCTAssertThrowsError(try section.validate())
            let target = try makeStore()
            var payload = try target.backup.makePayload(now: now)
            payload.goals = section
            XCTAssertThrowsError(try target.backup.restore(payload))
            XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<SavingsGoal>()), 0)
        }
    }

    func testABackupWithoutGoalsHasNoGoalsKey() throws {
        let s = try makeStore()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: try BackupService.encode(try s.backup.makePayload(now: now))) as? [String: Any])
        XCTAssertNil(object["goals"])
    }

    func testDeleteAllRemovesGoalsAndContributions() throws {
        let s = try makeStore()
        let g = try s.goals.save(goal(), now: now)
        try s.goals.addContribution(put(g, 5_000, at(3, 1)), now: now)
        _ = try s.backup.deleteAllData()
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<SavingsGoal>()), 0)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<GoalContribution>()), 0)
    }
}
