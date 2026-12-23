import Foundation

// Quick Add 3.0: unified money movement. The pure parts.
//
// Quick Add keeps three choices on its surface (Expense, Income, Transfer). Everything else, such as a loan payment,
// an investment contribution or money lent to a friend, is a destination or a purpose of one of those three, and is
// recorded by the services that already own it: `TransactionRepository` for ordinary entries, `LiabilityRepository`
// for loan payments, purposes and personal debts, and `InvestmentRepository` for holdings. This file only decides
// what to offer, what to call things, what is still missing and what a save will do. No SwiftData, no clock reads.

// MARK: - Records Quick Add can point at

/// An open loan Quick Add can pay (decoupled from SwiftData).
struct MovementLoan: Identifiable, Equatable, Hashable, Sendable {
    var id: UUID
    var name: String
    var kind: LoanKind
    var lender: String
    var currencyCode: String
    /// The card this loan is, for credit card debt. Such a loan is paid by a transfer to the card.
    var cardPaymentMethodId: UUID?
    /// The usual payment, when the person entered one. Offered, never filled in automatically.
    var paymentMinorUnits: Int64?

    init(id: UUID, name: String, kind: LoanKind, lender: String = "", currencyCode: String, cardPaymentMethodId: UUID? = nil,
         paymentMinorUnits: Int64? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.lender = lender; self.currencyCode = currencyCode
        self.cardPaymentMethodId = cardPaymentMethodId; self.paymentMinorUnits = paymentMinorUnits
    }

    init(_ r: LoanRecord) {
        self.init(id: r.id, name: r.name, kind: r.kind, lender: r.lender, currencyCode: r.currencyCode,
                  cardPaymentMethodId: r.cardPaymentMethodId, paymentMinorUnits: r.paymentMinorUnits)
    }
}

/// An open personal debt (money lent or borrowed) with what is still owed.
struct MovementDebt: Identifiable, Equatable, Hashable, Sendable {
    var id: UUID
    var direction: PersonalDebtDirection
    var counterparty: String
    var currencyCode: String
    var remainingMinorUnits: Int64
}

/// A recent expense a reimbursement can pay back.
struct MovementExpense: Identifiable, Equatable, Hashable, Sendable {
    var id: UUID
    var title: String
    var date: Date
    var amountMinorUnits: Int64
    var currencyCode: String
}

// MARK: - Destinations

/// Where the money of a Transfer went. Built only from the person's own records, never invented.
enum MovementDestination: Hashable, Sendable {
    /// One of the person's own accounts (checking, savings, cash, other).
    case account(UUID)
    /// A credit card: the transfer is a repayment.
    case card(UUID)
    /// An investment account (a payment method of type Investment Account).
    case investmentAccount(UUID)
    /// Buy or sell shares with money already in an investment account. Updates holdings; no cash leaves.
    case investmentTrade
    /// A loan: the payment is recorded through the loan payment workflow.
    case loan(UUID)
    /// Paying back money borrowed from a person (an open "borrowed" personal debt).
    case borrowedFrom(UUID)
    /// Money lent to someone (a new or an existing "lent" personal debt).
    case lendTo
    /// Money sent abroad, with both currencies: the Tally Global transfer form.
    case international
    /// Someone else's account. Recorded as money out, with a purpose the person chooses.
    case external

    /// The account id, when the destination is one of the person's payment methods.
    var paymentMethodId: UUID? {
        switch self {
        case .account(let id), .card(let id), .investmentAccount(let id): id
        default: nil
        }
    }
}

enum DestinationGroup: String, CaseIterable, Sendable {
    case myAccounts, creditCards, loansAndDebts, investments, other

    var title: String {
        switch self {
        case .myAccounts: "My accounts"
        case .creditCards: "Credit cards"
        case .loansAndDebts: "Loans & Debts"
        case .investments: "Investments"
        case .other: "Other financial activities"
        }
    }
}

struct DestinationOption: Identifiable, Hashable, Sendable {
    var destination: MovementDestination
    var group: DestinationGroup
    var title: String
    var subtitle: String?
    var symbol: String
    var id: MovementDestination { destination }
}

