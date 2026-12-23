import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Loans & Debts › Check Records: every kind of disagreement is found, records that agree are never called wrong, and
/// checking changes nothing. The broken links are written straight into the store, because the app can't make them.
/// Synthetic data only.
@MainActor
final class LoanRecordCheckTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: 2027, month: month, day: day, hour: hour))!
    }
    private var now: Date { at(3, 20) }

    private struct Store {
        let persistence: PersistenceService
        let liabilities: LiabilityRepository
        let transactions: TransactionRepository
        @MainActor var context: ModelContext { persistence.context }
    }

    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        return Store(persistence: p, liabilities: LiabilityRepository(context: p.context, calendar: calendar), transactions: TransactionRepository(context: p.context))
    }

    // MARK: Rows, written without the repositories

    private func money(_ amount: Int64 = 24_000, _ type: TransactionType = .expense, day: Date? = nil, currency: String = "USD", title: String = "Transfer out",
                       refund: Bool = false, in s: Store) -> UUID {
        let date = day ?? at(3, 2)
        let r = TransactionRecord(transactionDate: date, createdAt: date, updatedAt: date, amountMinorUnits: amount, currencyCode: currency, title: title,
                                  transactionType: type, isRefund: refund)
        s.context.insert(MoneyTransaction(record: r))
        return r.id
    }

    private func loan(_ name: String = "Car loan", kind: LoanKind = .auto, lender: String = "Northwind Auto Finance", currency: String = "USD", card: UUID? = nil,
                      status: LoanStatus = .active, reported: Bool = true, in s: Store) -> UUID {
        let r = LoanRecord(name: name, kind: kind, lender: lender, currencyCode: currency, interestType: .fixed, rateMilliPercent: 6_000, cardPaymentMethodId: card,
                           status: status, createdAt: at(1, 1))
        s.context.insert(LoanAccount(record: r))
        if reported {
            s.context.insert(LoanBalanceEvent(record: LoanBalanceEventRecord(loanId: r.id, date: at(1, 1), kind: .reportedBalance, amountMinorUnits: 900_000, createdAt: at(1, 1))))
        }
        return r.id
    }

    private func payment(_ loan: UUID, _ transaction: UUID, _ parts: LoanAllocation? = nil, in s: Store) {
        s.context.insert(LoanPayment(record: LoanPaymentRecord(loanId: loan, transactionId: transaction, allocation: parts, createdAt: now)))
    }

    private func purpose(_ p: TransactionPurpose, _ transaction: UUID, loan: UUID? = nil, debt: UUID? = nil, linked: UUID? = nil, in s: Store) {
        s.context.insert(TransactionClassification(record: TransactionClassificationRecord(transactionId: transaction, purpose: p, loanId: loan, personalDebtId: debt,
                                                                                           linkedTransactionId: linked, confirmedAt: now)))
    }

    private func debt(_ direction: PersonalDebtDirection = .lent, _ person: String = "Sam", amount: Int64 = 30_000, currency: String = "USD", day: Date? = nil,
                      transaction: UUID? = nil, closed: Bool = false, in s: Store) -> UUID {
        var r = PersonalDebtRecord(direction: direction, counterparty: person, originalMinorUnits: amount, currencyCode: currency, date: day ?? at(2, 1),
                                   transactionId: transaction, createdAt: now)
        if closed { r.closedAt = now }
        s.context.insert(PersonalDebt(record: r))
        return r.id
    }

    private func entry(_ debt: UUID, _ kind: PersonalDebtEntryKind = .repayment, amount: Int64 = 5_000, transaction: UUID? = nil, in s: Store) {
        s.context.insert(PersonalDebtEntry(record: PersonalDebtEntryRecord(debtId: debt, kind: kind, amountMinorUnits: amount, date: at(3, 2), transactionId: transaction,
                                                                           createdAt: now)))
    }

    /// Saves what was broken, checks it the way the screen does and returns the findings.
    private func check(_ s: Store) throws -> LoanRecordReport {
        try s.context.save()
        let report = try LoanRecordCheck.run(container: s.persistence.container, calendar: calendar, now: now)
        XCTAssertEqual(report, try s.liabilities.recordReport(now: now), "The repository's own check agrees.")
        XCTAssertEqual(try s.liabilities.integrityIssues(), report.problems.map(\.kind.explanation))
        XCTAssertEqual(Set(report.issues.map(\.id)).count, report.issues.count, "Nothing is reported twice.")
        return report
    }

    private func expect(_ kinds: [LoanRecordIssueKind], line: UInt = #line, _ make: (Store) throws -> [LoanRecordReference.Target]?) throws {
        let s = try makeStore()
        let targets = try make(s)
        let report = try check(s)
        XCTAssertEqual(report.issues.map(\.kind), kinds, line: line)
        if let targets { XCTAssertEqual(Set(report.issues.first?.records.map(\.target) ?? []), Set(targets), line: line) }
    }

    // MARK: Nothing to find

    func testAnEmptyStoreHasNothingToCheck() throws {
        let report = try check(try makeStore())
        XCTAssertTrue(report.isAllGood)
        XCTAssertTrue(report.checked.isEmpty)
        XCTAssertEqual(CheckRecordsText.headline(report), "Nothing to check yet")
    }

    /// Everything the app itself records agrees, through every kind of entry, edit and removal.
    func testWhatTheAppRecordsAlwaysAgrees() throws {
        let s = try makeStore()
        let car = try s.liabilities.createLoan(LoanRecord(name: "Car loan", kind: .auto, lender: "Northwind Auto Finance", currencyCode: "USD", interestType: .fixed,
                                                          rateMilliPercent: 6_000, createdAt: now), balanceMinorUnits: 900_000, asOf: at(1, 1), now: now)
        for (day, parts) in [(at(2, 1), LoanAllocation(principalMinorUnits: 20_000, interestMinorUnits: 4_000)), (at(3, 1), nil)] {
            _ = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: car.id, amountMinorUnits: 24_000, date: day, allocation: parts), now: now)
        }
        for direction in PersonalDebtDirection.allCases {
            let start = money(30_000, direction == .lent ? .expense : .income, in: s), back = money(10_000, direction == .lent ? .income : .expense, in: s)
            let interest = money(500, direction == .lent ? .income : .expense, in: s)
            try s.context.save()
            let d = try s.liabilities.createDebt(PersonalDebtRecord(direction: direction, counterparty: "Sam", originalMinorUnits: 1, currencyCode: "USD", date: now,
                                                                    transactionId: start, createdAt: now), now: now)
            for (kind, id) in [(PersonalDebtEntryKind.repayment, back), (.interest, interest)] {
                _ = try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: d.id, kind: kind, amountMinorUnits: 1, date: now, transactionId: id, createdAt: now), now: now)
            }
            _ = try s.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: d.id, kind: .forgiven, amountMinorUnits: 20_000, date: now, createdAt: now), now: now)
        }
        let dinner = money(10_000, in: s), refund = money(6_000, .income, in: s), received = money(50_000, .income, in: s)
        try s.context.save()
        try s.liabilities.classify(TransactionClassificationRecord(transactionId: refund, purpose: .reimbursement, linkedTransactionId: dinner, confirmedAt: now), now: now)
        try s.liabilities.classify(TransactionClassificationRecord(transactionId: received, purpose: .loanDisbursement, loanId: car.id, confirmedAt: now), now: now)

        let report = try check(s)
        XCTAssertEqual(report.issues, [])
        XCTAssertEqual(report.checked, .init(loans: 1, payments: 2, debts: 2, purposes: 10))
        XCTAssertEqual(CheckRecordsText.headline(report), "Everything agrees")
        XCTAssertEqual(CheckRecordsText.detail(report), "1 loan, 2 loan payments, 2 records of money lent or borrowed and 10 purposes checked.")

        try s.transactions.delete(id: refund)
        try s.transactions.delete(id: dinner)
        XCTAssertEqual(try check(s).issues, [])
    }

    // MARK: Missing loans

    func testMissingLoans() throws {
        let gone = UUID()
        try expect([.paymentLoanMissing]) { s in
            let t = money(in: s)
            payment(gone, t, in: s)
            purpose(.loanPayment, t, loan: gone, in: s)
            return [.transaction(t), .loan(gone)]
        }
        try expect([.purposeLoanMissing]) { s in
            let t = money(50_000, .income, in: s)
            purpose(.loanDisbursement, t, loan: gone, in: s)
            return [.transaction(t), .loan(gone)]
        }
        try expect([.purposeWithoutLoan]) { s in
            let t = money(50_000, .income, in: s)
            purpose(.loanDisbursement, t, in: s)
            return [.transaction(t)]
        }
        try expect([.balanceLoanMissing, .rateLoanMissing]) { s in
            // Two balances of one missing loan are one finding.
            for day in [1, 2] {
                s.context.insert(LoanBalanceEvent(record: LoanBalanceEventRecord(loanId: gone, date: at(2, day), kind: .reportedBalance, amountMinorUnits: 1, createdAt: now)))
            }
            s.context.insert(LoanRateChange(record: LoanRateChangeRecord(loanId: gone, effectiveDate: at(2, 1), rateMilliPercent: 5_000, createdAt: now)))
            return [.loan(gone)]
        }
    }

    // MARK: Missing transactions

    func testMissingTransactions() throws {
        let gone = UUID()
        try expect([.paymentTransactionMissing]) { s in
            let l = loan(in: s)
            payment(l, gone, in: s)
            purpose(.loanPayment, gone, loan: l, in: s)
            return [.loan(l), .transaction(gone)]
        }
        try expect([.purposeTransactionMissing]) { s in
            purpose(.giftGiven, gone, in: s)
            return [.transaction(gone)]
        }
        try expect([.debtTransactionMissing]) { s in
            let d = debt(transaction: gone, in: s)
            purpose(.moneyLent, gone, debt: d, in: s)
            return [.debt(d), .transaction(gone)]
        }
        try expect([.entryTransactionMissing]) { s in
            let d = debt(in: s)
            entry(d, transaction: gone, in: s)
            return [.debt(d), .transaction(gone)]
        }
        try expect([.balanceTransactionMissing]) { s in
            let l = loan(in: s)
            s.context.insert(LoanBalanceEvent(record: LoanBalanceEventRecord(loanId: l, date: at(2, 1), kind: .disbursement, amountMinorUnits: 100, linkedTransactionId: gone,
                                                                             createdAt: now)))
            return [.loan(l), .transaction(gone)]
        }
        try expect([.linkedExpenseMissing]) { s in
            let t = money(1_000, .income, in: s)
            purpose(.reimbursement, t, linked: gone, in: s)
            return [.transaction(t), .transaction(gone)]
        }
    }

    // MARK: Payments and breakdowns

    func testOneTransactionLinkedTwice() throws {
        try expect([.transactionPaysTwice]) { s in
            let l = loan(in: s), t = money(in: s)
            for _ in 0..<2 { payment(l, t, in: s) }
            purpose(.loanPayment, t, loan: l, in: s)
            return [.transaction(t), .loan(l)]
        }
        try expect([.transactionPaysTwice, .paymentNotMarked]) { s in
            let a = loan("Car loan", in: s), b = loan("Student loan", kind: .student, in: s), t = money(in: s)
            payment(a, t, in: s)
            payment(b, t, in: s)
            purpose(.loanPayment, t, loan: a, in: s)
            return [.transaction(t), .loan(a), .loan(b)]
        }
        try expect([.transactionPaysLoanAndPerson]) { s in
            let l = loan(in: s), t = money(30_000, in: s)
            payment(l, t, in: s)
            purpose(.loanPayment, t, loan: l, in: s)
            let d = debt(transaction: t, in: s)
            return [.transaction(t), .loan(l), .debt(d)]
        }
    }

    func testABreakdownThatDoesNotAddUp() throws {
        for parts in [LoanAllocation(principalMinorUnits: 20_000), LoanAllocation(principalMinorUnits: 25_000), LoanAllocation(principalMinorUnits: 25_000, interestMinorUnits: -1_000)] {
            try expect([.breakdownDoesNotAddUp]) { s in
                let l = loan(in: s), t = money(24_000, in: s)
                payment(l, t, parts, in: s)
                purpose(.loanPayment, t, loan: l, in: s)
                return [.transaction(t), .loan(l)]
            }
        }
        // No breakdown yet is not a fault.
        try expect([]) { s in
            let l = loan(in: s), t = money(24_000, in: s)
            payment(l, t, in: s)
            purpose(.loanPayment, t, loan: l, in: s)
            return nil
        }
    }

    // MARK: Purposes

    func testPurposesOfLoanPayments() throws {
        try expect([.paymentNotMarked]) { s in
            let l = loan(in: s), t = money(in: s)
            payment(l, t, in: s)
            return [.transaction(t), .loan(l)]
        }
        try expect([.paymentNotMarked]) { s in
            let l = loan(in: s), t = money(in: s)
            payment(l, t, in: s)
            purpose(.expense, t, in: s)
            return [.transaction(t), .loan(l)]
        }
        try expect([.markedWithoutPayment]) { s in
            let l = loan(in: s), t = money(in: s)
            purpose(.loanPayment, t, loan: l, in: s)
            return [.transaction(t), .loan(l)]
        }
        for (type, refund) in [(TransactionType.income, false), (.expense, true), (.adjustment, false)] {
            try expect([.paymentNotMoneyOut]) { s in
                let l = loan(in: s), t = money(24_000, type, refund: refund, in: s)
                payment(l, t, in: s)
                purpose(.loanPayment, t, loan: l, in: s)
                return [.transaction(t), .loan(l)]
            }
        }
    }

    func testOtherPurposes() throws {
        try expect([.transactionHasTwoPurposes]) { s in
            let t = money(in: s)
            purpose(.expense, t, in: s)
            purpose(.giftGiven, t, in: s)
            return [.transaction(t)]
        }
        try expect([.purposeDoesNotFit]) { s in
            let t = money(24_000, .income, in: s)
            purpose(.giftGiven, t, in: s)
            return [.transaction(t)]
        }
        try expect([.debtPurposeDiffers]) { s in
            let t = money(30_000, in: s), d = debt(transaction: t, in: s)
            purpose(.expense, t, in: s)
            return [.debt(d), .transaction(t)]
        }
        try expect([.debtPurposeDiffers]) { s in
            // Marked as a repayment, but for someone else's record.
            let t = money(5_000, .income, in: s), d = debt(in: s), other = debt(.lent, "Alex", in: s)
            entry(d, transaction: t, in: s)
            purpose(.loanRepaymentReceived, t, debt: other, in: s)
            return [.debt(d), .transaction(t)]
        }
        try expect([.purposeWithoutDebt]) { s in
            let t = money(in: s)
            purpose(.moneyLent, t, in: s)
            return [.transaction(t)]
        }
        try expect([.purposeNotInHistory]) { s in
            let t = money(5_000, .income, in: s), d = debt(in: s)
            purpose(.loanRepaymentReceived, t, debt: d, in: s)
            return [.transaction(t), .debt(d)]
        }
        try expect([.linkedExpenseNotAnExpense]) { s in
            let t = money(1_000, .income, in: s), pay = money(9_000, .income, in: s)
            purpose(.reimbursement, t, linked: pay, in: s)
            return [.transaction(t), .transaction(pay)]
        }
    }

    // MARK: Currencies

    func testCurrencies() throws {
        try expect([.paymentCurrencyDiffers]) { s in
            let l = loan(currency: "EUR", in: s), t = money(in: s)
            payment(l, t, in: s)
            purpose(.loanPayment, t, loan: l, in: s)
            return [.transaction(t), .loan(l)]
        }
        try expect([.loanMoneyCurrencyDiffers]) { s in
            let l = loan(currency: "EUR", in: s), t = money(24_000, .income, in: s)
            purpose(.loanDisbursement, t, loan: l, in: s)
            return [.transaction(t), .loan(l)]
        }
        try expect([.debtCurrencyDiffers]) { s in
            // The amounts can't be compared across currencies, so only the currency is reported.
            let t = money(28_000, currency: "EUR", in: s), d = debt(transaction: t, in: s)
            purpose(.moneyLent, t, debt: d, in: s)
            return [.debt(d), .transaction(t)]
        }
        try expect([.reimbursementCurrencyDiffers]) { s in
            let t = money(1_000, .income, currency: "EUR", in: s), dinner = money(9_000, in: s)
            purpose(.reimbursement, t, linked: dinner, in: s)
            return [.transaction(t), .transaction(dinner)]
        }
    }

    // MARK: Balances

    func testALoanNeedsAReportedBalance() throws {
        try expect([.noReportedBalance]) { s in
            let l = loan(reported: false, in: s)
            // Another kind of balance change is not a balance.
            s.context.insert(LoanBalanceEvent(record: LoanBalanceEventRecord(loanId: l, date: at(2, 1), kind: .chargeAdded, amountMinorUnits: 100, createdAt: now)))
            return [.loan(l)]
        }
    }

    // MARK: Money lent and borrowed

    func testMoneyLentAndBorrowed() throws {
        let gone = UUID()
        try expect([.entryDebtMissing]) { s in entry(gone, in: s); return [.debt(gone)] }
        try expect([.purposeDebtMissing]) { s in
            let t = money(in: s)
            purpose(.moneyLent, t, debt: gone, in: s)
            return [.transaction(t), .debt(gone)]
        }
        try expect([.debtTransactionUsedTwice]) { s in
            let t = money(5_000, .income, in: s), d = debt(in: s)
            for _ in 0..<2 { entry(d, transaction: t, in: s) }
            purpose(.loanRepaymentReceived, t, debt: d, in: s)
            return [.transaction(t), .debt(d)]
        }
        try expect([.debtAmountDiffers]) { s in
            let t = money(29_000, in: s), d = debt(transaction: t, in: s)
            purpose(.moneyLent, t, debt: d, in: s)
            return [.debt(d), .transaction(t)]
        }
        try expect([.debtAmountDiffers]) { s in
            let t = money(4_999, .income, in: s), d = debt(in: s)
            entry(d, transaction: t, in: s)
            purpose(.loanRepaymentReceived, t, debt: d, in: s)
            return [.debt(d), .transaction(t)]
        }
        try expect([.debtPaidBackTooMuch]) { s in
            let d = debt(in: s)
            entry(d, .increase, amount: 1_000, in: s)
            entry(d, .repayment, amount: 21_000, in: s)
            entry(d, .forgiven, amount: 10_001, in: s)
            return [.debt(d)]
        }
        // Interest is on top, so it never makes a debt overpaid.
        try expect([]) { s in
            let d = debt(in: s)
            entry(d, .repayment, amount: 30_000, in: s)
            entry(d, .interest, amount: 2_000, in: s)
            return nil
        }
    }

    // MARK: The same debt twice

    func testTheSameDebtTwice() throws {
        try expect([.cardTrackedTwice]) { s in
            let card = UUID()
            let a = loan("Rewards card", kind: .creditCard, card: card, in: s), b = loan("Card debt", kind: .creditCard, card: card, in: s)
            return [.loan(a), .loan(b)]
        }
        try expect([.possibleSameLoan]) { s in
            let a = loan("Car loan", in: s), b = loan(" car  LOAN", in: s)
            return [.loan(a), .loan(b)]
        }
        try expect([.possibleSameDebt]) { s in
            let a = debt(day: at(2, 1, 9), in: s), b = debt(.lent, "sam", day: at(2, 1, 20), in: s)
            return [.debt(a), .debt(b)]
        }
        try expect([.possibleLoanAndDebt]) { s in
            let l = loan("From Alex", kind: .friendsAndFamily, lender: "Alex", in: s), d = debt(.borrowed, "alex", amount: 100, in: s)
            return [.loan(l), .debt(d)]
        }
        try expect([.possibleSamePayment]) { s in
            let l = loan(in: s), a = money(day: at(3, 2, 8), in: s), b = money(day: at(3, 2, 21), in: s)
            for t in [a, b] {
                payment(l, t, in: s)
                purpose(.loanPayment, t, loan: l, in: s)
            }
            return [.loan(l), .transaction(a), .transaction(b)]
        }
    }

    func testRecordsThatAreReallyDifferentAreNotCalledCopies() throws {
        try expect([]) { s in
            _ = loan("Car loan", in: s)
            _ = loan("Car loan", currency: "EUR", in: s)
            _ = loan("Car loan", lender: "Lakeside Motors", in: s)
            _ = loan("Car loan", status: .paidOff, in: s)
            _ = debt(day: at(2, 1), in: s)
            _ = debt(day: at(2, 2), in: s)
            _ = debt(amount: 30_001, in: s)
            _ = debt(.borrowed, in: s)
            _ = debt(closed: true, in: s)
            // Two equal amounts to one person on one day, each with its own transaction.
            for _ in 0..<2 {
                let t = money(8_000, day: at(1, 9), in: s), d = debt(.lent, "Robin", amount: 8_000, day: at(1, 9), transaction: t, in: s)
                purpose(.moneyLent, t, debt: d, in: s)
            }
            return nil
        }
    }

    func testRecordsThatLookAlikeAreNotFaults() throws {
        let s = try makeStore()
        _ = loan(in: s)
        _ = loan(in: s)
        let report = try check(s)
        XCTAssertEqual(report.problems, [])
        XCTAssertEqual(report.worthALook.map(\.kind), [.possibleSameLoan])
        XCTAssertFalse(report.isAllGood)
        XCTAssertEqual(try s.liabilities.integrityIssues(), [], "Nothing is broken.")
        XCTAssertEqual(CheckRecordsText.headline(report), "1 thing worth a look")
    }

    // MARK: Names, links and words

    func testAFindingOpensWhatExistsAndSaysWhatDoesNot() throws {
        let s = try makeStore()
        let l = loan("Car loan", in: s), gone = UUID()
        payment(l, gone, in: s)
        let issue = try XCTUnwrap(try check(s).issues.first)
        XCTAssertEqual(issue.subject, "Car loan")
        XCTAssertEqual(issue.records.map(\.canBeOpened), [true, false])
        XCTAssertEqual(CheckRecordsText.whyItCannotBeOpened(issue.records[1]), "This transaction no longer exists, so it can't be opened.")
        // Once it is corrected the same finding is gone from the next check.
        try s.context.fetch(FetchDescriptor<LoanPayment>()).forEach { s.context.delete($0) }
        XCTAssertTrue(try check(s).isAllGood)
    }

    /// No amount is ever part of a finding, so there is nothing to hide when amounts are hidden.
    func testFindingsNeverStateAnAmount() throws {
        let s = try makeStore()
        let l = loan(in: s), t = money(987_654, in: s)
        payment(l, t, LoanAllocation(principalMinorUnits: 123_456), in: s)
        let d = debt(amount: 555_555, transaction: t, in: s)
        entry(d, amount: 777_777, in: s)
        let report = try check(s)
        XCTAssertFalse(report.issues.isEmpty)
        let words = report.issues.flatMap { i in [i.subject, i.kind.title, i.kind.explanation, i.kind.advice] + i.records.compactMap(\.name) }
            + [CheckRecordsText.headline(report), CheckRecordsText.detail(report)]
        for text in words { for digits in ["9,876", "9876", "1,234", "1234", "5,555", "5555", "7,777", "7777", "$"] { XCTAssertFalse(text.contains(digits), text) } }
    }

    func testEveryKindIsExplainedInPlainWords() {
        XCTAssertEqual(Set(LoanRecordIssueKind.allCases.map(\.title)).count, LoanRecordIssueKind.allCases.count, "Each has its own title.")
        XCTAssertEqual(Set(LoanRecordIssueKind.allCases.map(\.area)), Set(LoanRecordCheckArea.allCases), "Every part of the check can find something.")
        for kind in LoanRecordIssueKind.allCases {
            XCTAssertFalse(kind.title.hasSuffix("."), kind.rawValue)
            for text in [kind.explanation, kind.advice] {
                XCTAssertTrue(text.hasSuffix("."), text)
                let words = Set(text.lowercased().split { !$0.isLetter }.map(String.init))
                XCTAssertTrue(words.isDisjoint(with: ["row", "rows", "database", "id", "null", "orphan", "error", "invalid"]), text)
            }
        }
        XCTAssertEqual(CheckRecordsText.checked(.init(loans: 2, payments: 1)), "2 loans and 1 loan payment")
        XCTAssertEqual(CheckRecordsText.checked(.init(purposes: 1)), "1 purpose")
    }

    // MARK: Rows from a newer version

    func testRowsFromANewerVersionAreLeftAlone() throws {
        let s = try makeStore()
        let t = money(30_000, in: s), l = loan(in: s), paid = money(in: s)
        let d = debt(transaction: t, in: s)
        entry(d, amount: 40_000, in: s)
        purpose(.moneyLent, t, debt: d, in: s)
        payment(l, paid, in: s)
        purpose(.loanPayment, paid, loan: l, in: s)
        let other = debt(.lent, "Robin", in: s)
        entry(other, amount: 90_000, in: s)
        try s.context.save()
        for c in try s.context.fetch(FetchDescriptor<TransactionClassification>()) { c.purposeRaw = "aPurposeOfTheFuture" }
        try s.context.fetch(FetchDescriptor<PersonalDebt>()).first { $0.id == other }?.directionRaw = "sideways"
        let entries = try s.context.fetch(FetchDescriptor<PersonalDebtEntry>())
        entries.first { $0.debtId == d }?.kindRaw = "swapped"
        let report = try check(s)
        XCTAssertEqual(report.issues, [], "What it means isn't known here, so it isn't called wrong.")
        XCTAssertEqual(report.fromNewerVersion, 4)
        XCTAssertTrue(CheckRecordsText.newerVersion(4).hasPrefix("4 entries were made by a newer version"))
        XCTAssertTrue(CheckRecordsText.newerVersion(1).hasPrefix("1 entry was made by a newer version"))
    }

    // MARK: It only reads

    private struct Everything: Equatable {
        var transactions: [TransactionRecord], loans: [LoanRecord], payments: [LoanPaymentRecord], events: [LoanBalanceEventRecord?], rates: [LoanRateChangeRecord]
        var debts: [PersonalDebtRecord?], entries: [PersonalDebtEntryRecord?], purposes: [TransactionClassificationRecord]
    }

    private func everything(in s: Store) throws -> Everything {
        let c = s.context
        return Everything(
            transactions: try c.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record).sorted { $0.id.uuidString < $1.id.uuidString },
            loans: try c.fetch(FetchDescriptor<LoanAccount>()).map(\.record).sorted { $0.id.uuidString < $1.id.uuidString },
            payments: try c.fetch(FetchDescriptor<LoanPayment>()).map(\.record).sorted { $0.id.uuidString < $1.id.uuidString },
            events: try c.fetch(FetchDescriptor<LoanBalanceEvent>()).sorted { $0.id.uuidString < $1.id.uuidString }.map(\.record),
            rates: try c.fetch(FetchDescriptor<LoanRateChange>()).map(\.record).sorted { $0.id.uuidString < $1.id.uuidString },
            debts: try c.fetch(FetchDescriptor<PersonalDebt>()).sorted { $0.id.uuidString < $1.id.uuidString }.map(\.record),
            entries: try c.fetch(FetchDescriptor<PersonalDebtEntry>()).sorted { $0.id.uuidString < $1.id.uuidString }.map(\.record),
            purposes: try c.fetch(FetchDescriptor<TransactionClassification>()).map(\.record).sorted { $0.id.uuidString < $1.id.uuidString })
    }

    /// A store with something wrong in every area is exactly the same after being checked, however often.
    func testCheckingChangesNothing() async throws {
        let s = try makeStore()
        let gone = UUID(), card = UUID()
        let a = loan(card: card, reported: false, in: s), b = loan(card: card, in: s), t = money(in: s), euros = money(5_000, .income, currency: "EUR", in: s)
        payment(a, t, LoanAllocation(principalMinorUnits: 1), in: s)
        payment(b, t, in: s)
        payment(gone, money(in: s), in: s)
        payment(b, gone, in: s)
        purpose(.giftReceived, t, in: s)
        purpose(.expense, t, in: s)
        let d = debt(amount: 10, transaction: t, in: s)
        entry(d, amount: 5_000, transaction: euros, in: s)
        entry(gone, in: s)
        s.context.insert(LoanRateChange(record: LoanRateChangeRecord(loanId: gone, effectiveDate: at(2, 1), rateMilliPercent: 5_000, createdAt: now)))
        try s.context.save()
        let before = try everything(in: s)

        let saves = Calls()
        let watcher = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { _ in _ = saves.next() }
        defer { NotificationCenter.default.removeObserver(watcher) }
        let first = try LoanRecordCheck.run(container: s.persistence.container, calendar: calendar, now: now)
        let second = try s.liabilities.recordReport(now: now)
        _ = try s.liabilities.integrityIssues()
        XCTAssertEqual(first, second, "The same records give the same findings in the same order.")
        XCTAssertGreaterThanOrEqual(Set(first.issues.map(\.kind.area)).count, 8)
        XCTAssertFalse(s.context.hasChanges, "Nothing is waiting to be saved.")

        let model = CheckRecordsModel(shortestCheck: .zero)
        let container = s.persistence.container, calendar = self.calendar, now = self.now
        for _ in 0..<2 { await model.run { try LoanRecordCheck.run(container: container, calendar: calendar, now: now, onStep: $0) } }
        XCTAssertEqual(model.report, first)
        XCTAssertEqual(saves.total, 0, "Nothing was saved, by any context.")
        XCTAssertEqual(try everything(in: s), before, "Every record is what it was.")
        XCTAssertFalse(s.context.hasChanges)
    }

    // MARK: The screen's states

    private struct Unreadable: Error {}
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int { lock.withLock { count += 1; return count } }
        var total: Int { lock.withLock { count } }
    }

    func testAFailedCheckSaysSoAndCanBeRunAgain() async throws {
        let s = try makeStore()
        let model = CheckRecordsModel(shortestCheck: .zero), calls = Calls()
        XCTAssertEqual(model.phase, .checking)
        let container = s.persistence.container, calendar = self.calendar, now = self.now
        let check: CheckRecordsModel.Check = { onStep in
            if calls.next() == 1 { throw Unreadable() }
            return try LoanRecordCheck.run(container: container, calendar: calendar, now: now, onStep: onStep)
        }
        await model.appeared(check)
        XCTAssertEqual(model.phase, .failed)
        XCTAssertNil(model.report)
        XCTAssertEqual(model.finishedCount, 1)
        await model.run(check)
        XCTAssertEqual(model.report?.isAllGood, true)
        XCTAssertEqual(model.finishedCount, 2)
    }

    func testComingBackChecksAgainWithoutTakingTheResultAway() async throws {
        let s = try makeStore()
        let l = loan(reported: false, in: s)
        try s.context.save()
        let model = CheckRecordsModel(shortestCheck: .zero)
        let container = s.persistence.container, calendar = self.calendar, now = self.now
        let check: CheckRecordsModel.Check = { try LoanRecordCheck.run(container: container, calendar: calendar, now: now, onStep: $0) }
        await model.appeared(check)
        XCTAssertEqual(model.report?.issues.map(\.kind), [.noReportedBalance])
        // The balance is reported on the loan's own screen, then the person comes back.
        _ = try s.liabilities.addBalanceEvent(LoanBalanceEventRecord(loanId: l, date: at(3, 19), kind: .reportedBalance, amountMinorUnits: 500_000, createdAt: now), now: now)
        await model.appeared(check)
        XCTAssertEqual(model.report?.isAllGood, true)
        XCTAssertEqual(model.finishedCount, 1, "Only a check the person waited for is read out.")
    }

    func testEveryStepIsReportedInOrder() throws {
        let s = try makeStore()
        var steps: [LoanRecordCheck.Step] = []
        _ = try LoanRecordCheck.run(container: s.persistence.container, calendar: calendar, now: now) { steps.append($0) }
        XCTAssertEqual(steps, LoanRecordCheck.Step.allCases)
        XCTAssertEqual(steps.map(\.fractionDone), steps.map(\.fractionDone).sorted())
        XCTAssertEqual(steps.first?.fractionDone, 0)
        XCTAssertLessThan(steps.last?.fractionDone ?? 1, 1, "It isn't shown as finished before it is.")
    }

    /// Years of payments are compared in one pass, not each with every other.
    func testManyRecordsAreCheckedQuickly() throws {
        let s = try makeStore()
        let l = loan(in: s)
        for i in 0..<6_000 {
            let t = money(24_000 + Int64(i), day: at(1, 1).addingTimeInterval(Double(i) * 3_600), in: s)
            payment(l, t, in: s)
            purpose(.loanPayment, t, loan: l, in: s)
        }
        try s.context.save()
        let start = Date()
        let report = try LoanRecordCheck.run(container: s.persistence.container, calendar: calendar, now: now)
        XCTAssertTrue(report.isAllGood)
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    #if DEBUG
    /// The demo's states are what the UI tests and pictures expect.
    func testTheDemoStates() throws {
        XCTAssertNil(DemoRecords.requested)
        for state in DemoRecords.allCases {
            let app = try ScreenshotDemo.makeContainer(now: now, engagement: nil)
            try state.addRecords(to: app, now: now, calendar: calendar)
            let kinds = try app.liabilities.recordReport(now: now).issues.map(\.kind)
            switch state {
            case .agreeing, .checking, .unreadable: XCTAssertEqual(kinds, [], state.rawValue)
            case .alike: XCTAssertEqual(kinds, [.possibleSameLoan])
            case .broken:
                XCTAssertEqual(kinds, [.paymentLoanMissing, .debtTransactionMissing, .breakdownDoesNotAddUp, .debtCurrencyDiffers, .noReportedBalance, .possibleSameLoan])
            }
            XCTAssertEqual(state.stagedCheck == nil, state != .checking && state != .unreadable)
        }
    }
    #endif
}
