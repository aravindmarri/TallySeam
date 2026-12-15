import Foundation

// The classification assistant. Pure and deterministic: the same records always give the same question.
//
// It only ever suggests. Nothing here changes a transaction; a purpose is saved only when the person picks one.
// Suggestions come from stored facts (amounts, names the person typed for a loan or a person, account types),
// never from editable notes, and a payment channel is never taken as a purpose.

struct ClassificationSuggestion: Hashable, Sendable, Identifiable {
    var purpose: TransactionPurpose
    var loanId: UUID?
    var personalDebtId: UUID?
    var linkedTransactionId: UUID?
    var counterparty: String?
    /// What the option says, for example "Repayment from Sam".
    var title: String
    /// Why it is offered, when a stored fact supports it. nil for the general options every question has.
    var evidence: String?

    var id: String {
        [purpose.rawValue, loanId?.uuidString, personalDebtId?.uuidString, linkedTransactionId?.uuidString].compactMap { $0 }.joined(separator: "|")
    }
    var hasEvidence: Bool { evidence != nil }
}

struct ClassificationQuestion: Equatable, Sendable {
    var prompt: String
    /// The channel named in the description, shown as a fact beside the question.
    var channel: PaymentChannel?
    /// Options backed by a stored fact come first, then the general ones.
    var suggestions: [ClassificationSuggestion]
    /// True when the transaction's meaning really is open (money through a person-to-person service, a payment that
    /// looks like it belongs to a loan…). False when the options are only offered on request.
    var isAmbiguous: Bool
}

struct ClassificationContext: Sendable {
    struct Account: Hashable, Sendable {
        var id: UUID
        var name: String
        var type: PaymentMethodType
    }
    var accounts: [Account] = []
    var ledger: LiabilityLedger = .empty
    /// Raw transaction records, to find expenses waiting for a reimbursement.
    var records: [TransactionRecord] = []
    var calendar: Calendar
}

enum ClassificationAdvisor {
    /// Channels people use to pay each other, where the purpose is usually not obvious.
    static let personToPerson: Set<PaymentChannel> = [.zelle, .venmo, .payPal, .cashApp, .upi]

    /// The question for one transaction, or nil when it already has a confirmed purpose or is an adjustment.
    static func question(for record: TransactionRecord, context: ClassificationContext) -> ClassificationQuestion? {
        guard record.transactionType != .adjustment,
              !context.ledger.classifications.contains(where: { $0.transactionId == record.id }) else { return nil }
        let direction = CashDirection(record)
        let channel = PaymentChannel.detect(in: record)
        let words = tokens(record)
        var backed: [ClassificationSuggestion] = []
        var ambiguous = false

        switch direction {
        case .moneyIn:
            backed += lentRepayments(record, words: words, context: context)
            backed += reimbursements(record, context: context)
            if let c = channel, personToPerson.contains(c) { ambiguous = true }
            if words.contains("refund") || words.contains("reimbursement") || words.contains("reimburse") { ambiguous = true }
        case .moneyOut:
            backed += loanPayments(record, words: words, context: context)
            backed += borrowedRepayments(record, words: words, context: context)
            if let c = channel, personToPerson.contains(c), c != .payPal { ambiguous = true }
        case .internalMove:
            backed += loanPayments(record, words: words, context: context)
            backed += accountBased(record, context: context)
        }
        if !backed.isEmpty { ambiguous = true }

        let backedPurposes = Set(backed.map(\.purpose))
        let general = generalChoices(direction).filter { !backedPurposes.contains($0) || $0.needsLoan || $0.needsPersonalDebt }
            .map { ClassificationSuggestion(purpose: $0, title: generalTitle($0, direction: direction), evidence: nil) }
        let prompt: String
        switch direction {
        case .moneyIn: prompt = "What was this money for?"
        case .moneyOut: prompt = "What was this payment for?"
        case .internalMove: prompt = "What kind of transfer was this?"
        }
        return ClassificationQuestion(prompt: prompt, channel: channel, suggestions: backed + general, isAmbiguous: ambiguous)
    }

    /// The general options, in the order they are asked.
    static func generalChoices(_ direction: CashDirection) -> [TransactionPurpose] {
        switch direction {
        case .moneyIn:
            [.reimbursement, .loanRepaymentReceived, .moneyBorrowed, .giftReceived, .workPayment, .internalTransfer, .refund, .income]
        case .moneyOut:
            [.expense, .loanPayment, .borrowedMoneyRepaid, .moneyLent, .giftGiven, .creditCardRepayment, .investmentContribution, .internalTransfer]
        case .internalMove:
            [.internalTransfer, .creditCardRepayment, .investmentContribution, .investmentWithdrawal, .savingsContribution, .loanPayment,
             .cashWithdrawal, .cashDeposit]
        }
    }

