import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Home by month and by year. The year's figures are worked out by hand for one small ledger, and compared with its
/// months on a larger one. New York, 2028 (a leap year), September 20. Synthetic data only.
@MainActor
final class DashboardPeriodTests: XCTestCase {
    private let calendar = DashboardPeriodTests.calendar("America/New_York")
    private let salary = UUID(), food = UUID(), dining = UUID(), loan = UUID(), alex = UUID()
    private let dinner = UUID(), loanPayment = UUID()

    private nonisolated static func calendar(_ zone: String, _ identifier: Calendar.Identifier = .gregorian) -> Calendar {
        var c = Calendar(identifier: identifier)
        c.timeZone = TimeZone(identifier: zone)!
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9, _ min: Int = 0, _ s: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }

    private var now: Date { day(2028, 9, 20, 12) }
    private var finance: FinanceCalculationService { FinanceCalculationService(calendar: calendar) }
    private var budgets: BudgetCalculationService { BudgetCalculationService(finance: finance) }

    private func home(_ date: Date? = nil) -> DashboardViewModel { DashboardViewModel(now: date ?? now, calendar: calendar) }

    // MARK: The ledger

    private func tx(_ id: UUID = UUID(), _ date: Date, _ type: TransactionType, _ minor: Int64, _ category: UUID? = nil, _ code: String = "USD",
                    refund: Bool = false, countedMonth: Int? = nil) -> TransactionRecord {
        TransactionRecord(id: id, transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: minor, currencyCode: code,
                          title: "Synthetic", transactionType: type, categoryId: category, isRefund: refund, countedMonth: countedMonth)
    }

    private var raw: [TransactionRecord] {
        let before = [
            tx(day(2027, 12, 29), .income, 500_000, salary, countedMonth: 202_801),   // January's pay, paid early
            tx(day(2027, 12, 31, 23, 59, 59), .expense, 500, food),                    // last second of 2027
            tx(day(2028, 1, 1, 0), .expense, 1_000, food),                             // first instant of 2028
        ]
        let pay = (2...9).map { tx(day(2028, $0, 1), .income, 500_000, salary) }
        let after = [
            tx(day(2028, 2, 29, 23, 59, 59), .expense, 2_900, food),                   // leap day
            tx(dinner, day(2028, 3, 12, 3, 30), .expense, 10_000, dining),             // 60.00 of it is Alex's
            tx(day(2028, 4, 3), .transfer, 70_000),
            tx(day(2028, 4, 4), .adjustment, 999),
            tx(loanPayment, day(2028, 5, 5), .expense, 60_000),                        // 500.00 principal, 100.00 interest
            tx(day(2028, 6, 6), .expense, 8_000, food),
            tx(day(2028, 7, 7), .expense, 3_000, food, refund: true),
            tx(day(2028, 8, 8), .expense, 1_234, food, "JPY"),
            tx(day(2028, 12, 30), .income, 500_000, salary, countedMonth: 202_901),    // next January's pay
            tx(day(2028, 12, 31, 23, 59, 59), .expense, 700, food),                    // entered ahead of time
            tx(day(2029, 1, 1, 0), .expense, 900, food),                               // first instant of 2029
        ]
        return before + pay + after
    }

    private func tx(_ date: Date, _ type: TransactionType, _ minor: Int64, _ category: UUID? = nil, _ code: String = "USD",
                    refund: Bool = false, countedMonth: Int? = nil) -> TransactionRecord {
        tx(UUID(), date, type, minor, category, code, refund: refund, countedMonth: countedMonth)
    }

    private var ledger: LiabilityLedger {
        let at = day(2027, 12, 1)
        var l = LiabilityLedger()
        l.loans = [LoanRecord(id: loan, name: "Synthetic", kind: .personal, currencyCode: "USD", interestType: .fixed, rateMilliPercent: 6_000, createdAt: at)]
        l.payments = [LoanPaymentFact(payment: LoanPaymentRecord(id: UUID(), loanId: loan, transactionId: loanPayment,
                                                                 allocation: LoanAllocation(principalMinorUnits: 50_000, interestMinorUnits: 10_000), createdAt: at),
                                      date: day(2028, 5, 5), amountMinorUnits: 60_000)]
        l.classifications = [TransactionClassificationRecord(id: UUID(), transactionId: loanPayment, purpose: .loanPayment, loanId: loan,
                                                             personalDebtId: nil, linkedTransactionId: nil, confirmedAt: at)]
        return l
    }

