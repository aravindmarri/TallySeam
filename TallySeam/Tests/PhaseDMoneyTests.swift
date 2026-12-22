import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Money arithmetic with stored amounts near the Int64 limits. Before the clamped helpers, each
/// pathological case below trapped (crashing the test process); normal cases must give exactly
/// the same results as before. Saturating sums depend on order, so pathological cases only
/// assert bounds and no trap. Synthetic data only.
@MainActor
final class PhaseDMoneyTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private var march: Date { cal.date(from: DateComponents(year: 2024, month: 3, day: 15, hour: 12))! }
    private var cap: Int64 { CurrencyMath.maximumMinorUnits }

    private func tx(_ type: TransactionType, _ amount: Int64, refund: Bool = false, category: UUID? = nil,
                    merchant: String? = nil, id: UUID = UUID()) -> TransactionRecord {
        TransactionRecord(id: id, transactionDate: march, amountMinorUnits: amount, currencyCode: "USD", merchant: merchant,
                          title: "Synthetic", transactionType: type, categoryId: category, isRefund: refund)
    }

    private func assertNotMin(_ value: Int64, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNotEqual(value, Int64.min, "clamped results never reach Int64.min", file: file, line: line)
    }

    // MARK: - H04: Home and Reports totals

    func testSummaryWithExtremeAmountsDoesNotTrap() {
        let service = FinanceCalculationService(calendar: cal)
        let records = [tx(.expense, .max), tx(.expense, 1), tx(.income, .max), tx(.expense, .max, refund: true),
                       tx(.income, .max), tx(.expense, .min, refund: true), tx(.expense, .max)]
        let s = service.summary(of: records, in: cal.monthRange(containing: march), currencyCode: "USD")
        assertNotMin(s.incomeMinorUnits)
        assertNotMin(s.expenseMinorUnits)
        assertNotMin(s.netCashFlowMinorUnits)
        XCTAssertEqual(s.incomeMinorUnits, Int64.max)
        XCTAssertEqual(s.transactionCount, 7)
    }

    func testNetCashFlowAndMonthlyNetClamp() {
        XCTAssertEqual(PeriodSummary(currencyCode: "USD", incomeMinorUnits: .max, expenseMinorUnits: -1).netCashFlowMinorUnits, Int64.max)
        XCTAssertEqual(PeriodSummary(currencyCode: "USD", incomeMinorUnits: -Int64.max, expenseMinorUnits: .max).netCashFlowMinorUnits,
                       -Int64.max)
        XCTAssertEqual(MonthlyFlow(monthStart: march, incomeMinorUnits: .max, expenseMinorUnits: -5).netMinorUnits, Int64.max)
        XCTAssertEqual(MonthlyFlow(monthStart: march, incomeMinorUnits: 2_000, expenseMinorUnits: 500).netMinorUnits, 1_500)
    }

    func testPeriodComparisonWithExtremeExpensesDoesNotTrap() {
        let extreme = PeriodComparison(current: PeriodSummary(currencyCode: "USD", expenseMinorUnits: -Int64.max),
                                       previous: PeriodSummary(currencyCode: "USD", incomeMinorUnits: 2, expenseMinorUnits: 2))
        XCTAssertNotNil(extreme.expenseChange)
        XCTAssertNotNil(extreme.incomeChange)
        let normal = PeriodComparison(current: PeriodSummary(currencyCode: "USD", incomeMinorUnits: 9_000, expenseMinorUnits: 11_000),
                                      previous: PeriodSummary(currencyCode: "USD", incomeMinorUnits: 10_000, expenseMinorUnits: 10_000))
        XCTAssertEqual(normal.expenseChange, Decimal(string: "0.1"))
        XCTAssertEqual(normal.incomeChange, Decimal(string: "-0.1"))
    }

    func testNormalSummaryIsUnchanged() {
        let service = FinanceCalculationService(calendar: cal)
        let records = [tx(.income, 500_000), tx(.expense, 12_345), tx(.expense, 655), tx(.expense, 1_000, refund: true),
                       tx(.transfer, 99_999)]
        let s = service.summary(of: records, in: cal.monthRange(containing: march), currencyCode: "USD")
        XCTAssertEqual(s.incomeMinorUnits, 500_000)
        XCTAssertEqual(s.expenseMinorUnits, 12_000)
        XCTAssertEqual(s.netCashFlowMinorUnits, 488_000)
    }

    func testBreakdownsWithExtremeAmountsDoNotTrap() {
        let service = FinanceCalculationService(calendar: cal)
        let food = UUID(), fuel = UUID()
        let range = cal.monthRange(containing: march)
        // Food nets to zero (max, max saturates, then a max refund), so it is omitted; fuel saturates at Int64.max.
        let records = [tx(.expense, .max, category: food, merchant: "Shop"), tx(.expense, .max, category: food, merchant: "Shop"),
                       tx(.expense, .max, refund: true, category: food, merchant: "Shop"),
                       tx(.expense, .max, category: fuel, merchant: "Gas"), tx(.expense, .max, category: fuel, merchant: "Gas")]
        let byCategory = service.expensesByCategory(records, in: range, currencyCode: "USD")
        XCTAssertTrue(byCategory.allSatisfy { $0.minorUnits > 0 })
        XCTAssertEqual(byCategory.map(\.key), [fuel])
        XCTAssertEqual(byCategory.first?.minorUnits, Int64.max)
        let merchants = service.topMerchants(records, in: range, currencyCode: "USD")
        XCTAssertTrue(merchants.allSatisfy { $0.minorUnits > 0 })
        XCTAssertEqual(merchants.map(\.name), ["Gas"])
        XCTAssertEqual(merchants.first?.minorUnits, Int64.max)
        let daily = service.dailyExpenses(records, in: range, currencyCode: "USD")
        XCTAssertEqual(daily.count, 31)
        daily.forEach { assertNotMin($0.minorUnits) }
        let flows = service.monthlyFlows(records, endingWith: march, count: 6, currencyCode: "USD")
        XCTAssertEqual(flows.count, 6)
        flows.forEach { assertNotMin($0.netMinorUnits) }
        let withNegative = service.expensesByCategoryIncludingNegative(records, in: range, currencyCode: "USD")
        withNegative.forEach { assertNotMin($0.1) }
    }

    func testNormalBreakdownsAreUnchanged() {
        let service = FinanceCalculationService(calendar: cal)
        let food = UUID(), fuel = UUID()
        let range = cal.monthRange(containing: march)
        let records = [tx(.expense, 3_000, category: food, merchant: "Shop"), tx(.expense, 2_000, category: food, merchant: "shop "),
                       tx(.expense, 500, refund: true, category: food, merchant: "Shop"), tx(.expense, 4_000, category: fuel, merchant: "Gas")]
        let byCategory = service.expensesByCategory(records, in: range, currencyCode: "USD")
        XCTAssertEqual(byCategory.map(\.key), [food, fuel])
        XCTAssertEqual(byCategory.map(\.minorUnits), [4_500, 4_000])
        let merchants = service.topMerchants(records, in: range, currencyCode: "USD")
        XCTAssertEqual(merchants.map(\.minorUnits), [4_500, 4_000])
        XCTAssertEqual(merchants.first?.count, 3)
        let total = service.dailyExpenses(records, in: range, currencyCode: "USD").map(\.minorUnits).clampedSum()
        XCTAssertEqual(total, 8_500)
    }

    func testStoredValuesAreClampedAtTheModelBoundary() throws {
        let p = try PersistenceService(inMemory: true)
        let huge = MoneyTransaction(record: tx(.expense, .max))
        let negative = MoneyTransaction(record: tx(.expense, .min))
        let normal = MoneyTransaction(record: tx(.expense, 12_345))
        let share = TransactionSplit(transactionId: UUID(), personId: UUID(), shareMinorUnits: .max)
        let entry = SplitLedgerEntry(personId: UUID(), kind: .iOwe, amountMinorUnits: .max, currencyCode: "USD", date: march)
        let budget = Budget(categoryId: nil, amountMinorUnits: .max, effectiveStartMonth: march)
        let normalBudget = Budget(categoryId: nil, amountMinorUnits: 50_000, effectiveStartMonth: march)
        [huge, negative, normal].forEach { p.context.insert($0) }
        p.context.insert(share); p.context.insert(entry); p.context.insert(budget); p.context.insert(normalBudget)
        try p.context.save()

        XCTAssertEqual(huge.record.amountMinorUnits, cap)
        XCTAssertEqual(huge.amountMinorUnits, Int64.max, "the stored value is not changed")
        XCTAssertEqual(negative.record.amountMinorUnits, 0)
        XCTAssertEqual(normal.record.amountMinorUnits, 12_345)
        XCTAssertEqual(share.value.shareMinorUnits, cap)
        XCTAssertEqual(entry.value.amountMinorUnits, cap)
        XCTAssertEqual(budget.record.amountMinorUnits, cap)
        XCTAssertEqual(normalBudget.record.amountMinorUnits, 50_000)
    }

    // MARK: - NEW-CRASH-2: budget progress

    func testBudgetProgressWithExtremeValuesDoesNotTrap() {
        let small = BudgetRecord(categoryId: nil, amountMinorUnits: 10_000, effectiveStartMonth: march)
        let refunds = BudgetProgress(budget: small, spentMinorUnits: -Int64.max)
        XCTAssertEqual(refunds.status, .onTrack)
        XCTAssertEqual(refunds.remainingMinorUnits, Int64.max)

        let huge = BudgetRecord(categoryId: nil, amountMinorUnits: .max, effectiveStartMonth: march)
        XCTAssertEqual(BudgetProgress(budget: huge, spentMinorUnits: Int64.max - 1).status, .nearLimit)
        XCTAssertEqual(BudgetProgress(budget: huge, spentMinorUnits: 1).status, .onTrack)

        let tiny = BudgetRecord(categoryId: nil, amountMinorUnits: 1, effectiveStartMonth: march)
        let over = BudgetProgress(budget: tiny, spentMinorUnits: .max)
        XCTAssertEqual(over.status, .over)
        XCTAssertEqual(over.percentUsed, 100_000)
        assertNotMin(over.remainingMinorUnits)
    }

    func testBudgetStatusMatchesTheOldFormulaForNormalValues() {
        func status(_ amount: Int64, _ spent: Int64) -> BudgetStatus {
            BudgetProgress(budget: BudgetRecord(categoryId: nil, amountMinorUnits: amount, effectiveStartMonth: march),
                           spentMinorUnits: spent).status
        }
        XCTAssertEqual(status(5, 4), .nearLimit)
        XCTAssertEqual(status(6, 4), .onTrack)
        XCTAssertEqual(status(6, 5), .nearLimit)
        XCTAssertEqual(status(10_000, 7_999), .onTrack)
        XCTAssertEqual(status(10_000, 8_000), .nearLimit)
        XCTAssertEqual(status(10_000, 10_001), .over)
        let p = BudgetProgress(budget: BudgetRecord(categoryId: nil, amountMinorUnits: 10_000, effectiveStartMonth: march), spentMinorUnits: 2_500)
        XCTAssertEqual(p.percentUsed, 25)
        XCTAssertEqual(p.remainingMinorUnits, 7_500)
    }

    func testBudgetCalculationWithExtremeRecordsDoesNotTrap() {
        let calculator = BudgetCalculationService(finance: FinanceCalculationService(calendar: cal))
        let food = UUID()
        let budgets = [BudgetRecord(categoryId: nil, amountMinorUnits: 10_000, effectiveStartMonth: march),
                       BudgetRecord(categoryId: food, amountMinorUnits: 10_000, effectiveStartMonth: march)]
        let records = [tx(.expense, .max, category: food), tx(.expense, .max, category: food), tx(.expense, .max, refund: true)]
        let progress = calculator.progress(budgets: budgets, records: records, month: march)
        XCTAssertEqual(progress.count, 2)
        progress.forEach { _ = $0.status; _ = $0.percentUsed; assertNotMin($0.remainingMinorUnits) }
    }

    // MARK: - NEW-CRASH-3: split math on Home

    func testSplitBalancesWithExtremeEntriesDoNotTrap() {
        let person = UUID()
        let entries = [SplitLedgerValue(id: UUID(), personId: person, kind: .iOwe, amountMinorUnits: .max, currencyCode: "USD", linkedTransactionId: nil),
                       SplitLedgerValue(id: UUID(), personId: person, kind: .iOwe, amountMinorUnits: .max, currencyCode: "USD", linkedTransactionId: nil)]
        let b = SplitMath.balances(splits: [], ledger: entries, transactions: [], currencyCode: "USD")
        XCTAssertEqual(b[person], -Int64.max)

        let expense = tx(.expense, 10_000)
        let shares = [SplitShare(transactionId: expense.id, personId: person, shareMinorUnits: .max),
                      SplitShare(transactionId: expense.id, personId: person, shareMinorUnits: .max)]
        XCTAssertEqual(SplitMath.balances(splits: shares, ledger: [], transactions: [expense], currencyCode: "USD")[person], Int64.max)
        XCTAssertTrue(SplitMath.personalRecords([expense], splits: shares, ledger: []).isEmpty, "the user's share is 0, so the record is dropped")
        XCTAssertEqual(SplitMath.myShare(amount: 10_000, others: [.max, .max]), 0)

        let income = tx(.income, 5_000)
        let repaid = [SplitLedgerValue(id: UUID(), personId: person, kind: .theyPaidMe, amountMinorUnits: .max, currencyCode: "USD",
                                       linkedTransactionId: income.id)]
        XCTAssertTrue(SplitMath.personalRecords([income], splits: [], ledger: repaid).isEmpty)
    }

    func testNormalSplitMathIsUnchanged() {
        let sai = UUID(), ravi = UUID()
        let g = tx(.expense, 6_000)
        let shares = [SplitShare(transactionId: g.id, personId: sai, shareMinorUnits: 2_000)]
        let ledger = [SplitLedgerValue(id: UUID(), personId: ravi, kind: .iOwe, amountMinorUnits: 1_500, currencyCode: "USD", linkedTransactionId: nil),
                      SplitLedgerValue(id: UUID(), personId: sai, kind: .iPaidThem, amountMinorUnits: 500, currencyCode: "USD", linkedTransactionId: nil)]
        let b = SplitMath.balances(splits: shares, ledger: ledger, transactions: [g], currencyCode: "USD")
        XCTAssertEqual(b[sai], 2_500)
        XCTAssertEqual(b[ravi], -1_500)
        XCTAssertEqual(SplitMath.personalRecords([g], splits: shares, ledger: []).first?.amountMinorUnits, 4_000)
        XCTAssertEqual(SplitMath.myShare(amount: 9_000, others: [3_000, 3_000]), 3_000)
    }

    // MARK: - NEW-SPLIT-1: share validation

    func testShareValidationNeverTraps() throws {
        XCTAssertFalse(SplitMath.sharesFit([.max, .max], within: 10_000))
        XCTAssertFalse(SplitMath.sharesFit([.min, -1], within: 0))
        XCTAssertTrue(SplitMath.sharesFit([3_000, 4_000], within: 7_000))
        XCTAssertFalse(SplitMath.sharesFit([3_000, 4_001], within: 7_000))
        XCTAssertTrue(SplitMath.sharesFit([], within: 0))

        let p = try PersistenceService(inMemory: true)
        let repo = SplitRepository(context: p.context)
        let t = tx(.expense, 10_000)
        XCTAssertThrowsError(try repo.setSplit(transaction: t, shares: [UUID(): .max, UUID(): .max])) { error in
            XCTAssertEqual(error as? SplitError, .sharesTooLarge)
        }
        XCTAssertEqual(try repo.shares(for: t.id).count, 0)
        try repo.setSplit(transaction: t, shares: [UUID(): 4_000, UUID(): 6_000])
        XCTAssertEqual(try repo.shares(for: t.id).map(\.shareMinorUnits).sorted(), [4_000, 6_000])
    }

    // MARK: - NEW-RESTORE-2: restoring splits

    func testRestoreDoesNotReAddSupersededShares() throws {
        let p = try PersistenceService(inMemory: true)
        let repo = SplitRepository(context: p.context)
        let alex = try repo.addPerson(name: "Alex")
        let t = tx(.expense, 4_000)
        p.context.insert(MoneyTransaction(record: t)); try p.context.save()
        try repo.setSplit(transaction: t, shares: [alex.id: 2_000])
        let backup = try BackupSplitData.make(from: p.context)
        try repo.setSplit(transaction: t, shares: [alex.id: 3_000])

        try backup.validate()
        try backup.restore(into: p.context, addedTransactionIds: Set(backup.shares.map(\.transactionId)))
        try p.context.save()
        XCTAssertEqual(try repo.shares(for: t.id).map(\.shareMinorUnits), [3_000])
    }

    func testRestoreMergesPeopleWithTheSameNameAndKeepsLinksUnique() throws {
        let p = try PersistenceService(inMemory: true)
        let repo = SplitRepository(context: p.context)
        let existing = try repo.addPerson(name: "alex")
        let linked = UUID()
        try repo.record(kind: .theyPaidMe, personId: existing.id, amountMinorUnits: 1_000, currencyCode: "USD", date: march,
                        note: nil, linkedTransactionId: linked)

        let backupAlex = UUID(), expense = UUID()
        let backup = BackupSplitData(
            people: [BackupSplitData.PersonItem(id: backupAlex, name: "Alex", isActive: true, createdAt: march)],
            shares: [BackupSplitData.ShareItem(id: UUID(), transactionId: expense, personId: backupAlex, shareMinorUnits: 1_000, createdAt: march)],
            entries: [BackupSplitData.EntryItem(id: UUID(), personId: backupAlex, kind: SplitLedgerKind.theyPaidMe.rawValue, amountMinorUnits: 1_000,
                                                currencyCode: "USD", date: march, note: nil, linkedTransactionId: linked, createdAt: march),
                      BackupSplitData.EntryItem(id: UUID(), personId: backupAlex, kind: SplitLedgerKind.iOwe.rawValue, amountMinorUnits: 700,
                                                currencyCode: "USD", date: march, note: nil, linkedTransactionId: nil, createdAt: march)])
        try backup.validate()
        try backup.restore(into: p.context, addedTransactionIds: Set(backup.shares.map(\.transactionId)))
        try p.context.save()

        let people = try p.context.fetch(FetchDescriptor<SplitPerson>())
        XCTAssertEqual(people.map(\.id), [existing.id])
        XCTAssertEqual(try repo.shares(for: expense).map(\.personId), [existing.id])
        let entries = try p.context.fetch(FetchDescriptor<SplitLedgerEntry>())
        XCTAssertEqual(entries.count, 2, "the second payment for the same linked transaction is skipped")
        XCTAssertTrue(entries.allSatisfy { $0.personId == existing.id })
    }

    func testRestoreKeepsDifferentPeopleWhoShareANameApart() throws {
        let sam1 = UUID(), sam2 = UUID(), expense = UUID()
        let backup = BackupSplitData(
            people: [BackupSplitData.PersonItem(id: sam1, name: "Sam", isActive: true, createdAt: march),
                     BackupSplitData.PersonItem(id: sam2, name: "sam", isActive: true, createdAt: march)],
            shares: [BackupSplitData.ShareItem(id: UUID(), transactionId: expense, personId: sam1, shareMinorUnits: 1_000, createdAt: march),
                     BackupSplitData.ShareItem(id: UUID(), transactionId: expense, personId: sam2, shareMinorUnits: 500, createdAt: march)],
            entries: [BackupSplitData.EntryItem(id: UUID(), personId: sam2, kind: SplitLedgerKind.iOwe.rawValue, amountMinorUnits: 700,
                                                currencyCode: "USD", date: march, note: nil, linkedTransactionId: nil, createdAt: march)])
        try backup.validate()

        // Onto an empty iPhone: both people come back as themselves.
        let fresh = try PersistenceService(inMemory: true)
        try backup.restore(into: fresh.context, addedTransactionIds: Set(backup.shares.map(\.transactionId)))
        try fresh.context.save()
        XCTAssertEqual(Set(try fresh.context.fetch(FetchDescriptor<SplitPerson>()).map(\.id)), [sam1, sam2])
        let freshShares = try SplitRepository(context: fresh.context).shares(for: expense)
        XCTAssertEqual(Set(freshShares.map(\.personId)), [sam1, sam2])
        XCTAssertEqual(try fresh.context.fetch(FetchDescriptor<SplitLedgerEntry>()).map(\.personId), [sam2])

        // Onto an iPhone with one "Sam": the name is ambiguous in the backup, so nobody is merged.
        let p = try PersistenceService(inMemory: true)
        let existing = try SplitRepository(context: p.context).addPerson(name: "Sam")
        try backup.restore(into: p.context, addedTransactionIds: Set(backup.shares.map(\.transactionId)))
        try p.context.save()
        XCTAssertEqual(Set(try p.context.fetch(FetchDescriptor<SplitPerson>()).map(\.id)), [existing.id, sam1, sam2])
    }

    // MARK: - Backup amount caps (splits and investments)

    func testSplitBackupRejectsOversizedAmounts() throws {
        let person = BackupSplitData.PersonItem(id: UUID(), name: "Sam", isActive: true, createdAt: march)
        func share(_ amount: Int64, on transaction: UUID = UUID()) -> BackupSplitData.ShareItem {
            BackupSplitData.ShareItem(id: UUID(), transactionId: transaction, personId: person.id, shareMinorUnits: amount, createdAt: march)
        }
        func entry(_ amount: Int64) -> BackupSplitData.EntryItem {
            BackupSplitData.EntryItem(id: UUID(), personId: person.id, kind: SplitLedgerKind.iOwe.rawValue, amountMinorUnits: amount,
                                      currencyCode: "USD", date: march, note: nil, linkedTransactionId: nil, createdAt: march)
        }
        XCTAssertNoThrow(try BackupSplitData(people: [person], shares: [share(cap)], entries: [entry(cap)]).validate())
        XCTAssertThrowsError(try BackupSplitData(people: [person], shares: [share(cap + 1)], entries: []).validate())
        XCTAssertThrowsError(try BackupSplitData(people: [person], shares: [], entries: [entry(.max)]).validate())
        let t = UUID()
        XCTAssertThrowsError(try BackupSplitData(people: [person], shares: [share(.max, on: t), share(.max, on: t)], entries: []).validate())
        // Shares within the cap are accepted even when they add up to more, as an expense saved
        // before the cap existed allows.
        XCTAssertNoThrow(try BackupSplitData(people: [person], shares: [share(cap / 2 + 1, on: t), share(cap / 2 + 1, on: t)],
                                             entries: []).validate())
    }

    func testInvestmentBackupRejectsOversizedAmounts() throws {
        func item(price: Int64) -> BackupInvestmentData.InvestmentItem {
            BackupInvestmentData.InvestmentItem(id: UUID(), ticker: "AAA", name: "A", kind: InvestmentKind.stock.rawValue, shareMicros: 1_000_000,
                                                purchasePriceMinorUnits: price, currentPriceMinorUnits: price, currencyCode: "USD",
                                                priceUpdatedAt: march, createdAt: march, notes: nil)
        }
        func snapshot(cash: Int64) -> BackupInvestmentData.SnapshotItem {
            BackupInvestmentData.SnapshotItem(id: UUID(), month: 202403, currencyCode: "USD", cashMinorUnits: cash, bankMinorUnits: 0,
                                              investmentsMinorUnits: 0, creditCardDebtMinorUnits: 0, recordedAt: march, notes: nil)
        }
        XCTAssertNoThrow(try BackupInvestmentData(investments: [item(price: cap)], snapshots: [snapshot(cash: cap)]).validate())
        XCTAssertThrowsError(try BackupInvestmentData(investments: [item(price: cap + 1)], snapshots: []).validate())
        XCTAssertThrowsError(try BackupInvestmentData(investments: [], snapshots: [snapshot(cash: .max)]).validate())
        XCTAssertThrowsError(try BackupInvestmentData(investments: [], snapshots: [snapshot(cash: -1)]).validate())
    }

    // MARK: - NEW-INV-1 / NEW-CRASH-4: investment totals

    func testPortfolioNeverWrapsOrTraps() {
        func holding(_ shares: Int64, buy: Int64, now: Int64) -> InvestmentHolding {
            InvestmentHolding(id: UUID(), ticker: "AAA", name: "A", kind: .stock, shareMicros: shares, purchasePriceMinorUnits: buy,
                              currentPriceMinorUnits: now, currencyCode: "USD", priceUpdatedAt: march)
        }
        let v = InvestmentMath.portfolio([holding(.max, buy: 100, now: 100_000_000), holding(1_000_000, buy: 1, now: 1)], currencyCode: "USD")
        XCTAssertEqual(v.currentValueMinorUnits, Int64.max)
        XCTAssertGreaterThanOrEqual(v.gainMinorUnits, 0)
        XCTAssertFalse(GainText.text(v, currencyCode: "USD").isEmpty)

        XCTAssertEqual(InvestmentValuation(investedMinorUnits: .max, currentValueMinorUnits: -Int64.max).gainMinorUnits, -Int64.max)
        XCTAssertEqual(InvestmentMath.value(shareMicros: .max, priceMinorUnits: -Int64.max), -Int64.max)

        XCTAssertEqual(NetWorth(cashMinorUnits: .max, bankMinorUnits: .max, investmentsMinorUnits: 1, creditCardDebtMinorUnits: 0).netWorthMinorUnits,
                       Int64.max)
        XCTAssertEqual(NetWorth(cashMinorUnits: 0, bankMinorUnits: 0, investmentsMinorUnits: 0, creditCardDebtMinorUnits: .max).netWorthMinorUnits,
                       -Int64.max)
    }

    func testNormalPortfolioIsUnchanged() {
        func holding(_ shares: Int64, buy: Int64, now: Int64, currency: String = "USD") -> InvestmentHolding {
            InvestmentHolding(id: UUID(), ticker: "VTI", name: "Total Market", kind: .etf, shareMicros: shares, purchasePriceMinorUnits: buy,
                              currentPriceMinorUnits: now, currencyCode: currency, priceUpdatedAt: march)
        }
        let p = InvestmentMath.portfolio([holding(10_000_000, buy: 20_000, now: 25_050), holding(4_000_000, buy: 10_000, now: 7_500),
                                          holding(1_000_000, buy: 1, now: 1, currency: "EUR")], currencyCode: "USD")
        XCTAssertEqual(p.investedMinorUnits, 240_000)
        XCTAssertEqual(p.currentValueMinorUnits, 280_500)
        XCTAssertEqual(p.gainMinorUnits, 40_500)
        let n = NetWorth(cashMinorUnits: 10_000, bankMinorUnits: 500_000, investmentsMinorUnits: 250_000, creditCardDebtMinorUnits: 60_000)
        XCTAssertEqual(n.assetsMinorUnits, 760_000)
        XCTAssertEqual(n.netWorthMinorUnits, 700_000)
    }

    // MARK: - NEW-SUB-1 / NEW-CRASH-5: subscription totals

    func testSubscriptionAmountsNeverWrapOrTrap() {
        XCTAssertEqual(SubscriptionMath.monthlyAmount(expected: .max, rule: .custom, customDays: 1), Int64.max)
        XCTAssertEqual(SubscriptionMath.monthlyAmount(expected: .max, rule: .weekly, customDays: nil), Int64.max)
        XCTAssertEqual(SubscriptionMath.monthlyAmount(expected: .max, rule: .monthly, customDays: nil), Int64.max)
        XCTAssertEqual(SubscriptionMath.yearly(.max), Int64.max)
        XCTAssertEqual(SubscriptionMath.yearly(-Int64.max), -Int64.max)
        XCTAssertEqual([Int64.max, 1, Int64.max].clampedSum(), Int64.max)
    }

    func testNormalSubscriptionAmountsAreUnchanged() {
        XCTAssertEqual(SubscriptionMath.monthlyAmount(expected: 5_200, rule: .weekly, customDays: nil), 22_533)
        XCTAssertEqual(SubscriptionMath.monthlyAmount(expected: 9_999, rule: .yearly, customDays: nil), 833)
        XCTAssertEqual(SubscriptionMath.monthlyAmount(expected: 3_000, rule: .custom, customDays: 30), 3_042)
        XCTAssertEqual(SubscriptionMath.yearly(1_250), 15_000)
        XCTAssertEqual([Int64(1_000), 250, 4_333].clampedSum(), 5_583)
    }
}
