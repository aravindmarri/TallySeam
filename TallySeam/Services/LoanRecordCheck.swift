import Foundation
import SwiftData

// Loans & Debts › Check Records: whether the loan and debt records agree with each other and with the transactions
// they name. It only reads. Nothing here changes, repairs, merges or deletes a record; what to do about a finding is
// the person's choice, on that record's own screen. Findings name records and never state an amount.

/// The nine things that are checked, in the order they are shown.
enum LoanRecordCheckArea: Int, CaseIterable, Identifiable, Sendable {
    case loanLinks, transactionLinks, payments, breakdowns, purposes, currencies, balances, people, duplicates
    var id: Int { rawValue }

    var title: String {
        switch self {
        case .loanLinks: "Missing Loans"
        case .transactionLinks: "Missing Transactions"
        case .payments: "Payments Linked Twice"
        case .breakdowns: "Payment Breakdowns"
        case .purposes: "Purposes"
        case .currencies: "Currencies"
        case .balances: "Reported Balances"
        case .people: "Lent & Borrowed"
        case .duplicates: "Tracked Twice"
        }
    }

    /// What it means that this part agrees.
    var promise: String {
        switch self {
        case .loanLinks: "Every payment, balance and purpose names a loan that exists."
        case .transactionLinks: "Every linked transaction exists."
        case .payments: "Each transaction pays one loan, once."
        case .breakdowns: "Each payment's parts add up to its amount."
        case .purposes: "Linked transactions are marked for what they are."
        case .currencies: "Linked records are in the same currency."
        case .balances: "Every loan has a balance you reported."
        case .people: "Money lent and borrowed matches its transactions."
        case .duplicates: "No debt looks as if it was added twice."
        }
    }

    var symbol: String {
        switch self {
        case .loanLinks: "building.columns"
        case .transactionLinks: "doc.questionmark"
        case .payments: "link"
        case .breakdowns: "chart.pie"
        case .purposes: "tag"
        case .currencies: "dollarsign.arrow.circlepath"
        case .balances: "calendar.badge.exclamationmark"
        case .people: "person.2"
        case .duplicates: "square.on.square"
        }
    }
}

/// One kind of disagreement. The words are what the person reads.
enum LoanRecordIssueKind: String, CaseIterable, Sendable {
    // Missing loans.
    case paymentLoanMissing, purposeLoanMissing, purposeWithoutLoan, balanceLoanMissing, rateLoanMissing
    // Missing transactions.
    case paymentTransactionMissing, purposeTransactionMissing, debtTransactionMissing, entryTransactionMissing
    case balanceTransactionMissing, linkedExpenseMissing
    // One transaction linked twice.
    case transactionPaysTwice, transactionPaysLoanAndPerson
    // Breakdowns.
    case breakdownDoesNotAddUp
    // Purposes.
    case transactionHasTwoPurposes, paymentNotMarked, markedWithoutPayment, paymentNotMoneyOut, purposeDoesNotFit
    case debtPurposeDiffers, purposeWithoutDebt, purposeNotInHistory, linkedExpenseNotAnExpense
    // Currencies.
    case paymentCurrencyDiffers, loanMoneyCurrencyDiffers, debtCurrencyDiffers, reimbursementCurrencyDiffers
    // Balances.
    case noReportedBalance
    // Money lent and borrowed.
    case entryDebtMissing, purposeDebtMissing, debtTransactionUsedTwice, debtAmountDiffers, debtPaidBackTooMuch
    // The same debt, more than once.
    case cardTrackedTwice, possibleSameLoan, possibleSameDebt, possibleLoanAndDebt, possibleSamePayment

    var area: LoanRecordCheckArea {
        switch self {
        case .paymentLoanMissing, .purposeLoanMissing, .purposeWithoutLoan, .balanceLoanMissing, .rateLoanMissing: .loanLinks
        case .paymentTransactionMissing, .purposeTransactionMissing, .debtTransactionMissing, .entryTransactionMissing,
             .balanceTransactionMissing, .linkedExpenseMissing: .transactionLinks
        case .transactionPaysTwice, .transactionPaysLoanAndPerson: .payments
        case .breakdownDoesNotAddUp: .breakdowns
        case .transactionHasTwoPurposes, .paymentNotMarked, .markedWithoutPayment, .paymentNotMoneyOut, .purposeDoesNotFit,
             .debtPurposeDiffers, .purposeWithoutDebt, .purposeNotInHistory, .linkedExpenseNotAnExpense: .purposes
        case .paymentCurrencyDiffers, .loanMoneyCurrencyDiffers, .debtCurrencyDiffers, .reimbursementCurrencyDiffers: .currencies
        case .noReportedBalance: .balances
        case .entryDebtMissing, .purposeDebtMissing, .debtTransactionUsedTwice, .debtAmountDiffers, .debtPaidBackTooMuch: .people
        case .cardTrackedTwice, .possibleSameLoan, .possibleSameDebt, .possibleLoanAndDebt, .possibleSamePayment: .duplicates
        }
    }

