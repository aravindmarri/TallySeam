import SwiftData
import SwiftUI

/// Net worth on Home: the total and what it is made of. The whole card opens Net Worth; only the check-in button does
/// something else. The numbers come from `NetWorthOverview`, the same ones the Net Worth screen shows.
struct NetWorthCard: View {
    @Environment(AppContainer.self) private var app
    @Query private var snapshots: [MonthlySnapshot]
    @Query private var investments: [Investment]
    @FullLedger private var ledger
    let currencyCode: String
    let onCheckIn: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let o = NetWorthOverview.make(snapshots: snapshots.map(\.balances), holdings: investments.map(\.holding), ledger: ledger,
                                      currencyCode: currencyCode, now: .now, calendar: app.finance.calendar)
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink { NetWorthDetailView() } label: {
                VStack(alignment: .leading, spacing: 12) {
                    CardHeader(title: "Tracked Net Worth", systemImage: "chart.line.uptrend.xyaxis")
                    if o.isEmpty {
                        Text("Add your cash, bank and card balances to see what you have and what you owe.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        amounts(o)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Net Worth")
            .accessibilityIdentifier("home.netWorth")
            if o.isCheckInDue {
                Button(action: onCheckIn) {
                    Label("Monthly check-in", systemImage: "calendar.badge.checkmark").foregroundStyle(Theme.onBrand)
                        .frame(minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("home.netWorth.checkIn")
            }
        }
        .card()
    }

    @ViewBuilder
    private func amounts(_ o: NetWorthOverview) -> some View {
        Text(CurrencyMath.format(o.netWorthMinorUnits, currencyCode: currencyCode))
            .font(.title.weight(.bold).monospacedDigit())
            .foregroundStyle(o.netWorthMinorUnits < 0 ? Theme.expense : .primary)
            .minimumScaleFactor(0.6).lineLimit(SummaryCard.valueLineLimit(for: dynamicTypeSize))
        VStack(spacing: 6) {
            row("Assets", o.assetsMinorUnits)
            row("Liabilities", Int64(0).subtractingClamped(o.liabilitiesMinorUnits))
        }
        .font(.subheadline)
        Text(footnote(o)).font(.caption).foregroundStyle(.secondary)
    }

    /// The date behind the figure, and whether something is missing. The details are on the Net Worth screen.
    private func footnote(_ o: NetWorthOverview) -> String {
        let date = o.lastCheckIn.map { "Balances from your \($0.formatted(date: .abbreviated, time: .omitted)) check-in." } ?? ""
        let gaps = o.gaps.isEmpty ? "" : "Some things aren't included yet."
        return [date, gaps].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func row(_ title: String, _ minor: Int64) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(CurrencyMath.format(minor, currencyCode: currencyCode)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
        }
    }
}
