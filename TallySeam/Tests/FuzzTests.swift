import Foundation
import XCTest
@testable import TallySeam

/// Deterministic fuzz and property tests. Every input comes from `SeededGenerator` with fixed seeds
/// and bounded iteration counts, so a failure reproduces exactly; messages name the seed and case.
/// A trap ends the test process, so "never traps" is checked by running the input. Sums near the
/// Int64 limits saturate, and saturation depends on order, so exact sums are only checked for
/// amounts in the normal range; extreme inputs check bounds and no trap. Synthetic data only.
final class FuzzTests: XCTestCase {
    private let seeds: [UInt64] = [SeededGenerator.defaultSeed, 0x5EED_0002, 0x5EED_0003]
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private let us = Locale(identifier: "en_US")
    private var cap: Int64 { CurrencyMath.maximumMinorUnits }
    private var codes: [String] { CurrencyMath.supportedCodes + ["KWD"] }

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private var now: Date { day(2024, 6, 15) }

    // MARK: - CSV

    /// Characters for CSV fields. Tabs are left out (the writer doesn't quote them, so a tab in the
    /// first row could be detected as the delimiter), as are the byte order mark and combining
    /// characters, which would merge with the delimiter or quote before them.
    private let csvFieldCharacters: [String] = [
        "a", "b", "Z", "0", "7", " ", ",", ";", "\"", "'", "\n", "\r", "\r\n", ".", "-", "=", "+", "@", "$",
        "\u{00E9}", "\u{20AC}", "\u{00A0}", "\u{2212}", "\u{0663}", "\u{FF15}", "\u{200B}", "\u{202E}", "\u{1F600}", "\u{0000}",
    ]

    func testWrittenCSVParsesBackToTheSameRows() throws {
        for seed in seeds {
            var g = SeededGenerator(seed: seed)
            for i in 0..<150 {
                var rows: [[String]] = []
                let rowCount = g.int(in: 1...10)
                for _ in 0..<rowCount {
                    var row: [String] = []
                    let fieldCount = g.int(in: 1...6)
                    for _ in 0..<fieldCount { row.append(g.string(from: csvFieldCharacters, length: 0...12)) }
                    // The reader skips a row that is one blank field.
                    if row.count == 1, row[0].trimmingCharacters(in: .whitespaces).isEmpty { row[0] = "x" }
                    rows.append(row)
                }
                let table = try CSVParser.parse(CSVWriter.write(rows))
                XCTAssertEqual(table.rows, rows, "seed \(seed) case \(i)")
                XCTAssertEqual(table.delimiter, ",", "seed \(seed) case \(i)")
            }
        }
    }

    func testMutatedCSVNeverTrapsAndStaysWithinLimits() {
        let sample = "Date,Description,Amount,Status\r\n2024-06-01,\"Alpha, Market\",-12.50,\r\n"
            + "2024-06-02,Beta Fuel,(40.00),Pending\r\n2024-06-03,\"Quote \"\"x\"\"\",1234.56,\r\n"
        for seed in seeds {
            var g = SeededGenerator(seed: seed)
            for i in 0..<150 {
                var text = sample
                let rounds = g.int(in: 1...3)
                for _ in 0..<rounds { text = g.mutated(text) }
                let label = "seed \(seed) case \(i)"
                do {
                    let table = try CSVParser.parse(text)
                    XCTAssertFalse(table.rows.isEmpty, label)
                    XCTAssertEqual(table.rows.count, table.lineNumbers.count, label)
                    XCTAssertEqual(table.lineNumbers, table.lineNumbers.sorted(), label)
                    XCTAssertTrue(table.rows.allSatisfy { $0.count <= CSVParser.maximumColumns }, label)
                    XCTAssertTrue(CSVParser.delimiters.contains(table.delimiter), label)
                } catch {
                    XCTAssertNotNil(error as? CSVError, "\(label): \(error)")
                }
            }
            // A row of only commas: refused above the column limit, read below it.
            let commas = g.int(in: 150...400)
            let wide = String(repeating: ",", count: commas)
            if commas + 1 > CSVParser.maximumColumns {
                XCTAssertThrowsError(try CSVParser.parse(wide)) { XCTAssertEqual($0 as? CSVError, .tooManyColumns(line: 1)) }
            } else {
                XCTAssertEqual(try CSVParser.parse(wide).rows.first?.count, commas + 1)
            }
        }
    }

    /// No title contains another, so a re-import matches every row to its own record.
    private let csvTitles: [String] = ["Alpha Market", "Beta Fuel", "Gamma Cafe", "Delta Books"]
    private let optionalCSVHeaders: [String] = ["Amount", "Debit", "Credit", "Type", "Refund", "Counts In Month", "Status", "Notes"]

