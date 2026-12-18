import Foundation

// Transaction classification (schema 12.0.0).
//
// `TransactionType` still says how money moved (income, expense, transfer, adjustment). A purpose says what the
// movement was for. A purpose is only ever set by the person; it lives in its own row beside the transaction, so
// transactions recorded before purposes existed stay exactly as they were, and editable notes are never read as a
// classification.
//
// Everything in this file is a pure value type: no SwiftData, no clock.

/// Which way cash moved for the person. Transfers between the person's own accounts are `.internalMove`.
enum CashDirection: String, Codable, Sendable {
    case moneyIn, moneyOut, internalMove

    init(_ record: TransactionRecord) {
        switch record.transactionType {
        case .income: self = record.isRefund ? .moneyOut : .moneyIn
        case .expense: self = record.isRefund ? .moneyIn : .moneyOut
        case .transfer, .adjustment: self = .internalMove
        }
    }
}

/// How a purpose counts in spending and income totals.
enum PurposeTreatment: String, Codable, Sendable {
    /// Counts as it always has: an expense is spending, an income is income.
    case counted
    /// Never spending and never income: money moved between things the person owns or owes.
    case notCounted
    /// A loan payment: only the interest, fees and other charges in its confirmed breakdown are spending.
    case byAllocation
}

/// What a transaction was for. Raw values are stored, so never rename a case.
enum TransactionPurpose: String, Codable, CaseIterable, Identifiable, Sendable {
    case unclassified
    // Ordinary activity.
    case expense, income, workPayment, externalPayment
    // Between the person's own accounts.
    case internalTransfer, cashWithdrawal, cashDeposit, savingsContribution, internationalTransfer
    // Investments.
    case investmentContribution, investmentWithdrawal, investmentPurchase, investmentSale, dividend, investmentIncome, investmentFee
    // Cards and loans.
    case creditCardRepayment, loanPayment, loanPrincipalRepayment, loanInterest, loanFees, loanDisbursement, paidFromEscrow
    // People.
    case moneyLent, moneyBorrowed, loanRepaymentReceived, borrowedMoneyRepaid, interestReceived
    case reimbursement, reimbursableExpense, splitSettlement
    case giftReceived, giftGiven, familySupport, refund

    var id: String { rawValue }

