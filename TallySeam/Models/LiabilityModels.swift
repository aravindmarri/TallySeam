import Foundation
import SwiftData

// Stored rows for transaction purposes and Tally Liabilities (schema 12.0.0). All new tables: no existing model
// changed, so the update from 11.0.0 only adds them. Rows hold what the person entered and links between rows;
// balances and totals are always calculated, never stored.

/// The person's confirmed purpose for one transaction. A transaction with no row counts by its type, as before.
@Model
final class TransactionClassification {
    @Attribute(.unique) var id: UUID
    /// One row per transaction, enforced by `LiabilityRepository`.
    var transactionId: UUID
    var purposeRaw: String
    var counterparty: String?
    var channelRaw: String?
    var loanId: UUID?
    var personalDebtId: UUID?
    var linkedTransactionId: UUID?
    var expectedBackMinorUnits: Int64?
    var confirmedAt: Date
    var updatedAt: Date

    init(record r: TransactionClassificationRecord) {
        id = r.id
        transactionId = r.transactionId
        purposeRaw = r.purpose.rawValue
        counterparty = r.counterparty
        channelRaw = r.channel?.rawValue
        loanId = r.loanId
        personalDebtId = r.personalDebtId
        linkedTransactionId = r.linkedTransactionId
        expectedBackMinorUnits = r.expectedBackMinorUnits
        confirmedAt = r.confirmedAt
        updatedAt = r.updatedAt
    }

    /// A purpose this build doesn't know (from a newer app's backup) reads as not classified, so it changes no total.
    var record: TransactionClassificationRecord {
        TransactionClassificationRecord(id: id, transactionId: transactionId, purpose: TransactionPurpose(rawValue: purposeRaw) ?? .unclassified,
                                        counterparty: counterparty, channel: channelRaw.flatMap(PaymentChannel.init(rawValue:)), loanId: loanId,
                                        personalDebtId: personalDebtId, linkedTransactionId: linkedTransactionId,
                                        expectedBackMinorUnits: expectedBackMinorUnits, confirmedAt: confirmedAt, updatedAt: updatedAt)
    }

    func apply(_ r: TransactionClassificationRecord) {
        purposeRaw = r.purpose.rawValue
        counterparty = r.counterparty
        channelRaw = r.channel?.rawValue
        loanId = r.loanId
        personalDebtId = r.personalDebtId
        linkedTransactionId = r.linkedTransactionId
        expectedBackMinorUnits = r.expectedBackMinorUnits
        updatedAt = r.updatedAt
    }
}

/// A loan or debt account.
@Model
final class LoanAccount {
    @Attribute(.unique) var id: UUID
    var name: String
    var kindRaw: String
    var lender: String
    var currencyCode: String
    var originalPrincipalMinorUnits: Int64?
    var originalPrincipalIsEstimate: Bool
    var startDate: Date?
    var maturityDate: Date?
    var interestTypeRaw: String
    var rateMilliPercent: Int?
    var accrualRaw: String
    var paymentMinorUnits: Int64?
    var paymentIsEstimate: Bool
    var frequencyRaw: String
    var nextPaymentDate: Date?
    var termMonths: Int?
    var paymentMethodId: UUID?
    var cardPaymentMethodId: UUID?
    var billId: UUID?
    var groupName: String?
    var statusRaw: String
    var graceEndDate: Date?
    var repaymentStartDate: Date?
    var promoRateMilliPercent: Int?
    var promoEndDate: Date?
    var assetName: String?
    var notes: String
    var createdAt: Date
    var updatedAt: Date
    var closedAt: Date?

    init(record r: LoanRecord) {
        id = r.id
        name = r.name
        kindRaw = r.kind.rawValue
        lender = r.lender
        currencyCode = r.currencyCode
        originalPrincipalMinorUnits = r.originalPrincipalMinorUnits
        originalPrincipalIsEstimate = r.originalPrincipalIsEstimate
        startDate = r.startDate
        maturityDate = r.maturityDate
        interestTypeRaw = r.interestType.rawValue
        rateMilliPercent = r.rateMilliPercent
        accrualRaw = r.accrual.rawValue
        paymentMinorUnits = r.paymentMinorUnits
        paymentIsEstimate = r.paymentIsEstimate
        frequencyRaw = r.frequency.rawValue
        nextPaymentDate = r.nextPaymentDate
        termMonths = r.termMonths
        paymentMethodId = r.paymentMethodId
        cardPaymentMethodId = r.cardPaymentMethodId
        billId = r.billId
        groupName = r.groupName
        statusRaw = r.status.rawValue
        graceEndDate = r.graceEndDate
        repaymentStartDate = r.repaymentStartDate
        promoRateMilliPercent = r.promoRateMilliPercent
        promoEndDate = r.promoEndDate
        assetName = r.assetName
        notes = r.notes
        createdAt = r.createdAt
        updatedAt = r.updatedAt
        closedAt = r.closedAt
    }