    private func csvCell(for header: String, _ g: inout SeededGenerator) -> String {
        switch header {
        case "Date":
            guard g.chance(90) else { return g.pick(["13/45/2024", "2024-02-30", "", "yesterday", "99999999999999999999-01-01"]) }
            let month = g.int(in: 1...12)
            let dayOfMonth = g.int(in: 1...28)
            return String(format: "2024-%02d-%02d", month, dayOfMonth)
        case "Description":
            return g.pick(csvTitles)
        case "Amount", "Debit", "Credit":
            guard g.chance(70) else { return g.pick(["", "0.00", "92233720368547758.07", "-99999999999.99", "100000000000.00", "100000000000.01"]) }
            return g.amountCell()
        case "Type":
            return g.pick(["Expense", "Income", "Transfer", "Adjustment", "expense", "POS", ""])
        case "Refund":
            return g.pick(["Yes", "", "no", "1"])
        case "Counts In Month":
            return g.pick(["", "", "2024-05", "2024-07", "2024-06", "2023-01", "99999999999999999-01", "2024-13", "0-0"])
        case "Status":
            return g.pick(["", "", "Posted", "Pending"])
        default:
            return g.string(from: csvFieldCharacters, length: 0...20)
        }
    }

    func testCSVImportPlanOnRandomFilesStaysWithinLimits() {
        let finance = FinanceCalculationService(calendar: cal)
        for seed in seeds {
            var g = SeededGenerator(seed: seed)
            for i in 0..<50 {
                let label = "seed \(seed) file \(i)"
                var available = optionalCSVHeaders
                var header = ["Date", "Description"]
                let extra = g.int(in: 1...5)
                for _ in 0..<extra {
                    let index = g.int(in: 0...(available.count - 1))
                    header.append(available.remove(at: index))
                }
                var rows = [header]
                let rowCount = g.int(in: 1...15)
                for _ in 0..<rowCount {
                    var row: [String] = []
                    for name in header { row.append(csvCell(for: name, &g)) }
                    rows.append(row)
                }
                let written = CSVWriter.write(rows)
                let mutate = g.chance(30)
                let input = mutate ? g.mutated(written) : written
                guard let table = try? CSVParser.parse(input) else {
                    XCTAssertTrue(mutate, "\(label): a written file always parses")
                    continue
                }
                let source = CSVImportSource(table: table, hasHeaderRow: CSVImportSource.looksLikeHeader(table.rows[0], calendar: cal))
                let mapping = source.suggestedMapping(calendar: cal, locale: us)
                let code = g.pick(codes)
                let options = CSVImportOptions(currencyCode: code)
                let plan = CSVTransactionImporter.plan(source: source, mapping: mapping, options: options, categories: [], existing: [],
                                                       suggester: HeuristicCategorySuggestionService(), calendar: cal, now: now)
                XCTAssertEqual(plan.rows.count, source.rows.count, label)
                let records = plan.rows.compactMap(\.record)
                for r in records {
                    XCTAssertTrue((1...cap).contains(r.amountMinorUnits), "\(label): \(r.amountMinorUnits)")
                    if let k = r.countedMonth { XCTAssertNotNil(CountedMonth.date(forKey: k, calendar: cal), "\(label): \(k)") }
                }
                let summary = finance.summary(of: records, in: DateRange(start: .distantPast, end: .distantFuture), currencyCode: code)
                XCTAssertNotEqual(summary.netCashFlowMinorUnits, Int64.min, label)

                // Importing the same file again flags every importable row, pending rows included.
                guard !mutate else { continue }
                let again = CSVTransactionImporter.plan(source: source, mapping: mapping, options: options, categories: [],
                                                        existing: plan.recordsToImport(includeDuplicates: false, includePending: true),
                                                        suggester: HeuristicCategorySuggestionService(), calendar: cal, now: now)
                for (first, second) in zip(plan.rows, again.rows) where first.record != nil {
                    if case .duplicate = second.status {} else { XCTFail("\(label): line \(first.line) not flagged on re-import") }
                }
            }
        }
    }

    // MARK: - Amounts

    func testAmountParsersNeverTrapAndStayWithinTheCap() {
        for seed in seeds {
            var g = SeededGenerator(seed: seed)
            for i in 0..<250 {
                let text = g.chance(80) ? g.amountCell() : g.hostileString(maxLength: 30)
                for code in codes {
                    if let v = CSVAmountParser.parse(text, currencyCode: code) {
                        XCTAssertTrue(CurrencyMath.isWithinLimit(v), "seed \(seed) case \(i) \(code): \(text) -> \(v)")
                    }
                    if let v = CurrencyMath.parse(text, currencyCode: code) {
                        XCTAssertTrue((0...cap).contains(v), "seed \(seed) case \(i) \(code): \(text) -> \(v)")
                    }
                }
            }
            // Plain export text and editor text read back exactly, up to the cap.
            for i in 0..<100 {
                let v: Int64 = g.chance(10) ? g.pick([0, 1, cap - 1, cap]) : g.int64(in: 0...cap)
                for code in codes {
                    let label = "seed \(seed) case \(i) \(code): \(v)"
                    XCTAssertEqual(CSVAmountParser.parse(CSVTransactionExporter.plainAmount(v, currencyCode: code), currencyCode: code), v, label)
                    if CurrencyMath.exponent(for: code) > 0 {
                        // Currencies without minor units export the magnitude only.
                        XCTAssertEqual(CSVAmountParser.parse(CSVTransactionExporter.plainAmount(-v, currencyCode: code), currencyCode: code), -v, label)
                    }
                    XCTAssertEqual(CurrencyMath.parse(TransactionDraft.editableAmount(v, currencyCode: code), currencyCode: code), v, label)
                }
            }
            // Decimal conversion: nil above the cap, exact below it.
            for i in 0..<300 {
                let amount = g.decimalAmount(maxIntegerDigits: 18, maxFractionDigits: 4)
                for code in codes {
                    let label = "seed \(seed) case \(i) \(code): \(amount)"
                    let scaled = amount * pow(Decimal(10), CurrencyMath.exponent(for: code))
                    let result = CurrencyMath.minorUnits(from: amount, currencyCode: code)
                    if let result { XCTAssertTrue(CurrencyMath.isWithinLimit(result), label) }
                    var rounded = scaled
                    var source = scaled
                    NSDecimalRound(&rounded, &source, 0, .plain)
                    if rounded == scaled, scaled.magnitude <= Decimal(cap) {
                        XCTAssertEqual(result.map { Decimal($0) }, scaled, label)
                    }
                    if rounded.magnitude > Decimal(cap) { XCTAssertNil(result, label) }
                }
            }
        }
    }

