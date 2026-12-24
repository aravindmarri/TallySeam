import Foundation

// Repayment estimates: schedule, extra-payment simulator and repayment planner. Pure and deterministic.
//
// Every figure here is an estimate from what the person entered. Nothing in this file reads or writes a record, and
// no result ever replaces a balance or breakdown the person confirmed from their lender.
//
// Conventions (shown to the person with every estimate):
// - Interest for one payment period = balance × yearly rate ÷ payments per year, rounded half away from zero to the
//   currency's smallest unit. Lenders that count days will differ slightly.
// - A payment pays that period's interest first; the rest reduces the balance. The last payment is whatever is left.
// - Extra amounts are assumed to reduce principal on the day they are paid. A lender may apply them differently.
// - A variable rate is assumed to stay at its latest known value.

struct RateStep: Hashable, Sendable {
    /// The rate applies from this day on.
    var from: Date
    var milliPercent: Int
}

struct AmortizationInput: Hashable, Sendable {
    var principalMinorUnits: Int64
    /// Sorted by date. The first step's rate also applies before its date. Never empty.
    var rates: [RateStep]
    var paymentMinorUnits: Int64
    var frequency: LoanPaymentFrequency
    var firstPaymentDate: Date
    /// Added to every payment.
    var extraPerPaymentMinorUnits: Int64 = 0
    /// One-time extra principal, paid with the first payment on or after its date.
    var oneTimeExtras: [OneTimeExtra] = []

    struct OneTimeExtra: Hashable, Sendable {
        var date: Date
        var amountMinorUnits: Int64
    }

    func rate(on date: Date) -> Int {
        var current = rates.first?.milliPercent ?? 0
        for step in rates where step.from <= date { current = step.milliPercent }
        return current
    }
}

struct AmortizationRow: Hashable, Sendable, Identifiable {
    var index: Int
    var date: Date
    var rateMilliPercent: Int
    var interestMinorUnits: Int64
    /// Principal paid by the regular payment and any extra.
    var principalMinorUnits: Int64
    var extraMinorUnits: Int64
    var balanceMinorUnits: Int64
    var id: Int { index }
    var paymentMinorUnits: Int64 { interestMinorUnits.addingClamped(principalMinorUnits) }
}

enum AmortizationProblem: Error, Equatable, Sendable {
    /// The payment is not more than one period's interest, so the balance would never go down.
    case paymentDoesNotCoverInterest(interestMinorUnits: Int64)
    /// The loan would take longer than the longest schedule shown.
    case tooLong
    case nothingOwed
    case invalidInput

    func message(currencyCode: String) -> String {
        switch self {
        case .paymentDoesNotCoverInterest(let interest):
            "This payment doesn't cover one period's estimated interest (\(CurrencyMath.format(interest, currencyCode: currencyCode))), so the balance would not go down."
        case .tooLong: "At this payment the loan would take longer than 60 years, so no schedule is shown."
        case .nothingOwed: "Nothing is owed."
        case .invalidInput: "There isn't enough information for an estimate."
        }
    }
}

struct AmortizationSchedule: Equatable, Sendable {
    var rows: [AmortizationRow]
    var totalInterestMinorUnits: Int64
    var totalPaidMinorUnits: Int64
    var payoffDate: Date
    var paymentCount: Int { rows.count }
}

enum LoanAmortization {
    static let maximumYears = 60