    var record: LoanRecord {
        LoanRecord(id: id, name: name, kind: LoanKind(rawValue: kindRaw) ?? .custom, lender: lender, currencyCode: currencyCode,
                   originalPrincipalMinorUnits: originalPrincipalMinorUnits, originalPrincipalIsEstimate: originalPrincipalIsEstimate,
                   startDate: startDate, maturityDate: maturityDate, interestType: LoanInterestType(rawValue: interestTypeRaw) ?? .unknown,
                   rateMilliPercent: rateMilliPercent, accrual: LoanAccrualMethod(rawValue: accrualRaw) ?? .unknown,
                   paymentMinorUnits: paymentMinorUnits, paymentIsEstimate: paymentIsEstimate,
                   frequency: LoanPaymentFrequency(rawValue: frequencyRaw) ?? .monthly, nextPaymentDate: nextPaymentDate, termMonths: termMonths,
                   paymentMethodId: paymentMethodId, cardPaymentMethodId: cardPaymentMethodId, billId: billId, groupName: groupName,
                   status: LoanStatus(rawValue: statusRaw) ?? .active, graceEndDate: graceEndDate, repaymentStartDate: repaymentStartDate,
                   promoRateMilliPercent: promoRateMilliPercent, promoEndDate: promoEndDate, assetName: assetName, notes: notes,
                   createdAt: createdAt, updatedAt: updatedAt, closedAt: closedAt)
    }

    /// Applies editable fields. `id` and `createdAt` never change.
    func apply(_ r: LoanRecord) {
        name = r.name
        kindRaw = r.kind.rawValue
        lender = r.lender
        currencyCode = r.currencyCode
        originalPrincipalMinorUnits = r.originalPrincipalMinorUnits
        originalPrincipalIsEstimate = r.originalPrincipalIsEstimate
        startDate = r.startDate
        maturityDate = r.maturityDate
        interestTypeRaw = r.interestType.rawValue
        rateMilliPercent = r.rateMilliPercent
        accrualRaw = r.accrual.rawValue
        paymentMinorUnits = r.paymentMinorUnits
        paymentIsEstimate = r.paymentIsEstimate
        frequencyRaw = r.frequency.rawValue
        nextPaymentDate = r.nextPaymentDate
        termMonths = r.termMonths
        paymentMethodId = r.paymentMethodId
        cardPaymentMethodId = r.cardPaymentMethodId
        billId = r.billId
        groupName = r.groupName
        statusRaw = r.status.rawValue
        graceEndDate = r.graceEndDate
        repaymentStartDate = r.repaymentStartDate
        promoRateMilliPercent = r.promoRateMilliPercent
        promoEndDate = r.promoEndDate
        assetName = r.assetName
        notes = r.notes
        updatedAt = r.updatedAt
        closedAt = r.closedAt
    }
}

/// Links the one transaction that moved the money to a loan, with the breakdown once it is known. The payment's
/// amount and date are the transaction's and are not copied here.
@Model
final class LoanPayment {
    @Attribute(.unique) var id: UUID
    var loanId: UUID
    /// One payment per transaction, enforced by `LiabilityRepository`.
    var transactionId: UUID
    var kindRaw: String
    /// False until the person enters the breakdown. The six parts below mean nothing while this is false.
    var isAllocated: Bool
    var principalMinorUnits: Int64
    var interestMinorUnits: Int64
    var feesMinorUnits: Int64
    var escrowMinorUnits: Int64
    var insuranceMinorUnits: Int64
    var otherMinorUnits: Int64
    var createdAt: Date
    var updatedAt: Date

    init(record r: LoanPaymentRecord) {
        id = r.id
        loanId = r.loanId
        transactionId = r.transactionId
        kindRaw = r.kind.rawValue
        isAllocated = r.allocation != nil
        principalMinorUnits = r.allocation?.principalMinorUnits ?? 0
        interestMinorUnits = r.allocation?.interestMinorUnits ?? 0
        feesMinorUnits = r.allocation?.feesMinorUnits ?? 0
        escrowMinorUnits = r.allocation?.escrowMinorUnits ?? 0
        insuranceMinorUnits = r.allocation?.insuranceMinorUnits ?? 0
        otherMinorUnits = r.allocation?.otherMinorUnits ?? 0
        createdAt = r.createdAt
        updatedAt = r.updatedAt
    }

    var allocation: LoanAllocation? {
        guard isAllocated else { return nil }
        return LoanAllocation(principalMinorUnits: principalMinorUnits, interestMinorUnits: interestMinorUnits, feesMinorUnits: feesMinorUnits,
                              escrowMinorUnits: escrowMinorUnits, insuranceMinorUnits: insuranceMinorUnits, otherMinorUnits: otherMinorUnits)
    }

    var record: LoanPaymentRecord {
        LoanPaymentRecord(id: id, loanId: loanId, transactionId: transactionId, kind: LoanPaymentKind(rawValue: kindRaw) ?? .regular,
                          allocation: allocation, createdAt: createdAt, updatedAt: updatedAt)
    }