    // MARK: - Statements

    private let statementDates: [String] = ["01/05", "1/5/2024", "Jan 5", "06/14", "12/31", "02/30", "13/45", "6/1/24", "Jun 3, 2024"]
    private let statementWords: [String] = [
        "Opening balance", "Beginning balance", "New balance", "Ending balance", "Total deposits", "Purchases", "Fees charged",
        "Interest charged", "PAYMENT THANK YOU", "ZELLE FROM SYNTHETIC", "COFFEE SHOP", "Deposits and other credits",
        "Withdrawals", "Minimum payment due", "pending", "Account ending in 1234", "Statement period 05/16/2024 to 06/15/2024",
    ]
    private let craftedStatementLines: [String] = [
        String(repeating: "1,", count: 1_500) + "00",
        "01/05 " + String(repeating: "9", count: 2_000) + ".99",
        "Account ending in" + String(repeating: " ", count: 3_000) + "x",
        String(repeating: "(", count: 1_000) + "1.00",
        "Card " + String(repeating: "x", count: 1_500) + "1234",
        String(repeating: "01/05 ", count: 300),
    ]

    private func statementAmount(_ g: inout SeededGenerator) -> String {
        var number = ""
        let count = g.int(in: 1...20)
        for i in 0..<count {
            if i > 0, (count - i) % 3 == 0, g.chance(70) { number += "," }
            number += g.pick(SeededGenerator.digitCharacters)
        }
        let core = g.pick(["", "$"]) + number + "." + g.digits(2...2)
        switch g.int(in: 0...5) {
        case 0: return "-" + core
        case 1: return "(" + core + ")"
        case 2: return core + " CR"
        case 3: return core + "-"
        default: return core
        }
    }

    private func statementLine(_ g: inout SeededGenerator) -> String {
        if g.chance(10) { return g.hostileString(maxLength: 60) }
        var parts: [String] = []
        if g.chance(70) { parts.append(g.pick(statementDates)) }
        if g.chance(30) { parts.append(g.pick(statementDates)) }
        parts.append(g.pick(statementWords))
        if g.chance(85) { parts.append(statementAmount(&g)) }
        if g.chance(40) { parts.append(statementAmount(&g)) }
        return parts.joined(separator: g.pick([" ", "  ", "\t", "   "]))
    }

    private func checkStatement(_ p: StatementPreview, label: String) {
        let h = p.header
        let headerAmounts = [h.openingBalance, h.closingBalance, h.totalDeposits, h.totalWithdrawals, h.totalPaymentsAndCredits,
                             h.totalPurchases, h.totalFees, h.totalInterest, h.minimumPayment]
        for value in headerAmounts {
            if let value { XCTAssertTrue(CurrencyMath.isWithinLimit(value), "\(label): header \(value)") }
        }
        for line in p.parse.lines {
            XCTAssertTrue((0...cap).contains(line.amountMinorUnits), "\(label): line \(line.line) \(line.amountMinorUnits)")
            if let b = line.runningBalance { XCTAssertTrue(CurrencyMath.isWithinLimit(b), "\(label): balance \(b)") }
        }
        XCTAssertGreaterThanOrEqual(p.parse.totalIn, 0, label)
        XCTAssertGreaterThanOrEqual(p.parse.totalOut, 0, label)
        let lines = p.parse.lines.map {
            StatementBalanceInput.Line(amountMinorUnits: $0.amountMinorUnits, direction: $0.direction, runningBalance: $0.runningBalance,
                                       page: $0.page, line: $0.line, isPending: $0.isPending)
        }
        let input = StatementBalanceInput(isCreditCard: p.kind == .creditCardStatement, currencyCode: h.currencyCode,
                                          openingBalance: h.openingBalance, closingBalance: h.closingBalance,
                                          totalDeposits: h.totalDeposits, totalWithdrawals: h.totalWithdrawals,
                                          totalPaymentsAndCredits: h.totalPaymentsAndCredits, totalPurchases: h.totalPurchases,
                                          totalFees: h.totalFees, totalInterest: h.totalInterest, lines: lines,
                                          unreadLineCount: p.parse.issues.count)
        _ = StatementBalanceValidator.validate(input)
    }