    private static func generalTitle(_ purpose: TransactionPurpose, direction: CashDirection) -> String {
        switch (purpose, direction) {
        case (.reimbursement, _): "Reimbursement for an expense"
        case (.loanRepaymentReceived, _): "Repayment of money I lent"
        case (.moneyBorrowed, _): "Money I borrowed"
        case (.internalTransfer, _): "Transfer between my own accounts"
        case (.expense, _): "An ordinary expense"
        case (.income, _): "Other income"
        default: purpose.title
        }
    }

    // MARK: Evidence

    private static func lentRepayments(_ r: TransactionRecord, words: Set<String>, context: ClassificationContext) -> [ClassificationSuggestion] {
        context.ledger.debts.filter { $0.direction == .lent && $0.closedAt == nil && $0.currencyCode == r.currencyCode }.compactMap { debt in
            let remaining = PersonalDebtMath.balance(debt, entries: context.ledger.debtEntries).remainingMinorUnits
            guard remaining > 0, r.amountMinorUnits <= remaining else { return nil }
            let named = nameMatches(debt.counterparty, words: words)
            guard named || r.amountMinorUnits == remaining else { return nil }
            let why = named ? "\(debt.counterparty) is named here and still owes you \(CurrencyMath.format(remaining, currencyCode: debt.currencyCode))."
                            : "The amount matches what \(debt.counterparty) still owes you."
            return ClassificationSuggestion(purpose: .loanRepaymentReceived, personalDebtId: debt.id, counterparty: debt.counterparty,
                                            title: "Repayment from \(debt.counterparty)", evidence: why)
        }
    }

    private static func borrowedRepayments(_ r: TransactionRecord, words: Set<String>, context: ClassificationContext) -> [ClassificationSuggestion] {
        context.ledger.debts.filter { $0.direction == .borrowed && $0.closedAt == nil && $0.currencyCode == r.currencyCode }.compactMap { debt in
            let remaining = PersonalDebtMath.balance(debt, entries: context.ledger.debtEntries).remainingMinorUnits
            guard remaining > 0, r.amountMinorUnits <= remaining else { return nil }
            let named = nameMatches(debt.counterparty, words: words)
            guard named || r.amountMinorUnits == remaining else { return nil }
            let why = named ? "\(debt.counterparty) is named here and you still owe \(CurrencyMath.format(remaining, currencyCode: debt.currencyCode))."
                            : "The amount matches what you still owe \(debt.counterparty)."
            return ClassificationSuggestion(purpose: .borrowedMoneyRepaid, personalDebtId: debt.id, counterparty: debt.counterparty,
                                            title: "Repayment to \(debt.counterparty)", evidence: why)
        }
    }

    private static func reimbursements(_ r: TransactionRecord, context: ClassificationContext) -> [ClassificationSuggestion] {
        let report = LedgerReporting.reimbursements(context.records, ledger: context.ledger)
        return report.lines.filter { $0.expense.currencyCode == r.currencyCode && $0.outstandingMinorUnits > 0
            && r.amountMinorUnits <= $0.outstandingMinorUnits && $0.expense.transactionDate <= r.transactionDate }
            .prefix(3).map { line in
                let exact = r.amountMinorUnits == line.outstandingMinorUnits
                return ClassificationSuggestion(purpose: .reimbursement, linkedTransactionId: line.expense.id,
                                                title: "Reimbursement for “\(line.expense.title)”",
                                                evidence: exact ? "The amount matches what you're waiting for on that expense."
                                                                : "You're waiting for \(CurrencyMath.format(line.outstandingMinorUnits, currencyCode: r.currencyCode)) on that expense.")
            }
    }

    private static func loanPayments(_ r: TransactionRecord, words: Set<String>, context: ClassificationContext) -> [ClassificationSuggestion] {
        guard !context.ledger.payments.contains(where: { $0.payment.transactionId == r.id }) else { return [] }
        return context.ledger.loans.filter { $0.status.isOpen && $0.currencyCode == r.currencyCode }.compactMap { loan in
            let named = nameMatches(loan.lender, words: words) || nameMatches(loan.name, words: words)
            let amountMatches = loan.paymentMinorUnits == r.amountMinorUnits
            let toCard = loan.cardPaymentMethodId != nil && loan.cardPaymentMethodId == r.transferDestinationPaymentMethodId
            guard named || amountMatches || toCard else { return nil }
            let why: String
            if toCard { why = "This money went to the card tracked as \(loan.name)." }
            else if named && amountMatches { why = "The name and the amount match \(loan.name)." }
            else if named { why = "\(loan.lender.isEmpty ? loan.name : loan.lender) is named here." }
            else { why = "The amount matches the regular payment for \(loan.name)." }
            return ClassificationSuggestion(purpose: .loanPayment, loanId: loan.id, counterparty: loan.lender.isEmpty ? nil : loan.lender,
                                            title: "Payment for \(loan.name)", evidence: why + " The principal and interest are yours to enter.")
        }
    }