    /// Two records that look alike may both be right. Only the person knows, so these are worth a look, not a fault.
    var isOnlyWorthALook: Bool {
        switch self {
        case .possibleSameLoan, .possibleSameDebt, .possibleLoanAndDebt, .possibleSamePayment: true
        default: false
        }
    }

    var title: String {
        switch self {
        case .paymentLoanMissing: "Payment for a loan that's gone"
        case .purposeLoanMissing: "Purpose for a loan that's gone"
        case .purposeWithoutLoan: "Loan purpose without a loan"
        case .balanceLoanMissing: "Balance for a loan that's gone"
        case .rateLoanMissing: "Rate change for a loan that's gone"
        case .paymentTransactionMissing: "Payment whose transaction is gone"
        case .purposeTransactionMissing: "Purpose whose transaction is gone"
        case .debtTransactionMissing: "Original transaction is gone"
        case .entryTransactionMissing: "Entry whose transaction is gone"
        case .balanceTransactionMissing: "Balance change whose transaction is gone"
        case .linkedExpenseMissing: "Reimbursement whose expense is gone"
        case .transactionPaysTwice: "One transaction, two loan payments"
        case .transactionPaysLoanAndPerson: "One transaction for a loan and a person"
        case .breakdownDoesNotAddUp: "Breakdown doesn't add up"
        case .transactionHasTwoPurposes: "Transaction with two purposes"
        case .paymentNotMarked: "Loan payment marked as something else"
        case .markedWithoutPayment: "Marked as a loan payment, but not on the loan"
        case .paymentNotMoneyOut: "Loan payment that isn't money out"
        case .purposeDoesNotFit: "Purpose that doesn't fit"
        case .debtPurposeDiffers: "Purpose doesn't match the record"
        case .purposeWithoutDebt: "Lent or borrowed, but no record"
        case .purposeNotInHistory: "Missing from the person's history"
        case .linkedExpenseNotAnExpense: "Reimbursement for something that isn't an expense"
        case .paymentCurrencyDiffers: "Loan payment in another currency"
        case .loanMoneyCurrencyDiffers: "Loan money in another currency"
        case .debtCurrencyDiffers: "Lent or borrowed in another currency"
        case .reimbursementCurrencyDiffers: "Reimbursement in another currency"
        case .noReportedBalance: "Loan without a balance"
        case .entryDebtMissing: "Entry for a record that's gone"
        case .purposeDebtMissing: "Purpose for a record that's gone"
        case .debtTransactionUsedTwice: "One transaction counted twice"
        case .debtAmountDiffers: "Amount doesn't match its transaction"
        case .debtPaidBackTooMuch: "More paid back than was owed"
        case .cardTrackedTwice: "Card tracked more than once"
        case .possibleSameLoan: "Loan that may be added twice"
        case .possibleSameDebt: "Record that may be added twice"
        case .possibleLoanAndDebt: "Loan that may also be under Lent & Borrowed"
        case .possibleSamePayment: "Payment that may be recorded twice"
        }
    }