    func testStatementParsingOnRandomTextNeverTrapsAndStaysWithinLimits() {
        for seed in seeds {
            var g = SeededGenerator(seed: seed)
            for i in 0..<20 {
                var lines: [String] = []
                let lineCount = g.int(in: 0...40)
                for _ in 0..<lineCount { lines.append(statementLine(&g)) }
                if g.chance(30) {
                    let crafted = g.pick(craftedStatementLines)
                    let at = g.int(in: 0...lines.count)
                    lines.insert(crafted, at: at)
                }
                let label = "seed \(seed) document \(i)"
                let currency = g.pick(["USD", "EUR", "JPY", "KWD"])
                let text = DocumentText(pages: [DocumentPage(index: 0, lines: lines, source: .plainText)])
                let start = Date()
                let preview = StatementImportService.preview(text: text, format: .text, defaultCurrency: currency, calendar: cal, now: now)
                checkStatement(preview, label: label)
                for kind in [FinancialDocumentKind.bankStatement, .creditCardStatement] {
                    var changed = preview
                    changed.kind = kind
                    checkStatement(StatementImportService.reparse(changed, calendar: cal, now: now), label: "\(label) \(kind)")
                }
                XCTAssertLessThan(Date().timeIntervalSince(start), 5, "\(label) took too long")
            }
        }
    }

    // MARK: - Receipts

    private let receiptLabels: [String] = [
        "TOTAL", "SUBTOTAL", "TAX", "Sales tax 8%", "TIP", "DISCOUNT", "CHANGE", "CASH", "VISA", "Grand total", "Amount due",
        "You saved", "Milk", "CORNER MARKET", "2024-06-14", "Jun 14, 2024", "14/06/2024", "Tel 555", "",
    ]

    private func receiptAmount(_ g: inout SeededGenerator) -> String {
        switch g.int(in: 0...4) {
        case 0:
            return g.digits(1...25) + "." + g.digits(2...2)
        case 1:
            var number = g.digits(1...3)
            let groups = g.int(in: 0...6)
            for _ in 0..<groups { number += g.pick([".", ","]) + g.digits(3...3) }
            return number + g.pick([",", "."]) + g.digits(2...2)
        case 2:
            return g.pick(["8%", "12,34", "0.00", "99,999,999,999.99", "100,000,000,000.00", "92233720368547758.07", "1.234,56"])
        default:
            return g.digits(1...8) + "." + g.digits(2...2)
        }
    }

    private func receiptLine(_ g: inout SeededGenerator) -> String {
        if g.chance(10) { return g.hostileString(maxLength: 40) }
        var parts = [g.pick(receiptLabels)]
        if g.chance(75) { parts.append(receiptAmount(&g)) }
        if g.chance(15) { parts.append(receiptAmount(&g)) }
        return parts.joined(separator: g.pick([" ", "  ", "\t", " $"]))
    }

    func testReceiptParserOnRandomTextNeverTrapsAndStaysWithinLimits() {
        let parser = ReceiptParserService(calendar: cal, referenceDate: now)
        for seed in seeds {
            var g = SeededGenerator(seed: seed)
            for i in 0..<30 {
                var lines: [String] = []
                let lineCount = g.int(in: 0...12)
                for _ in 0..<lineCount { lines.append(receiptLine(&g)) }
                let code = g.pick(codes)
                let label = "seed \(seed) receipt \(i)"
                let results = [parser.parse(lines: lines, defaultCurrency: code),
                               parser.parse(text: lines.joined(separator: g.pick(["\n", "\r\n", "\u{2028}"])), defaultCurrency: code)]
                for receipt in results {
                    for c in receipt.candidates {
                        XCTAssertTrue((0...cap).contains(c.minorUnits), "\(label): \(c.kind) \(c.minorUnits)")
                    }
                    if let s = receipt.subtotalMinorUnits { XCTAssertTrue((0...cap).contains(s), "\(label): subtotal \(s)") }
                    if let t = receipt.taxMinorUnits { XCTAssertGreaterThanOrEqual(t, 0, label) }
                    if let d = receipt.discountMinorUnits { XCTAssertGreaterThanOrEqual(d, 0, label) }
                    if let total = receipt.total?.value { XCTAssertGreaterThanOrEqual(total, 0, label) }
                }
            }
        }
    }

    // MARK: - Backups

    private func samplePayload(_ g: inout SeededGenerator) -> BackupPayload {
        let date = Date(timeIntervalSinceReferenceDate: 740_000_000)
        var p = BackupPayload(exportedAt: date)
        let categoryId = g.uuid()
        p.categories = [.init(id: categoryId, name: "Groceries", symbol: "cart", colorIdentifier: "green", kind: .expense,
                              isSystemCategory: false, displayOrder: 0)]
        let count = g.int(in: 1...5)
        for _ in 0..<count {
            let id = g.uuid()
            let when = Date(timeIntervalSinceReferenceDate: TimeInterval(g.int(in: 700_000_000...760_000_000)))
            let amount = g.int64(in: 0...cap)
            let currency = g.pick(codes)
            let merchant: String? = g.chance(50) ? g.hostileString(maxLength: 20) : nil
            let title = g.hostileString(maxLength: 30)
            let notes: String? = g.chance(50) ? g.hostileString(maxLength: 40) : nil
            let type = g.pick(TransactionType.allCases)
            let category: UUID? = g.chance(50) ? categoryId : nil
            let refund = g.chance(20)
            p.transactions.append(TransactionRecord(id: id, transactionDate: when, createdAt: when, updatedAt: when, amountMinorUnits: amount,
                                                    currencyCode: currency, merchant: merchant, title: title, notes: notes,
                                                    transactionType: type, categoryId: category, isRefund: refund))
        }
        p.bills = [.init(id: g.uuid(), title: "Phone", expectedAmountMinorUnits: g.int64(in: 1...cap), currencyCode: "USD",
                         recurrence: RecurrenceRule.monthly.rawValue, nextDueDate: date, isActive: true)]
        p.budgets = [.init(id: g.uuid(), categoryId: categoryId, amountMinorUnits: g.int64(in: 1...cap), currencyCode: "USD",
                           effectiveStartMonth: date, isActive: true)]
        return p
    }