    /// One period's interest on `balance`, rounded half away from zero.
    static func periodInterest(balance: Int64, rateMilliPercent: Int, periodsPerYear: Int) -> Int64 {
        guard balance > 0, rateMilliPercent > 0, periodsPerYear > 0 else { return 0 }
        var exact = Decimal(balance) * Decimal(rateMilliPercent) / Decimal(100_000) / Decimal(periodsPerYear)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 0, .plain)
        let n = NSDecimalNumber(decimal: rounded)
        return n.compare(NSDecimalNumber(value: CurrencyMath.maximumMinorUnits)) == .orderedDescending ? CurrencyMath.maximumMinorUnits : n.int64Value
    }

    static func schedule(_ input: AmortizationInput, calendar: Calendar) -> Result<AmortizationSchedule, AmortizationProblem> {
        guard input.principalMinorUnits <= CurrencyMath.maximumMinorUnits, input.paymentMinorUnits > 0,
              input.paymentMinorUnits <= CurrencyMath.maximumMinorUnits, input.extraPerPaymentMinorUnits >= 0,
              input.extraPerPaymentMinorUnits <= CurrencyMath.maximumMinorUnits, !input.rates.isEmpty,
              input.rates.allSatisfy({ LiabilityRules.validRate($0.milliPercent) }),
              input.oneTimeExtras.allSatisfy({ $0.amountMinorUnits > 0 && $0.amountMinorUnits <= CurrencyMath.maximumMinorUnits }) else {
            return .failure(.invalidInput)
        }
        guard input.principalMinorUnits > 0 else { return .failure(.nothingOwed) }
        let periods = input.frequency.periodsPerYear
        let limit = maximumYears * periods
        var balance = input.principalMinorUnits
        var date = input.firstPaymentDate
        var extras = input.oneTimeExtras.sorted { $0.date < $1.date }
        var rows: [AmortizationRow] = []
        var totalInterest: Int64 = 0, totalPaid: Int64 = 0
        while balance > 0 {
            guard rows.count < limit else { return .failure(.tooLong) }
            let rate = input.rate(on: date)
            let interest = periodInterest(balance: balance, rateMilliPercent: rate, periodsPerYear: periods)
            var extra = input.extraPerPaymentMinorUnits
            while let first = extras.first, first.date <= date {
                extra = extra.addingClamped(first.amountMinorUnits)
                extras.removeFirst()
            }
            guard input.paymentMinorUnits.addingClamped(extra) > interest else {
                return .failure(.paymentDoesNotCoverInterest(interestMinorUnits: interest))
            }
            let regularPrincipal = max(0, min(balance, input.paymentMinorUnits - interest))
            let extraApplied = min(balance - regularPrincipal, extra)
            let principal = regularPrincipal + extraApplied
            balance -= principal
            totalInterest = totalInterest.addingClamped(interest)
            totalPaid = totalPaid.addingClamped(interest).addingClamped(principal)
            rows.append(AmortizationRow(index: rows.count + 1, date: date, rateMilliPercent: rate, interestMinorUnits: interest,
                                        principalMinorUnits: principal, extraMinorUnits: extraApplied, balanceMinorUnits: balance))
            // Counted from the first payment so the day of the month never drifts (31st, 28th, 31st, not 31st, 28th, 28th).
            date = input.frequency.date(periods: rows.count, after: input.firstPaymentDate, calendar: calendar)
        }
        guard let last = rows.last else { return .failure(.nothingOwed) }
        return .success(AmortizationSchedule(rows: rows, totalInterestMinorUnits: totalInterest, totalPaidMinorUnits: totalPaid,
                                             payoffDate: last.date))
    }

    /// The level payment that repays `principal` in `periods` payments at a fixed rate, rounded up to the smallest
    /// unit so the loan is not left with a remainder. With no interest it is the principal divided evenly, rounded up.
    static func levelPayment(principal: Int64, rateMilliPercent: Int, periodsPerYear: Int, periods: Int) -> Int64? {
        guard principal > 0, principal <= CurrencyMath.maximumMinorUnits, periods > 0, periods <= maximumYears * 52,
              periodsPerYear > 0, LiabilityRules.validRate(rateMilliPercent) else { return nil }
        var exact: Decimal
        if rateMilliPercent == 0 {
            exact = Decimal(principal) / Decimal(periods)
        } else {
            let r = Decimal(rateMilliPercent) / Decimal(100_000) / Decimal(periodsPerYear)
            let growth = pow(1 + r, periods)
            guard growth > 1 else { return nil }
            exact = Decimal(principal) * r * growth / (growth - 1)
        }
        var rounded = Decimal()
        NSDecimalRound(&rounded, &exact, 0, .up)
        let n = NSDecimalNumber(decimal: rounded)
        guard n.compare(NSDecimalNumber(value: CurrencyMath.maximumMinorUnits)) != .orderedDescending else { return nil }
        return max(1, n.int64Value)
    }
}

