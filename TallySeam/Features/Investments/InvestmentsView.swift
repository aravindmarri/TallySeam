import SwiftUI
import SwiftData
import Charts

/// Stocks and ETFs entered by hand, the monthly check-in, and portfolio history. Fully offline:
/// every price is typed in by the user and shows the date it was last updated.
struct InvestmentsView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query(sort: \Investment.createdAt) private var investments: [Investment]
    @Query(sort: \MonthlySnapshot.month) private var snapshots: [MonthlySnapshot]
    @Query private var settings: [AppSettings]
    @State private var editorRoute: InvestmentEditorRoute?
    @State private var pricing: Investment?
    @State private var showCheckIn = false

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        let holdings = investments.map(\.holding)
        let portfolio = InvestmentMath.portfolio(holdings, currencyCode: currency)
        let otherCurrency = holdings.filter { $0.currencyCode != currency }.count
        let history = snapshots.filter { $0.currencyCode == currency }

        ScrollView {
            VStack(spacing: Theme.spacing) {
                if holdings.isEmpty, let last = history.max(by: { $0.month < $1.month }), last.investmentsMinorUnits != 0 {
                    checkInSummary(last)
                } else {
                    summary(portfolio)
                }
                if otherCurrency > 0 {
                    Label(otherCurrency == 1 ? "1 holding in another currency is not included in the total."
                          : "\(otherCurrency) holdings in other currencies are not included in the total.", systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if SnapshotMonth.isCheckInDue(today: .now, recordedMonths: Set(history.map(\.month)), calendar: app.finance.calendar) {
                    CheckInPromptCard { showCheckIn = true }
                }
                holdingsSection(investments)
                PortfolioHistoryChart(snapshots: history, calendar: app.finance.calendar)
                Label("Prices are entered by you. TallySeam never connects to the internet, so update them whenever you like.",
                      systemImage: "wifi.slash")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal)
            .padding(.bottom, Theme.spacing)
        }
        .readableWidth()
        .brandScreen()
        .unavailable(when: RecordsRead.failed(_investments.fetchError, _snapshots.fetchError))
        .navigationTitle("Investments")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editorRoute = .new(currencyCode: currency) } label: { Label("Add Investment", systemImage: "plus") }
            }
            ToolbarItem(placement: .secondaryAction) {
                Button { showCheckIn = true } label: { Label("Monthly Check-In", systemImage: "calendar.badge.checkmark") }
            }
        }
        .sheet(item: $editorRoute) { InvestmentEditorView(route: $0) }
        .sheet(item: $pricing) { UpdatePriceView(investment: $0) }
        .sheet(isPresented: $showCheckIn) { MonthlyCheckInView() }
    }

    /// Without holdings the total is the one from the latest check-in, the same as in Net Worth.
    private func checkInSummary(_ s: MonthlySnapshot) -> some View {
        let month = SnapshotMonth.date(for: s.month, calendar: app.finance.calendar)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Investments").font(.subheadline.weight(.medium)).opacity(0.9)
            Text(CurrencyMath.format(s.investmentsMinorUnits, currencyCode: s.currencyCode))
                .font(.largeTitle.weight(.bold).monospacedDigit())
                .amountLine()
            Text("From your \(month?.formatted(.dateTime.month(.wide).year()) ?? "last") check-in. Add a holding to track gains here.")
                .font(.caption).opacity(0.9)
        }
        .hero()
        .accessibilityElement(children: .combine)
    }

    private func summary(_ p: InvestmentValuation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Portfolio Value").font(.subheadline.weight(.medium)).opacity(0.9)
            Text(CurrencyMath.format(p.currentValueMinorUnits, currencyCode: currency))
                .font(.largeTitle.weight(.bold).monospacedDigit())
                .amountLine()
                .amountTransition()
                .motion(.value, value: p.currentValueMinorUnits)
            let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))
            layout {
                VStack(alignment: .leading) {
                    Text("Invested").font(.caption).opacity(0.9)
                    Text(CurrencyMath.format(p.investedMinorUnits, currencyCode: currency)).font(.subheadline.monospacedDigit()).amountLine()
                }
                VStack(alignment: .leading) {
                    Text("Gain / Loss").font(.caption).opacity(0.9)
                    Text(GainText.text(p, currencyCode: currency)).font(.subheadline.weight(.semibold).monospacedDigit()).amountLine()
                }
            }
        }
        .hero()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func holdingsSection(_ items: [Investment]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            AdaptiveRow {
                Text("Holdings").font(.headline).accessibilityAddTraits(.isHeader)
            } trailing: {
                Button { editorRoute = .new(currencyCode: currency) } label: {
                    Label("Add Investment", systemImage: "plus.circle.fill")
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .font(.subheadline.weight(.semibold))
            }
            if items.isEmpty {
                Text("Add your stocks and ETFs to see their value and gain or loss.")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(items) { i in
                    VStack(alignment: .leading, spacing: 4) {
                        Button { editorRoute = .edit(i) } label: { InvestmentRow(investment: i) }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button { pricing = i } label: { Label("Update Price", systemImage: "arrow.triangle.2.circlepath") }
                                Button { editorRoute = .edit(i) } label: { Label("Edit Investment", systemImage: "pencil") }
                            }
                            .accessibilityAction(named: "Update Price") { pricing = i }
                        Button { pricing = i } label: {
                            Label("Update Price", systemImage: "arrow.triangle.2.circlepath")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Theme.brandText)
                                .frame(minWidth: Theme.minTapTarget, minHeight: Theme.minTapTarget, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Update price of \(i.name)")
                        .accessibilityIdentifier("holding.updatePrice.\(i.ticker)")
                    }
                    if i.id != items.last?.id { Divider() }
                }
            }
        }
        .card()
    }
}