    func setAllocation(_ a: LoanAllocation?, now: Date) {
        isAllocated = a != nil
        principalMinorUnits = a?.principalMinorUnits ?? 0
        interestMinorUnits = a?.interestMinorUnits ?? 0
        feesMinorUnits = a?.feesMinorUnits ?? 0
        escrowMinorUnits = a?.escrowMinorUnits ?? 0
        insuranceMinorUnits = a?.insuranceMinorUnits ?? 0
        otherMinorUnits = a?.otherMinorUnits ?? 0
        updatedAt = now
    }
}

/// A reported balance or another change to what is owed on a loan.
@Model
final class LoanBalanceEvent {
    @Attribute(.unique) var id: UUID
    var loanId: UUID
    var date: Date
    var kindRaw: String
    var amountMinorUnits: Int64
    var note: String
    var linkedTransactionId: UUID?
    var createdAt: Date

    init(record r: LoanBalanceEventRecord) {
        id = r.id
        loanId = r.loanId
        date = r.date
        kindRaw = r.kind.rawValue
        amountMinorUnits = r.amountMinorUnits
        note = r.note
        linkedTransactionId = r.linkedTransactionId
        createdAt = r.createdAt
    }

    /// nil for a kind this build doesn't know, so an unknown change is never applied to a balance.
    var record: LoanBalanceEventRecord? {
        guard let kind = LoanBalanceEventKind(rawValue: kindRaw) else { return nil }
        return LoanBalanceEventRecord(id: id, loanId: loanId, date: date, kind: kind, amountMinorUnits: amountMinorUnits, note: note,
                                      linkedTransactionId: linkedTransactionId, createdAt: createdAt)
    }
}

/// A rate that applies to a loan from a date.
@Model
final class LoanRateChange {
    @Attribute(.unique) var id: UUID
    var loanId: UUID
    var effectiveDate: Date
    var rateMilliPercent: Int
    var note: String
    var createdAt: Date

    init(record r: LoanRateChangeRecord) {
        id = r.id
        loanId = r.loanId
        effectiveDate = r.effectiveDate
        rateMilliPercent = r.rateMilliPercent
        note = r.note
        createdAt = r.createdAt
    }

    var record: LoanRateChangeRecord {
        LoanRateChangeRecord(id: id, loanId: loanId, effectiveDate: effectiveDate, rateMilliPercent: rateMilliPercent, note: note, createdAt: createdAt)
    }
}

/// Money lent to, or borrowed from, a person or organization.
@Model
final class PersonalDebt {
    @Attribute(.unique) var id: UUID
    var directionRaw: String
    var counterparty: String
    var originalMinorUnits: Int64
    var currencyCode: String
    var date: Date
    var dueDate: Date?
    var rateMilliPercent: Int?
    var notes: String
    var transactionId: UUID?
    var createdAt: Date
    var updatedAt: Date
    var closedAt: Date?

    init(record r: PersonalDebtRecord) {
        id = r.id
        directionRaw = r.direction.rawValue
        counterparty = r.counterparty
        originalMinorUnits = r.originalMinorUnits
        currencyCode = r.currencyCode
        date = r.date
        dueDate = r.dueDate
        rateMilliPercent = r.rateMilliPercent
        notes = r.notes
        transactionId = r.transactionId
        createdAt = r.createdAt
        updatedAt = r.updatedAt
        closedAt = r.closedAt
    }

    /// nil for a direction this build doesn't know, so it is never counted as owed or owing.
    var record: PersonalDebtRecord? {
        guard let direction = PersonalDebtDirection(rawValue: directionRaw) else { return nil }
        return PersonalDebtRecord(id: id, direction: direction, counterparty: counterparty, originalMinorUnits: originalMinorUnits,
                                  currencyCode: currencyCode, date: date, dueDate: dueDate, rateMilliPercent: rateMilliPercent, notes: notes,
                                  transactionId: transactionId, createdAt: createdAt, updatedAt: updatedAt, closedAt: closedAt)
    }

    func apply(_ r: PersonalDebtRecord) {
        counterparty = r.counterparty
        originalMinorUnits = r.originalMinorUnits
        currencyCode = r.currencyCode
        date = r.date
        dueDate = r.dueDate
        rateMilliPercent = r.rateMilliPercent
        notes = r.notes
        transactionId = r.transactionId
        updatedAt = r.updatedAt
        closedAt = r.closedAt
    }
}

/// A repayment or another change on a personal debt.
@Model
final class PersonalDebtEntry {
    @Attribute(.unique) var id: UUID
    var debtId: UUID
    var kindRaw: String
    var amountMinorUnits: Int64
    var date: Date
    var note: String
    var transactionId: UUID?
    var createdAt: Date

    init(record r: PersonalDebtEntryRecord) {
        id = r.id
        debtId = r.debtId
        kindRaw = r.kind.rawValue
        amountMinorUnits = r.amountMinorUnits
        date = r.date
        note = r.note
        transactionId = r.transactionId
        createdAt = r.createdAt
    }

    var record: PersonalDebtEntryRecord? {
        guard let kind = PersonalDebtEntryKind(rawValue: kindRaw) else { return nil }
        return PersonalDebtEntryRecord(id: id, debtId: debtId, kind: kind, amountMinorUnits: amountMinorUnits, date: date, note: note,
                                       transactionId: transactionId, createdAt: createdAt)
    }
}