// MARK: What can be estimated for a loan

/// Whether a repayment estimate can be shown for a loan, and on what assumptions.
enum LoanProjectionPlan: Equatable, Sendable {
    case estimate(AmortizationInput, assumptions: [String], paymentWasEstimated: Bool)
    /// No estimate would be honest for this loan. The reason is shown and the loan is tracked by hand.
    case manual(reason: String)
}

enum LoanProjection {
    static func plan(loan: LoanRecord, balance: LoanBalance?, rateChanges: [LoanRateChangeRecord], now: Date,
                     calendar: Calendar) -> LoanProjectionPlan {
        guard loan.status.isOpen else { return .manual(reason: "This loan is closed.") }
        guard let balance else { return .manual(reason: "Add the current balance to see an estimate.") }
        guard balance.principalMinorUnits > 0 else { return .manual(reason: "Nothing is owed on this loan.") }
        if loan.kind.isRevolving {
            return .manual(reason: "\(loan.kind.title) goes up and down as you use it, so a fixed repayment schedule would be misleading. Update the balance from your statements instead.")
        }
        if loan.status.paymentsPaused {
            return .manual(reason: "Payments are paused (\(loan.status.title.lowercased())). Interest may still build up, so update the balance from your statements.")
        }
        guard let currentRate = loan.rate(on: now, changes: rateChanges) else {
            return .manual(reason: "The interest rate isn't known, so principal and interest can't be estimated. Enter each payment's breakdown from your statement.")
        }
        var assumptions = [
            "Interest for each payment is the balance × the yearly rate ÷ \(loan.frequency.periodsPerYear), rounded to the nearest \(CurrencyMath.exponent(for: loan.currencyCode) == 0 ? "unit" : "cent or smallest unit").",
            "Each payment pays interest first, then principal. Fees, escrow and insurance are not included.",
        ]
        if loan.interestType == .variable { assumptions.append("The rate is variable. This assumes it stays at \(LoanRate.format(currentRate)).") }
        if loan.accrual == .dailySimple { assumptions.append("Your lender counts interest by the day, so actual amounts will differ slightly.") }
        if loan.accrual == .unknown && currentRate > 0 { assumptions.append("How your lender counts interest isn't known, so treat this as a rough guide.") }
        if balance.unallocatedPaymentCount > 0 { assumptions.append("Payments without a breakdown haven't lowered the balance used here.") }

        // Rates: the promotional rate until it ends, then each known change, then the loan's rate.
        var steps: [RateStep] = [RateStep(from: .distantPast, milliPercent: currentRate)]
        if let promo = loan.promoRateMilliPercent, let end = loan.promoEndDate, end > now, loan.interestType != .interestFree {
            let after = loan.rate(on: end, changes: rateChanges) ?? currentRate
            steps = [RateStep(from: .distantPast, milliPercent: promo), RateStep(from: end, milliPercent: after)]
            assumptions.append("The promotional rate of \(LoanRate.format(promo)) is used until it ends, then \(LoanRate.format(after)).")
        }
        // A change that falls inside the promotion is already the rate used from the day it ends.
        let fixedUntil = steps.count > 1 ? steps[1].from : now
        for change in rateChanges where change.loanId == loan.id && change.effectiveDate > fixedUntil {
            steps.append(RateStep(from: change.effectiveDate, milliPercent: change.rateMilliPercent))
        }
        steps.sort { $0.from < $1.from }

        let first = firstPaymentDate(loan: loan, now: now, calendar: calendar)
        var payment = loan.paymentMinorUnits
        var estimated = loan.paymentIsEstimate
        if payment == nil, let term = loan.termMonths, let start = loan.startDate {
            let elapsed = max(0, calendar.dateComponents([.month], from: start, to: now).month ?? 0)
            let monthsLeft = term - elapsed
            if monthsLeft > 0 {
                let periodsLeft = max(1, monthsLeft * loan.frequency.periodsPerYear / 12)
                payment = LoanAmortization.levelPayment(principal: balance.principalMinorUnits, rateMilliPercent: currentRate,
                                                        periodsPerYear: loan.frequency.periodsPerYear, periods: periodsLeft)
                estimated = true
                assumptions.append("The payment is estimated from the balance, the rate and the \(monthsLeft) months left of the term.")
            }
        }
        guard let payment else {
            return .manual(reason: "Add the regular payment, or the term and start date, to see an estimate.")
        }
        return .estimate(AmortizationInput(principalMinorUnits: balance.principalMinorUnits, rates: steps, paymentMinorUnits: payment,
                                           frequency: loan.frequency, firstPaymentDate: first),
                         assumptions: assumptions, paymentWasEstimated: estimated)
    }