    /// The person's share first, then purposes: what Home counts.
    private func counted(_ mode: ReportingMode) -> [TransactionRecord] {
        let personal = SplitMath.personalRecords(raw, splits: [SplitShare(transactionId: dinner, personId: alex, shareMinorUnits: 6_000)], ledger: [])
        return LedgerReporting.reportingRecords(personal, ledger: ledger, mode: mode)
    }

    private var spending: [TransactionRecord] { counted(.spending) }
    private var cashPlan: [TransactionRecord] { counted(.cashPlan) }

    // MARK: The year's figures

    func testTheYearByHand() {
        let s = home().summary(records: spending, currencyCode: "USD", finance: finance, period: .year)
        XCTAssertEqual(s.incomeMinorUnits, 4_500_000, "Nine months' pay: the first came in December, the next January's isn't here.")
        XCTAssertEqual(s.expenseMinorUnits, 23_600)
        XCTAssertEqual(s.netCashFlowMinorUnits, 4_476_400)
        XCTAssertEqual(s.expenseToIncomeRatio, Decimal(23_600) / Decimal(4_500_000))
        XCTAssertEqual(s.excludedOtherCurrencyCount, 1)

        let categories = finance.expensesByCategory(spending, in: home().range(.year), currencyCode: "USD")
        XCTAssertEqual(categories.first { $0.key == food }?.minorUnits, 9_600)
        XCTAssertEqual(categories.first { $0.key == dining }?.minorUnits, 4_000)
        XCTAssertEqual(categories.map(\.minorUnits).reduce(0, +), 23_600)
        XCTAssertEqual(home().summary(records: spending, currencyCode: "JPY", finance: finance, period: .year).expenseMinorUnits, 1_234)
    }

    func testJanuaryToDecember() {
        let flows = home().cashFlow(records: spending, currencyCode: "USD", finance: finance, period: .year)
        XCTAssertEqual(flows.map { calendar.component(.month, from: $0.monthStart) }, Array(1...12))
        XCTAssertEqual(Set(flows.map { calendar.component(.year, from: $0.monthStart) }), [2028])
        XCTAssertEqual(flows.map(\.incomeMinorUnits), Array(repeating: 500_000, count: 9) + [0, 0, 0])
        XCTAssertEqual(flows.map(\.expenseMinorUnits), [1_000, 2_900, 4_000, 0, 10_000, 8_000, -3_000, 0, 0, 0, 0, 700])
        let month = home().cashFlow(records: spending, currencyCode: "USD", finance: finance, period: .month)
        XCTAssertEqual(month.map { calendar.component(.month, from: $0.monthStart) }, Array(4...9), "A month still shows the six that end with it.")
    }

    func testAYearIsItsMonths() {
        let records = manyRecords(4_000, seed: 7)
        let limits = [BudgetRecord(categoryId: nil, amountMinorUnits: 90_000, effectiveStartMonth: day(2027, 3, 1)),
                      BudgetRecord(categoryId: food, amountMinorUnits: 12_345, effectiveStartMonth: day(2028, 5, 1)),
                      BudgetRecord(categoryId: dining, amountMinorUnits: 7_000, currencyCode: "JPY", effectiveStartMonth: day(2028, 1, 1)),
                      BudgetRecord(categoryId: dining, amountMinorUnits: 7_000, effectiveStartMonth: day(2028, 11, 1)),
                      BudgetRecord(categoryId: food, amountMinorUnits: 1, effectiveStartMonth: day(2028, 1, 1), isActive: false)]
        for (year, today) in [(2026, now), (2027, now), (2028, now), (2028, day(2028, 1, 1, 0)), (2028, day(2028, 12, 31, 23)), (2029, now)] {
            let range = calendar.yearRange(containing: day(year, 6, 1))
            let months = calendar.months(in: range)
            XCTAssertEqual(months.count, 12)
            for code in ["USD", "JPY"] {
                let whole = finance.summary(of: records, in: range, currencyCode: code)
                let parts = months.map { finance.summary(of: records, in: $0, currencyCode: code) }
                XCTAssertEqual(whole.incomeMinorUnits, parts.map(\.incomeMinorUnits).reduce(0, +))
                XCTAssertEqual(whole.expenseMinorUnits, parts.map(\.expenseMinorUnits).reduce(0, +))
                XCTAssertEqual(whole.excludedOtherCurrencyCount, parts.map(\.excludedOtherCurrencyCount).reduce(0, +))
                XCTAssertEqual(finance.monthlyFlows(records, in: range, currencyCode: code),
                               zip(months, parts).map { MonthlyFlow(monthStart: $0.start, incomeMinorUnits: $1.incomeMinorUnits, expenseMinorUnits: $1.expenseMinorUnits) })
            }
            let started = months.filter { $0.start <= today }.map { budgets.progress(budgets: limits, records: records, month: $0.start) }
            let whole = budgets.progress(budgets: limits, records: records, year: range, now: today)
            XCTAssertEqual(Set(whole.map(\.id)), Set(started.joined().map(\.id)), "\(year)")
            for p in whole {
                let own = started.joined().filter { $0.id == p.id }
                XCTAssertEqual(p.budget.amountMinorUnits, own.map(\.budget.amountMinorUnits).reduce(0, +), "\(year): each month's own limit")
                XCTAssertEqual(p.spentMinorUnits, own.map(\.spentMinorUnits).reduce(0, +), "\(year): the same months' spending")
            }
        }
    }