enum GainText {
    static func text(_ v: InvestmentValuation, currencyCode: String) -> String {
        let sign = v.gainMinorUnits > 0 ? "+" : (v.gainMinorUnits < 0 ? "−" : "")
        let amount = CurrencyMath.format(v.gainMinorUnits.magnitudeClamped, currencyCode: currencyCode)
        guard let f = v.gainFraction else { return sign + amount }
        let pct = (abs(f) as Decimal).formatted(.percent.precision(.fractionLength(1)))
        return "\(sign)\(amount) (\(sign)\(pct))"
    }

    static func color(_ v: InvestmentValuation) -> Color {
        v.gainMinorUnits > 0 ? Theme.income : (v.gainMinorUnits < 0 ? Theme.expense : Theme.textSecondary)
    }
}

struct InvestmentRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let investment: Investment

    var body: some View {
        let h = investment.holding
        let v = InvestmentMath.valuation(h)
        // At the accessibility text sizes the amounts go under the name and every line may wrap.
        let stacks = dynamicTypeSize.isAccessibilitySize
        HStack(alignment: .top, spacing: 12) {
            if !stacks {
                Text(h.ticker.prefix(4))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Theme.onBrand)
                    .frame(width: 44, height: 44)
                    .background(Theme.brand, in: .tally(Radius.field))
                    .accessibilityHidden(true)
            }
            AdaptiveRow(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(h.name).font(.body.weight(.medium)).lineLimit(stacks ? nil : 2)
                    Text("\(h.ticker) · \(h.kind.displayName) · \(InvestmentMath.formatShares(h.shareMicros)) shares")
                        .font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(stacks ? nil : 2)
                    Text("Price \(CurrencyMath.format(h.currentPriceMinorUnits, currencyCode: h.currencyCode)) · updated \(h.priceUpdatedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption2).foregroundStyle(Theme.textSecondary).lineLimit(stacks ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } trailing: {
                VStack(alignment: stacks ? .leading : .trailing, spacing: 2) {
                    Text(CurrencyMath.format(v.currentValueMinorUnits, currencyCode: h.currencyCode))
                        .font(.body.weight(.semibold).monospacedDigit()).amountLine()
                        .amountTransition()
                        .motion(.value, value: v.currentValueMinorUnits)
                    Text(GainText.text(v, currencyCode: h.currencyCode))
                        .font(.caption.monospacedDigit()).foregroundStyle(GainText.color(v)).amountLine()
                }
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Edit")
    }
}

struct CheckInPromptCard: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "calendar.badge.checkmark").font(.title2).foregroundStyle(Theme.brand)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Monthly check-in").font(.headline)
                    Text("Record this month's cash, bank, investments and card debt.").font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.forward").foregroundStyle(Theme.textDisabled)
            }
            .card()
        }
        .buttonStyle(.plain)
    }
}

/// Monthly portfolio value and net worth from the check-ins.
struct PortfolioHistoryChart: View {
    let snapshots: [MonthlySnapshot]
    let calendar: Calendar

    private struct Point: Identifiable {
        let id = UUID()
        let date: Date
        let series: String
        let minorUnits: Int64
        let currencyCode: String
        var value: Double { CurrencyMath.plotValue(minorUnits, currencyCode: currencyCode) }
    }

