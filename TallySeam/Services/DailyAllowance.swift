import Foundation

// Tally Daily Allowance (Momentum Phase 11): how much can be spent today and still stay within this
// month's overall budget, after upcoming bills and money set aside.
//
// Everything in this file is pure and deterministic: no SwiftData, no clock. Every figure comes from
// stored records with the same rules as every other total (expenses only, refunds subtract, transfers
// and adjustments never count, one currency at a time, nothing converted). A projection is labelled as
// one and never stored or counted.
//
// A payment of a bill or subscription is spending of the month, not of the day it happens to be paid on. While bills
// are set aside, paying one releases what was set aside for it (its due date moves on) and takes off what was really
// paid, once, from what's available. So paying a bill never makes today look overspent, and a bill that cost more or
// less than expected changes every day that is left by the same share.

// MARK: Inputs

/// How last month's result carries into this month. Derived from last month's records each time, so
/// nothing is stored and it can be turned off at any moment.
enum AllowanceRolloverMode: String, CaseIterable, Identifiable, Codable, Sendable {
    /// Each month starts from its own budget.
    case off
    /// Money left over last month is added; overspending is not carried.
    case unspentOnly
    /// Money left over is added and overspending is taken off.
    case unspentAndOverspending

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: "Don't carry over"
        case .unspentOnly: "Carry over what's left"
        case .unspentAndOverspending: "Carry over what's left and any overspending"
        }
    }
}

/// A bill as the allowance needs it: its next due date and expected amount, nothing else.
struct AllowanceBillInput: Hashable, Sendable, Identifiable {
    var id: UUID
    var title: String
    var expectedAmountMinorUnits: Int64?
    var currencyCode: String
    var rule: RecurrenceRule
    var customIntervalDays: Int?
    var nextDueDate: Date
    var isActive: Bool
}

extension RecurringBill {
    var allowanceInput: AllowanceBillInput {
        AllowanceBillInput(id: id, title: title, expectedAmountMinorUnits: expectedAmountMinorUnits, currencyCode: currencyCode,
                           rule: recurrenceRule, customIntervalDays: scheduleInterval, nextDueDate: nextDueDate, isActive: isActive)
    }
}

struct DailyAllowanceInput: Sendable {
    /// The moment "today" is taken from.
    var now: Date
    var calendar: Calendar
    var currencyCode: String
    /// The active overall monthly budget in `currencyCode` that applies to this month, if any.
    var monthlyBudgetMinorUnits: Int64?
    /// The overall budget that applied last month, for carrying over. nil when there wasn't one.
    var previousMonthBudgetMinorUnits: Int64?
    /// Personal records (a split expense counts only the user's share), all currencies.
    var records: [TransactionRecord]
    var bills: [AllowanceBillInput]
    /// Money set aside, any month and currency; only this month's in `currencyCode` are used.
    var reserves: [SpendingReserveRecord]
    var rollover: AllowanceRolloverMode = .off
    var includeBills = true
}

// MARK: Results

struct AllowanceBillLine: Hashable, Sendable, Identifiable {
    var billId: UUID
    var title: String
    var dueDate: Date
    /// nil when the bill has no expected amount, so it can't be included.
    var amountMinorUnits: Int64?
    var isOverdue: Bool
    var id: String { "\(billId.uuidString)-\(dueDate.timeIntervalSinceReferenceDate)" }
}

/// One line of the calculation, shown in order so every figure can be followed.
struct AllowanceStep: Hashable, Sendable, Identifiable {
    enum Kind: String, Sendable {
        case budget, rollover, spentBeforeToday, spentLater, billsPaidToday, bills, reserves, available, days, allowance, spentToday, leftToday
    }
    var kind: Kind
    var label: String
    /// Signed: a deduction is negative. For `.days` this is a count of days, not money.
    var value: Int64
    var isMoney: Bool { kind != .days }
    var id: Kind { kind }
}

enum AllowanceStatus: Equatable, Sendable {
    /// Within today's allowance.
    case onTrack
    /// More spent today than today's allowance; the rest of the month is still within budget.
    case overToday
    /// The budget is used up once bills and reserves are taken off.
    case budgetUsedUp
}

