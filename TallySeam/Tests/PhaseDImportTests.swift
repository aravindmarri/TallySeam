import Foundation
import CoreGraphics
import UIKit
import XCTest
@testable import TallySeam

/// Phase D: untrusted import input (statements, CSV, PDF, images) and duplicate prevention.
/// Every input is synthetic and crafted in code.
final class PhaseDImportTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()
    private let us = Locale(identifier: "en_US")
    /// Above `CurrencyMath.maximumMinorUnits` and above Int64 once in minor units.
    private let oversized = "92233720368547758.07"

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private func preview(_ lines: [String]) -> StatementPreview {
        StatementImportService.preview(text: DocumentText(pages: [DocumentPage(index: 0, lines: lines, source: .plainText)]),
                                       format: .text, defaultCurrency: "USD", calendar: cal, now: day(2026, 1, 20))
    }

    private func plan(_ csv: String, existing: [TransactionRecord] = [], mapping: CSVColumnMapping? = nil) throws -> CSVImportPlan {
        let s = CSVImportSource(table: try CSVParser.parse(csv), hasHeaderRow: true)
        return CSVTransactionImporter.plan(source: s, mapping: mapping ?? s.suggestedMapping(calendar: cal, locale: us),
                                           options: CSVImportOptions(currencyCode: "USD"), categories: [], existing: existing,
                                           suggester: HeuristicCategorySuggestionService(), calendar: cal)
    }

    private func elapsed(_ work: () throws -> Void) rethrows -> TimeInterval {
        let start = Date()
        try work()
        return Date().timeIntervalSince(start)
    }

    // MARK: H04: oversized amounts

    func testOversizedStatementAmountsBecomeIssues() {
        let p = preview([
            "Beginning balance 0.00",
            "01/02 ALPHA \(oversized)",
            "01/03 BETA \(oversized) 1.00",
            "01/04 GAMMA",
            oversized,
            "01/05 COFFEE 4.50",
        ]).parse
        XCTAssertEqual(p.issues.map(\.reason), Array(repeating: "The amount is too large", count: 3))
        XCTAssertEqual(p.issues.map(\.line), [2, 3, 4])
        XCTAssertEqual(p.lines.map(\.amountMinorUnits), [450], "no other amount on those lines is taken instead")
        XCTAssertTrue(p.lines.allSatisfy { CurrencyMath.isWithinLimit($0.amountMinorUnits) })
        XCTAssertTrue(MoneyText.containsOversizedAmount(in: "01/02 ALPHA \(oversized)"))
        XCTAssertFalse(MoneyText.containsOversizedAmount(in: "01/02 ALPHA 99,999,999,999.99"), "the largest storable amount is fine")
    }

    func testOversizedCSVAmountIsInvalid() throws {
        XCTAssertNil(CSVAmountParser.parse(oversized, currencyCode: "USD"))
        let p = try plan("Date,Description,Amount\n2026-01-05,Huge,-\(oversized)\n2026-01-05,Tea,-3.00")
        XCTAssertEqual(p.rows[0].status, .invalid("Can't read the amount \"-\(oversized)\""))
        XCTAssertEqual(p.rows[1].status, .new)
    }

    func testBalanceValidatorReportsOverflowInsteadOfTrapping() {
        func line(_ amount: Int64, _ direction: StatementDirection, balance: Int64? = nil, _ n: Int) -> StatementBalanceInput.Line {
            StatementBalanceInput.Line(amountMinorUnits: amount, direction: direction, runningBalance: balance, page: 1, line: n, isPending: false)
        }
        func input(card: Bool, opening: Int64?, closing: Int64?, purchases: Int64? = nil, credits: Int64? = nil,
                   deposits: Int64? = nil, withdrawals: Int64? = nil, lines: [StatementBalanceInput.Line]) -> StatementBalanceInput {
            StatementBalanceInput(isCreditCard: card, currencyCode: "USD", openingBalance: opening, closingBalance: closing,
                                  totalDeposits: deposits, totalWithdrawals: withdrawals, totalPaymentsAndCredits: credits,
                                  totalPurchases: purchases, totalFees: nil, totalInterest: nil, lines: lines, unreadLineCount: 0)
        }
        let tooLarge = BalanceCheckResult.notAvailable(StatementBalanceValidator.tooLargeMessage)

        let bank = StatementBalanceValidator.validate(input(card: false, opening: .max, closing: 0, deposits: .min, withdrawals: .max,
                                                            lines: [line(100, .moneyIn, balance: 5, 1), line(.max, .moneyIn, 2)]))
        XCTAssertEqual(bank.checks.first { $0.id == "lines" }?.result, tooLarge)
        XCTAssertEqual(bank.checks.first { $0.id == "summary" }?.result, tooLarge)
        XCTAssertNotEqual(bank.verdict, .verified)

        let card = StatementBalanceValidator.validate(input(card: true, opening: .max, closing: .min, purchases: .min, credits: .min,
                                                            lines: [line(.max, .moneyOut, 1), line(.max, .moneyOut, 2)]))
        XCTAssertTrue(card.checks.allSatisfy { $0.result == tooLarge || !$0.result.isBalanced })
        XCTAssertNotEqual(card.verdict, .verified)

        // The difference itself overflows.
        let diff = StatementBalanceValidator.validate(input(card: false, opening: .max, closing: .min, lines: []))
        XCTAssertEqual(diff.checks.first { $0.id == "lines" }?.result, tooLarge)

        XCTAssertEqual(StatementBalanceValidator.runningBalanceBreaks([line(100, .moneyIn, balance: 5, 1), line(1, .moneyOut, balance: 4, 2)],
                                                                      opening: .max), [])
    }

    func testSpendingCoveragePercentWithHugeAmounts() {
        XCTAssertEqual(SpendingCoverage(verifiedMinorUnits: .max, unverifiedMinorUnits: .max, verifiedCount: 1, unverifiedCount: 1).percentVerified, 100)
        XCTAssertEqual(SpendingCoverage(verifiedMinorUnits: .max, unverifiedMinorUnits: 0, verifiedCount: 1, unverifiedCount: 0).percentVerified, 100)
        XCTAssertEqual(SpendingCoverage(verifiedMinorUnits: 1, unverifiedMinorUnits: .max - 1, verifiedCount: 1, unverifiedCount: 1).percentVerified, 0)
        XCTAssertEqual(SpendingCoverage(verifiedMinorUnits: 9_000, unverifiedMinorUnits: 5_000, verifiedCount: 1, unverifiedCount: 1).percentVerified, 64)
    }

    // MARK: NEW-STMT-1: running-balance work budget

    func testRunningBalanceSolverHasAWorkBudget() {
        // 40 groups of 16 unsigned lines, each closed by a balance that only "all money in" explains.
        var lines: [ParsedStatementLine] = []
        var balance: Int64 = 0
        for g in 0..<40 {
            for k in 0..<16 {
                let last = k == 15
                if last { balance += 1_600 }
                lines.append(ParsedStatementLine(page: 1, line: g * 16 + k + 1, transactionDate: day(2026, 1, 2), description: "SHOP",
                                                 amountMinorUnits: 100, direction: .moneyOut, runningBalance: last ? balance : nil,
                                                 kind: .withdrawal, isPending: false, confidence: .low))
            }
        }
        let seconds = elapsed { StatementLineParser.applyRunningBalances(&lines, openingBalance: 0) }
        XCTAssertLessThan(seconds, 30, "the solver stops at its budget instead of trying 2^16 combinations per group forever")
        let solvedGroups = StatementLineParser.runningBalanceBudget / (1 << 16)
        XCTAssertEqual(solvedGroups, 16)
        XCTAssertTrue(lines.prefix(solvedGroups * 16).allSatisfy { $0.direction == .moneyIn && $0.confidence == .high })
        XCTAssertTrue(lines.dropFirst(solvedGroups * 16).allSatisfy { $0.direction == .moneyOut && $0.confidence == .low },
                      "groups past the budget keep what was read")
    }

    func testRunningBalanceDeltaOverflowIsSkipped() {
        var lines = [
            ParsedStatementLine(page: 1, line: 1, transactionDate: day(2026, 1, 2), description: "A", amountMinorUnits: 100,
                                direction: .moneyOut, runningBalance: .min, kind: .withdrawal, isPending: false, confidence: .low),
            ParsedStatementLine(page: 1, line: 2, transactionDate: day(2026, 1, 3), description: "B", amountMinorUnits: .max,
                                direction: .moneyOut, runningBalance: .max, kind: .withdrawal, isPending: false, confidence: .low),
        ]
        StatementLineParser.applyRunningBalances(&lines, openingBalance: .max)
        XCTAssertEqual(lines.map(\.confidence), [.low, .low])
    }

    // MARK: NEW-STMT-2: last-four regex backtracking

    func testLastFourIsLinearOnCraftedText() {
        let crafted = [
            // Under `maximumHeaderLineLength`, so the regexes run on them.
            "Card ending" + String(repeating: " ", count: 980) + "x",
            "Account" + String(repeating: " ", count: 980) + "x",
            "ending" + String(repeating: " -", count: 495) + "x",
            "Card ending" + String(repeating: " ", count: 50_000) + "x",
        ]
        var result: String? = "unset"
        let seconds = elapsed { result = StatementHeaderExtractor.lastFour(in: crafted) }
        XCTAssertNil(result)
        XCTAssertLessThan(seconds, 5)

        XCTAssertEqual(StatementHeaderExtractor.lastFour(in: ["Card ending in 1234"]), "1234")
        XCTAssertEqual(StatementHeaderExtractor.lastFour(in: ["Account ending in: XXXX-5678"]), "5678")
        XCTAssertEqual(StatementHeaderExtractor.lastFour(in: ["Quicksilver ends 4321"]), "4321")
        XCTAssertEqual(StatementHeaderExtractor.lastFour(in: ["Account number: 1234 5678 9012 3456"]), "3456")
        XCTAssertEqual(StatementHeaderExtractor.lastFour(in: ["Acct # 98765"]), "8765")
        XCTAssertEqual(StatementHeaderExtractor.lastFour(in: ["Card number **** **** **** 2468"]), "2468")
    }

    // MARK: M04: CSV column and field limits

    func testCSVRowWithTooManyColumnsIsRejected() {
        let row = String(repeating: ",", count: 100_000) + "\n"
        XCTAssertThrowsError(try CSVParser.parse(row)) { XCTAssertEqual($0 as? CSVError, .tooManyColumns(line: 1)) }
        let wide = (0..<(CSVParser.maximumColumns + 1)).map { "c\($0)" }.joined(separator: ",")
        XCTAssertThrowsError(try CSVParser.parse("a,b\n1,2\n" + wide)) { XCTAssertEqual($0 as? CSVError, .tooManyColumns(line: 3)) }
        let fits = (0..<CSVParser.maximumColumns).map { "c\($0)" }.joined(separator: ",")
        XCTAssertEqual(try CSVParser.parse(fits).rows.first?.count, CSVParser.maximumColumns)
    }

    func testCSVFieldTooLongIsRejected() {
        let long = "a," + String(repeating: "x", count: CSVParser.maximumFieldLength + 1)
        XCTAssertThrowsError(try CSVParser.parse(long)) { XCTAssertEqual($0 as? CSVError, .fieldTooLong(line: 1)) }
        let quoted = "a,\"" + String(repeating: "y", count: CSVParser.maximumFieldLength + 1) + "\""
        XCTAssertThrowsError(try CSVParser.parse(quoted)) { XCTAssertEqual($0 as? CSVError, .fieldTooLong(line: 1)) }
        let fits = "a," + String(repeating: "x", count: CSVParser.maximumFieldLength)
        XCTAssertEqual(try CSVParser.parse(fits).rows.first?.last?.count, CSVParser.maximumFieldLength)
    }

    func testShortCSVRowsAreNotPadded() throws {
        let s = CSVImportSource(table: try CSVParser.parse("Date\n2026-01-05,Tea,-3.00,x,y\n2026-01-06"), hasHeaderRow: true)
        XCTAssertEqual(s.columns.count, 5, "the header is padded to the widest row")
        XCTAssertEqual(s.rows.map(\.count), [5, 1], "data rows keep their own width")
        XCTAssertEqual(s.samples(column: 2, limit: 10), ["-3.00", ""])
        XCTAssertEqual(s.samples(column: -1, limit: 10), ["", ""])
        var m = CSVColumnMapping(); m.date = 0; m.description = 1; m.amount = 2
        let p = CSVTransactionImporter.plan(source: s, mapping: m, options: CSVImportOptions(currencyCode: "USD"), categories: [],
                                            existing: [], suggester: HeuristicCategorySuggestionService(), calendar: cal)
        XCTAssertEqual(p.rows.map(\.status), [.new, .invalid("No amount")])
    }

    // MARK: M03: counted month from a CSV cell

    func testCountedMonthCellIsRangeCheckedAndKeepsAnyValidMonth() throws {
        var m = CSVColumnMapping(); m.date = 0; m.description = 1; m.amount = 2; m.countedMonth = 3
        let p = try plan("""
        Date,Description,Amount,Counts In Month
        2026-01-05,Rent,-5.00,99999999999999999-01
        2026-01-05,Rent,-5.00,2026-02
        2026-01-05,Rent,-5.00,2199-12
        2026-01-05,Rent,-5.00,2025-11
        2026-01-05,Rent,-5.00,2025-12
        2026-01-05,Rent,-5.00,2026-13
        """, mapping: m)
        XCTAssertEqual(p.rows[0].status, .invalid("Can't read the month \"99999999999999999-01\""))
        XCTAssertEqual(p.rows[1].status, .new)
        XCTAssertEqual(p.rows[1].record?.countedMonth, 202602)
        // Months further than the editor allows still import, so the app's own export round-trips.
        XCTAssertEqual(p.rows[2].status, .new)
        XCTAssertEqual(p.rows[2].record?.countedMonth, 219912)
        XCTAssertEqual(p.rows[3].status, .new)
        XCTAssertEqual(p.rows[3].record?.countedMonth, 202511)
        XCTAssertEqual(p.rows[4].record?.countedMonth, 202512)
        XCTAssertEqual(p.rows[5].status, .invalid("Can't read the month \"2026-13\""))
    }

    // MARK: NEW-CSV-2: formula cells in export

    func testExportNeutralizesFormulaInCurrencyCell() throws {
        let r = TransactionRecord(transactionDate: day(2024, 2, 1), amountMinorUnits: 4_210, currencyCode: "=1+1",
                                  title: "@SUM(A1)", transactionType: .expense)
        let csv = CSVTransactionExporter.csv(records: [r], categoryNames: [:], paymentMethodNames: [:], calendar: cal)
        let rows = try CSVParser.parse(csv).rows
        XCTAssertEqual(rows[1][3], "'@SUM(A1)")
        XCTAssertEqual(rows[1][9], "'=1+1")
        XCTAssertFalse(rows[1][7].hasPrefix("'"), "amounts stay plain numbers")
        XCTAssertEqual(rows[1][8], "-" + rows[1][7], "the signed amount stays numeric too")
    }

    // MARK: L06: duplicate window, refunds and pending rows

    func testDuplicateWindowAppliesToManualAndReceiptEntriesOnly() throws {
        let existing = [
            TransactionRecord(transactionDate: day(2024, 1, 3), amountMinorUnits: 450, currencyCode: "USD", merchant: "Starbucks",
                              title: "Coffee", transactionType: .expense),
            TransactionRecord(transactionDate: day(2024, 1, 9), amountMinorUnits: 1_000, currencyCode: "USD", title: "Bookshop",
                              transactionType: .expense, source: .csvImport),
            TransactionRecord(transactionDate: day(2024, 1, 15), amountMinorUnits: 2_000, currencyCode: "USD", title: "Shoes",
                              transactionType: .expense, isRefund: true),
            TransactionRecord(transactionDate: day(2024, 1, 20), amountMinorUnits: 3_000, currencyCode: "USD", title: "Gym",
                              transactionType: .expense),
            TransactionRecord(transactionDate: day(2024, 1, 28), amountMinorUnits: 700, currencyCode: "USD", title: "Lunch",
                              transactionType: .expense, source: .receiptOCR),
        ]
        let p = try plan("""
        Date,Description,Amount
        2024-01-05,STARBUCKS 0042,-4.50
        2024-01-10,Bookshop,-10.00
        2024-01-15,Shoes,-20.00
        2024-01-24,Gym,-30.00
        2024-01-25,Lunch,-7.00
        """, existing: existing)
        XCTAssertEqual(p.rows[0].status, .duplicate(existingId: existing[0].id), "entered by hand two days before the bank posted it")
        XCTAssertEqual(p.rows[1].status, .new, "bank imports match on the same day only")
        XCTAssertEqual(p.rows[2].status, .new, "a refund never matches a purchase")
        XCTAssertEqual(p.rows[3].status, .new, "four days apart is outside the window")
        XCTAssertEqual(p.rows[4].status, .duplicate(existingId: existing[4].id), "a receipt dated three days later")
        XCTAssertEqual(p.recordsToImport(includeDuplicates: true).count, 5, "flagged rows can still be imported")
    }

    func testPendingRowsAreCheckedForDuplicates() throws {
        let existing = [
            TransactionRecord(transactionDate: day(2024, 2, 1), amountMinorUnits: 1_200, currencyCode: "USD", title: "Taxi",
                              transactionType: .expense, source: .csvImport),
        ]
        let again = try plan("Date,Description,Amount,Status\n2024-02-01,Taxi,-12.00,Pending", existing: existing)
        XCTAssertEqual(again.rows[0].status, .duplicate(existingId: existing[0].id))
        XCTAssertTrue(again.rows[0].isPending)
        XCTAssertEqual(again.recordsToImport(includeDuplicates: false, includePending: true), [])

        // A posted row gets the first claim, even when the pending copy comes first in the file.
        let both = try plan("Date,Description,Amount,Status\n2024-02-01,Taxi,-12.00,Pending\n2024-02-01,Taxi,-12.00,Posted", existing: existing)
        XCTAssertEqual(both.rows[0].status, .new)
        XCTAssertEqual(both.rows[1].status, .duplicate(existingId: existing[0].id))
    }

    // MARK: NEW-CSV-1: hashed mapping key

    func testMappingStoreKeyHoldsNoHeaderText() throws {
        let suite = "PhaseDImportTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CSVMappingStore(defaults: defaults)
        let s = CSVImportSource(table: try CSVParser.parse("Posted,Synthetic Payee Name,Value\n2026-10-01,Coffee,4.50"), hasHeaderRow: true)
        var m = CSVColumnMapping(); m.date = 0; m.description = 1; m.amount = 2

        store.save(m, for: s)
        let keys = Array((defaults.dictionary(forKey: CSVMappingStore.key) ?? [:]).keys)
        XCTAssertEqual(keys.count, 1)
        let key = try XCTUnwrap(keys.first)
        XCTAssertEqual(key.count, 64)
        XCTAssertFalse(key.contains("payee") || key.contains("posted"))
        XCTAssertEqual(store.mapping(for: s), m)

        // A mapping saved under the old key is still found, and the first read moves every old key
        // (this layout's and any other) to its hashed form.
        let legacy = try XCTUnwrap(CSVMappingStore.legacySignature(s))
        let otherLegacy = "date|other synthetic header|amount"
        defaults.set([legacy: try JSONEncoder().encode(m), otherLegacy: try JSONEncoder().encode(m)], forKey: CSVMappingStore.key)
        XCTAssertEqual(store.mapping(for: s), m)
        let afterRead = defaults.dictionary(forKey: CSVMappingStore.key) as? [String: Data] ?? [:]
        XCTAssertEqual(Set(afterRead.keys), [try XCTUnwrap(CSVMappingStore.signature(s)), DocumentFingerprint.sha256(Data(otherLegacy.utf8))])
        store.save(m, for: s)
        let migrated = defaults.dictionary(forKey: CSVMappingStore.key) as? [String: Data] ?? [:]
        XCTAssertNil(migrated[legacy])
        XCTAssertNotNil(migrated[try XCTUnwrap(CSVMappingStore.signature(s))])

        // A saved mapping with a negative column is ignored.
        var bad = m; bad.date = -1
        defaults.set([try XCTUnwrap(CSVMappingStore.signature(s)): try JSONEncoder().encode(bad)], forKey: CSVMappingStore.key)
        XCTAssertNil(store.mapping(for: s))
    }

    // MARK: NEW-PDF-1 / NEW-CRASH-1: render size

    func testRenderSizeRejectsHugeAndNonFinitePages() throws {
        XCTAssertNil(PDFStatementReader.renderSize(for: CGRect(x: 0, y: 0, width: 5e9, height: 5e9), scale: 2))
        XCTAssertNil(PDFStatementReader.renderSize(for: CGRect(x: 0, y: 0, width: 1e300, height: 1), scale: 2))
        XCTAssertNil(PDFStatementReader.renderSize(for: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 10), scale: 2))
        XCTAssertNil(PDFStatementReader.renderSize(for: CGRect(x: 0, y: 0, width: 612, height: 792), scale: .infinity))
        XCTAssertNil(PDFStatementReader.renderSize(for: CGRect(x: 0, y: 0, width: 612, height: 792), scale: -1))
        XCTAssertNil(PDFStatementReader.renderSize(for: .zero, scale: 2))
        let size = try XCTUnwrap(PDFStatementReader.renderSize(for: CGRect(x: 0, y: 0, width: 612, height: 792), scale: 2))
        XCTAssertEqual(size.width, 1_224)
        XCTAssertEqual(size.height, 1_584)
    }

    // MARK: L20: explicit years on statement lines

    func testStatementDatesOutsideTheYearWindowAreIssues() {
        let p = preview(["01/05/1000 COFFEE 4.50", "Jan 5, 9999 RENT 900.00", "01/05/0026 TEA 2.00", "01/05/2026 TEA 3.00",
                         "01/06/26 SCONE 1.50"]).parse
        XCTAssertEqual(p.lines.map(\.amountMinorUnits), [300, 150])
        XCTAssertEqual(p.lines.map(\.transactionDate), [day(2026, 1, 5), day(2026, 1, 6)])
        XCTAssertEqual(p.issues.map(\.reason), Array(repeating: "The date isn't a real calendar date", count: 3))
        XCTAssertNil(StatementLineParser.resolve(.init(month: 1, day: 5, year: Int.max), periodEnd: day(2026, 1, 20), calendar: cal))
    }

    // MARK: M02 (import half): text lengths

    func testStatementDescriptionsAreCapped() {
        let long = String(repeating: "A", count: 5_000)
        let p = preview(["01/02 \(long) 4.50", "01/03 \(long)", "\(long) 2.00"]).parse
        XCTAssertFalse(p.lines.isEmpty)
        XCTAssertTrue(p.lines.allSatisfy { $0.description.count <= StatementLineParser.maximumDescriptionLength })
        XCTAssertLessThanOrEqual(StatementLineParser.maximumDescriptionLength, StatementLineParser.maximumSavedTextLength)
    }

    // MARK: M06 / NEW-MEM-2: image decompression bomb and thumbnails

    func testImageClaimingHugeDimensionsIsRefusedWithoutDecoding() {
        func be(_ v: UInt32) -> [UInt8] { [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)] }
        func crc32(_ bytes: [UInt8]) -> UInt32 {
            var crc: UInt32 = 0xFFFF_FFFF
            for b in bytes {
                crc ^= UInt32(b)
                for _ in 0..<8 { crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
            }
            return ~crc
        }
        func chunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
            let typeBytes = Array(type.utf8)
            return be(UInt32(body.count)) + typeBytes + body + be(crc32(typeBytes + body))
        }
        // 40,000 x 40,000 RGB claimed in a file of a few dozen bytes (4.8 GB if decoded).
        let ihdr = be(40_000) + be(40_000) + [8, 2, 0, 0, 0]
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let png = Data(signature + chunk("IHDR", ihdr) + chunk("IEND", []))
        var normalized: NormalizedImage?
        var thumb: CGImage?
        let seconds = elapsed {
            normalized = ImageNormalizer.normalize(png)
            thumb = ImageNormalizer.thumbnail(png, maxPixel: 132)
        }
        XCTAssertNil(normalized)
        XCTAssertNil(thumb)
        XCTAssertLessThan(seconds, 5)

        XCTAssertNil(ImageNormalizer.normalize(Data("not an image".utf8)))
        XCTAssertNil(ImageNormalizer.thumbnail(Data("not an image".utf8), maxPixel: 132))

        // The header probe itself: a real PNG is accepted, and the same bytes with only the claimed
        // size changed are refused, so the refusal comes from the pixel limit and not a decode error.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let real = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300), format: format).pngData { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        }
        XCTAssertNotNil(ImageNormalizer.imageSource(real))
        func claiming(width: UInt32, height: UInt32) -> Data {
            var bytes = [UInt8](real)
            // IHDR follows the 8-byte signature: length (8..<12), type (12..<16), width, height, then its CRC at 29..<33.
            bytes.replaceSubrange(16..<24, with: be(width) + be(height))
            bytes.replaceSubrange(29..<33, with: be(crc32(Array(bytes[12..<29]))))
            return Data(bytes)
        }
        XCTAssertNil(ImageNormalizer.imageSource(claiming(width: 40_000, height: 40_000)))
        // PNG is decoded in full before scaling, so it has the lower limit (64 MP here is over it).
        XCTAssertNil(ImageNormalizer.imageSource(claiming(width: 8_000, height: 8_000)))
        XCTAssertNotNil(ImageNormalizer.imageSource(claiming(width: 4_000, height: 3_000)))
    }

    func testImagesAreDecodedAtTheRequestedSize() throws {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: CGSize(width: 400, height: 300), format: format).pngData { ctx in
            UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
            UIColor.black.setFill(); ctx.fill(CGRect(x: 20, y: 20, width: 100, height: 40))
        }
        let thumb = try XCTUnwrap(ImageNormalizer.thumbnail(png, maxPixel: 132))
        XCTAssertLessThanOrEqual(max(thumb.width, thumb.height), 132)
        XCTAssertNil(ImageNormalizer.thumbnail(png, maxPixel: 0))

        let normalized = try XCTUnwrap(ImageNormalizer.normalize(png))
        XCTAssertEqual(normalized.cgImage.width, 400, "never scaled up")
        XCTAssertEqual(normalized.cgImage.height, 300)
        XCTAssertFalse(normalized.jpeg.isEmpty)
        let small = try XCTUnwrap(ImageNormalizer.normalize(png, maxDimension: 200))
        XCTAssertLessThanOrEqual(max(small.cgImage.width, small.cgImage.height), 200)
        XCTAssertNil(ImageNormalizer.normalize(png, maxDimension: .infinity))
    }

    // MARK: L21: cancelling a document import

    func testPDFReadStopsWhenCancelled() async throws {
        let blank = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { ctx in
            for _ in 0..<3 { ctx.beginPage() }
        }
        // The task is cancelled while page 1 is being read; page 2 is never started.
        let reader = PDFStatementReader(recognizer: CancellingRecognizer())
        let cancelled = await Task { () -> Bool in
            do {
                _ = try await reader.read(blank, password: nil, progress: nil)
                return false
            } catch {
                return error is CancellationError
            }
        }.value
        XCTAssertTrue(cancelled)

        let doc = await Task {
            await StatementImportService(recognizer: CancellingRecognizer()).read(filename: "blank.pdf", data: blank, defaultCurrency: "USD")
        }.value
        if case .failed(let message) = doc.content { XCTAssertEqual(message, "Import cancelled.") } else { XCTFail("expected a failed document") }
    }
}