    var body: some View {
        let points: [Point] = snapshots.flatMap { s -> [Point] in
            guard let d = SnapshotMonth.date(for: s.month, calendar: calendar) else { return [] }
            return [Point(date: d, series: "Investments", minorUnits: s.investmentsMinorUnits, currencyCode: s.currencyCode),
                    Point(date: d, series: "Net Worth", minorUnits: NetWorth(s.balances).netWorthMinorUnits, currencyCode: s.currencyCode)]
        }
        VStack(alignment: .leading, spacing: 12) {
            Text("Monthly Performance").font(.headline).accessibilityAddTraits(.isHeader)
            if snapshots.count < 2 {
                Text(snapshots.isEmpty ? "Do your first monthly check-in to start the chart."
                                       : "Check in again next month to see the trend.")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            if !points.isEmpty {
                // The series differ by symbol and line style as well as colour; VoiceOver reads each point as money.
                Chart(points) { p in
                    LineMark(x: .value("Month", p.date, unit: .month), y: .value("Value", p.value))
                        .foregroundStyle(by: .value("Series", p.series))
                        .lineStyle(p.series == "Net Worth" ? StrokeStyle(lineWidth: 2, dash: [6, 4]) : StrokeStyle(lineWidth: 2))
                        .interpolationMethod(.monotone)
                        .accessibilityHidden(true)
                    PointMark(x: .value("Month", p.date, unit: .month), y: .value("Value", p.value))
                        .foregroundStyle(by: .value("Series", p.series))
                        .symbol(by: .value("Series", p.series))
                        .accessibilityLabel("\(p.date.formatted(.dateTime.month(.wide).year())) \(p.series)")
                        .accessibilityValue(CurrencyMath.format(p.minorUnits, currencyCode: p.currencyCode))
                }
                .chartForegroundStyleScale(["Investments": Theme.brand, "Net Worth": Theme.income])
                .chartFrame(height: 200)
                .chartMonths(points.map(\.date)) {
                    AxisMarks(values: .stride(by: .month)) { _ in AxisValueLabel(format: .dateTime.month(.abbreviated)) }
                }

                ChartDataTable(rows: Self.tableRows(snapshots, calendar: calendar))
            }
        }
        .card()
    }

    /// One row per check-in month: investments and net worth, formatted as money.
    static func tableRows(_ snapshots: [MonthlySnapshot], calendar: Calendar) -> [(label: String, value: String)] {
        snapshots.compactMap { s -> (label: String, value: String)? in
            guard let d = SnapshotMonth.date(for: s.month, calendar: calendar) else { return nil }
            let investments = CurrencyMath.format(s.investmentsMinorUnits, currencyCode: s.currencyCode)
            let netWorth = CurrencyMath.format(NetWorth(s.balances).netWorthMinorUnits, currencyCode: s.currencyCode)
            return (label: d.formatted(.dateTime.month(.abbreviated).year()), value: "Investments \(investments) · Net worth \(netWorth)")
        }
    }
}

// MARK: - Editor

enum InvestmentEditorRoute: Identifiable {
    case new(currencyCode: String)
    case edit(Investment)
    var id: String {
        switch self {
        case .new: "new"
        case .edit(let i): i.id.uuidString
        }
    }
}

struct InvestmentEditorView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    private let editing: Investment?
    private let currencyCode: String
    @State private var ticker = ""
    @State private var name = ""
    @State private var kind: InvestmentKind = .stock
    @State private var sharesText = ""
    @State private var purchaseText = ""
    @State private var currentText = ""
    @State private var confirmDelete = false
    @State private var errorMessage: String?

    init(route: InvestmentEditorRoute) {
        switch route {
        case .new(let code):
            editing = nil; currencyCode = code
        case .edit(let i):
            editing = i; currencyCode = i.currencyCode
            _ticker = State(initialValue: i.ticker)
            _name = State(initialValue: i.name)
            _kind = State(initialValue: i.kind)
            _sharesText = State(initialValue: InvestmentMath.formatShares(i.shareMicros))
            _purchaseText = State(initialValue: TransactionDraft.editableAmount(i.purchasePriceMinorUnits, currencyCode: i.currencyCode))
            _currentText = State(initialValue: TransactionDraft.editableAmount(i.currentPriceMinorUnits, currencyCode: i.currencyCode))
        }
    }