enum MovementCatalog {
    /// Account types that are the person's own money accounts. Apple Pay is a channel, never a destination.
    static func isOwnAccount(_ type: PaymentMethodType) -> Bool {
        switch type {
        case .cash, .debitCard, .bankTransfer, .other: true
        case .creditCard, .applePay, .investment: false
        }
    }

    /// The destinations a transfer from `sourceId` can go to, grouped, in a stable order. Inactive accounts and the
    /// source itself are never offered; closed loans and settled debts aren't either.
    static func destinations(sourceId: UUID?, methods: [QuickCaptureMethod], loans: [MovementLoan], debts: [MovementDebt],
                             currencyCode: String) -> [(group: DestinationGroup, options: [DestinationOption])] {
        let active = methods.filter { $0.isActive && $0.id != sourceId }
        var byGroup: [DestinationGroup: [DestinationOption]] = [:]
        for m in active {
            switch m.type {
            case .creditCard:
                byGroup[.creditCards, default: []].append(DestinationOption(destination: .card(m.id), group: .creditCards, title: m.name,
                                                                          subtitle: "Credit card repayment", symbol: m.type.symbol))
            case .investment:
                byGroup[.investments, default: []].append(DestinationOption(destination: .investmentAccount(m.id), group: .investments,
                                                                          title: m.name, subtitle: m.type.displayName, symbol: m.type.symbol))
            case .applePay:
                continue
            default:
                byGroup[.myAccounts, default: []].append(DestinationOption(destination: .account(m.id), group: .myAccounts, title: m.name,
                                                                         subtitle: m.type.displayName, symbol: m.type.symbol))
            }
        }
        // A card's debt is paid by a transfer to the card, so a loan that is a card only shows when the card is inactive.
        let activeCards = Set(methods.filter { $0.isActive && $0.type == .creditCard }.map(\.id))
        for loan in loans where loan.cardPaymentMethodId.map({ !activeCards.contains($0) }) ?? true {
            let other = loan.currencyCode != currencyCode ? " · in \(loan.currencyCode)" : ""
            byGroup[.loansAndDebts, default: []].append(DestinationOption(destination: .loan(loan.id), group: .loansAndDebts, title: loan.name,
                                                                        subtitle: loan.kind.title + other, symbol: loan.kind.symbol))
        }
        for debt in debts where debt.direction == .borrowed && debt.remainingMinorUnits > 0 {
            byGroup[.loansAndDebts, default: []].append(DestinationOption(
                destination: .borrowedFrom(debt.id), group: .loansAndDebts, title: "Borrowed from \(debt.counterparty)",
                subtitle: "\(CurrencyMath.format(debt.remainingMinorUnits, currencyCode: debt.currencyCode)) still owed", symbol: "person.2.fill"))
        }
        byGroup[.investments, default: []].append(DestinationOption(destination: .investmentTrade, group: .investments,
                                                                   title: "Buy or sell an investment",
                                                                   subtitle: "With money already in an investment account",
                                                                   symbol: "chart.bar.xaxis"))
        byGroup[.other] = [
            DestinationOption(destination: .lendTo, group: .other, title: "Money lent to someone", subtitle: "Owed back to you",
                              symbol: "person.2.fill"),
            DestinationOption(destination: .international, group: .other, title: "International transfer",
                              subtitle: "Sent and received amounts in both currencies", symbol: "globe"),
            DestinationOption(destination: .external, group: .other, title: "Payment to someone else",
                              subtitle: "You choose what it was for", symbol: "arrow.up.right.circle"),
        ]
        return DestinationGroup.allCases.compactMap { g in
            guard let options = byGroup[g], !options.isEmpty else { return nil }
            return (g, options)
        }
    }
}

// MARK: - Purposes

enum MovementPurposes {
    /// The purpose suggested for a transfer. Shown and editable; never applied to a record that already exists.
    static func suggested(sourceType: PaymentMethodType?, destination: MovementDestination,
                          destinationType: PaymentMethodType?) -> TransactionPurpose {
        switch destination {
        case .account:
            if sourceType == .investment { return .investmentWithdrawal }
            if destinationType == .cash && sourceType != .cash { return .cashWithdrawal }
            if sourceType == .cash && destinationType != .cash { return .cashDeposit }
            return .internalTransfer
        case .card: return .creditCardRepayment
        case .investmentAccount: return sourceType == .investment ? .internalTransfer : .investmentContribution
        case .investmentTrade: return .investmentPurchase
        case .loan: return .loanPayment
        case .borrowedFrom: return .borrowedMoneyRepaid
        case .lendTo: return .moneyLent
        case .international: return .internationalTransfer
        case .external: return .externalPayment
        }
    }

