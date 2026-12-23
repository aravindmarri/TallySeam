import SwiftData
import SwiftUI

/// What the Net Worth card and screen say about `NetWorthOverview`. Words and masks only: every figure is the
/// overview's own, and nothing is added up here.
struct NetWorthText {
    let overview: NetWorthOverview
    /// The person chose to hide these amounts.
    let isHidden: Bool

    func money(_ minor: Int64) -> String {
        DisplayPrivacy.text(CurrencyMath.format(minor, currencyCode: overview.currencyCode), hidden: isHidden)
    }

    func spoken(_ minor: Int64) -> String {
        DisplayPrivacy.spoken(CurrencyMath.format(minor, currencyCode: overview.currencyCode), hidden: isHidden)
    }

    /// With its sign in front, for a change. The sign is hidden too.
    func signed(_ minor: Int64) -> String { DisplayPrivacy.text(plainSigned(minor), hidden: isHidden) }
    func spokenSigned(_ minor: Int64) -> String { DisplayPrivacy.spoken(plainSigned(minor), hidden: isHidden) }

    private func plainSigned(_ minor: Int64) -> String {
        (minor > 0 ? "+" : minor < 0 ? "−" : "") + CurrencyMath.format(minor.magnitudeClamped, currencyCode: overview.currencyCode)
    }

    /// A part's amount, or that it was never given. That isn't an amount, so it shows while amounts are hidden.
    func amount(_ line: NetWorthOverview.Line) -> String { line.minorUnits.map(money) ?? Self.missing(line.component) }
    func spokenAmount(_ line: NetWorthOverview.Line) -> String { line.minorUnits.map(spoken) ?? Self.missing(line.component) }

    static func missing(_ part: NetWorthOverview.Component) -> String {
        [.owedToYou, .loans, .borrowed].contains(part) ? "None added" : "Not added"
    }

    /// Which two check-ins the change is between.
    var changeTitle: String? {
        overview.latestChange.map { c in
            "\(c.from.date.formatted(.dateTime.month(.wide))) to \(c.to.date.formatted(.dateTime.month(.wide)))"
        }
    }

    var updated: String? {
        overview.lastCheckIn.map { "Balances updated \($0.formatted(date: .abbreviated, time: .omitted))" }
    }
}

/// Net worth on Home: the total, what is owned and owed, how the last two check-ins compare, and the parts one tap
/// away. The eye, the figures (which open Net Worth), the breakdown and the check-in are separate controls. The numbers
/// come from `NetWorthOverview`, the same ones the Net Worth screen shows.
struct NetWorthCard: View {
    @Environment(AppContainer.self) private var app
    @Query private var snapshots: [MonthlySnapshot]
    @Query private var investments: [Investment]
    @FullLedger private var ledger
    @AppStorage(DisplayPrivacy.hideNetWorthKey) private var isHidden = false
    @State private var showBreakdown = false
    let currencyCode: String
    let onCheckIn: () -> Void