    func testAYearWithNothingInIt() {
        let model = home()
        model.move(.year, by: -5)
        let s = model.summary(records: spending, currencyCode: "USD", finance: finance, period: .year)
        XCTAssertEqual(s, PeriodSummary(currencyCode: "USD"))
        XCTAssertNil(s.expenseToIncomeRatio)
        XCTAssertTrue(model.cashFlow(records: spending, currencyCode: "USD", finance: finance, period: .year).allSatisfy { $0.incomeMinorUnits == 0 && $0.expenseMinorUnits == 0 })
        XCTAssertTrue(model.recent(raw, records: raw, period: .year).isEmpty)
        XCTAssertEqual(text(model, .year).noCashFlow([]), "No income or expenses recorded for 2023.")
    }

    // MARK: Budgets

    func testBudgetsCountOnlyTheirMonths() {
        let overall = BudgetRecord(categoryId: nil, amountMinorUnits: 20_000, effectiveStartMonth: day(2027, 11, 1))
        let groceries = BudgetRecord(categoryId: food, amountMinorUnits: 5_000, effectiveStartMonth: day(2028, 6, 1))
        let later = BudgetRecord(categoryId: dining, amountMinorUnits: 5_000, effectiveStartMonth: day(2028, 11, 1))
        let euro = BudgetRecord(categoryId: nil, amountMinorUnits: 100, currencyCode: "EUR", effectiveStartMonth: day(2028, 1, 1))
        let off = BudgetRecord(categoryId: nil, amountMinorUnits: 1, effectiveStartMonth: day(2028, 1, 1), isActive: false)
        let all = [groceries, later, euro, off, overall]

        let current = home().budgetProgress(budgets: all, records: cashPlan, calculator: budgets, period: .year, now: now)
        XCTAssertEqual(current.map(\.id), [overall.id, euro.id, groceries.id], "Overall first; one that starts in November isn't due yet.")
        XCTAssertEqual(current[0].budget.amountMinorUnits, 180_000, "January to September")
        XCTAssertEqual(current[0].spentMinorUnits, 72_900, "A loan payment leaves the plan in full; December's entry waits for December.")
        XCTAssertEqual(current[1].budget.amountMinorUnits, 900)
        XCTAssertEqual(current[1].spentMinorUnits, 0)
        XCTAssertEqual(current[2].budget.amountMinorUnits, 20_000, "June to September")
        XCTAssertEqual(current[2].spentMinorUnits, 5_000, "A refund subtracts; January and February came before it.")

        let nextYear = day(2029, 2, 1)
        let past = home().budgetProgress(budgets: all, records: cashPlan, calculator: budgets, period: .year, now: nextYear)
        XCTAssertEqual(past.first { $0.id == overall.id }?.budget.amountMinorUnits, 240_000)
        XCTAssertEqual(past.first { $0.id == overall.id }?.spentMinorUnits, 73_600)
        XCTAssertEqual(past.first { $0.id == groceries.id }?.budget.amountMinorUnits, 35_000)
        XCTAssertEqual(past.first { $0.id == later.id }?.budget.amountMinorUnits, 10_000)

        let model = home()
        model.move(.year, by: 1)
        XCTAssertTrue(model.budgetProgress(budgets: all, records: cashPlan, calculator: budgets, period: .year, now: now).isEmpty, "A year to come has no progress.")
        XCTAssertEqual(home().budgetProgress(budgets: all, records: cashPlan, calculator: budgets, period: .month, now: now),
                       budgets.progress(budgets: all, records: cashPlan, month: now), "A month is as it was.")
    }

