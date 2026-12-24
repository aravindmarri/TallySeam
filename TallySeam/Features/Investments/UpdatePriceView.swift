import SwiftUI

/// Update Price: one field for what a share is worth now, with what it does to the holding before anything is saved.
/// Only the price and its date change. No transaction is created.
struct UpdatePriceView: View {
    let investment: Investment
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var errorMessage: String?
    @FocusState private var isTyping: Bool

    var body: some View {
        let holding = investment.holding
        let entry = PriceEntry.read(text, for: holding)
        NavigationStack {
            BrandForm {
                holdingSection(holding)
                priceSection(holding, entry: entry)
                resultSection(holding, preview: entry.preview)
            }
            .brandScreen()
            .keepsTyping([text])
            .navigationTitle("Update Price")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(entry.preview) }
                        .disabled(entry.preview == nil)
                        .accessibilityIdentifier("updatePrice.save")
                }
            }
            .onAppear { isTyping = true }
            .alert("Couldn't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    // MARK: Sections

    private func holdingSection(_ h: InvestmentHolding) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 2) {
                Text(h.name).font(.headline)
                Text("\(h.ticker) · \(h.kind.displayName) · \(InvestmentMath.formatShares(h.shareMicros)) shares")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("updatePrice.holding")
            LabeledContent("Current price", value: money(h.currentPriceMinorUnits, h))
            LabeledContent("Last updated", value: h.priceUpdatedAt.formatted(date: .abbreviated, time: .omitted))
            LabeledContent("Currency", value: currencyName(h.currencyCode))
        }
    }

    private func warning(_ entry: PriceEntry) -> String? {
        switch entry {
        case .invalid(let message): message
        case .price(let p) where !p.isSamePrice && p.isFarFromLastPrice: "This is very different from the current price. Check the decimal point."
        default: nil
        }
    }

    private func priceSection(_ h: InvestmentHolding, entry: PriceEntry) -> some View {
        Section {
            // The reason stands in the field's own row: the number pad covers what comes further down.
            VStack(alignment: .leading, spacing: Space.xxs) {
                TextRow("New price") { stacked in
                    TextField(h.currencyCode, text: $text)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(stacked ? .leading : .trailing)
                        .monospacedDigit()
                        .focused($isTyping)
                        .accessibilityLabel("New price per share in \(currencyName(h.currencyCode))")
                        .accessibilityIdentifier("updatePrice.field")
                }
                if let warning = warning(entry) {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(Typography.helper).foregroundStyle(Theme.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("updatePrice.invalid")
                }
            }
            Button("Price Hasn't Changed") { text = TransactionDraft.editableAmount(h.currentPriceMinorUnits, currencyCode: h.currencyCode) }
                .frame(minHeight: Theme.minTapTarget)
                .accessibilityHint("Fills in the current price, so you can confirm it for today")
                .accessibilityIdentifier("updatePrice.same")
        } header: {
            Text("Price per Share")
        } footer: {
            switch entry {
            case .price(let p) where p.isSamePrice:
                Text("This is the price you already have. Saving confirms it, and its date becomes today.")
            default:
                Text("Prices are entered by you. TallySeam never looks them up online.")
            }
        }
    }

    private func resultSection(_ h: InvestmentHolding, preview: PriceUpdatePreview?) -> some View {
        let v = preview?.after ?? InvestmentMath.valuation(h)
        return Section {
            if let p = preview {
                LabeledContent("Previous price", value: money(h.currentPriceMinorUnits, h))
                LabeledContent("Current price", value: money(p.newPriceMinorUnits, h))
            }
            LabeledContent("Total invested", value: money(v.investedMinorUnits, h))
            LabeledContent("Value", value: money(v.currentValueMinorUnits, h)).fontWeight(.semibold)
                .accessibilityIdentifier("updatePrice.value")
            LabeledContent("Gain / loss") { Text(GainText.text(v, currencyCode: h.currencyCode)).foregroundStyle(GainText.color(v)) }
                .accessibilityIdentifier("updatePrice.gain")
            if let p = preview, p.changeMinorUnits != 0 {
                LabeledContent("Change in value", value: (p.changeMinorUnits > 0 ? "+" : "−") + money(p.changeMinorUnits.magnitudeClamped, h))
            }
        } header: {
            Text(preview == nil ? "Now" : "After You Save")
        } footer: {
            Text("Only the price and its date change. Your shares, purchase price and past check-ins stay as they are, and no transaction is added.")
        }
    }

    // MARK: Words

    private func money(_ minor: Int64, _ h: InvestmentHolding) -> String { CurrencyMath.format(minor, currencyCode: h.currencyCode) }

    private func currencyName(_ code: String) -> String {
        guard let name = Locale.current.localizedString(forCurrencyCode: code), name != code else { return code }
        return "\(name) (\(code))"
    }

    // MARK: Saving

    private func save(_ preview: PriceUpdatePreview?) {
        guard let preview else { return }
        do {
            try app.investments.updatePrice(investment, currentPriceMinorUnits: preview.newPriceMinorUnits)
            AccessibilityNotification.Announcement("Price of \(investment.name) saved").post()
            dismiss()
        } catch { errorMessage = "The price wasn't saved and nothing was changed. \(error.localizedDescription)" }
    }
}
