import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Momentum Phase 1: Tally Confidence against a real (in-memory) store, backup restore, the cached
/// model, and timing with large synthetic histories. Synthetic data only.
@MainActor
final class TallyConfidenceIntegrationTests: XCTestCase {
    private var roots: [URL] = []
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Denver")!
        return c
    }()

    override func tearDown() async throws {
        for r in roots { try? FileManager.default.removeItem(at: r) }
        roots = []
    }

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    private var march: DateRange { cal.monthRange(containing: date(2026, 3, 15)) }
    private var today: Date { date(2026, 4, 5) }

    /// Keep the returned PersistenceService for the whole test: a context traps once its container is released.
    private func makeStore() throws -> PersistenceService {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        return p
    }

    private func storage() -> ReceiptStorageService {
        let root = FileManager.default.temporaryDirectory.appending(path: "Confidence-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(root)
        return ReceiptStorageService(rootURL: root)
    }

    private struct Seeded {
        var method: UUID
        var statement: UUID
        var t1: UUID, t2: UUID, t3: UUID
    }

    /// One bank account with a March statement that adds up (opening 1,000.00 − 10.00 − 10.00 = closing 980.00),
    /// three expenses, and one of the two statement lines confirmed.
    private func seed(_ context: ModelContext) throws -> Seeded {
        let category = try XCTUnwrap(context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.kind == .expense })
        let method = PaymentMethod(name: "Synthetic Bank Debit", type: .debitCard)
        context.insert(method)
        let account = FinancialAccount(institutionName: "Synthetic Bank", nickname: "Synthetic Bank Debit", accountType: .checking,
                                       lastFourDigits: nil, currencyCode: "USD", linkedPaymentMethodId: method.id)
        context.insert(account)
        let session = ImportSession(startedAt: date(2026, 4, 3))
        context.insert(session)
        let statement = ImportedStatement(sessionId: session.id, accountId: account.id, originalFilename: "synthetic.pdf",
                                          fingerprint: UUID().uuidString, documentKind: .bankStatement, currencyCode: "USD",
                                          importedAt: date(2026, 4, 3))
        statement.periodStart = date(2026, 3, 1); statement.periodEnd = date(2026, 3, 31)
        statement.openingBalance = 100_000; statement.closingBalance = 98_000
        context.insert(statement)

        func tx(_ amount: Int64, _ day: Int, _ name: String) -> MoneyTransaction {
            let t = MoneyTransaction(record: TransactionRecord(transactionDate: date(2026, 3, day), amountMinorUnits: amount, merchant: name,
                                                               title: name, transactionType: .expense, categoryId: category.id,
                                                               paymentMethodId: method.id))
            context.insert(t)
            return t
        }
        let t1 = tx(1_000, 3, "Synthetic Grocer"), t2 = tx(1_000, 4, "Synthetic Pharmacy"), t3 = tx(500, 5, "Synthetic Cafe")

        func line(_ day: Int, _ n: Int, _ name: String) -> StatementTransaction {
            let l = StatementTransaction(statementId: statement.id, line: ParsedStatementLine(
                page: 1, line: n, transactionDate: date(2026, 3, day), description: name, amountMinorUnits: 1_000,
                direction: .moneyOut, kind: .purchase, isPending: false, confidence: .high), currencyCode: "USD")
            context.insert(l)
            return l
        }
        let l1 = line(3, 1, "SYNTHETIC GROCER")
        _ = line(4, 2, "SYNTHETIC PHARMACY")
        l1.status = .matched
        l1.matchedTransactionId = t1.id
        try context.save()
        return Seeded(method: method.id, statement: statement.id, t1: t1.id, t2: t2.id, t3: t3.id)
    }

    private func report(_ context: ModelContext) throws -> TallyConfidenceReport {
        TallyConfidenceService().evaluate(try TallyConfidenceLoader.input(context: context, period: march, today: today, calendar: cal, currencyCode: "USD"))
    }

    // MARK: - Store

    func testReportFromTheStore() throws {
        let p = try makeStore()
        let s = try seed(p.context)
        let r = try report(p.context)
        XCTAssertEqual(r.indicator(.recordDetails)?.measure, .measured(numerator: 3, denominator: 3))
        XCTAssertEqual(r.indicator(.statementReconciliation)?.measure, .measured(numerator: 1, denominator: 2))
        XCTAssertEqual(r.indicator(.accountBalances)?.measure, .measured(numerator: 1, denominator: 1),
                       "The verdict comes from StatementBalanceValidator: 1,000.00 − 20.00 = 980.00.")
        XCTAssertEqual(r.statements.spending.verifiedMinorUnits, 1_000)
        XCTAssertEqual(r.statements.spendingPercent, 40)
        XCTAssertEqual(r.aggregate?.percent, 83, "(10,000 + 5,000 + 10,000) / 3 basis points, rounded down.")
        XCTAssertEqual(r.recommendations.first?.destination, .statement(s.statement))
        XCTAssertEqual(r.state, .attentionNeeded)
    }

    func testDeletingAMatchedTransactionReopensTheLine() throws {
        let p = try makeStore()
        let s = try seed(p.context)
        try TransactionRepository(context: p.context).delete(id: s.t1)
        let r = try report(p.context)
        XCTAssertEqual(r.statements.brokenLinks, 1)
        XCTAssertEqual(r.statements.confirmedLines, 0)
        XCTAssertEqual(r.records.statementSupported, 0)
        XCTAssertEqual(r.recommendations.map(\.kind).prefix(2), [.recheckDeletedMatches, .reviewStatementLines])
    }

    func testReviewingTheLastLineUpdatesTheReport() throws {
        let p = try makeStore()
        let s = try seed(p.context)
        let open = try XCTUnwrap(p.context.fetch(FetchDescriptor<StatementTransaction>()).first { $0.status == .unmatched })
        try StatementRepository(context: p.context).confirm(lineId: open.id, transactionId: s.t2, now: today)
        let r = try report(p.context)
        XCTAssertEqual(r.indicator(.statementReconciliation)?.measure, .measured(numerator: 2, denominator: 2))
        XCTAssertFalse(r.recommendations.contains { $0.kind == .reviewStatementLines })
        XCTAssertEqual(r.statements.spendingPercent, 80)
    }

    func testBackupRestoreRecalculatesTheSameReport() throws {
        let source = try makeStore()
        _ = try seed(source.context)
        let before = try report(source.context)
        let payload = try BackupService(context: source.context, storage: storage()).makePayload(now: today)

        let target = try makeStore()
        _ = try BackupService(context: target.context, storage: storage()).restore(payload)
        let after = try report(target.context)

        XCTAssertEqual(after.indicators.map(\.measure), before.indicators.map(\.measure))
        XCTAssertEqual(after.aggregate, before.aggregate)
        XCTAssertEqual(after.records, before.records)
        XCTAssertEqual(after.statements.spending, before.statements.spending)
        XCTAssertEqual(after.statements.openLines, before.statements.openLines)
        XCTAssertEqual(after.balances.accounts.map(\.state), before.balances.accounts.map(\.state))
        XCTAssertEqual(after.recommendations.map(\.kind), before.recommendations.map(\.kind))
    }

    func testNothingIsWrittenToTheStore() throws {
        let p = try makeStore()
        _ = try seed(p.context)
        _ = try report(p.context)
        XCTAssertFalse(p.context.hasChanges, "Tally Confidence only reads.")
    }

    // MARK: - Cached model

    func testModelRecalculatesOnlyWhenItsKeyChanges() {
        let model = TallyConfidenceModel()
        var builds = 0
        let input = TallyConfidenceInput(period: march, today: today, calendar: cal, currencyCode: "USD", transactions: [], statementLines: [],
                                         statements: [], accounts: [], hasPaymentMethods: false, pendingReceiptCount: 0, latestCheckIn: nil)
        func key(_ generation: Int) -> TallyConfidenceModel.Key {
            .init(generation: generation, periodStart: march.start, currencyCode: "USD", day: cal.startOfDay(for: today), transactionCount: 0, lineCount: 0)
        }
        model.refresh(key: key(0)) { builds += 1; return input }
        model.refresh(key: key(0)) { builds += 1; return input }
        XCTAssertEqual(builds, 1, "A redraw with the same key reuses the report.")
        model.refresh(key: key(1)) { builds += 1; return input }
        XCTAssertEqual(builds, 2, "A save bumps the generation and recalculates.")
        model.refresh(key: key(2)) { builds += 1; return nil }
        XCTAssertNotNil(model.report, "A failed read keeps the previous report.")
        model.refresh(key: key(2)) { builds += 1; return input }
        XCTAssertEqual(builds, 4, "…and the next refresh with that key tries again.")
    }

    // MARK: - Performance (synthetic histories)

    /// A deterministic history: `count` transactions spread over 24 months, with statements for two
    /// accounts and about a third of card spending matched.
    private func syntheticInput(_ count: Int) -> TallyConfidenceInput {
        var rng = SeededGenerator(seed: UInt64(count))
        let food = UUID(), card = UUID(), bank = UUID(), cardAccount = UUID(), bankAccount = UUID()
        let start = date(2024, 4, 1)
        var records: [TransactionRecord] = []
        records.reserveCapacity(count)
        for i in 0..<count {
            let day = cal.date(byAdding: .day, value: rng.int(in: 0...729), to: start)!
            let type: TransactionType = i % 20 == 0 ? .income : (i % 25 == 0 ? .transfer : .expense)
            records.append(TransactionRecord(transactionDate: day, amountMinorUnits: rng.int64(in: 100...50_000),
                                             currencyCode: i % 50 == 0 ? "EUR" : "USD", merchant: "Synthetic Merchant \(i % 300)",
                                             title: "Synthetic", transactionType: type, categoryId: i % 9 == 0 ? nil : food,
                                             paymentMethodId: i % 2 == 0 ? card : bank, isRefund: i % 40 == 0,
                                             transferDestinationPaymentMethodId: type == .transfer ? card : nil))
        }
        var statements: [ConfidenceStatement] = []
        var lines: [ConfidenceStatementLine] = []
        for m in 0..<24 {
            for (account, name) in [(cardAccount, "Synthetic Card"), (bankAccount, "Synthetic Bank")] {
                let s = cal.date(byAdding: .month, value: m, to: start)!
                let id = UUID()
                statements.append(ConfidenceStatement(id: id, accountId: account, periodStart: s, periodEnd: cal.date(byAdding: .day, value: 29, to: s),
                                                      importedAt: s, balanceVerdict: m % 7 == 0 ? .differences : .verified, displayName: name))
            }
        }
        for (i, r) in records.enumerated() where r.transactionType == .expense && i % 3 == 0 {
            let s = rng.pick(statements)
            lines.append(ConfidenceStatementLine(id: UUID(), statementId: s.id, transactionDate: r.transactionDate,
                                                 status: i % 7 == 0 ? .unmatched : .matched, matchedTransactionId: i % 7 == 0 ? nil : r.id,
                                                 isPending: false))
        }
        return TallyConfidenceInput(period: cal.monthRange(containing: date(2026, 3, 15)), today: today, calendar: cal, currencyCode: "USD",
                                    transactions: records, statementLines: lines, statements: statements,
                                    accounts: [ConfidenceAccount(paymentMethodId: card, name: "Synthetic Card", type: .creditCard, financialAccountIds: [cardAccount]),
                                               ConfidenceAccount(paymentMethodId: bank, name: "Synthetic Bank", type: .debitCard, financialAccountIds: [bankAccount])],
                                    hasPaymentMethods: true, pendingReceiptCount: 0, latestCheckIn: nil)
    }

    private func time(_ label: String, runs: Int = 5, _ body: () -> Void) -> Double {
        var samples: [Double] = []
        for _ in 0..<runs {
            let t0 = ContinuousClock.now
            body()
            let d = ContinuousClock.now - t0
            samples.append(Double(d.components.seconds) * 1_000 + Double(d.components.attoseconds) / 1e15)
        }
        let sorted = samples.sorted()
        let median = sorted[sorted.count / 2]
        // Printed so CI logs carry the measured numbers (no financial data, only counts and times).
        print("TallyConfidencePerf \(label): median \(String(format: "%.1f", median)) ms, max \(String(format: "%.1f", sorted.last ?? 0)) ms over \(runs) runs")
        return median
    }

    func testServicePerformance1k10k50k() {
        let service = TallyConfidenceService()
        for n in [1_000, 10_000, 50_000] {
            let input = syntheticInput(n)
            var report: TallyConfidenceReport?
            let ms = time("service n=\(n)") { report = service.evaluate(input) }
            XCTAssertNotNil(report?.aggregate)
            XCTAssertGreaterThan(report?.records.totalRecords ?? 0, 0)
            // Generous ceiling for a shared CI simulator; the printed median is the real result.
            XCTAssertLessThan(ms, 2_000, "n=\(n)")
        }
    }

    func testDeterministicForLargeHistories() {
        let input = syntheticInput(10_000)
        XCTAssertEqual(TallyConfidenceService().evaluate(input), TallyConfidenceService().evaluate(input))
    }

    func testStoreBackedPerformance1k10k50k() throws {
        for n in [1_000, 10_000, 50_000] {
            let p = try makeStore()
            let synthetic = syntheticInput(n)
            for r in synthetic.transactions { p.context.insert(MoneyTransaction(record: r)) }
            try p.context.save()
            var report: TallyConfidenceReport?
            let ms = time("store fetch+evaluate n=\(n)", runs: 3) {
                report = try? TallyConfidenceService().evaluate(
                    TallyConfidenceLoader.input(context: p.context, period: synthetic.period, today: today, calendar: cal, currencyCode: "USD"))
            }
            XCTAssertEqual(report?.records.totalRecords, synthetic.transactions.filter { synthetic.period.contains($0.reportingDate(in: cal)) }.count)
            XCTAssertLessThan(ms, 15_000, "n=\(n)")
        }
    }
}
