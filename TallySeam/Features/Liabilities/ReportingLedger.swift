import SwiftData
import SwiftUI

/// The rows that decide how transactions count (confirmed purposes and loan payment breakdowns), queried so a
/// screen's totals update the moment one changes. Screens that total spending or income pass it to
/// `LedgerReporting.reportingRecords`.
@MainActor
@propertyWrapper
struct ReportingLedger: DynamicProperty {
    @Query private var classifications: [TransactionClassification]
    @Query private var payments: [LoanPayment]

    init() {}

    var wrappedValue: LiabilityLedger {
        LiabilityLedger.forReporting(classifications: classifications.map(\.record), payments: payments.map(\.record))
    }

    /// Why it couldn't be read, when it couldn't. The ledger is then empty or a part of what is saved.
    var projectedValue: (any Error)? { _classifications.fetchError ?? _payments.fetchError }
}

/// Every loan and debt row, queried, for the Loans & Debts screens and net worth.
@MainActor
@propertyWrapper
struct FullLedger: DynamicProperty {
    @Query private var loans: [LoanAccount]
    @Query private var events: [LoanBalanceEvent]
    @Query private var rateChanges: [LoanRateChange]
    @Query private var payments: [LoanPayment]
    @Query private var debts: [PersonalDebt]
    @Query private var debtEntries: [PersonalDebtEntry]
    @Query private var classifications: [TransactionClassification]
    @Query private var transactions: [MoneyTransaction]

    init() {}

    var wrappedValue: LiabilityLedger {
        LiabilityRepository.ledger(loans: loans, events: events, rateChanges: rateChanges, payments: payments, debts: debts,
                                   debtEntries: debtEntries, classifications: classifications, transactions: transactions)
    }

    /// Why it couldn't be read, when it couldn't. The ledger is then empty or a part of what is saved.
    var projectedValue: (any Error)? {
        _loans.fetchError ?? _events.fetchError ?? _rateChanges.fetchError ?? _payments.fetchError ?? _debts.fetchError
            ?? _debtEntries.fetchError ?? _classifications.fetchError ?? _transactions.fetchError
    }
}