    /// A purpose this build doesn't know (written by a newer version) reads as not classified, so it never changes
    /// a total; a restore counts it as skipped instead of guessing.
    init(from decoder: Decoder) throws {
        self = TransactionPurpose(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unclassified
    }

    var title: String {
        switch self {
        case .unclassified: "Not classified"
        case .expense: "Expense"
        case .income: "Income"
        case .workPayment: "Payment for work"
        case .externalPayment: "Payment to someone else"
        case .internalTransfer: "Transfer between my accounts"
        case .cashWithdrawal: "Cash withdrawal"
        case .cashDeposit: "Cash deposit"
        case .savingsContribution: "Savings contribution"
        case .internationalTransfer: "International transfer"
        case .investmentContribution: "Investment contribution"
        case .investmentWithdrawal: "Investment withdrawal"
        case .investmentPurchase: "Investment purchase"
        case .investmentSale: "Investment sale"
        case .dividend: "Dividend"
        case .investmentIncome: "Investment income"
        case .investmentFee: "Investment fee"
        case .creditCardRepayment: "Credit card repayment"
        case .loanPayment: "Loan payment"
        case .loanPrincipalRepayment: "Loan principal repayment"
        case .loanInterest: "Loan interest"
        case .loanFees: "Loan fees"
        case .loanDisbursement: "Loan money received"
        case .paidFromEscrow: "Paid from escrow"
        case .moneyLent: "Money lent"
        case .moneyBorrowed: "Money borrowed"
        case .loanRepaymentReceived: "Repayment of money I lent"
        case .borrowedMoneyRepaid: "Repayment of money I borrowed"
        case .interestReceived: "Interest received"
        case .reimbursement: "Reimbursement"
        case .reimbursableExpense: "Expense to be reimbursed"
        case .splitSettlement: "Split expense settlement"
        case .giftReceived: "Gift received"
        case .giftGiven: "Gift given"
        case .familySupport: "Family support"
        case .refund: "Refund"
        }
    }

    /// One plain sentence for the transaction detail screen.
    var explanation: String {
        switch self {
        case .unclassified: "TallySeam counts this by its type until you say what it was for."
        case .expense: "Money you spent."
        case .income: "Money you earned or received as income."
        case .workPayment: "Money you were paid for work. It counts as income."
        case .externalPayment: "Money you paid to someone else. It counts as spending."
        case .internalTransfer: "Money moved between your own accounts. It is not spending or income."
        case .cashWithdrawal: "Cash taken out of an account. The cash is still yours, so it is not spending."
        case .cashDeposit: "Cash put into an account. It was already yours, so it is not income."
        case .savingsContribution: "Money moved into savings. It is still yours, so it is not spending."
        case .internationalTransfer: "Money sent to or received from another country."
        case .investmentContribution: "Money moved into an investment account you own. It is not spending."
        case .investmentWithdrawal: "Money moved out of an investment account you own. It is not income."
        case .investmentPurchase: "An investment bought with money already in the investment account. No money left your accounts."
        case .investmentSale: "An investment sold. The money stays in the investment account, so it is not income here."
        case .dividend: "A dividend. It counts as income."
        case .investmentIncome: "Income from an investment. It counts as income."
        case .investmentFee: "A fee charged on an investment. It counts as spending."
        case .creditCardRepayment: "A payment toward a credit card. The purchases were already counted, so this is not spending again."
        case .loanPayment: "A loan payment. Only interest, fees and other charges count as spending; principal reduces what you owe."
        case .loanPrincipalRepayment: "A payment that only reduces what you owe. It is not spending."
        case .loanInterest: "Interest on a loan. It counts as spending."
        case .loanFees: "Fees on a loan. They count as spending."
        case .loanDisbursement: "Money received from a loan. You owe it back, so it is not income."
        case .paidFromEscrow: "A bill your lender paid from escrow. Your escrow payments were already counted, so this is not counted again."
        case .moneyLent: "Money you lent. It is owed back to you, so it is not spending."
        case .moneyBorrowed: "Money you borrowed. You owe it back, so it is not income."
        case .loanRepaymentReceived: "Someone paid back money you lent. It is not income."
        case .borrowedMoneyRepaid: "You paid back money you borrowed. It is not spending."
        case .interestReceived: "Interest someone paid you. It counts as income."
        case .reimbursement: "Money paid back to you for an expense. It is not income; it lowers that expense."
        case .reimbursableExpense: "An expense you expect to be paid back for."
        case .splitSettlement: "A payment that settles a split expense."
        case .giftReceived: "A gift you received. It counts as income, shown separately from earned income."
        case .giftGiven: "A gift you gave. It counts as spending."
        case .familySupport: "Money given to or received from family as support."
        case .refund: "Money returned for something you bought. It is not income; it lowers that expense."
        }
    }

    var symbol: String {
        switch self {
        case .unclassified: "questionmark.circle"
        case .expense, .externalPayment: "arrow.up.circle.fill"
        case .income, .workPayment: "arrow.down.circle.fill"
        case .internalTransfer: "arrow.left.arrow.right.circle.fill"
        case .cashWithdrawal, .cashDeposit: "banknote.fill"
        case .savingsContribution: "shield.lefthalf.filled"
        case .internationalTransfer: "globe"
        case .investmentContribution, .investmentWithdrawal, .investmentPurchase, .investmentSale, .dividend, .investmentIncome,
             .investmentFee: "chart.line.uptrend.xyaxis"
        case .creditCardRepayment: "creditcard.fill"
        case .loanPayment, .loanPrincipalRepayment, .loanInterest, .loanFees, .loanDisbursement: "building.columns.fill"
        case .paidFromEscrow: "house.fill"
        case .moneyLent, .moneyBorrowed, .loanRepaymentReceived, .borrowedMoneyRepaid, .interestReceived: "person.2.fill"
        case .reimbursement, .reimbursableExpense, .refund: "arrow.uturn.backward.circle.fill"
        case .splitSettlement: "person.2.circle.fill"
        case .giftReceived, .giftGiven: "gift.fill"
        case .familySupport: "heart.fill"
        }
    }

    /// The directions a purpose can describe. A purpose is refused for a transaction that moved the other way.
    var directions: Set<CashDirection> {
        switch self {
        case .unclassified, .internalTransfer, .internationalTransfer, .familySupport, .splitSettlement:
            [.moneyIn, .moneyOut, .internalMove]
        case .expense, .externalPayment, .investmentFee, .loanInterest, .loanFees, .giftGiven, .reimbursableExpense, .paidFromEscrow:
            [.moneyOut]
        case .income, .workPayment, .dividend, .investmentIncome, .interestReceived, .giftReceived, .reimbursement, .refund:
            [.moneyIn]
        case .cashWithdrawal, .savingsContribution, .investmentContribution, .investmentPurchase, .creditCardRepayment, .loanPayment,
             .loanPrincipalRepayment, .moneyLent, .borrowedMoneyRepaid:
            [.moneyOut, .internalMove]
        case .cashDeposit, .investmentWithdrawal, .investmentSale, .loanDisbursement, .moneyBorrowed, .loanRepaymentReceived:
            [.moneyIn, .internalMove]
        }
    }

    /// How the purpose counts in spending and income totals.
    var treatment: PurposeTreatment {
        switch self {
        case .unclassified, .expense, .income, .workPayment, .externalPayment, .dividend, .investmentIncome, .investmentFee, .loanInterest,
             .loanFees, .interestReceived, .reimbursableExpense, .giftReceived, .giftGiven, .familySupport, .internationalTransfer:
            .counted
        case .loanPayment:
            .byAllocation
        case .internalTransfer, .cashWithdrawal, .cashDeposit, .savingsContribution, .investmentContribution, .investmentWithdrawal,
             .investmentPurchase, .investmentSale, .creditCardRepayment, .loanPrincipalRepayment, .loanDisbursement, .paidFromEscrow,
             .moneyLent, .moneyBorrowed, .loanRepaymentReceived, .borrowedMoneyRepaid, .reimbursement, .refund:
            .notCounted
        case .splitSettlement:
            // Settle Up already decides this from its own entries (a repayment received is not income; a payment the
            // person made stays spending). The purpose only labels it.
            .counted
        }
    }

    /// Purposes that must name a loan.
    var needsLoan: Bool {
        switch self {
        case .loanPayment, .loanPrincipalRepayment, .loanInterest, .loanFees, .loanDisbursement: true
        default: false
        }
    }

    /// Purposes that must name a personal debt (money lent or borrowed).
    var needsPersonalDebt: Bool {
        switch self {
        case .moneyLent, .moneyBorrowed, .loanRepaymentReceived, .borrowedMoneyRepaid: true
        default: false
        }
    }

    /// Purposes that can point at the expense they pay back.
    var canLinkExpense: Bool { self == .reimbursement || self == .refund }

    /// The purposes offered in the picker for a direction, in a stable order.
    static func choices(for direction: CashDirection) -> [TransactionPurpose] {
        allCases.filter { $0 != .unclassified && $0.directions.contains(direction) }
    }
}

/// How the money travelled. A channel never says what the money was for.
enum PaymentChannel: String, Codable, CaseIterable, Identifiable, Sendable {
    case zelle, venmo, payPal, cashApp, wire, ach, check, cash, card, applePay, upi, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .zelle: "Zelle"
        case .venmo: "Venmo"
        case .payPal: "PayPal"
        case .cashApp: "Cash App"
        case .wire: "Wire transfer"
        case .ach: "Bank transfer (ACH)"
        case .check: "Check"
        case .cash: "Cash"
        case .card: "Card"
        case .applePay: "Apple Pay"
        case .upi: "UPI"
        case .other: "Other"
        }
    }

    /// Words that name the channel in a bank description. Whole words only.
    private var words: [String] {
        switch self {
        case .zelle: ["zelle"]
        case .venmo: ["venmo"]
        case .payPal: ["paypal"]
        case .cashApp: ["cashapp", "cash app"]
        case .wire: ["wire"]
        case .ach: ["ach"]
        case .check: ["check", "cheque"]
        case .upi: ["upi"]
        case .cash, .card, .applePay, .other: []
        }
    }

    /// The channel named in a transaction's merchant or title, if exactly one is. Notes are never read.
    static func detect(in record: TransactionRecord) -> PaymentChannel? {
        let text = " " + ([record.merchant ?? "", record.title].joined(separator: " ").lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : " " }.reduce(into: "") { $0.append($1) }) + " "
        let found = allCases.filter { channel in channel.words.contains { text.contains(" \($0) ") } }
        return found.count == 1 ? found[0] : nil
    }
}