    private static func accountBased(_ r: TransactionRecord, context: ClassificationContext) -> [ClassificationSuggestion] {
        let types = Dictionary(context.accounts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [ClassificationSuggestion] = []
        if let to = r.transferDestinationPaymentMethodId.flatMap({ types[$0] }) {
            if to.type == .creditCard {
                out.append(.init(purpose: .creditCardRepayment, title: "Credit card repayment", evidence: "The money went to \(to.name), a credit card."))
            } else if to.type == .investment {
                out.append(.init(purpose: .investmentContribution, title: "Investment contribution", evidence: "The money went to \(to.name), an investment account."))
            } else if to.type == .cash {
                out.append(.init(purpose: .cashWithdrawal, title: "Cash withdrawal", evidence: "The money went to \(to.name)."))
            }
        }
        if let from = r.paymentMethodId.flatMap({ types[$0] }), from.type == .investment {
            out.append(.init(purpose: .investmentWithdrawal, title: "Investment withdrawal", evidence: "The money came from \(from.name), an investment account."))
        }
        return out
    }

    // MARK: Text

    /// Lowercased words of the merchant and title. Notes are never read.
    static func tokens(_ r: TransactionRecord) -> Set<String> { tokens([r.merchant ?? "", r.title].joined(separator: " ")) }

    static func tokens(_ text: String) -> Set<String> {
        Set(text.lowercased().split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init))
    }

    /// True when every word of `name` that has three or more characters appears in `words` (and there is at least one).
    static func nameMatches(_ name: String, words: Set<String>) -> Bool {
        let parts = tokens(name).filter { $0.count >= 3 && !genericWords.contains($0) }
        return !parts.isEmpty && parts.isSubset(of: words)
    }

    private static let genericWords: Set<String> = ["loan", "loans", "bank", "the", "and", "payment", "card", "credit", "inc", "llc", "ltd", "corp"]
}

// MARK: Debt insights

/// A deterministic observation about loans and debts for Tally Intelligence. Facts only: every number is read from
/// stored records or from an estimate that is labelled as one. Nothing here recommends a product, refinancing or an
/// investment.
struct DebtInsight: Hashable, Sendable, Identifiable {
    enum Kind: String, Sendable {
        case paymentApproaching, paymentDatePassed, balanceNotUpdated, needsBreakdown, progress, paidOff
        case promoEnding, rateReview, reimbursementOutstanding, classificationSuggested
    }
    var kind: Kind
    var loanId: UUID?
    var transactionId: UUID?
    var title: String
    var detail: String
    var id: String { [kind.rawValue, loanId?.uuidString, transactionId?.uuidString].compactMap { $0 }.joined(separator: "|") }
}

enum DebtInsights {
    static let approachingDays = 7
    static let promoWarningDays = 45
    static let rateReviewDays = 180

