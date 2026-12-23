import Foundation
import XCTest
@testable import TallySeam

/// Sentences people give Siri, through the same reader as Tally Voice: the everyday ones, other word orders, currencies,
/// refunds, transfers, card payments, family support, subscriptions, relative days, unclear amounts and none at all.
/// A value that wasn't said is never filled in. Synthetic sentences only.
final class SiriSentenceTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    /// Friday 11 December 2026, 3 PM in Chicago.
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 15))! }

    private struct Reading: Equatable, CustomStringConvertible {
        var amount: Int64?
        var amountState = CaptureFieldState.clearlyDetected
        var currency: String? = "USD"
        var event: CaptureEventKind? = .expense
        var eventState = CaptureFieldState.clearlyDetected
        var name: String?
        var thing: String?
        var category: String?
        /// Days before today when a day was said; nil when today is only suggested.
        var daysAgo: Int?

        var description: String {
            "\(amount.map { String($0) } ?? "no amount") \(amountState) \(currency ?? "?") \(event.map { "\($0)" } ?? "?") \(eventState) name=\(name ?? "-") thing=\(thing ?? "-") category=\(category ?? "-") daysAgo=\(daysAgo.map(String.init) ?? "-")"
        }
    }

    private func read(_ text: String, currency: String = "USD") -> [VoiceCandidate] {
        VoiceTransactionParser.parse(text, context: VoiceParseContext(defaultCurrency: currency, now: now, calendar: cal, source: .siri)).candidates
    }

    private func reading(_ c: VoiceCandidate) -> Reading {
        let e = c.extraction
        var daysAgo: Int?
        if e.date.state == .clearlyDetected, let day = e.date.value {
            daysAgo = cal.dateComponents([.day], from: cal.startOfDay(for: day), to: cal.startOfDay(for: now)).day
        }
        return Reading(amount: e.amount.value?.minorUnits, amountState: e.amount.state, currency: e.currency.value, event: e.event.value,
                       eventState: e.event.state, name: e.counterparty.value, thing: c.itemDescription, category: c.categoryHint, daysAgo: daysAgo)
    }

    private func check(_ cases: [(String, Reading)], file: StaticString = #filePath, line: UInt = #line) {
        for (text, expected) in cases {
            let found = read(text)
            XCTAssertEqual(found.count, 1, "one payment in “\(text)”", file: file, line: line)
            guard let first = found.first else { continue }
            XCTAssertEqual(reading(first), expected, text, file: file, line: line)
            XCTAssertEqual(first.extraction.source, .siri, text, file: file, line: line)
        }
    }

    // MARK: The six everyday sentences

    func testTheSixEverydaySentences() throws {
        check([
            ("Spent 25 dollars at Walmart.", Reading(amount: 2_500, name: "Walmart")),
            ("Paid 120 dollars for electricity.", Reading(amount: 12_000, thing: "Electricity", category: "Utilities")),
            ("Received 2500 dollars salary.", Reading(amount: 250_000, event: .income, thing: "Salary", category: "Salary")),
            ("Spent 15 dollars on lunch yesterday.", Reading(amount: 1_500, thing: "Lunch", category: "Restaurants", daysAgo: 1)),
            ("Sent 500 dollars to my family.", Reading(amount: 50_000, event: .familySupport, eventState: .needsConfirmation, name: "Family", category: "Family")),
            ("Paid 20 dollars for a monthly subscription.", Reading(amount: 2_000, thing: "Monthly Subscription", category: "Subscriptions")),
        ])
        XCTAssertEqual(read("Paid 120 dollars for electricity.").first?.recurring, .bill)
        XCTAssertEqual(read("Paid 20 dollars for a monthly subscription.").first?.recurring, .subscription)
        XCTAssertNil(read("Spent 25 dollars at Walmart.").first?.recurring)
        // Said as done, and only the day still waits when none was said.
        for text in ["Spent 25 dollars at Walmart.", "Received 2500 dollars salary."] {
            let e = try XCTUnwrap(read(text).first).extraction
            XCTAssertEqual(e.status.value, .completed)
            XCTAssertEqual(e.status.state, .clearlyDetected)
            XCTAssertEqual(e.date.state, .needsConfirmation, "today is only suggested")
        }
    }

    // MARK: Other word orders

    func testOtherWordOrders() {
        check([
            ("At Walmart I spent 25 dollars", Reading(amount: 2_500, name: "Walmart")),
            ("Yesterday I spent 15 dollars on lunch", Reading(amount: 1_500, thing: "Lunch", category: "Restaurants", daysAgo: 1)),
            ("Last Friday I paid 60 euros for groceries at Lidl", Reading(amount: 6_000, currency: "EUR", name: "Lidl", thing: "Groceries", category: "Groceries", daysAgo: 7)),
            ("Paid rent 1500 dollars", Reading(amount: 150_000, thing: "Rent", category: "Housing")),
            ("Paid the electric bill 120 dollars", Reading(amount: 12_000, thing: "Electric Bill", category: "Utilities")),
            ("Paid Comcast 80 dollars", Reading(amount: 8_000, thing: "Comcast")),
            ("Comcast charged me 80 dollars", Reading(amount: 8_000, name: "Comcast")),
            ("Bought 2 tickets for 30 dollars", Reading(amount: 3_000, thing: "2 Tickets", category: "Entertainment")),
            ("Paid 40 dollars for 3 pizzas", Reading(amount: 4_000, thing: "3 Pizzas")),
            ("Spent 20 dollars worth of gas", Reading(amount: 2_000, thing: "Gas", category: "Fuel")),
            ("Paid Dr. Lee 90 dollars", Reading(amount: 9_000, thing: "Dr. Lee")),
            ("Paid tuition 1200 dollars for my son", Reading(amount: 120_000, thing: "Tuition", category: "Education")),
        ])
        // Without a verb the type is only suggested.
        check([
            ("Coffee 5 dollars", Reading(amount: 500, eventState: .needsConfirmation, thing: "Coffee", category: "Restaurants")),
            ("Coffee at Blue Bottle 5 dollars", Reading(amount: 500, eventState: .needsConfirmation, name: "Blue Bottle", thing: "Coffee", category: "Restaurants")),
            ("$25 Walmart", Reading(amount: 2_500, eventState: .needsConfirmation, thing: "Walmart")),
            ("Haircut 40 dollars", Reading(amount: 4_000, eventState: .needsConfirmation, thing: "Haircut")),
            ("Dinner for two 80 dollars", Reading(amount: 8_000, eventState: .needsConfirmation, thing: "Dinner", category: "Restaurants")),
        ])
    }

    // MARK: Currencies

    func testCurrencies() {
        check([
            ("Paid 85 pounds for the water bill on Monday", Reading(amount: 8_500, currency: "GBP", thing: "Water Bill", category: "Utilities", daysAgo: 4)),
            ("Spent 1,500 yen at the ramen shop", Reading(amount: 1_500, currency: "JPY", name: "Ramen Shop")),
            ("Sent 20,000 rupees to my parents in India", Reading(amount: 2_000_000, currency: "INR", event: .familySupport, eventState: .needsConfirmation, name: "Parents", category: "Family")),
            ("Spent 25 Canadian dollars at Tim Hortons", Reading(amount: 2_500, currency: "CAD", name: "Tim Hortons")),
            ("Paid 1 lakh rupees for tuition", Reading(amount: 10_000_000, currency: "INR", thing: "Tuition", category: "Education")),
            ("Spent 99 cents on an app", Reading(amount: 99, thing: "App")),
            // A currency that isn't read is never swapped for the default.
            ("Paid 100 dirhams for parking", Reading(amount: nil, amountState: .notFound, currency: nil, thing: "Parking", category: "Transportation")),
        ])
    }

    // MARK: Income and refunds

    func testIncomeAndRefunds() {
        check([
            ("I got paid 2500 dollars", Reading(amount: 250_000, event: .income)),
            ("Got my paycheck of 1800 dollars today", Reading(amount: 180_000, event: .income, thing: "Paycheck", category: "Salary", daysAgo: 0)),
            ("Received 500 dollars from my mom", Reading(amount: 50_000, event: .income, eventState: .needsConfirmation, name: "Mom", category: "Family")),
            ("My boss paid me 500 dollars", Reading(amount: 50_000, event: .income, eventState: .needsConfirmation, name: "Boss")),
            ("Got 75 dollars interest from Chase", Reading(amount: 7_500, event: .income, name: "Chase", thing: "Interest", category: "Interest")),
            ("Received a refund of 30 dollars from Amazon", Reading(amount: 3_000, event: .refund, name: "Amazon")),
            ("Amazon refunded me 30 dollars", Reading(amount: 3_000, event: .refund, name: "Amazon")),
            ("Returned shoes to Target for 45 dollars", Reading(amount: 4_500, event: .refund, name: "Target", thing: "Shoes", category: "Shopping")),
        ])
        let work = read("Got reimbursed 80 dollars by work").first
        XCTAssertEqual(work?.extraction.counterparty.value, "Work")
        XCTAssertNil(work?.accounts.method, "who paid isn't how it was paid")
    }

    // MARK: Transfers, card payments and cash

    func testTransfersCardPaymentsAndCashArentSpending() {
        check([
            ("Transferred 300 dollars from checking to savings", Reading(amount: 30_000, event: .internalTransfer)),
            ("Paid my credit card 200 dollars", Reading(amount: 20_000, event: .cardRepayment)),
            ("Paid 200 dollars on my credit card bill", Reading(amount: 20_000, event: .cardRepayment)),
            ("Withdrew 100 dollars from the ATM", Reading(amount: 10_000, event: .internalTransfer, eventState: .needsConfirmation, thing: "Cash Withdrawal")),
            ("Received 100 dollars from my savings", Reading(amount: 10_000, event: .internalTransfer, eventState: .needsConfirmation)),
            // Neither spending nor income: the type is left for the user.
            ("Loaned 200 dollars to Sam", Reading(amount: 20_000, event: nil, eventState: .notFound, name: "Sam")),
            ("Borrowed 200 dollars from Sam", Reading(amount: 20_000, event: nil, eventState: .notFound, name: "Sam")),
            ("Took out a loan of 5000 dollars", Reading(amount: 500_000, event: nil, eventState: .notFound)),
            // A loan or debt payment is only suggested as an expense.
            ("Paid my car loan 350 dollars", Reading(amount: 35_000, eventState: .needsConfirmation, thing: "Car Loan")),
            ("Paid back 50 dollars to Sam", Reading(amount: 5_000, eventState: .needsConfirmation, name: "Sam")),
        ])
        let bill = read("Paid 200 dollars on my credit card bill").first?.accounts
        XCTAssertEqual(bill?.destination, "credit card", "the card being paid, not the way of paying")
        XCTAssertNil(bill?.method)
        XCTAssertEqual(read("Withdrew 100 dollars from the ATM").first?.accounts.destination, "cash")
    }

    // MARK: How it was paid

    func testHowItWasPaid() {
        let cases: [(String, String?)] = [
            ("Paid 40 dollars cash for a haircut", "cash"),
            ("Spent 40 dollars on gas with my debit card", "debit card"),
            ("Bought gas for $45 at Shell on my Amex", "amex"),
            ("Sent 50 dollars to Priya on Zelle", "zelle"),
            ("Lunch with Priya 32 dollars", nil),
            ("Spent 12 dollars on lunch", nil),
        ]
        for (text, method) in cases { XCTAssertEqual(read(text).first?.accounts.method, method, text) }
        let visa = read("Spent 40 dollars on my Visa card at Target").first
        XCTAssertEqual(visa?.accounts.method, "visa card")
        XCTAssertNil(visa?.itemDescription, "a card isn't what was bought")
    }

    // MARK: Amounts that aren't clear

    func testUnclearAmountsAreLeftToTheUser() {
        for text in ["Spent 20 or 30 dollars at Target", "Spent 20 to 30 dollars at Target", "Spent 20-30 dollars at Target",
                     "Spent between 20 and 30 dollars at Target", "I spent twenty-five fifty at Target"] {
            let found = read(text)
            XCTAssertEqual(found.count, 1, "one payment: \(text)")
            XCTAssertNil(found.first?.extraction.amount.value, "never picked for the user: \(text)")
            XCTAssertEqual(found.first?.extraction.amount.options.count, 2, text)
            XCTAssertEqual(found.first?.extraction.counterparty.value, "Target", text)
        }
        for text in ["Spent about 20 dollars on snacks", "Spent like 20 dollars on snacks", "Spent 20 dollars or so on snacks",
                     "Spent more than 20 dollars on snacks", "Spent almost 20 dollars on snacks"] {
            let amount = read(text).first?.extraction.amount
            XCTAssertEqual(amount?.value?.minorUnits, 2_000, text)
            XCTAssertEqual(amount?.state, .needsConfirmation, "a rough figure is confirmed first: \(text)")
        }
        XCTAssertEqual(read("Spent 45 lunch").first?.extraction.amount.state, .needsConfirmation)
        for text in ["Spent 5k on tuition", "Spent -20 dollars at Target", "Paid 0 dollars at Target", "Spent 12.345 dollars at Target"] {
            XCTAssertNil(read(text).first?.extraction.amount.value, text)
        }
    }

    func testNumbersInNamesAndTimesAreNeverAmounts() {
        check([
            ("Spent 25 dollars at 7-Eleven", Reading(amount: 2_500, name: "7-Eleven")),
            ("Spent 25 dollars at seven eleven", Reading(amount: 2_500, name: "7-Eleven")),
            ("Spent 12 dollars at Five Guys", Reading(amount: 1_200, name: "Five Guys")),
            ("Spent 30 dollars at Forever 21", Reading(amount: 3_000, name: "Forever 21")),
            ("Spent 20 dollars at 7", Reading(amount: 2_000)),
        ])
        XCTAssertFalse(VoiceTransactionParser.mentionsAmount("Groceries at 7-Eleven"))
        let two = read("Spent 20 dollars at Target and 15 at Walgreens")
        XCTAssertEqual(two.compactMap { $0.extraction.amount.value?.minorUnits }, [2_000, 1_500], "two payments stay two")
    }

    // MARK: No amount, and words that aren't entries

    func testNoAmountIsNeverMadeUp() {
        for text in ["Spent money at Target", "Paid for groceries", "Got a refund from Target", "Bought groceries"] {
            XCTAssertNil(read(text).first?.extraction.amount.value, text)
            XCTAssertFalse(VoiceTransactionParser.mentionsAmount(text), text)
        }
        XCTAssertTrue(read("Lunch at Chipotle").isEmpty)
    }

    func testQuestionsAreNotEntriesAndGetNoAnswer() {
        for text in ["What's my balance", "What is my balance?", "How much did I spend at Walmart?", "How many entries do I have?", "Show me my balance"] {
            let result = VoiceTransactionParser.parse(text, context: VoiceParseContext(defaultCurrency: "USD", now: now, calendar: cal))
            XCTAssertTrue(result.isQuestion, text)
            XCTAssertTrue(result.candidates.isEmpty, text)
            XCTAssertEqual(result.notices, ["TallySeam only takes down entries here. It doesn't answer questions about your money."])
        }
    }

    func testPlansAndFailedPaymentsStillArentDone() {
        let cases: [(String, CapturePaymentStatus)] = [
            ("Need to pay rent 1200 dollars tomorrow", .planned), ("Will pay 20 dollars tomorrow", .planned),
            ("My payment of 40 dollars to Comcast failed", .failed), ("Pay 120 dollars for electricity", .unknown),
            ("Paid Will 20 dollars", .completed),
        ]
        for (text, status) in cases { XCTAssertEqual(read(text).first?.extraction.status.value, status, text) }
        XCTAssertEqual(read("Paid Will 20 dollars").first?.itemDescription, "Will", "a person, not a plan")
        XCTAssertEqual(read("Need to pay rent 1200 dollars tomorrow").first?.itemDescription, "Rent")
    }

    func testACodeIsNeverATitleOrAnAmount() {
        let found = read("My PIN is 4321 and I spent 20 dollars at Target")
        XCTAssertEqual(found.map { reading($0) }, [Reading(amount: 2_000, name: "Target")])
    }
}