/// The person's confirmed classification of one transaction (schema 12.0.0).
struct TransactionClassificationRecord: Codable, Hashable, Sendable, Identifiable {
    static let maximumNameLength = 80
    static let maximumClassifications = 200_000

    var id: UUID
    /// The transaction this describes. One classification per transaction.
    var transactionId: UUID
    var purpose: TransactionPurpose
    /// Who sent or received the money, as the person typed it. Never read from Contacts.
    var counterparty: String?
    var channel: PaymentChannel?
    var loanId: UUID?
    var personalDebtId: UUID?
    /// For a reimbursement or refund: the expense it pays back.
    var linkedTransactionId: UUID?
    /// For `.reimbursableExpense`: how much the person expects back. nil means the whole expense.
    var expectedBackMinorUnits: Int64?
    var confirmedAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(), transactionId: UUID, purpose: TransactionPurpose, counterparty: String? = nil, channel: PaymentChannel? = nil,
         loanId: UUID? = nil, personalDebtId: UUID? = nil, linkedTransactionId: UUID? = nil, expectedBackMinorUnits: Int64? = nil,
         confirmedAt: Date, updatedAt: Date? = nil) {
        self.id = id
        self.transactionId = transactionId
        self.purpose = purpose
        self.counterparty = counterparty
        self.channel = channel
        self.loanId = loanId
        self.personalDebtId = personalDebtId
        self.linkedTransactionId = linkedTransactionId
        self.expectedBackMinorUnits = expectedBackMinorUnits
        self.confirmedAt = confirmedAt
        self.updatedAt = updatedAt ?? confirmedAt
    }
}