    /// Decoding either fails with a backup error, or gives a payload whose validation fails or
    /// leaves every amount within the limits.
    private func checkDecode(_ data: Data, label: String) {
        let payload: BackupPayload
        do { payload = try BackupService.decode(data) } catch {
            XCTAssertNotNil(error as? BackupError, "\(label): \(error)")
            return
        }
        do { try payload.validate() } catch {
            XCTAssertNotNil(error as? BackupError, "\(label): \(error)")
            return
        }
        let maximum = cap
        XCTAssertTrue(payload.transactions.allSatisfy { (0...maximum).contains($0.amountMinorUnits) }, label)
        XCTAssertTrue(payload.bills.allSatisfy { (1...maximum).contains($0.expectedAmountMinorUnits ?? 1) }, label)
        XCTAssertTrue(payload.budgets.allSatisfy { (1...maximum).contains($0.amountMinorUnits) }, label)
    }

    /// `json` with the number after every `key` replaced by `value`.
    private func replacingNumbers(after key: String, with value: String, in json: String) -> String {
        var result = ""
        var rest = Substring(json)
        while let r = rest.range(of: key) {
            result.append(contentsOf: rest[..<r.upperBound])
            let after = rest[r.upperBound...]
            let end = after.firstIndex { !"-+.0123456789eE".contains($0) } ?? after.endIndex
            result.append(value)
            rest = after[end...]
        }
        result.append(contentsOf: rest)
        return result
    }

    func testBackupPayloadDecodeRejectsRandomAndDamagedData() throws {
        for seed in seeds {
            var g = SeededGenerator(seed: seed)
            for i in 0..<10 {
                let label = "seed \(seed) payload \(i)"
                let payload = samplePayload(&g)
                XCTAssertNoThrow(try payload.validate(), label)
                let encoded = try BackupService.encode(payload)
                XCTAssertEqual(try BackupService.decode(encoded), payload, label)

                for j in 0..<30 {
                    checkDecode(g.mutatedBytes(encoded), label: "\(label) mutation \(j)")
                }
                for j in 0..<5 {
                    let random = g.bytes(0...300)
                    XCTAssertThrowsError(try BackupService.decode(random), "\(label) random \(j)") {
                        XCTAssertNotNil($0 as? BackupError)
                    }
                }
                // Amounts out of range or of the wrong kind are never accepted.
                let json = String(decoding: encoded, as: UTF8.self)
                let replacements: [String] = ["9223372036854775807", "-9223372036854775808", "9223372036854775808", "1e300", "1.5", "null",
                                    "\"x\"", "-1", "\(cap + 1)"]
                for value in replacements {
                    let changed = replacingNumbers(after: "\"amountMinorUnits\":", with: value, in: json)
                    XCTAssertNotEqual(changed, json, label)
                    do {
                        let decoded = try BackupService.decode(Data(changed.utf8))
                        XCTAssertThrowsError(try decoded.validate(), "\(label) \(value)")
                    } catch {
                        XCTAssertEqual(error as? BackupError, .invalidContents, "\(label) \(value)")
                    }
                }
            }
        }
    }