    func testTheLargestAmountsNeverOverflow() {
        let huge = (1...12).map { tx(day(2028, $0, 2), .expense, Int64.max, food) }
        let range = home().range(.year)
        XCTAssertEqual(finance.summary(of: huge, in: range, currencyCode: "USD").expenseMinorUnits, Int64.max)
        let limit = BudgetRecord(categoryId: food, amountMinorUnits: Int64.max, effectiveStartMonth: day(2028, 1, 1))
        let p = budgets.progress(budgets: [limit], records: huge, year: range, now: day(2029, 1, 1))
        XCTAssertEqual(p.first?.budget.amountMinorUnits, Int64.max)
        XCTAssertEqual(p.first?.spentMinorUnits, Int64.max)
    }

    // MARK: Going from one to another

    func testMovingAndComingBack() {
        let model = home()
        XCTAssertEqual(model.title(.month), "September 2028")
        XCTAssertEqual(model.title(.year), "2028")
        XCTAssertTrue(model.isCurrent(.month, now: now) && model.isCurrent(.year, now: now))

        model.move(.month, by: -2)
        XCTAssertEqual(model.title(.month), "July 2028")
        XCTAssertFalse(model.isCurrent(.month, now: now))
        XCTAssertTrue(model.isCurrent(.year, now: now), "July is in the current year: no way back is needed there.")

        model.move(.year, by: -1)
        XCTAssertEqual(model.title(.year), "2027")
        XCTAssertEqual(model.title(.month), "July 2027", "Month shows the same month of the chosen year.")
        model.move(.year, by: 2)
        XCTAssertEqual(model.title(.year), "2029")
        XCTAssertFalse(model.isCurrent(.year, now: now))

        model.showCurrentPeriod(now: now)
        XCTAssertEqual(model.title(.month), "September 2028")
        XCTAssertTrue(model.isCurrent(.month, now: now) && model.isCurrent(.year, now: now))

        model.move(.month, by: 4)
        XCTAssertEqual(model.title(.year), "2029", "January of the next year is in the next year.")
    }

    func testNewYear() {
        // Left on the current year, whichever of its months was chosen before.
        for back in [0, -3] {
            let model = home(day(2028, 12, 31, 23, 59))
            model.move(.month, by: back)
            model.followToday(.year, now: day(2029, 1, 1, 0))
            XCTAssertEqual(model.title(.year), "2029")
            XCTAssertEqual(model.title(.month), "January 2029")
        }
        // Another year, chosen on purpose, stays.
        let chosen = home(day(2028, 12, 31))
        chosen.move(.year, by: -1)
        chosen.followToday(.year, now: day(2029, 1, 1))
        XCTAssertEqual(chosen.title(.year), "2027")
        // Within the year only a month that was the current one moves on.
        let within = home(day(2028, 10, 31))
        within.followToday(.year, now: day(2028, 11, 1))
        XCTAssertEqual(within.title(.month), "November 2028")
        within.move(.month, by: -2)
        within.followToday(.year, now: day(2028, 12, 1))
        XCTAssertEqual(within.title(.month), "September 2028")
        // By month, as before.
        let month = home(day(2028, 12, 31))
        month.followToday(.month, now: day(2029, 1, 1))
        XCTAssertEqual(month.title(.month), "January 2029")
    }