    var body: some View {
        let o = NetWorthOverview.make(snapshots: snapshots.map(\.balances), holdings: investments.map(\.holding), ledger: ledger,
                                      currencyCode: currencyCode, now: .now, calendar: app.finance.calendar)
        let text = NetWorthText(overview: o, isHidden: isHidden)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Label("Tracked Net Worth", systemImage: "chart.line.uptrend.xyaxis").font(.headline).labelStyle(.cardTitle)
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if !o.isEmpty {
                    PrivacyEyeButton(subject: "Net worth", isHidden: $isHidden)
                        .accessibilityIdentifier("home.hideNetWorth")
                        // The 44-point area reaches the card's edge, so the eye itself lines up with the amounts.
                        .padding(.trailing, -12)
                }
            }
            .frame(minHeight: Theme.minTapTarget)
            NavigationLink { NetWorthDetailView() } label: {
                Group { if o.isEmpty { emptyFigures } else { figures(o, text) } }
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(spokenSummary(o, text))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens Net Worth")
            .accessibilityIdentifier("home.netWorth")
            if !o.isEmpty {
                Divider().overlay(Theme.divider)
                ExpandableSection(showBreakdown ? "Hide breakdown" : "Show breakdown", isExpanded: $showBreakdown,
                                  identifier: "home.netWorth.breakdown") {
                    breakdown(o, text)
                }
                .font(.subheadline.weight(.medium))
            }
            if o.isCheckInDue {
                Button(action: onCheckIn) {
                    Label("Monthly check-in", systemImage: "calendar.badge.checkmark").foregroundStyle(Theme.onBrand)
                        .frame(maxWidth: .infinity, minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("home.netWorth.checkIn")
            }
        }
        .card()
    }

    private var emptyFigures: some View {
        HStack {
            Text("Add your cash, bank and card balances to see what you have and what you owe.")
                .font(.subheadline).foregroundStyle(Theme.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            chevron
        }
    }

    private var chevron: some View {
        Image(systemName: "chevron.forward").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
    }

    private func figures(_ o: NetWorthOverview, _ text: NetWorthText) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(text.money(o.netWorthMinorUnits))
                    .font(.title.weight(.bold).monospacedDigit())
                    .foregroundStyle(isHidden ? Theme.textSecondary : (o.netWorthMinorUnits < 0 ? Theme.negativeBalance : Theme.textPrimary))
                    .amountLine()
                    .amountTransition()
                    .motion(.value, value: o.netWorthMinorUnits)
                Spacer(minLength: 0)
                chevron
            }
            VStack(spacing: 8) {
                AmountRow(label: "Total assets", amount: text.money(o.assetsMinorUnits))
                AmountRow(label: "Total liabilities", amount: text.money(o.liabilitiesMinorUnits))
            }
            .font(.headline)
            if let change = o.latestChange, let title = text.changeTitle {
                AmountRow(label: title, amount: text.signed(change.minorUnits),
                          amountStyle: isHidden ? Theme.textSecondary : (change.minorUnits < 0 ? Theme.negativeBalance : Theme.positiveBalance))
                    .font(.subheadline)
            }
            VStack(alignment: .leading, spacing: 4) {
                if let updated = text.updated { Text(updated).foregroundStyle(Theme.textSecondary) }
                if o.isCheckInDue, o.lastCheckIn != nil {
                    Label("This month's check-in is due", systemImage: "clock").foregroundStyle(Theme.warning)
                }
                if !o.gaps.isEmpty {
                    Label("Some things aren't included yet", systemImage: "info.circle").foregroundStyle(Theme.textSecondary)
                }
            }
            .font(.footnote)
        }
    }

    @ViewBuilder
    private func breakdown(_ o: NetWorthOverview, _ text: NetWorthText) -> some View {
        part("Assets", o.assets, total: o.assetsMinorUnits, text)
        part("Liabilities", o.liabilities, total: o.liabilitiesMinorUnits, text)
    }

    private func part(_ title: String, _ lines: [NetWorthOverview.Line], total: Int64, _ text: NetWorthText) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary).accessibilityAddTraits(.isHeader)
            ForEach(lines) { line in
                AmountRow(label: line.component.title, amount: text.amount(line), systemImage: line.component.symbol,
                          spokenAmount: text.spokenAmount(line),
                          amountStyle: line.minorUnits == nil ? Theme.textSecondary : Theme.textPrimary)
            }
            Divider().overlay(Theme.divider)
            AmountRow(label: "Total", amount: text.money(total), spokenAmount: text.spoken(total), labelStyle: Theme.textPrimary)
                .fontWeight(.semibold)
        }
        .font(.body)
        .padding(.bottom, 6)
    }

    /// The whole card in words, with "hidden" in place of every amount while they are hidden.
    private func spokenSummary(_ o: NetWorthOverview, _ text: NetWorthText) -> String {
        guard !o.isEmpty else { return "Tracked Net Worth. Add your cash, bank and card balances to see what you have and what you owe." }
        var parts = ["Tracked Net Worth, \(text.spoken(o.netWorthMinorUnits))", "Total assets, \(text.spoken(o.assetsMinorUnits))",
                     "Total liabilities, \(text.spoken(o.liabilitiesMinorUnits))"]
        if let change = o.latestChange, let title = text.changeTitle {
            parts.append("Change from \(title), \(text.spokenSigned(change.minorUnits))")
        }
        if let updated = text.updated { parts.append(updated) }
        if o.isCheckInDue, o.lastCheckIn != nil { parts.append("This month's check-in is due") }
        if !o.gaps.isEmpty { parts.append("Some things aren't included yet") }
        return parts.joined(separator: ". ")
    }
}