enum ClassificationError: Error, Equatable, LocalizedError {
    case transactionNotFound, wrongDirection, loanRequired, loanNotFound, personalDebtRequired, personalDebtNotFound
    case linkedExpenseNotFound, linkedExpenseNotAnExpense, linkedExpenseIsSplit, linkedExpenseOtherCurrency, linkedToItself
    case reimbursementTooLarge, invalidExpectedAmount, nameTooLong, currencyMismatch, tooMany, alreadyLoanPayment
    case expenseSmallerThanReimbursements

    var errorDescription: String? {
        switch self {
        case .transactionNotFound: "That transaction no longer exists."
        case .wrongDirection: "That purpose doesn't fit the way this money moved."
        case .loanRequired: "Choose the loan this belongs to."
        case .loanNotFound: "That loan no longer exists."
        case .personalDebtRequired: "Choose who this was lent to or borrowed from."
        case .personalDebtNotFound: "That record no longer exists."
        case .linkedExpenseNotFound: "The expense no longer exists."
        case .linkedExpenseNotAnExpense: "A reimbursement can only be linked to an expense."
        case .linkedExpenseIsSplit: "That expense is split with other people. Record the repayment in Settle Up so it isn't taken off twice."
        case .linkedExpenseOtherCurrency: "The expense is in a different currency."
        case .linkedToItself: "A transaction can't pay back itself."
        case .reimbursementTooLarge: "That would pay back more than the expense. Link a smaller amount or another expense."
        case .invalidExpectedAmount: "Enter an amount between zero and the expense."
        case .nameTooLong: "Use a name of up to \(TransactionClassificationRecord.maximumNameLength) characters."
        case .currencyMismatch: "The transaction is in a different currency."
        case .tooMany: "You've reached the most TallySeam keeps here."
        case .alreadyLoanPayment: "This transaction is a loan payment. Change it from the loan."
        case .expenseSmallerThanReimbursements: "More has already been paid back for this expense than the new amount. Unlink a reimbursement first."
        }
    }
}
