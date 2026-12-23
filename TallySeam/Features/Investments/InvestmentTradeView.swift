import SwiftData
import SwiftUI

/// Quick Add 3.0: record a purchase or sale of shares made with money already in an investment account.
///
/// Only the holding changes (shares, average cost, the price the person typed). No transaction is created: the cash
/// arrived in the investment account with a contribution that was already recorded, so a purchase is never counted as
/// a second cash outflow. Prices are typed by the person; nothing is fetched.
struct InvestmentTradeView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Investment.ticker) private var holdings: [Investment]

    let currencyCode: String
    let date: Date
    /// Called after a successful save, so Quick Add can close too.
    var onSaved: () -> Void = {}

    @State private var side: InvestmentTrade.Side = .buy
    @State private var holdingId: UUID?
    @State private var ticker = ""
    @State private var name = ""
    @State private var kind: InvestmentKind = .stock
    @State private var sharesText = ""
    /// Price and fees with the currency they were typed in (cleared when the holding's currency differs).
    @State private var entry: TradePriceEntry
    @State private var clearedNote: String?
    @State private var errorMessage: String?

    init(currencyCode: String, date: Date, onSaved: @escaping () -> Void = {}) {
        self.currencyCode = currencyCode
        self.date = date
        self.onSaved = onSaved
        _entry = State(initialValue: TradePriceEntry(currencyCode: currencyCode))
    }

    private var holding: Investment? { holdingId.flatMap { id in holdings.first { $0.id == id } } }
    private var tradeCurrency: String { holding?.currencyCode ?? currencyCode }
    private var shares: Int64? { InvestmentMath.parseShares(sharesText) }
    private var price: Int64? {
        guard entry.currencyCode == tradeCurrency else { return nil }
        return CurrencyMath.parseTyped(entry.priceText, currencyCode: entry.currencyCode)
    }
    private var fees: Int64? {
        guard entry.currencyCode == tradeCurrency else { return nil }
        return entry.feesText.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : CurrencyMath.parseTyped(entry.feesText, currencyCode: entry.currencyCode)
    }

    private var trade: InvestmentTrade? {
        guard let shares, shares > 0, let price, price >= 0, let fees else { return nil }
        let t = holding?.ticker ?? InvestmentRepository.cleanTicker(ticker)
        guard !t.isEmpty else { return nil }
        return InvestmentTrade(side: side, ticker: t, quantityMicros: shares, priceMinorUnits: price, feesMinorUnits: fees,
                               currencyCode: tradeCurrency)
    }

    /// The holding after the trade, or the reason it can't be recorded, shown before Save.
    private var outcome: Result<HoldingPosition, InvestmentTradeError>? {
        guard let trade else { return nil }
        let before = holding.map { HoldingPosition(shareMicros: $0.shareMicros, averageCostMinorUnits: $0.purchasePriceMinorUnits) }
        do { return .success(try InvestmentTradeMath.apply(trade, to: before, holdingCurrency: holding?.currencyCode)) }
        catch let e as InvestmentTradeError { return .failure(e) }
        catch { return nil }
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    Picker("Trade", selection: $side) {
                        ForEach(InvestmentTrade.Side.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: side) { _, s in if s == .sell && holdingId == nil { holdingId = holdings.first?.id } }
                }
                Section("Holding") {
                    Picker("Holding", selection: $holdingId) {
                        if side == .buy { Text("New holding").tag(UUID?.none) }
                        ForEach(holdings) { h in Text("\(h.ticker), \(InvestmentMath.formatShares(h.shareMicros)) shares").tag(UUID?.some(h.id)) }
                    }
                    if holding == nil && side == .buy {
                        TextField("Ticker", text: $ticker).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        TextField("Name (optional)", text: $name)
                        Picker("Kind", selection: $kind) { ForEach(InvestmentKind.allCases) { Text($0.displayName).tag($0) } }
                    }
                }
                Section {
                    LabeledContent("Shares") {
                        TextField("0", text: $sharesText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Price per share") {
                        TextField("0.00", text: $entry.priceText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Fees") {
                        TextField("0.00", text: $entry.feesText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Currency", value: tradeCurrency)
                    LabeledContent("Date", value: date.formatted(date: .abbreviated, time: .omitted))
                } header: {
                    Text("Execution")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let clearedNote { Text(clearedNote).foregroundStyle(Theme.warning) }
                        Text("Use the price from your confirmation. TallySeam never looks up prices.")
                    }
                }
                previewSection
            }
            .brandScreen()
            .onChange(of: tradeCurrency) { _, code in
                // A price typed for one currency is never kept for a holding in another.
                clearedNote = entry.use(currencyCode: code) ? "Price and fees were cleared because this holding is in \(code)." : nil
            }
            .keepsTyping([ticker, name, sharesText, entry.priceText, entry.feesText])
            .navigationTitle(side == .buy ? "Record a Purchase" : "Record a Sale")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!canSave)
                }
            }
            .alert("Can't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private var canSave: Bool {
        if case .success = outcome { return true }
        return false
    }

    @ViewBuilder
    private var previewSection: some View {
        if let trade, let outcome {
            Section("What this does") {
                switch outcome {
                case .success(let after):
                    LabeledContent(side == .buy ? "Cost inside the investment account" : "Proceeds inside the investment account",
                                   value: CurrencyMath.format(InvestmentTradeMath.cashValue(trade), currencyCode: tradeCurrency))
                    LabeledContent("Shares after", value: InvestmentMath.formatShares(after.shareMicros))
                    if after.shareMicros > 0 {
                        LabeledContent("Average cost per share", value: CurrencyMath.format(after.averageCostMinorUnits, currencyCode: tradeCurrency))
                    } else {
                        Text("Every share is sold, so the holding is removed.").foregroundStyle(Theme.textSecondary)
                    }
                    Text("Your checking and other accounts, spending and income don't change: the money was moved into the investment account earlier.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                case .failure(let e):
                    Label(e.errorDescription ?? "", systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning)
                }
            }
        }
    }

    private func save() {
        guard let trade else { return }
        do {
            try app.investments.recordTrade(trade, holding: holding, name: name, kind: kind, now: date)
            dismiss()
            onSaved()
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "The trade couldn't be saved. Nothing was changed."
        }
    }
}