/// Cancels the task that is reading the document, as the Cancel button does.
private struct CancellingRecognizer: ReceiptTextRecognizing {
    func recognizeText(in image: CGImage) async throws -> [String] {
        withUnsafeCurrentTask { task in
            if let task { task.cancel() }
        }
        return []
    }
}

/// Adds another document to the list while a protected PDF is being read.
private struct InsertingRecognizer: ReceiptTextRecognizing {
    let model: ImportCenterModel
    func recognizeText(in image: CGImage) async throws -> [String] {
        await MainActor.run {
            model.documents.insert(ImportedDocument(filename: "other.csv", format: .csv, byteCount: 0, fingerprint: "",
                                                    content: .failed("Synthetic")), at: 0)
        }
        return ["01/02 COFFEE 4.50"]
    }
}

@MainActor
final class PhaseDImportCenterTests: XCTestCase {
    func testUnlockFindsTheDocumentByIdAfterReading() async throws {
        let model = ImportCenterModel()
        let pdf = StatementFixtures.searchablePDF(pages: [[]], password: "synthetic")
        let locked = ImportedDocument(filename: "locked.pdf", format: .pdf, byteCount: pdf.count, fingerprint: "", content: .needsPassword(pdf))
        model.documents = [locked]
        let service = StatementImportService(recognizer: InsertingRecognizer(model: model))

        let unlocked = await model.unlock(locked.id, password: "synthetic", service: service, currency: "USD")
        XCTAssertTrue(unlocked)
        XCTAssertEqual(model.documents.map(\.filename), ["other.csv", "locked.pdf"], "the document added meanwhile is kept")
        if case .statement = model.documents[1].content {} else { XCTFail("the unlocked PDF replaces its own entry") }

        let missing = await model.unlock(UUID(), password: "synthetic", service: service, currency: "USD")
        XCTAssertFalse(missing)
    }

    /// `ImportCenterModel` is main-actor isolated, so its constant is read from this main-actor class.
    func testImportFileLimit() {
        XCTAssertEqual(ImportCenterModel.maximumFilesPerImport, 20)
    }
}
