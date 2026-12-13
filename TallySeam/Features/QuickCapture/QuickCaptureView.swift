import SwiftUI
import SwiftData

/// Quick Capture: record a typical expense with amount → category → (confirm account) → Save.
/// Shown as a sheet from `RootTabView`, so it sits inside the app lock, and `PrivacyShield` covers it
/// whenever the app isn't active. The form lives only in memory and is gone if the app locks, unless
/// the user taps Finish Later, which saves it to the Financial Inbox as an unfinished entry (never a
/// transaction, never counted) to finish from there.
struct QuickCaptureView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var model: QuickCaptureModel
    @State private var showDetails = false
    @State private var showAllCategories = false
    @State private var showScreenshots = false
    @State private var showVoice = false
    @FocusState private var textFocused: Bool
    /// The amount field. Typed with the system decimal pad; every change goes through `AmountEntry`'s rules.
    @FocusState private var amountFocused: Bool
    @State private var amountInput = ""

    init(route: QuickCaptureRoute, currencyCode: String, saver: any TransactionSaving, drafts: (any InboxDraftSaving)? = nil) {
        _model = State(initialValue: QuickCaptureModel(route: route, currencyCode: currencyCode, saver: saver, drafts: drafts))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if model.resumingDraft != nil && model.isEditing { draftBanner }
                    if model.pinnedDate != nil || !Calendar.current.isDateInToday(model.draft.date) { dateBanner }
                    typePicker
                    amountHeader
                    if model.draft.type == .transfer { transferAccounts } else { categorySection; methodSection }
                    merchantField
                    hints
                    if !model.favorites.isEmpty && model.draft.type != .transfer { favoritesSection }
                    detailsSection
                    if !model.recent.isEmpty { recentSection }
                }
                .padding()
                .disabled(!model.isEditing)
            }
            .scrollDismissesKeyboard(.interactively)
            .brandScreen()
            .navigationTitle("Quick Add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .overlay {
                if case .saved(let r) = model.phase { successPanel(r) }
                if case .savedToInbox(let d) = model.phase { inboxPanel(d) }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.phase)
            .sensoryFeedback(.success, trigger: model.savedCount)
            .sensoryFeedback(.success, trigger: model.inboxSavedCount)
            .alert("Can't Save", isPresented: errorBinding) {
                Button("OK", role: .cancel) {}
            } message: { Text(model.errorMessage ?? "") }
            .task {
                load()
                amountInput = model.entry.inputText(decimalSeparator: decimalSeparator)
                // A new entry starts with the keyboard up, ready for the amount.
                if model.isEditing && model.entry.isEmpty { amountFocused = true }
            }
            .onChange(of: amountInput) { _, typed in applyAmountInput(typed) }
            // Favorites, "use last amount", a currency change or Add Another change the amount from outside the field.
            .onChange(of: model.entry) { _, entry in
                let shown = entry.inputText(decimalSeparator: decimalSeparator)
                if shown != amountInput { amountInput = shown }
            }
            .onChange(of: model.draft.date) { _, date in loadDayIfNeeded(date) }
            .screenshotImport(isPresented: $showScreenshots, currency: model.draft.currencyCode)
            .tallyVoice(isPresented: $showVoice, currency: model.draft.currencyCode, offersQuickAdd: false)
        }
    }

    // MARK: Loading

    private func load() {
        guard model.suggestions == nil else { return }
        do {
            model.load(try QuickCaptureLoader.load(context: app.persistence.context))
        } catch {
            // Suggestions are a convenience: without them Quick Capture still works.
            model.load(QuickCaptureLoader.Snapshot(records: [], categories: [], methods: [], isComplete: false))
        }
    }

    private func loadDayIfNeeded(_ date: Date) {
        guard model.needsDayRecords(for: date),
              let records = try? QuickCaptureLoader.records(onDayOf: date, calendar: .current, context: app.persistence.context) else { return }
        model.includeDayRecords(records)
    }

    // MARK: Sections

    /// Shown when the transaction isn't dated today (for example when adding to a past day from
    /// Daily Tally), so the date is never a surprise.
    private var dateBanner: some View {
        let isToday = Calendar.current.isDateInToday(model.draft.date)
        let text = isToday ? "For today" : "For " + model.draft.date.formatted(.dateTime.weekday(.wide).month(.wide).day())
        return Label(text, systemImage: "calendar")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.brand)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(Theme.brand.opacity(0.12), in: Capsule())
            .accessibilityLabel(isToday ? "Dated today" : "Dated " + model.draft.date.formatted(date: .complete, time: .omitted))
    }

    private var draftBanner: some View {
        Label("Finishing an entry from your inbox", systemImage: "tray")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.brand)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background(Theme.brand.opacity(0.12), in: Capsule())
    }

    private var typePicker: some View {
        Picker("Type", selection: Binding(get: { model.draft.type }, set: { model.setType($0) })) {
            Text("Expense").tag(TransactionType.expense)
            Text("Income").tag(TransactionType.income)
            Text("Transfer").tag(TransactionType.transfer)
        }
        .pickerStyle(.segmented)
    }

    private var amountHeader: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(currencySymbol)
                    .foregroundStyle(model.entry.isEmpty ? Color.secondary : Color.primary)
                    .accessibilityHidden(true)
                TextField("0", text: $amountInput)
                    .keyboardType(model.entry.allowsDecimalPoint ? .decimalPad : .numberPad)
                    .focused($amountFocused)
                    .fixedSize()
                    .accessibilityLabel("Amount")
                    .accessibilityValue(model.entry.accessibilityValue())
            }
            .font(.system(size: 52, weight: .semibold, design: .rounded).monospacedDigit())
            .minimumScaleFactor(0.4)
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { amountFocused = true }
            Menu {
                Picker("Currency", selection: Binding(get: { model.draft.currencyCode }, set: { model.setCurrency($0) })) {
                    ForEach(CurrencyMath.choices(including: model.draft.currencyCode), id: \.self) { Text($0).tag($0) }
                }
            } label: {
                Label(model.draft.currencyCode, systemImage: "chevron.up.chevron.down")
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
            }
            .accessibilityLabel("Currency, \(model.draft.currencyCode)")
        }
        .padding(.vertical, 8)
        .card()
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Category").font(.headline)
                if model.provenance.categorySuggested { SuggestedBadge() }
                Spacer()
                Button { showAllCategories = true } label: { AllLinkLabel() }
                    .accessibilityLabel("All categories")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 160 : 96), spacing: 10)], spacing: 10) {
                ForEach(model.categoryShortcuts()) { c in
                    let selected = model.draft.categoryId == c.id
                    Button { model.selectCategory(selected ? nil : c.id) } label: {
                        VStack(spacing: 6) {
                            Image(systemName: c.symbol).font(.title3).accessibilityHidden(true)
                            Text(c.name).font(.caption.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .padding(6)
                        .foregroundStyle(selected ? Theme.onBrand : Theme.color(c.colorIdentifier))
                        .background(selected ? Theme.brand : Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(selected && model.provenance.categorySuggested ? Theme.onBrand.opacity(0.8) : Theme.stitch,
                                              style: StrokeStyle(lineWidth: 1, dash: selected && model.provenance.categorySuggested ? [4, 3] : []))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.name)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityHint(selected && model.provenance.categorySuggested ? "Suggested. Double-tap to clear." : "")
                }
            }
        }
        .sheet(isPresented: $showAllCategories) {
            NavigationStack {
                List(model.allCategories()) { c in
                    Button {
                        model.selectCategory(c.id)
                        showAllCategories = false
                    } label: {
                        HStack {
                            Label(c.name, systemImage: c.symbol).foregroundStyle(.primary)
                            Spacer()
                            if model.draft.categoryId == c.id { Image(systemName: "checkmark").foregroundStyle(Theme.brand) }
                        }
                    }
                    .accessibilityAddTraits(model.draft.categoryId == c.id ? .isSelected : [])
                }
                .navigationTitle("Category")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { showAllCategories = false } } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var methodSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.draft.type == .income ? "Received to" : "Paid with").font(.headline)
                if model.provenance.paymentMethodSuggested { SuggestedBadge(text: "Last used") }
            }
            if model.activeMethods.isEmpty {
                Text("No accounts yet. You can add them in Settings, or save without one.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.methodChoices, id: \.id) { m in
                            chip(m.name, systemImage: m.type.symbol, selected: model.draft.paymentMethodId == m.id) {
                                model.selectMethod(model.draft.paymentMethodId == m.id ? nil : m.id)
                            }
                        }
                    }
                }
            }
        }
    }

    private var transferAccounts: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Accounts").font(.headline)
            accountMenu("From", selection: model.draft.paymentMethodId) { model.selectMethod($0) }
            accountMenu("To", selection: model.draft.transferDestinationPaymentMethodId) { model.selectDestination($0) }
            Text(model.isRepaymentTransfer
                 ? "Credit-card payment: not counted as spending, because the purchases were already recorded."
                 : "Transfers move money between your own accounts and are never counted as income or spending.")
                .font(.footnote).foregroundStyle(.secondary)
        }
        .card()
    }

    private func accountMenu(_ title: String, selection: UUID?, set: @escaping (UUID?) -> Void) -> some View {
        Picker(title, selection: Binding(get: { selection }, set: set)) {
            Text("Not specified").tag(UUID?.none)
            ForEach(model.activeMethods, id: \.id) { Text($0.name).tag(UUID?.some($0.id)) }
        }
        .frame(minHeight: 44)
    }

    private var merchantField: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(model.draft.type == .transfer ? "Description (optional)" : "Merchant or description (optional)",
                      text: Binding(get: { model.draft.merchant }, set: { model.setMerchant($0) }))
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .focused($textFocused)
                .padding(12)
                .frame(minHeight: 44)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            let names = textFocused ? model.merchantSuggestions() : []
            if !names.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(names, id: \.self) { name in
                            chip(name, systemImage: "clock.arrow.circlepath", selected: false) {
                                model.setMerchant(name)
                                textFocused = false
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var hints: some View {
        if let m = model.merchantMethodHint, let name = model.methodName(m) {
            Button { model.selectMethod(m) } label: {
                Label("Usually paid with \(name). Use it?", systemImage: "creditcard")
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.bordered)
        }
        if model.showsRepaymentWarning {
            VStack(alignment: .leading, spacing: 8) {
                Label("Looks like a credit-card payment", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline).foregroundStyle(Theme.warning)
                Text("Card purchases are already counted when you make them. Recording the card payment as an expense would count that spending twice.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button { model.convertToTransfer() } label: { Text("Record as Transfer Instead").foregroundStyle(Theme.onBrand) }
                    .buttonStyle(.borderedProminent).tint(Theme.warning)
            }
            .card()
        }
        let duplicates = model.possibleDuplicates
        if !duplicates.isEmpty {
            Label { Text(Self.duplicateText(duplicates)) } icon: { Image(systemName: "square.on.square") }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
        }
    }

    /// Non-blocking: says what's already there and that saving another is fine.
    nonisolated static func duplicateText(_ duplicates: [TransactionRecord]) -> String {
        guard let first = duplicates.first else { return "" }
        guard duplicates.count == 1 else {
            return "\(duplicates.count) similar expenses are already recorded that day. You can still save if this is another one."
        }
        let origin: String
        if first.source == .statementImport { origin = " (from a statement)" }
        else if first.receiptId != nil { origin = " (with a receipt)" }
        else { origin = "" }
        let amount = CurrencyMath.format(first.amountMinorUnits, currencyCode: first.currencyCode)
        return "A similar expense is already recorded that day: \(first.title), \(amount)\(origin). You can still save if this is another one."
    }

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Frequent").font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(model.favorites) { f in
                        Button { model.applyFavorite(f) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(f.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text([model.categoryName(f.categoryId), model.methodName(f.paymentMethodId), f.looksMonthly ? "Monthly" : nil]
                                        .compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .padding(10)
                            .frame(minWidth: 120, minHeight: 52, alignment: .leading)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.stitch) }
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Fills in the details. You still enter the amount.")
                    }
                }
            }
            if let f = model.favorites.first(where: { fav in
                model.entry.isEmpty && MerchantName.normalize(fav.merchant ?? fav.title) == MerchantName.normalize(model.draft.merchant.isEmpty ? model.draft.title : model.draft.merchant)
                    && !model.draft.merchant.isEmpty
            }) {
                Button("Use last amount, \(CurrencyMath.format(f.lastAmountMinorUnits, currencyCode: f.currencyCode))") {
                    if f.currencyCode == model.draft.currencyCode { model.useAmount(f.lastAmountMinorUnits) }
                }
                .font(.subheadline)
                .frame(minHeight: 44)
            }
        }
    }

    private var detailsSection: some View {
        DisclosureGroup(isExpanded: $showDetails) {
            VStack(alignment: .leading, spacing: 12) {
                DatePicker("Date", selection: Binding(get: { model.draft.date }, set: { model.setDate($0) }), displayedComponents: .date)
                if model.draft.type == .income || model.draft.type == .expense {
                    Toggle(model.draft.type == .expense ? "Refund (reduces spending)" : "Reversal (reduces income)",
                           isOn: Binding(get: { model.draft.isRefund }, set: { model.setRefund($0) }))
                }
                TextField("Notes", text: Binding(get: { model.draft.notes }, set: { model.setNotes($0) }), axis: .vertical)
                    .lineLimit(2...4)
                    .focused($textFocused)
                Button { openFullEditor() } label: {
                    Label("Open Full Editor", systemImage: "square.and.pencil").frame(minHeight: 44)
                }
                Button { openScanner() } label: {
                    Label("Scan a Receipt Instead", systemImage: "doc.viewfinder").frame(minHeight: 44)
                }
                Button { showScreenshots = true } label: {
                    Label("Import a Payment Screenshot", systemImage: "rectangle.on.rectangle").frame(minHeight: 44)
                }
                Button { showVoice = true } label: {
                    Label("Speak Instead", systemImage: "mic").frame(minHeight: 44)
                }
                .accessibilityHint("Say or type what you paid. You review it before anything is saved.")
            }
            .padding(.top, 8)
        } label: {
            HStack {
                Text("More details").font(.headline)
                Spacer()
                Text(dateSummary).font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
        }
        .tint(Theme.brand)
    }

    private var dateSummary: String {
        Calendar.current.isDateInToday(model.draft.date) ? "Today" : model.draft.date.formatted(date: .abbreviated, time: .omitted)
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Repeat a recent one").font(.headline)
            ForEach(model.recent, id: \.id) { r in
                Button { model.applyRepeat(r) } label: {
                    HStack {
                        Image(systemName: "arrow.clockwise").foregroundStyle(Theme.brand).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.title).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                            Text(r.transactionDate.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(CurrencyMath.format(r.amountMinorUnits, currencyCode: r.currencyCode))
                            .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Copies the details as a new transaction dated today. Nothing is saved until you tap Save.")
            }
        }
    }

    // MARK: Keypad and Save

    private var bottomBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                if model.offersSaveToInbox {
                    Button { model.saveToInbox() } label: {
                        Label("Later", systemImage: "tray.and.arrow.down")
                            .font(.headline)
                            .frame(minHeight: 50)
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.bordered)
                    .disabled(!model.canSaveToInbox)
                    .accessibilityLabel("Finish later")
                    .accessibilityHint("Saves this to your Financial Inbox without recording it.")
                }
                // A plain style with its own fill: the system's disabled prominent button is a pale grey that reads as
                // no button at all, so before an amount it stays visibly the Save button and says what it needs.
                Button { model.save() } label: {
                    HStack {
                        if model.phase == .saving { ProgressView().tint(Theme.onBrand) }
                        Text(model.canSave || model.phase == .saving ? saveTitle : "Enter an Amount").font(.headline)
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .foregroundStyle(Theme.onBrand.opacity(model.canSave ? 1 : 0.85))
                    .background(Theme.brand.opacity(model.canSave ? 1 : 0.45),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!model.canSave)
                .accessibilityLabel(saveTitle)
                .accessibilityHint(model.canSave ? "" : "Enter an amount first.")
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(.bar)
    }

    private var saveTitle: String {
        switch model.draft.type {
        case .income: "Save Income"
        case .transfer: "Save Transfer"
        default: model.draft.isRefund ? "Save Refund" : "Save Expense"
        }
    }

    private func successPanel(_ r: TransactionRecord) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(Theme.income)
                .symbolEffect(.bounce, value: reduceMotion ? 0 : model.savedCount)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("Saved").font(.title2.weight(.semibold))
                Text("\(r.title), \(CurrencyMath.format(r.amountMinorUnits, currencyCode: r.currencyCode))")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .accessibilityElement(children: .combine)
            Button { model.addAnother() } label: {
                Text("Add Another").font(.headline).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(Theme.onBrand)
            }
            .buttonStyle(.borderedProminent).tint(Theme.brand)
            HStack(spacing: 12) {
                Button { model.undo { QuickCaptureLoader.isMatchedToStatement($0, context: app.persistence.context) } } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity, minHeight: 44)
                }
                Button { review(r) } label: {
                    Label("Review", systemImage: "pencil").frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .buttonStyle(.bordered)
            Button("Done") { dismiss() }
                .font(.headline)
                .frame(minHeight: 44)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.15).ignoresSafeArea())
        .transition(reduceMotion ? .opacity : .scale(scale: 0.95).combined(with: .opacity))
        .accessibilityAddTraits(.isModal)
    }

    nonisolated static func inboxSummary(_ d: InboxDraftRecord) -> String {
        guard let amount = d.amountMinorUnits else { return d.displayTitle }
        return "\(d.displayTitle), \(CurrencyMath.format(amount, currencyCode: d.currencyCode))"
    }

    /// Shown only after the draft was stored. It is not a transaction and isn't in any total.
    private func inboxPanel(_ d: InboxDraftRecord) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "tray.and.arrow.down.fill")
                .font(.system(size: 52))
                .foregroundStyle(Theme.brand)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text("Saved to Inbox").font(.title2.weight(.semibold))
                Text(Self.inboxSummary(d))
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Text("It isn't recorded or counted until you finish it.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .accessibilityElement(children: .combine)
            Button { model.addAnother() } label: {
                Text("Add Another").font(.headline).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(Theme.onBrand)
            }
            .buttonStyle(.borderedProminent).tint(Theme.brand)
            Button("Done") { dismiss() }
                .font(.headline)
                .frame(minHeight: 44)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.15).ignoresSafeArea())
        .transition(reduceMotion ? .opacity : .scale(scale: 0.95).combined(with: .opacity))
        .accessibilityAddTraits(.isModal)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .primaryAction) {
            Button { openFullEditor() } label: { Image(systemName: "square.and.pencil") }
                .accessibilityLabel("Open full editor")
                .disabled(!model.isEditing)
        }
        ToolbarItemGroup(placement: .keyboard) {
            Spacer()
            Button("Done") { textFocused = false; amountFocused = false }
        }
    }

    // MARK: Amount field

    private var decimalSeparator: String { Locale.current.decimalSeparator ?? "." }

    /// The symbol of the entry's currency in the current locale ("$", "€", "¥"), or its code.
    private var currencySymbol: String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.locale = .current
        f.currencyCode = model.draft.currencyCode
        return f.currencySymbol ?? model.draft.currencyCode
    }

    /// Applies typed text when it is an amount the currency allows; otherwise puts the last valid amount back,
    /// so a third decimal, a second point or an amount over the limit never appears in the field.
    private func applyAmountInput(_ typed: String) {
        let valid = model.setAmountInput(typed, decimalSeparator: decimalSeparator)
        let shown = model.entry.inputText(decimalSeparator: decimalSeparator)
        if !valid || shown != typed { amountInput = shown }
    }

    // MARK: Hand-offs

    private func openFullEditor() {
        // A captured payment must be confirmed in its Tally Tap review first (Phase 10); the editor would skip that.
        guard !model.isCapturedPayment else {
            model.errorMessage = InboxDraftError.paymentNotConfirmed.errorDescription
            return
        }
        app.pendingEditorRoute = .draft(model.draftForSaving)
        dismiss()
    }

    private func review(_ r: TransactionRecord) {
        app.pendingEditorRoute = .edit(r)
        dismiss()
    }

    private func openScanner() {
        app.selectedTab = .scan
        dismiss()
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
    }

    private func chip(_ title: String, systemImage: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .foregroundStyle(selected ? Theme.onBrand : Color.primary)
                .background(selected ? Theme.brand : Theme.surface, in: Capsule())
                .overlay { Capsule().strokeBorder(selected ? Color.clear : Theme.stitch) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// A small label marking a value TallySeam suggested rather than one the user picked.
struct SuggestedBadge: View {
    var text = "Suggested"
    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .foregroundStyle(Theme.brand)
            .background(Theme.brand.opacity(0.12), in: Capsule())
    }
}