    func testBackupFilesRejectRandomAndDamagedBytes() throws {
        var g = SeededGenerator()
        let password = "synthetic-pass"
        // Random bytes, with or without the file's magic, are refused before any key derivation.
        for i in 0..<200 {
            var file = g.bytes(0...256)
            if g.chance(30) { file = BackupCrypto.binaryMagic + file }
            XCTAssertThrowsError(try BackupCrypto.decrypt(file, password: password), "random \(i)") {
                XCTAssertEqual($0 as? BackupError, .notABackup, "random \(i)")
            }
        }

        // The smallest allowed iteration count keeps the key derivations below cheap.
        let plaintext = Data("{\"synthetic\":true}".utf8)
        let file = try BackupCrypto.encrypt(plaintext, password: password, iterations: BackupCrypto.allowedIterations.lowerBound)
        XCTAssertEqual(try BackupCrypto.decrypt(file, password: password), plaintext)
        let bytes = [UInt8](file)
        let magicCount = BackupCrypto.binaryMagic.count
        guard let newline = bytes[magicCount...].firstIndex(of: 0x0A) else { return XCTFail("no header line") }

        // Header damage is found before the key derivation. The iteration count and salt are left
        // alone: changing them is still refused, but only after a (possibly much slower) derivation.
        let headerText = String(decoding: bytes[magicCount..<newline], as: UTF8.self)
        var slow = Set<Int>()
        for key in ["\"iterations\":", "\"salt\":"] {
            guard let r = headerText.range(of: key) else { return XCTFail("no \(key) in the header") }
            let start = headerText.distance(from: headerText.startIndex, to: r.upperBound)
            let length = headerText[r.upperBound...].prefix { $0 != "," && $0 != "}" }.count
            for offset in start..<(start + length) { slow.insert(magicCount + offset) }
        }
        var flipped = 0
        while flipped < 60 {
            let index = g.int(in: 0...newline)
            if slow.contains(index) { continue }
            var damaged = bytes
            damaged[index] ^= UInt8(1) << UInt8(g.int(in: 0...7))
            XCTAssertThrowsError(try BackupCrypto.decrypt(Data(damaged), password: password), "header byte \(index)") {
                let e = $0 as? BackupError
                XCTAssertTrue(e == .notABackup || e == .unsupportedVersion, "header byte \(index): \(String(describing: e))")
            }
            flipped += 1
        }

        // A file cut short is refused; with fewer sealed bytes than a nonce and tag, without a derivation.
        for _ in 0..<6 {
            let length = g.int(in: 0...(newline + 28))
            XCTAssertThrowsError(try BackupCrypto.decrypt(Data(bytes.prefix(length)), password: password), "length \(length)") {
                let e = $0 as? BackupError
                XCTAssertTrue(e == .notABackup || e == .wrongPasswordOrDamaged, "length \(length): \(String(describing: e))")
            }
        }

        // Damage to the sealed bytes fails authentication. Each case runs one key derivation.
        for _ in 0..<3 {
            var damaged = bytes
            let index = g.int(in: (newline + 1)...(bytes.count - 1))
            damaged[index] ^= UInt8(1) << UInt8(g.int(in: 0...7))
            XCTAssertThrowsError(try BackupCrypto.decrypt(Data(damaged), password: password), "sealed byte \(index)") {
                XCTAssertEqual($0 as? BackupError, .wrongPasswordOrDamaged, "sealed byte \(index)")
            }
        }
    }

    // MARK: - Money helpers

    func testClampedHelpersMatchDecimalArithmetic() {
        let top = Decimal(Int64.max)
        let limit = Decimal(cap)
        func clamped(_ d: Decimal) -> Decimal { min(max(d, -top), top) }
        for seed in seeds {
            var g = SeededGenerator(seed: seed)
            for i in 0..<1_500 {
                let a = g.int64NearLimits()
                let b = g.int64NearLimits()
                let da = Decimal(a), db = Decimal(b)
                let label = "seed \(seed) case \(i): \(a), \(b)"
                XCTAssertEqual(Decimal(a.addingClamped(b)), clamped(da + db), label)
                XCTAssertEqual(Decimal(a.subtractingClamped(b)), clamped(da - db), label)
                XCTAssertEqual(Decimal(a.multipliedClamped(by: b)), clamped(da * db), label)
                XCTAssertEqual(Decimal(a.magnitudeClamped), min(da.magnitude, top), label)
                XCTAssertEqual(CurrencyMath.isWithinLimit(a), da.magnitude <= limit, label)
                XCTAssertEqual(Decimal(CurrencyMath.clampedAmount(a)), min(max(da, 0), limit), label)
            }
            for i in 0..<300 {
                let nearLimits = g.bool()
                var values: [Int64] = []
                let count = g.int(in: 0...20)
                for _ in 0..<count { values.append(nearLimits ? g.int64NearLimits() : g.int64(in: -cap...cap)) }
                let sum = values.clampedSum()
                let label = "seed \(seed) sum \(i): \(values)"
                XCTAssertNotEqual(sum, Int64.min, label)
                var exact = Decimal(0)
                var stayedInRange = true
                for v in values {
                    exact += Decimal(v)
                    if exact.magnitude > top { stayedInRange = false }
                }
                if stayedInRange { XCTAssertEqual(Decimal(sum), exact, label) }
                // Twenty amounts within the cap can never reach the Int64 limits.
                if !nearLimits { XCTAssertTrue(stayedInRange, label) }
            }
        }
    }

    // MARK: - Splits

