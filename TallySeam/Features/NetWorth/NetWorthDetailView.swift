import Charts
import SwiftData
import SwiftUI

/// Net Worth: the same total as Home, what it is made of, how the monthly check-ins changed, and how it is worked out.
/// Each part opens the screen it comes from. Balances that only a check-in knows open the check-in.
struct NetWorthDetailView: View {
    @Environment(AppContainer.self) private var app
    @Query private var snapshots: [MonthlySnapshot]
    @Query private var investments: [Investment]
    @Query private var settings: [AppSettings]
    @FullLedger private var ledger
    @State private var showCheckIn = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        let o = NetWorthOverview.make(snapshots: snapshots.map(\.balances), holdings: investments.map(\.holding), ledger: ledger,
                                      currencyCode: currency, now: .now, calendar: app.finance.calendar)
        List {
            Section {
                total(o)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                ForEach(o.assets) { row($0, cardsAreLoans: false) }
                LabeledContent("Total assets") { amount(o.assetsMinorUnits) }.fontWeight(.semibold)
            } header: { Text("Assets") }
            Section {
                ForEach(o.liabilities) { row($0, cardsAreLoans: o.statement.cardLoansMinorUnits > 0) }
                LabeledContent("Total liabilities") { amount(o.liabilitiesMinorUnits) }.fontWeight(.semibold)
            } header: { Text("Liabilities") }
            Section {
                Button { showCheckIn = true } label: {
                    Label(o.lastCheckIn == nil ? "Add Your Balances" : "Monthly Check-In", systemImage: "calendar.badge.checkmark")
                }
                .accessibilityIdentifier("netWorth.checkIn")
            } footer: { Text(checkInText(o)) }
            if !o.gaps.isEmpty {
                Section("Not Included Yet") {
                    ForEach(o.gaps, id: \.self) { Label($0, systemImage: "info.circle").font(.subheadline) }
                }
            }
            history(o)
            Section("How This Is Worked Out") {
                Text("Net worth is everything you have minus everything you owe, in \(currency).")
                Text("Cash, bank and card balances are the ones from your latest monthly check-in. Transactions you add later don't change them.")
                Text(o.usesLiveHoldings ? "Investments are your holdings at the prices you last entered."
                                        : "Investments are the amount from your latest check-in, until you add holdings.")
                Text("Loans, money borrowed and money you lent come from Loans & Debts. Card debt is counted once. Splits and other currencies aren't included.")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .brandScreen()
        .navigationTitle("Net Worth")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showCheckIn) { MonthlyCheckInView() }
    }

    private func money(_ minor: Int64) -> String { CurrencyMath.format(minor, currencyCode: currency) }

    /// An amount in a row. It shrinks instead of breaking across lines, so a number is never split.
    private func amount(_ minor: Int64) -> some View {
        Text(money(minor)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
    }

    private func total(_ o: NetWorthOverview) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Tracked Net Worth").font(.subheadline.weight(.medium)).opacity(0.9)
            Text(o.isEmpty ? "Not added yet" : money(o.netWorthMinorUnits))
                .font(.largeTitle.weight(.bold).monospacedDigit())
                .minimumScaleFactor(0.5).lineLimit(SummaryCard.valueLineLimit(for: dynamicTypeSize))
            if let date = o.lastCheckIn {
                Text("Balances updated \(date.formatted(date: .abbreviated, time: .omitted))").font(.caption).opacity(0.9)
            }
        }
        .hero()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("netWorth.total")
    }

    private func signed(_ minor: Int64) -> String {
        (minor > 0 ? "+" : minor < 0 ? "−" : "") + money(minor.magnitudeClamped)
    }

    @ViewBuilder
    private func row(_ line: NetWorthOverview.Line, cardsAreLoans: Bool) -> some View {
        switch line.component {
        case .cash, .bank, .cards:
            // A card tracked as a loan is kept with the loans; every other balance here is what the check-in says.
            if line.component == .cards, cardsAreLoans {
                NavigationLink { LoansDashboardView() } label: { label(line) }
            } else {
                Button { showCheckIn = true } label: { label(line) }
                    .foregroundStyle(.primary)
                    .accessibilityHint("Opens the monthly check-in")
            }
        case .investments:
            NavigationLink { InvestmentsView() } label: { label(line) }
        case .loans:
            NavigationLink { LoansDashboardView() } label: { label(line) }
        case .owedToYou, .borrowed:
            NavigationLink { PersonalLendingView() } label: { label(line) }
        }
    }

    private func label(_ line: NetWorthOverview.Line) -> some View {
        LabeledContent {
            if let minor = line.minorUnits {
                amount(minor).foregroundStyle(.primary)
            } else {
                Text([.owedToYou, .loans, .borrowed].contains(line.component) ? "None added" : "Not added").foregroundStyle(.secondary)
            }
        } label: {
            Label { Text(line.component.title) } icon: { Image(systemName: line.component.symbol).foregroundStyle(Theme.brand) }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("netWorth.\(line.component.rawValue)")
    }

    private func checkInText(_ o: NetWorthOverview) -> String {
        if o.lastCheckIn == nil { return "Enter what you have and what you owe once a month. It takes a minute and stays on this iPhone." }
        return o.isCheckInDue ? "This month's check-in is ready." : "This month is done. You can still correct it."
    }

    /// At most six labels, one for each month and never the same month twice.
    private func axisDates(_ months: [NetWorthOverview.Month]) -> [Date] {
        let step = max(1, (months.count + 5) / 6)
        return months.enumerated().filter { $0.offset % step == 0 }.map(\.element.date)
    }

    @ViewBuilder
    private func history(_ o: NetWorthOverview) -> some View {
        if !o.history.isEmpty {
            Section {
                if o.history.count > 1 {
                    Chart(o.history) { m in
                        LineMark(x: .value("Month", m.date, unit: .month), y: .value("Net worth", CurrencyMath.plotValue(m.netWorthMinorUnits, currencyCode: currency)))
                            .interpolationMethod(.monotone)
                            .accessibilityHidden(true)
                        PointMark(x: .value("Month", m.date, unit: .month), y: .value("Net worth", CurrencyMath.plotValue(m.netWorthMinorUnits, currencyCode: currency)))
                            .accessibilityLabel(m.date.formatted(.dateTime.month(.wide).year()))
                            .accessibilityValue(money(m.netWorthMinorUnits))
                    }
                    .foregroundStyle(Theme.brand)
                    .chartXAxis { AxisMarks(values: axisDates(o.history)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
                    .frame(height: 180)
                    .padding(.vertical, 8)
                }
                // Kept with the check-ins it compares, away from the total, which also counts loans and debts.
                if let change = o.latestChange {
                    LabeledContent("\(change.from.date.formatted(.dateTime.month(.wide))) to \(change.to.date.formatted(.dateTime.month(.wide)))") {
                        Text(signed(change.minorUnits)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                    }
                    .fontWeight(.semibold)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Change from \(change.from.date.formatted(.dateTime.month(.wide))) to \(change.to.date.formatted(.dateTime.month(.wide))), \(signed(change.minorUnits))")
                }
                ForEach(o.history.suffix(12).reversed()) { m in
                    LabeledContent(m.date.formatted(.dateTime.month(.wide).year())) { amount(m.netWorthMinorUnits) }
                        .accessibilityElement(children: .combine)
                }
            } header: { Text(o.recorded.isEmpty ? "Monthly Check-Ins" : "Monthly Check-Ins, Before Loans and Debts") } footer: {
                Text("Cash, bank, investments and cards as you reported them each month. Loans and money lent or borrowed are only in today's total, so past months are never changed.")
            }
        }
    }
}