    /// Purposes a transfer to one of the person's own accounts may be changed to. All of them keep the money the
    /// person's own, so none is spending or income.
    static func transferChoices(for destination: MovementDestination) -> [TransactionPurpose] {
        switch destination {
        case .account: [.internalTransfer, .savingsContribution, .cashWithdrawal, .cashDeposit, .investmentWithdrawal]
        case .card: [.creditCardRepayment]
        case .investmentAccount: [.investmentContribution, .internalTransfer]
        case .external: [.externalPayment, .giftGiven, .familySupport, .splitSettlement, .reimbursableExpense]
        default: [suggested(sourceType: nil, destination: destination, destinationType: nil)]
        }
    }

    /// "What was it for?" choices for an expense or an income, ordinary first. A payment channel (Zelle, Venmo,
    /// PayPal) never chooses one: only the person does. Money received for a split expense isn't offered: it isn't
    /// income, and only Settle Up lowers what the other person owes.
    static func choices(for type: TransactionType) -> [TransactionPurpose] {
        switch type {
        case .expense: [.expense, .giftGiven, .familySupport, .splitSettlement, .moneyLent, .borrowedMoneyRepaid, .reimbursableExpense,
                        .investmentFee]
        case .income: [.income, .giftReceived, .familySupport, .reimbursement, .moneyBorrowed, .loanRepaymentReceived,
                       .dividend, .investmentIncome]
        default: []
        }
    }

    /// Short chip titles that avoid accounting words.
    static func chipTitle(_ p: TransactionPurpose, type: TransactionType) -> String {
        switch p {
        case .expense: "Ordinary expense"
        case .income: "Ordinary income"
        case .giftGiven, .giftReceived: "Gift"
        case .familySupport: "Family support"
        case .splitSettlement: "Split settlement"
        case .moneyLent: "Money I lent"
        case .moneyBorrowed: "Money I borrowed"
        case .borrowedMoneyRepaid: "Paying back a loan from a person"
        case .loanRepaymentReceived: "Paid back money I lent"
        case .reimbursement: "Expense reimbursement"
        case .reimbursableExpense: "To be reimbursed"
        case .investmentFee: "Investment fee"
        case .dividend: "Dividend"
        case .investmentIncome: "Investment income"
        default: p.title
        }
    }

    /// Purposes that are about a person, so the counterparty is called "Person".
    static func isPersonal(_ p: TransactionPurpose) -> Bool {
        switch p {
        case .giftGiven, .giftReceived, .familySupport, .splitSettlement, .moneyLent, .moneyBorrowed, .borrowedMoneyRepaid,
             .loanRepaymentReceived, .reimbursement: true
        default: false
        }
    }
}

// MARK: - What the person is doing

/// What a Quick Add entry is, decided from the type, the destination and the purpose.
enum MovementActivity: Equatable, Sendable {
    case expense
    case income
    case internalTransfer
    case cardRepayment
    case loanPayment
    case investmentContribution
    case investmentWithdrawal
    case investmentTrade
    case international
    case personal(TransactionPurpose)
    /// Money out to someone else, or an expense/income with a purpose that isn't about a person (dividend, fee).
    case purposed(TransactionPurpose)

    static func resolve(type: TransactionType, destination: MovementDestination?, purpose: TransactionPurpose?) -> MovementActivity {
        switch type {
        case .transfer:
            switch destination {
            case .card: return .cardRepayment
            case .loan: return .loanPayment
            case .investmentTrade: return .investmentTrade
            case .international: return .international
            case .borrowedFrom: return .personal(.borrowedMoneyRepaid)
            case .lendTo: return .personal(.moneyLent)
            case .external:
                let p = purpose ?? .externalPayment
                return MovementPurposes.isPersonal(p) ? .personal(p) : .purposed(p)
            case .investmentAccount:
                return purpose == .internalTransfer ? .internalTransfer : .investmentContribution
            case .account:
                return purpose == .investmentWithdrawal ? .investmentWithdrawal : .internalTransfer
            case nil:
                return .internalTransfer
            }
        case .income, .expense:
            guard let p = purpose, p != .expense, p != .income, p != .unclassified else { return type == .income ? .income : .expense }
            return MovementPurposes.isPersonal(p) ? .personal(p) : .purposed(p)
        case .adjustment:
            return .expense
        }
    }