    func testEqualSharesAlwaysAddUpToTheTotal() {
        for seed in seeds {
            var g = SeededGenerator(seed: seed)
            for i in 0..<400 {
                let total: Int64 = g.chance(10) ? g.pick([0, 1, 2, cap - 1, cap]) : g.int64(in: 0...cap)
                let count = g.int(in: 1...60)
                let label = "seed \(seed) case \(i): \(total) by \(count)"
                let shares = SplitMath.equalShares(total: total, count: count)
                XCTAssertEqual(shares.count, count, label)
                XCTAssertEqual(shares.reduce(0, +), total, label)
                XCTAssertLessThanOrEqual((shares.max() ?? 0) - (shares.min() ?? 0), 1, label)
                XCTAssertTrue(shares.allSatisfy { $0 >= 0 }, label)
                XCTAssertEqual(shares, shares.sorted(by: >), "leftover cents go to the first people; \(label)")
                XCTAssertTrue(SplitMath.sharesFit(shares, within: total), label)
                guard let mine = shares.first else { continue }
                let others = Array(shares.dropFirst())
                XCTAssertEqual(SplitMath.myShare(amount: total, others: others), mine, label)

                let expense = TransactionRecord(id: g.uuid(), transactionDate: now, createdAt: now, updatedAt: now, amountMinorUnits: total,
                                                currencyCode: "USD", title: "Shared dinner", transactionType: .expense)
                var people: [UUID] = []
                for _ in others { people.append(g.uuid()) }
                let splits = zip(people, others).map { SplitShare(transactionId: expense.id, personId: $0.0, shareMinorUnits: $0.1) }
                let personal = SplitMath.personalRecords([expense], splits: splits, ledger: [])
                if mine > 0 || splits.isEmpty {
                    XCTAssertEqual(personal.map(\.amountMinorUnits), [mine], label)
                } else {
                    XCTAssertTrue(personal.isEmpty, "a record that ends at zero is dropped; \(label)")
                }
                let balances = SplitMath.balances(splits: splits, ledger: [], transactions: [expense], currencyCode: "USD")
                for (person, share) in zip(people, others) { XCTAssertEqual(balances[person] ?? 0, share, label) }
            }
            XCTAssertEqual(SplitMath.equalShares(total: 100, count: 0), [])
            XCTAssertEqual(SplitMath.equalShares(total: -1, count: 3), [])

            // Stored shares near the limits never trap.
            for i in 0..<300 {
                let amount = g.int64NearLimits()
                var others: [Int64] = []
                let count = g.int(in: 0...6)
                for _ in 0..<count { others.append(g.int64NearLimits()) }
                let label = "seed \(seed) extreme \(i): \(amount), \(others)"
                let mine = SplitMath.myShare(amount: amount, others: others)
                XCTAssertGreaterThanOrEqual(mine, 0, label)
                _ = SplitMath.sharesFit(others, within: amount)
                let expense = TransactionRecord(id: g.uuid(), transactionDate: now, createdAt: now, updatedAt: now,
                                                amountMinorUnits: max(0, amount), currencyCode: "USD", title: "Shared", transactionType: .expense)
                let person = g.uuid()
                let splits = others.map { SplitShare(transactionId: expense.id, personId: person, shareMinorUnits: $0) }
                let ledger = others.map {
                    SplitLedgerValue(id: UUID(), personId: person, kind: .iPaidThem, amountMinorUnits: $0, currencyCode: "USD",
                                     linkedTransactionId: expense.id)
                }
                for r in SplitMath.personalRecords([expense], splits: splits, ledger: ledger) {
                    XCTAssertGreaterThanOrEqual(r.amountMinorUnits, 0, label)
                }
                for (_, balance) in SplitMath.balances(splits: splits, ledger: ledger, transactions: [expense], currencyCode: "USD") {
                    XCTAssertNotEqual(balance, Int64.min, label)
                }
            }
        }
    }

    // MARK: - Reports and budgets

    private func randomRecord(_ g: inout SeededGenerator, categories: [UUID], methods: [UUID], extreme: Bool) -> TransactionRecord {
        let dayOffset = g.int(in: 0...425)
        let hour = g.int(in: 0...23)
        let date = cal.date(byAdding: DateComponents(day: dayOffset, hour: hour), to: day(2024, 1, 1, hour: 0))!
        let amount: Int64 = extreme ? max(0, g.int64NearLimits()) : g.int64(in: 1...1_000_000)
        let type = g.pick([TransactionType.expense, .expense, .expense, .income, .transfer, .adjustment])
        let currency = g.pick(["USD", "USD", "USD", "EUR"])
        let category: UUID? = g.chance(80) ? g.pick(categories) : nil
        let method: UUID? = g.chance(70) ? g.pick(methods) : nil
        let refund = g.chance(20)
        let offset = g.pick([0, 0, 0, -1, 1])
        let counted = CountedMonth.key(offset: offset, from: date, calendar: cal)
        return TransactionRecord(id: g.uuid(), transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: amount,
                                 currencyCode: currency, title: g.pick(["Alpha", "Beta", "Gamma"]), transactionType: type,
                                 categoryId: category, paymentMethodId: method, isRefund: refund, countedMonth: counted)
    }