    /// The day the year begins is the calendar's, wherever the iPhone is, and no instant is counted twice or left out.
    func testYearsInOtherPlacesAndCalendars() {
        for zone in ["UTC", "Pacific/Kiritimati", "Pacific/Pago_Pago", "Asia/Kolkata", "America/Havana", "Asia/Beirut", "Australia/Lord_Howe"] {
            for identifier in [Calendar.Identifier.gregorian, .buddhist, .japanese] {
                let c = Self.calendar(zone, identifier)
                let plain = Self.calendar(zone)
                for y in [2019, 2027, 2028] {
                    let start = plain.date(from: DateComponents(year: y, month: 1, day: 1))!, end = plain.date(from: DateComponents(year: y + 1, month: 1, day: 1))!
                    for moment in [start, plain.date(from: DateComponents(year: y, month: 5, day: 20))!, end.addingTimeInterval(-1)] {
                        XCTAssertEqual(c.yearRange(containing: moment), DateRange(start: start, end: end), "\(zone), \(identifier), \(y)")
                    }
                    let months = c.months(in: DateRange(start: start, end: end))
                    XCTAssertEqual(months.count, 12, "\(zone), \(identifier), \(y)")
                    XCTAssertEqual(months.first?.start, start)
                    XCTAssertEqual(months.last?.end, end)
                    for (a, b) in zip(months, months.dropFirst()) { XCTAssertEqual(a.end, b.start) }
                }
            }
        }
        XCTAssertEqual(calendar.dateComponents([.day], from: home().range(.year).start, to: home().range(.year).end).day, 366)
        // The same moment is New Year's Day in one place and New Year's Eve in another.
        let moment = Self.calendar("UTC").date(from: DateComponents(year: 2029, month: 1, day: 1, hour: 2))!
        XCTAssertEqual(DashboardViewModel(now: moment, calendar: Self.calendar("Asia/Kolkata")).title(.year), "2029")
        XCTAssertEqual(DashboardViewModel(now: moment, calendar: calendar).title(.year), "2028")
    }

    func testRecentTransactionsOfTheYear() {
        let newestFirst = raw.sorted { $0.transactionDate > $1.transactionDate }
        let year = home().recent(newestFirst, records: newestFirst, period: .year)
        XCTAssertEqual(year.count, 5)
        XCTAssertEqual(year.first?.amountMinorUnits, 700, "Not next January's pay, which counts in 2029.")
        XCTAssertEqual(home().recent(newestFirst, records: newestFirst, period: .year, limit: 100).count, 19)
        XCTAssertEqual(home().recent(newestFirst, records: newestFirst, period: .month).map(\.transactionDate), [day(2028, 9, 1)])
        let january = home(day(2028, 1, 5)).recent(newestFirst, records: newestFirst, period: .month)
        XCTAssertEqual(january.map(\.amountMinorUnits), [1_000, 500_000], "Pay counted in January is January's, though it came in December.")
    }

    // MARK: The choice is kept