    /// A payment to or from a person: the name field is "Person" and it is never saved as a merchant.
    var isPersonalPayment: Bool {
        if case .personal = self { return true }
        return false
    }

    /// True for anything beyond an ordinary expense, income or transfer between the person's own accounts.
    var isAdvanced: Bool {
        switch self {
        case .expense, .income, .internalTransfer: false
        default: true
        }
    }
}

/// The words Quick Add uses for an activity, so nothing is called a merchant that isn't one.
struct MovementLabels: Equatable, Sendable {
    /// The name field: who was paid, or who paid. nil hides the field (a transfer between the person's own accounts).
    var counterparty: String?
    var counterpartyPlaceholder: String
    /// The category section title; nil when categories don't apply.
    var category: String?
    var source: String
    var destination: String?
    /// The title of the purpose or breakdown row, when one shows.
    var detail: String?

    static func of(_ activity: MovementActivity) -> MovementLabels {
        switch activity {
        case .expense:
            MovementLabels(counterparty: "Merchant", counterpartyPlaceholder: "Enter merchant", category: "Category", source: "Paid with")
        case .income:
            MovementLabels(counterparty: "Received from", counterpartyPlaceholder: "Enter payer", category: "Income category",
                           source: "Received into")
        case .internalTransfer, .cardRepayment, .international:
            MovementLabels(counterparty: nil, counterpartyPlaceholder: "", source: "From", destination: "To", detail: "Purpose")
        case .loanPayment:
            MovementLabels(counterparty: nil, counterpartyPlaceholder: "", source: "Pay from", destination: "Loan", detail: "Payment breakdown")
        case .investmentContribution:
            MovementLabels(counterparty: nil, counterpartyPlaceholder: "", source: "From account", destination: "Investment account",
                           detail: "Purpose")
        case .investmentWithdrawal:
            MovementLabels(counterparty: nil, counterpartyPlaceholder: "", source: "From investment account", destination: "To account",
                           detail: "Purpose")
        case .investmentTrade:
            MovementLabels(counterparty: nil, counterpartyPlaceholder: "", source: "Investment account", destination: "Holding")
        case .personal(let p):
            MovementLabels(counterparty: "Person", counterpartyPlaceholder: "Enter name", category: nil,
                           source: CashDirection.ofPurpose(p) == .moneyIn ? "Received into" : "Paid from", destination: nil,
                           detail: "Related debt or receivable")
        case .purposed(let p):
            CashDirection.ofPurpose(p) == .moneyIn
                ? MovementLabels(counterparty: "Received from", counterpartyPlaceholder: "Enter payer", category: "Income category",
                                 source: "Received into", detail: "Purpose")
                : MovementLabels(counterparty: "Paid to", counterpartyPlaceholder: "Enter name", category: "Category", source: "Paid from",
                                 detail: "Purpose")
        }
    }
}

extension CashDirection {
    /// The way money moves for a purpose that only fits one way in or out. Ambiguous purposes read as money out.
    static func ofPurpose(_ p: TransactionPurpose) -> CashDirection {
        p.directions.contains(.moneyIn) && !p.directions.contains(.moneyOut) ? .moneyIn : .moneyOut
    }
}

// MARK: - Titles