/// "At this pace" estimate. Clearly a projection: never stored, never counted.
struct AllowanceProjection: Equatable, Sendable {
    /// Completed days this month the pace is based on.
    var basedOnDays: Int
    /// Average spending per completed day, bill payments left out, rounded down.
    var averagePerDayMinorUnits: Int64
    /// Spending by the end of the month if the average continues, plus bills still to come.
    var projectedMonthMinorUnits: Int64
    /// `projectedMonthMinorUnits` minus the budget (with carry-over): positive means over.
    var differenceFromBudgetMinorUnits: Int64
}

struct DailyAllowanceReport: Equatable, Sendable {
    enum State: Equatable, Sendable {
        /// No overall monthly budget in this currency, so there's nothing to divide.
        case needsBudget
        case measured
    }

    var state: State
    var currencyCode: String
    var today: DayKey
    var month: DateRange
    var daysInMonth: Int
    /// Today and the days after it in this month.
    var daysLeft: Int
    var budgetMinorUnits: Int64 = 0
    var rolloverMinorUnits: Int64 = 0
    var spentBeforeTodayMinorUnits: Int64 = 0
    /// Spending today that isn't a bill payment, or all of it when bills aren't set aside.
    var spentTodayMinorUnits: Int64 = 0
    /// Bills and subscriptions paid today, while bills are set aside. Taken off what's available for the month instead
    /// of off today's share.
    var billsPaidTodayMinorUnits: Int64 = 0
    /// The part of `spentBeforeTodayMinorUnits` that paid bills. A pace for ordinary days leaves it out.
    var billsPaidBeforeTodayMinorUnits: Int64 = 0
    /// Expenses already recorded with a date later this month (entered ahead of time). Taken off what's
    /// available, so money already committed isn't offered again.
    var spentLaterThisMonthMinorUnits: Int64 = 0
    var upcomingBills: [AllowanceBillLine] = []
    var billsMinorUnits: Int64 = 0
    var reserves: [SpendingReserveRecord] = []
    var reservedMinorUnits: Int64 = 0
    /// Budget + carry-over − spent before today − recorded for later − bills paid today − bills − reserves. Negative
    /// when used up.
    var availableMinorUnits: Int64 = 0
    /// What can be spent today: what's available spread evenly over the days left, rounded down.
    var dailyAllowanceMinorUnits: Int64 = 0
    /// Today's allowance minus what was spent today. Negative when over.
    var leftTodayMinorUnits: Int64 = 0
    var projection: AllowanceProjection?
    /// Expenses this month in other currencies: never converted, never included.
    var otherCurrencyExpenseCount = 0
    /// Bills due this month in another currency.
    var otherCurrencyBillCount = 0
    /// Bills overdue since before this month: probably paid but not marked, so not included.
    var staleOverdueBills: [AllowanceBillLine] = []
    var steps: [AllowanceStep] = []

    var spentThisMonthMinorUnits: Int64 {
        spentBeforeTodayMinorUnits.addingClamped(billsPaidTodayMinorUnits).addingClamped(spentTodayMinorUnits)
            .addingClamped(spentLaterThisMonthMinorUnits)
    }

    var status: AllowanceStatus {
        if availableMinorUnits <= 0 { return .budgetUsedUp }
        if leftTodayMinorUnits < 0 { return .overToday }
        return .onTrack
    }

    /// Bills shown but left out because they have no expected amount.
    var billsWithoutAmount: [AllowanceBillLine] { upcomingBills.filter { $0.amountMinorUnits == nil } }
}

// MARK: Engine

enum DailyAllowanceService {
    /// Upper bound on occurrences listed for one bill in one month (a daily custom bill is 31).
    static let maximumOccurrencesPerBill = 31

