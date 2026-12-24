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
    @State private var correctedMonth: NetWorthOverview.Month?
    @AppStorage(DisplayPrivacy.hideNetWorthKey) private var isHidden = false

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        let o = NetWorthOverview.make(snapshots: snapshots.map(\.balances), holdings: investments.map(\.holding), ledger: ledger,
                                      currencyCode: currency, now: .now, calendar: app.finance.calendar)
        let text = NetWorthText(overview: o, isHidden: isHidden)
        BrandList {
            Section {
                total(o, text)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section {
                ForEach(o.assets) { row($0, text, cardsAreLoans: false) }
                totalRow("Total assets", o.assetsMinorUnits, text)
            } header: { Text("Assets") }
            Section {
                ForEach(o.liabilities) { row($0, text, cardsAreLoans: o.statement.cardLoansMinorUnits > 0) }
                totalRow("Total liabilities", o.liabilitiesMinorUnits, text)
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
            history(o, text)
            Section("How This Is Worked Out") {
                Text("Net worth is everything you have minus everything you owe, in \(currency).")
                Text("Cash, bank and card balances are the ones from your latest monthly check-in. Transactions you add later don't change them.")
                Text(o.usesLiveHoldings ? "Investments are your holdings at the prices you last entered."
                                        : "Investments are the amount from your latest check-in, until you add holdings.")
                Text("Loans, money borrowed and money you lent come from Loans & Debts. Card debt is counted once. Splits and other currencies aren't included.")
            }
            .font(.subheadline)
            .foregroundStyle(Theme.textSecondary)
        }
        .brandScreen()
        .unavailable(when: RecordsRead.failed(_snapshots.fetchError, _investments.fetchError, $ledger))
        .navigationTitle("Net Worth")
        .navigationBarTitleDisplayMode(.inline)
        // Room under the last row, so it can be scrolled clear of the tab bar.
        .contentMargins(.bottom, 24, for: .scrollContent)
        .sheet(isPresented: $showCheckIn) { MonthlyCheckInView() }
        .sheet(item: $correctedMonth) { MonthlyCheckInView(pastMonth: $0.month) }
    }

    private func totalRow(_ title: String, _ minor: Int64, _ text: NetWorthText) -> some View {
        AmountRow(label: title, amount: text.money(minor), spokenAmount: text.spoken(minor), labelStyle: Theme.textPrimary)
            .font(.headline)
    }

    private func total(_ o: NetWorthOverview, _ text: NetWorthText) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Tracked Net Worth").font(.subheadline.weight(.medium)).opacity(0.9)
                .padding(.trailing, 40)
            Text(o.isEmpty ? "Not added yet" : text.money(o.netWorthMinorUnits))
                .font(.largeTitle.weight(.bold).monospacedDigit())
                .amountLine()
                .amountTransition()
                .motion(.value, value: o.netWorthMinorUnits)
            if let updated = text.updated { Text(updated).font(.footnote).opacity(0.9) }
        }
        .hero()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Tracked Net Worth", o.isEmpty ? "Not added yet" : text.spoken(o.netWorthMinorUnits), text.updated]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier("netWorth.total")
        .overlay(alignment: .topTrailing) {
            if !o.isEmpty {
                PrivacyEyeButton(subject: "Net worth", isHidden: $isHidden, tint: .white).padding(8)
                    .accessibilityIdentifier("netWorth.hide")
            }
        }
    }

    @ViewBuilder
    private func row(_ line: NetWorthOverview.Line, _ text: NetWorthText, cardsAreLoans: Bool) -> some View {
        switch line.component {
        case .cash, .bank, .cards:
            // A card tracked as a loan is kept with the loans; every other balance here is what the check-in says.
            if line.component == .cards, cardsAreLoans {
                NavigationLink { LoansDashboardView() } label: { label(line, text) }
            } else {
                Button { showCheckIn = true } label: { label(line, text) }
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityHint("Opens the monthly check-in")
            }
        case .investments:
            NavigationLink { InvestmentsView() } label: { label(line, text) }
        case .loans:
            NavigationLink { LoansDashboardView() } label: { label(line, text) }
        case .owedToYou, .borrowed:
            NavigationLink { PersonalLendingView() } label: { label(line, text) }
        }
    }

    private func label(_ line: NetWorthOverview.Line, _ text: NetWorthText) -> some View {
        AmountRow(label: line.component.title, amount: text.amount(line), systemImage: line.component.symbol,
                  spokenAmount: text.spokenAmount(line),
                  amountStyle: line.minorUnits == nil ? Theme.textSecondary : Theme.textPrimary, labelStyle: Theme.textPrimary)
            .contentShape(Rectangle())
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
    private func history(_ o: NetWorthOverview, _ text: NetWorthText) -> some View {
        if !o.history.isEmpty {
            Section {
                if isHidden {
                    // A line shows how much changed even without a scale, so there is no chart at all.
                    Label("Amounts are hidden", systemImage: "eye.slash").foregroundStyle(Theme.textSecondary)
                } else if o.history.count > 1 {
                    Chart(o.history) { m in
                        LineMark(x: .value("Month", m.date, unit: .month), y: .value("Net worth", CurrencyMath.plotValue(m.netWorthMinorUnits, currencyCode: currency)))
                            .interpolationMethod(.monotone)
                            .accessibilityHidden(true)
                        PointMark(x: .value("Month", m.date, unit: .month), y: .value("Net worth", CurrencyMath.plotValue(m.netWorthMinorUnits, currencyCode: currency)))
                            .accessibilityLabel(m.date.formatted(.dateTime.month(.wide).year()))
                            .accessibilityValue(text.spoken(m.netWorthMinorUnits))
                    }
                    .foregroundStyle(Theme.brand)
                    .chartFrame(height: 180)
                    .chartMonths(o.history.map(\.date)) {
                        AxisMarks(values: axisDates(o.history)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) }
                    }
                    .padding(.vertical, 8)
                }
                // Kept with the check-ins it compares, away from the total, which also counts loans and debts.
                if let change = o.latestChange, let title = text.changeTitle {
                    AmountRow(label: title, amount: text.signed(change.minorUnits), spokenAmount: text.spokenSigned(change.minorUnits),
                              labelStyle: Theme.textPrimary)
                        .fontWeight(.semibold)
                        .accessibilityLabel("Change from \(title)")
                }
                ForEach(o.history.suffix(12).reversed()) { m in
                    Button { correctedMonth = m } label: {
                        AmountRow(label: m.date.formatted(.dateTime.month(.wide).year()), amount: text.money(m.netWorthMinorUnits),
                                  spokenAmount: text.spoken(m.netWorthMinorUnits))
                            .contentShape(Rectangle())
                    }
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityHint("Corrects or deletes this check-in")
                }
            } header: { Text(o.recorded.isEmpty ? "Monthly Check-Ins" : "Monthly Check-Ins, Before Loans and Debts") } footer: {
                Text("Cash, bank, investments and cards as you reported them each month. Tap a month to correct or delete it. Loans and money lent or borrowed are only in today's total, so past months are never changed.")
            }
        }
    }
}