enum MovementTitle {
    /// The title for money between the person and someone they named: "Lent to Sam". Without a name, the purpose alone.
    static func person(_ purpose: TransactionPurpose, name: String?) -> String {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return purpose.title }
        switch purpose {
        case .moneyLent: return "Lent to \(name)"
        case .moneyBorrowed: return "Borrowed from \(name)"
        case .loanRepaymentReceived: return "Repayment from \(name)"
        case .borrowedMoneyRepaid: return "Repayment to \(name)"
        case .giftGiven: return "Gift to \(name)"
        case .giftReceived: return "Gift from \(name)"
        case .reimbursement: return "Reimbursement from \(name)"
        default: return "\(purpose.title): \(name)"
        }
    }

    /// True for a title TallySeam filled in (a category's name, a purpose, the type), so it says nothing about where
    /// the money went and is never learned as a merchant's name.
    static func isFilledIn(_ title: String, type: TransactionType, isRefund: Bool, categoryName: String?) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var known = [TransactionDraft.genericTitle(type: type, isRefund: isRefund), TransactionDraft.genericTitle(type: type, isRefund: false),
                     categoryName ?? "", "Imported transaction"]
        known += TransactionPurpose.allCases.map(\.title)
        return t.isEmpty || known.contains { $0.lowercased() == t }
    }

    /// The title used when the person typed neither a description nor a merchant. In order: the purpose (when it
    /// isn't ordinary, with the person when there is one), the category, then the type. A merchant is never made up.
    static func fallback(type: TransactionType, isRefund: Bool, categoryName: String?, purpose: TransactionPurpose?,
                         loanName: String? = nil, destinationName: String? = nil, personName: String? = nil) -> String {
        if let loanName, purpose == .loanPayment { return "\(loanName) payment" }
        if purpose == .creditCardRepayment { return destinationName.map { "\($0) payment" } ?? "Card payment" }
        if let p = purpose, p != .expense, p != .income, p != .unclassified, p != .internalTransfer { return person(p, name: personName) }
        if let name = categoryName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, type.categoryKind != nil { return name }
        return TransactionDraft.genericTitle(type: type, isRefund: isRefund)
    }
}

// MARK: - Inline guidance

/// Something still missing before Save, said plainly where it applies. A blocking issue disables Save.
struct MovementIssue: Equatable, Hashable, Sendable, Identifiable {
    enum Field: String, Sendable { case amount, source, destination, person, debt, breakdown, currency, holding }
    var field: Field
    var message: String
    var id: String { field.rawValue + message }
}

struct MovementInput: Equatable, Sendable {
    var type: TransactionType
    var amountMinorUnits: Int64?
    var currencyCode: String
    var sourceId: UUID?
    var destination: MovementDestination?
    var purpose: TransactionPurpose?
    var counterparty: String = ""
    var debt: MovementDebt?
    var loan: MovementLoan?
    /// nil = "I'll add the breakdown later".
    var allocation: LoanAllocation?
    /// True when the breakdown fields hold text that doesn't parse.
    var allocationTextInvalid = false
}

enum MovementValidation {
    /// What is still needed, in screen order. Merchant, description and notes are never required.
    static func issues(_ i: MovementInput) -> [MovementIssue] {
        var out: [MovementIssue] = []
        let activity = MovementActivity.resolve(type: i.type, destination: i.destination, purpose: i.purpose)
        if i.type == .transfer {
            if i.destination == nil {
                out.append(MovementIssue(field: .destination, message: "Choose where the money went."))
            } else if let to = i.destination?.paymentMethodId, to == i.sourceId {
                out.append(MovementIssue(field: .destination, message: "An account can't transfer to itself. Choose another account."))
            }
        }
        if case .loanPayment = activity {
            if let loan = i.loan {
                if loan.currencyCode != i.currencyCode {
                    out.append(MovementIssue(field: .currency, message: "This loan is in \(loan.currencyCode). Enter the payment in \(loan.currencyCode)."))
                }
                if i.allocationTextInvalid {
                    out.append(MovementIssue(field: .breakdown, message: "One of the breakdown amounts isn't valid."))
                } else if let a = i.allocation, let amount = i.amountMinorUnits, amount > 0, !a.isValid(forPayment: amount) {
                    let left = a.remaining(ofPayment: amount)
                    out.append(MovementIssue(field: .breakdown, message: left > 0
                        ? "The breakdown is \(CurrencyMath.format(left, currencyCode: i.currencyCode)) short of the payment. Finish it, or choose “I'll add the breakdown later”."
                        : "The breakdown is \(CurrencyMath.format(left.magnitudeClamped, currencyCode: i.currencyCode)) more than the payment."))
                }
            } else {
                out.append(MovementIssue(field: .destination, message: "Choose the loan."))
            }
        }
        if case .personal(let p) = activity {
            let name = i.counterparty.trimmingCharacters(in: .whitespacesAndNewlines)
            switch p {
            case .moneyLent, .moneyBorrowed:
                if i.debt == nil && name.isEmpty { out.append(MovementIssue(field: .person, message: "Enter who this was \(p == .moneyLent ? "lent to" : "borrowed from").")) }
            case .loanRepaymentReceived, .borrowedMoneyRepaid:
                if let d = i.debt {
                    if d.currencyCode != i.currencyCode {
                        out.append(MovementIssue(field: .currency, message: "That record is in \(d.currencyCode). Enter the amount in \(d.currencyCode)."))
                    } else if let amount = i.amountMinorUnits, amount > d.remainingMinorUnits {
                        out.append(MovementIssue(field: .debt, message: "That's more than the \(CurrencyMath.format(d.remainingMinorUnits, currencyCode: d.currencyCode)) still owed."))
                    }
                } else {
                    out.append(MovementIssue(field: .debt, message: p == .loanRepaymentReceived ? "Choose whose repayment this is." : "Choose which money you're paying back."))
                }
            default:
                break
            }
            if (p == .moneyLent || p == .moneyBorrowed), let d = i.debt, d.currencyCode != i.currencyCode {
                out.append(MovementIssue(field: .currency, message: "That record is in \(d.currencyCode). Enter the amount in \(d.currencyCode)."))
            }
        }
        return out
    }
}

