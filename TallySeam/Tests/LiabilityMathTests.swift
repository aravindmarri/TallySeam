import Foundation
import XCTest
@testable import TallySeam

/// Tally Liabilities, the calculations: balances, payment breakdowns, estimates, the planner, purposes in reports,
/// cash flow, reimbursements, the classification assistant, explanations, net worth and insights.
/// Pure functions only, synthetic data only.
final class LiabilityMathTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, year: Int = 2027) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func record(_ amount: Int64, _ date: Date, _ type: TransactionType = .expense, currency: String = "USD", merchant: String? = nil,
                        title: String = "Synthetic", notes: String? = nil, refund: Bool = false, from: UUID? = nil, to: UUID? = nil) -> TransactionRecord {
        TransactionRecord(transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: amount, currencyCode: currency, merchant: merchant,
                          title: title, notes: notes, transactionType: type, paymentMethodId: from, isRefund: refund,
                          transferDestinationPaymentMethodId: to)
    }

    private func loan(_ name: String = "Car loan", kind: LoanKind = .auto, lender: String = "", currency: String = "USD", original: Int64? = nil,
                      interest: LoanInterestType = .fixed, rate: Int? = 6_000, payment: Int64? = nil, frequency: LoanPaymentFrequency = .monthly,
                      next: Date? = nil, term: Int? = nil, start: Date? = nil, status: LoanStatus = .active, card: UUID? = nil) -> LoanRecord {
        LoanRecord(name: name, kind: kind, lender: lender, currencyCode: currency, originalPrincipalMinorUnits: original, startDate: start,
                   interestType: interest, rateMilliPercent: rate, paymentMinorUnits: payment, frequency: frequency, nextPaymentDate: next,
                   termMonths: term, cardPaymentMethodId: card, status: status, createdAt: at(1, 1))
    }

    private func reported(_ loan: LoanRecord, _ amount: Int64, _ date: Date) -> LoanBalanceEventRecord {
        LoanBalanceEventRecord(loanId: loan.id, date: date, kind: .reportedBalance, amountMinorUnits: amount, createdAt: date)
    }

    private func event(_ loan: LoanRecord, _ kind: LoanBalanceEventKind, _ amount: Int64, _ date: Date) -> LoanBalanceEventRecord {
        LoanBalanceEventRecord(loanId: loan.id, date: date, kind: kind, amountMinorUnits: amount, createdAt: date)
    }

    private func fact(_ loan: LoanRecord, _ r: TransactionRecord, _ allocation: LoanAllocation?) -> LoanPaymentFact {
        LoanPaymentFact(payment: LoanPaymentRecord(loanId: loan.id, transactionId: r.id, allocation: allocation, createdAt: r.transactionDate),
                        date: r.transactionDate, amountMinorUnits: r.amountMinorUnits)
    }

    private func purpose(_ r: TransactionRecord, _ p: TransactionPurpose, loan: UUID? = nil, debt: UUID? = nil, linked: UUID? = nil,
                         expected: Int64? = nil) -> TransactionClassificationRecord {
        TransactionClassificationRecord(transactionId: r.id, purpose: p, loanId: loan, personalDebtId: debt, linkedTransactionId: linked,
                                        expectedBackMinorUnits: expected, confirmedAt: r.transactionDate)
    }

    /// $662.77 = $562.77 principal + $100.00 interest.
    private let example = LoanAllocation(principalMinorUnits: 56_277, interestMinorUnits: 10_000)

    // MARK: Payment breakdown

    func testBreakdownMustAddUpExactly() {
        XCTAssertTrue(example.isValid(forPayment: 66_277))
        XCTAssertEqual(example.totalMinorUnits, 66_277)
        XCTAssertEqual(example.spendingMinorUnits, 10_000)
        XCTAssertFalse(example.isValid(forPayment: 66_276))
        XCTAssertFalse(example.isValid(forPayment: 66_278))
        XCTAssertEqual(example.remaining(ofPayment: 70_000), 3_723)
        XCTAssertEqual(example.remaining(ofPayment: 60_000), -6_277)
        let full = LoanAllocation(principalMinorUnits: 50_000, interestMinorUnits: 10_000, feesMinorUnits: 500, escrowMinorUnits: 20_000,
                                  insuranceMinorUnits: 3_000, otherMinorUnits: 250)
        XCTAssertTrue(full.isValid(forPayment: 83_750))
        XCTAssertEqual(full.spendingMinorUnits, 33_750)
    }

    func testBreakdownRejectsNegativeAndOverflowingParts() {
        XCTAssertFalse(LoanAllocation(principalMinorUnits: 70_000, interestMinorUnits: -3_723).isValid(forPayment: 66_277))
        let huge = LoanAllocation(principalMinorUnits: .max, interestMinorUnits: .max)
        XCTAssertNil(huge.totalMinorUnits)
        XCTAssertFalse(huge.isValid(forPayment: .max))
        XCTAssertFalse(LoanAllocation().isValid(forPayment: 1))
        XCTAssertTrue(LoanAllocation().isValid(forPayment: 0))
    }

    // MARK: Balance as of a day

    func testBalanceStartsFromLatestReportAndTakesOffOnlyLaterConfirmedPrincipal() {
        let l = loan()
        let sameDay = record(20_000, at(3, 1, 18))
        let later = record(66_277, at(3, 15))
        let noBreakdown = record(66_277, at(4, 1))
        var events = [reported(l, 1_000_000, at(3, 1, 9))]
        let payments = [fact(l, sameDay, LoanAllocation(principalMinorUnits: 20_000)), fact(l, later, example), fact(l, noBreakdown, nil)]

        // A payment on the day of the report is already inside the reported balance.
        XCTAssertEqual(LoanMath.balance(loanId: l.id, events: events, payments: payments, asOf: at(3, 10), calendar: calendar)?.principalMinorUnits, 1_000_000)
        let b = LoanMath.balance(loanId: l.id, events: events, payments: payments, asOf: at(4, 2), calendar: calendar)
        XCTAssertEqual(b?.principalMinorUnits, 943_723)
        XCTAssertEqual(b?.principalPaidSinceReport, 56_277)
        // A payment without a breakdown is shown but never lowers the balance.
        XCTAssertEqual(b?.unallocatedPaymentCount, 1)
        XCTAssertEqual(b?.unallocatedMinorUnits, 66_277)

        events.append(event(l, .capitalizedInterest, 5_000, at(4, 5)))
        events.append(event(l, .forgiveness, 10_000, at(4, 6)))
        events.append(event(l, .disbursement, 100_000, at(4, 7)))
        events.append(event(l, .chargeAdded, 2_500, at(4, 7)))
        events.append(event(l, .reduction, 500, at(4, 7)))
        XCTAssertEqual(LoanMath.balance(loanId: l.id, events: events, payments: payments, asOf: at(4, 8), calendar: calendar)?.principalMinorUnits,
                       943_723 + 5_000 - 10_000 + 100_000 + 2_500 - 500)

        // A newer report replaces everything before it.
        events.append(reported(l, 900_000, at(4, 10)))
        let after = LoanMath.balance(loanId: l.id, events: events, payments: payments, asOf: at(4, 20), calendar: calendar)
        XCTAssertEqual(after?.principalMinorUnits, 900_000)
        XCTAssertEqual(after?.unallocatedPaymentCount, 0)
        // Before any report there is no balance at all.
        XCTAssertNil(LoanMath.balance(loanId: l.id, events: events, payments: payments, asOf: at(2, 1), calendar: calendar))
        // Another loan's rows never count.
        XCTAssertNil(LoanMath.balance(loanId: UUID(), events: events, payments: payments, asOf: at(4, 20), calendar: calendar))
    }

    func testBalanceStopsAtZeroAndReportsOverpayment() {
        let l = loan()
        let r = record(15_000, at(3, 5))
        let b = LoanMath.balance(loanId: l.id, events: [reported(l, 10_000, at(3, 1))], payments: [fact(l, r, LoanAllocation(principalMinorUnits: 15_000))],
                                 asOf: at(3, 6), calendar: calendar)
        XCTAssertEqual(b?.principalMinorUnits, 0)
        XCTAssertEqual(b?.overpaidMinorUnits, 5_000)
    }

    func testTotalsProgressAndHistory() {
        let l = loan(original: 1_200_000)
        let p1 = record(66_277, at(3, 15)), p2 = record(66_277, at(4, 15)), p3 = record(40_000, at(5, 15))
        let events = [reported(l, 1_000_000, at(3, 1)), event(l, .forgiveness, 10_000, at(4, 20)), event(l, .capitalizedInterest, 700, at(4, 21))]
        let payments = [fact(l, p1, example), fact(l, p2, LoanAllocation(principalMinorUnits: 56_500, interestMinorUnits: 9_000, feesMinorUnits: 777)),
                        fact(l, p3, nil)]
        let t = LoanMath.totals(loanId: l.id, events: events, payments: payments)
        XCTAssertEqual(t.principalPaidMinorUnits, 112_777)
        XCTAssertEqual(t.interestPaidMinorUnits, 19_000)
        XCTAssertEqual(t.feesPaidMinorUnits, 777)
        XCTAssertEqual(t.cashPaidMinorUnits, 172_554)
        XCTAssertEqual(t.paymentCount, 3)
        XCTAssertEqual(t.unallocatedCount, 1)
        XCTAssertEqual(t.unallocatedMinorUnits, 40_000)
        XCTAssertEqual(t.forgivenMinorUnits, 10_000)
        XCTAssertEqual(t.capitalizedMinorUnits, 700)

        XCTAssertEqual(LoanMath.progress(original: 1_200_000, current: 900_000), Decimal(string: "0.25"))
        XCTAssertNil(LoanMath.progress(original: nil, current: 5))
        XCTAssertEqual(LoanMath.progress(original: 100, current: 500), 0)

        // History has a point only for days where something was recorded, never for a payment without a breakdown.
        let history = LoanMath.history(loanId: l.id, events: events, payments: payments, through: at(6, 1), calendar: calendar)
        XCTAssertEqual(history.map(\.principalMinorUnits), [1_000_000, 943_723, 887_223, 877_223, 877_923])
    }

    func testBalanceNeedsUpdateAfterSixtyQuietDays() {
        let l = loan()
        let b = LoanMath.balance(loanId: l.id, events: [reported(l, 1_000, at(1, 1))], payments: [], asOf: at(6, 1), calendar: calendar)!
        XCTAssertTrue(LoanMath.needsBalanceUpdate(b, lastConfirmedPayment: nil, now: at(3, 15), calendar: calendar))
        XCTAssertFalse(LoanMath.needsBalanceUpdate(b, lastConfirmedPayment: nil, now: at(2, 15), calendar: calendar))
        XCTAssertFalse(LoanMath.needsBalanceUpdate(b, lastConfirmedPayment: at(3, 1), now: at(3, 15), calendar: calendar))
    }

    // MARK: Rates and frequencies

    func testRateParsingAndFormatting() {
        XCTAssertEqual(LoanRate.parse("6.875"), 6_875)
        XCTAssertEqual(LoanRate.parse("7"), 7_000)
        XCTAssertEqual(LoanRate.parse("7,25%"), 7_250)
        XCTAssertEqual(LoanRate.parse("0"), 0)
        XCTAssertEqual(LoanRate.parse("100"), 100_000)
        XCTAssertNil(LoanRate.parse("100.001"))
        XCTAssertNil(LoanRate.parse("6.8755"))
        XCTAssertNil(LoanRate.parse("abc"))
        XCTAssertNil(LoanRate.parse("1e2"))
        XCTAssertNil(LoanRate.parse("-1"))
        XCTAssertNil(LoanRate.parse(""))
        XCTAssertEqual(LoanRate.format(6_875), "6.875%")
        XCTAssertEqual(LoanRate.format(6_500), "6.5%")
        XCTAssertEqual(LoanRate.format(7_000), "7%")
    }

    func testRateOnADateFollowsRecordedChanges() {
        let l = loan(interest: .variable, rate: 5_000)
        let changes = [LoanRateChangeRecord(loanId: l.id, effectiveDate: at(3, 1), rateMilliPercent: 6_000, createdAt: at(3, 1)),
                       LoanRateChangeRecord(loanId: l.id, effectiveDate: at(6, 1), rateMilliPercent: 7_500, createdAt: at(6, 1)),
                       LoanRateChangeRecord(loanId: UUID(), effectiveDate: at(4, 1), rateMilliPercent: 99_000, createdAt: at(4, 1))]
        XCTAssertEqual(l.rate(on: at(2, 1), changes: changes), 5_000)
        XCTAssertEqual(l.rate(on: at(4, 15), changes: changes), 6_000)
        XCTAssertEqual(l.rate(on: at(7, 1), changes: changes), 7_500)
        XCTAssertEqual(loan(interest: .interestFree, rate: nil).rate(on: at(2, 1), changes: []), 0)
        XCTAssertNil(loan(interest: .unknown, rate: nil).rate(on: at(2, 1), changes: []))
    }

    func testEveryFrequencyMovesForwardAndHasAReminderRule() {
        for f in LoanPaymentFrequency.allCases {
            XCTAssertGreaterThan(f.next(after: at(1, 31), calendar: calendar), at(1, 31))
            XCTAssertGreaterThan(f.periodsPerYear, 0)
            if f.recurrenceRule == .custom { XCTAssertNotNil(f.customIntervalDays) }
        }
        XCTAssertEqual(LoanPaymentFrequency.monthly.next(after: at(1, 31), calendar: calendar), at(2, 28))
    }

    func testEveryLoanKindAndPurposeIsDescribed() {
        XCTAssertEqual(LoanKind.allCases.count, 15)
        for k in LoanKind.allCases {
            XCTAssertFalse(k.title.isEmpty)
            XCTAssertFalse(k.symbol.isEmpty)
        }
        XCTAssertTrue(LoanKind.creditCard.isRevolving)
        XCTAssertTrue(LoanKind.lineOfCredit.isRevolving)
        XCTAssertFalse(LoanKind.auto.isRevolving)
        XCTAssertTrue(LoanKind.mortgage.hasEscrow)
        for p in TransactionPurpose.allCases {
            XCTAssertFalse(p.title.isEmpty)
            XCTAssertFalse(p.explanation.isEmpty)
            XCTAssertFalse(p.symbol.isEmpty)
            XCTAssertFalse(p.directions.isEmpty)
        }
        for d in [CashDirection.moneyIn, .moneyOut, .internalMove] {
            let choices = TransactionPurpose.choices(for: d)
            XCTAssertFalse(choices.contains(.unclassified))
            XCTAssertTrue(choices.allSatisfy { $0.directions.contains(d) })
        }
        // A purpose this version doesn't know (from a newer backup) is read as "not classified", never guessed.
        XCTAssertEqual(try JSONDecoder().decode([TransactionPurpose].self, from: Data(#"["somethingNew","moneyLent"]"#.utf8)), [.unclassified, .moneyLent])
    }

    // MARK: Amortization

    private func input(_ principal: Int64, rate: Int, payment: Int64, frequency: LoanPaymentFrequency = .monthly) -> AmortizationInput {
        AmortizationInput(principalMinorUnits: principal, rates: [RateStep(from: .distantPast, milliPercent: rate)], paymentMinorUnits: payment,
                          frequency: frequency, firstPaymentDate: at(2, 1))
    }

    private func schedule(_ i: AmortizationInput) -> AmortizationSchedule? {
        if case .success(let s) = LoanAmortization.schedule(i, calendar: calendar) { return s }
        return nil
    }

    func testPeriodInterestRoundsHalfAwayFromZero() {
        XCTAssertEqual(LoanAmortization.periodInterest(balance: 1_000_000, rateMilliPercent: 6_000, periodsPerYear: 12), 5_000)
        XCTAssertEqual(LoanAmortization.periodInterest(balance: 333, rateMilliPercent: 5_000, periodsPerYear: 12), 1)      // 1.3875
        XCTAssertEqual(LoanAmortization.periodInterest(balance: 100, rateMilliPercent: 18_000, periodsPerYear: 12), 2)     // 1.5
        XCTAssertEqual(LoanAmortization.periodInterest(balance: 1_000_000, rateMilliPercent: 6_875, periodsPerYear: 12), 5_729) // 5,729.17
        XCTAssertEqual(LoanAmortization.periodInterest(balance: 1_000_000, rateMilliPercent: 0, periodsPerYear: 12), 0)
        XCTAssertEqual(LoanAmortization.periodInterest(balance: 0, rateMilliPercent: 6_000, periodsPerYear: 12), 0)
    }

    func testZeroInterestScheduleDividesTheBalance() throws {
        let s = try XCTUnwrap(schedule(input(120_000, rate: 0, payment: 10_000)))
        XCTAssertEqual(s.paymentCount, 12)
        XCTAssertEqual(s.totalInterestMinorUnits, 0)
        XCTAssertEqual(s.totalPaidMinorUnits, 120_000)
        XCTAssertEqual(s.payoffDate, at(1, 1, year: 2028))
        XCTAssertEqual(s.rows.last?.balanceMinorUnits, 0)
    }

    func testFixedRateSchedulePaysInterestFirstAndEndsAtZero() throws {
        let s = try XCTUnwrap(schedule(input(1_000_000, rate: 6_000, payment: 100_000)))
        XCTAssertEqual(s.rows[0].interestMinorUnits, 5_000)
        XCTAssertEqual(s.rows[0].principalMinorUnits, 95_000)
        XCTAssertEqual(s.rows[0].balanceMinorUnits, 905_000)
        XCTAssertEqual(s.rows[1].interestMinorUnits, 4_525)
        XCTAssertEqual(s.rows[1].principalMinorUnits, 95_475)
        XCTAssertEqual(s.rows.map(\.principalMinorUnits).reduce(0, +), 1_000_000)
        XCTAssertEqual(s.rows.map(\.interestMinorUnits).reduce(0, +), s.totalInterestMinorUnits)
        XCTAssertEqual(s.totalPaidMinorUnits, 1_000_000 + s.totalInterestMinorUnits)
        XCTAssertEqual(s.rows.last?.balanceMinorUnits, 0)
        XCTAssertEqual(s.paymentCount, 11)
        // The last payment is only what is left.
        XCTAssertLessThan(s.rows.last!.paymentMinorUnits, 100_000)
        // The same input always gives the same schedule.
        XCTAssertEqual(schedule(input(1_000_000, rate: 6_000, payment: 100_000)), s)
    }

    func testEveryFrequencyAmortizesToZero() throws {
        for f in LoanPaymentFrequency.allCases {
            let s = try XCTUnwrap(schedule(input(500_000, rate: 7_250, payment: 60_000, frequency: f)), "\(f)")
            XCTAssertEqual(s.rows.last?.balanceMinorUnits, 0)
            XCTAssertEqual(s.rows.map(\.principalMinorUnits).reduce(0, +), 500_000)
        }
    }

    func testVariableRateStepsApplyFromTheirDate() throws {
        var i = input(1_000_000, rate: 6_000, payment: 100_000)
        i.rates.append(RateStep(from: at(4, 1), milliPercent: 12_000))
        let s = try XCTUnwrap(schedule(i))
        XCTAssertEqual(s.rows[0].rateMilliPercent, 6_000)
        XCTAssertEqual(s.rows[1].rateMilliPercent, 6_000)
        XCTAssertEqual(s.rows[2].rateMilliPercent, 12_000)
        XCTAssertEqual(s.rows[2].interestMinorUnits, LoanAmortization.periodInterest(balance: s.rows[1].balanceMinorUnits, rateMilliPercent: 12_000, periodsPerYear: 12))
        XCTAssertGreaterThan(s.totalInterestMinorUnits, try XCTUnwrap(schedule(input(1_000_000, rate: 6_000, payment: 100_000))).totalInterestMinorUnits)
    }

    func testScheduleRefusesWhatItCannotEstimate() {
        XCTAssertEqual(LoanAmortization.schedule(input(1_000_000, rate: 12_000, payment: 10_000), calendar: calendar),
                       .failure(.paymentDoesNotCoverInterest(interestMinorUnits: 10_000)))
        XCTAssertEqual(LoanAmortization.schedule(input(100_000_000, rate: 0, payment: 1), calendar: calendar), .failure(.tooLong))
        XCTAssertEqual(LoanAmortization.schedule(input(0, rate: 5_000, payment: 100), calendar: calendar), .failure(.nothingOwed))
        XCTAssertEqual(LoanAmortization.schedule(input(1_000, rate: 5_000, payment: 0), calendar: calendar), .failure(.invalidInput))
        XCTAssertEqual(LoanAmortization.schedule(input(1_000, rate: 100_001, payment: 100), calendar: calendar), .failure(.invalidInput))
        XCTAssertEqual(LoanAmortization.schedule(input(1_000, rate: -1, payment: 100), calendar: calendar), .failure(.invalidInput))
        var empty = input(1_000, rate: 0, payment: 100)
        empty.rates = []
        XCTAssertEqual(LoanAmortization.schedule(empty, calendar: calendar), .failure(.invalidInput))
    }

    func testLevelPaymentRepaysInTheTerm() throws {
        XCTAssertEqual(LoanAmortization.levelPayment(principal: 120_000, rateMilliPercent: 0, periodsPerYear: 12, periods: 12), 10_000)
        XCTAssertEqual(LoanAmortization.levelPayment(principal: 100_000, rateMilliPercent: 0, periodsPerYear: 12, periods: 3), 33_334)
        let level = try XCTUnwrap(LoanAmortization.levelPayment(principal: 1_000_000, rateMilliPercent: 6_000, periodsPerYear: 12, periods: 12))
        XCTAssertEqual(level, 86_067)
        XCTAssertEqual(try XCTUnwrap(schedule(input(1_000_000, rate: 6_000, payment: level))).paymentCount, 12)
        XCTAssertNil(LoanAmortization.levelPayment(principal: 0, rateMilliPercent: 6_000, periodsPerYear: 12, periods: 12))
        XCTAssertNil(LoanAmortization.levelPayment(principal: 1_000, rateMilliPercent: 6_000, periodsPerYear: 12, periods: 0))
    }

    // MARK: What can be estimated

    func testProjectionIsManualWhenAnEstimateWouldMislead() {
        let now = at(3, 10)
        func plan(_ l: LoanRecord, balance: Int64? = 500_000) -> LoanProjectionPlan {
            let events = balance.map { [reported(l, $0, at(3, 1))] } ?? []
            return LoanProjection.plan(loan: l, balance: LoanMath.balance(loanId: l.id, events: events, payments: [], asOf: now, calendar: calendar),
                                       rateChanges: [], now: now, calendar: calendar)
        }
        func isManual(_ p: LoanProjectionPlan) -> Bool { if case .manual = p { return true } else { return false } }
        XCTAssertTrue(isManual(plan(loan(payment: 20_000), balance: nil)))
        XCTAssertTrue(isManual(plan(loan(kind: .creditCard, payment: 20_000))))
        XCTAssertTrue(isManual(plan(loan(interest: .unknown, rate: nil, payment: 20_000))))
        XCTAssertTrue(isManual(plan(loan(payment: nil))))
        XCTAssertTrue(isManual(plan(loan(kind: .student, payment: 20_000, status: .deferment))))
        XCTAssertTrue(isManual(plan(loan(payment: 20_000, status: .paidOff))))
        XCTAssertTrue(isManual(plan(loan(payment: 20_000), balance: 0)))

        guard case .estimate(let i, let assumptions, let estimated) = plan(loan(payment: 20_000, next: at(3, 20))) else { return XCTFail("expected an estimate") }
        XCTAssertEqual(i.principalMinorUnits, 500_000)
        XCTAssertEqual(i.paymentMinorUnits, 20_000)
        XCTAssertEqual(i.firstPaymentDate, at(3, 20))
        XCTAssertFalse(estimated)
        XCTAssertFalse(assumptions.isEmpty)

        // Balance and term only: the payment is worked out and marked as an estimate.
        guard case .estimate(let j, _, let wasEstimated) = plan(loan(payment: nil, term: 24, start: at(3, 1, year: 2026))) else { return XCTFail("expected an estimate") }
        XCTAssertTrue(wasEstimated)
        XCTAssertEqual(j.paymentMinorUnits, LoanAmortization.levelPayment(principal: 500_000, rateMilliPercent: 6_000, periodsPerYear: 12, periods: 12))

        // A past payment date is moved forward a period at a time; it is never read as a missed payment.
        XCTAssertEqual(LoanProjection.firstPaymentDate(loan: loan(next: at(1, 15)), now: now, calendar: calendar), at(3, 15))
    }

    // MARK: Extra payment simulator

    func testSimulatorComparesWithoutChangingTheBaseline() throws {
        let base = input(1_000_000, rate: 6_000, payment: 100_000)
        guard case .success(let same) = ExtraPaymentSimulator.compare(base: base, scenario: ExtraPaymentScenario(), calendar: calendar) else { return XCTFail() }
        XCTAssertEqual(same.paymentsSaved, 0)
        XCTAssertEqual(same.interestSavedMinorUnits, 0)
        XCTAssertFalse(ExtraPaymentScenario().changesAnything)

        guard case .success(let extra) = ExtraPaymentSimulator.compare(base: base, scenario: ExtraPaymentScenario(extraPerPaymentMinorUnits: 50_000),
                                                                       calendar: calendar) else { return XCTFail() }
        XCTAssertEqual(extra.baseline, same.baseline)
        XCTAssertEqual(extra.scenario.paymentCount, 7)
        XCTAssertEqual(extra.paymentsSaved, 4)
        XCTAssertGreaterThan(extra.interestSavedMinorUnits, 0)
        XCTAssertEqual(extra.scenario.rows[0].extraMinorUnits, 50_000)

        guard case .success(let once) = ExtraPaymentSimulator.compare(
            base: base, scenario: ExtraPaymentScenario(oneTimeExtraMinorUnits: 500_000, oneTimeExtraDate: at(2, 1)), calendar: calendar) else { return XCTFail() }
        XCTAssertEqual(once.scenario.rows[0].balanceMinorUnits, 405_000)
        XCTAssertGreaterThan(once.paymentsSaved, 0)

        guard case .success(let lower) = ExtraPaymentSimulator.compare(base: base, scenario: ExtraPaymentScenario(paymentMinorUnits: 50_000),
                                                                       calendar: calendar) else { return XCTFail() }
        XCTAssertLessThan(lower.paymentsSaved, 0)
        XCTAssertLessThan(lower.interestSavedMinorUnits, 0)

        guard case .success(let rate) = ExtraPaymentSimulator.compare(
            base: base, scenario: ExtraPaymentScenario(newRateMilliPercent: 3_000, newRateFrom: at(2, 1)), calendar: calendar) else { return XCTFail() }
        XCTAssertEqual(rate.scenario.rows[0].interestMinorUnits, 2_500)
        XCTAssertGreaterThan(rate.interestSavedMinorUnits, 0)

        guard case .success(let later) = ExtraPaymentSimulator.compare(base: base, scenario: ExtraPaymentScenario(firstPaymentDate: at(5, 1)),
                                                                       calendar: calendar) else { return XCTFail() }
        XCTAssertEqual(later.scenario.rows[0].date, at(5, 1))

        XCTAssertEqual(ExtraPaymentSimulator.compare(base: base, scenario: ExtraPaymentScenario(paymentMinorUnits: 5_000), calendar: calendar),
                       .failure(.paymentDoesNotCoverInterest(interestMinorUnits: 5_000)))
    }

    // MARK: Repayment planner

    private var plannerDebts: [PlannerDebt] {
        [PlannerDebt(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, name: "High rate", balanceMinorUnits: 100_000, rateMilliPercent: 20_000,
                     monthlyPaymentMinorUnits: 5_000),
         PlannerDebt(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000B")!, name: "Small", balanceMinorUnits: 50_000, rateMilliPercent: 5_000,
                     monthlyPaymentMinorUnits: 5_000)]
    }

    func testSnowballAndAvalancheOrderTheExtraMoneyDifferently() throws {
        guard case .success(let snowball) = RepaymentPlanner.plan(debts: plannerDebts, monthlyBudget: 20_000, strategy: .snowball),
              case .success(let avalanche) = RepaymentPlanner.plan(debts: plannerDebts, monthlyBudget: 20_000, strategy: .avalanche),
              case .success(let minimum) = RepaymentPlanner.plan(debts: plannerDebts, monthlyBudget: 10_000, strategy: .avalanche) else { return XCTFail() }
        XCTAssertEqual(snowball.outcomes.first?.name, "Small")
        XCTAssertEqual(avalanche.outcomes.first?.name, "High rate")
        XCTAssertLessThan(avalanche.totalInterestMinorUnits, snowball.totalInterestMinorUnits)
        XCTAssertLessThan(avalanche.months, minimum.months)
        for r in [snowball, avalanche, minimum] {
            XCTAssertEqual(r.totalPaidMinorUnits, 150_000 + r.totalInterestMinorUnits)
            XCTAssertEqual(r.outcomes.map(\.interestMinorUnits).reduce(0, +), r.totalInterestMinorUnits)
            XCTAssertEqual(r.outcomes.map(\.payoffMonth).max(), r.months)
        }
        XCTAssertEqual(RepaymentPlanner.plan(debts: plannerDebts, monthlyBudget: 20_000, strategy: .avalanche), .success(avalanche))
    }

    func testCustomOrderAndManualAmounts() throws {
        let debts = plannerDebts
        guard case .success(let custom) = RepaymentPlanner.plan(debts: debts, monthlyBudget: 20_000, strategy: .custom, customOrder: [debts[1].id, debts[0].id]),
              case .success(let snowball) = RepaymentPlanner.plan(debts: debts, monthlyBudget: 20_000, strategy: .snowball),
              case .success(let plain) = RepaymentPlanner.plan(debts: debts, monthlyBudget: 0, strategy: .manual),
              case .success(let manual) = RepaymentPlanner.plan(debts: debts, monthlyBudget: 0, strategy: .manual, manualExtras: [debts[0].id: 10_000])
        else { return XCTFail() }
        XCTAssertEqual(custom, PlannerResult(strategy: .custom, months: snowball.months, totalInterestMinorUnits: snowball.totalInterestMinorUnits,
                                             totalPaidMinorUnits: snowball.totalPaidMinorUnits, outcomes: snowball.outcomes))
        XCTAssertLessThan(manual.months, plain.months)
        XCTAssertLessThan(manual.totalInterestMinorUnits, plain.totalInterestMinorUnits)
    }

    func testPlannerRefusesImpossiblePlans() {
        XCTAssertEqual(RepaymentPlanner.plan(debts: plannerDebts, monthlyBudget: 9_000, strategy: .snowball), .failure(.budgetBelowMinimum(minimumMinorUnits: 10_000)))
        XCTAssertEqual(RepaymentPlanner.plan(debts: [], monthlyBudget: 9_000, strategy: .snowball), .failure(.noDebts))
        let stuck = [PlannerDebt(id: UUID(), name: "Stuck", balanceMinorUnits: 1_000_000, rateMilliPercent: 24_000, monthlyPaymentMinorUnits: 10_000)]
        XCTAssertEqual(RepaymentPlanner.plan(debts: stuck, monthlyBudget: 10_000, strategy: .avalanche), .failure(.paymentDoesNotCoverInterest(debtName: "Stuck")))
        let bad = [PlannerDebt(id: UUID(), name: "Bad", balanceMinorUnits: 1_000, rateMilliPercent: -5, monthlyPaymentMinorUnits: 100)]
        XCTAssertEqual(RepaymentPlanner.plan(debts: bad, monthlyBudget: 100, strategy: .avalanche), .failure(.invalidInput))
    }

    // MARK: Purposes in reports

    func testReportsCountOnlyTheSpendingPartOfALoanPayment() {
        let l = loan()
        let groceries = record(10_000, at(3, 2))
        let paid = record(66_277, at(3, 15))
        let noBreakdown = record(40_000, at(3, 16))
        let principalOnly = record(25_000, at(3, 17))
        var ledger = LiabilityLedger()
        ledger.loans = [l]
        ledger.payments = [fact(l, paid, example), fact(l, noBreakdown, nil), fact(l, principalOnly, LoanAllocation(principalMinorUnits: 25_000))]
        ledger.classifications = [purpose(paid, .loanPayment, loan: l.id), purpose(noBreakdown, .loanPayment, loan: l.id),
                                  purpose(principalOnly, .loanPayment, loan: l.id)]
        let all = [groceries, paid, noBreakdown, principalOnly]

        let spending = LedgerReporting.reportingRecords(all, ledger: ledger)
        XCTAssertEqual(spending.map(\.id), [groceries.id, paid.id, noBreakdown.id])
        XCTAssertEqual(spending.map(\.amountMinorUnits), [10_000, 10_000, 40_000])
        // The record keeps its identity, date and type; only the counted amount differs.
        XCTAssertEqual(spending[1].transactionDate, paid.transactionDate)

        // Budgets and Daily Allowance count the whole payment: paying a loan never frees up allowance.
        let plan = LedgerReporting.reportingRecords(all, ledger: ledger, mode: .cashPlan)
        XCTAssertEqual(plan.map(\.amountMinorUnits), [10_000, 66_277, 40_000, 25_000])

        // Nothing confirmed, nothing changed.
        XCTAssertEqual(LedgerReporting.reportingRecords(all, ledger: .empty), all)
    }

    func testPurposesThatAreNotSpendingOrIncomeAreLeftOut() {
        let lent = record(20_000, at(3, 3)), repaidToMe = record(5_000, at(3, 20), .income)
        let borrowed = record(50_000, at(3, 4), .income), paidBack = record(10_000, at(3, 21))
        let gift = record(3_000, at(3, 5), .income), salary = record(300_000, at(3, 1), .income)
        let cardPayment = record(70_000, at(3, 6)), invested = record(15_000, at(3, 7))
        var ledger = LiabilityLedger()
        ledger.classifications = [purpose(lent, .moneyLent), purpose(repaidToMe, .loanRepaymentReceived), purpose(borrowed, .moneyBorrowed),
                                  purpose(paidBack, .borrowedMoneyRepaid), purpose(gift, .giftReceived), purpose(cardPayment, .creditCardRepayment),
                                  purpose(invested, .investmentContribution)]
        let all = [lent, repaidToMe, borrowed, paidBack, gift, salary, cardPayment, invested]
        XCTAssertEqual(Set(LedgerReporting.reportingRecords(all, ledger: ledger).map(\.id)), [gift.id, salary.id])
        // Money paid back to a person has left the plan, so the cash plan still counts it.
        XCTAssertEqual(Set(LedgerReporting.reportingRecords(all, ledger: ledger, mode: .cashPlan).map(\.id)), [gift.id, salary.id, paidBack.id])
    }

    func testAPurposeThatNoLongerFitsTheDirectionIsIgnored() {
        // Classified as money lent, then edited into income: the purpose can't apply, so the record counts by its type.
        let r = record(20_000, at(3, 3), .income)
        var ledger = LiabilityLedger()
        ledger.classifications = [purpose(r, .moneyLent)]
        XCTAssertEqual(LedgerReporting.reportingRecords([r], ledger: ledger), [r])
    }

    func testLoanPaymentRecordedAsATransfer() {
        let l = loan()
        let allocated = record(66_277, at(3, 15), .transfer, from: UUID(), to: UUID())
        let open = record(40_000, at(3, 16), .transfer, from: UUID(), to: UUID())
        let plain = record(9_000, at(3, 17), .transfer, from: UUID(), to: UUID())
        var ledger = LiabilityLedger()
        ledger.payments = [fact(l, allocated, example), fact(l, open, nil)]
        ledger.classifications = [purpose(allocated, .loanPayment, loan: l.id), purpose(open, .loanPayment, loan: l.id)]
        let spending = LedgerReporting.reportingRecords([allocated, open, plain], ledger: ledger)
        XCTAssertEqual(spending[0].transactionType, .expense)
        XCTAssertEqual(spending[0].amountMinorUnits, 10_000)
        XCTAssertEqual(spending[1], open)      // no breakdown: nothing is invented
        XCTAssertEqual(spending[2], plain)
        let plan = LedgerReporting.reportingRecords([allocated, open, plain], ledger: ledger, mode: .cashPlan)
        XCTAssertEqual(plan.map(\.transactionType), [.expense, .expense, .transfer])
        XCTAssertEqual(plan.map(\.amountMinorUnits), [66_277, 40_000, 9_000])
    }

    func testReimbursementLowersItsExpenseOnceAndIsNeverIncome() {
        let dinner = record(10_000, at(3, 2), title: "Team dinner")
        let back1 = record(3_000, at(3, 9), .income), back2 = record(2_000, at(3, 12), .income)
        let unlinked = record(4_400, at(3, 13), .income)
        let other = record(7_000, at(3, 3))
        var ledger = LiabilityLedger()
        ledger.classifications = [purpose(dinner, .reimbursableExpense, expected: 8_000), purpose(back1, .reimbursement, linked: dinner.id),
                                  purpose(back2, .reimbursement, linked: dinner.id), purpose(unlinked, .reimbursement)]
        let all = [dinner, back1, back2, unlinked, other]
        let counted = LedgerReporting.reportingRecords(all, ledger: ledger)
        XCTAssertEqual(counted.map(\.id), [dinner.id, other.id])
        XCTAssertEqual(counted.map(\.amountMinorUnits), [5_000, 7_000])

        let report = LedgerReporting.reimbursements(all, ledger: ledger)
        XCTAssertEqual(report.lines.count, 1)
        XCTAssertEqual(report.lines[0].grossMinorUnits, 10_000)
        XCTAssertEqual(report.lines[0].reimbursedMinorUnits, 5_000)
        XCTAssertEqual(report.lines[0].netMinorUnits, 5_000)
        XCTAssertEqual(report.lines[0].outstandingMinorUnits, 3_000)
        XCTAssertEqual(report.outstandingByCurrency, [CurrencyAmount(currencyCode: "USD", minorUnits: 3_000)])
        // Money marked as a reimbursement with no expense stays visible; no expense is invented for it.
        XCTAssertEqual(report.unlinked.map(\.id), [unlinked.id])

        // Fully paid back: the expense no longer counts and nothing is outstanding.
        let rest = record(5_000, at(3, 20), .income)
        ledger.classifications.append(purpose(rest, .reimbursement, linked: dinner.id))
        XCTAssertEqual(LedgerReporting.reportingRecords(all + [rest], ledger: ledger).map(\.id), [other.id])
        XCTAssertEqual(LedgerReporting.reimbursements(all + [rest], ledger: ledger).lines[0].outstandingMinorUnits, 0)
    }

    func testReimbursementInAnotherCurrencyIsNotApplied() {
        let dinner = record(10_000, at(3, 2))
        let euros = record(3_000, at(3, 9), .income, currency: "EUR")
        var ledger = LiabilityLedger()
        ledger.classifications = [purpose(euros, .reimbursement, linked: dinner.id)]
        XCTAssertEqual(LedgerReporting.paidBackByExpense([dinner, euros], classifications: ledger.classifications), [:])
        XCTAssertEqual(LedgerReporting.reportingRecords([dinner, euros], ledger: ledger).map(\.amountMinorUnits), [10_000])
    }

    func testCashFlowSeparatesCashOutFromSpending() {
        let l = loan()
        let groceries = record(100_000, at(3, 2)), paid = record(66_277, at(3, 15)), lent = record(20_000, at(3, 16))
        let salary = record(300_000, at(3, 1), .income), borrowed = record(50_000, at(3, 4), .income)
        let outside = record(99_999, at(4, 2))
        var ledger = LiabilityLedger()
        ledger.payments = [fact(l, paid, example)]
        ledger.classifications = [purpose(paid, .loanPayment, loan: l.id), purpose(lent, .moneyLent), purpose(borrowed, .moneyBorrowed)]
        let march = DateRange(start: at(3, 1, 0), end: at(4, 1, 0))
        let flow = LedgerReporting.cashFlow([groceries, paid, lent, salary, borrowed, outside], ledger: ledger, in: march, currencyCode: "USD", calendar: calendar)
        XCTAssertEqual(flow.cashOutMinorUnits, 186_277)
        XCTAssertEqual(flow.spendingMinorUnits, 110_000)
        XCTAssertEqual(flow.debtPrincipalMinorUnits, 56_277)
        XCTAssertEqual(flow.interestAndFeesMinorUnits, 10_000)
        XCTAssertEqual(flow.movedOrLentMinorUnits, 20_000)
        XCTAssertEqual(flow.otherNotSpendingMinorUnits, 0)
        XCTAssertEqual(flow.cashInMinorUnits, 350_000)
        XCTAssertEqual(flow.incomeMinorUnits, 300_000)
        XCTAssertEqual(flow.notIncomeMinorUnits, 50_000)
        XCTAssertTrue(flow.hasDetail)
        // Every unit of cash out is in exactly one line.
        XCTAssertEqual(flow.spendingMinorUnits + flow.debtPrincipalMinorUnits + flow.movedOrLentMinorUnits + flow.otherNotSpendingMinorUnits, flow.cashOutMinorUnits)
        XCTAssertFalse(LedgerReporting.cashFlow([groceries, salary], ledger: .empty, in: march, currencyCode: "USD", calendar: calendar).hasDetail)
    }

    // MARK: Personal lending

    func testPersonalDebtBalance() {
        let d = PersonalDebtRecord(direction: .lent, counterparty: "Sam Rivera", originalMinorUnits: 100_000, currencyCode: "USD", date: at(1, 5), createdAt: at(1, 5))
        func entry(_ kind: PersonalDebtEntryKind, _ amount: Int64) -> PersonalDebtEntryRecord {
            PersonalDebtEntryRecord(debtId: d.id, kind: kind, amountMinorUnits: amount, date: at(2, 1), createdAt: at(2, 1))
        }
        let b = PersonalDebtMath.balance(d, entries: [entry(.repayment, 30_000), entry(.forgiven, 10_000), entry(.interest, 2_000), entry(.increase, 5_000),
                                                      PersonalDebtEntryRecord(debtId: UUID(), kind: .repayment, amountMinorUnits: 99_000, date: at(2, 1), createdAt: at(2, 1))])
        XCTAssertEqual(b.remainingMinorUnits, 65_000)
        XCTAssertEqual(b.totalLentOrBorrowedMinorUnits, 105_000)
        XCTAssertEqual(b.repaidMinorUnits, 30_000)
        XCTAssertEqual(b.interestMinorUnits, 2_000)     // interest never changes what is owed
        XCTAssertEqual(b.forgivenMinorUnits, 10_000)
        XCTAssertFalse(b.isSettled)
        XCTAssertTrue(PersonalDebtMath.balance(d, entries: [entry(.repayment, 100_000)]).isSettled)
    }

    // MARK: Classification assistant

    func testMoneyThroughAPaymentServiceIsAskedAboutNotGuessed() throws {
        let r = record(20_000, at(3, 10), .income, merchant: "Zelle from Sam Rivera", title: "Zelle payment")
        let q = try XCTUnwrap(ClassificationAdvisor.question(for: r, context: ClassificationContext(calendar: calendar)))
        XCTAssertTrue(q.isAmbiguous)
        XCTAssertEqual(q.channel, .zelle)
        XCTAssertEqual(q.suggestions.map(\.purpose), [.reimbursement, .loanRepaymentReceived, .moneyBorrowed, .giftReceived, .workPayment, .internalTransfer,
                                                      .refund, .income])
        // The channel says how the money moved, never what it was for.
        XCTAssertFalse(q.suggestions.contains(where: \.hasEvidence))
    }

    func testStoredFactsPutASuggestionFirst() throws {
        let sam = PersonalDebtRecord(direction: .lent, counterparty: "Sam Rivera", originalMinorUnits: 50_000, currencyCode: "USD", date: at(1, 5), createdAt: at(1, 5))
        let l = loan("Northwind car loan", lender: "Northwind Auto Finance", payment: 66_277)
        var ledger = LiabilityLedger()
        ledger.debts = [sam]
        ledger.loans = [l]
        let context = ClassificationContext(ledger: ledger, calendar: calendar)

        let fromSam = record(20_000, at(3, 10), .income, merchant: "Zelle from Sam Rivera", title: "Zelle payment")
        let first = try XCTUnwrap(ClassificationAdvisor.question(for: fromSam, context: context)?.suggestions.first)
        XCTAssertEqual(first.purpose, .loanRepaymentReceived)
        XCTAssertEqual(first.personalDebtId, sam.id)
        XCTAssertTrue(first.hasEvidence)

        // More than Sam still owes: not suggested.
        let tooMuch = record(60_000, at(3, 10), .income, merchant: "Zelle from Sam Rivera", title: "Zelle payment")
        XCTAssertFalse(try XCTUnwrap(ClassificationAdvisor.question(for: tooMuch, context: context)).suggestions.contains(where: \.hasEvidence))

        // Notes are editable free text and are never read.
        let onlyInNotes = record(20_000, at(3, 10), .income, title: "Deposit", notes: "Repayment from Sam Rivera")
        XCTAssertFalse(try XCTUnwrap(ClassificationAdvisor.question(for: onlyInNotes, context: context)).suggestions.contains(where: \.hasEvidence))

        let payment = record(66_277, at(3, 15), merchant: "Northwind Auto Finance", title: "Payment")
        let loanFirst = try XCTUnwrap(ClassificationAdvisor.question(for: payment, context: context)?.suggestions.first)
        XCTAssertEqual(loanFirst.purpose, .loanPayment)
        XCTAssertEqual(loanFirst.loanId, l.id)
        // Even a matching loan payment is only a suggestion, and no breakdown is proposed.
        XCTAssertTrue(loanFirst.evidence?.contains("yours to enter") ?? false)

        let review = ClassificationAdvisor.review([fromSam, tooMuch, onlyInNotes, payment, record(1_200, at(3, 11), title: "Coffee")], context: context, now: at(3, 20))
        XCTAssertEqual(review.map(\.record.id), [payment.id, fromSam.id])
        XCTAssertTrue(ClassificationAdvisor.review([payment], context: context, now: at(9, 1)).isEmpty)   // older than the review window
    }

    func testAssistantStaysQuietForConfirmedAndAdjustmentRecords() {
        let r = record(20_000, at(3, 10), .income, merchant: "Venmo", title: "Venmo payment")
        var ledger = LiabilityLedger()
        ledger.classifications = [purpose(r, .giftReceived)]
        XCTAssertNil(ClassificationAdvisor.question(for: r, context: ClassificationContext(ledger: ledger, calendar: calendar)))
        XCTAssertNil(ClassificationAdvisor.question(for: record(5, at(3, 10), .adjustment), context: ClassificationContext(calendar: calendar)))
        // An ordinary card purchase gets the options on request but is not flagged as ambiguous.
        let coffee = record(450, at(3, 10), merchant: "Corner Cafe", title: "Coffee")
        XCTAssertEqual(ClassificationAdvisor.question(for: coffee, context: ClassificationContext(calendar: calendar))?.isAmbiguous, false)
    }

    func testTransfersAreSuggestedFromAccountTypes() throws {
        let checking = ClassificationContext.Account(id: UUID(), name: "Checking", type: .debitCard)
        let card = ClassificationContext.Account(id: UUID(), name: "Everyday Card", type: .creditCard)
        let brokerage = ClassificationContext.Account(id: UUID(), name: "Brokerage", type: .investment)
        let context = ClassificationContext(accounts: [checking, card, brokerage], calendar: calendar)
        let toCard = record(30_000, at(3, 10), .transfer, from: checking.id, to: card.id)
        XCTAssertEqual(try XCTUnwrap(ClassificationAdvisor.question(for: toCard, context: context)).suggestions.first?.purpose, .creditCardRepayment)
        let toBroker = record(30_000, at(3, 10), .transfer, from: checking.id, to: brokerage.id)
        XCTAssertEqual(try XCTUnwrap(ClassificationAdvisor.question(for: toBroker, context: context)).suggestions.first?.purpose, .investmentContribution)
        let fromBroker = record(30_000, at(3, 10), .transfer, from: brokerage.id, to: checking.id)
        XCTAssertEqual(try XCTUnwrap(ClassificationAdvisor.question(for: fromBroker, context: context)).suggestions.first?.purpose, .investmentWithdrawal)
    }

    func testChannelDetectionNeedsExactlyOneChannelWord() {
        XCTAssertEqual(PaymentChannel.detect(in: record(1, at(1, 1), merchant: "VENMO *PAYMENT", title: "x")), .venmo)
        XCTAssertNil(PaymentChannel.detect(in: record(1, at(1, 1), merchant: "Zelle or Venmo", title: "x")))
        XCTAssertNil(PaymentChannel.detect(in: record(1, at(1, 1), merchant: "Grocer", title: "Food", notes: "paid by zelle")))
    }

    // MARK: Explanation and association preview

    func testExplanationSaysWhatTheTransactionDid() {
        let l = loan("Car loan", lender: "Northwind Auto Finance")
        let paid = record(66_277, at(3, 15)), open = record(40_000, at(3, 16)), plain = record(1_500, at(3, 17))
        var ledger = LiabilityLedger()
        ledger.loans = [l]
        ledger.payments = [fact(l, paid, example), fact(l, open, nil)]
        ledger.classifications = [purpose(paid, .loanPayment, loan: l.id), purpose(open, .loanPayment, loan: l.id)]

        let e = TransactionExplainer.explain(paid, ledger: ledger)
        XCTAssertEqual(e.purpose, .loanPayment)
        XCTAssertEqual(e.spendingMinorUnits, 10_000)
        XCTAssertEqual(e.debtReductionMinorUnits, 56_277)
        XCTAssertEqual(e.lines.map(\.label), ["Principal", "Interest"])
        XCTAssertEqual(e.affected, "Car loan, Northwind Auto Finance.")
        XCTAssertNil(e.needsConfirmation)

        let u = TransactionExplainer.explain(open, ledger: ledger)
        XCTAssertEqual(u.spendingMinorUnits, 40_000)
        XCTAssertEqual(u.debtReductionMinorUnits, 0)
        XCTAssertTrue(u.lines.isEmpty)
        XCTAssertNotNil(u.needsConfirmation)

        let p = TransactionExplainer.explain(plain, ledger: ledger)
        XCTAssertEqual(p.purpose, .unclassified)
        XCTAssertEqual(p.spendingMinorUnits, 1_500)
        XCTAssertNil(p.affected)       // no relationship is stored, so none is shown
    }

    func testAssociationPreviewShowsTheChangeBeforeItIsMade() {
        let l = loan()
        let r = record(66_277, at(3, 15))
        var ledger = LiabilityLedger()
        ledger.loans = [l]
        ledger.events = [reported(l, 1_000_000, at(3, 1))]
        let p = LoanAssociationPreview.make(record: r, loan: l, allocation: example, ledger: ledger, hasReceipt: true, hasStatementMatch: true, hasBill: false,
                                            now: at(3, 20), calendar: calendar)
        XCTAssertEqual(p.spendingBeforeMinorUnits, 66_277)
        XCTAssertEqual(p.spendingAfterMinorUnits, 10_000)
        XCTAssertEqual(p.principalMinorUnits, 56_277)
        XCTAssertEqual(p.balanceBeforeMinorUnits, 1_000_000)
        XCTAssertEqual(p.balanceAfterMinorUnits, 943_723)
        XCTAssertTrue(p.notes.contains("Its receipt stays attached."))
        XCTAssertTrue(p.notes.contains("Its statement match stays as it is."))

        let none = LoanAssociationPreview.make(record: r, loan: l, allocation: nil, ledger: ledger, hasReceipt: false, hasStatementMatch: false, hasBill: false,
                                               now: at(3, 20), calendar: calendar)
        XCTAssertEqual(none.spendingAfterMinorUnits, 66_277)
        XCTAssertEqual(none.balanceAfterMinorUnits, 1_000_000)

        // Dated before the reported balance: already inside it, so it is not taken off again.
        let early = record(66_277, at(2, 15))
        let e = LoanAssociationPreview.make(record: early, loan: l, allocation: example, ledger: ledger, hasReceipt: false, hasStatementMatch: false,
                                            hasBill: false, now: at(3, 20), calendar: calendar)
        XCTAssertEqual(e.balanceAfterMinorUnits, 1_000_000)
    }

    // MARK: Net worth and overview

    func testNetWorthAddsLoansOnceAndNeverMixesCurrencies() {
        let auto = loan("Car"), card = loan("Card", kind: .creditCard), euro = loan("Euro loan", currency: "EUR")
        let lent = PersonalDebtRecord(direction: .lent, counterparty: "Sam", originalMinorUnits: 10_000, currencyCode: "USD", date: at(1, 5), createdAt: at(1, 5))
        let owed = PersonalDebtRecord(direction: .borrowed, counterparty: "Ana", originalMinorUnits: 20_000, currencyCode: "USD", date: at(1, 5), createdAt: at(1, 5))
        var ledger = LiabilityLedger()
        ledger.loans = [auto, card, euro]
        ledger.events = [reported(auto, 300_000, at(3, 1)), reported(card, 50_000, at(3, 1)), reported(euro, 999_999, at(3, 1))]
        ledger.debts = [lent, owed]

        let base = NetWorth(cashMinorUnits: 0, bankMinorUnits: 500_000, investmentsMinorUnits: 0, creditCardDebtMinorUnits: 0)
        let s = NetWorthStatement.make(base: base, currencyCode: "USD", ledger: ledger, now: at(3, 10), calendar: calendar)
        XCTAssertEqual(s.loansMinorUnits, 300_000)
        XCTAssertEqual(s.cardLoansMinorUnits, 50_000)
        XCTAssertEqual(s.borrowedMinorUnits, 20_000)
        XCTAssertEqual(s.receivablesMinorUnits, 10_000)
        XCTAssertEqual(s.assetsMinorUnits, 510_000)
        XCTAssertEqual(s.liabilitiesMinorUnits, 370_000)
        XCTAssertEqual(s.netWorthMinorUnits, 140_000)
        XCTAssertTrue(s.warnings.contains { $0.contains("EUR") })

        // The monthly check-in already reports card debt: the card under Loans & Debts is not added again.
        let withCards = NetWorth(cashMinorUnits: 0, bankMinorUnits: 500_000, investmentsMinorUnits: 0, creditCardDebtMinorUnits: 40_000)
        let t = NetWorthStatement.make(base: withCards, currencyCode: "USD", ledger: ledger, now: at(3, 10), calendar: calendar)
        XCTAssertEqual(t.cardLoansMinorUnits, 0)
        XCTAssertTrue(t.cardLoansCoveredByCheckIn)
        XCTAssertEqual(t.liabilitiesMinorUnits, 40_000 + 300_000 + 20_000)

        // Nothing tracked: the figure is exactly the old one.
        let plain = NetWorthStatement.make(base: withCards, currencyCode: "USD", ledger: .empty, now: at(3, 10), calendar: calendar)
        XCTAssertEqual(plain.netWorthMinorUnits, withCards.netWorthMinorUnits)
        XCTAssertFalse(plain.includesLiabilities)
        XCTAssertTrue(plain.warnings.isEmpty)
    }

    func testOverviewTotalsPerCurrency() {
        let weekly = loan("Weekly", payment: 10_000, frequency: .weekly), monthly = loan("Monthly", payment: 30_000)
        let euro = loan("Euro", currency: "EUR", payment: 5_000), closed = loan("Old", payment: 1, status: .paidOff)
        let paused = loan("Student", kind: .student, payment: 20_000, status: .deferment), unknown = loan("No payment", payment: nil)
        let open = record(30_000, at(3, 5))
        var ledger = LiabilityLedger()
        ledger.loans = [weekly, monthly, euro, closed, paused, unknown]
        ledger.events = [reported(weekly, 100_000, at(3, 1)), reported(monthly, 200_000, at(3, 1)), reported(euro, 70_000, at(3, 1)),
                         reported(paused, 900_000, at(3, 1)), reported(unknown, 1_000, at(3, 1))]
        ledger.payments = [fact(monthly, open, nil)]
        let o = LiabilityOverviewBuilder.build(ledger, now: at(3, 10), calendar: calendar)
        XCTAssertEqual(o.outstanding, [CurrencyAmount(currencyCode: "USD", minorUnits: 1_201_000), CurrencyAmount(currencyCode: "EUR", minorUnits: 70_000)])
        XCTAssertEqual(o.monthlyObligations.first { $0.currencyCode == "USD" }?.minorUnits, 43_333 + 30_000)   // weekly × 52 ÷ 12, paused loan left out
        XCTAssertEqual(o.monthlyObligations.first { $0.currencyCode == "EUR" }?.minorUnits, 5_000)
        XCTAssertEqual(o.openLoanCount, 5)
        XCTAssertEqual(o.closedLoanCount, 1)
        XCTAssertEqual(o.loansWithoutPayment, 1)
        XCTAssertEqual(o.paymentsNeedingAllocation.count, 1)
    }

    // MARK: Insights

    func testDebtInsightsAreFactsFromRecords() {
        let soon = loan("Soon", payment: 30_000, next: at(3, 13)), late = loan("Late", payment: 30_000, next: at(3, 1))
        let stale = loan("Stale", original: 400_000), variable = loan("Variable", interest: .variable, rate: 5_000)
        let open = record(30_000, at(3, 5))
        var ledger = LiabilityLedger()
        ledger.loans = [soon, late, stale, variable]
        ledger.events = [reported(soon, 100_000, at(3, 1)), reported(late, 100_000, at(3, 1)), reported(stale, 300_000, at(1, 2, year: 2026)),
                         reported(variable, 100_000, at(3, 1))]
        ledger.payments = [fact(soon, open, nil)]
        let insights = DebtInsights.build(ledger: ledger, records: [open], now: at(3, 10), calendar: calendar)
        let kinds = Dictionary(grouping: insights, by: \.kind)
        XCTAssertEqual(kinds[.paymentApproaching]?.map(\.loanId), [soon.id])
        XCTAssertEqual(kinds[.paymentDatePassed]?.map(\.loanId), [late.id])
        // A date passing is never called a missed payment.
        XCTAssertTrue(kinds[.paymentDatePassed]?.first?.detail.contains("doesn't assume a payment was missed") ?? false)
        XCTAssertEqual(kinds[.balanceNotUpdated]?.map(\.loanId), [stale.id])
        XCTAssertEqual(kinds[.progress]?.map(\.loanId), [stale.id])
        XCTAssertEqual(kinds[.needsBreakdown]?.map(\.transactionId), [open.id])
        XCTAssertNil(kinds[.rateReview])     // created 1 Jan 2027: reviewed recently enough
        XCTAssertTrue(DebtInsights.build(ledger: .empty, records: [], now: at(3, 10), calendar: calendar).isEmpty)
        // No insight recommends a product or refinancing.
        XCTAssertFalse(insights.contains { $0.title.lowercased().contains("refinanc") || $0.detail.lowercased().contains("refinanc") })
    }

    // MARK: Larger histories

    /// Measures the projection every report runs, at 1,000, 10,000 and 50,000 transactions with one in ten
    /// classified. The times are printed for the test log; the bound is deliberately loose so a slow runner can't fail it.
    func testReportingProjectionAtOneTenAndFiftyThousand() {
        let l = loan()
        for count in [1_000, 10_000, 50_000] {
            var records: [TransactionRecord] = []
            var ledger = LiabilityLedger()
            records.reserveCapacity(count)
            for i in 0..<count {
                let r = record(Int64(1_000 + i % 9_000), at(1, 1).addingTimeInterval(Double(i) * 600), i % 7 == 0 ? .income : .expense)
                records.append(r)
                guard i % 10 == 0 else { continue }
                if r.transactionType == .expense {
                    ledger.payments.append(fact(l, r, LoanAllocation(principalMinorUnits: r.amountMinorUnits - 100, interestMinorUnits: 100)))
                    ledger.classifications.append(purpose(r, .loanPayment, loan: l.id))
                } else {
                    ledger.classifications.append(purpose(r, .moneyBorrowed))
                }
            }
            let started = Date()
            let counted = LedgerReporting.reportingRecords(records, ledger: ledger)
            let plan = LedgerReporting.reportingRecords(records, ledger: ledger, mode: .cashPlan)
            let seconds = Date().timeIntervalSince(started)
            print("LIABILITY-PERF reportingRecords x2 count=\(count) ms=\(Int(seconds * 1_000))")
            XCTAssertLessThan(counted.count, count)
            XCTAssertGreaterThan(plan.count, 0)
            XCTAssertLessThan(seconds, 20)
        }
        // A loan with 5,000 payments: the balance and its history.
        var events = [reported(l, 900_000_000, at(1, 1, year: 2020))]
        var payments: [LoanPaymentFact] = []
        for i in 0..<5_000 {
            let r = record(50_000, at(1, 2, year: 2020).addingTimeInterval(Double(i) * 43_200))
            payments.append(fact(l, r, LoanAllocation(principalMinorUnits: 40_000, interestMinorUnits: 10_000)))
        }
        events.append(event(l, .capitalizedInterest, 1_000, at(6, 1, year: 2020)))
        let started = Date()
        let balance = LoanMath.balance(loanId: l.id, events: events, payments: payments, asOf: at(1, 1, year: 2030), calendar: calendar)
        let totals = LoanMath.totals(loanId: l.id, events: events, payments: payments)
        print("LIABILITY-PERF balance+totals payments=5000 ms=\(Int(Date().timeIntervalSince(started) * 1_000))")
        XCTAssertEqual(balance?.principalMinorUnits, 900_000_000 - 5_000 * 40_000 + 1_000)
        XCTAssertEqual(totals.interestPaidMinorUnits, 50_000_000)
    }
}
