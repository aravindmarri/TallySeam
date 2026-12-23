#if DEBUG
import Foundation
import SwiftData

/// Debug-only states of Check Records for the screenshots and UI tests, on top of the demo data (ScreenshotDemo.swift).
/// `--tallyseam-records=<state>` picks one. The broken links are written straight into the demo's in-memory store, because
/// the app itself has no way to make them. Names and amounts are made up.
enum DemoRecords: String, CaseIterable {
    /// Loans, payments and money lent that all agree.
    case agreeing
    /// The same with links broken on purpose.
    case broken
    /// Two loans that look alike and nothing broken.
    case alike
    /// The check stays at its third step for a while.
    case checking
    /// The records can't be read.
    case unreadable

    static let argumentPrefix = "--tallyseam-records="

    static var requested: DemoRecords? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(argumentPrefix) }.flatMap { DemoRecords(rawValue: String($0.dropFirst(argumentPrefix.count))) }
    }

    struct Unreadable: Error {}

    /// What takes the place of the real check in the two states that have no records of their own.
    var stagedCheck: CheckRecordsModel.Check? {
        switch self {
        case .agreeing, .broken, .alike: nil
        case .checking: { onStep in
            for step in [LoanRecordCheck.Step.reading, .loans, .payments] { onStep(step) }
            Thread.sleep(forTimeInterval: 20)
            throw Unreadable()
        }
        case .unreadable: { _ in throw Unreadable() }
        }
    }

    // MARK: Records

    @MainActor
    func addRecords(to app: AppContainer, now: Date, calendar: Calendar) throws {
        func day(_ daysAgo: Int) -> Date {
            let start = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .day, value: -daysAgo, to: start).flatMap { calendar.date(bySettingHour: 10, minute: 0, second: 0, of: $0) } ?? now
        }
        let home = try app.liabilities.createLoan(loan("Home improvement loan", .personal, lender: "Northwind Credit Union", now: now), balanceMinorUnits: 720_000,
                                                  asOf: day(70), now: now)
        let study = try app.liabilities.createLoan(loan("Student loan", .student, lender: "Lakeside Student Loans", now: now), balanceMinorUnits: 1_415_000,
                                                   asOf: day(70), now: now)
        for (target, daysAgo) in [(home, 40), (home, 10), (study, 35)] {
            _ = try app.liabilities.recordPayment(LoanPaymentDraft(loanId: target.id, amountMinorUnits: 24_000, date: day(daysAgo),
                                                                  allocation: LoanAllocation(principalMinorUnits: 19_500, interestMinorUnits: 4_500)), now: now)
        }
        let lent = try app.liabilities.createDebt(PersonalDebtRecord(direction: .lent, counterparty: "Sam", originalMinorUnits: 30_000, currencyCode: "USD",
                                                                     date: day(60), createdAt: now), now: now)
        _ = try app.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: lent.id, kind: .repayment, amountMinorUnits: 10_000, date: day(20), createdAt: now), now: now)

        let context = app.persistence.context
        switch self {
        case .agreeing, .checking, .unreadable: break
        case .alike:
            _ = try app.liabilities.createLoan(loan("Student Loan", .student, lender: "Lakeside Student Loans", now: now), balanceMinorUnits: 1_415_000,
                                               asOf: day(70), now: now)
        case .broken:
            // A breakdown that no longer adds up.
            if let payment = try context.fetch(FetchDescriptor<LoanPayment>()).first(where: { $0.loanId == study.id }) { payment.principalMinorUnits = 15_000 }
            // A loan nobody reported a balance for.
            context.insert(LoanAccount(record: loan("Furniture plan", .installment, lender: "Maple Home Goods", now: now)))
            // A payment for a loan that isn't there.
            let stray = TransactionRecord(transactionDate: day(15), createdAt: now, updatedAt: now, amountMinorUnits: 9_900, currencyCode: "USD",
                                          merchant: "Riverside Lending", title: "Loan payment", transactionType: .expense)
            let lost = UUID()
            context.insert(MoneyTransaction(record: stray))
            context.insert(LoanPayment(record: LoanPaymentRecord(loanId: lost, transactionId: stray.id, createdAt: now)))
            context.insert(TransactionClassification(record: TransactionClassificationRecord(transactionId: stray.id, purpose: .loanPayment, loanId: lost, confirmedAt: now)))
            // Money borrowed whose transaction is gone, and an entry in another currency.
            let borrowed = PersonalDebtRecord(direction: .borrowed, counterparty: "Alex", originalMinorUnits: 20_000, currencyCode: "USD", date: day(50),
                                              transactionId: UUID(), createdAt: now)
            context.insert(PersonalDebt(record: borrowed))
            let euros = TransactionRecord(transactionDate: day(12), createdAt: now, updatedAt: now, amountMinorUnits: 5_000, currencyCode: "EUR", title: "To Alex",
                                          transactionType: .expense)
            context.insert(MoneyTransaction(record: euros))
            context.insert(PersonalDebtEntry(record: PersonalDebtEntryRecord(debtId: borrowed.id, kind: .repayment, amountMinorUnits: 5_000, date: day(12),
                                                                             transactionId: euros.id, createdAt: now)))
            context.insert(TransactionClassification(record: TransactionClassificationRecord(transactionId: euros.id, purpose: .borrowedMoneyRepaid,
                                                                                             personalDebtId: borrowed.id, confirmedAt: now)))
            // The same loan, added again.
            _ = try app.liabilities.createLoan(loan("Home improvement loan", .personal, lender: "Northwind Credit Union", now: now), balanceMinorUnits: 681_000,
                                               asOf: day(5), now: now)
            try context.save()
        }
    }

    private func loan(_ name: String, _ kind: LoanKind, lender: String, now: Date) -> LoanRecord {
        LoanRecord(name: name, kind: kind, lender: lender, currencyCode: "USD", interestType: .fixed, rateMilliPercent: 5_500, paymentMinorUnits: 24_000, createdAt: now)
    }
}
#endif
