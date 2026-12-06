import Foundation
import XCTest
@testable import TallySeam

/// Phase F performance fixes must give the same results as the code they replace, and export file
/// names must use the user's own calendar day. Synthetic data only.
@MainActor
final class PhaseFPerformanceTests: XCTestCase {
    private func calendar(_ identifier: String) throws -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = try XCTUnwrap(TimeZone(identifier: identifier))
        return c
    }

    // MARK: - Transactions tab filter

    private func syntheticRecords(calendar cal: Calendar) throws -> [TransactionRecord] {
        let food = UUID(), card = UUID(), bank = UUID()
        let base = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 12)))
        func day(_ offset: Int, hour: Int = 12) throws -> Date {
            let d = try XCTUnwrap(cal.date(byAdding: .day, value: offset, to: base))
            return try XCTUnwrap(cal.date(bySettingHour: hour, minute: 0, second: 0, of: d))
        }
        let d0 = try day(0), dMinus1 = try day(-1, hour: 0), d2 = try day(2, hour: 23), d5 = try day(5), dMinus4 = try day(-4)
        return [
            TransactionRecord(transactionDate: d0, amountMinorUnits: 1_250, merchant: "Corner Cafe", title: "Coffee",
                              transactionType: .expense, categoryId: food, paymentMethodId: card),
            TransactionRecord(transactionDate: dMinus1, amountMinorUnits: 500_000, title: "Salary",
                              transactionType: .income, paymentMethodId: bank),
            TransactionRecord(transactionDate: d2, amountMinorUnits: 20_000, title: "Card payment",
                              transactionType: .transfer, paymentMethodId: bank, transferDestinationPaymentMethodId: card),
            TransactionRecord(transactionDate: d5, amountMinorUnits: 3_499, merchant: nil, title: "Groceries cafe",
                              transactionType: .expense, categoryId: food),
            TransactionRecord(transactionDate: dMinus4, amountMinorUnits: 1_000, merchant: "Book Shop", title: "Refund",
                              transactionType: .expense, isRefund: true),
        ]
    }

    private func syntheticFilters(calendar cal: Calendar, records: [TransactionRecord]) throws -> [TransactionFilter] {
        let base = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 18)))
        let food = records[0].categoryId, card = records[0].paymentMethodId
        return [
            TransactionFilter(),
            TransactionFilter(searchText: "   "),
            TransactionFilter(searchText: "cafe"),
            TransactionFilter(searchText: " CAFE "),
            TransactionFilter(searchText: "book"),
            TransactionFilter(types: [.expense]),
            TransactionFilter(types: [.income, .transfer]),
            TransactionFilter(categoryId: food),
            TransactionFilter(paymentMethodId: card),
            TransactionFilter(startDate: base),
            TransactionFilter(endDate: base),
            TransactionFilter(startDate: cal.date(byAdding: .day, value: -1, to: base), endDate: cal.date(byAdding: .day, value: 2, to: base)),
            TransactionFilter(searchText: "cafe", types: [.expense], categoryId: food, startDate: base),
        ]
    }

    func testPreparedFilterMatchesRecordFilter() throws {
        for zone in ["America/Los_Angeles", "Asia/Kolkata"] {
            let cal = try calendar(zone)
            let records = try syntheticRecords(calendar: cal)
            for filter in try syntheticFilters(calendar: cal, records: records) {
                let prepared = PreparedTransactionFilter(filter, calendar: cal)
                for r in records {
                    XCTAssertEqual(prepared.matches(MoneyTransaction(record: r)), filter.matches(r, calendar: cal),
                                   "\(zone) \(filter) \(r.title)")
                }
            }
        }
    }

    func testPreparedFilterIsInactiveOnlyWhenNothingIsSet() {
        XCTAssertFalse(PreparedTransactionFilter(TransactionFilter()).isActive)
        XCTAssertFalse(PreparedTransactionFilter(TransactionFilter(searchText: "  \n")).isActive)
        XCTAssertTrue(PreparedTransactionFilter(TransactionFilter(searchText: "a")).isActive)
        XCTAssertTrue(PreparedTransactionFilter(TransactionFilter(types: [.income])).isActive)
        XCTAssertTrue(PreparedTransactionFilter(TransactionFilter(endDate: .now)).isActive)
    }

    // MARK: - Choose Transaction search

    func testChooseTransactionSearchUsesMerchantThenTitle() {
        XCTAssertTrue(ChooseTransactionView.matchesSearch("", merchant: nil, title: "Anything"))
        XCTAssertTrue(ChooseTransactionView.matchesSearch("cafe", merchant: "Corner CAFE", title: "Coffee"))
        XCTAssertFalse(ChooseTransactionView.matchesSearch("coffee", merchant: "Corner Cafe", title: "Coffee"))
        XCTAssertTrue(ChooseTransactionView.matchesSearch("coffee", merchant: nil, title: "Morning coffee"))
    }

    // MARK: - Import tab recent receipts

    func testLinkedTransactionsKeepsFirstMatchPerReceipt() {
        let receiptA = UUID(), receiptB = UUID(), other = UUID()
        let first = MoneyTransaction(record: TransactionRecord(transactionDate: .now, amountMinorUnits: 100, title: "First",
                                                               transactionType: .expense, receiptId: receiptA))
        let second = MoneyTransaction(record: TransactionRecord(transactionDate: .now, amountMinorUnits: 200, title: "Second",
                                                                transactionType: .expense, receiptId: receiptA))
        let unrelated = MoneyTransaction(record: TransactionRecord(transactionDate: .now, amountMinorUnits: 300, title: "Other",
                                                                   transactionType: .expense, receiptId: other))
        let none = MoneyTransaction(record: TransactionRecord(transactionDate: .now, amountMinorUnits: 400, title: "None",
                                                              transactionType: .expense))
        let all = [none, first, unrelated, second]
        let linked = ReceiptScannerView.linkedTransactions(all, receiptIds: [receiptA, receiptB])
        XCTAssertEqual(linked.count, 1)
        XCTAssertEqual(linked[receiptA]?.id, all.first { $0.receiptId == receiptA }?.id)
        XCTAssertEqual(linked[receiptA]?.title, "First")
        XCTAssertNil(linked[receiptB])
        XCTAssertNil(linked[other])
        XCTAssertTrue(ReceiptScannerView.linkedTransactions(all, receiptIds: []).isEmpty)
    }

    // MARK: - Export file names

    func testExportFileNamesUseTheLocalDay() throws {
        // 2026-12-07 04:00 UTC is still 6 December in California and already 7 December in Tokyo.
        let instant = Date(timeIntervalSince1970: 1_796_616_000)
        let losAngeles = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let tokyo = try XCTUnwrap(TimeZone(identifier: "Asia/Tokyo"))
        XCTAssertEqual(DataManagementView.defaultFilename(now: instant, timeZone: losAngeles), "TallySeam-Backup-2026-12-06")
        XCTAssertEqual(DataManagementView.defaultFilename(now: instant, timeZone: tokyo), "TallySeam-Backup-2026-12-07")
        XCTAssertEqual(DataManagementView.csvFilename(now: instant, timeZone: losAngeles), "TallySeam-Transactions-2026-12-06")
        XCTAssertEqual(DataManagementView.csvFilename(now: instant, timeZone: tokyo), "TallySeam-Transactions-2026-12-07")
    }
}