    /// The next payment date: the one the person entered, moved forward a period at a time until it is today or later.
    /// Without one, a period from today.
    static func firstPaymentDate(loan: LoanRecord, now: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: now)
        guard let anchor = loan.nextPaymentDate else { return loan.frequency.next(after: today, calendar: calendar) }
        var date = anchor
        var periods = 0
        // Counted from the entered date, so a date on the 29th, 30th or 31st keeps its day where the month has it.
        while date < today && periods < 5_000 {
            periods += 1
            date = loan.frequency.date(periods: periods, after: anchor, calendar: calendar)
        }
        return date
    }
}

// MARK: Extra payment simulator

struct ExtraPaymentScenario: Hashable, Sendable {
    var extraPerPaymentMinorUnits: Int64 = 0
    var oneTimeExtraMinorUnits: Int64 = 0
    var oneTimeExtraDate: Date?
    /// A different regular payment. nil keeps the current one.
    var paymentMinorUnits: Int64?
    /// A different first payment date. nil keeps the current one.
    var firstPaymentDate: Date?
    /// A different rate from a date. nil keeps the current rates.
    var newRateMilliPercent: Int?
    var newRateFrom: Date?

    var changesAnything: Bool {
        extraPerPaymentMinorUnits > 0 || oneTimeExtraMinorUnits > 0 || paymentMinorUnits != nil || firstPaymentDate != nil || newRateMilliPercent != nil
    }
}

struct ExtraPaymentComparison: Equatable, Sendable {
    var baseline: AmortizationSchedule
    var scenario: AmortizationSchedule
    /// Positive when the scenario pays less interest.
    var interestSavedMinorUnits: Int64 { baseline.totalInterestMinorUnits.subtractingClamped(scenario.totalInterestMinorUnits) }
    /// Positive when the scenario finishes in fewer payments.
    var paymentsSaved: Int { baseline.paymentCount - scenario.paymentCount }
}

enum ExtraPaymentSimulator {
    static func apply(_ s: ExtraPaymentScenario, to base: AmortizationInput) -> AmortizationInput {
        var input = base
        input.extraPerPaymentMinorUnits = base.extraPerPaymentMinorUnits.addingClamped(max(0, s.extraPerPaymentMinorUnits))
        if s.oneTimeExtraMinorUnits > 0 {
            input.oneTimeExtras.append(.init(date: s.oneTimeExtraDate ?? base.firstPaymentDate, amountMinorUnits: s.oneTimeExtraMinorUnits))
        }
        if let p = s.paymentMinorUnits { input.paymentMinorUnits = p }
        if let d = s.firstPaymentDate { input.firstPaymentDate = d }
        if let r = s.newRateMilliPercent {
            let from = s.newRateFrom ?? input.firstPaymentDate
            input.rates = input.rates.filter { $0.from < from } + [RateStep(from: from, milliPercent: r)]
            if input.rates.count == 1 { input.rates.insert(RateStep(from: .distantPast, milliPercent: base.rate(on: from)), at: 0) }
        }
        return input
    }

