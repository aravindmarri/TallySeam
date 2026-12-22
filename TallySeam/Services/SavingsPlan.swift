import Foundation

// Savings Goals and Forecasting (Momentum Phase 14).
//
// Two kinds of figures, never mixed:
// - **Records**: what has been put toward a goal (the user's contributions) and past income and spending.
// - **Plans and projections**: what a goal needs per month, when it would be reached at the current pace, and a
//   cash-flow forecast. Each is labelled as such on screen, worked out from records each time and never stored.
// All arithmetic is clamped Int64 minor units in one currency; nothing is converted.

// MARK: Goal progress

struct GoalProgress: Equatable, Sendable, Identifiable {
    var goal: SavingsGoalRecord
    /// Contributions minus withdrawals, never below zero.
    var savedMinorUnits: Int64
    var remainingMinorUnits: Int64
    var contributionCount: Int
    var lastContribution: Date?
    /// Whole months from this month to the target date's month, this month included. nil without a target date.
    var monthsLeft: Int?
    /// Plan: what's still needed spread over the months left, rounded **up** so the plan reaches the target.
    var neededPerMonthMinorUnits: Int64?
    /// Projection: contributions over the last three months ÷ 3, rounded down. nil when none.
    var recentMonthlyPaceMinorUnits: Int64?
    /// Projection: the month the target would be reached at that pace. nil without a pace or once reached.
    var projectedCompletion: Date?
    var id: UUID { goal.id }

    var fraction: Double { goal.targetMinorUnits > 0 ? min(1, Double(savedMinorUnits) / Double(goal.targetMinorUnits)) : 0 }
    var isReached: Bool { savedMinorUnits >= goal.targetMinorUnits }
    /// The target date has passed and the goal isn't reached.
    var isPastTargetDate: Bool { monthsLeft == 0 && !isReached }
}

struct EmergencyFundSuggestion: Equatable, Sendable {
    var currencyCode: String
    /// Average spending per month over the months used, rounded down.
    var averageMonthlySpendingMinorUnits: Int64
    var monthsUsed: Int
    var threeMonthsMinorUnits: Int64
    var sixMonthsMinorUnits: Int64
}

enum SavingsPlanService {
    static func progress(_ goal: SavingsGoalRecord, contributions: [GoalContributionRecord], now: Date, calendar: Calendar) -> GoalProgress {
        let mine = contributions.filter { $0.goalId == goal.id }
        let saved = max(0, mine.map(\.amountMinorUnits).clampedSum())
        let target = CurrencyMath.clampedAmount(goal.targetMinorUnits)
        let remaining = max(0, target.subtractingClamped(saved))
        var p = GoalProgress(goal: goal, savedMinorUnits: saved, remainingMinorUnits: remaining, contributionCount: mine.count,
                             lastContribution: mine.map(\.date).max())

        let thisMonth = calendar.monthRange(containing: now).start
        if let targetDate = goal.targetDate {
            let targetMonth = calendar.monthRange(containing: targetDate).start
            let months = calendar.dateComponents([.month], from: thisMonth, to: targetMonth).month ?? 0
            p.monthsLeft = targetMonth < thisMonth ? 0 : months + 1
            if let left = p.monthsLeft, left > 0, remaining > 0 {
                let l = Int64(left)
                p.neededPerMonthMinorUnits = remaining / l + (remaining % l == 0 ? 0 : 1)
            } else if remaining == 0 {
                p.neededPerMonthMinorUnits = 0
            }
        }

        // Pace: the last three months, this month included up to now.
        if let paceStart = calendar.date(byAdding: .month, value: -2, to: thisMonth) {
            let recent = mine.filter { $0.date >= paceStart && $0.date <= now }.map(\.amountMinorUnits).clampedSum()
            if recent > 0 {
                let pace = recent / 3
                p.recentMonthlyPaceMinorUnits = pace
                if remaining > 0, pace > 0 {
                    let monthsNeeded = remaining / pace + (remaining % pace == 0 ? 0 : 1)
                    if monthsNeeded <= 1_200 {
                        p.projectedCompletion = calendar.date(byAdding: .month, value: Int(monthsNeeded), to: thisMonth)
                    }
                }
            }
        }
        return p
    }

