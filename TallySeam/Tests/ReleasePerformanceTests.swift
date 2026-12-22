import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Release audit: timings for the flows that had no measurement (Home load, search, reports, net worth,
/// statement import, encrypted backup and restore) at realistic sizes. Synthetic data only.
///
/// These measure the store and calculation work behind each screen, on the main actor where the app runs
/// it. They do not measure SwiftUI layout, scrolling, navigation or launch: those need a UI test on a device.
/// The printed numbers are the result; the bounds only catch a pathological regression, they aren't targets.
@MainActor
final class ReleasePerformanceTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Denver")!
        return c
    }()
    private var roots: [URL] = []

    override func tearDown() async throws {
        for r in roots { try? FileManager.default.removeItem(at: r) }
        roots = []
    }

    // MARK: - Fixtures

    private func date(_ y: Int, _ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    private var now: Date { date(2026, 12, 31) }

    /// Keep the returned PersistenceService for the whole test: a context traps once its container is released.
    private func makeStore() throws -> PersistenceService {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        return p
    }

    private func storage() -> ReceiptStorageService {
        let root = FileManager.default.temporaryDirectory.appending(path: "XPerf-\(UUID().uuidString)", directoryHint: .isDirectory)
        roots.append(root)
        return ReceiptStorageService(rootURL: root)
    }

    /// `count` transactions spread evenly over the two years before `now`: mostly expenses, some income and transfers.
    @discardableResult
    private func fill(_ context: ModelContext, count: Int) throws -> PaymentMethod {
        let categories = try context.fetch(FetchDescriptor<SpendingCategory>())
        let expense = try XCTUnwrap(categories.first { $0.kind == .expense })
        let method = PaymentMethod(name: "Synthetic Checking", type: .debitCard)
        context.insert(method)
        for i in 0..<count {
            let type: TransactionType = i % 20 == 0 ? .income : (i % 33 == 0 ? .transfer : .expense)
            let day = try XCTUnwrap(cal.date(byAdding: .day, value: -(i % 730), to: now))
            context.insert(MoneyTransaction(record: TransactionRecord(
                transactionDate: day, amountMinorUnits: Int64(100 + (i * 37) % 20_000), merchant: "Synthetic Shop \(i % 300)",
                title: "Synthetic purchase \(i)", transactionType: type, categoryId: type == .expense ? expense.id : nil,
                paymentMethodId: method.id)))
        }
        try context.save()
        return method
    }

    private func timed<T>(_ body: () throws -> T) rethrows -> (value: T, seconds: Double) {
        let started = Date()
        let value = try body()
        return (value, Date().timeIntervalSince(started))
    }

    private func report(_ label: String, _ size: Int, _ parts: [(String, Double)]) {
        let text = parts.map { "\($0.0)=\(String(format: "%.3f", $0.1))" }.joined(separator: " ")
        print("ReleasePerf \(label) transactions=\(size) \(text)")
    }

    /// The process's physical footprint in MB, the number iOS uses for its memory limit.
    private func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    // MARK: - Home and Reports

    /// The work DashboardView's body does before layout. `first` includes faulting rows in; `again` is a redraw.
    func testDashboardProjectionTimes() throws {
        for size in [0, 100, 1_000, 10_000, 50_000] {
            let p = try makeStore()
            try fill(p.context, count: size)
            let finance = FinanceCalculationService(calendar: cal)
            let month = cal.monthRange(containing: now)
            // A second context, so rows come from the store rather than from the objects just inserted.
            let context = ModelContext(p.context.container)
            func load() throws -> Int {
                let all = try context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record)
                let personal = SplitMath.personalRecords(all, splits: [], ledger: [])
                let records = LedgerReporting.reportingRecords(personal, ledger: .empty)
                _ = LedgerReporting.reportingRecords(personal, ledger: .empty, mode: .cashPlan)
                _ = finance.summary(of: records, in: month, currencyCode: "USD")
                _ = finance.expensesByCategory(records, in: month, currencyCode: "USD")
                _ = finance.monthlyFlows(records, endingWith: now, count: 6, currencyCode: "USD")
                return records.count
            }
            let first = try timed(load), again = try timed(load)
            report("dashboard", size, [("firstSeconds", first.seconds), ("againSeconds", again.seconds)])
            XCTAssertEqual(first.value, size)
            XCTAssertLessThan(first.seconds, 30)
        }
    }

    func testReportSnapshotTimes() throws {
        for size in [0, 100, 1_000, 10_000, 50_000] {
            let p = try makeStore()
            try fill(p.context, count: size)
            let finance = FinanceCalculationService(calendar: cal)
            let records = try TransactionRepository(context: p.context).allRecords()
            let month = timed { ReportSnapshot(records: records, range: cal.monthRange(containing: now), currencyCode: "USD", now: now, finance: finance) }
            let tenYears = timed {
                ReportSnapshot(records: records, range: cal.range(fromDay: date(2017, 1, 1), throughDay: now), currencyCode: "USD", now: now, finance: finance)
            }
            report("reports", size, [("monthSeconds", month.seconds), ("tenYearSeconds", tenYears.seconds)])
            XCTAssertLessThan(tenYears.seconds, 30)
        }
    }

    // MARK: - Search and filter

    /// One keystroke on the Transactions screen: filter every row, then group what's left by day.
    func testSearchAndFilterTimes() throws {
        for size in [0, 100, 1_000, 10_000, 50_000] {
            let p = try makeStore()
            try fill(p.context, count: size)
            let all = try p.context.fetch(FetchDescriptor<MoneyTransaction>(sortBy: [SortDescriptor(\.transactionDate, order: .reverse)]))
            func keystroke(_ filter: TransactionFilter) -> Int {
                let prepared = PreparedTransactionFilter(filter, calendar: cal)
                let items = all.filter { prepared.matches($0) }
                let days = Dictionary(grouping: items) { cal.startOfDay(for: $0.transactionDate) }
                return days.keys.sorted(by: >).reduce(0) { $0 + (days[$1]?.count ?? 0) }
            }
            let broad = timed { keystroke(TransactionFilter(searchText: "s")) }
            let narrow = timed { keystroke(TransactionFilter(searchText: "shop 299")) }
            let none = timed { keystroke(TransactionFilter(searchText: "nothing matches this")) }
            let filtered = timed { keystroke(TransactionFilter(types: [.income], startDate: date(2026, 1, 1), endDate: now)) }
            report("search", size, [("broadSeconds", broad.seconds), ("narrowSeconds", narrow.seconds),
                                    ("noneSeconds", none.seconds), ("filterSeconds", filtered.seconds)])
            XCTAssertEqual(broad.value, size)
            XCTAssertEqual(none.value, 0)
            XCTAssertLessThan(broad.seconds, 15)
        }
    }

    // MARK: - Net worth

    /// Five years of check-ins and 50 holdings, with the ledger loaded from a store holding the history.
    func testNetWorthTimes() throws {
        for size in [0, 100, 1_000, 10_000, 50_000] {
            let p = try makeStore()
            try fill(p.context, count: size)
            let snapshots = (0..<60).map { i in
                SnapshotBalances(month: (2022 + i / 12) * 100 + i % 12 + 1, currencyCode: "USD", cashMinorUnits: 10_000,
                                 bankMinorUnits: Int64(500_000 + i * 1_000), investmentsMinorUnits: 0, creditCardDebtMinorUnits: 25_000,
                                 recordedAt: date(2022 + i / 12, i % 12 + 1, 28))
            }
            let holdings = (0..<50).map { i in
                InvestmentHolding(id: UUID(), ticker: "SYN\(i)", name: "Synthetic \(i)", kind: .stock, shareMicros: 2_000_000,
                                  purchasePriceMinorUnits: 1_000, currentPriceMinorUnits: 1_100, currencyCode: "USD", priceUpdatedAt: now)
            }
            let ledger = try timed { try LiabilityRepository(context: p.context, calendar: cal).ledger() }
            let overview = timed {
                NetWorthOverview.make(snapshots: snapshots, holdings: holdings, ledger: ledger.value, currencyCode: "USD", now: now, calendar: cal)
            }
            report("networth", size, [("ledgerSeconds", ledger.seconds), ("overviewSeconds", overview.seconds)])
            XCTAssertFalse(overview.value.isEmpty)
            XCTAssertLessThan(ledger.seconds + overview.seconds, 30)
        }
    }

    // MARK: - Statement import

    private func statementText(lines: Int) -> DocumentText {
        var rows = ["Checking Account Statement", "Statement Period 12/01/2026 - 12/31/2026", "Beginning Balance $900,000.00", "Withdrawals"]
        for i in 0..<lines {
            rows.append(String(format: "12/%02d SYNTHETIC SHOP %d %d.%02d", i % 31 + 1, i % 300, 1 + (i * 7) % 200, i % 100))
        }
        let pages = stride(from: 0, to: rows.count, by: 50).enumerated().map { index, start in
            DocumentPage(index: index, lines: Array(rows[start..<min(start + 50, rows.count)]), source: .plainText)
        }
        return DocumentText(pages: pages)
    }

    /// Parsing runs off the main actor in the app; saving (which includes matching) runs on it.
    func testStatementImportTimes() throws {
        for (size, lineCount) in [(1_000, 100), (10_000, 100), (10_000, 300), (50_000, 300)] {
            let p = try makeStore()
            let method = try fill(p.context, count: size)
            let repo = StatementRepository(context: p.context)
            let text = statementText(lines: lineCount)
            let parsed = timed { StatementImportService.preview(text: text, format: .text, defaultCurrency: "USD", calendar: cal, now: now) }
            var preview = parsed.value
            preview.kind = .bankStatement
            let saved = try timed {
                try repo.saveStatement(preview, filename: "synthetic.txt", fingerprint: "xperf", paymentMethodId: method.id,
                                       config: ReconciliationConfig(), calendar: cal, now: now)
            }
            let id = saved.value.id
            let refreshed = try timed { try repo.refreshSuggestions(statementId: id, config: ReconciliationConfig(), calendar: cal) }
            let bulk = try timed { try repo.bulkConfirmCandidates(statementId: id).count }
            report("statement lines=\(lineCount)", size, [("parseSeconds", parsed.seconds), ("saveSeconds", saved.seconds),
                                                           ("refreshSeconds", refreshed.seconds), ("bulkListSeconds", bulk.seconds)])
            XCTAssertGreaterThan(try repo.fetchLines(statementId: id).count, 0)
            XCTAssertLessThan(saved.seconds, 120)
        }
    }

    /// PERF-01: how StatementDetailView finds a line's suggestion today (a set rebuilt for every match) against
    /// one grouped dictionary. Copies the view's private lookup, so point it at the shared builder once that exists.
    func testStatementDetailLookupTimes() throws {
        for lineCount in [25, 50] {
            let p = try makeStore()
            let statementId = UUID()
            for i in 0..<lineCount {
                let line = StatementTransaction(statementId: statementId, line: ParsedStatementLine(
                    page: 1, line: i, transactionDate: date(2026, 12, i % 28 + 1), description: "SYNTHETIC SHOP \(i)", amountMinorUnits: 1_000,
                    direction: .moneyOut, kind: .purchase, isPending: false, confidence: .high), currencyCode: "USD")
                p.context.insert(line)
            }
            try p.context.save()
            let lines = try p.context.fetch(FetchDescriptor<StatementTransaction>())
            // Two candidates per line. The matches are plain values, so this is a lower bound for the view.
            let matches = lines.flatMap { [(line: $0.id, isPrimary: true), (line: $0.id, isPrimary: false)] }
            let current = timed {
                lines.filter { line in
                    matches.filter { Set(lines.map(\.id)).contains($0.line) }.first { $0.line == line.id && $0.isPrimary } != nil
                }.count
            }
            let grouped = timed {
                let ids = Set(lines.map(\.id))
                let byLine = Dictionary(grouping: matches.filter { ids.contains($0.line) }, by: \.line)
                return lines.filter { line in byLine[line.id]?.contains { $0.isPrimary } == true }.count
            }
            print("ReleasePerf statementDetail lines=\(lineCount) currentSeconds=\(String(format: "%.3f", current.seconds)) "
                  + "groupedSeconds=\(String(format: "%.4f", grouped.seconds)) (one lookup per line; the view does at least three)")
            XCTAssertEqual(current.value, grouped.value)
        }
    }

    // MARK: - Backup and restore

    /// Without receipt images: rows, encoding and encryption only. The footprint is a before/after reading, not a peak.
    func testEncryptedBackupAndRestoreTimes() async throws {
        let password = "synthetic-pass-1"
        for size in [100, 1_000, 10_000] {
            let source = try makeStore()
            try fill(source.context, count: size)
            let before = footprintMB()
            let job = try timed { try BackupService(context: source.context, storage: storage()).makeExportJob(now: now) }
            // Encoding and encryption run off the main actor, as in the app.
            let exportJob = job.value
            var started = Date()
            let file = try await Task.detached { try exportJob.makeFile(password: password) }.value
            let encryptSeconds = Date().timeIntervalSince(started)
            started = Date()
            let payload = try await Task.detached { try BackupService.decode(try BackupCrypto.decrypt(file.data, password: password)) }.value
            let decryptSeconds = Date().timeIntervalSince(started)

            let target = try makeStore()
            let restored = try timed { try BackupService(context: target.context, storage: storage()).restore(payload) }
            report("backup", size, [("collectMainSeconds", job.seconds), ("encryptSeconds", encryptSeconds), ("decryptSeconds", decryptSeconds),
                                    ("restoreMainSeconds", restored.seconds), ("fileMB", Double(file.data.count) / 1_048_576),
                                    ("footprintBeforeMB", before), ("footprintAfterMB", footprintMB())])
            XCTAssertEqual(restored.value.transactionsAdded, size)
            XCTAssertEqual(try target.context.fetchCount(FetchDescriptor<MoneyTransaction>()), size)
            XCTAssertLessThan(restored.seconds, 120)
        }
    }
}