    var explanation: String {
        switch self {
        case .paymentLoanMissing: "A loan payment points at a loan that doesn't exist. The transaction is safe, but it still counts as a loan payment."
        case .purposeLoanMissing: "A transaction's purpose points at a loan that doesn't exist."
        case .purposeWithoutLoan: "A transaction is marked as belonging to a loan, but no loan is named."
        case .balanceLoanMissing: "A reported balance points at a loan that doesn't exist. It isn't shown or counted anywhere."
        case .rateLoanMissing: "A rate change points at a loan that doesn't exist. It isn't shown or counted anywhere."
        case .paymentTransactionMissing: "A loan payment points at a transaction that doesn't exist, so it doesn't lower the loan's balance."
        case .purposeTransactionMissing: "A purpose points at a transaction that doesn't exist. It changes no total."
        case .debtTransactionMissing: "Money you lent or borrowed points at a transaction that doesn't exist. The amount still counts in what is owed."
        case .entryTransactionMissing: "An entry on money you lent or borrowed points at a transaction that doesn't exist. The entry still counts in what is owed."
        case .balanceTransactionMissing: "A change to a loan's balance points at a transaction that doesn't exist. The change still counts in the balance."
        case .linkedExpenseMissing: "A reimbursement or refund points at an expense that doesn't exist, so it lowers no expense."
        case .transactionPaysTwice: "A transaction is linked to more than one loan payment, so the same money can lower what you owe twice."
        case .transactionPaysLoanAndPerson: "A transaction is linked to a loan payment and to money you lent or borrowed. It can be only one of them."
        case .breakdownDoesNotAddUp: "A loan payment's parts don't add up to its amount, so the loan's balance may be wrong."
        case .transactionHasTwoPurposes: "A transaction has more than one purpose, so it may be counted the wrong way."
        case .paymentNotMarked: "A loan payment's transaction isn't marked as a payment for that loan."
        case .markedWithoutPayment: "A transaction is marked as a loan payment, but no loan has that payment, so no balance goes down."
        case .paymentNotMoneyOut: "A loan payment's transaction is money that came in, a refund or an adjustment, not money you paid."
        case .purposeDoesNotFit: "A transaction's purpose doesn't fit the way its money moved, such as money lent on a transaction that came in."
        case .debtPurposeDiffers: "A transaction linked to money you lent or borrowed isn't marked that way, so it may count as spending or income."
        case .purposeWithoutDebt: "A transaction is marked as lent, borrowed or paid back, but no record of the money is named."
        case .purposeNotInHistory: "A transaction names a record of money you lent or borrowed, but that record doesn't include it. What is owed leaves it out."
        case .linkedExpenseNotAnExpense: "A reimbursement or refund points at a transaction that isn't an expense."
        case .paymentCurrencyDiffers: "A loan payment is in a different currency from its loan. TallySeam never converts it, so the loan's balance may be wrong."
        case .loanMoneyCurrencyDiffers: "A transaction marked as belonging to a loan is in a different currency from that loan."
        case .debtCurrencyDiffers: "A transaction linked to money you lent or borrowed is in a different currency from the record. TallySeam never converts it, so what is owed may be wrong."
        case .reimbursementCurrencyDiffers: "A reimbursement or refund is in a different currency from the expense it pays back."
        case .noReportedBalance: "A loan has no reported balance, so TallySeam can't tell what you owe on it or count it in your net worth."
        case .entryDebtMissing: "An entry points at money lent or borrowed that doesn't exist. It isn't shown or counted anywhere."
        case .purposeDebtMissing: "A transaction's purpose points at money lent or borrowed that doesn't exist."
        case .debtTransactionUsedTwice: "A transaction is linked to more than one entry of money you lent or borrowed, so the same money counts twice."
        case .debtAmountDiffers: "The amount on money you lent or borrowed is different from the transaction it came from."
        case .debtPaidBackTooMuch: "A record shows more paid back or forgiven than was ever lent or borrowed."
        case .cardTrackedTwice: "A card's debt is tracked by more than one loan, so it may count twice in what you owe."
        case .possibleSameLoan: "Open loans have the same name, lender, type and currency. If they are one loan, it counts twice in what you owe."
        case .possibleSameDebt: "Open records have the same person, amount, currency and day. If they are the same money, it counts twice."
        case .possibleLoanAndDebt: "A loan from friends or family and money you borrowed name the same person in the same currency. If they are the same money, it counts twice in what you owe."
        case .possibleSamePayment: "Payments on one loan have the same amount and day. If it was one payment, the loan's balance is lower than it should be."
        }
    }

