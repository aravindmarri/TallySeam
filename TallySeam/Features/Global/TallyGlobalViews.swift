import SwiftData
import SwiftUI

// Tally Global (Momentum Phase 15): money in several currencies, the user's own exchange rates, and money sent
// abroad. Nothing is downloaded. Every converted figure says which of the user's rates it used, and a currency
// without a rate is named rather than silently left out.

private extension Int64 {
    func money(_ code: String) -> String { CurrencyMath.format(self, currencyCode: code) }
}

enum GlobalText {
    static func day(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static func rate(_ value: Decimal) -> String {
        // Four decimals would show a small rate, such as 0.00004, as 0.
        value < 1 ? value.formatted(.number.precision(.significantDigits(1...4))) : value.formatted(.number.precision(.fractionLength(0...4)))
    }

    static func percent(_ value: Decimal) -> String {
        value.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }

    static func pair(_ r: UsedRate) -> String {
        "1 \(r.fromCurrency) = \(rate(r.rate)) \(r.toCurrency)"
    }

    static func amounts(_ list: [MoneyAmount]) -> String {
        list.map { $0.minorUnits.money($0.currencyCode) }.joined(separator: " + ")
    }

    /// A decorative flag for a two-letter region code. Hidden from VoiceOver wherever it's shown.
    static func flag(_ code: String) -> String {
        String(String.UnicodeScalarView(code.uppercased().unicodeScalars.compactMap { UnicodeScalar(127_397 + $0.value) }))
    }

    /// The currencies offered: the app's usual list first, then every common ISO currency.
    static let currencies: [String] = {
        let common = Locale.commonISOCurrencyCodes.filter { ExchangeRateRules.isCurrency($0) && !CurrencyMath.supportedCodes.contains($0) }
        return CurrencyMath.supportedCodes + common.sorted()
    }()

    static func currencyChoices(including code: String) -> [String] {
        currencies.contains(code) || code.isEmpty ? currencies : [code] + currencies
    }

    /// Two-letter country codes, by name in the user's language.
    static let countries: [String] = Locale.Region.isoRegions
        .map(\.identifier)
        .filter { ExchangeRateRules.isCountry($0) }
        .sorted { TallyGlobalService.countryName($0).localizedStandardCompare(TallyGlobalService.countryName($1)) == .orderedAscending }
}

// MARK: Entry from Reports

struct TallyGlobalEntryCard: View {
    var body: some View {
        NavigationLink { TallyGlobalView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "globe")
                    .font(.title2)
                    .foregroundStyle(Theme.brand)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tally Global").font(.headline)
                    Text("Each currency, your own exchange rates and money sent abroad").font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.forward").foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
            }
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Overview

enum GlobalPeriod: String, CaseIterable, Identifiable {
    case month, year

    var id: String { rawValue }
    var title: String { self == .month ? "This Month" : "This Year" }
}

struct TallyGlobalView: View {
    @Environment(AppContainer.self) private var app
    @Query private var transactions: [MoneyTransaction]
    @Query private var settings: [AppSettings]
    @Query private var splitShares: [TransactionSplit]
    @Query private var splitLedger: [SplitLedgerEntry]
    @ReportingLedger private var reportingLedger
    @Query(sort: \ExchangeRate.effectiveDate, order: .reverse) private var rates: [ExchangeRate]
    @Query(sort: \Remittance.date, order: .reverse) private var remittances: [Remittance]
    @State private var period: GlobalPeriod = .month
    @State private var target: String?
    @State private var recording = false
    @State private var pendingDelete: RemittanceRecord?
    @State private var deleteFailure: String?

    private var preferred: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    private var calendar: Calendar { app.finance.calendar }

    private var range: DateRange {
        let month = calendar.monthRange(containing: .now)
        guard period == .year, let year = calendar.dateInterval(of: .year, for: .now) else { return month }
        return DateRange(start: year.start, end: year.end)
    }

    /// A figure from a part of the records would be wrong.
    private var cannotRead: Bool {
        RecordsRead.failed(_transactions.fetchError, _splitShares.fetchError, _splitLedger.fetchError, $reportingLedger)
    }