    func testReportAndBudgetTotalsEqualTheSumOfTheirParts() {
        let finance = FinanceCalculationService(calendar: cal)
        let budgetService = BudgetCalculationService(finance: finance)
        let effective = day(2023, 12, 1)
        for seed in seeds {
            var g = SeededGenerator(seed: seed)
            var categories: [UUID] = []
            for _ in 0..<4 { categories.append(g.uuid()) }
            var methods: [UUID] = []
            for _ in 0..<3 { methods.append(g.uuid()) }
            var budgets = [BudgetRecord(categoryId: nil, amountMinorUnits: 500_000, effectiveStartMonth: effective)]
            for c in categories { budgets.append(BudgetRecord(categoryId: c, amountMinorUnits: 100_000, effectiveStartMonth: effective)) }

            for round in 0..<6 {
                var records: [TransactionRecord] = []
                let count = g.int(in: 0...250)
                for _ in 0..<count { records.append(randomRecord(&g, categories: categories, methods: methods, extreme: false)) }
                let month = cal.monthRange(containing: day(2024, g.int(in: 1...12), 15))
                let wide = DateRange(start: day(2024, 1, 1, hour: 0), end: day(2025, 3, 1, hour: 0))
                for range in [month, wide] {
                    let label = "seed \(seed) round \(round) \(range.start)"
                    var expense: Int64 = 0, income: Int64 = 0
                    var byCategory: [UUID?: Int64] = [:]
                    for r in records where r.currencyCode == "USD" && range.contains(r.reportingDate(in: cal)) {
                        let signed = r.isRefund ? -r.amountMinorUnits : r.amountMinorUnits
                        switch r.transactionType {
                        case .expense:
                            expense += signed
                            byCategory[r.categoryId, default: 0] += signed
                        case .income:
                            income += signed
                        case .transfer, .adjustment:
                            break
                        }
                    }
                    let summary = finance.summary(of: records, in: range, currencyCode: "USD")
                    XCTAssertEqual(summary.expenseMinorUnits, expense, label)
                    XCTAssertEqual(summary.incomeMinorUnits, income, label)
                    XCTAssertEqual(summary.netCashFlowMinorUnits, income - expense, label)

                    var categoryTotals: [UUID?: Int64] = [:]
                    for (key, value) in finance.expensesByCategoryIncludingNegative(records, in: range, currencyCode: "USD") {
                        categoryTotals[key] = value
                    }
                    XCTAssertEqual(categoryTotals, byCategory, label)
                    let positive = byCategory.values.filter { $0 > 0 }.reduce(0, +)
                    XCTAssertEqual(finance.expensesByCategory(records, in: range, currencyCode: "USD").map(\.minorUnits).reduce(0, +), positive, label)
                    XCTAssertEqual(finance.dailyExpenses(records, in: range, currencyCode: "USD").map(\.minorUnits).reduce(0, +), expense, label)
                    let flows = finance.monthlyFlows(records, in: range, currencyCode: "USD")
                    XCTAssertEqual(flows.map(\.expenseMinorUnits).reduce(0, +), expense, label)
                    XCTAssertEqual(flows.map(\.incomeMinorUnits).reduce(0, +), income, label)

                    guard range == month else { continue }
                    let progress = budgetService.progress(budgets: budgets, records: records, month: month.start)
                    XCTAssertEqual(progress.count, budgets.count, label)
                    for p in progress {
                        let expected = p.budget.categoryId.map { byCategory[$0] ?? 0 } ?? expense
                        XCTAssertEqual(p.spentMinorUnits, expected, label)
                    }
                }

                // Amounts at the Int64 limits: no trap, and no result reaches Int64.min.
                var extreme: [TransactionRecord] = []
                let extremeCount = g.int(in: 1...60)
                for _ in 0..<extremeCount { extreme.append(randomRecord(&g, categories: categories, methods: methods, extreme: true)) }
                for range in [month, wide] {
                    let label = "seed \(seed) round \(round) extreme \(range.start)"
                    let s = finance.summary(of: extreme, in: range, currencyCode: "USD")
                    for v in [s.incomeMinorUnits, s.expenseMinorUnits, s.netCashFlowMinorUnits] { XCTAssertNotEqual(v, Int64.min, label) }
                    _ = finance.expensesByCategory(extreme, in: range, currencyCode: "USD")
                    _ = finance.expensesByPaymentMethod(extreme, in: range, currencyCode: "USD")
                    _ = finance.topMerchants(extreme, in: range, currencyCode: "USD")
                    _ = finance.dailyExpenses(extreme, in: range, currencyCode: "USD")
                    for flow in finance.monthlyFlows(extreme, in: range, currencyCode: "USD") { XCTAssertNotEqual(flow.netMinorUnits, Int64.min, label) }
                    _ = finance.monthOverMonth(extreme, month: range.start, currencyCode: "USD").expenseChange
                }
                for p in budgetService.progress(budgets: budgets, records: extreme, month: month.start) {
                    XCTAssertNotEqual(p.remainingMinorUnits, Int64.min)
                    XCTAssertTrue(p.fraction.isFinite)
                    _ = p.percentUsed
                    _ = p.status
                }
            }
        }
    }

    // MARK: - Formatting

    func testCurrencyFormattingNeverTraps() {
        var g = SeededGenerator()
        var values = SeededGenerator.limitValues + [100, -100, 123_456_789]
        for _ in 0..<15 { values.append(g.int64NearLimits()) }
        let locales = ["en_US", "de_DE", "ja_JP", "hi_IN", "ar_SA"].map { Locale(identifier: $0) }
        for code in codes {
            for v in values {
                XCTAssertTrue(CurrencyMath.plotValue(v, currencyCode: code).isFinite, "\(code) \(v)")
                XCTAssertFalse(CSVTransactionExporter.plainAmount(v, currencyCode: code).isEmpty, "\(code) \(v)")
                XCTAssertFalse(TransactionDraft.editableAmount(v, currencyCode: code).isEmpty, "\(code) \(v)")
                for locale in locales {
                    XCTAssertFalse(CurrencyMath.format(v, currencyCode: code, locale: locale).isEmpty, "\(code) \(v) \(locale.identifier)")
                }
            }
        }
        XCTAssertEqual(CSVTransactionExporter.plainAmount(.min, currencyCode: "USD"), "-92233720368547758.08")
        XCTAssertEqual(CSVTransactionExporter.plainAmount(cap, currencyCode: "USD"), "100000000000.00")
        XCTAssertEqual(CSVTransactionExporter.plainAmount(-cap, currencyCode: "KWD"), "-10000000000.000")
    }
}