    /// What the person can do about it, with the names used on those screens.
    var advice: String {
        switch self {
        case .paymentLoanMissing: "Open the transaction and choose Remove From Loan. If it paid another loan, choose Associate with Loan afterwards."
        case .purposeLoanMissing, .purposeWithoutLoan, .purposeDebtMissing, .purposeWithoutDebt:
            "Open the transaction and choose Change Purpose or Remove Purpose."
        case .balanceLoanMissing, .rateLoanMissing: "There is nothing you need to do. If the loan should still be here, add it again in Loans & Debts."
        case .paymentTransactionMissing: "If you made this payment, open the loan and choose Record Payment. If you didn't, there is nothing you need to do."
        case .purposeTransactionMissing: "There is nothing you need to do."
        case .debtTransactionMissing: "If the amount is right, there is nothing you need to do. If it isn't, open the record, delete it and add it again."
        case .entryTransactionMissing: "Open the record and look under History. If the entry is wrong, swipe it to delete it."
        case .balanceTransactionMissing: "Open the loan and compare Balance History with your lender's statement."
        case .linkedExpenseMissing, .linkedExpenseNotAnExpense, .reimbursementCurrencyDiffers:
            "Open the transaction and choose Change Purpose to link the right expense."
        case .transactionPaysTwice: "Open the transaction and choose Remove From Loan until it isn't on any loan. Then choose Associate with Loan and pick the right one."
        case .transactionPaysLoanAndPerson: "Open the transaction. If it wasn't a loan payment, choose Remove From Loan. If it was, open the person's record and delete what uses it."
        case .breakdownDoesNotAddUp: "Open the transaction and choose Change Breakdown. Use the figures from your lender's statement."
        case .transactionHasTwoPurposes: "Open the transaction and choose Remove Purpose until none is set. Then set the right one."
        case .paymentNotMarked: "Open the transaction and choose Remove From Loan. Then choose Associate with Loan to link it again."
        case .markedWithoutPayment: "Open the transaction and choose Associate with Loan, or Remove Purpose if it wasn't a loan payment."
        case .paymentNotMoneyOut: "Open the transaction. Choose Edit if its type is wrong, or Remove From Loan if it wasn't a payment."
        case .purposeDoesNotFit: "Open the transaction. Choose Change Purpose, or Edit if its type is wrong."
        case .debtPurposeDiffers: "Open both and see which is right. Remove Purpose on the transaction, or deleting the entry under History, takes the link away so you can set it again."
        case .purposeNotInHistory: "Open the transaction and choose Change Purpose to add it to the record again, or Remove Purpose if it doesn't belong there."
        case .paymentCurrencyDiffers: "Open the transaction. Correct its currency with Edit, or choose Remove From Loan."
        case .loanMoneyCurrencyDiffers: "Open the transaction. Correct its currency with Edit, or choose Change Purpose."
        case .debtCurrencyDiffers: "Open the record and the transaction, and correct the one with the wrong currency."
        case .noReportedBalance: "Open the loan and choose Update Balance. Use the balance your lender shows."
        case .entryDebtMissing: "There is nothing you need to do. If the record should still be here, add it again in Lent & Borrowed."
        case .debtTransactionUsedTwice: "Open the records and delete the entry that doesn't belong, under History."
        case .debtAmountDiffers: "Open both and see which is right. Saving the right amount on the transaction updates the record too."
        case .debtPaidBackTooMuch: "Open the record. Delete an entry that doesn't belong, under History, or correct the original amount with Edit."
        case .cardTrackedTwice: "Open the loans and decide which one to keep. Deleting the other keeps its transactions."
        case .possibleSameLoan: "If they are different loans, there is nothing you need to do. If one is a copy, open it and choose Delete Loan. Its transactions are kept."
        case .possibleSameDebt, .possibleLoanAndDebt:
            "If they are different, there is nothing you need to do. If one is a copy, open it and delete it. Linked transactions are kept."
        case .possibleSamePayment: "Compare them with your lender's statement. If one is a copy, open its transaction and delete it."
        }
    }
}

/// A record a finding is about, so it can be opened.
struct LoanRecordReference: Hashable, Sendable, Identifiable {
    enum Target: Hashable, Sendable {
        case loan(UUID), debt(UUID), transaction(UUID)

        /// What the record is called when it can't be named.
        var noun: String {
            switch self {
            case .loan: "Loan"
            case .debt: "Lent or borrowed"
            case .transaction: "Transaction"
            }
        }
    }

    var target: Target
    /// The record's own name. nil when it no longer exists, so there is nothing to open.
    var name: String?
    /// A transaction's or a debt's day.
    var day: Date?
    /// It exists, but only a newer version of TallySeam can show it.
    var isFromNewerVersion = false
    var id: Target { target }
    var canBeOpened: Bool { name != nil && !isFromNewerVersion }
}

struct LoanRecordIssue: Hashable, Sendable, Identifiable {
    var kind: LoanRecordIssueKind
    var records: [LoanRecordReference]

    /// The same finding keeps its id from one check to the next.
    var id: String {
        kind.rawValue + records.map { r in
            switch r.target {
            case .loan(let id): "|L\(id.uuidString)"
            case .debt(let id): "|D\(id.uuidString)"
            case .transaction(let id): "|T\(id.uuidString)"
            }
        }.joined()
    }

    /// The names of the records that still exist, each once. Empty when none does.
    var subject: String {
        var seen = Set<String>()
        return records.compactMap(\.name).filter { seen.insert($0).inserted }.joined(separator: " · ")
    }
}

struct LoanRecordReport: Equatable, Sendable {
    /// How many records were looked at.
    struct Counts: Equatable, Sendable {
        var loans = 0, payments = 0, debts = 0, purposes = 0
        var isEmpty: Bool { loans == 0 && payments == 0 && debts == 0 && purposes == 0 }
    }

    /// In the order they are shown: by area, then by kind and name.
    var issues: [LoanRecordIssue]
    var checked: Counts
    /// Rows of a kind only a newer version of TallySeam knows. They are left alone and never called wrong.
    var fromNewerVersion = 0
    var checkedAt: Date

    /// Records that contradict each other.
    var problems: [LoanRecordIssue] { issues.filter { !$0.kind.isOnlyWorthALook } }
    /// Records that look alike and may both be right.
    var worthALook: [LoanRecordIssue] { issues.filter(\.kind.isOnlyWorthALook) }
    var isAllGood: Bool { issues.isEmpty }
    func issues(in area: LoanRecordCheckArea) -> [LoanRecordIssue] { issues.filter { $0.kind.area == area } }
}

/// Everything the check compares, copied out of the store as plain values.
struct LoanRecordFacts: Sendable {
    struct BalanceRow: Sendable { var loanId: UUID; var isReportedBalance: Bool; var linkedTransactionId: UUID? }