    var body: some View {
        let records = LedgerReporting.reportingRecords(SplitMath.personalRecords(transactions.map(\.record), splits: splitShares.map(\.value), ledger: splitLedger.map(\.value)), ledger: reportingLedger)
        let totals = TallyGlobalService.currencyTotals(records: records, in: range, calendar: calendar)
        let rateRecords = rates.map(\.record)
        let report = TallyGlobalService.report(remittances.map(\.record), in: range, rates: rateRecords, calendar: calendar)
        BrandList {
            Section {
                Picker("Period", selection: $period) {
                    ForEach(GlobalPeriod.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            currencySection(totals)
            if totals.count > 1 { convertedSection(totals, rates: rateRecords) }
            moneySentSection(report)
            if !report.countries.isEmpty { groupSection("By Country", groups: report.countries, isCountry: true) }
            if report.recipients.count > 1 { groupSection("By Person", groups: report.recipients, isCountry: false) }
            Section {
                NavigationLink { ExchangeRatesView() } label: {
                    LabeledContent {
                        Text("\(rates.count)")
                    } label: {
                        Label("Your Exchange Rates", systemImage: "arrow.left.arrow.right")
                    }
                }
            } footer: {
                Text("TallySeam never downloads rates. Every rate here is one you entered, and it's used only where it says so.")
            }
        }
        .brandScreen()
        .unavailable(when: cannotRead)
        .screenTitle("Tally Global")
        .toolbar {
            Button { recording = true } label: { Label("Record Money Sent", systemImage: "paperplane") }
                .accessibilityLabel("Record money sent")
        }
        .sheet(isPresented: $recording) {
            RemittanceEditorView(preferredCurrency: preferred)
        }
        .deleteFailureNotice($deleteFailure)
        .alert("Delete this transfer record?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), presenting: pendingDelete) { r in
            if r.transactionId != nil || r.feeTransactionId != nil {
                Button("Delete Record and Its Expenses", role: .destructive) { delete(r, expenses: true) }
                Button("Delete Record, Keep Expenses") { delete(r, expenses: false) }
            } else {
                Button("Delete Record", role: .destructive) { delete(r, expenses: false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { r in
            if r.transactionId != nil || r.feeTransactionId != nil {
                Text("The amount sent and any fee were also recorded as expenses. You can keep them or delete them too.")
            }
        }
    }

    private func delete(_ r: RemittanceRecord, expenses: Bool) {
        do {
            try app.global.deleteRemittance(id: r.id, alsoDeleteExpenses: expenses)
        } catch {
            deleteFailure = error.localizedDescription
        }
        pendingDelete = nil
    }

    @ViewBuilder
    private func currencySection(_ totals: [CurrencyTotals]) -> some View {
        Section {
            if totals.isEmpty {
                Text("No income or expenses \(period == .month ? "this month" : "this year").").foregroundStyle(Theme.textSecondary)
            }
            ForEach(totals) { t in
                VStack(alignment: .leading, spacing: 4) {
                    AdaptiveRow {
                        Text(t.currencyCode).font(.headline)
                    } trailing: {
                        Text(t.netMinorUnits.money(t.currencyCode)).font(.headline.monospacedDigit()).amountLine()
                            .foregroundStyle(t.netMinorUnits < 0 ? Theme.expense : Theme.income)
                    }
                    Text("Income \(t.incomeMinorUnits.money(t.currencyCode)) · Spent \(t.expenseMinorUnits.money(t.currencyCode))")
                        .font(.footnote.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(t.currencyCode): income \(t.incomeMinorUnits.money(t.currencyCode)), spent \(t.expenseMinorUnits.money(t.currencyCode)), net \(t.netMinorUnits.money(t.currencyCode))")
            }
        } header: {
            Text("By Currency")
        } footer: {
            Text("Each currency is totalled on its own. Nothing is converted here.")
        }
    }

    @ViewBuilder
    private func convertedSection(_ totals: [CurrencyTotals], rates: [ExchangeRateRecord]) -> some View {
        let code = target ?? preferred
        let converted = TallyGlobalService.converted(totals, to: code, on: .now, rates: rates, calendar: calendar)
        Section {
            Picker("Show In", selection: Binding(get: { code }, set: { target = $0 })) {
                ForEach(GlobalText.currencyChoices(including: code), id: \.self) { Text($0).tag($0) }
            }
            LabeledContent("Income", value: converted.incomeMinorUnits.money(code))
            LabeledContent("Spent", value: converted.expenseMinorUnits.money(code))
            LabeledContent("Net", value: converted.netMinorUnits.money(code))
            ForEach(converted.usedRates, id: \.fromCurrency) { r in
                Text("\(GlobalText.pair(r)), your rate from \(GlobalText.day(r.effectiveDate, calendar: calendar))\(r.inverted ? " (worked out from the opposite rate)" : "")")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            if !converted.isComplete {
                Label("No rate for \(converted.missingCurrencies.joined(separator: ", ")), so \(converted.missingCurrencies.count == 1 ? "it isn't" : "they aren't") included. Add a rate to include \(converted.missingCurrencies.count == 1 ? "it" : "them").",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.warning)
            }
        } header: {
            Text("Converted With Your Rates")
        } footer: {
            Text("An estimate using rates you entered, not what a bank would give. Your records stay in their own currencies.")
        }
    }

    @ViewBuilder
    private func moneySentSection(_ report: RemittanceReport) -> some View {
        Section {
            Button { recording = true } label: { Label("Record Money Sent", systemImage: "paperplane") }
            if report.isEmpty {
                Text("Note money you send abroad, such as family support, with what arrived and any fee.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            ForEach(report.lines) { line in
                RemittanceRow(line: line, calendar: calendar)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        AskFirstDeleteButton { pendingDelete = line.remittance }
                    }
            }
            if !report.totalSent.isEmpty {
                LabeledContent("Sent", value: GlobalText.amounts(report.totalSent))
                if !report.totalFees.isEmpty { LabeledContent("Fees", value: GlobalText.amounts(report.totalFees)) }
            }
        } header: {
            Text("Money Sent")
        }
    }

    private func groupSection(_ title: String, groups: [RemittanceGroup], isCountry: Bool) -> some View {
        Section(title) {
            ForEach(groups) { g in
                VStack(alignment: .leading, spacing: 4) {
                    AdaptiveRow {
                        HStack {
                            if isCountry { Text(GlobalText.flag(g.key)).accessibilityHidden(true) }
                            Text(isCountry ? TallyGlobalService.countryName(g.key) : g.key).font(.headline)
                        }
                    } trailing: {
                        Text(g.count == 1 ? "1 transfer" : "\(g.count) transfers").font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                    Text("Sent \(GlobalText.amounts(g.sent))").font(.footnote.monospacedDigit())
                    Text("Arrived \(GlobalText.amounts(g.received))").font(.footnote.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                    if !g.fees.isEmpty {
                        Text("Fees \(GlobalText.amounts(g.fees))").font(.footnote.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

struct RemittanceRow: View {
    let line: RemittanceLine
    let calendar: Calendar

    var body: some View {
        let r = line.remittance
        VStack(alignment: .leading, spacing: 4) {
            AdaptiveRow {
                HStack {
                    Text(GlobalText.flag(r.countryCode)).accessibilityHidden(true)
                    Text(r.recipient).font(.headline)
                }
            } trailing: {
                Text(r.sentMinorUnits.money(r.sentCurrency)).font(.headline.monospacedDigit()).amountLine()
            }
            Text("\(TallyGlobalService.countryName(r.countryCode)) · \(GlobalText.day(r.date, calendar: calendar)) · \(r.receivedMinorUnits.money(r.receivedCurrency)) arrived")
                .font(.footnote).foregroundStyle(Theme.textSecondary)
            if let effective = line.effectiveRate, r.sentCurrency != r.receivedCurrency {
                Text("You got 1 \(r.sentCurrency) = \(GlobalText.rate(effective)) \(r.receivedCurrency)")
                    .font(.footnote.monospacedDigit()).foregroundStyle(Theme.textSecondary)
            }
            if let fee = line.feePercent {
                Text("Fee \(r.feeMinorUnits.money(r.sentCurrency)) (\(GlobalText.percent(fee)) of the amount sent)")
                    .font(.footnote.monospacedDigit()).foregroundStyle(Theme.textSecondary)
            }
            if let yours = line.yourRate, let shortfall = line.shortfallPercent, shortfall > 0 {
                Text("About \(GlobalText.percent(shortfall)) less arrived than your rate of \(GlobalText.rate(yours.rate)) would give.")
                    .font(.footnote).foregroundStyle(Theme.warning)
            }
            if r.transactionId == nil {
                Text("Not recorded as an expense.").font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Exchange rates

struct ExchangeRatesView: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \ExchangeRate.effectiveDate, order: .reverse) private var rates: [ExchangeRate]
    @Query private var settings: [AppSettings]
    @State private var editing: ExchangeRateRecord?
    @State private var pendingDelete: ExchangeRateRecord?
    @State private var deleteFailure: String?

    private var preferred: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        BrandList {
            if rates.isEmpty {
                ContentUnavailableView {
                    Label("No Rates Yet", systemImage: "arrow.left.arrow.right")
                } description: {
                    Text("Add a rate you know, such as the one your bank or transfer service showed you. TallySeam never looks rates up.")
                } actions: {
                    Button("Add a Rate") { editing = newRate() }
                }
            }
            ForEach(rates) { rate in
                let r = rate.record
                Button { editing = r } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("1 \(r.fromCurrency) = \(r.rate.map(GlobalText.rate) ?? r.rateText) \(r.toCurrency)").font(.headline.monospacedDigit())
                        Text("From \(GlobalText.day(r.effectiveDate, calendar: app.finance.calendar))").font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                }
                .foregroundStyle(Theme.textPrimary)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    AskFirstDeleteButton { pendingDelete = r }
                }
            }
        }
        .brandScreen()
        .screenTitle("Your Exchange Rates")
        .toolbar {
            Button { editing = newRate() } label: { Label("Add Rate", systemImage: "plus") }
                .accessibilityLabel("Add rate")
        }
        .sheet(item: $editing) { r in
            ExchangeRateEditorView(rate: r, isNew: !rates.contains { $0.id == r.id })
        }
        .deleteFailureNotice($deleteFailure)
        .askFirstDelete("Delete Exchange Rate?", item: $pendingDelete) { r in
            "1 \(r.fromCurrency) = \(r.rateText) \(r.toCurrency), from \(GlobalText.day(r.effectiveDate, calendar: app.finance.calendar))."
        } perform: { r in
            do { try app.global.deleteRate(id: r.id) } catch { deleteFailure = error.localizedDescription }
        }
    }

    private func newRate() -> ExchangeRateRecord {
        let other = preferred == "USD" ? "EUR" : "USD"
        return ExchangeRateRecord(fromCurrency: other, toCurrency: preferred, rateText: "", effectiveDate: .now, createdAt: .now)
    }
}

struct ExchangeRateEditorView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var rate: ExchangeRateRecord
    @State private var errorMessage: String?
    let isNew: Bool

    init(rate: ExchangeRateRecord, isNew: Bool) {
        _rate = State(initialValue: rate)
        self.isNew = isNew
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    Picker("From", selection: $rate.fromCurrency) {
                        ForEach(GlobalText.currencyChoices(including: rate.fromCurrency), id: \.self) { Text($0).tag($0) }
                    }
                    Picker("To", selection: $rate.toCurrency) {
                        ForEach(GlobalText.currencyChoices(including: rate.toCurrency), id: \.self) { Text($0).tag($0) }
                    }
                    TextField("Rate, such as 83.25", text: Binding(get: { rate.rateText }, set: { rate.rateText = ExchangeRateRules.typed($0) }))
                        .keyboardType(.decimalPad)
                        .font(.title3.monospacedDigit())
                        .accessibilityLabel("Rate")
                    DateRow("From Date", date: $rate.effectiveDate)
                } footer: {
                    if let value = rate.rate, rate.fromCurrency != rate.toCurrency {
                        Text("1 \(rate.fromCurrency) = \(GlobalText.rate(value)) \(rate.toCurrency), used from this date until a newer rate. Use a point for decimals.")
                    } else {
                        Text("Use a point for decimals, such as 83.25.")
                    }
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Theme.expense) }
                }
            }
            .keepsTyping(rate)
            .navigationTitle(isNew ? "New Rate" : "Edit Rate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try app.global.saveRate(rate, now: .now)
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                    .disabled(rate.rate == nil || rate.fromCurrency == rate.toCurrency)
                }
            }
        }
    }
}

// MARK: Record money sent

struct RemittanceEditorView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    @Query private var rates: [ExchangeRate]
    @State private var recipient = ""
    @State private var country = ""
    @State private var date = Date.now
    @State private var sentText = ""
    @State private var sentCurrency: String
    @State private var feeText = ""
    @State private var receivedText = ""
    @State private var receivedCurrency: String
    @State private var recordExpenses = true
    @State private var categoryId: UUID?
    @State private var paymentMethodId: UUID?
    @State private var errorMessage: String?

    init(preferredCurrency: String) {
        _sentCurrency = State(initialValue: preferredCurrency)
        _receivedCurrency = State(initialValue: preferredCurrency == "INR" ? "USD" : "INR")
    }

    private var sent: Int64? { CurrencyMath.parseTyped(sentText, currencyCode: sentCurrency) }
    private var received: Int64? { CurrencyMath.parseTyped(receivedText, currencyCode: receivedCurrency) }
    private var fee: Int64? {
        feeText.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : CurrencyMath.parseTyped(feeText, currencyCode: sentCurrency)
    }

    private var entry: RemittanceEntry? {
        guard let sent, sent > 0, let received, received > 0, let fee, fee >= 0, !country.isEmpty,
              !recipient.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return RemittanceEntry(date: date, recipient: recipient, countryCode: country, sentMinorUnits: sent, sentCurrency: sentCurrency,
                               feeMinorUnits: fee, receivedMinorUnits: received, receivedCurrency: receivedCurrency,
                               recordExpenses: recordExpenses, categoryId: categoryId, paymentMethodId: paymentMethodId)
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section("Who and Where") {
                    TextField("Who it's for, such as Mom", text: $recipient)
                        .textInputAutocapitalization(.words)
                    Picker("Country", selection: $country) {
                        Text("Choose").tag("")
                        ForEach(GlobalText.countries, id: \.self) { code in
                            Text("\(GlobalText.flag(code)) \(TallyGlobalService.countryName(code))").tag(code)
                        }
                    }
                    .pickerStyle(.navigationLink)
                    DateRow("Date", date: $date)
                }
                Section {
                    amountRow("Amount Sent", text: $sentText, currency: $sentCurrency)
                    HStack {
                        TextField("Fee (optional)", text: $feeText)
                            .keyboardType(.decimalPad)
                            .accessibilityLabel("Fee in \(sentCurrency)")
                        Text(sentCurrency).foregroundStyle(Theme.textSecondary)
                    }
                    amountRow("Amount That Arrived", text: $receivedText, currency: $receivedCurrency)
                } header: {
                    Text("Amounts")
                } footer: {
                    rateFooter
                }
                Section {
                    Toggle("Also Record as Expenses", isOn: $recordExpenses)
                    if recordExpenses {
                        Picker("Category", selection: $categoryId) {
                            Text("None").tag(UUID?.none)
                            ForEach(categories.filter { $0.kind == .expense }) { c in Text(c.name).tag(UUID?.some(c.id)) }
                        }
                        Picker("Paid With", selection: $paymentMethodId) {
                            Text("None").tag(UUID?.none)
                            ForEach(methods.filter(\.isActive)) { m in Text(m.name).tag(UUID?.some(m.id)) }
                        }
                    }
                } footer: {
                    Text(recordExpenses
                         ? "Saves the amount sent\(fee ?? 0 > 0 ? " and the fee" : "") as expenses, so your totals include them."
                         : "Only notes the transfer. Your totals won't include it unless you record it yourself.")
                }
                if let errorMessage {
                    Section { Text(errorMessage).foregroundStyle(Theme.expense) }
                }
            }
            .keepsTyping([recipient, country, sentText, feeText, receivedText])
            .navigationTitle("Record Money Sent")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }.disabled(entry == nil)
                }
            }
        }
    }

    private func amountRow(_ title: String, text: Binding<String>, currency: Binding<String>) -> some View {
        HStack {
            TextField(title, text: text)
                .keyboardType(.decimalPad)
                .font(.title3.monospacedDigit())
                .accessibilityLabel(title)
            Picker("Currency", selection: currency) {
                ForEach(GlobalText.currencyChoices(including: currency.wrappedValue), id: \.self) { Text($0).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    @ViewBuilder
    private var rateFooter: some View {
        if let e = entry, e.sentCurrency != e.receivedCurrency {
            let probe = RemittanceRecord(date: e.date, recipient: e.recipient, countryCode: e.countryCode, sentMinorUnits: e.sentMinorUnits,
                                         sentCurrency: e.sentCurrency, feeMinorUnits: e.feeMinorUnits, receivedMinorUnits: e.receivedMinorUnits,
                                         receivedCurrency: e.receivedCurrency, createdAt: .now)
            let line = TallyGlobalService.line(probe, rates: rates.map(\.record), calendar: app.finance.calendar)
            VStack(alignment: .leading, spacing: 4) {
                if let effective = line.effectiveRate {
                    Text("That's 1 \(e.sentCurrency) = \(GlobalText.rate(effective)) \(e.receivedCurrency), not counting the fee.")
                }
                if let yours = line.yourRate, let shortfall = line.shortfallPercent, shortfall > 0 {
                    Text("Your rate for that day is \(GlobalText.rate(yours.rate)). About \(GlobalText.percent(shortfall)) less arrived.")
                }
            }
        } else {
            Text("Enter what you sent and what arrived, from your receipt. TallySeam works out the rate you got.")
        }
    }

    private func save() {
        guard let entry else { return }
        let kinds = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.kind) })
        do {
            try app.global.record(entry, categoryKinds: kinds, now: .now, calendar: app.finance.calendar)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
