import XCTest
@testable import TallySeam

/// One deterministic ledger, checked on every calculation path against figures worked out by hand and by a separate
/// script (docs/release/FINANCIAL_RECONCILIATION.md). Amounts are minor units. New York, February and March 2028
/// (leap day, daylight saving on March 12). Nothing here reads the clock, the locale or storage.
final class LedgerReconciliationTests: XCTestCase {
    // MARK: Fixture

    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        c.locale = Locale(identifier: "en_US_POSIX")
        c.firstWeekday = 1
        return c
    }()

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9, _ min: Int = 0, _ s: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }
    private func uid(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))! }

    private var pay: UUID { uid(901) }
    private var rent: UUID { uid(902) }
    private var dining: UUID { uid(903) }
    private var food: UUID { uid(904) }
    private var medical: UUID { uid(905) }
    private var alex: UUID { uid(801) }
    private var sam: UUID { uid(802) }
    private var loanA: UUID { uid(701) }
    private var loanB: UUID { uid(702) }
    private var lentDebt: UUID { uid(711) }
    private var borrowedDebt: UUID { uid(712) }

    private var now: Date { day(2028, 3, 15, 12) }
    private var february: DateRange { calendar.monthRange(containing: day(2028, 2, 10)) }
    private var march: DateRange { calendar.monthRange(containing: now) }

    private func tx(_ n: Int, _ date: Date, _ type: TransactionType, _ minor: Int64, _ code: String = "USD", _ category: UUID? = nil,
                    refund: Bool = false, countedMonth: Int? = nil) -> TransactionRecord {
        TransactionRecord(id: uid(n), transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: minor, currencyCode: code,
                          title: "T\(n)", transactionType: type, categoryId: category, isRefund: refund, countedMonth: countedMonth)
    }

    private var raw: [TransactionRecord] {
        [
            tx(1, day(2028, 2, 1), .income, 500_000, "USD", pay),
            tx(2, day(2028, 2, 2), .expense, 150_000, "USD", rent),
            tx(3, day(2028, 2, 10, 19), .expense, 10_000, "USD", dining),                       // split in three
            tx(4, day(2028, 2, 12), .income, 5_000, "USD", pay),                                 // 33.33 of it settles Alex's share
            tx(5, day(2028, 2, 15), .expense, 66_277),                                           // loan A, 562.77 + 100.00
            tx(6, day(2028, 2, 29, 23, 59, 59), .expense, 12_345, "USD", food),                  // last second of leap day
            tx(7, day(2028, 2, 28), .income, 500_000, "USD", pay, countedMonth: 202_803),        // March salary paid early
            tx(8, day(2028, 3, 1, 0), .expense, 8_005, "USD", food),                             // first instant of March
            tx(9, day(2028, 3, 2), .income, 100_000),                                            // borrowed
            tx(10, day(2028, 3, 3), .transfer, 70_000),                                          // into an investment account
            tx(11, day(2028, 3, 4), .expense, 2_000, "USD", dining),
            tx(12, day(2028, 3, 5), .expense, 4_500, "USD", dining, refund: true),               // refund above the month's spend
            tx(13, day(2028, 3, 6), .expense, 20_000, "USD", medical),                           // 120.00 reimbursed
            tx(14, day(2028, 3, 6, 10), .expense, 0, "USD", food),
            tx(15, day(2028, 3, 7), .expense, 6_000, "USD", food),                               // bought on the card
            tx(16, day(2028, 3, 8), .transfer, 30_000),                                          // loan B, 250.00 + 50.00
            tx(17, day(2028, 3, 9), .expense, 50_000),                                           // lent
            tx(18, day(2028, 3, 10), .income, 12_000),                                           // reimbursement of 13
            tx(19, day(2028, 3, 12, 3, 30), .expense, 4_000, "USD", food),                       // just after the clocks change
            tx(20, day(2028, 3, 13), .income, 20_000),                                           // part of the loan to a friend, back
            tx(21, day(2028, 3, 14), .expense, 40_000),                                          // borrowed money paid back
            tx(22, day(2028, 3, 14, 10), .transfer, 6_000),                                      // card repayment
            tx(23, day(2028, 3, 15), .expense, 66_277),                                          // loan A, no breakdown yet
            tx(24, day(2028, 3, 15, 10), .adjustment, 999),
            tx(25, day(2028, 3, 28), .expense, 2_500, "USD", food),                              // entered ahead of time
            tx(26, day(2028, 3, 31, 23, 59, 59), .expense, 1_000, "USD", food),                  // last second of March
            tx(27, day(2028, 4, 1, 0), .expense, 700, "USD", food),                              // first instant of April
            tx(28, day(2028, 3, 5), .expense, 1_234, "JPY", food),
            tx(29, day(2028, 3, 5), .income, 300_000, "JPY", pay),
            tx(30, day(2028, 3, 5), .expense, 1_255, "KWD", food),
            tx(31, day(2028, 3, 6), .expense, 2_000, "KWD", food, refund: true),
        ]
    }

    private var splits: [SplitShare] {
        [SplitShare(transactionId: uid(3), personId: alex, shareMinorUnits: 3_333),
         SplitShare(transactionId: uid(3), personId: sam, shareMinorUnits: 3_333)]
    }
    private var settlements: [SplitLedgerValue] {
        [SplitLedgerValue(id: uid(811), personId: alex, kind: .theyPaidMe, amountMinorUnits: 3_333, currencyCode: "USD", linkedTransactionId: uid(4))]
    }

    private var ledger: LiabilityLedger {
        let at = day(2028, 1, 31)
        func loan(_ id: UUID, _ name: String) -> LoanRecord {
            LoanRecord(id: id, name: name, kind: .personal, currencyCode: "USD", interestType: .fixed, rateMilliPercent: 6_000, createdAt: at)
        }
        func purpose(_ n: Int, _ p: TransactionPurpose, loan: UUID? = nil, debt: UUID? = nil, expense: UUID? = nil) -> TransactionClassificationRecord {
            TransactionClassificationRecord(id: uid(500 + n), transactionId: uid(n), purpose: p, loanId: loan, personalDebtId: debt,
                                            linkedTransactionId: expense, confirmedAt: at)
        }
        func fact(_ n: Int, _ loan: UUID, _ a: LoanAllocation?) -> LoanPaymentFact {
            let t = raw.first { $0.id == uid(n) }!
            return LoanPaymentFact(payment: LoanPaymentRecord(id: uid(600 + n), loanId: loan, transactionId: uid(n), allocation: a, createdAt: at),
                                   date: t.transactionDate, amountMinorUnits: t.amountMinorUnits)
        }
        var l = LiabilityLedger()
        l.loans = [loan(loanA, "A"), loan(loanB, "B")]
        l.events = [LoanBalanceEventRecord(id: uid(721), loanId: loanA, date: at, kind: .reportedBalance, amountMinorUnits: 2_000_000, createdAt: at),
                    LoanBalanceEventRecord(id: uid(722), loanId: loanB, date: at, kind: .reportedBalance, amountMinorUnits: 500_000, createdAt: at)]
        l.payments = [fact(5, loanA, LoanAllocation(principalMinorUnits: 56_277, interestMinorUnits: 10_000)),
                      fact(16, loanB, LoanAllocation(principalMinorUnits: 25_000, interestMinorUnits: 5_000)),
                      fact(23, loanA, nil)]
        l.debts = [PersonalDebtRecord(id: lentDebt, direction: .lent, counterparty: "Kim", originalMinorUnits: 50_000, currencyCode: "USD",
                                      date: day(2028, 3, 9), transactionId: uid(17), createdAt: at),
                   PersonalDebtRecord(id: borrowedDebt, direction: .borrowed, counterparty: "Lee", originalMinorUnits: 100_000, currencyCode: "USD",
                                      date: day(2028, 3, 2), transactionId: uid(9), createdAt: at)]
        l.debtEntries = [PersonalDebtEntryRecord(id: uid(731), debtId: lentDebt, kind: .repayment, amountMinorUnits: 20_000, date: day(2028, 3, 13),
                                                 transactionId: uid(20), createdAt: at),
                         PersonalDebtEntryRecord(id: uid(732), debtId: borrowedDebt, kind: .repayment, amountMinorUnits: 40_000, date: day(2028, 3, 14),
                                                 transactionId: uid(21), createdAt: at)]
        l.classifications = [
            purpose(5, .loanPayment, loan: loanA), purpose(16, .loanPayment, loan: loanB), purpose(23, .loanPayment, loan: loanA),
            purpose(9, .moneyBorrowed, debt: borrowedDebt), purpose(21, .borrowedMoneyRepaid, debt: borrowedDebt),
            purpose(17, .moneyLent, debt: lentDebt), purpose(20, .loanRepaymentReceived, debt: lentDebt),
            purpose(10, .investmentContribution), purpose(18, .reimbursement, expense: uid(13)), purpose(22, .creditCardRepayment),
        ]
        return l
    }

    /// The order every screen uses: the person's share first, then purposes.
    private var personal: [TransactionRecord] { SplitMath.personalRecords(raw, splits: splits, ledger: settlements) }
    private var spending: [TransactionRecord] { LedgerReporting.reportingRecords(personal, ledger: ledger, mode: .spending) }
    private var cashPlan: [TransactionRecord] { LedgerReporting.reportingRecords(personal, ledger: ledger, mode: .cashPlan) }
    private var finance: FinanceCalculationService { FinanceCalculationService(calendar: calendar) }

    // MARK: Spending and income (Home, Reports, Insights, Wrapped, Global, family totals)

    func testMonthlyTotals() {
        let feb = finance.summary(of: spending, in: february, currencyCode: "USD")
        XCTAssertEqual(feb.incomeMinorUnits, 501_667)
        XCTAssertEqual(feb.expenseMinorUnits, 175_679)
        let mar = finance.summary(of: spending, in: march, currencyCode: "USD")
        XCTAssertEqual(mar.incomeMinorUnits, 500_000)
        XCTAssertEqual(mar.expenseMinorUnits, 98_282)
        let april = finance.summary(of: spending, in: calendar.monthRange(containing: day(2028, 4, 2)), currencyCode: "USD")
        XCTAssertEqual(april.expenseMinorUnits, 700)
        XCTAssertEqual(april.incomeMinorUnits, 0)
        let empty = finance.summary(of: [], in: march, currencyCode: "USD")
        XCTAssertEqual(empty.incomeMinorUnits, 0)
        XCTAssertEqual(empty.expenseMinorUnits, 0)
    }

    func testCurrenciesAreNeverMixed() {
        let yen = finance.summary(of: spending, in: march, currencyCode: "JPY")
        XCTAssertEqual(yen.expenseMinorUnits, 1_234)
        XCTAssertEqual(yen.incomeMinorUnits, 300_000)
        XCTAssertEqual(finance.summary(of: spending, in: march, currencyCode: "KWD").expenseMinorUnits, -745, "a refund above the spend is negative")
        XCTAssertEqual(finance.summary(of: spending, in: march, currencyCode: "EUR").expenseMinorUnits, 0)
    }

    func testCategoriesAddUpToTheMonth() {
        let rows = finance.expensesByCategoryIncludingNegative(spending, in: march, currencyCode: "USD")
        func value(_ id: UUID?) -> Int64 { rows.first { $0.0 == id }?.1 ?? 0 }
        XCTAssertEqual(value(food), 21_505)
        XCTAssertEqual(value(dining), -2_500)
        XCTAssertEqual(value(medical), 8_000)
        XCTAssertEqual(value(nil), 71_277)
        XCTAssertEqual(rows.map(\.1).clampedSum(), 98_282)
    }

    func testEveryPathGivesTheSameMonth() throws {
        XCTAssertEqual(finance.dailyExpenses(spending, in: march, currencyCode: "USD").map(\.minorUnits).clampedSum(), 98_282)
        let flows = finance.monthlyFlows(spending, endingWith: now, count: 2, currencyCode: "USD")
        XCTAssertEqual(flows.map(\.expenseMinorUnits), [175_679, 98_282])
        XCTAssertEqual(flows.map(\.incomeMinorUnits), [501_667, 500_000])
        XCTAssertEqual(TallyGlobalService.currencyTotals(records: spending, in: march, calendar: calendar).first { $0.currencyCode == "USD" }?.expenseMinorUnits, 98_282)
        var options = FamilyShareOptions()
        options.includeTotals = true
        let snapshot = try FamilySharingService.make(options, input: FamilyShareInput(
            records: spending, categoryNames: [food: "Food", dining: "Dining", medical: "Medical"], budgets: [], bills: [], goals: [],
            currencyCode: "USD", month: now, now: now, calendar: calendar))
        XCTAssertEqual(snapshot.totals?.spendingMinorUnits, 98_282)
        XCTAssertEqual(snapshot.totals?.incomeMinorUnits, 500_000)
        XCTAssertEqual(snapshot.categories?.map(\.spentMinorUnits).clampedSum(), 98_282)
        let flow = LedgerReporting.cashFlow(personal, ledger: ledger, in: march, currencyCode: "USD", calendar: calendar)
        XCTAssertEqual(flow.spendingMinorUnits, 98_282)
        XCTAssertEqual(flow.incomeMinorUnits, 500_000)
    }

    func testYearToDateIncludesTheLeapDayAndStopsTonight() {
        let s = finance.summary(of: spending, in: calendar.yearToDateRange(now: now), currencyCode: "USD")
        XCTAssertEqual(s.incomeMinorUnits, 1_001_667)
        XCTAssertEqual(s.expenseMinorUnits, 270_461)
    }

    // MARK: Cash flow (Reports)

    func testCashFlowLinesReconcile() {
        let b = LedgerReporting.cashFlow(personal, ledger: ledger, in: march, currencyCode: "USD", calendar: calendar)
        XCTAssertEqual(b.cashOutMinorUnits, 295_282)
        XCTAssertEqual(b.cashInMinorUnits, 632_000)
        XCTAssertEqual(b.debtPrincipalMinorUnits, 65_000)
        XCTAssertEqual(b.interestAndFeesMinorUnits, 5_000)
        XCTAssertEqual(b.movedOrLentMinorUnits, 120_000)
        XCTAssertEqual(b.unallocatedLoanPaymentsMinorUnits, 66_277)
        XCTAssertEqual(b.otherNotSpendingMinorUnits, 12_000, "the reimbursed part of the medical bill")
        XCTAssertEqual(b.spendingMinorUnits + b.debtPrincipalMinorUnits + b.movedOrLentMinorUnits + b.otherNotSpendingMinorUnits, b.cashOutMinorUnits)
        XCTAssertEqual(b.notIncomeMinorUnits, 132_000)
    }

    // MARK: Budgets, allowance

    func testBudgetsCountTheWholeLoanPayment() {
        let budgets = [BudgetRecord(id: uid(1), categoryId: nil, amountMinorUnits: 300_000, currencyCode: "USD", effectiveStartMonth: march.start),
                       BudgetRecord(id: uid(2), categoryId: food, amountMinorUnits: 20_000, currencyCode: "USD", effectiveStartMonth: march.start),
                       BudgetRecord(id: uid(3), categoryId: dining, amountMinorUnits: 10_000, currencyCode: "USD", effectiveStartMonth: march.start),
                       BudgetRecord(id: uid(4), categoryId: food, amountMinorUnits: 1_234, currencyCode: "JPY", effectiveStartMonth: march.start)]
        let p = Dictionary(uniqueKeysWithValues: BudgetCalculationService(finance: finance).progress(budgets: budgets, records: cashPlan, month: now)
            .map { ($0.id, $0) })
        XCTAssertEqual(p[uid(1)]?.spentMinorUnits, 163_282)
        XCTAssertEqual(p[uid(2)]?.spentMinorUnits, 21_505)
        XCTAssertEqual(p[uid(2)]?.status, .over)
        XCTAssertEqual(p[uid(3)]?.spentMinorUnits, -2_500)
        XCTAssertEqual(p[uid(3)]?.remainingMinorUnits, 12_500)
        XCTAssertEqual(p[uid(4)]?.spentMinorUnits, 1_234)
        XCTAssertEqual(p[uid(4)]?.status, .nearLimit, "exactly at the limit isn't over")
        XCTAssertEqual(finance.summary(of: cashPlan, in: february, currencyCode: "USD").expenseMinorUnits, 231_956)
    }

    func testDailyAllowance() {
        let r = DailyAllowanceService.evaluate(DailyAllowanceInput(
            now: now, calendar: calendar, currencyCode: "USD", monthlyBudgetMinorUnits: 300_000, previousMonthBudgetMinorUnits: 250_000,
            records: cashPlan,
            bills: [AllowanceBillInput(id: uid(41), title: "Rent", expectedAmountMinorUnits: 150_000, currencyCode: "USD", rule: .monthly,
                                       customIntervalDays: nil, nextDueDate: day(2028, 3, 20, 0), isActive: true)],
            reserves: [SpendingReserveRecord(id: uid(42), title: "Dinner", amountMinorUnits: 5_000, currencyCode: "USD", monthKey: 202_803, createdAt: march.start),
                       SpendingReserveRecord(id: uid(43), title: "Old", amountMinorUnits: 9_999, currencyCode: "USD", monthKey: 202_802, createdAt: march.start)],
            rollover: .unspentAndOverspending))
        XCTAssertEqual(r.daysLeft, 17)
        XCTAssertEqual(r.rolloverMinorUnits, 18_044)
        XCTAssertEqual(r.spentBeforeTodayMinorUnits, 93_505)
        XCTAssertEqual(r.spentTodayMinorUnits, 66_277)
        XCTAssertEqual(r.spentLaterThisMonthMinorUnits, 3_500)
        XCTAssertEqual(r.spentThisMonthMinorUnits, 163_282, "the same figure as Budgets")
        XCTAssertEqual(r.billsMinorUnits, 150_000)
        XCTAssertEqual(r.reservedMinorUnits, 5_000)
        XCTAssertEqual(r.availableMinorUnits, 66_039)
        XCTAssertEqual(r.dailyAllowanceMinorUnits, 3_884)
        XCTAssertEqual(r.leftTodayMinorUnits, -62_393)
        XCTAssertEqual(r.projection?.projectedMonthMinorUnits, 360_531)
    }

    // MARK: Balances and net worth

    func testNetWorth() {
        let holdings = [
            InvestmentHolding(id: uid(51), ticker: "AAA", name: "A", kind: .stock, shareMicros: 2_500_000, purchasePriceMinorUnits: 100_000,
                              currentPriceMinorUnits: 123_456, currencyCode: "USD", priceUpdatedAt: now),
            InvestmentHolding(id: uid(52), ticker: "BBB", name: "B", kind: .etf, shareMicros: 333_333, purchasePriceMinorUnits: 1_000,
                              currentPriceMinorUnits: 1_001, currencyCode: "USD", priceUpdatedAt: now),
            InvestmentHolding(id: uid(53), ticker: "CCC", name: "C", kind: .stock, shareMicros: 9_000_000, purchasePriceMinorUnits: 1_000,
                              currentPriceMinorUnits: 1_000, currencyCode: "JPY", priceUpdatedAt: now),
        ]
        let checkIn = SnapshotBalances(month: 202_803, currencyCode: "USD", cashMinorUnits: 20_000, bankMinorUnits: 1_000_000,
                                       investmentsMinorUnits: 300_000, creditCardDebtMinorUnits: 45_000, recordedAt: march.start)
        let o = NetWorthOverview.make(snapshots: [checkIn], holdings: holdings, ledger: ledger, currencyCode: "USD", now: now, calendar: calendar)
        XCTAssertEqual(o.statement.base.investmentsMinorUnits, 308_974, "holdings replace the reported investments, never both")
        XCTAssertEqual(o.statement.loansMinorUnits, 2_418_723)
        XCTAssertEqual(o.statement.receivablesMinorUnits, 30_000)
        XCTAssertEqual(o.statement.borrowedMinorUnits, 60_000)
        XCTAssertEqual(o.statement.assetsMinorUnits, 1_358_974)
        XCTAssertEqual(o.statement.liabilitiesMinorUnits, 2_523_723)
        XCTAssertEqual(o.statement.netWorthMinorUnits, -1_164_749)
        XCTAssertEqual(NetWorth(checkIn).netWorthMinorUnits, 1_275_000)
    }

    func testSplitsAndBalances() {
        XCTAssertEqual(SplitMath.equalShares(total: 10_000, count: 3), [3_334, 3_333, 3_333])
        XCTAssertEqual(personal.first { $0.id == uid(3) }?.amountMinorUnits, 3_334)
        XCTAssertEqual(personal.first { $0.id == uid(4) }?.amountMinorUnits, 1_667)
    }

    func testTradeAveragesCostWithFees() throws {
        let after = try InvestmentTradeMath.apply(
            InvestmentTrade(side: .buy, ticker: "AAA", quantityMicros: 1_500_000, priceMinorUnits: 13_333, feesMinorUnits: 495, currencyCode: "USD"),
            to: HoldingPosition(shareMicros: 3_000_000, averageCostMinorUnits: 10_000), holdingCurrency: "USD")
        XCTAssertEqual(after, HoldingPosition(shareMicros: 4_500_000, averageCostMinorUnits: 11_221))
    }

    // MARK: Conversion

    func testConversionUsesTheTypedRatesAndListsWhatIsMissing() {
        let rates = [ExchangeRateRecord(id: uid(61), fromCurrency: "JPY", toCurrency: "USD", rateText: "0.0067", effectiveDate: march.start, createdAt: march.start),
                     ExchangeRateRecord(id: uid(62), fromCurrency: "USD", toCurrency: "KWD", rateText: "0.3075", effectiveDate: march.start, createdAt: march.start)]
        let totals = TallyGlobalService.currencyTotals(records: spending, in: march, calendar: calendar)
        let all = TallyGlobalService.converted(totals, to: "USD", on: now, rates: rates, calendar: calendar)
        XCTAssertEqual(all.incomeMinorUnits, 701_000)
        XCTAssertEqual(all.expenseMinorUnits, 98_867)
        XCTAssertTrue(all.isComplete)
        let partial = TallyGlobalService.converted(totals, to: "USD", on: now, rates: [rates[0]], calendar: calendar)
        XCTAssertEqual(partial.missingCurrencies, ["KWD"])
        XCTAssertEqual(partial.expenseMinorUnits, 99_109)
    }

    func testRoundingPerCurrency() {
        XCTAssertEqual(CurrencyMath.minorUnits(from: Decimal(string: "0.125")!, currencyCode: "USD"), 13)
        XCTAssertEqual(CurrencyMath.minorUnits(from: Decimal(string: "1.2345")!, currencyCode: "KWD"), 1_235)
        XCTAssertEqual(CurrencyMath.minorUnits(from: Decimal(string: "-0.5")!, currencyCode: "JPY"), -1)
    }

    // MARK: Loans, plans, subscriptions, goals

    func testAmortization() throws {
        let payment = try XCTUnwrap(LoanAmortization.levelPayment(principal: 1_000_000, rateMilliPercent: 6_875, periodsPerYear: 12, periods: 24))
        XCTAssertEqual(payment, 44_716)
        var input = AmortizationInput(principalMinorUnits: 1_000_000, rates: [RateStep(from: .distantPast, milliPercent: 6_875)],
                                      paymentMinorUnits: payment, frequency: .monthly, firstPaymentDate: day(2028, 1, 31))
        let base = try LoanAmortization.schedule(input, calendar: calendar).get()
        XCTAssertEqual(base.paymentCount, 24)
        XCTAssertEqual(base.totalInterestMinorUnits, 73_183)
        XCTAssertEqual(base.totalPaidMinorUnits, 1_073_183)
        input.extraPerPaymentMinorUnits = 5_000
        let faster = try LoanAmortization.schedule(input, calendar: calendar).get()
        XCTAssertEqual(faster.paymentCount, 22)
        XCTAssertEqual(faster.totalInterestMinorUnits, 65_542)
    }

    func testRepaymentPlanner() throws {
        let debts = [PlannerDebt(id: uid(71), name: "Card", balanceMinorUnits: 500_000, rateMilliPercent: 20_000, monthlyPaymentMinorUnits: 15_000),
                     PlannerDebt(id: uid(72), name: "Loan", balanceMinorUnits: 200_000, rateMilliPercent: 5_000, monthlyPaymentMinorUnits: 10_000)]
        let avalanche = try RepaymentPlanner.plan(debts: debts, monthlyBudget: 45_000, strategy: .avalanche).get()
        XCTAssertEqual(avalanche.months, 18)
        XCTAssertEqual(avalanche.totalInterestMinorUnits, 84_822)
        XCTAssertEqual(avalanche.totalPaidMinorUnits, 784_822)
        let snowball = try RepaymentPlanner.plan(debts: debts, monthlyBudget: 45_000, strategy: .snowball).get()
        XCTAssertEqual(snowball.months, 18)
        XCTAssertEqual(snowball.totalInterestMinorUnits, 104_387)
    }

    func testSubscriptionProjections() {
        let subs: [(Int64, RecurrenceRule, Int?)] = [(1_599, .monthly, nil), (11_999, .yearly, nil), (499, .weekly, nil), (900, .custom, 45)]
        XCTAssertEqual(subs.compactMap { SubscriptionMath.monthlyAmount(expected: $0.0, rule: $0.1, customDays: $0.2) }.clampedSum(), 5_369)
        XCTAssertEqual(subs.compactMap { SubscriptionMath.yearlyAmount(expected: $0.0, rule: $0.1, customDays: $0.2) }.clampedSum(), 64_435)
    }

    func testSavingsGoal() {
        let goal = SavingsGoalRecord(id: uid(81), title: "Trip", targetMinorUnits: 100_000, currencyCode: "USD", targetDate: day(2028, 6, 30), createdAt: march.start)
        let entries = [GoalContributionRecord(id: uid(82), goalId: goal.id, amountMinorUnits: 30_001, date: day(2028, 2, 1), createdAt: march.start),
                       GoalContributionRecord(id: uid(83), goalId: goal.id, amountMinorUnits: -5_000, date: day(2028, 3, 1), createdAt: march.start),
                       GoalContributionRecord(id: uid(84), goalId: uid(99), amountMinorUnits: 77, date: day(2028, 3, 1), createdAt: march.start)]
        let p = SavingsPlanService.progress(goal, contributions: entries, now: now, calendar: calendar)
        XCTAssertEqual(p.savedMinorUnits, 25_001)
        XCTAssertEqual(p.neededPerMonthMinorUnits, 18_750)
        XCTAssertEqual(p.recentMonthlyPaceMinorUnits, 8_333)
    }

    // MARK: Limits

    func testHugeTotalsStopInsteadOfTrapping() {
        let cap = CurrencyMath.maximumMinorUnits
        let many = (0..<1_000).map { tx(10_000 + $0, day(2028, 3, 2), .expense, cap, "USD", food) }
        XCTAssertEqual(finance.summary(of: many, in: march, currencyCode: "USD").expenseMinorUnits, 10_000_000_000_000_000)
        let damaged = [tx(1, day(2028, 3, 2), .expense, .max, "USD", food), tx(2, day(2028, 3, 2), .expense, .min, "USD", food)]
        XCTAssertLessThanOrEqual(finance.summary(of: damaged, in: march, currencyCode: "USD").expenseMinorUnits, cap)
        XCTAssertEqual(Int64.max.addingClamped(1), .max)
        XCTAssertEqual((-Int64.max).subtractingClamped(5), (-Int64.max).subtractingClamped(1))
        let r = DailyAllowanceService.evaluate(DailyAllowanceInput(now: now, calendar: calendar, currencyCode: "USD", monthlyBudgetMinorUnits: cap,
                                                                   records: many, bills: [], reserves: []))
        XCTAssertEqual(r.dailyAllowanceMinorUnits, 0)
    }

    func testDaylightSavingDayIsOneDay() {
        let d = calendar.dayRange(containing: day(2028, 3, 12, 3, 30))
        XCTAssertEqual(d.end.timeIntervalSince(d.start), 23 * 3_600)
        XCTAssertEqual(finance.summary(of: spending, in: d, currencyCode: "USD").expenseMinorUnits, 4_000)
    }

    func testAnotherTimeZoneMovesOnlyBoundaryRows() {
        var tokyo = calendar
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        // In Tokyo the last second of leap day and of March are already the next month; April 1 midnight stays in April.
        let m = FinanceCalculationService(calendar: tokyo).summary(of: spending, in: tokyo.monthRange(containing: now), currencyCode: "USD")
        XCTAssertEqual(m.expenseMinorUnits, 98_282 + 12_345 - 1_000)
    }
}