    private var shares: Int64? { InvestmentMath.parseShares(sharesText) }
    private var purchase: Int64? { CurrencyMath.parseTyped(purchaseText, currencyCode: currencyCode) }
    private var current: Int64? { CurrencyMath.parseTyped(currentText, currencyCode: currencyCode) }
    private var canSave: Bool { !InvestmentRepository.cleanTicker(ticker).isEmpty && shares != nil && purchase != nil && current != nil }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section("Investment") {
                    TextField("Ticker symbol (e.g. VTI)", text: $ticker)
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    TextField("Name (optional)", text: $name)
                    Picker("Type", selection: $kind) {
                        ForEach(InvestmentKind.allCases) { Text($0.displayName).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    TextField("Number of shares", text: $sharesText).keyboardType(.decimalPad)
                    LabeledContent("Purchase price") {
                        TextField(currencyCode, text: $purchaseText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Current price") {
                        TextField(currencyCode, text: $currentText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                } header: {
                    Text("Shares and Prices (\(currencyCode), per share)")
                } footer: {
                    if let e = editing {
                        Text("Current price last updated \(e.priceUpdatedAt.formatted(date: .abbreviated, time: .shortened)). Changing it records today's date.")
                    } else {
                        Text("Prices are typed in by you; TallySeam never looks them up online.")
                    }
                }
                if let s = shares, let p = purchase, let c = current {
                    let v = InvestmentValuation(investedMinorUnits: InvestmentMath.value(shareMicros: s, priceMinorUnits: p),
                                                currentValueMinorUnits: InvestmentMath.value(shareMicros: s, priceMinorUnits: c))
                    Section("Calculated") {
                        LabeledContent("Total invested", value: CurrencyMath.format(v.investedMinorUnits, currencyCode: currencyCode))
                        LabeledContent("Current value", value: CurrencyMath.format(v.currentValueMinorUnits, currencyCode: currencyCode))
                        LabeledContent("Gain / loss") {
                            Text(GainText.text(v, currencyCode: currencyCode)).foregroundStyle(GainText.color(v))
                        }
                    }
                }
                if editing != nil {
                    Section {
                        Button("Delete Investment", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text("Deleting removes only this holding. Monthly check-ins already recorded are kept.")
                    }
                }
            }
            .brandScreen()
            .keepsTyping([ticker, name, sharesText, purchaseText, currentText])
            .navigationTitle(editing == nil ? "Add Investment" : "Edit Investment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!canSave) }
            }
            .alert("Delete this investment?", isPresented: $confirmDelete) {
                Button("Delete Investment", role: .destructive, action: delete)
                Button("Cancel", role: .cancel) {}
            }
            .alert("Couldn't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func save() {
        guard let s = shares, let p = purchase, let c = current else { return }
        do {
            if let e = editing {
                try app.investments.update(e, ticker: ticker, name: name, kind: kind, shareMicros: s,
                                           purchasePriceMinorUnits: p, currentPriceMinorUnits: c)
            } else {
                try app.investments.add(ticker: ticker, name: name, kind: kind, shareMicros: s, purchasePriceMinorUnits: p,
                                        currentPriceMinorUnits: c, currencyCode: currencyCode)
            }
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }

    private func delete() {
        guard let e = editing else { return }
        do { try app.investments.delete(e); dismiss() } catch { errorMessage = error.localizedDescription }
    }
}

// MARK: - Monthly check-in

/// Records this month's balances. Fields start from last month's check-in; investments start from
/// today's holdings. Recording the same month again replaces it. With `pastMonth` it corrects, or deletes, that month's.
struct MonthlyCheckInView: View {
    /// A recorded month to correct (Net Worth's list). nil is this month.
    var pastMonth: Int?
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query(sort: \MonthlySnapshot.month, order: .reverse) private var snapshots: [MonthlySnapshot]
    @Query private var investments: [Investment]
    @Query private var settings: [AppSettings]
    @State private var cashText = ""
    @State private var bankText = ""
    @State private var investmentsText = ""
    @State private var debtText = ""
    @State private var loaded = false
    @State private var errorMessage: String?
    @State private var confirmDelete = false

    init(pastMonth: Int? = nil) { self.pastMonth = pastMonth }

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    private var month: Int { pastMonth ?? SnapshotMonth.key(for: .now, calendar: app.finance.calendar) }
    private var isRecorded: Bool { snapshots.contains { $0.month == month && $0.currencyCode == currency } }

    private func amount(_ s: String) -> Int64? {
        s.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : CurrencyMath.parseTyped(s, currencyCode: currency)
    }
    private var fields: [String] { [cashText, bankText, investmentsText, debtText] }

    /// How many of the balances were left blank. All blank means there is nothing to record.
    nonisolated static func blankCount(_ fields: [String]) -> Int {
        fields.filter { $0.trimmingCharacters(in: .whitespaces).isEmpty }.count
    }

    private var values: NetWorth? {
        guard Self.blankCount(fields) < fields.count, let c = amount(cashText), let b = amount(bankText), let i = amount(investmentsText), let d = amount(debtText) else { return nil }
        return NetWorth(cashMinorUnits: c, bankMinorUnits: b, investmentsMinorUnits: i, creditCardDebtMinorUnits: d)
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    field("Cash", systemImage: PaymentMethodType.cash.symbol, text: $cashText)
                    field("Bank and debit accounts", systemImage: PaymentMethodType.bankTransfer.symbol, text: $bankText)
                    field("Investments", systemImage: PaymentMethodType.investment.symbol, text: $investmentsText)
                } header: { Text("What You Have (\(currency))") } footer: {
                    Text("Moving money from the bank into investments lowers one and raises the other, so it's never counted twice.")
                }
                Section {
                    field("Credit card debt", systemImage: PaymentMethodType.creditCard.symbol, text: $debtText)
                } header: { Text("What You Owe") } footer: { Text("Enter the total you owe on all cards.") }
                if let v = values {
                    Section {
                        LabeledContent("Assets", value: CurrencyMath.format(v.assetsMinorUnits, currencyCode: currency))
                        LabeledContent("Liabilities", value: CurrencyMath.format(v.liabilitiesMinorUnits, currencyCode: currency))
                        LabeledContent("Net worth", value: CurrencyMath.format(v.netWorthMinorUnits, currencyCode: currency))
                            .fontWeight(.semibold)
                    } header: {
                        Text("Tracked Net Worth")
                    } footer: {
                        let blanks = Self.blankCount(fields)
                        if blanks > 0 {
                            Text(blanks == 1 ? "The balance you left blank is saved as 0." : "The \(blanks) balances you left blank are saved as 0.")
                        }
                    }
                }
                if isRecorded {
                    Section {
                        Button("Delete Check-In", role: .destructive) { confirmDelete = true }
                            .accessibilityIdentifier("checkIn.delete")
                    }
                }
            }
            .brandScreen()
            .keepsTyping(fields)
            .navigationTitle("Check-In · \(monthTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(values == nil) }
            }
            .onAppear(perform: prefill)
            .alert("Delete the \(monthTitle) check-in?", isPresented: $confirmDelete) {
                Button("Delete Check-In", role: .destructive, action: deleteCheckIn)
                Button("Cancel", role: .cancel) {}
            } message: { Text("The balances you reported for that month are deleted. Your transactions, holdings and other months stay as they are.") }
            .alert("Couldn't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private var monthTitle: String {
        (SnapshotMonth.date(for: month, calendar: app.finance.calendar) ?? .now).formatted(.dateTime.month(.abbreviated).year())
    }

    /// The name beside the amount, or above it at the accessibility text sizes, where a long name was cut off.
    @ViewBuilder
    private func field(_ title: String, systemImage: String, text: Binding<String>) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Label(title, systemImage: systemImage).fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
                TextField("0", text: text).keyboardType(.decimalPad).accessibilityLabel(title)
            }
        } else {
            LabeledContent {
                TextField("0", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
            } label: { Label(title, systemImage: systemImage) }
        }
    }

    private func prefill() {
        guard !loaded else { return }
        loaded = true
        let mine = snapshots.filter { $0.currencyCode == currency }
        let base = mine.first { $0.month == month } ?? (pastMonth == nil ? mine.first : nil)
        func text(_ v: Int64) -> String { TransactionDraft.editableAmount(v, currencyCode: currency) }
        if let b = base {
            cashText = text(b.cashMinorUnits); bankText = text(b.bankMinorUnits); debtText = text(b.creditCardDebtMinorUnits)
            investmentsText = text(b.investmentsMinorUnits)
        }
        let holdings = investments.map(\.holding).filter { $0.currencyCode == currency }
        if !holdings.isEmpty, base?.month != month {
            investmentsText = text(InvestmentMath.portfolio(holdings, currencyCode: currency).currentValueMinorUnits)
        }
    }

    private func save() {
        guard let v = values else { return }
        do {
            try app.investments.recordSnapshot(month: month, currencyCode: currency, cash: v.cashMinorUnits, bank: v.bankMinorUnits,
                                               investments: v.investmentsMinorUnits, creditCardDebt: v.creditCardDebtMinorUnits)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }

    private func deleteCheckIn() {
        do {
            try app.investments.deleteSnapshot(month: month, currencyCode: currency)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}