    static func evaluate(_ input: DailyAllowanceInput) -> DailyAllowanceReport {
        let calendar = input.calendar
        let finance = FinanceCalculationService(calendar: calendar)
        let today = DayKey(input.now, calendar: calendar)
        let todayRange = today.range(in: calendar)
        let month = calendar.monthRange(containing: input.now)
        let daysInMonth = calendar.range(of: .day, in: .month, for: input.now)?.count ?? 30
        let daysLeft = max(1, daysInMonth - today.day + 1)
        var report = DailyAllowanceReport(state: .needsBudget, currencyCode: input.currencyCode, today: today, month: month,
                                          daysInMonth: daysInMonth, daysLeft: daysLeft)

        // Spending this month, split into before today and today. Same rule as every other total.
        let beforeToday = DateRange(start: month.start, end: todayRange.start)
        report.spentBeforeTodayMinorUnits = finance.summary(of: input.records, in: beforeToday, currencyCode: input.currencyCode).expenseMinorUnits
        let billPayments = input.records.filter { $0.recurringBillId != nil }
        report.billsPaidBeforeTodayMinorUnits = finance.summary(of: billPayments, in: beforeToday, currencyCode: input.currencyCode).expenseMinorUnits
        report.billsPaidTodayMinorUnits = input.includeBills
            ? finance.summary(of: billPayments, in: todayRange, currencyCode: input.currencyCode).expenseMinorUnits : 0
        report.spentTodayMinorUnits = finance.summary(of: input.records, in: todayRange, currencyCode: input.currencyCode).expenseMinorUnits
            .subtractingClamped(report.billsPaidTodayMinorUnits)
        let laterThisMonth = DateRange(start: todayRange.end, end: max(todayRange.end, month.end))
        report.spentLaterThisMonthMinorUnits = finance.summary(of: input.records, in: laterThisMonth,
                                                              currencyCode: input.currencyCode).expenseMinorUnits
        report.otherCurrencyExpenseCount = input.records.filter {
            $0.transactionType == .expense && $0.currencyCode != input.currencyCode && month.contains($0.reportingDate(in: calendar))
        }.count

        // Bills still to pay this month.
        let bills = upcomingBills(input.bills, currencyCode: input.currencyCode, month: month, today: todayRange.start, calendar: calendar)
        report.upcomingBills = bills.lines
        report.staleOverdueBills = bills.stale
        report.otherCurrencyBillCount = bills.otherCurrency
        report.billsMinorUnits = input.includeBills ? bills.lines.compactMap(\.amountMinorUnits).clampedSum() : 0

        // Money set aside this month.
        let monthKey = SpendingReserveRecord.monthKey(for: input.now, calendar: calendar)
        report.reserves = input.reserves
            .filter { $0.monthKey == monthKey && $0.currencyCode == input.currencyCode }
            .sorted { $0.createdAt != $1.createdAt ? $0.createdAt < $1.createdAt : $0.id.uuidString < $1.id.uuidString }
        report.reservedMinorUnits = report.reserves.map { CurrencyMath.clampedAmount($0.amountMinorUnits) }.clampedSum()

        guard let budget = input.monthlyBudgetMinorUnits.map(CurrencyMath.clampedAmount) else {
            report.projection = projection(report, budget: nil)
            return report
        }
        report.state = .measured
        report.budgetMinorUnits = budget
        report.rolloverMinorUnits = rollover(input, month: month, finance: finance)

        report.availableMinorUnits = budget
            .addingClamped(report.rolloverMinorUnits)
            .subtractingClamped(report.spentBeforeTodayMinorUnits)
            .subtractingClamped(report.spentLaterThisMonthMinorUnits)
            .subtractingClamped(report.billsPaidTodayMinorUnits)
            .subtractingClamped(report.billsMinorUnits)
            .subtractingClamped(report.reservedMinorUnits)
        // Rounded down, so the allowance never promises more than there is.
        report.dailyAllowanceMinorUnits = max(0, report.availableMinorUnits) / Int64(daysLeft)
        report.leftTodayMinorUnits = report.dailyAllowanceMinorUnits.subtractingClamped(report.spentTodayMinorUnits)
        report.projection = projection(report, budget: budget.addingClamped(report.rolloverMinorUnits))
        report.steps = steps(report, includeBills: input.includeBills)
        return report
    }

    // MARK: Bills