    func testTheChoiceIsRemembered() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "DashboardPeriod-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "synthetic.store")
        do {
            let store = try PersistenceService(storeURL: url)
            let settings = try store.settings()
            XCTAssertEqual(settings.selectedDashboardPeriod, .month, "A month, until someone chooses.")
            settings.selectedDashboardPeriod = .year
            try store.context.save()
        }
        // The settings can be read only while their store is open.
        let reopened = try PersistenceService(storeURL: url)
        try withExtendedLifetime(reopened) {
            let settings = try reopened.settings()
            XCTAssertEqual(settings.selectedDashboardPeriod, .year)
            XCTAssertEqual(settings.selectedDashboardPeriodRaw, "year")
        }
    }

    func testAnUnknownChoiceShowsTheMonth() {
        let settings = AppSettings()
        settings.selectedDashboardPeriodRaw = "decade"
        XCTAssertEqual(settings.selectedDashboardPeriod, .month)
        XCTAssertEqual(settings.selectedDashboardPeriodRaw, "decade", "Reading changes nothing.")
    }

    // MARK: Words

    private func text(_ model: DashboardViewModel, _ period: DashboardPeriod, hidden: Bool = false, now: Date? = nil) -> DashboardPeriodText {
        DashboardPeriodText(period: period, title: model.title(period), isCurrent: model.isCurrent(period, now: now ?? self.now), hidesIncome: hidden, calendar: calendar)
    }

    func testMonthsToComeAreNotZero() {
        let flows = home().cashFlow(records: spending, currencyCode: "USD", finance: finance, period: .year)
        let notYet = DashboardPeriodText.notYet(flows, now: now, hidesIncome: false)
        XCTAssertEqual(Set(notYet.map { calendar.component(.month, from: $0) }), [10, 11], "December already has something in it.")
        XCTAssertEqual(text(home(), .year).cashFlowCaption(flows, notYet: notYet),
                       "Income and expenses, January to December 2028. Months still to come stay empty until something is recorded in them.")
        let rows = MonthlyCashFlowChart.tableRows(flows, currencyCode: "USD", hidesIncome: false, notYet: notYet)
        XCTAssertEqual(rows.count, 12)
        XCTAssertEqual(rows[9].value, "Nothing yet")
        XCTAssertTrue(rows[3].value.contains(CurrencyMath.format(500_000, currencyCode: "USD")))
        XCTAssertTrue(rows[11].value.contains(CurrencyMath.format(700, currencyCode: "USD")))
        XCTAssertTrue(DashboardPeriodText.notYet(flows, now: day(2029, 1, 1), hidesIncome: false).isEmpty, "A finished year has only finished months.")
    }

    /// With income hidden, neither view tells an income, in words, in the table or by which months stay empty.
    func testHiddenIncomeStaysHiddenInBothViews() {
        let planned = spending + [tx(day(2028, 10, 1), .income, 500_000, salary)]
        for period in DashboardPeriod.allCases {
            let model = home()
            if period == .month { model.move(.month, by: 3) }
            let flows = model.cashFlow(records: planned, currencyCode: "USD", finance: finance, period: period)
            let notYet = DashboardPeriodText.notYet(flows, now: now, hidesIncome: true)
            XCTAssertEqual(Set(notYet.map { calendar.component(.month, from: $0) }), [10, 11], "October's planned income doesn't show.")
            let words = text(model, period, hidden: true)
            let caption = words.cashFlowCaption(flows, notYet: notYet)
            XCTAssertTrue(caption.hasPrefix("Expenses, "), caption)
            XCTAssertTrue(caption.contains("Income is hidden."), caption)
            let rows = MonthlyCashFlowChart.tableRows(flows, currencyCode: "USD", hidesIncome: true, notYet: notYet)
            for row in rows {
                XCTAssertFalse(row.value.contains(CurrencyMath.format(500_000, currencyCode: "USD")), row.value)
                XCTAssertFalse(row.value.contains("+"), row.value)
            }
            // Months with nothing but income say only that there are no expenses.
            let onlyIncome = flows.map { MonthlyFlow(monthStart: $0.monthStart, incomeMinorUnits: 500_000, expenseMinorUnits: 0) }
            XCTAssertFalse(words.showsCashFlow(onlyIncome))
            XCTAssertTrue(words.noCashFlow(onlyIncome).hasPrefix("No expenses "), words.noCashFlow(onlyIncome))
            XCTAssertTrue(text(model, period).showsCashFlow(onlyIncome))
        }
    }

    func testTheWordsOfEachView() {
        let model = home()
        let six = model.cashFlow(records: spending, currencyCode: "USD", finance: finance, period: .month)
        XCTAssertEqual(text(model, .month).cashFlowCaption(six, notYet: []), "Income and expenses, last 6 months")
        XCTAssertEqual(text(model, .month, hidden: true).cashFlowCaption(six, notYet: []), "Expenses, last 6 months. Income is hidden.")
        XCTAssertEqual(text(model, .month).noCashFlow(six), "No income or expenses in the last 6 months.")
        XCTAssertNil(text(model, .month).budgetNote(now: now))
        XCTAssertEqual(text(model, .year).budgetNote(now: now), "Monthly limits added up through September, from the month each budget began.")
        XCTAssertEqual(text(model, .month).previous, "Previous month")
        XCTAssertEqual(text(model, .year).next, "Next year")
        XCTAssertEqual(text(model, .year).back, "This Year")

        model.move(.month, by: -6)
        XCTAssertEqual(text(model, .month).cashFlowCaption(six, notYet: []), "Income and expenses, 6 months to March 2028", "Not the last six months.")
        model.move(.year, by: -1)
        XCTAssertEqual(text(model, .year).budgetNote(now: now), "Monthly limits added up, from the month each budget began.")
        XCTAssertEqual(DashboardPeriodText.otherCurrencies(1), "1 transaction in another currency is not included.")
        XCTAssertEqual(DashboardPeriodText.otherCurrencies(3), "3 transactions in other currencies are not included.")
    }

    // MARK: Tally Confidence

    /// A year and its January begin on the same day, and still have a report of their own.
    func testConfidenceFollowsThePeriod() {
        let january = home(day(2028, 1, 20))
        let model = TallyConfidenceModel()
        func show(_ period: DashboardPeriod) -> Int? {
            let range = january.range(period)
            let key = TallyConfidenceModel.Key(generation: 0, period: range, currencyCode: "USD", day: calendar.startOfDay(for: now), transactionCount: raw.count, lineCount: 0)
            model.refresh(key: key) {
                TallyConfidenceInput(period: range, today: now, calendar: calendar, currencyCode: "USD", transactions: raw, statementLines: [], statements: [],
                                     accounts: [], hasPaymentMethods: false, pendingReceiptCount: 0, latestCheckIn: nil)
            }
            return model.report?.records.totalRecords
        }
        XCTAssertEqual(show(.month), 2)
        XCTAssertEqual(show(.year), 19)
        XCTAssertEqual(show(.month), 2)
    }

    #if DEBUG
    // MARK: The demo year

    /// The pictures by year have something in every month that has begun, and the usual demo keeps its figures.
    func testTheDemoYearFillsTheMonthsBefore() throws {
        for today in [day(2028, 9, 20, 12), day(2029, 1, 3, 12)] {
            let app = try ScreenshotDemo.makeContainer(now: today, engagement: nil)
            let c = app.finance.calendar
            let demo = ScreenshotDemoYear(app: app, calendar: c, now: today)
            let usual = try app.transactions.allRecords()
            let usualStart = try XCTUnwrap(demo.months.last?.end)
            XCTAssertTrue(usual.allSatisfy { $0.transactionDate >= usualStart })
            try demo.insert()
            let all = try app.transactions.allRecords()
            let years = DateRange(start: c.yearRange(containing: c.addingMonths(-12, to: today)).start, end: c.monthRange(containing: today).end)
            for flow in FinanceCalculationService(calendar: c).monthlyFlows(all, in: years, currencyCode: "USD") {
                XCTAssertGreaterThan(flow.incomeMinorUnits, 0, "\(flow.monthStart)")
                XCTAssertGreaterThan(flow.expenseMinorUnits, 0, "\(flow.monthStart)")
            }
            XCTAssertEqual(all.filter { $0.transactionDate >= usualStart }.count, usual.count)
            XCTAssertTrue(all.allSatisfy { years.contains($0.transactionDate) })
        }
    }
    #endif

    // MARK: Many records

    /// Fifty thousand records over five years: the whole year in one pass per figure.
    func testAYearIsQuickAtScale() {
        let records = manyRecords(50_000, seed: 3)
        let model = home()
        let limits = (0..<20).map { BudgetRecord(categoryId: $0 == 0 ? nil : UUID(), amountMinorUnits: 10_000, effectiveStartMonth: day(2028, 1, 1)) }
        let start = ContinuousClock.now
        let s = model.summary(records: records, currencyCode: "USD", finance: finance, period: .year)
        let flows = model.cashFlow(records: records, currencyCode: "USD", finance: finance, period: .year)
        let progress = model.budgetProgress(budgets: limits, records: records, calculator: budgets, period: .year, now: now)
        let taken = ContinuousClock.now - start
        XCTAssertEqual(flows.map(\.expenseMinorUnits).reduce(0, +), s.expenseMinorUnits)
        XCTAssertEqual(progress.count, 20)
        XCTAssertLessThan(taken, .seconds(3), "\(taken)")
    }

    /// Two currencies, every kind, refunds and pay counted in another month, 2026 to 2030. The same every time.
    private func manyRecords(_ count: Int, seed: UInt64) -> [TransactionRecord] {
        var state = seed
        func next(_ n: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(n))
        }
        let start = day(2026, 1, 1, 0)
        let kinds: [TransactionType] = [.expense, .expense, .expense, .income, .transfer, .adjustment]
        return (0..<count).map { _ in
            let date = start.addingTimeInterval(Double(next(5 * 365 * 24 * 60)) * 60)
            let kind = kinds[next(kinds.count)]
            let moved = next(12) == 0 ? CountedMonth.key(offset: next(2) == 0 ? -1 : 1, from: date, calendar: calendar) : nil
            return tx(date, kind, Int64(next(20_000)), [food, dining, nil][next(3)], next(5) == 0 ? "JPY" : "USD", refund: next(9) == 0, countedMonth: moved)
        }
    }
}
