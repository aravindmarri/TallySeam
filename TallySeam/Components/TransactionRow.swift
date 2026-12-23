import SwiftUI

struct TransactionRow: View {
    @ScaledMetric(relativeTo: .body) private var scaledIcon: CGFloat = 36
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let transaction: MoneyTransaction
    var category: SpendingCategory?
    /// What the transaction was for, when the person said (a loan payment, money lent, a reimbursement...).
    var purpose: TransactionPurpose?
    /// Home, while income is hidden: money received is masked here too.
    var hidesIncome = false

    private var isMasked: Bool { hidesIncome && transaction.transactionType == .income }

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
        if isMasked { return DisplayPrivacy.mask }
        let formatted = CurrencyMath.format(transaction.amountMinorUnits, currencyCode: transaction.currencyCode)
        switch transaction.transactionType {
        case .income: return (transaction.isRefund ? "−" : "+") + formatted
        case .expense: return (transaction.isRefund ? "+" : "−") + formatted
        case .transfer, .adjustment: return formatted
        }
    }

    private var tint: Color {
        switch transaction.transactionType {
        case .income: isMasked ? Theme.textSecondary : Theme.income
        case .expense: Theme.textPrimary
        case .transfer, .adjustment: Theme.textSecondary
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

    /// The category's circle and its symbol grow together with the text, up to where the name needs the room.
    private var icon: CGFloat { min(scaledIcon, 56) }

    private var stacked: Bool { AdaptiveRow<EmptyView, EmptyView>.stacks(at: dynamicTypeSize) }

    var body: some View {
        AdaptiveRow {
            HStack(spacing: 12) {
                Image(systemName: category?.symbol ?? transaction.transactionType.symbol)
                    .font(.system(size: icon * 0.46))
                    .foregroundStyle(Theme.onCategory)
                    .frame(width: icon, height: icon)
                    .background(Theme.color(category?.colorIdentifier ?? "gray"), in: Circle())
                    .accessibilityHidden(true)
                // At the accessibility text sizes the amount has its own line, so the name can take more than one.
                VStack(alignment: .leading, spacing: 2) {
                    Text(transaction.merchant ?? transaction.title).font(.body).lineLimit(stacked ? 3 : 1)
                    Text(subtitle)
                        .font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(stacked ? 3 : 1)
                }
            }
        } trailing: {
            Text(amountText)
                .font(.body.monospacedDigit())
                .foregroundStyle(tint)
                .amountLine()
                .accessibilityLabel(isMasked ? "Amount \(DisplayPrivacy.spokenMask)" : amountText)
        }
        .accessibilityElement(children: .combine)
    }
}
