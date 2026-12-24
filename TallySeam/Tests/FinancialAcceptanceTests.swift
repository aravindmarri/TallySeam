import SwiftData
import XCTest
@testable import TallySeam

/// The money rules a person relies on, followed through the real store and read back from every place that shows a total.
/// Each expected figure is worked out by hand in the comment beside it (docs/release/FINANCIAL_RECONCILIATION.md).
/// March 2027 (31 days), New York. Synthetic data only.
@MainActor
final class FinancialAcceptanceTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private var folders: [URL] = []
    private var suites: [String] = []

    override func tearDown() {
        for url in folders { try? FileManager.default.removeItem(at: url) }
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        folders = []
        suites = []
        super.tearDown()
    }

    private func at(_ day: Int, _ hour: Int = 12, month: Int = 3) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))!
    }

    private func defaults() throws -> UserDefaults {
        let name = "financial-acceptance-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private func makeApp(budget: Int64? = 250_000) throws -> AppContainer {
        let persistence = try PersistenceService(inMemory: true)
        try persistence.seedDefaultsIfNeeded()
        try persistence.settings().preferredCurrencyCode = "USD"
        if let budget {
            persistence.context.insert(Budget(categoryId: nil, amountMinorUnits: budget, currencyCode: "USD", effectiveStartMonth: at(1, 0)))
        }
        try persistence.context.save()
        let folder = FileManager.default.temporaryDirectory.appending(path: "FinancialAcceptance-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        return AppContainer(persistence: persistence, receiptStorage: ReceiptStorageService(rootURL: folder),
                            finance: FinanceCalculationService(calendar: calendar), authenticator: AcceptanceAuthenticator(),
                            onboardingStore: OnboardingStore(defaults: try defaults()), notificationScheduler: AcceptanceScheduler(),
                            inboxDismissals: FinancialInboxDismissals(defaults: try defaults()),
                            catchUpPreferences: CatchUpPreferences(defaults: try defaults()),
                            achievementPreferences: TallyAchievementPreferences(defaults: try defaults()),
                            paymentCaptures: PaymentCaptureCenter())
    }

    @discardableResult
    private func add(_ amount: Int64, day: Int, _ type: TransactionType = .expense, _ code: String = "USD", title: String = "Synthetic",
                     from: UUID? = nil, to: UUID? = nil, in app: AppContainer) throws -> TransactionRecord {
        let r = TransactionRecord(transactionDate: at(day), createdAt: at(day), updatedAt: at(day), amountMinorUnits: amount, currencyCode: code,
                                  merchant: type == .transfer ? nil : title, title: title, transactionType: type, paymentMethodId: from,
                                  transferDestinationPaymentMethodId: to)
        try app.transactions.insertImported([r])
        return r
    }

    // MARK: Every place that shows the month

    /// What each surface says was spent and received in March. All of them have to agree.
    private struct Surfaces: Equatable {
        var home: [Int64], byCategory: Int64, daily: Int64, trend: [Int64], global: [Int64], family: [Int64], cashFlow: [Int64], wrapped: [Int64]
        static func all(_ spent: Int64, _ income: Int64) -> Surfaces {
            Surfaces(home: [spent, income], byCategory: spent, daily: spent, trend: [spent, income], global: [spent, income], family: [spent, income],
                     cashFlow: [spent, income], wrapped: [spent, income])
        }
    }

    private func surfaces(_ app: AppContainer, now: Date, code: String = "USD") throws -> Surfaces {
        let context = app.persistence.context
        let rows = try context.fetch(FetchDescriptor<MoneyTransaction>())
        let records = try WrappedLoader.reportingRecords(rows, context: context)
        let month = calendar.monthRange(containing: at(15)), finance = app.finance
        let home = finance.summary(of: records, in: month, currencyCode: code)
        let flow = try XCTUnwrap(finance.monthlyFlows(records, endingWith: at(15), count: 1, currencyCode: code).first)
        let global = TallyGlobalService.currencyTotals(records: records, in: month, calendar: calendar).first { $0.currencyCode == code }
        let family = try FamilySharingService.make(FamilyShareOptions(includeTotals: true, includeCategories: false), input: FamilyShareInput(
            records: records, categoryNames: [:], budgets: [], bills: [], goals: [], currencyCode: code, month: at(15), now: now, calendar: calendar))
        let personal = SplitMath.personalRecords(rows.map(\.record), splits: try context.fetch(FetchDescriptor<TransactionSplit>()).map(\.value),
                                                 ledger: try context.fetch(FetchDescriptor<SplitLedgerEntry>()).map(\.value))
        let cash = LedgerReporting.cashFlow(personal, ledger: try app.liabilities.ledger(), in: month, currencyCode: code, calendar: calendar)
        let review = MoneyWrappedService.story(.month, input: try WrappedLoader.input(context: context, now: at(3, month: 4), calendar: calendar))
        return Surfaces(home: [home.expenseMinorUnits, home.incomeMinorUnits],
                        byCategory: finance.expensesByCategoryIncludingNegative(records, in: month, currencyCode: code).map(\.1).clampedSum(),
                        daily: finance.dailyExpenses(records, in: month, currencyCode: code).map(\.minorUnits).clampedSum(),
                        trend: [flow.expenseMinorUnits, flow.incomeMinorUnits],
                        global: [global?.expenseMinorUnits ?? 0, global?.incomeMinorUnits ?? 0],
                        family: [family.totals?.spendingMinorUnits ?? 0, family.totals?.incomeMinorUnits ?? 0],
                        cashFlow: [cash.spendingMinorUnits, cash.incomeMinorUnits],
                        wrapped: code == "USD" ? [review.spentMinorUnits, review.incomeMinorUnits] : [home.expenseMinorUnits, home.incomeMinorUnits])
    }

    private func allowance(_ app: AppContainer, now: Date) throws -> DailyAllowanceReport {
        let context = app.persistence.context
        let reports = try DailyAllowanceLoader.reports(context: context, records: try DailyAllowanceLoader.personalRecords(context: context),
                                                       preferredCurrency: "USD", now: now, calendar: calendar,
                                                       preferences: AllowancePreferences(defaults: try defaults()))
        return try XCTUnwrap(reports.first { $0.currencyCode == "USD" })
    }

    private func overallBudget(_ app: AppContainer) throws -> Int64? {
        let context = app.persistence.context
        let budgets = try context.fetch(FetchDescriptor<Budget>()).map(\.record)
        let progress = BudgetCalculationService(finance: app.finance)
            .progress(budgets: budgets, records: try DailyAllowanceLoader.personalRecords(context: context), month: at(15))
        return progress.first { $0.budget.categoryId == nil }?.spentMinorUnits
    }

    // MARK: The example everyone can check

    /// $2,500.00 over the 31 days of March: 250,000 / 31 = 8,064.5, so $80.64 a day, never rounded up.
    func testTwentyFiveHundredOverThirtyOneDaysIsEightyDollarsSixtyFour() throws {
        let app = try makeApp()
        let report = try allowance(app, now: at(1, 9))
        XCTAssertEqual(report.daysLeft, 31)
        XCTAssertEqual(report.dailyAllowanceMinorUnits, 8_064)
        XCTAssertEqual(report.leftTodayMinorUnits, 8_064)
        let glance = TallyGlanceWriter.current(app: app, amountsShown: true, now: at(1, 9), timeZone: calendar.timeZone)
        XCTAssertEqual(glance.allowance?.dailyAllowanceMinorUnits, 8_064, "the widgets and the watch say the same")
        XCTAssertEqual(glance.allowance?.leftTodayMinorUnits, 8_064)
    }

    // MARK: The whole month

    private struct Month {
        let app: AppContainer
        var purchase: UUID, repayment: UUID, dinner: UUID, reimbursement: UUID, shared: UUID, loan: LoanRecord
    }

    /// Salary 4,000.00. Then, in March:
    /// a card purchase of 100.00 and the card paid off with 100.00; 500.00 moved to savings; a dinner of 60.00 with 40.00 paid
    /// back; 90.00 split between three, with 30.00 paid back by one; 300.00 put into investments; a loan payment of 662.77, of
    /// which 562.77 is principal; a bill of 120.00 due on the 20th, not paid; and purchases of €50.00, ¥1,234 and KWD 1.255.
    private func makeMonth() throws -> Month {
        let app = try makeApp(), context = app.persistence.context
        let checking = PaymentMethod(name: "Synthetic Checking", type: .debitCard), savings = PaymentMethod(name: "Synthetic Savings", type: .bankTransfer),
            card = PaymentMethod(name: "Synthetic Card", type: .creditCard)
        [checking, savings, card].forEach { context.insert($0) }
        try context.save()
        func classify(_ id: UUID, _ purpose: TransactionPurpose, expense: UUID? = nil) throws {
            _ = try app.liabilities.classify(TransactionClassificationRecord(transactionId: id, purpose: purpose, linkedTransactionId: expense, confirmedAt: at(14)), now: at(14))
        }

        try add(400_000, day: 1, .income, title: "Synthetic Salary", in: app)
        let purchase = try add(10_000, day: 2, title: "Synthetic Shop", from: card.id, in: app)
        let repayment = try add(10_000, day: 3, .transfer, title: "Card payment", from: checking.id, to: card.id, in: app)
        try classify(repayment.id, .creditCardRepayment)
        try add(50_000, day: 4, .transfer, title: "To savings", from: checking.id, to: savings.id, in: app)
        let dinner = try add(6_000, day: 5, title: "Synthetic Dinner", in: app)
        let back = try add(4_000, day: 6, .income, title: "Paid back", in: app)
        try classify(back.id, .reimbursement, expense: dinner.id)
        let shared = try add(9_000, day: 7, title: "Synthetic Trip", in: app)
        let splits = SplitRepository(context: context)
        let alex = try splits.addPerson(name: "Synthetic Alex"), sam = try splits.addPerson(name: "Synthetic Sam")
        try splits.setSplit(transaction: shared, shares: [alex.id: 3_000, sam.id: 3_000])
        let settled = try add(3_000, day: 8, .income, title: "From Alex", in: app)
        try splits.record(kind: .theyPaidMe, personId: alex.id, amountMinorUnits: 3_000, currencyCode: "USD", date: at(8), note: nil, linkedTransactionId: settled.id)
        let invested = try add(30_000, day: 9, .transfer, title: "To investments", from: checking.id, in: app)
        try classify(invested.id, .investmentContribution)
        let loan = try app.liabilities.createLoan(LoanRecord(name: "Synthetic Loan", kind: .auto, currencyCode: "USD", interestType: .fixed, rateMilliPercent: 6_000,
                                                             paymentMinorUnits: 66_277, createdAt: at(1)), balanceMinorUnits: 2_000_000, asOf: at(1), now: at(1))
        _ = try app.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 66_277, date: at(10), paymentMethodId: checking.id,
                                                               allocation: LoanAllocation(principalMinorUnits: 56_277, interestMinorUnits: 10_000)), now: at(10))
        var bill = BillDraft(currencyCode: "USD", nextDueDate: at(20))
        bill.title = "Synthetic Power"
        bill.amountText = "120.00"
        bill.rule = .monthly
        _ = try app.bills.save(bill, now: at(10))
        try add(5_000, day: 11, .expense, "EUR", in: app)
        try add(1_234, day: 11, .expense, "JPY", in: app)
        try add(1_255, day: 11, .expense, "KWD", in: app)
        return Month(app: app, purchase: purchase.id, repayment: repayment.id, dinner: dinner.id, reimbursement: back.id, shared: shared.id, loan: loan)
    }

    /// Spent: 100.00 on the card + 20.00 of the dinner + 30.00 of the trip + 100.00 loan interest = 250.00. Income: the salary, 4,000.00.
    private let spent: Int64 = 25_000, income: Int64 = 400_000

    func testEveryPlaceSaysTheSameMonth() throws {
        let m = try makeMonth()
        XCTAssertEqual(try surfaces(m.app, now: at(15)), .all(spent, income))
        XCTAssertEqual(try surfaces(m.app, now: at(15), code: "EUR"), .all(5_000, 0))
        XCTAssertEqual(try surfaces(m.app, now: at(15), code: "JPY"), .all(1_234, 0), "yen have no minor unit")
        XCTAssertEqual(try surfaces(m.app, now: at(15), code: "KWD"), .all(1_255, 0), "dinars have three")
        XCTAssertEqual(CurrencyMath.format(1_234, currencyCode: "JPY").filter(\.isNumber), "1234")
        XCTAssertEqual(CurrencyMath.format(1_255, currencyCode: "KWD").filter(\.isNumber), "1255")
        XCTAssertEqual(try surfaces(m.app, now: at(15), code: "GBP"), .all(0, 0))
    }

    /// A budget counts the whole loan payment: 100.00 + 20.00 + 30.00 + 662.77 = 812.77. The bill still due takes 120.00 more:
    /// 2,500.00 − 812.77 − 120.00 = 1,567.23 over the 17 days from the 15th = 92.19.
    func testBudgetAndAllowanceTakeOffTheLoanPaymentAndTheBillStillDue() throws {
        let m = try makeMonth()
        XCTAssertEqual(try overallBudget(m.app), 81_277)
        let report = try allowance(m.app, now: at(15, 9))
        XCTAssertEqual(report.spentBeforeTodayMinorUnits, 81_277)
        XCTAssertEqual(report.billsMinorUnits, 12_000)
        XCTAssertEqual(report.daysLeft, 17)
        XCTAssertEqual(report.dailyAllowanceMinorUnits, 9_219)
        let glance = TallyGlanceWriter.current(app: m.app, amountsShown: true, now: at(15, 9), timeZone: calendar.timeZone)
        XCTAssertEqual(glance.allowance?.dailyAllowanceMinorUnits, 9_219)
    }

    /// 20,000.00 less the principal of 562.77 = 19,437.23, and nothing recorded as spending changes it.
    func testOnlyPrincipalLowersWhatIsOwed() throws {
        let m = try makeMonth()
        let balance = try m.app.liabilities.ledger().balance(of: m.loan, asOf: at(15), calendar: calendar)
        XCTAssertEqual(balance?.principalMinorUnits, 1_943_723)
    }

    /// Nothing known is not zero: without a snapshot the overview has no cash, bank or card figure to show.
    func testNetWorthDoesNotTurnMissingRecordsIntoZero() throws {
        let m = try makeMonth()
        let overview = NetWorthOverview.make(snapshots: [], holdings: [], ledger: try m.app.liabilities.ledger(), currencyCode: "USD", now: at(15), calendar: calendar)
        XCTAssertNil(overview.lastCheckIn)
        XCTAssertEqual(overview.assets.map(\.minorUnits), [nil, nil, nil, nil], "not added is never shown as zero")
        XCTAssertFalse(overview.gaps.isEmpty, "and the total says what it is missing")
    }

    func testEditingAndDeletingMoveEveryTotalOnce() throws {
        let m = try makeMonth(), kinds = try ReferenceDataRepository(context: m.app.persistence.context).categoryKinds()
        // 100.00 becomes 130.00.
        var edit = TransactionDraft(editing: try XCTUnwrap(try m.app.transactions.fetch(id: m.purchase)?.record))
        edit.amountText = "130.00"
        try m.app.transactions.save(edit, categoryKinds: kinds, now: at(14))
        XCTAssertEqual(try surfaces(m.app, now: at(15)), .all(spent + 3_000, income))
        // The card repayment isn't spending, so deleting it changes nothing.
        try m.app.transactions.delete(id: m.repayment)
        XCTAssertEqual(try surfaces(m.app, now: at(15)), .all(spent + 3_000, income))
        // Without the reimbursement the whole dinner counts again: 20.00 becomes 60.00.
        try m.app.transactions.delete(id: m.reimbursement)
        XCTAssertEqual(try surfaces(m.app, now: at(15)), .all(spent + 3_000 + 4_000, income))
        // The purchase goes.
        try m.app.transactions.delete(id: m.purchase)
        XCTAssertEqual(try surfaces(m.app, now: at(15)), .all(spent - 10_000 + 4_000, income))
        // The trip goes with its split. What Alex paid is then money received.
        try m.app.transactions.delete(id: m.shared)
        XCTAssertEqual(try surfaces(m.app, now: at(15)).home[0], spent - 10_000 + 4_000 - 3_000)
        XCTAssertEqual(try m.app.liabilities.integrityIssues(), [])
    }

    func testARestoredBackupGivesTheSameMonthAndRestoringTwiceAddsNothing() throws {
        let m = try makeMonth(), password = "SYNTHETIC-PASS-1"
        let file = try BackupCrypto.encrypt(try BackupService.encode(try m.app.backup.makePayload(now: at(15))), password: password,
                                            iterations: BackupCrypto.allowedIterations.lowerBound)
        let other = try makeApp(budget: nil)
        let payload = try BackupService.decode(try BackupCrypto.decrypt(file, password: password))
        _ = try other.backup.restore(payload)
        XCTAssertEqual(try surfaces(other, now: at(15)), .all(spent, income))
        XCTAssertEqual(try overallBudget(other), 81_277)
        XCTAssertEqual(try allowance(other, now: at(15, 9)).dailyAllowanceMinorUnits, 9_219)
        let count = try other.transactions.allRecords().count
        let again = try other.backup.restore(payload)
        XCTAssertEqual(again.transactionsAdded, 0)
        XCTAssertEqual(try other.transactions.allRecords().count, count)
        XCTAssertEqual(try surfaces(other, now: at(15)), .all(spent, income))
        XCTAssertEqual(try allowance(other, now: at(15, 9)).dailyAllowanceMinorUnits, 9_219)
        // Restored over the records it came from, it adds nothing either.
        _ = try m.app.backup.restore(payload)
        XCTAssertEqual(try surfaces(m.app, now: at(15)), .all(spent, income))
        XCTAssertEqual(try allowance(m.app, now: at(15, 9)).dailyAllowanceMinorUnits, 9_219)
    }

    // MARK: The corrections of 2.4.1 together

    /// Budget 3,000.00. A purchase typed as ٢٤٫٥٠ from a file that writes its day as 20270305, and a card statement with a purchase of
    /// 60.00 and a return of 20.00: 24.50 + 60.00 - 20.00 = 64.50 spent. Set aside: rent of 1,000.00 due on the 20th. A bill
    /// of 90.00, overdue since February 25, is listed but not taken off until it is paid. On the 15th, 17 days are left:
    /// (3,000.00 - 64.50 - 1,000.00) / 17 = 1,935.50 / 17 = 113.85.
    func testBillsStatementsAndForeignDigitsInOneMonth() throws {
        let app = try makeApp(budget: 300_000), context = app.persistence.context, today = at(15, 9)
        let table = try CSVParser.parse("Date,Description,Amount\n20270305,Synthetic Bakery,\"-٢٤٫٥٠\"\n20270230,Not a day,\"-1.00\"\n")
        let source = CSVImportSource(table: table, hasHeaderRow: true)
        let plan = CSVTransactionImporter.plan(source: source, mapping: source.suggestedMapping(calendar: calendar, locale: Locale(identifier: "en_US")),
                                               options: CSVImportOptions(currencyCode: "USD"), categories: [], existing: [],
                                               suggester: HeuristicCategorySuggestionService(), calendar: calendar, now: today)
        let rows = plan.recordsToImport(includeDuplicates: false)
        XCTAssertEqual(rows.map(\.amountMinorUnits), [2_450], "February 30 is no day, so its row is refused")
        XCTAssertEqual(rows.first.map { calendar.dateComponents([.year, .month, .day], from: $0.transactionDate) }, DateComponents(year: 2027, month: 3, day: 5))
        try app.transactions.insertImported(rows)

        let card = PaymentMethod(name: "Synthetic Card", type: .creditCard, lastFourDigits: "1111")
        context.insert(card)
        context.insert(PaymentMethod(name: "Cash", type: .cash))
        try context.save()
        let lines = ["Chase", "Card ending in 1111", "Opening/Closing Date 03/01/2027 - 03/14/2027", "Previous Balance $0.00", "New Balance $40.00",
                     "Purchases", "03/08 SYNTHETIC SHOP 60.00", "Payments and Credits", "03/10 SYNTHETIC SHOP RETURN -20.00"]
        let preview = StatementImportService.preview(text: DocumentText(pages: [DocumentPage(index: 0, lines: lines, source: .plainText)]),
                                                     format: .text, defaultCurrency: "USD", calendar: calendar, now: today)
        let statements = StatementRepository(context: context)
        let statement = try statements.saveStatement(preview, filename: "synthetic.pdf", fingerprint: UUID().uuidString, paymentMethodId: card.id,
                                                     config: ReconciliationConfig(), calendar: calendar)
        for line in try statements.fetchLines(statementId: statement.id) {
            let decision = try statements.proposedNewTransaction(lineId: line.id, categories: [], paymentMethods: [card], suggester: HeuristicCategorySuggestionService())
            try statements.createTransaction(lineId: line.id, decision: decision, now: today)
        }
        XCTAssertEqual(try statements.fetchStatement(id: statement.id)?.reconciliationStatus, .reconciled)
        XCTAssertEqual(try surfaces(app, now: today), .all(6_450, 0), "a return is money back, never income")

        func bill(_ title: String, _ amount: String, due: Date) throws -> RecurringBill {
            var draft = BillDraft(currencyCode: "USD", nextDueDate: due)
            draft.title = title
            draft.amountText = amount
            draft.rule = .monthly
            return try app.bills.save(draft, now: at(1, month: 2))
        }
        let rent = try bill("Synthetic Rent", "1000.00", due: at(20)), power = try bill("Synthetic Power", "90.00", due: at(25, month: 2))
        let before = try allowance(app, now: today)
        XCTAssertEqual(before.billsMinorUnits, 100_000)
        XCTAssertEqual(before.staleOverdueBills.map(\.amountMinorUnits), [9_000])
        XCTAssertEqual(before.dailyAllowanceMinorUnits, 11_385)

        // The rent costs 34.00 more than was set aside: 1,901.50 / 17 = 111.85. Today is not overspent.
        try app.bills.markPaid(billId: rent.id, payment: .newTransaction(amountMinorUnits: 103_400, date: today, paymentMethodId: nil), now: today)
        let paid = try allowance(app, now: today)
        XCTAssertEqual(paid.leftTodayMinorUnits, 11_185)
        XCTAssertEqual(paid.billsMinorUnits, 0)
        XCTAssertEqual(try surfaces(app, now: today), .all(109_850, 0), "the month counts the whole payment once")
        // Paying February's bill takes 90.00 off, and March 25 is now set aside: (1,901.50 - 90.00 - 90.00) / 17 = 1,721.50 / 17 = 101.26.
        try app.bills.markPaid(billId: power.id, payment: .newTransaction(amountMinorUnits: 9_000, date: today, paymentMethodId: nil), now: today)
        let settled = try allowance(app, now: today)
        XCTAssertEqual(settled.leftTodayMinorUnits, 10_126)
        XCTAssertEqual(settled.billsMinorUnits, 9_000, "March 25 is still to come")
        XCTAssertEqual(settled.staleOverdueBills.count, 0)
        XCTAssertEqual(try surfaces(app, now: today), .all(118_850, 0))
        XCTAssertEqual(try overallBudget(app), 118_850)
        let glance = TallyGlanceWriter.current(app: app, amountsShown: true, now: today, timeZone: calendar.timeZone)
        XCTAssertEqual(glance.allowance?.leftTodayMinorUnits, 10_126, "widgets and Apple Watch")

        // Restored into a new installation that already has its own Cash.
        let other = try makeApp(budget: nil), payload = try app.backup.makePayload(now: today)
        other.persistence.context.insert(PaymentMethod(id: AutomaticCash.id, name: AutomaticCash.name, type: .cash))
        try other.persistence.context.save()
        for _ in 0..<2 {
            _ = try other.backup.restore(payload)
            XCTAssertEqual(try surfaces(other, now: today), .all(118_850, 0))
            XCTAssertEqual(try allowance(other, now: today).leftTodayMinorUnits, 10_126)
            XCTAssertEqual(try other.persistence.context.fetch(FetchDescriptor<PaymentMethod>()).filter { $0.type == .cash }.count, 1)
        }
    }

    /// The app's own CSV file, imported again, finds every row already there.
    func testTheAppsOwnCSVFileImportedAgainAddsNothing() throws {
        let m = try makeMonth()
        let records = try m.app.transactions.allRecords()
        let text = CSVTransactionExporter.csv(records: records, categoryNames: [:], paymentMethodNames: [:], calendar: calendar)
        let source = CSVImportSource(table: try CSVParser.parse(text), hasHeaderRow: true)
        let mapping = source.suggestedMapping(calendar: calendar, locale: Locale(identifier: "en_US"))
        let plan = CSVTransactionImporter.plan(source: source, mapping: mapping, options: CSVImportOptions(currencyCode: "USD"), categories: [],
                                               existing: records, suggester: HeuristicCategorySuggestionService(), calendar: calendar, now: at(15))
        XCTAssertEqual(plan.recordsToImport(includeDuplicates: false).count, 0)
    }
}

private struct AcceptanceAuthenticator: DeviceAuthenticating {
    func canAuthenticate() -> Bool { true }
    func authenticate(reason: String) async -> Bool { false }
    var biometryName: String { "Face ID" }
}

private actor AcceptanceScheduler: NotificationScheduling {
    func authorization() -> ReminderAuthorization { .notDetermined }
    func requestAuthorization() -> Bool { false }
    func pendingIdentifiers() -> [String] { [] }
    func removePending(_ identifiers: [String]) {}
    func deliveredIdentifiers() -> [String] { [] }
    func removeDelivered(_ identifiers: [String]) {}
    func add(_ reminder: PlannedReminder, calendar: Calendar) throws {}
}