// MARK: - Financial impact preview

struct ImpactLine: Equatable, Hashable, Sendable, Identifiable {
    var label: String
    /// nil for a line that is a statement rather than an amount.
    var amountMinorUnits: Int64?
    var detail: String?
    var id: String { label }
}

enum MovementImpact {
    /// A short, honest preview of what saving will do. Only effects the records support: it never says net worth is
    /// unchanged, and it never shows a principal reduction without a confirmed breakdown.
    static func preview(activity: MovementActivity, amountMinorUnits: Int64?, allocation: LoanAllocation?, debt: MovementDebt?,
                        destinationName: String?) -> [ImpactLine] {
        guard let amount = amountMinorUnits, amount > 0 else { return [] }
        switch activity {
        case .expense, .income:
            return []
        case .internalTransfer:
            return [ImpactLine(label: "Moved between your accounts", amountMinorUnits: amount),
                    ImpactLine(label: "Spending and income", detail: "Unchanged")]
        case .cardRepayment:
            return [ImpactLine(label: "Paid toward \(destinationName ?? "the card") balance", amountMinorUnits: amount),
                    ImpactLine(label: "Spending", detail: "Not counted as another purchase")]
        case .loanPayment:
            var lines = [ImpactLine(label: "Cash paid", amountMinorUnits: amount)]
            if let a = allocation, a.isValid(forPayment: amount) {
                lines.append(ImpactLine(label: "Confirmed principal reduction", amountMinorUnits: a.principalMinorUnits))
                lines.append(ImpactLine(label: "Interest, fees and charges (spending)", amountMinorUnits: a.spendingMinorUnits))
            } else {
                lines.append(ImpactLine(label: "Confirmed principal reduction", detail: "None yet, until you add the breakdown"))
                lines.append(ImpactLine(label: "Remaining amount requiring allocation", amountMinorUnits: amount))
            }
            return lines
        case .investmentContribution:
            return [ImpactLine(label: "Moved into \(destinationName ?? "your investment account")", amountMinorUnits: amount),
                    ImpactLine(label: "Ordinary spending", detail: "Unchanged"), ImpactLine(label: "Income", detail: "Unchanged"),
                    ImpactLine(label: "Holdings", detail: "Unchanged until you record a purchase")]
        case .investmentWithdrawal:
            return [ImpactLine(label: "Moved out of your investment account", amountMinorUnits: amount),
                    ImpactLine(label: "Income", detail: "Unchanged"), ImpactLine(label: "Ordinary spending", detail: "Unchanged")]
        case .investmentTrade, .international:
            return []
        case .personal(let p):
            switch p {
            case .moneyLent:
                return [ImpactLine(label: "Owed back to you", amountMinorUnits: (debt?.remainingMinorUnits ?? 0).addingClamped(amount)),
                        ImpactLine(label: "Spending", detail: "Not counted")]
            case .moneyBorrowed:
                return [ImpactLine(label: "You'll owe", amountMinorUnits: (debt?.remainingMinorUnits ?? 0).addingClamped(amount)),
                        ImpactLine(label: "Income", detail: "Not counted")]
            case .loanRepaymentReceived:
                guard let d = debt else { return [] }
                return [ImpactLine(label: "\(d.counterparty) will still owe", amountMinorUnits: max(0, d.remainingMinorUnits.subtractingClamped(amount))),
                        ImpactLine(label: "Income", detail: "Not counted")]
            case .borrowedMoneyRepaid:
                guard let d = debt else { return [] }
                return [ImpactLine(label: "You'll still owe \(d.counterparty)", amountMinorUnits: max(0, d.remainingMinorUnits.subtractingClamped(amount))),
                        ImpactLine(label: "Spending", detail: "Not counted")]
            case .reimbursement:
                return [ImpactLine(label: "Paid back to you", amountMinorUnits: amount),
                        ImpactLine(label: "Income", detail: "Not counted; it lowers the expense it pays back")]
            default:
                return [ImpactLine(label: p.title, amountMinorUnits: amount, detail: p.explanation)]
            }
        case .purposed(let p):
            return [ImpactLine(label: p.title, amountMinorUnits: amount, detail: p.explanation)]
        }
    }
}