    /// Compares the current plan with a scenario. Reads nothing and changes nothing.
    static func compare(base: AmortizationInput, scenario: ExtraPaymentScenario,
                        calendar: Calendar) -> Result<ExtraPaymentComparison, AmortizationProblem> {
        switch (LoanAmortization.schedule(base, calendar: calendar), LoanAmortization.schedule(apply(scenario, to: base), calendar: calendar)) {
        case let (.success(a), .success(b)): .success(ExtraPaymentComparison(baseline: a, scenario: b))
        case let (.failure(e), _), let (_, .failure(e)): .failure(e)
        }
    }
}

// MARK: Repayment planner

enum RepaymentStrategy: String, CaseIterable, Identifiable, Sendable {
    /// Smallest balance first.
    case snowball
    /// Highest rate first.
    case avalanche
    /// The order the person chose.
    case custom
    /// Fixed extra amounts the person chose for each debt. Nothing is moved between debts.
    case manual

    var id: String { rawValue }
    var title: String {
        switch self {
        case .snowball: "Snowball"
        case .avalanche: "Avalanche"
        case .custom: "My order"
        case .manual: "My amounts"
        }
    }
    var summary: String {
        switch self {
        case .snowball: "Extra money goes to the smallest balance first."
        case .avalanche: "Extra money goes to the highest interest rate first."
        case .custom: "Extra money follows the order you choose."
        case .manual: "Each debt gets the extra amount you choose."
        }
    }
}

struct PlannerDebt: Hashable, Sendable, Identifiable {
    var id: UUID
    var name: String
    var balanceMinorUnits: Int64
    var rateMilliPercent: Int
    /// The regular payment as a monthly figure.
    var monthlyPaymentMinorUnits: Int64
}

struct PlannerResult: Equatable, Sendable {
    struct DebtOutcome: Hashable, Sendable, Identifiable {
        var id: UUID
        var name: String
        /// 1 is the first month of the plan.
        var payoffMonth: Int
        var interestMinorUnits: Int64
    }
    var strategy: RepaymentStrategy
    var months: Int
    var totalInterestMinorUnits: Int64
    var totalPaidMinorUnits: Int64
    /// In the order the debts are paid off.
    var outcomes: [DebtOutcome]
}

enum PlannerProblem: Error, Equatable, Sendable {
    case noDebts
    /// The monthly budget is less than the regular payments together.
    case budgetBelowMinimum(minimumMinorUnits: Int64)
    case paymentDoesNotCoverInterest(debtName: String)
    case tooLong
    case invalidInput
}