    /// Three and six months of average spending, from the last six complete months that had any spending (at least
    /// three). Same rules as every total; transfers never count.
    static func emergencyFund(records: [TransactionRecord], currencyCode: String, now: Date, calendar: Calendar) -> EmergencyFundSuggestion? {
        let finance = FinanceCalculationService(calendar: calendar)
        let thisMonth = calendar.monthRange(containing: now).start
        var totals: [Int64] = []
        for offset in 1...6 {
            guard let start = calendar.date(byAdding: .month, value: -offset, to: thisMonth) else { continue }
            let spent = finance.summary(of: records, in: calendar.monthRange(containing: start), currencyCode: currencyCode).expenseMinorUnits
            if spent > 0 { totals.append(spent) }
        }
        guard totals.count >= 3 else { return nil }
        let average = totals.clampedSum() / Int64(totals.count)
        return EmergencyFundSuggestion(currencyCode: currencyCode, averageMonthlySpendingMinorUnits: average, monthsUsed: totals.count,
                                       threeMonthsMinorUnits: average.multipliedClamped(by: 3), sixMonthsMinorUnits: average.multipliedClamped(by: 6))
    }
}

// MARK: Cash-flow forecast

/// What-if changes the user tries. Nothing here is saved.
struct ForecastScenario: Equatable, Sendable {
    /// Everyday spending this much lower, 0...90.
    var spendLessPercent = 0
    /// Extra income each month.
    var extraIncomePerMonthMinorUnits: Int64 = 0
    /// One extra expense in a given month of the forecast (0 = the first month).
    var oneOffExpenseMinorUnits: Int64 = 0
    var oneOffMonthIndex = 0
    /// Also set aside what active goals need each month.
    var includeGoalPlans = false

    static let none = ForecastScenario()
}

struct ForecastMonth: Equatable, Sendable, Identifiable {
    var monthStart: Date
    var incomeMinorUnits: Int64
    var everydaySpendingMinorUnits: Int64
    var billsMinorUnits: Int64
    var goalsMinorUnits: Int64
    var oneOffMinorUnits: Int64
    var netMinorUnits: Int64
    /// Net of this month and the ones before it in the forecast.
    var cumulativeMinorUnits: Int64
    var id: Date { monthStart }
}

struct CashFlowForecast: Equatable, Sendable {
    var currencyCode: String
    /// Complete months the averages come from (up to three, those with any income or spending).
    var basedOnMonths: Int
    var averageIncomeMinorUnits: Int64
    /// Spending not linked to a bill, per month on average.
    var averageEverydaySpendingMinorUnits: Int64
    var months: [ForecastMonth]
    /// Bills in other currencies, left out.
    var otherCurrencyBillCount: Int
    /// Bills without an expected amount, left out.
    var billsWithoutAmount: Int

    var hasHistory: Bool { basedOnMonths > 0 }
}

struct ForecastBillInput: Equatable, Sendable {
    var id: UUID
    var expectedAmountMinorUnits: Int64?
    var currencyCode: String
    var rule: RecurrenceRule
    var customIntervalDays: Int?
    var nextDueDate: Date
    var isActive: Bool
}

extension RecurringBill {
    var forecastInput: ForecastBillInput {
        ForecastBillInput(id: id, expectedAmountMinorUnits: expectedAmountMinorUnits, currencyCode: currencyCode, rule: recurrenceRule,
                          customIntervalDays: scheduleInterval, nextDueDate: nextDueDate, isActive: isActive)
    }
}

enum CashFlowForecastService {
    static let maximumMonths = 12

