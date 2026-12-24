import SwiftUI

// The review sections shared by screenshot capture (Phase 8) and Tally Voice (Phase 9). Each one edits the
// same `CaptureReview`, so both captures follow the same rules: every detected value shows how sure the
// reading is and why, and only the user's own choices settle a field.

extension CaptureReview {
    /// The record button's title, saying what will be saved.
    var recordActionTitle: String {
        guard let event, event.transactionType != nil else { return "Record" }
        switch event {
        case .income: return "Record Income"
        case .refund: return "Record Refund"
        case .internalTransfer: return "Record Transfer"
        case .cardRepayment: return "Record Card Payment"
        case .familySupport: return "Record Family Support"
        default: return "Record Expense"
        }
    }
}

/// The field's state, in words and an icon, and the concrete reasons. No percentages.
struct CaptureEvidenceView<Value: Equatable & Sendable>: View {
    let field: CaptureField<Value>
    let settled: Bool

    var body: some View {
        if settled {
            Label("Set by you", systemImage: "person.crop.circle.badge.checkmark")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.brand)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Label(field.state.title, systemImage: field.state.systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(field.state.needsUser ? Theme.warning : Theme.brand)
                ForEach(field.reasons, id: \.self) { reason in
                    Text(reason).font(.caption).foregroundStyle(Theme.textSecondary)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// What it is (payment, refund, transfer...) and whether it went through.
struct CaptureStatusSection: View {
    @Binding var review: CaptureReview
    /// The statuses the user can choose. "Unknown" is never a choice.
    var choices: [CapturePaymentStatus]

    var body: some View {
        let classification = review.classification
        Section {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(classification.title).font(.headline)
                    Text("Status: \(review.status.title)").font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
            } icon: {
                Image(systemName: review.status.neverRecorded || review.status.isWaiting ? review.status.systemImage
                                                                                           : (review.event ?? .unknown).systemImage)
                    .foregroundStyle(review.status.neverRecorded ? Theme.warning : Theme.brand)
            }
            .accessibilityElement(children: .combine)
            if let explanation = review.status.explanation {
                Text(explanation).font(.subheadline)
            }
            CaptureEvidenceView(field: review.extraction.status, settled: review.settled.contains(.status))
            if !review.status.neverRecorded && review.status != .requested && !review.isSettled(.status) {
                Button { review.setStatus(.completed) } label: {
                    Label("It Went Through (Completed)", systemImage: "checkmark.circle")
                }
            }
            Menu {
                ForEach(choices.filter { $0 != .unknown }, id: \.self) { status in
                    Button { review.setStatus(status) } label: { Label(status.title, systemImage: status.systemImage) }
                }
            } label: {
                // Its symbol goes at the largest text sizes, where the words need the whole row.
                Label("Change Status", systemImage: "slider.horizontal.3").labelStyle(.cardTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } header: {
            Text("What This Is")
        }
    }
}

struct CaptureAmountSection: View {
    @Binding var review: CaptureReview
    /// False while a row of a list screenshot is picked: its amount is that row's.
    var showsChoices = true

    private var code: String { review.draft.currencyCode }

    var body: some View {
        Section {
            HStack {
                TextField("0.00", text: Binding(get: { review.draft.amountText }, set: { review.typeAmount($0) }))
                    .keyboardType(.decimalPad)
                    .font(.title.weight(.semibold).monospacedDigit())
                    .accessibilityLabel("Amount")
                Text(code).foregroundStyle(Theme.textSecondary)
            }
            CaptureEvidenceView(field: review.amountField, settled: review.settled.contains(.amount) || review.amountTypedByUser)
            if review.amountField.options.count > 1 && showsChoices {
                ForEach(review.amountField.options, id: \.self) { choice in
                    Button { review.chooseAmount(choice) } label: {
                        HStack {
                            Text(choice.label)
                            Spacer()
                            Text(CurrencyMath.format(choice.minorUnits, currencyCode: code)).monospacedDigit()
                            if review.draft.amountMinorUnits == choice.minorUnits && review.settled.contains(.amount) {
                                Image(systemName: "checkmark").foregroundStyle(Theme.brand)
                            }
                        }
                    }
                    .accessibilityHint("Uses this amount.")
                }
            }
            if !review.isSettled(.amount), review.draft.amountMinorUnits != nil {
                Button("Confirm Amount") { review.confirmAmount() }
            }
            ForEach(Array(review.extraction.components.enumerated()), id: \.offset) { _, component in
                LabeledContent(component.role.label, value: CurrencyMath.format(component.minorUnits, currencyCode: code))
                    .foregroundStyle(Theme.textSecondary)
            }
        } header: {
            Text("Amount")
        } footer: {
            if !review.extraction.components.isEmpty {
                Text("Subtotal, tax, tip, discounts and fees are shown for comparison and are never used as the amount on their own.")
            }
        }
    }
}

struct CaptureCurrencySection: View {
    @Binding var review: CaptureReview
    var footer: String

    private var code: String { review.draft.currencyCode }

    private var currencyChoices: [String] {
        let order = ["USD", "INR", "EUR", "GBP", "CAD", "AUD", "JPY", "KWD"]
        return order.contains(code) ? order : order + [code]
    }

    var body: some View {
        Section {
            Picker("Currency", selection: Binding(get: { code }, set: { review.setCurrency($0) })) {
                ForEach(currencyChoices, id: \.self) { c in
                    Text("\(c) · \(ScreenshotCurrencies.displayName(c))").tag(c)
                }
            }
            CaptureEvidenceView(field: review.extraction.currency, settled: review.settled.contains(.currency))
            if !review.isSettled(.currency) {
                Button("Confirm \(code)") { review.confirmCurrency() }
            }
        } footer: {
            Text(footer)
        }
    }
}

struct CaptureTypeSection: View {
    @Binding var review: CaptureReview
    var choices: [CaptureEventKind]

    var body: some View {
        Section {
            Picker("Record as", selection: Binding<CaptureEventKind?>(get: { review.event?.transactionType == nil ? nil : review.event },
                                                                       set: { if let e = $0 { review.setEvent(e) } })) {
                Text("Choose…").tag(CaptureEventKind?.none)
                ForEach(choices, id: \.self) { kind in
                    Label(kind.title, systemImage: kind.systemImage).tag(CaptureEventKind?.some(kind))
                }
            }
            CaptureEvidenceView(field: review.extraction.event, settled: review.settled.contains(.event))
            if review.event == .externalTransfer {
                Text("A payment to or from someone isn't automatically a transfer between your accounts. Choose Expense if you paid someone, Income if you received money, or Transfer only if it moved between your own accounts.")
                    .font(.footnote)
            }
            if let event = review.event, event.transactionType != nil, !review.isSettled(.event) {
                Button("Confirm \(event.title)") { review.setEvent(event) }
            }
        } header: {
            Text("Type")
        } footer: {
            Text("A credit card payment and a transfer between your accounts aren't spending. A refund isn't income.")
        }
    }
}

struct CaptureDateSection: View {
    @Binding var review: CaptureReview
    let calendar: Calendar

    var body: some View {
        Section {
            DatePicker("Date", selection: Binding(get: { review.draft.date }, set: { review.setDate($0) }),
                       in: ...Date.now.addingTimeInterval(86_400), displayedComponents: [.date, .hourAndMinute])
            CaptureEvidenceView(field: review.extraction.date, settled: review.settled.contains(.date))
            if review.extraction.date.options.count > 1 {
                ForEach(review.extraction.date.options, id: \.self) { option in
                    Button { review.setDate(option) } label: {
                        HStack {
                            Text(option.formatted(date: .complete, time: .omitted))
                            Spacer()
                            if review.settled.contains(.date) && calendar.isDate(review.draft.date, inSameDayAs: option) {
                                Image(systemName: "checkmark").foregroundStyle(Theme.brand)
                            }
                        }
                    }
                }
            }
            if !review.isSettled(.date), review.extraction.date.value != nil {
                Button("Confirm Date") { review.confirmDate() }
            }
        } header: {
            Text("Date")
        }
    }
}

/// The name. An on-device suggestion (only when the user turned the assistant on) changes it only when tapped;
/// for a spoken entry it is offered only if every word of it was said.
struct CaptureNameSection: View {
    @Binding var review: CaptureReview
    /// What was said or typed, for Tally Voice. Nil for a screenshot.
    var spokenText: String?
    @State private var nameInsight: DescriptionInsight?
    @State private var isSuggestingName = false
    @State private var rejectedSuggestion = false

    /// Written out so the private state above never narrows who can create this section (screenshot, voice, Tally Tap).
    init(review: Binding<CaptureReview>, spokenText: String? = nil) {
        _review = review
        self.spokenText = spokenText
    }

    private var name: String { review.draft.merchant.isEmpty ? review.draft.title : review.draft.merchant }

    var body: some View {
        Section {
            TextField(nameLabel, text: Binding(get: { name }, set: {
                review.draft.merchant = $0
                review.draft.title = $0
            }))
            .textInputAutocapitalization(.words)
            CaptureEvidenceView(field: review.extraction.counterparty, settled: false)
            if let insight = nameInsight, insight.merchantName != name, !insight.merchantName.isEmpty {
                Button {
                    review.draft.merchant = insight.merchantName
                    review.draft.title = insight.merchantName
                } label: {
                    Label("Use “\(insight.merchantName)”", systemImage: "text.badge.checkmark")
                }
                Text(insight.explanation).font(.caption).foregroundStyle(Theme.textSecondary)
            }
            if rejectedSuggestion {
                Text("No suggestion uses only words you said, so the name is unchanged.").font(.caption).foregroundStyle(Theme.textSecondary)
            }
            if !name.isEmpty && nameInsight == nil && !rejectedSuggestion {
                Button { suggestName() } label: {
                    if isSuggestingName {
                        ProgressView()
                    } else {
                        Label("Suggest a Cleaner Name", systemImage: "sparkles")
                    }
                }
                .disabled(isSuggestingName)
            }
        } header: {
            Text(nameLabel)
        } footer: {
            Text("A suggestion only changes the name when you tap it. Amounts, dates and status are never suggested.")
        }
    }

    private var nameLabel: String {
        switch review.extraction.counterpartyRole {
        case .recipient?: "Paid To"
        case .sender?: "Received From"
        default: spokenText == nil ? "Merchant or Name" : "Name or Description"
        }
    }

    private func suggestName() {
        let current = name
        let kind: StatementLineKind = switch review.event {
        case .income?: .deposit
        case .refund?: .refund
        case .internalTransfer?, .externalTransfer?: .transfer
        case .cardRepayment?: .cardPayment
        default: .purchase
        }
        let spoken = spokenText
        isSuggestingName = true
        Task {
            // Only the name already shown is sent, never the rest of the screenshot's text or the sentence.
            let insight = await DescriptionAssistantFactory.make().insight(for: current, kind: kind, categoryNames: [])
            if let spoken, !VoiceAssistValidator.acceptsName(insight.merchantName, transcript: spoken) {
                rejectedSuggestion = true
            } else {
                nameInsight = insight
            }
            isSuggestingName = false
        }
    }
}

struct CaptureCategorySection: View {
    @Binding var review: CaptureReview
    let categories: [SpendingCategory]

    var body: some View {
        let kind = review.recordingDraft.type.categoryKind
        Section {
            Picker("Category", selection: $review.draft.categoryId) {
                Text("Uncategorized").tag(UUID?.none)
                ForEach(categories.filter { $0.kind == kind }) { (c: SpendingCategory) in
                    Label(c.name, systemImage: c.symbol).tag(UUID?.some(c.id))
                }
            }
        } header: {
            Text("Category")
        } footer: {
            if let s = review.suggestion, review.draft.categoryId == s.categoryId {
                Text("Suggested. \(s.source.explanation).")
            }
        }
    }
}

struct CapturePaymentSection: View {
    @Binding var review: CaptureReview
    let methods: [PaymentMethod]
    var footer: String

    private var isTransfer: Bool { review.recordingDraft.type == .transfer }

    var body: some View {
        Section {
            Picker(isTransfer ? "From" : "Paid with", selection: $review.draft.paymentMethodId) {
                Text("Not specified").tag(UUID?.none)
                ForEach(selectableMethods) { (m: PaymentMethod) in
                    Text(methodName(m)).tag(UUID?.some(m.id))
                }
            }
            if isTransfer {
                Picker(review.event == .cardRepayment ? "Card paid" : "To", selection: $review.draft.transferDestinationPaymentMethodId) {
                    Text("Not specified").tag(UUID?.none)
                    ForEach(selectableMethods) { (m: PaymentMethod) in
                        Text(methodName(m)).tag(UUID?.some(m.id))
                    }
                }
            }
            if let note = review.paymentMethodNote {
                Text(note).font(.caption).foregroundStyle(Theme.textSecondary)
            }
        } header: {
            Text(isTransfer ? "Accounts" : "Payment Method")
        } footer: {
            Text(footer)
        }
    }

    /// Active methods, plus one already chosen. An archived method is never offered.
    private var selectableMethods: [PaymentMethod] {
        methods.filter { $0.isActive || $0.id == review.draft.paymentMethodId || $0.id == review.draft.transferDestinationPaymentMethodId }
    }

    private func methodName(_ m: PaymentMethod) -> String {
        m.lastFourDigits.map { "\(m.name) •••• \($0)" } ?? m.name
    }
}