    /// Loan names and amounts appear in these, so they are only ever shown inside the unlocked app.
    static func build(ledger: LiabilityLedger, records: [TransactionRecord], now: Date, calendar: Calendar) -> [DebtInsight] {
        var out: [DebtInsight] = []
        let today = calendar.startOfDay(for: now)
        for loan in ledger.loans where loan.status.isOpen {
            let balance = ledger.balance(of: loan, asOf: now, calendar: calendar)
            let confirmed = ledger.payments.filter { $0.loanId == loan.id && $0.allocation != nil }
            if !loan.status.paymentsPaused, let due = loan.nextPaymentDate {
                let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: due)).day ?? 0
                if (0...approachingDays).contains(days) {
                    let when = days == 0 ? "today" : (days == 1 ? "tomorrow" : "in \(days) days")
                    out.append(DebtInsight(kind: .paymentApproaching, loanId: loan.id, title: "\(loan.name): next recorded payment is \(when)",
                                           detail: loan.paymentMinorUnits.map { "Regular payment \(CurrencyMath.format($0, currencyCode: loan.currencyCode))." }
                                               ?? "No regular amount is recorded."))
                } else if days < 0 {
                    // The date passing says nothing about whether the payment was made.
                    out.append(DebtInsight(kind: .paymentDatePassed, loanId: loan.id, title: "\(loan.name): the recorded payment date has passed",
                                           detail: "If you paid it, record the payment or move the date. TallySeam doesn't assume a payment was missed."))
                }
            }
            if let b = balance, b.principalMinorUnits > 0,
               LoanMath.needsBalanceUpdate(b, lastConfirmedPayment: confirmed.map(\.date).max(), now: now, calendar: calendar) {
                out.append(DebtInsight(kind: .balanceNotUpdated, loanId: loan.id, title: "\(loan.name): balance not updated recently",
                                       detail: "The last update was \(b.reportedOn.formatted(date: .abbreviated, time: .omitted)). Check it against your latest statement."))
            }
            if let original = loan.originalPrincipalMinorUnits, let b = balance, !loan.originalPrincipalIsEstimate,
               let progress = LoanMath.progress(original: original, current: b.principalMinorUnits), progress > 0 {
                let percent = NSDecimalNumber(decimal: progress * 100).intValue
                if percent >= 1 {
                    out.append(DebtInsight(kind: .progress, loanId: loan.id, title: "\(loan.name): \(percent)% of the original amount repaid",
                                           detail: "\(CurrencyMath.format(max(0, original.subtractingClamped(b.principalMinorUnits)), currencyCode: loan.currencyCode)) of \(CurrencyMath.format(original, currencyCode: loan.currencyCode))."))
                }
            }
            if let end = loan.promoEndDate, loan.promoRateMilliPercent != nil {
                let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: end)).day ?? -1
                if (0...promoWarningDays).contains(days) {
                    out.append(DebtInsight(kind: .promoEnding, loanId: loan.id, title: "\(loan.name): promotional rate ends in \(days) days",
                                           detail: "Check your lender's terms for the rate that applies afterwards."))
                }
            }
            if loan.interestType == .variable {
                let latest = ledger.rateChanges.filter { $0.loanId == loan.id }.map(\.effectiveDate).max() ?? loan.createdAt
                if (calendar.dateComponents([.day], from: latest, to: now).day ?? 0) > rateReviewDays {
                    out.append(DebtInsight(kind: .rateReview, loanId: loan.id, title: "\(loan.name): variable rate not reviewed recently",
                                           detail: "The rate on record is from \(latest.formatted(date: .abbreviated, time: .omitted)). Update it if your lender changed it."))
                }
            }
        }
        let byId = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let loanNames = Dictionary(ledger.loans.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        for p in ledger.payments where p.allocation == nil {
            guard let r = byId[p.payment.transactionId] else { continue }
            out.append(DebtInsight(kind: .needsBreakdown, loanId: p.loanId, transactionId: r.id,
                                   title: "\(loanNames[p.loanId] ?? "Loan") payment needs a principal and interest breakdown",
                                   detail: "\(CurrencyMath.format(r.amountMinorUnits, currencyCode: r.currencyCode)) on \(r.transactionDate.formatted(date: .abbreviated, time: .omitted)). Until then it doesn't lower the balance."))
        }
        for total in LedgerReporting.reimbursements(records, ledger: ledger).outstandingByCurrency {
            out.append(DebtInsight(kind: .reimbursementOutstanding, title: "Reimbursements you're waiting for",
                                   detail: "\(CurrencyMath.format(total.minorUnits, currencyCode: total.currencyCode)) is still expected back."))
        }
        return out
    }
}

/// A transaction the assistant has a fact-backed suggestion for. Shown for review; nothing is applied.
struct PurposeReviewItem: Hashable, Sendable, Identifiable {
    var record: TransactionRecord
    var suggestion: ClassificationSuggestion
    var id: UUID { record.id }
}

extension ClassificationAdvisor {
    static let reviewWindowDays = 60

    /// Recent transactions without a purpose where a stored fact (a loan's name and payment, a person the user lent
    /// to, an expense waiting to be reimbursed) points at one. Newest first, at most `limit`. Imported, scanned,
    /// spoken and tapped transactions are all ordinary records by the time they are saved, so they are all covered.
    static func review(_ candidates: [TransactionRecord], context: ClassificationContext, now: Date, limit: Int = 10) -> [PurposeReviewItem] {
        let earliest = context.calendar.date(byAdding: .day, value: -reviewWindowDays, to: now) ?? .distantPast
        var out: [PurposeReviewItem] = []
        for r in candidates.sorted(by: { ($0.transactionDate, $0.id.uuidString) > ($1.transactionDate, $1.id.uuidString) })
        where r.transactionDate >= earliest && !r.isRefund {
            guard let q = question(for: r, context: context), let first = q.suggestions.first(where: \.hasEvidence) else { continue }
            out.append(PurposeReviewItem(record: r, suggestion: first))
            if out.count >= limit { break }
        }
        return out
    }
}
