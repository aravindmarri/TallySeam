import XCTest
import SwiftData
@testable import TallySeam

/// Momentum Phase 19: financial integrity across Part 2. Plans (reserves), goals and their contributions, exchange
/// rates and family snapshots never change recorded money. Only "Record Money Sent" adds records, exactly the
/// amounts typed, and deleting it with its expenses puts every total back. Synthetic data only.
@MainActor
final class MomentumIntegrityTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))!
    }

    private var now: Date { at(3, 10, 15) }

    private func record(_ amount: Int64, _ date: Date, _ type: TransactionType = .expense, category: UUID? = nil,
                        currency: String = "USD") -> TransactionRecord {
        TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: currency, title: "Synthetic", transactionType: type,
                          categoryId: category)
    }

    private func records(_ context: ModelContext) throws -> [TransactionRecord] {
        try context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record).sorted { $0.id.uuidString < $1.id.uuidString }
    }

    private func totals(_ context: ModelContext, currency: String = "USD") throws -> PeriodSummary {
        FinanceCalculationService(calendar: calendar).summary(of: try records(context), in: calendar.monthRange(containing: now),
                                                             currencyCode: currency)
    }

    func testPlansGoalsRatesAndSnapshotsNeverChangeRecordedMoney() throws {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let context = p.context
        let expense = try XCTUnwrap(try context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.kind == .expense })
        for r in [record(12_345, at(3, 2), category: expense.id), record(250_000, at(3, 1), .income), record(4_000, at(3, 4), .transfer),
                  record(9_900, at(3, 5), currency: "EUR")] {
            context.insert(MoneyTransaction(record: r))
        }
        try context.save()
        let before = try records(context)
        let totalsBefore = try totals(context)
        XCTAssertEqual(totalsBefore.expenseMinorUnits, 12_345)
        XCTAssertEqual(totalsBefore.incomeMinorUnits, 250_000)

        // Phase 11: money set aside for the month.
        _ = try SpendingReserveRepository(context: context).save(
            SpendingReserveRecord(title: "Synthetic gifts", amountMinorUnits: 20_000, currencyCode: "USD",
                                  monthKey: SpendingReserveRecord.monthKey(for: now, calendar: calendar), createdAt: now), now: now)
        // Phase 14: a goal with money put in and taken out.
        let goals = SavingsGoalRepository(context: context)
        let goal = try goals.save(SavingsGoalRecord(title: "Synthetic trip", targetMinorUnits: 100_000, currencyCode: "USD", targetDate: nil,
                                                    symbol: "airplane", createdAt: now), now: now)
        _ = try goals.addContribution(GoalContributionRecord(goalId: goal.id, amountMinorUnits: 30_000, date: at(3, 3), note: "",
                                                             createdAt: now), now: now)
        _ = try goals.addContribution(GoalContributionRecord(goalId: goal.id, amountMinorUnits: -5_000, date: at(3, 6), note: "",
                                                             createdAt: now), now: now)
        // Phase 15: a rate, and money sent noted without expenses.
        let global = TallyGlobalRepository(context: context)
        _ = try global.saveRate(ExchangeRateRecord(fromCurrency: "EUR", toCurrency: "USD", rateText: "1.10", effectiveDate: at(3, 1),
                                                   createdAt: at(3, 1)), now: now)
        _ = try global.record(RemittanceEntry(date: at(3, 2), recipient: "Synthetic family", countryCode: "IN", sentMinorUnits: 50_000,
                                              sentCurrency: "USD", feeMinorUnits: 499, receivedMinorUnits: 4_100_000, receivedCurrency: "INR",
                                              recordExpenses: false, categoryId: nil),
                              categoryKinds: [:], now: now, calendar: calendar)
        // Phase 18: a family snapshot of the month, sealed and opened.
        let snapshot = try FamilySharingService.make(FamilyShareOptions(includeTotals: true, includeCategories: true),
                                                     input: FamilyShareInput(records: before, categoryNames: [expense.id: expense.name],
                                                                             budgets: [], bills: [], goals: [], currencyCode: "USD",
                                                                             month: now, now: now, calendar: calendar))
        _ = try FamilySharingService.open(try FamilySharingService.seal(snapshot, passphrase: "synthetic-passphrase", iterations: 100_000),
                                          passphrase: "synthetic-passphrase")

        XCTAssertEqual(try records(context), before, "No Part 2 plan, goal, rate or snapshot may add, change or remove a record")
        XCTAssertEqual(try totals(context), totalsBefore)
        XCTAssertEqual(try totals(context, currency: "EUR").expenseMinorUnits, 9_900, "Rates never convert recorded money")
    }

    func testMoneySentAddsExactlyWhatWasTypedAndDeletingPutsTotalsBack() throws {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let context = p.context
        let categories = try context.fetch(FetchDescriptor<SpendingCategory>())
        let kinds = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.kind) })
        let expense = try XCTUnwrap(categories.first { $0.kind == .expense })
        context.insert(MoneyTransaction(record: record(12_345, at(3, 2), category: expense.id)))
        try context.save()
        let before = try totals(context)

        let global = TallyGlobalRepository(context: context)
        let sent = try global.record(RemittanceEntry(date: at(3, 4), recipient: "Synthetic family", countryCode: "IN", sentMinorUnits: 50_000,
                                                     sentCurrency: "USD", feeMinorUnits: 499, receivedMinorUnits: 4_100_000,
                                                     receivedCurrency: "INR", recordExpenses: true, categoryId: expense.id),
                                     categoryKinds: kinds, now: now, calendar: calendar)
        let after = try totals(context)
        XCTAssertEqual(after.expenseMinorUnits, before.expenseMinorUnits + 50_000 + 499)
        XCTAssertEqual(after.incomeMinorUnits, before.incomeMinorUnits)
        XCTAssertEqual(after.transactionCount, before.transactionCount + 2)
        XCTAssertEqual(try totals(context, currency: "INR").expenseMinorUnits, 0, "The amount received is never recorded as money")

        try global.deleteRemittance(id: sent.id, alsoDeleteExpenses: true)
        XCTAssertEqual(try totals(context), before)
    }
}