    /// Only the transactions some loan or debt record names.
    var transactions: [UUID: TransactionRecord] = [:]
    var loans: [LoanRecord] = []
    var payments: [LoanPaymentRecord] = []
    var balanceRows: [BalanceRow] = []
    var rateChangeLoanIds: [UUID] = []
    var debts: [PersonalDebtRecord] = []
    var entries: [PersonalDebtEntryRecord] = []
    var classifications: [TransactionClassificationRecord] = []
    /// Written by a newer version: the rows exist, but what they mean isn't known here.
    var unknownDebts: [UUID: String] = [:]
    var debtsWithUnknownEntries: Set<UUID> = []
    var unknownPurposeTransactionIds: Set<UUID> = []
    var fromNewerVersion = 0

    /// Copies the rows. It fetches and nothing else: no row is changed and nothing is saved.
    init(reading context: ModelContext) throws {
        loans = try context.fetch(FetchDescriptor<LoanAccount>()).map(\.record)
        payments = try context.fetch(FetchDescriptor<LoanPayment>()).map(\.record)
        balanceRows = try context.fetch(FetchDescriptor<LoanBalanceEvent>()).map {
            BalanceRow(loanId: $0.loanId, isReportedBalance: $0.kindRaw == LoanBalanceEventKind.reportedBalance.rawValue, linkedTransactionId: $0.linkedTransactionId)
        }
        rateChangeLoanIds = try context.fetch(FetchDescriptor<LoanRateChange>()).map(\.loanId)
        for row in try context.fetch(FetchDescriptor<PersonalDebt>()) {
            if let r = row.record { debts.append(r) } else { unknownDebts[row.id] = row.counterparty; fromNewerVersion += 1 }
        }
        for row in try context.fetch(FetchDescriptor<PersonalDebtEntry>()) {
            if let r = row.record { entries.append(r) } else { debtsWithUnknownEntries.insert(row.debtId); fromNewerVersion += 1 }
        }
        for row in try context.fetch(FetchDescriptor<TransactionClassification>()) {
            classifications.append(row.record)
            if TransactionPurpose(rawValue: row.purposeRaw) == nil { unknownPurposeTransactionIds.insert(row.transactionId); fromNewerVersion += 1 }
        }
        var wanted = Set(payments.map(\.transactionId))
        wanted.formUnion(balanceRows.compactMap(\.linkedTransactionId))
        wanted.formUnion(debts.compactMap(\.transactionId))
        wanted.formUnion(entries.compactMap(\.transactionId))
        for c in classifications {
            wanted.insert(c.transactionId)
            if let id = c.linkedTransactionId { wanted.insert(id) }
        }
        guard !wanted.isEmpty else { return }
        for t in try context.fetch(FetchDescriptor<MoneyTransaction>()) where wanted.contains(t.id) { transactions[t.id] = t.record }
    }
}

/// The check itself.
enum LoanRecordCheck {
    /// What is being done, for the progress on screen.
    enum Step: Int, CaseIterable, Sendable {
        case reading, loans, payments, purposes, people, duplicates

        var title: String {
            switch self {
            case .reading: "Reading your records"
            case .loans: "Checking loans and balances"
            case .payments: "Checking loan payments"
            case .purposes: "Checking purposes"
            case .people: "Checking money lent and borrowed"
            case .duplicates: "Looking for debts added twice"
            }
        }

        /// How much was finished when this step began.
        var fractionDone: Double { Double(rawValue) / Double(Self.allCases.count) }
    }

    /// Reads the saved records through a context of its own and checks them. It can run away from the main thread, and
    /// the context is never saved.
    static func run(container: ModelContainer, calendar: Calendar, now: Date, onStep: (Step) -> Void = { _ in }) throws -> LoanRecordReport {
        onStep(.reading)
        let context = ModelContext(container)
        context.autosaveEnabled = false
        return check(try LoanRecordFacts(reading: context), calendar: calendar, now: now, onStep: onStep)
    }

    /// Compares the records. The same records always give the same findings in the same order.
    static func check(_ facts: LoanRecordFacts, calendar: Calendar, now: Date, onStep: (Step) -> Void = { _ in }) -> LoanRecordReport {
        var c = Comparison(facts: facts, calendar: calendar)
        onStep(.loans)
        c.checkLoans()
        onStep(.payments)
        c.checkPayments()
        onStep(.purposes)
        c.checkPurposes()
        onStep(.people)
        c.checkPeople()
        onStep(.duplicates)
        c.checkDuplicates()
        return LoanRecordReport(issues: c.sortedIssues(),
                                checked: .init(loans: facts.loans.count, payments: facts.payments.count, debts: facts.debts.count,
                                               purposes: facts.classifications.count),
                                fromNewerVersion: facts.fromNewerVersion, checkedAt: now)
    }

