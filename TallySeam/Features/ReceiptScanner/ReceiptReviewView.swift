import SwiftUI
import SwiftData

/// Side-by-side review of the receipt image and the extracted fields. Every value is editable,
/// uncertain values are flagged, and nothing is stored until the user taps Save, or Save for Later
/// (which keeps the receipt as a pending Financial Inbox item and creates no transaction). A receipt
/// already saved for later opens here from the inbox: Save records it, Leave for Later closes, and
/// Discard (confirmed) removes only the receipt.
struct ReceiptReviewView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    @Query private var transactions: [MoneyTransaction]
    @Query private var receipts: [Receipt]

    let state: ReceiptReviewState
    @State private var draft: TransactionDraft
    @State private var image: UIImage?
    @State private var showFullImage = false
    @State private var confirmDuplicate = false
    @State private var confirmDiscard = false
    @State private var errorMessage: String?
    /// What was paid with before at each merchant (Quick Add's suggestions), read once when the review opens.
    @State private var history: QuickCaptureSuggestions?
    /// Set once a save, link, save-for-later or discard has completed, so a second tap does nothing.
    @State private var finished = false

    init(state: ReceiptReviewState) {
        self.state = state
        _draft = State(initialValue: state.draft)
        _image = State(initialValue: UIImage(data: state.receipt.jpegData))
    }

    private var parsed: ParsedReceipt? { state.parsed }
    private var categoryKinds: [UUID: CategoryKind] { Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.kind) }) }

    private var duplicates: [DuplicateMatch] {
        DuplicateDetectionService.findDuplicates(
            fingerprint: state.receipt.fingerprint, amountMinorUnits: draft.amountMinorUnits, date: draft.date,
            merchant: draft.merchant,
            // A stored receipt is never its own duplicate.
            receipts: receipts.filter { $0.id != state.storedReceiptId }.map { ReceiptFingerprintEntry(id: $0.id, fingerprint: $0.imageFingerprint) },
            transactions: Self.duplicateCandidates(transactions, amountMinorUnits: draft.amountMinorUnits), calendar: .current)
    }

    /// Only expenses with the same amount can match, so records are built for those rows alone.
    /// The result is the same as passing every transaction to the duplicate check.
    static func duplicateCandidates(_ transactions: [MoneyTransaction], amountMinorUnits: Int64?) -> [TransactionRecord] {
        guard let amount = amountMinorUnits, amount > 0 else { return [] }
        return transactions.filter { CurrencyMath.clampedAmount($0.amountMinorUnits) == amount }.map(\.record)
    }

    var body: some View {
        // Computed once per update and shared by the list and the dialog.
        let matches = duplicates
        NavigationStack {
            BrandForm {
                imageSection
                statusSection
                if !matches.isEmpty { duplicatesSection(matches) }
                amountSection
                detailsSection
                categorySection
                paymentSection
                recognizedTextSection
                laterSection
            }
            .brandScreen()
            // Not stored yet: only Save, Save for Later or Discard closes it.
            .keepsTyping(draft, always: state.storedReceiptId == nil && !finished)
            .navigationTitle("Review Receipt")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .fullScreenCover(isPresented: $showFullImage) { fullImage }
            .task { loadHistory() }
            .alert("Possible Duplicate", isPresented: $confirmDuplicate) {
                Button("Save Anyway") { save() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(matches.first?.message ?? "")
            }
            .alert("Discard this receipt?", isPresented: $confirmDiscard) {
                Button("Discard Receipt", role: .destructive) { discardStored() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The receipt image and what was read from it are deleted. No transaction is changed.")
            }
            .alert("Can't Save", isPresented: errorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: Sections

    private var imageSection: some View {
        Section {
            Button { showFullImage = true } label: {
                Group {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        Image(systemName: "photo").font(.largeTitle)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: 260)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Receipt image")
            .accessibilityHint("Enlarges the receipt")
        }
    }

    @ViewBuilder
    private var statusSection: some View {
        if state.ocrFailed {
            Section {
                Label("No text could be read. Enter the details manually.", systemImage: "text.badge.xmark")
                    .foregroundStyle(Theme.warning)
            }
        } else {
            Section {
                Label("Check the highlighted fields before saving.", systemImage: "checkmark.shield")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func duplicatesSection(_ matches: [DuplicateMatch]) -> some View {
        Section("Possible Duplicate") {
            ForEach(matches) { match in
                VStack(alignment: .leading, spacing: 8) {
                    Label(match.message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Theme.warning)
                    if let id = match.transactionId, canLink(to: id) {
                        Button("Attach Receipt to That Expense Instead") { link(to: id) }
                            .buttonStyle(.quiet)
                    }
                }
            }
        }
    }

    private var amountSection: some View {
        Section("Amount") {
            HStack {
                TextField("0.00", text: $draft.amountText)
                    .keyboardType(.decimalPad)
                    .font(.title.weight(.semibold).monospacedDigit())
                    .accessibilityLabel("Total amount")
                ConfidenceBadge(confidence: parsed?.total?.confidence)
            }
            Picker("Currency", selection: $draft.currencyCode) {
                ForEach(CurrencyMath.supportedCodes, id: \.self) { code in
                    Text(code).tag(code)
                }
            }
            if let tax = parsed?.taxMinorUnits {
                LabeledContent("Tax on receipt", value: CurrencyMath.format(tax, currencyCode: draft.currencyCode))
            }
            if let discount = parsed?.discountMinorUnits {
                LabeledContent("Discounts on receipt", value: CurrencyMath.format(discount, currencyCode: draft.currencyCode))
            }
            Toggle("This is a refund", isOn: $draft.isRefund)
        }
    }

    private var detailsSection: some View {
        Section("Details") {
            HStack {
                TextField("Merchant", text: $draft.merchant)
                ConfidenceBadge(confidence: parsed?.merchant?.confidence)
            }
            TextField("Title (optional)", text: $draft.title)
            HStack {
                DateRow("Date", date: $draft.date)
                ConfidenceBadge(confidence: parsed?.date?.confidence)
            }
        }
    }

    private var categorySection: some View {
        Section {
            Picker("Category", selection: $draft.categoryId) {
                Text("Uncategorized").tag(UUID?.none)
                ForEach(categories.filter { $0.kind == .expense }) { (c: SpendingCategory) in
                    Label(c.name, systemImage: c.symbol).tag(UUID?.some(c.id))
                }
            }
        } header: {
            Text("Category")
        } footer: {
            if let s = state.suggestion, draft.categoryId == s.categoryId {
                Text("Suggested. \(s.source.explanation).")
            }
        }
    }

    private var paymentSection: some View {
        Section("Paid With") {
            Picker("Payment method", selection: $draft.paymentMethodId) {
                Text("Not specified").tag(UUID?.none)
                ForEach(methods.filter(\.isActive)) { (m: PaymentMethod) in
                    Text(m.lastFourDigits.map { "\(m.name) •••• \($0)" } ?? m.name).tag(UUID?.some(m.id))
                }
            }
            if let hint = paymentHint {
                Button { withMotion(.expand) { draft.paymentMethodId = hint.methodId } } label: {
                    Label(hint.text, systemImage: "creditcard").font(.subheadline).frame(minHeight: 44)
                }
                .accessibilityIdentifier("receipt.paymentHint")
            }
            if methods.isEmpty {
                Text("Add payment methods in Settings to track how you paid.")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    @ViewBuilder
    private var recognizedTextSection: some View {
        if let text = state.receipt.recognizedText {
            Section {
                DisclosureGroup("Recognized Text") {
                    Text(text)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
    }

    /// Capture now, review later.
    private var laterSection: some View {
        Section {
            if state.storedReceiptId == nil {
                Button { saveForLater() } label: { Label("Save for Later", systemImage: "tray.and.arrow.down") }
                    .disabled(finished)
            } else {
                Button { dismiss() } label: { Label("Leave for Later", systemImage: "tray") }
                Button(role: .destructive) { confirmDiscard = true } label: { Label("Discard Receipt", systemImage: "trash") }
                    .disabled(finished)
            }
        } header: {
            Text("Not Ready?")
        } footer: {
            Text(state.storedReceiptId == nil
                 ? "Keeps the receipt in the Financial Inbox, protected on this iPhone, without creating a transaction."
                 : "It stays in the Financial Inbox until you save, attach or discard it.")
        }
    }

    private var fullImage: some View {
        NavigationStack {
            ScrollView([.vertical, .horizontal]) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(minWidth: 300)
                        .accessibilityLabel("Receipt image")
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showFullImage = false } }
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            // Nothing is stored for a new import until Save or Save for Later; a stored receipt stays pending.
            Button(state.storedReceiptId == nil ? "Discard" : "Close") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save") {
                if duplicates.isEmpty { save() } else { confirmDuplicate = true }
            }
            .disabled(finished || draft.amountText.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    /// Offered only while no payment method is chosen.
    private var paymentHint: ReceiptPaymentHint? {
        guard draft.paymentMethodId == nil else { return nil }
        return ReceiptPaymentHint.make(recognizedText: state.receipt.recognizedText, usual: history?.paymentMethod(forMerchant: draft.merchant),
                                       methods: methods.map { CapturePaymentMethod(id: $0.id, name: $0.name, type: $0.type, lastFour: $0.lastFourDigits,
                                                                                   isActive: $0.isActive) },
                                       chosen: draft.paymentMethodId)
    }

    // MARK: Actions

    private func loadHistory() {
        guard history == nil, let s = try? QuickCaptureLoader.load(context: app.persistence.context, limit: 500) else { return }
        history = QuickCaptureSuggestions(records: s.records, categories: s.categories.map(\.option), methods: s.methods, now: .now,
                                          calendar: app.finance.calendar)
    }

    private func canLink(to transactionId: UUID) -> Bool {
        transactions.first { $0.id == transactionId }?.receiptId == nil
    }

    private func save() {
        guard !finished else { return }
        do {
            if let stored = state.storedReceiptId {
                try app.receipts.record(receiptId: stored, from: draft, categoryKinds: categoryKinds)
            } else {
                try app.receipts.saveNewTransaction(from: draft, receipt: state.receipt, categoryKinds: categoryKinds)
            }
            finished = true
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func link(to transactionId: UUID) {
        guard !finished else { return }
        do {
            if let stored = state.storedReceiptId {
                try app.receipts.attach(receiptId: stored, toTransaction: transactionId)
            } else {
                try app.receipts.link(receipt: state.receipt, toTransaction: transactionId)
            }
            finished = true
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveForLater() {
        guard !finished, state.storedReceiptId == nil else { return }
        do {
            try app.receipts.savePending(state.receipt)
            finished = true
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func discardStored() {
        guard !finished, let stored = state.storedReceiptId else { return }
        do {
            try app.receipts.discardUnattached(receiptId: stored)
            finished = true
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Small pill showing how sure the parser was; nil means the field wasn't found.
struct ConfidenceBadge: View {
    let confidence: ParseConfidence?

    var body: some View {
        let label = confidence?.label ?? "Not found"
        let color: Color = switch confidence {
        case .high: Theme.income
        case .medium: Theme.brandText
        case .low, .none: Theme.warning
        }
        Text(label)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.15), in: Capsule())
            .foregroundStyle(color)
            .accessibilityLabel("Recognition: \(label)")
    }
}