    private static func upcomingBills(_ bills: [AllowanceBillInput], currencyCode: String, month: DateRange, today: Date,
                                      calendar: Calendar) -> (lines: [AllowanceBillLine], stale: [AllowanceBillLine], otherCurrency: Int) {
        var lines: [AllowanceBillLine] = []
        var stale: [AllowanceBillLine] = []
        var otherCurrency = 0
        for bill in bills where bill.isActive {
            // An unpaid bill keeps its due date. One overdue since before this month was most likely paid
            // without being marked, so it's listed but left out.
            if bill.nextDueDate < month.start {
                if bill.currencyCode == currencyCode {
                    stale.append(AllowanceBillLine(billId: bill.id, title: bill.title, dueDate: bill.nextDueDate,
                                                   amountMinorUnits: bill.expectedAmountMinorUnits.map(CurrencyMath.clampedAmount), isOverdue: true))
                }
                continue
            }
            guard bill.nextDueDate < month.end else { continue }
            guard bill.currencyCode == currencyCode else { otherCurrency += 1; continue }
            var due = bill.nextDueDate
            var count = 0
            while due < month.end && count < maximumOccurrencesPerBill {
                lines.append(AllowanceBillLine(billId: bill.id, title: bill.title, dueDate: due,
                                               amountMinorUnits: bill.expectedAmountMinorUnits.map(CurrencyMath.clampedAmount),
                                               isOverdue: due < today))
                count += 1
                guard let next = BillSchedule.nextDueDate(after: due, rule: bill.rule, customIntervalDays: bill.customIntervalDays,
                                                          calendar: calendar), next > due else { break }
                due = next
            }
        }
        lines.sort { $0.dueDate != $1.dueDate ? $0.dueDate < $1.dueDate : $0.title < $1.title }
        stale.sort { $0.dueDate < $1.dueDate }
        return (lines, stale, otherCurrency)
    }

    // MARK: Carry-over

    private static func rollover(_ input: DailyAllowanceInput, month: DateRange, finance: FinanceCalculationService) -> Int64 {
        guard input.rollover != .off, let previousBudget = input.previousMonthBudgetMinorUnits.map(CurrencyMath.clampedAmount),
              let previousStart = input.calendar.date(byAdding: .month, value: -1, to: month.start) else { return 0 }
        let previous = DateRange(start: previousStart, end: month.start)
        let spent = finance.summary(of: input.records, in: previous, currencyCode: input.currencyCode).expenseMinorUnits
        let left = previousBudget.subtractingClamped(spent)
        switch input.rollover {
        case .off: return 0
        case .unspentOnly: return max(0, left)
        case .unspentAndOverspending: return left
        }
    }

    // MARK: Projection

    private static func projection(_ r: DailyAllowanceReport, budget: Int64?) -> AllowanceProjection? {
        let completedDays = r.today.day - 1
        guard completedDays >= 3 else { return nil }
        let average = max(0, r.spentBeforeTodayMinorUnits.subtractingClamped(r.billsPaidBeforeTodayMinorUnits)) / Int64(completedDays)
        let projected = r.spentBeforeTodayMinorUnits
            .addingClamped(average.multipliedClamped(by: Int64(r.daysLeft)))
            .addingClamped(r.spentLaterThisMonthMinorUnits)
            .addingClamped(r.billsPaidTodayMinorUnits)
            .addingClamped(r.billsMinorUnits)
        return AllowanceProjection(basedOnDays: completedDays, averagePerDayMinorUnits: average, projectedMonthMinorUnits: projected,
                                   differenceFromBudgetMinorUnits: budget.map { projected.subtractingClamped($0) } ?? 0)
    }

    // MARK: Explanation

