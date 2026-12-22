import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Fixes from the 2.1 release review: pasted minus signs, typed statement amounts, payoff schedules whose dates drifted
/// to the 28th, a loan's reminder falling out of step with the loan, and undoing a loan payment that something was
/// linked to.
/// Synthetic data only.
@MainActor
final class ReleaseFindingsTests: XCTestCase {
    private let us = Locale(identifier: "en_US")
    private let germany = Locale(identifier: "de_DE")
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func at(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 9) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func ymd(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(c.year!)-\(c.month!)-\(c.day!)"
    }

    // MARK: Minus signs

    func testPastedMinusSignsAreRefusedNotDropped() {
        // U+2212 (Numbers, Notes), en and em dashes, small and full-width hyphen-minus.
        for text in ["\u{2212}5", "\u{2212}12.50", "\u{2013}5", "\u{2014}5", "\u{FE63}5", "\u{FF0D}5", "-5"] {
            XCTAssertNil(CurrencyMath.parse(text, currencyCode: "USD"), text)
            XCTAssertNil(CurrencyMath.parseTyped(text, currencyCode: "USD", locale: us), text)
        }
        XCTAssertNil(CurrencyMath.parseTyped("(12.50)", currencyCode: "USD", locale: us), "accounting notation for a negative")
        XCTAssertEqual(CurrencyMath.parseTyped("12.50", currencyCode: "USD", locale: us), 1_250)
    }

    func testBankCellsReadEveryMinusSignAsNegative() {
        XCTAssertEqual(CSVAmountParser.parse("\u{2212}12.50", currencyCode: "USD"), -1_250)
        XCTAssertEqual(CSVAmountParser.parse("\u{2013}12.50", currencyCode: "USD"), -1_250)
        XCTAssertEqual(CSVAmountParser.parse("-12.50", currencyCode: "USD"), -1_250)
        XCTAssertEqual(CSVAmountParser.parse("(12.50)", currencyCode: "USD"), -1_250)
        XCTAssertEqual(CSVAmountParser.parse("12.50", currencyCode: "USD"), 1_250)
        XCTAssertNil(CSVAmountParser.parse("\u{2014}", currencyCode: "USD"), "a dash for an empty cell is not a number")
    }

    // MARK: Typed statement amounts

    func testCorrectedStatementAmountsUseTheTypedRules() {
        XCTAssertNil(CSVAmountParser.parseTyped("12.345", currencyCode: "USD", locale: us), "never read as 12,345.00")
        XCTAssertNil(CSVAmountParser.parseTyped("1e5", currencyCode: "USD", locale: us))
        XCTAssertNil(CSVAmountParser.parseTyped("12.50 CR", currencyCode: "USD", locale: us))
        XCTAssertEqual(CSVAmountParser.parseTyped("-1,234.56", currencyCode: "USD", locale: us), -123_456, "a balance can be negative")
        XCTAssertEqual(CSVAmountParser.parseTyped("\u{2212}20.00", currencyCode: "USD", locale: us), -2_000)
        XCTAssertEqual(CSVAmountParser.parseTyped("12.50", currencyCode: "USD", locale: us), 1_250)
        XCTAssertEqual(CSVAmountParser.parseTyped("1.234,56", currencyCode: "EUR", locale: germany), 123_456)
        XCTAssertNil(CSVAmountParser.parseTyped("12,345", currencyCode: "EUR", locale: germany))
        // The text the screen shows back after a commit reads the same again.
        XCTAssertEqual(CSVAmountParser.parseTyped(CSVTransactionExporter.plainAmount(1_234_500, currencyCode: "USD"), currencyCode: "USD", locale: us), 1_234_500)
        XCTAssertEqual(CSVAmountParser.parseTyped(CSVTransactionExporter.plainAmount(1_234_500, currencyCode: "USD"), currencyCode: "USD", locale: germany), 1_234_500)
    }

    // MARK: Loan payment dates

    func testSteppingAPaymentDateKeepsThe28th() {
        var date = at(2027, 1, 28)
        var seen: [String] = []
        for _ in 0..<3 {
            date = LoanPaymentFrequency.monthly.next(after: date, calendar: calendar)
            seen.append(ymd(date))
        }
        XCTAssertEqual(seen, ["2027-2-28", "2027-3-28", "2027-4-28"], "a loan paid on the 28th never jumps to the end of March")
        XCTAssertEqual(calendar.component(.hour, from: date), 9, "the time of day is kept")
        XCTAssertEqual(ymd(LoanPaymentFrequency.quarterly.next(after: at(2027, 11, 30), calendar: calendar)), "2028-2-29")
        XCTAssertEqual(ymd(LoanPaymentFrequency.weekly.next(after: at(2027, 1, 31), calendar: calendar)), "2027-2-7")
    }

    func testDatesCountedFromTheFirstKeepThe29thAnd30th() {
        let first = at(2027, 1, 30)
        XCTAssertEqual((0...3).map { ymd(LoanPaymentFrequency.monthly.date(periods: $0, after: first, calendar: calendar)) },
                       ["2027-1-30", "2027-2-28", "2027-3-30", "2027-4-30"])
        XCTAssertEqual(ymd(LoanPaymentFrequency.everyTwoWeeks.date(periods: 2, after: first, calendar: calendar)), "2027-2-27")
    }

    func testTheAmortizationScheduleKeepsThePaymentDay() throws {
        let input = AmortizationInput(principalMinorUnits: 300_000, rates: [RateStep(from: at(2027, 1, 1), milliPercent: 6_000)],
                                      paymentMinorUnits: 60_000, frequency: .monthly, firstPaymentDate: at(2027, 1, 31))
        guard case .success(let schedule) = LoanAmortization.schedule(input, calendar: calendar) else { return XCTFail("no schedule") }
        XCTAssertEqual(schedule.rows.prefix(4).map { ymd($0.date) }, ["2027-1-31", "2027-2-28", "2027-3-31", "2027-4-30"])
    }