// MARK: - Loan breakdown text

/// The typed parts of a payment. Parsing is strict: a part that doesn't parse makes the whole breakdown invalid,
/// so a typo can never be saved as zero.
struct AllocationText: Equatable, Sendable {
    var principal = ""
    var interest = ""
    var fees = ""
    var escrow = ""
    var insurance = ""
    var other = ""

    init() {}

    init(_ a: LoanAllocation, currencyCode: String) {
        func text(_ v: Int64) -> String { v == 0 ? "" : TransactionDraft.editableAmount(v, currencyCode: currencyCode) }
        principal = text(a.principalMinorUnits); interest = text(a.interestMinorUnits); fees = text(a.feesMinorUnits)
        escrow = text(a.escrowMinorUnits); insurance = text(a.insuranceMinorUnits); other = text(a.otherMinorUnits)
    }

    var isEmpty: Bool { [principal, interest, fees, escrow, insurance, other].allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }

    /// The breakdown, or nil when a part isn't a valid amount. An empty part is zero.
    func allocation(currencyCode: String) -> LoanAllocation? {
        func value(_ text: String) -> Int64? {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? 0 : CurrencyMath.parseTyped(t, currencyCode: currencyCode)
        }
        guard let p = value(principal), let i = value(interest), let f = value(fees), let e = value(escrow), let n = value(insurance),
              let o = value(other) else { return nil }
        return LoanAllocation(principalMinorUnits: p, interestMinorUnits: i, feesMinorUnits: f, escrowMinorUnits: e, insuranceMinorUnits: n,
                              otherMinorUnits: o)
    }
}

// MARK: - Investment trades

/// A purchase or sale of shares with money already in an investment account. It changes the holding only: the cash
/// that funded it was already moved by a contribution, so no transaction is recorded and nothing is counted twice.
struct InvestmentTrade: Equatable, Sendable {
    enum Side: String, Sendable, CaseIterable, Identifiable {
        case buy, sell
        var id: String { rawValue }
        var title: String { self == .buy ? "Buy" : "Sell" }
    }

    var side: Side
    var ticker: String
    var quantityMicros: Int64
    /// Per share, in minor units of `currencyCode`, as the person typed it. Never fetched.
    var priceMinorUnits: Int64
    var feesMinorUnits: Int64 = 0
    var currencyCode: String
}

/// The price and fees typed in the trade form, with the currency they were typed in. Choosing a holding held in
/// another currency clears them, so "150.00" typed for dollars is never read as 150 euros or 15,000 yen.
struct TradePriceEntry: Equatable, Sendable {
    var currencyCode: String
    var priceText = ""
    var feesText = ""