    private static func steps(_ r: DailyAllowanceReport, includeBills: Bool) -> [AllowanceStep] {
        var s: [AllowanceStep] = [AllowanceStep(kind: .budget, label: "Monthly budget", value: r.budgetMinorUnits)]
        if r.rolloverMinorUnits != 0 {
            s.append(AllowanceStep(kind: .rollover, label: r.rolloverMinorUnits > 0 ? "Left over from last month" : "Overspent last month",
                                   value: r.rolloverMinorUnits))
        }
        s.append(AllowanceStep(kind: .spentBeforeToday, label: "Spent before today", value: Int64(0).subtractingClamped(r.spentBeforeTodayMinorUnits)))
        if r.spentLaterThisMonthMinorUnits != 0 {
            s.append(AllowanceStep(kind: .spentLater, label: "Recorded for later this month", value: Int64(0).subtractingClamped(r.spentLaterThisMonthMinorUnits)))
        }
        if r.billsPaidTodayMinorUnits != 0 {
            s.append(AllowanceStep(kind: .billsPaidToday, label: "Bills paid today", value: Int64(0).subtractingClamped(r.billsPaidTodayMinorUnits)))
        }
        if includeBills {
            s.append(AllowanceStep(kind: .bills, label: "Bills still due this month", value: Int64(0).subtractingClamped(r.billsMinorUnits)))
        }
        if r.reservedMinorUnits > 0 {
            s.append(AllowanceStep(kind: .reserves, label: "Set aside", value: Int64(0).subtractingClamped(r.reservedMinorUnits)))
        }
        s.append(AllowanceStep(kind: .available, label: "Available for the rest of the month", value: r.availableMinorUnits))
        s.append(AllowanceStep(kind: .days, label: r.daysLeft == 1 ? "Day left, including today" : "Days left, including today",
                               value: Int64(r.daysLeft)))
        s.append(AllowanceStep(kind: .allowance, label: "Today's allowance", value: r.dailyAllowanceMinorUnits))
        s.append(AllowanceStep(kind: .spentToday, label: r.billsPaidTodayMinorUnits != 0 ? "Spent today, without bills" : "Spent today", value: Int64(0).subtractingClamped(r.spentTodayMinorUnits)))
        s.append(AllowanceStep(kind: .leftToday, label: r.leftTodayMinorUnits < 0 ? "Over today's allowance" : "Left today",
                               value: r.leftTodayMinorUnits))
        return s
    }
}

// MARK: Which budget applies

extension DailyAllowanceService {
    /// The overall (no category) active budget in `currencyCode` that applies to the month containing
    /// `date`: the most recently started one, as Budgets shows it.
    static func overallBudget(_ budgets: [BudgetRecord], currencyCode: String, month date: Date, calendar: Calendar) -> Int64? {
        let start = calendar.monthRange(containing: date).start
        return budgets
            .filter { $0.isActive && $0.categoryId == nil && $0.currencyCode == currencyCode
                && calendar.monthRange(containing: $0.effectiveStartMonth).start <= start }
            .max { a, b in a.effectiveStartMonth != b.effectiveStartMonth ? a.effectiveStartMonth < b.effectiveStartMonth : a.id.uuidString < b.id.uuidString }
            .map(\.amountMinorUnits)
    }

    /// Currencies that have an overall budget this month, the preferred one first.
    static func budgetCurrencies(_ budgets: [BudgetRecord], preferred: String, month date: Date, calendar: Calendar) -> [String] {
        let codes = Set(budgets.filter { $0.isActive && $0.categoryId == nil }.map(\.currencyCode))
            .filter { overallBudget(budgets, currencyCode: $0, month: date, calendar: calendar) != nil }
        return codes.sorted { a, b in
            if a == b { return false }
            if a == preferred { return true }
            if b == preferred { return false }
            return a < b
        }
    }

    /// One report for each currency with an overall budget this month, the preferred currency first.
    /// With no overall budget at all, a single "needs a budget" report in the preferred currency.
    static func reports(records: [TransactionRecord], budgets: [BudgetRecord], bills: [AllowanceBillInput],
                        reserves: [SpendingReserveRecord], preferredCurrency: String, now: Date, calendar: Calendar,
                        rollover: AllowanceRolloverMode, includeBills: Bool) -> [DailyAllowanceReport] {
        let previousMonth = calendar.date(byAdding: .month, value: -1, to: calendar.monthRange(containing: now).start) ?? now
        var codes = budgetCurrencies(budgets, preferred: preferredCurrency, month: now, calendar: calendar)
        if codes.isEmpty { codes = [preferredCurrency] }
        return codes.map { code in
            evaluate(DailyAllowanceInput(
                now: now, calendar: calendar, currencyCode: code,
                monthlyBudgetMinorUnits: overallBudget(budgets, currencyCode: code, month: now, calendar: calendar),
                previousMonthBudgetMinorUnits: overallBudget(budgets, currencyCode: code, month: previousMonth, calendar: calendar),
                records: records, bills: bills, reserves: reserves, rollover: rollover, includeBills: includeBills))
        }
    }
}