    // MARK: Loan payments and their reminder

    private func store() throws -> (PersistenceService, LiabilityRepository) {
        let p = try PersistenceService(inMemory: true)
        return (p, LiabilityRepository(context: p.context, calendar: calendar))
    }

    private func loan(_ frequency: LoanPaymentFrequency, next: Date) -> LoanRecord {
        LoanRecord(name: "Synthetic loan", kind: .personal, lender: "Example Lender", currencyCode: "USD", interestType: .fixed,
                   rateMilliPercent: 5_000, paymentMinorUnits: 20_000, frequency: frequency, nextPaymentDate: next, createdAt: at(2027, 1, 1))
    }

    func testAQuarterlyLoanAndItsReminderStayInStep() throws {
        let (p, liabilities) = try store()
        let now = at(2027, 1, 10)
        let created = try liabilities.createLoan(loan(.quarterly, next: at(2027, 1, 15)), balanceMinorUnits: 500_000, asOf: at(2027, 1, 1), now: now)
        try liabilities.enableReminder(loanId: created.id, now: now)
        for (i, day) in [at(2027, 1, 15), at(2027, 4, 15)].enumerated() {
            try liabilities.recordPayment(LoanPaymentDraft(loanId: created.id, amountMinorUnits: 20_000, date: day), now: day)
            let bill = try XCTUnwrap(try p.context.fetch(FetchDescriptor<RecurringBill>()).first)
            let next = try XCTUnwrap(try liabilities.loan(id: created.id)?.nextPaymentDate)
            XCTAssertEqual(ymd(next), ["2027-4-15", "2027-7-15"][i])
            XCTAssertEqual(ymd(bill.nextDueDate), ymd(next), "a 91-day step put the reminder a day later each quarter")
        }
    }

    func testAMonthEndLoanAndItsReminderKeepTheSameDate() throws {
        let (p, liabilities) = try store()
        let now = at(2027, 1, 20)
        let created = try liabilities.createLoan(loan(.monthly, next: at(2027, 1, 31)), balanceMinorUnits: 500_000, asOf: at(2027, 1, 1), now: now)
        try liabilities.enableReminder(loanId: created.id, now: now)
        for day in [at(2027, 1, 31), at(2027, 2, 28)] {
            try liabilities.recordPayment(LoanPaymentDraft(loanId: created.id, amountMinorUnits: 20_000, date: day), now: day)
        }
        let bill = try XCTUnwrap(try p.context.fetch(FetchDescriptor<RecurringBill>()).first)
        let next = try XCTUnwrap(try liabilities.loan(id: created.id)?.nextPaymentDate)
        XCTAssertEqual(ymd(bill.nextDueDate), ymd(next), "the reminder used to say the 31st while the loan said the 28th")
    }

    func testABillOnAnotherDayKeepsItsOwnSchedule() throws {
        let (p, liabilities) = try store()
        let now = at(2027, 1, 10)
        let created = try liabilities.createLoan(loan(.monthly, next: at(2027, 1, 15)), balanceMinorUnits: 500_000, asOf: at(2027, 1, 1), now: now)
        let bill = RecurringBill(title: "Synthetic bill", expectedAmountMinorUnits: 20_000, currencyCode: "USD", recurrenceRule: .monthly,
                                 nextDueDate: at(2027, 1, 20))
        p.context.insert(bill)
        try p.context.save()
        try liabilities.enableReminder(loanId: created.id, existingBillId: bill.id, now: now)
        try liabilities.recordPayment(LoanPaymentDraft(loanId: created.id, amountMinorUnits: 20_000, date: at(2027, 1, 15)), now: now)
        XCTAssertEqual(ymd(bill.nextDueDate), "2027-2-20")
    }

    // MARK: Undo

    func testUndoingALoanPaymentReleasesWhatWasLinkedToIt() throws {
        let (p, liabilities) = try store()
        let now = at(2027, 1, 10)
        let created = try liabilities.createLoan(loan(.monthly, next: at(2027, 1, 15)), balanceMinorUnits: 500_000, asOf: at(2027, 1, 1), now: now)
        let recorded = try liabilities.recordPayment(LoanPaymentDraft(loanId: created.id, amountMinorUnits: 20_000, date: at(2027, 1, 15)), now: now)
        let splits = SplitRepository(context: p.context)
        let person = try splits.addPerson(name: "Sample Person")
        // 2.2 and earlier allowed a loan payment to be split. That is refused now, so the stored row stands in for one.
        XCTAssertThrowsError(try splits.setSplit(transaction: recorded.transaction, shares: [person.id: 5_000]))
        p.context.insert(TransactionSplit(transactionId: recorded.transaction.id, personId: person.id, shareMinorUnits: 5_000))
        try p.context.save()
        let subscriptions = SubscriptionRepository(context: p.context)
        let type = try subscriptions.addType(name: "Synthetic type")
        try subscriptions.setType(type.id, for: recorded.transaction.id)

        try liabilities.undo(recorded)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<LoanPayment>()), 0)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<TransactionClassification>()), 0)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<TransactionSplit>()), 0, "no split share is left on a deleted transaction")
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<SubscriptionLink>()), 0)
        XCTAssertEqual(ymd(try XCTUnwrap(try liabilities.loan(id: created.id)?.nextPaymentDate)), "2027-1-15")
        XCTAssertTrue(try liabilities.integrityIssues().isEmpty)
    }
}
