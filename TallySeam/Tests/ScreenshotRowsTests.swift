import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// A screenshot that lists several transactions: each row gets its own name, day and status or says that it has none, and
/// the rows are reviewed together and recorded with one decision. Made-up merchants and amounts, placed as card and bank
/// apps place them.
@MainActor
final class ScreenshotRowsTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private func at(_ m: Int, _ d: Int, year: Int = 2026) -> Date { cal.date(from: DateComponents(year: year, month: m, day: d, hour: 12))! }
    private var now: Date { at(12, 11) }

    /// Text at a height and a left edge, both from the top left, as fractions of the image.
    private func piece(_ text: String, _ y: Double, x: Double = 0.21, h: Double = 0.017) -> OCRFragment {
        OCRFragment(text: text, minX: x, midY: 1 - y, height: h)
    }

    private func amount(_ text: String, _ y: Double) -> OCRFragment { piece(text, y, x: 0.74) }
    private func heading(_ text: String, _ y: Double) -> OCRFragment { piece(text, y, x: 0.04, h: 0.02) }

    private func read(_ fragments: [OCRFragment]) -> CaptureExtraction {
        ScreenshotExtractor.extract(lines: ScreenshotLineAssembler.lines(from: fragments), defaultCurrency: "USD", now: now, calendar: cal)
    }

    private func review(_ fragments: [OCRFragment]) -> CaptureReview {
        CaptureReview.make(read(fragments), defaultCurrency: "USD", now: now, calendar: cal)
    }

    /// A card app scrolled down: the first group's date is above the top, one name takes two lines, and the last row is
    /// under the tab bar.
    private var cardApp: [OCRFragment] {
        [piece("9:41", 0.034, x: 0.11), piece("Sample Rewards Card", 0.089, x: 0.3), piece("••••01234", 0.107, x: 0.44),
         piece("PAPER LANTERN CLUB", 0.167), amount("$15.00", 0.167),
         piece("JUNIPER", 0.258), amount("$20.48", 0.258),
         heading("Dec 8", 0.343),
         piece("AUNT CLARA'S PIE HOUSE", 0.4055), amount("$13.07", 0.4155), piece("- HARBOR SQUARE", 0.4265),
         heading("Dec 6", 0.501),
         piece("QUICKFUEL", 0.574), amount("$6.09", 0.574),
         heading("Dec 5", 0.659),
         piece("NORTH FUEL INSIDE", 0.732), amount("$6.98", 0.732),
         piece("THE SAFFRON TABLE", 0.822), amount("$77.23", 0.822),
         piece("CORNER BOOKS", 0.912), amount("$10.10", 0.912),
         piece("Home", 0.955, x: 0.15), piece("Offers", 0.955, x: 0.56), piece("Account", 0.955, x: 0.75)]
    }

    private func days(_ x: CaptureExtraction) -> [Date?] {
        x.rows.map { $0.day?.options.count == 1 ? $0.day.map { cal.startOfDay(for: $0.options[0]) } : nil }
    }

    private func start(_ m: Int, _ d: Int) -> Date { cal.startOfDay(for: at(m, d)) }

    // MARK: Reading the rows

    func testEveryRowGetsItsNameAmountAndTheDayAboveItsGroup() {
        let x = read(cardApp)
        XCTAssertEqual(x.rows.map(\.name).map { $0.uppercased() },
                       ["PAPER LANTERN CLUB", "JUNIPER", "AUNT CLARA'S PIE HOUSE - HARBOR SQUARE", "QUICKFUEL", "NORTH FUEL INSIDE",
                        "THE SAFFRON TABLE", "CORNER BOOKS"])
        XCTAssertEqual(x.rows.map(\.amount.printed), ["$15.00", "$20.48", "$13.07", "$6.09", "$6.98", "$77.23", "$10.10"])
        XCTAssertEqual(days(x), [nil, nil, start(12, 8), start(12, 6), start(12, 5), start(12, 5), start(12, 5)],
                       "the date cut off at the top is never guessed")
        XCTAssertEqual(x.rows.map(\.isNearEdge), [false, false, false, false, false, false, true])
        XCTAssertEqual(x.accountLastFour, ["1234"], "the last four of the five digits shown")
    }

    func testANameOnTwoLinesIsReadWhicheverLineTheAmountJoins() {
        for shift in [-0.007, -0.004, 0, 0.004, 0.007] {
            var f = cardApp
            let i = f.firstIndex { $0.text == "$13.07" }!
            f[i].midY += shift
            let names = read(f).rows.map { $0.name.uppercased() }
            XCTAssertEqual(names.count, 7, "shift \(shift)")
            XCTAssertTrue(names[2].hasPrefix("AUNT CLARA'S PIE HOUSE"), "shift \(shift): \(names[2])")
        }
    }

    func testACategoryUnderTheNameIsNotPartOfIt() {
        let x = read([heading("Dec 8", 0.1),
                      piece("Blue Kettle", 0.19), amount("$4.50", 0.2), piece("Food & Drink", 0.21, h: 0.013),
                      piece("City Parking", 0.29), amount("$12.00", 0.3), piece("Travel", 0.31, h: 0.013),
                      piece("Grocer", 0.39), amount("$30.00", 0.4), piece("Shopping", 0.41, h: 0.013)])
        XCTAssertEqual(x.rows.map(\.name), ["Blue Kettle", "City Parking", "Grocer"])
        XCTAssertEqual(days(x), [start(12, 8), start(12, 8), start(12, 8)])
    }

    func testADateUnderEachRowBelongsToTheRowAboveIt() {
        let x = read([piece("Blue Kettle", 0.2, x: 0.05), amount("-$4.50", 0.2), piece("Dec 9, 2026", 0.222, x: 0.05, h: 0.013),
                      piece("City Parking", 0.3, x: 0.05), amount("-$12.00", 0.3), piece("Dec 8, 2026", 0.322, x: 0.05, h: 0.013),
                      piece("Grocer", 0.4, x: 0.05), amount("-$30.00", 0.4), piece("Dec 7, 2026", 0.422, x: 0.05, h: 0.013)])
        XCTAssertEqual(days(x), [start(12, 9), start(12, 8), start(12, 7)])
    }

    func testOneMissingDateUnderARowIsNotTakenFromItsNeighbor() {
        let x = read([piece("Blue Kettle", 0.2, x: 0.05), amount("-$4.50", 0.2), piece("Dec 9, 2026", 0.222, x: 0.05, h: 0.013),
                      piece("City Parking", 0.3, x: 0.05), amount("-$12.00", 0.3),
                      piece("Grocer", 0.4, x: 0.05), amount("-$30.00", 0.4), piece("Dec 7, 2026", 0.422, x: 0.05, h: 0.013)])
        XCTAssertEqual(days(x), [start(12, 9), nil, start(12, 7)])
    }

    func testDatesHalfwayBetweenRowsAreNotGuessed() {
        let x = read([piece("Blue Kettle", 0.2, x: 0.05), amount("$4.50", 0.2), piece("Dec 9", 0.25, x: 0.05),
                      piece("City Parking", 0.3, x: 0.05), amount("$12.00", 0.3), piece("Dec 8", 0.35, x: 0.05),
                      piece("Grocer", 0.4, x: 0.05), amount("$30.00", 0.4)])
        XCTAssertEqual(days(x), [nil, nil, nil])
    }

    func testADateOnTheRowAndAPaymentDueDate() {
        let x = read([piece("Payment due Jan 5", 0.1, x: 0.05),
                      piece("12/09/2026 Blue Kettle", 0.2, x: 0.05), amount("$4.50", 0.2),
                      piece("12/28/2025 City Parking", 0.3, x: 0.05), amount("$12.00", 0.3),
                      piece("Grocer", 0.4, x: 0.05), amount("$30.00", 0.4)])
        XCTAssertEqual(x.rows.map(\.name), ["Blue Kettle", "City Parking", "Grocer"])
        guard x.rows.count == 3 else { return }
        XCTAssertEqual(x.rows[0].day?.options.count, 2, "12/09 can be read both ways")
        XCTAssertEqual(x.rows[1].day?.options, [at(12, 28, year: 2025)])
        XCTAssertNil(x.rows[2].day, "a due date isn't a transaction's date")
    }

    func testPendingBelongsToItsGroupOrItsRow() {
        let group = read([heading("Pending", 0.1), piece("BLUE KETTLE", 0.17), amount("$4.50", 0.17), heading("Posted", 0.25),
                          piece("CITY PARKING", 0.32), amount("$12.00", 0.32), piece("GROCER", 0.42), amount("$30.00", 0.42)])
        XCTAssertEqual(group.rows.map(\.status), [.pending, nil, nil])
        let single = read([heading("Dec 8", 0.1), piece("BLUE KETTLE", 0.17), amount("$4.50", 0.17),
                           piece("CITY PARKING", 0.27), amount("$12.00", 0.27), piece("Pending", 0.29, h: 0.013),
                           piece("GROCER", 0.37), amount("$30.00", 0.37)])
        XCTAssertEqual(single.rows.map(\.status), [nil, .pending, nil])
    }

    // MARK: Reviewing them together

    func testClearPurchasesStartChosenAndTheRestWait() throws {
        var b = ScreenshotRowBatch(review: review(cardApp))
        XCTAssertEqual(b.entries.map(\.willBeRecorded), [false, false, true, true, true, true, false])
        XCTAssertEqual(b.withoutDate.count, 2)
        b.setChosen(b.entries[0].id, true)
        XCTAssertFalse(b.entries[0].willBeRecorded, "a row without a date can't be chosen")
        b.setMissingDates(at(12, 10))
        XCTAssertEqual(b.chosen.count, 6, "the date was the last thing those two needed")
        XCTAssertEqual(b.entries[2].confirmed.recordingDraft.date, at(12, 8), "rows with a date keep it")
        b.setChosen(b.entries[6].id, true)
        XCTAssertEqual(b.chosen.count, 7, "the user may turn on a row at the edge")
    }

    func testMoneyInCardPaymentsAndPendingRowsAreNeverChosenForTheUser() {
        let r = review([heading("Dec 8", 0.1), piece("BLUE KETTLE", 0.17), amount("$4.50", 0.17),
                        piece("AUTOPAY PAYMENT", 0.27), amount("-$250.00", 0.27), piece("CITY PARKING", 0.37), amount("$12.00", 0.37),
                        piece("OAK OUTFITTERS", 0.47), amount("-$40.00", 0.47), piece("GROCER", 0.57), amount("$30.00", 0.57),
                        piece("Pending", 0.59, h: 0.013)])
        var b = ScreenshotRowBatch(review: r)
        XCTAssertEqual(b.entries.map(\.review.event), [.expense, .cardRepayment, .expense, nil, .expense])
        XCTAssertEqual(b.entries.map(\.willBeRecorded), [true, false, true, false, false])
        XCTAssertEqual(b.entries[3].blockers, [.chooseType])
        XCTAssertEqual(b.entries[4].blockers.first, .notCompleted(.pending), "one tap for the list never completes a pending payment")
        var refund = b.entries[3].review
        refund.setEvent(.refund)
        b.update(b.entries[3].id, review: refund)
        XCTAssertTrue(b.entries[3].willBeRecorded)
        XCTAssertTrue(b.entries[3].confirmed.recordingDraft.isRefund)
    }

    func testBankListsPrintPurchasesWithAMinus() {
        let r = review([heading("Dec 8", 0.1), piece("Blue Kettle", 0.17), amount("-$4.50", 0.17), piece("Payroll Deposit", 0.27),
                        amount("$2,100.00", 0.27), piece("City Parking", 0.37), amount("-$12.00", 0.37)])
        let b = ScreenshotRowBatch(review: r)
        XCTAssertEqual(b.entries.map(\.review.event), [.expense, .income, .expense])
        XCTAssertEqual(b.entries.map(\.willBeRecorded), [true, false, true])
    }

    func testCurrencyAndCardApplyToAllRowsButNotToOnesChangedAlone() {
        let card = UUID(), other = UUID(), newCard = UUID()
        var r = review(cardApp)
        r.suggestPaymentMethods([CapturePaymentMethod(id: card, name: "Sample Card", type: .creditCard, lastFour: "1234", isActive: true)])
        var b = ScreenshotRowBatch(review: r)
        XCTAssertTrue(b.entries.allSatisfy { $0.review.draft.paymentMethodId == card })
        var one = b.entries[2].review
        one.draft.paymentMethodId = other
        b.update(b.entries[2].id, review: one)
        b.setPaymentMethod(newCard)
        XCTAssertEqual(b.entries[2].review.draft.paymentMethodId, other)
        XCTAssertEqual(b.entries[3].review.draft.paymentMethodId, newCard)
        var repayment = b.entries[3].review
        repayment.setEvent(.cardRepayment)
        b.update(b.entries[3].id, review: repayment)
        XCTAssertNil(b.entries[3].review.draft.paymentMethodId, "a payment to the card isn't paid with the card")
        XCTAssertEqual(b.entries[3].review.draft.transferDestinationPaymentMethodId, newCard)
        b.setCurrency("CAD")
        XCTAssertTrue(b.entries.allSatisfy { $0.confirmed.recordingDraft.currencyCode == "CAD" })
        XCTAssertEqual(b.entries[2].review.draft.amountMinorUnits, 1_307, "nothing is converted")
    }

    // MARK: Recording

    private func store() throws -> (PersistenceService, TransactionRepository, ReceiptRepository) {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let root = FileManager.default.temporaryDirectory.appending(path: "ScreenshotRows-\(UUID().uuidString)", directoryHint: .isDirectory)
        return (p, TransactionRepository(context: p.context), ReceiptRepository(context: p.context, storage: ReceiptStorageService(rootURL: root)))
    }

    func testOnlyChosenRowsAreRecordedOnceEachWithTheirOwnDay() throws {
        let (p, transactions, receipts) = try store()
        var b = ScreenshotRowBatch(review: review(cardApp))
        var described = b.entries[3].review
        described.draft.title = "Coffee on the road"
        described.draft.notes = "Trip"
        b.update(b.entries[3].id, review: described)
        let first = CaptureActions.record(b, transactions: transactions, receipts: receipts, categoryKinds: [:], now: now)
        XCTAssertEqual(first.recorded.count, 4)
        XCTAssertTrue(first.failed.isEmpty)
        let again = CaptureActions.record(b, transactions: transactions, receipts: receipts, categoryKinds: [:], now: now)
        XCTAssertEqual(again.recorded, first.recorded, "recording the same list again saves nothing new")
        let saved = try transactions.allRecords().sorted { $0.amountMinorUnits < $1.amountMinorUnits }
        XCTAssertEqual(saved.map(\.amountMinorUnits), [609, 698, 1_307, 7_723])
        XCTAssertEqual(saved.map(\.transactionDate), [at(12, 6), at(12, 5), at(12, 8), at(12, 5)])
        XCTAssertTrue(saved.allSatisfy { $0.source == .screenshot && $0.transactionType == .expense && $0.currencyCode == "USD" })
        XCTAssertEqual(saved[0].title, "Coffee on the road")
        XCTAssertEqual(saved[0].notes, "Trip")
        withExtendedLifetime(p) {}
    }

    func testARowAlreadyRecordedStaysOffUntilTheUserSaysItIsAnotherPayment() throws {
        let (p, transactions, _) = try store()
        var d = TransactionDraft(currencyCode: "USD", date: at(12, 6))
        d.amountText = "6.09"
        d.merchant = "Quickfuel"
        try transactions.save(d, categoryKinds: [:], now: now)
        let existing = try transactions.allRecords()
        var b = ScreenshotRowBatch(review: review(cardApp))
        for e in b.entries {
            b.setDuplicates(e.id, CaptureDuplicateFinder.report(for: e.review, itemId: UUID(), fileHash: nil, fingerprint: nil, seenFiles: [:],
                                                               session: [], receipts: [], transactions: existing, drafts: [], calendar: cal))
        }
        XCTAssertEqual(b.entries.map(\.willBeRecorded), [false, false, true, false, true, true, false])
        XCTAssertEqual(b.entries[3].blockers, [.possibleDuplicate])
        var r = b.entries[3].review
        r.markDifferentPayment()
        b.update(b.entries[3].id, review: r)
        XCTAssertTrue(b.entries[3].willBeRecorded)
        withExtendedLifetime(p) {}
    }
}