    /// Forecast for `monthsAhead` months starting with the current month. The current month's figures are the full
    /// month's averages; records already made this month aren't subtracted, so it's a plan for a typical month. Its bills
    /// are the ones already paid this month and the ones still due, so paying a bill never changes the projection.
    /// `loanPaymentsWithReminder` are payments of loans whose reminder is one of `bills`, recorded without it: they
    /// are bill payments too, not everyday spending on top of the bill.
    static func forecast(records: [TransactionRecord], bills: [ForecastBillInput], goalPlansPerMonthMinorUnits: Int64, currencyCode: String,
                         now: Date, calendar: Calendar, monthsAhead: Int, scenario: ForecastScenario = .none,
                         loanPaymentsWithReminder: Set<UUID> = []) -> CashFlowForecast {
        let finance = FinanceCalculationService(calendar: calendar)
        let thisMonth = calendar.monthRange(containing: now).start

        // Averages from the last three complete months that had any activity in this currency.
        var incomes: [Int64] = [], everyday: [Int64] = []
        let everydayRecords = records.filter { $0.recurringBillId == nil && !loanPaymentsWithReminder.contains($0.id) }
        let billRecords = records.filter { $0.recurringBillId != nil || loanPaymentsWithReminder.contains($0.id) }
        let paidThisMonth = max(0, finance.summary(of: billRecords, in: calendar.monthRange(containing: now), currencyCode: currencyCode).expenseMinorUnits)
        for offset in 1...3 {
            guard let start = calendar.date(byAdding: .month, value: -offset, to: thisMonth) else { continue }
            let range = calendar.monthRange(containing: start)
            let all = finance.summary(of: records, in: range, currencyCode: currencyCode)
            guard all.incomeMinorUnits != 0 || all.expenseMinorUnits != 0 else { continue }
            incomes.append(max(0, all.incomeMinorUnits))
            everyday.append(max(0, finance.summary(of: everydayRecords, in: range, currencyCode: currencyCode).expenseMinorUnits))
        }
        let count = Int64(max(1, incomes.count))
        let averageIncome = incomes.clampedSum() / count
        let averageEveryday = everyday.clampedSum() / count

        let percent = Int64(min(90, max(0, scenario.spendLessPercent)))
        let adjustedEveryday = averageEveryday.subtractingClamped(averageEveryday.multipliedClamped(by: percent) / 100)
        let income = averageIncome.addingClamped(max(0, CurrencyMath.clampedAmount(scenario.extraIncomePerMonthMinorUnits)))
        let goals = scenario.includeGoalPlans ? max(0, goalPlansPerMonthMinorUnits) : 0

        var months: [ForecastMonth] = []
        var cumulative: Int64 = 0
        let ahead = min(maximumMonths, max(1, monthsAhead))
        let active = bills.filter(\.isActive)
        for index in 0..<ahead {
            guard let start = calendar.date(byAdding: .month, value: index, to: thisMonth) else { break }
            let range = calendar.monthRange(containing: start)
            let stillDue = active.filter { $0.currencyCode == currencyCode }
                .map { occurrences($0, in: range, calendar: calendar).multipliedClamped(by: CurrencyMath.clampedAmount($0.expectedAmountMinorUnits ?? 0)) }
                .clampedSum()
            let billTotal = index == 0 ? stillDue.addingClamped(paidThisMonth) : stillDue
            let oneOff = index == scenario.oneOffMonthIndex ? max(0, CurrencyMath.clampedAmount(scenario.oneOffExpenseMinorUnits)) : 0
            let net = income.subtractingClamped(adjustedEveryday).subtractingClamped(billTotal).subtractingClamped(goals).subtractingClamped(oneOff)
            cumulative = cumulative.addingClamped(net)
            months.append(ForecastMonth(monthStart: range.start, incomeMinorUnits: income, everydaySpendingMinorUnits: adjustedEveryday,
                                        billsMinorUnits: billTotal, goalsMinorUnits: goals, oneOffMinorUnits: oneOff, netMinorUnits: net,
                                        cumulativeMinorUnits: cumulative))
        }
        return CashFlowForecast(currencyCode: currencyCode, basedOnMonths: incomes.count, averageIncomeMinorUnits: averageIncome,
                                averageEverydaySpendingMinorUnits: averageEveryday, months: months,
                                otherCurrencyBillCount: active.filter { $0.currencyCode != currencyCode }.count,
                                billsWithoutAmount: active.filter { $0.currencyCode == currencyCode && $0.expectedAmountMinorUnits == nil }.count)
    }

    /// How many times a bill falls due inside `range`, following its schedule from its next due date (at most 31).
    static func occurrences(_ bill: ForecastBillInput, in range: DateRange, calendar: Calendar) -> Int64 {
        var due = bill.nextDueDate
        var count: Int64 = 0
        var steps = 0
        while due < range.end && steps < 1_000 {
            if due >= range.start { count += 1 }
            if count >= 31 { break }
            guard let next = BillSchedule.nextDueDate(after: due, rule: bill.rule, customIntervalDays: bill.customIntervalDays, calendar: calendar),
                  next > due else { break }
            due = next
            steps += 1
        }
        return count
    }
}