enum RepaymentPlanner {
    /// Simulates paying `debts` month by month with `monthlyBudget` in total (regular payments included). All debts
    /// must be in one currency; the caller checks that. Interest is the balance × rate ÷ 12 each month. When a debt is
    /// paid off, its payment moves to the next debt in the order (except with `.manual`).
    static func plan(debts: [PlannerDebt], monthlyBudget: Int64, strategy: RepaymentStrategy, customOrder: [UUID] = [],
                     manualExtras: [UUID: Int64] = [:]) -> Result<PlannerResult, PlannerProblem> {
        let open = debts.filter { $0.balanceMinorUnits > 0 }
        guard !open.isEmpty else { return .failure(.noDebts) }
        guard open.allSatisfy({ $0.balanceMinorUnits <= CurrencyMath.maximumMinorUnits && $0.monthlyPaymentMinorUnits > 0
            && $0.monthlyPaymentMinorUnits <= CurrencyMath.maximumMinorUnits && LiabilityRules.validRate($0.rateMilliPercent) }),
              monthlyBudget <= CurrencyMath.maximumMinorUnits, manualExtras.values.allSatisfy({ $0 >= 0 && $0 <= CurrencyMath.maximumMinorUnits }) else {
            return .failure(.invalidInput)
        }
        let minimum = open.map(\.monthlyPaymentMinorUnits).clampedSum()
        if strategy != .manual { guard monthlyBudget >= minimum else { return .failure(.budgetBelowMinimum(minimumMinorUnits: minimum)) } }

        let order: [UUID]
        switch strategy {
        case .snowball:
            order = open.sorted { ($0.balanceMinorUnits, $0.id.uuidString) < ($1.balanceMinorUnits, $1.id.uuidString) }.map(\.id)
        case .avalanche:
            order = open.sorted { $0.rateMilliPercent != $1.rateMilliPercent ? $0.rateMilliPercent > $1.rateMilliPercent
                                                                           : ($0.balanceMinorUnits, $0.id.uuidString) < ($1.balanceMinorUnits, $1.id.uuidString) }.map(\.id)
        case .custom:
            let listed = customOrder.filter { id in open.contains { $0.id == id } }
            order = listed + open.map(\.id).filter { !listed.contains($0) }
        case .manual:
            order = open.map(\.id)
        }

        var balances = Dictionary(uniqueKeysWithValues: open.map { ($0.id, $0.balanceMinorUnits) })
        var interestPaid: [UUID: Int64] = [:]
        var payoffMonth: [UUID: Int] = [:]
        var month = 0
        var totalPaid: Int64 = 0
        let limit = LoanAmortization.maximumYears * 12
        while balances.values.contains(where: { $0 > 0 }) {
            month += 1
            guard month <= limit else { return .failure(.tooLong) }
            var spare: Int64 = strategy == .manual ? 0 : monthlyBudget - minimum
            let owedBefore = balances.values.clampedSum()
            // Interest, then each debt's own payment.
            for d in open {
                guard var balance = balances[d.id], balance > 0 else {
                    if strategy != .manual { spare += d.monthlyPaymentMinorUnits }   // a finished debt frees its payment
                    continue
                }
                let interest = LoanAmortization.periodInterest(balance: balance, rateMilliPercent: d.rateMilliPercent, periodsPerYear: 12)
                let own = d.monthlyPaymentMinorUnits + (strategy == .manual ? (manualExtras[d.id] ?? 0) : 0)
                balance += interest
                interestPaid[d.id, default: 0] += interest
                let pay = min(balance, own)
                balance -= pay
                totalPaid = totalPaid.addingClamped(pay)
                if own > pay, strategy != .manual { spare += own - pay }
                balances[d.id] = balance
                if balance == 0 { payoffMonth[d.id] = month }
            }
            // Extra money, in order.
            for id in order where spare > 0 {
                guard let balance = balances[id], balance > 0 else { continue }
                let pay = min(balance, spare)
                balances[id] = balance - pay
                spare -= pay
                totalPaid = totalPaid.addingClamped(pay)
                if balance - pay == 0 { payoffMonth[id] = month }
            }
            // If what is owed didn't go down this month, it never will at these payments.
            if balances.values.clampedSum() >= owedBefore {
                let stuck = open.first { d in
                    (balances[d.id] ?? 0) > 0 && d.monthlyPaymentMinorUnits + (manualExtras[d.id] ?? 0)
                        <= LoanAmortization.periodInterest(balance: balances[d.id] ?? 0, rateMilliPercent: d.rateMilliPercent, periodsPerYear: 12)
                } ?? open[0]
                return .failure(.paymentDoesNotCoverInterest(debtName: stuck.name))
            }
        }
        let outcomes = open.map { PlannerResult.DebtOutcome(id: $0.id, name: $0.name, payoffMonth: payoffMonth[$0.id] ?? month,
                                                             interestMinorUnits: interestPaid[$0.id] ?? 0) }
            .sorted { ($0.payoffMonth, $0.name, $0.id.uuidString) < ($1.payoffMonth, $1.name, $1.id.uuidString) }
        return .success(PlannerResult(strategy: strategy, months: month, totalInterestMinorUnits: interestPaid.values.clampedSum(),
                                      totalPaidMinorUnits: totalPaid, outcomes: outcomes))
    }
}