    /// Lookups over the facts and the findings so far.
    private struct Comparison {
        let facts: LoanRecordFacts
        let calendar: Calendar
        let loans: [UUID: LoanRecord]
        let debts: [UUID: PersonalDebtRecord]
        let purposes: [UUID: [TransactionClassificationRecord]]
        let paidLoans: [UUID: [UUID]]
        /// The debts that say a transaction moved their money, one for each time they say it.
        let debtsUsing: [UUID: [UUID]]
        private var found: [String: LoanRecordIssue] = [:]

        init(facts: LoanRecordFacts, calendar: Calendar) {
            self.facts = facts
            self.calendar = calendar
            loans = Dictionary(facts.loans.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            debts = Dictionary(facts.debts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            purposes = Dictionary(grouping: facts.classifications, by: \.transactionId)
            paidLoans = Dictionary(grouping: facts.payments, by: \.transactionId).mapValues { $0.map(\.loanId) }
            var using: [UUID: [UUID]] = [:]
            for d in facts.debts { if let id = d.transactionId { using[id, default: []].append(d.id) } }
            for e in facts.entries { if let id = e.transactionId { using[id, default: []].append(e.debtId) } }
            debtsUsing = using
        }

        // MARK: Findings

        private func reference(_ target: LoanRecordReference.Target) -> LoanRecordReference {
            switch target {
            case .loan(let id): LoanRecordReference(target: target, name: loans[id].map { shown($0.name, target) })
            case .debt(let id):
                LoanRecordReference(target: target, name: (debts[id]?.counterparty ?? facts.unknownDebts[id]).map { shown($0, target) }, day: debts[id]?.date,
                                    isFromNewerVersion: facts.unknownDebts[id] != nil)
            case .transaction(let id):
                LoanRecordReference(target: target, name: facts.transactions[id].map { shown($0.merchant ?? $0.title, target) }, day: facts.transactions[id]?.transactionDate)
            }
        }

        private func shown(_ name: String, _ target: LoanRecordReference.Target) -> String {
            name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? target.noun : name
        }

        /// The same finding about the same records is kept once.
        private mutating func add(_ kind: LoanRecordIssueKind, _ targets: [LoanRecordReference.Target]) {
            var seen = Set<LoanRecordReference.Target>()
            let issue = LoanRecordIssue(kind: kind, records: targets.filter { seen.insert($0).inserted }.map(reference))
            found[issue.id] = issue
        }

        func sortedIssues() -> [LoanRecordIssue] {
            let order = Dictionary(uniqueKeysWithValues: LoanRecordIssueKind.allCases.enumerated().map { ($1, $0) })
            return found.values.sorted { a, b in
                if a.kind != b.kind { return (order[a.kind] ?? 0) < (order[b.kind] ?? 0) }
                return (a.subject, a.id) < (b.subject, b.id)
            }
        }

        private func debtExists(_ id: UUID) -> Bool { debts[id] != nil || facts.unknownDebts[id] != nil }

        // MARK: Loans and balances

        mutating func checkLoans() {
            var reported = Set<UUID>()
            for row in facts.balanceRows {
                if row.isReportedBalance { reported.insert(row.loanId) }
                if loans[row.loanId] == nil { add(.balanceLoanMissing, [.loan(row.loanId)]) }
                else if let id = row.linkedTransactionId, facts.transactions[id] == nil { add(.balanceTransactionMissing, [.loan(row.loanId), .transaction(id)]) }
            }
            for id in facts.rateChangeLoanIds where loans[id] == nil { add(.rateLoanMissing, [.loan(id)]) }
            for loan in facts.loans where !reported.contains(loan.id) { add(.noReportedBalance, [.loan(loan.id)]) }
        }

        // MARK: Loan payments

        mutating func checkPayments() {
            for (transactionId, loanIds) in paidLoans where loanIds.count > 1 {
                add(.transactionPaysTwice, [.transaction(transactionId)] + sorted(loanIds).map { .loan($0) })
            }
            for p in facts.payments {
                guard let t = facts.transactions[p.transactionId] else {
                    add(.paymentTransactionMissing, [.loan(p.loanId), .transaction(p.transactionId)])
                    continue
                }
                if let users = debtsUsing[t.id] { add(.transactionPaysLoanAndPerson, [.transaction(t.id), .loan(p.loanId)] + sorted(users).map { .debt($0) }) }
                if let a = p.allocation, !a.isValid(forPayment: t.amountMinorUnits) { add(.breakdownDoesNotAddUp, [.transaction(t.id), .loan(p.loanId)]) }
                if t.isRefund || !(t.transactionType == .expense || t.transactionType == .transfer) { add(.paymentNotMoneyOut, [.transaction(t.id), .loan(p.loanId)]) }
                guard let loan = loans[p.loanId] else {
                    add(.paymentLoanMissing, [.transaction(t.id), .loan(p.loanId)])
                    continue
                }
                if t.currencyCode != loan.currencyCode { add(.paymentCurrencyDiffers, [.transaction(t.id), .loan(loan.id)]) }
                let marked = purposes[t.id]?.contains { $0.purpose == .loanPayment && $0.loanId == p.loanId } ?? false
                if !marked, !facts.unknownPurposeTransactionIds.contains(t.id) { add(.paymentNotMarked, [.transaction(t.id), .loan(loan.id)]) }
            }
        }

        // MARK: Purposes

        mutating func checkPurposes() {
            for (transactionId, all) in purposes where all.count > 1 { add(.transactionHasTwoPurposes, [.transaction(transactionId)]) }
            for c in facts.classifications {
                let paid = paidLoans[c.transactionId] ?? []
                guard let t = facts.transactions[c.transactionId] else {
                    // The payment or the debt that names the same transaction already says it is gone.
                    if paid.isEmpty, debtsUsing[c.transactionId] == nil { add(.purposeTransactionMissing, [.transaction(c.transactionId)]) }
                    continue
                }
                if let id = c.loanId {
                    if let loan = loans[id] {
                        if loan.currencyCode != t.currencyCode, !paid.contains(id) { add(.loanMoneyCurrencyDiffers, [.transaction(t.id), .loan(id)]) }
                    } else if !paid.contains(id) {
                        add(.purposeLoanMissing, [.transaction(t.id), .loan(id)])
                    }
                }
                if let id = c.personalDebtId, !debtExists(id) { add(.purposeDebtMissing, [.transaction(t.id), .debt(id)]) }
                guard !facts.unknownPurposeTransactionIds.contains(t.id) else { continue }

                if c.purpose == .loanPayment {
                    // Which way the money of a real payment moved is checked with the payment.
                    if paid.isEmpty { add(.markedWithoutPayment, [.transaction(t.id)] + (c.loanId.map { [.loan($0)] } ?? [])) }
                } else if !c.purpose.directions.contains(CashDirection(t)) {
                    add(.purposeDoesNotFit, [.transaction(t.id)])
                }
                // Interest on money borrowed from a person is loan interest that names the person's record instead.
                if c.purpose.needsLoan, c.purpose != .loanPayment, c.loanId == nil, c.personalDebtId == nil { add(.purposeWithoutLoan, [.transaction(t.id)]) }
                if c.purpose.needsPersonalDebt {
                    if let id = c.personalDebtId {
                        if debts[id] != nil, debtsUsing[t.id] == nil, !facts.debtsWithUnknownEntries.contains(id) { add(.purposeNotInHistory, [.transaction(t.id), .debt(id)]) }
                    } else {
                        add(.purposeWithoutDebt, [.transaction(t.id)])
                    }
                }
                if let id = c.linkedTransactionId { checkExpense(id, paidBackBy: t) }
            }
        }

        private mutating func checkExpense(_ id: UUID, paidBackBy t: TransactionRecord) {
            guard let expense = facts.transactions[id] else { return add(.linkedExpenseMissing, [.transaction(t.id), .transaction(id)]) }
            if id == t.id || expense.transactionType != .expense || expense.isRefund { add(.linkedExpenseNotAnExpense, [.transaction(t.id), .transaction(id)]) }
            if expense.currencyCode != t.currencyCode { add(.reimbursementCurrencyDiffers, [.transaction(t.id), .transaction(id)]) }
        }

        // MARK: Money lent and borrowed

        mutating func checkPeople() {
            for (transactionId, users) in debtsUsing where users.count > 1 {
                add(.debtTransactionUsedTwice, [.transaction(transactionId)] + sorted(users).map { .debt($0) })
            }
            var total: [UUID: Int64] = [:], settled: [UUID: Int64] = [:]
            for d in facts.debts {
                total[d.id] = CurrencyMath.clampedAmount(d.originalMinorUnits)
                guard let id = d.transactionId else { continue }
                // A debt is never zero, so one from a transaction of zero is kept at the smallest amount.
                checkLink(id, debt: d, amount: d.originalMinorUnits, isOriginal: true, purpose: d.direction == .lent ? .moneyLent : .moneyBorrowed)
            }
            for e in facts.entries {
                guard debtExists(e.debtId) else {
                    add(.entryDebtMissing, [.debt(e.debtId)] + (e.transactionId.map { [.transaction($0)] } ?? []))
                    continue
                }
                let amount = CurrencyMath.clampedAmount(e.amountMinorUnits)
                switch e.kind {
                case .increase: total[e.debtId] = (total[e.debtId] ?? 0).addingClamped(amount)
                case .repayment, .forgiven: settled[e.debtId] = (settled[e.debtId] ?? 0).addingClamped(amount)
                case .interest: break
                }
                guard let id = e.transactionId, let debt = debts[e.debtId] else { continue }
                checkLink(id, debt: debt, amount: e.amountMinorUnits, isOriginal: false, purpose: LiabilityRepository.purpose(for: e.kind, direction: debt.direction))
            }
            for d in facts.debts where !facts.debtsWithUnknownEntries.contains(d.id) && (settled[d.id] ?? 0) > (total[d.id] ?? 0) {
                add(.debtPaidBackTooMuch, [.debt(d.id)])
            }
        }

        /// A debt and the transaction that moved its money are one event: they agree on currency, amount and purpose.
        private mutating func checkLink(_ id: UUID, debt: PersonalDebtRecord, amount: Int64, isOriginal: Bool, purpose: TransactionPurpose?) {
            guard let t = facts.transactions[id] else {
                return add(isOriginal ? .debtTransactionMissing : .entryTransactionMissing, [.debt(debt.id), .transaction(id)])
            }
            if t.currencyCode != debt.currencyCode {
                add(.debtCurrencyDiffers, [.debt(debt.id), .transaction(id)])
            } else if amount != CurrencyMath.clampedAmount(t.amountMinorUnits), !(isOriginal && t.amountMinorUnits <= 0 && amount == 1) {
                add(.debtAmountDiffers, [.debt(debt.id), .transaction(id)])
            }
            guard paidLoans[id] == nil, !facts.unknownPurposeTransactionIds.contains(id) else { return }
            let marked = purposes[id]?.contains { $0.purpose == purpose && $0.personalDebtId == debt.id } ?? false
            if !marked { add(.debtPurposeDiffers, [.debt(debt.id), .transaction(id)]) }
        }

        // MARK: The same debt twice

        private struct LoanLikeness: Hashable { var name, lender, currency: String; var kind: LoanKind }
        private struct DebtLikeness: Hashable { var direction: PersonalDebtDirection; var person, currency: String; var amount: Int64; var day: Date }
        private struct PersonLikeness: Hashable { var person, currency: String }
        private struct PaymentLikeness: Hashable { var loanId: UUID; var amount: Int64; var day: Date }

        mutating func checkDuplicates() {
            let cards = Dictionary(grouping: facts.loans.filter { $0.cardPaymentMethodId != nil }, by: \.cardPaymentMethodId)
            for same in cards.values where same.count > 1 { add(.cardTrackedTwice, sorted(same.map(\.id)).map { .loan($0) }) }

            let open = facts.loans.filter(\.status.isOpen)
            let alike = Dictionary(grouping: open) { LoanLikeness(name: plain($0.name), lender: plain($0.lender), currency: $0.currencyCode, kind: $0.kind) }
            for same in alike.values where same.count > 1 { add(.possibleSameLoan, sorted(same.map(\.id)).map { .loan($0) }) }

            let openDebts = facts.debts.filter { $0.closedAt == nil }
            let debtsAlike = Dictionary(grouping: openDebts) {
                DebtLikeness(direction: $0.direction, person: plain($0.counterparty), currency: $0.currencyCode, amount: $0.originalMinorUnits,
                             day: calendar.startOfDay(for: $0.date))
            }
            for same in debtsAlike.values where same.count > 1 {
                // Debts that each have their own transaction are different money.
                let linked = Set(same.compactMap(\.transactionId))
                if linked.count < same.count { add(.possibleSameDebt, sorted(same.map(\.id)).map { .debt($0) }) }
            }

            let borrowed = Dictionary(grouping: openDebts.filter { $0.direction == .borrowed }) { PersonLikeness(person: plain($0.counterparty), currency: $0.currencyCode) }
            for loan in open where loan.kind == .friendsAndFamily {
                for name in Set([plain(loan.lender), plain(loan.name)]) where !name.isEmpty {
                    guard let same = borrowed[PersonLikeness(person: name, currency: loan.currencyCode)] else { continue }
                    add(.possibleLoanAndDebt, [.loan(loan.id)] + sorted(same.map(\.id)).map { .debt($0) })
                }
            }

            var paidAlike: [PaymentLikeness: Set<UUID>] = [:]
            for p in facts.payments {
                guard loans[p.loanId] != nil, let t = facts.transactions[p.transactionId] else { continue }
                paidAlike[PaymentLikeness(loanId: p.loanId, amount: t.amountMinorUnits, day: calendar.startOfDay(for: t.transactionDate)), default: []].insert(t.id)
            }
            for (key, ids) in paidAlike where ids.count > 1 { add(.possibleSamePayment, [.loan(key.loanId)] + sorted(Array(ids)).map { .transaction($0) }) }
        }

        /// Names are compared without case, accents or extra spaces.
        private func plain(_ s: String) -> String {
            s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }

        private func sorted(_ ids: [UUID]) -> [UUID] { ids.sorted { $0.uuidString < $1.uuidString } }
    }
}
