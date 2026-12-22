import SwiftUI

struct TransactionRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let transaction: MoneyTransaction
    var category: SpendingCategory?
    /// What the transaction was for, when the person said (a loan payment, money lent, a reimbursement...).
    var purpose: TransactionPurpose?

    /// The purpose's name, unless it only repeats the type ("Expense", "Income") or says nothing ("Not classified").
    nonisolated static func meaningfulPurposeTitle(_ purpose: TransactionPurpose?) -> String? {
        guard let purpose, ![.unclassified, .expense, .income].contains(purpose) else { return nil }
        return purpose.title
    }

    /// The second line's start: the category, with the purpose beside it when there is one; without a category the
    /// purpose stands in for the generic "Expense" or "Income".
    nonisolated static func kindLine(category: String?, purpose: TransactionPurpose?, type: TransactionType) -> String {
        switch (category, meaningfulPurposeTitle(purpose)) {
        case let (c?, p?): "\(c) · \(p)"
        case let (c?, nil): c
        case let (nil, p?): p
        case (nil, nil): type.displayName
        }
    }

    private var amountText: String {
        let formatted = CurrencyMath.format(transaction.amountMinorUnits, currencyCode: transaction.currencyCode)
        switch transaction.transactionType {
        case .income: return (transaction.isRefund ? "−" : "+") + formatted
        case .expense: return (transaction.isRefund ? "+" : "−") + formatted
        case .transfer, .adjustment: return formatted
        }
    }

    private var tint: Color {
        switch transaction.transactionType {
        case .income: Theme.income
        case .expense: .primary
        case .transfer, .adjustment: .secondary
        }
    }

    /// Category, plus the month it counts in when that differs from its date (e.g. "Salary · Counts in Nov").
    private var subtitle: String {
        var base = Self.kindLine(category: category?.name, purpose: purpose, type: transaction.transactionType)
        // With a merchant on the first line, a title the person typed shows here too, so it's never hidden.
        let title = transaction.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let merchant = transaction.merchant?.trimmingCharacters(in: .whitespacesAndNewlines), !merchant.isEmpty,
           !title.isEmpty, title.caseInsensitiveCompare(merchant) != .orderedSame,
           title.caseInsensitiveCompare(base) != .orderedSame, title.caseInsensitiveCompare(category?.name ?? "") != .orderedSame {
            base = title + " · " + base
        }
        let r = transaction.record
        guard r.isCountedInOtherMonth(calendar: .current) else { return base }
        return base + " · Counts in " + r.reportingDate(in: .current).formatted(.dateTime.month(.abbreviated))
    }

    private var stacked: Bool { AdaptiveRow<EmptyView, EmptyView>.stacks(at: dynamicTypeSize) }

    var body: some View {
        AdaptiveRow {
            HStack(spacing: 12) {
                Image(systemName: category?.symbol ?? transaction.transactionType.symbol)
                    .font(.body)
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Theme.color(category?.colorIdentifier ?? "gray"), in: Circle())
                    .accessibilityHidden(true)
                // At the accessibility text sizes the amount has its own line, so the name can take more than one.
                VStack(alignment: .leading, spacing: 2) {
                    Text(transaction.merchant ?? transaction.title).font(.body).lineLimit(stacked ? 3 : 1)
                    Text(subtitle)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(stacked ? 3 : 1)
                }
            }
        } trailing: {
            Text(amountText)
                .font(.body.monospacedDigit())
                .foregroundStyle(tint)
                .amountLine()
        }
        .accessibilityElement(children: .combine)
    }
}