    /// Moves the entry to the currency of the chosen holding. Returns true when typed text was cleared.
    @discardableResult
    mutating func use(currencyCode new: String) -> Bool {
        guard new != currencyCode else { return false }
        let hadText = !priceText.trimmingCharacters(in: .whitespaces).isEmpty || !feesText.trimmingCharacters(in: .whitespaces).isEmpty
        currencyCode = new
        priceText = ""
        feesText = ""
        return hadText
    }
}

enum InvestmentTradeError: Error, Equatable, LocalizedError {
    case invalidQuantity, invalidPrice, invalidFees, currencyMismatch, moreThanHeld, holdingRequired, tooLarge

    var errorDescription: String? {
        switch self {
        case .invalidQuantity: "Enter a number of shares above zero, with up to six decimal places."
        case .invalidPrice: "Enter the price per share you paid or received."
        case .invalidFees: "Enter fees of zero or more."
        case .currencyMismatch: "This holding is in another currency. Record the trade in the holding's currency."
        case .moreThanHeld: "That's more shares than you hold."
        case .holdingRequired: "Choose the holding you sold."
        case .tooLarge: "That amount is too large."
        }
    }
}

/// The holding after a trade.
struct HoldingPosition: Equatable, Sendable {
    var shareMicros: Int64
    /// Average cost per share in minor units (fees included in the cost of a purchase).
    var averageCostMinorUnits: Int64
}

enum InvestmentTradeMath {
    /// Applies a trade to a holding (nil for a new one). A purchase adds shares and folds the price and fees into
    /// the average cost; a sale removes shares and leaves the average cost as it was. Selling every share returns a
    /// position of zero shares, which the caller removes. Decimal arithmetic; rounded to whole minor units.
    static func apply(_ trade: InvestmentTrade, to holding: HoldingPosition?, holdingCurrency: String?) throws -> HoldingPosition {
        guard trade.quantityMicros > 0 else { throw InvestmentTradeError.invalidQuantity }
        guard trade.priceMinorUnits >= 0, CurrencyMath.isWithinLimit(trade.priceMinorUnits) else { throw InvestmentTradeError.invalidPrice }
        guard trade.feesMinorUnits >= 0, CurrencyMath.isWithinLimit(trade.feesMinorUnits) else { throw InvestmentTradeError.invalidFees }
        if let c = holdingCurrency, c != trade.currencyCode { throw InvestmentTradeError.currencyMismatch }
        switch trade.side {
        case .buy:
            let old = holding ?? HoldingPosition(shareMicros: 0, averageCostMinorUnits: 0)
            let (shares, overflow) = old.shareMicros.addingReportingOverflow(trade.quantityMicros)
            guard !overflow else { throw InvestmentTradeError.tooLarge }
            let million = Decimal(1_000_000)
            let oldCost = Decimal(old.shareMicros) / million * Decimal(old.averageCostMinorUnits)
            let newCost = Decimal(trade.quantityMicros) / million * Decimal(trade.priceMinorUnits) + Decimal(trade.feesMinorUnits)
            var average = (oldCost + newCost) / (Decimal(shares) / million)
            var rounded = Decimal()
            NSDecimalRound(&rounded, &average, 0, .plain)
            guard rounded <= Decimal(CurrencyMath.maximumMinorUnits) else { throw InvestmentTradeError.tooLarge }
            return HoldingPosition(shareMicros: shares, averageCostMinorUnits: NSDecimalNumber(decimal: rounded).int64Value)
        case .sell:
            guard let old = holding else { throw InvestmentTradeError.holdingRequired }
            guard trade.quantityMicros <= old.shareMicros else { throw InvestmentTradeError.moreThanHeld }
            return HoldingPosition(shareMicros: old.shareMicros - trade.quantityMicros, averageCostMinorUnits: old.averageCostMinorUnits)
        }
    }

    /// Price times shares, plus fees for a purchase or minus fees for a sale: the cash the trade used or produced
    /// inside the investment account. Shown only; brokerage cash isn't tracked.
    static func cashValue(_ trade: InvestmentTrade) -> Int64 {
        let gross = InvestmentMath.value(shareMicros: trade.quantityMicros, priceMinorUnits: trade.priceMinorUnits)
        return trade.side == .buy ? gross.addingClamped(trade.feesMinorUnits) : max(0, gross.subtractingClamped(trade.feesMinorUnits))
    }
}
