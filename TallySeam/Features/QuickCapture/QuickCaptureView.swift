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

    @State private var showDestinations = false
    @State private var showTrade = false
    @State private var showInternational = false
    @State private var showDescription = false
    @State private var showNote = false
    @State private var showPurposes = false
    @FocusState private var descriptionFocused: Bool
    @FocusState private var noteFocused: Bool

    /// The full editor, shown in this same sheet in place of the simple form, so nothing closes and reopens.
    @State private var fullEditor: TransactionEditorRoute?
    @State private var capture = FinancialInboxCapture()

    init(route: QuickCaptureRoute, currencyCode: String, app: AppContainer) {
        _model = State(initialValue: QuickCaptureModel(route: route, currencyCode: currencyCode, saver: app.transactions, drafts: app.inboxDrafts,
                                                       movements: app.movements, obligations: app.obligations))
    }

    var body: some View {
        ZStack {
            if let route = fullEditor {
                TransactionEditorView(route: route, onSimple: isReviewing ? nil : { returnToSimple($0) },
                                      onCancel: isReviewing ? { showEditor(nil) } : nil)
                    .transition(.opacity)
            } else {
                simpleForm.transition(.opacity)
            }
        }
        // What was typed is never lost to a stray swipe: Cancel and Finish Later are the ways out.
        .interactiveDismissDisabled(hasUnsavedInput)
    }

    /// Review after saving opens the saved transaction; closing it goes back to the saved screen.
    private var isReviewing: Bool { if case .edit = fullEditor { return true } else { return false } }

    private var hasUnsavedInput: Bool {
        fullEditor != nil || model.phase == .saving
            || (model.isEditing && (!model.entry.isEmpty || !model.draft.merchant.isEmpty || !model.draft.title.isEmpty || !model.draft.notes.isEmpty))
    }

    private var simpleForm: some View {
        NavigationStack {
            ScrollView {
                // The order follows how people think about a payment: what kind, how much, what for or where to,
                // from which account, who, and only then the optional extras.
                VStack(alignment: .leading, spacing: 18) {
                    if model.resumingDraft != nil && model.isEditing { draftBanner }
                    if model.pinnedDate != nil { dateBanner }
                    typePicker
                    amountHeader
                    if model.showsExpenseKinds { kindSection }
                    // Transfers read From, then To; expenses and income read Category, then the account.
                    if model.draft.type == .transfer {
                        if !model.needsHandOff { methodSection }
                        destinationSection
                        counterpartySection
                    } else {
                        // Who it was paid to comes right after what kind it is: it names a bill, brings up the
                        // suggestion and fills in the usual category.
                        counterpartySection
                        suggestionSection
                        obligationSection
                        if model.labels.category != nil { categorySection }
                        if !model.needsHandOff { methodSection }
                    }
                    if !model.needsHandOff && !model.obligation.recordsNoPayment { dateRow }
                    extrasSection
                    if !model.needsHandOff && model.obligation == .none { purposeSection }
                    activitySection
                    guidanceSection
                    hints
                    if !model.favorites.isEmpty && model.draft.type != .transfer && !model.activity.isAdvanced { favoritesSection }
                    detailsSection
                    if !model.recent.isEmpty && !model.activity.isAdvanced { recentSection }
                }
                .padding()
                .disabled(!model.isEditing)
                .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: model.activity)
                .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: model.expenseKind)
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
                if case .scheduled(let title, let kind) = model.phase { scheduledPanel(title, kind: kind) }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.phase)
            .sensoryFeedback(.success, trigger: model.savedCount)
            .sensoryFeedback(.success, trigger: model.inboxSavedCount)
            .alert("Can't Save", isPresented: errorBinding) {
                Button("OK", role: .cancel) {}
            } message: { Text(model.errorMessage ?? "") }
            .alert("Record Another Payment?", isPresented: $model.confirmDuplicateLoanPayment) {
                Button("Record Anyway") { model.saveConfirmingDuplicate() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("A payment of this amount on this day is already recorded for this loan. Record a second one only if you paid twice.")
            }
            .obligationDuplicateAlert($model.pendingDuplicate, onRecordAnyway: { model.saveAllowing($0) },
                                      onUseExisting: { model.payInstead($0) })
            .onChange(of: model.draft.type) {
                // Each type keeps its own description and note: show the fields only when the new type has some.
                showDescription = !model.draft.title.isEmpty
                showNote = !model.draft.notes.isEmpty
            }
            .task {
                load()
                amountInput = model.entry.inputText(decimalSeparator: decimalSeparator)
                showDescription = !model.draft.title.isEmpty
                showNote = !model.draft.notes.isEmpty
                // A new entry starts with the keyboard up, ready for the amount.
                if model.isEditing && model.entry.isEmpty { amountFocused = true }
            }
            .onChange(of: amountInput) { _, typed in applyAmountInput(typed) }
            // Favorites, "use last amount", a loan's currency or Add Another change the amount from outside the field.
            .onChange(of: model.entry) { _, entry in
                let shown = entry.inputText(decimalSeparator: decimalSeparator)
                if shown != amountInput { amountInput = shown }
            }
            .onChange(of: model.draft.date) { _, date in loadDayIfNeeded(date) }
            .sheet(isPresented: $showDestinations) { destinationPicker }
            .sheet(isPresented: $showTrade) {
                InvestmentTradeView(currencyCode: model.draft.currencyCode, date: model.draft.date) { dismiss() }
            }
            .sheet(isPresented: $showInternational) { RemittanceEditorView(preferredCurrency: model.baseCurrencyCode) }
            .screenshotImport(isPresented: $showScreenshots, currency: model.draft.currencyCode)
            .tallyVoice(isPresented: $showVoice, currency: model.draft.currencyCode, offersQuickAdd: false)
            .financialInboxCapture($capture, currency: model.draft.currencyCode, day: nil)
        }
    }

    // MARK: Loading

    private func load() {
        guard model.suggestions == nil else { return }
        do {
            model.load(try QuickCaptureLoader.load(context: app.persistence.context, carryingFor: model.carryLookupIds))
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

    /// What the expense is for. Regular is already chosen, so an everyday entry needs nothing here.
    private var kindSection: some View {
        let columns = [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 220 : 104), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(model.availableKinds) { kind in
                let selected = model.expenseKind == kind
                Button { model.chooseKind(kind) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: kind.symbol).font(.caption).accessibilityHidden(true)
                        Text(kind.title).font(.footnote.weight(.medium)).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(selected ? Theme.onBrand : Color.primary)
                    .background(selected ? Theme.brand : Theme.surface, in: Capsule())
                    .overlay { Capsule().strokeBorder(selected ? Color.clear : Theme.stitch) }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("quickAdd.kind.\(kind.rawValue)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Kind of expense")
    }

    /// The bill or subscription this creates or pays, and what saving it will do.
    @ViewBuilder
    private var obligationSection: some View {
        let kind: ObligationKind = model.expenseKind == .subscription ? .subscription : .bill
        if model.obligation != .none {
            VStack(alignment: .leading, spacing: 10) {
                ObligationFields(kind: kind, choice: Binding(get: { model.obligation }, set: { new in
                                     if case .create(let s) = new { model.updateSetup { $0 = s } }
                                 }),
                                 options: model.obligationChoices(kind), types: model.subscriptionTypes, draft: model.draft,
                                 onCreate: { model.createObligation(kind) }, onPay: { model.payObligation($0) })
                ObligationEffectView(issues: model.obligationIssues, effect: model.obligationEffect)
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    /// Offered from the merchant's name and the person's own bills. It does nothing until it is tapped.
    @ViewBuilder
    private var suggestionSection: some View {
        if let s = model.obligationSuggestion {
            HStack(spacing: 8) {
                Button { model.acceptSuggestion() } label: {
                    Label(s.prompt, systemImage: "sparkles")
                        .font(.subheadline)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("quickAdd.suggestion")
                Button { model.dismissSuggestion() } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss suggestion")
            }
            .padding(.leading, 12)
            .background(Theme.brand.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var dateRow: some View {
        DatePicker("Date", selection: Binding(get: { model.draft.date }, set: { model.setDate($0) }), displayedComponents: .date)
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
            .accessibilityIdentifier("quickAdd.date")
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
        .accessibilityIdentifier("quickAdd.type")
    }

    /// The amount with its currency's symbol. The currency comes from Settings (or from the record being repeated,
    /// finished or paid) and isn't chosen here; the full editor keeps the currency picker for the rare exception.
    /// Large while the amount is short; steps down for long amounts so it stays on one line.
    private var amountFont: Font {
        let size: CGFloat = amountInput.count <= 8 ? 52 : (amountInput.count <= 11 ? 42 : 34)
        return .system(size: size, weight: .semibold, design: .rounded).monospacedDigit()
    }

    private var amountHeader: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(currencySymbol)
                    .font(amountFont)
                    .foregroundStyle(model.entry.isEmpty ? Color.secondary : Color.primary)
                    .accessibilityHidden(true)
                // The font is set on the field itself: a scale factor on the row shrank typed digits to 40%.
                TextField("0", text: $amountInput)
                    .font(amountFont)
                    .keyboardType(model.entry.allowsDecimalPoint ? .decimalPad : .numberPad)
                    .focused($amountFocused)
                    .fixedSize()
                    .accessibilityLabel("Amount in \(model.draft.currencyCode)")
                    .accessibilityValue(model.entry.accessibilityValue())
                    .accessibilityIdentifier("quickAdd.amount")
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { amountFocused = true }
            if showsCurrencyCode {
                Text(model.draft.currencyCode)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            if let notice = model.currencyNotice {
                Label(notice, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
            }
            if let loan = model.selectedLoan, let usual = loan.paymentMinorUnits, model.entry.isEmpty {
                Button("Use usual payment, \(CurrencyMath.format(usual, currencyCode: loan.currencyCode))") { model.useLoanPayment() }
                    .font(.subheadline)
                    .frame(minHeight: 44)
            }
        }
        .padding(.vertical, 6)
    }

    /// The code is shown when the symbol alone could be ambiguous ("$" is several currencies) or isn't the usual one.
    private var showsCurrencyCode: Bool {
        currencySymbol == model.draft.currencyCode ? false
            : (model.draft.currencyCode != model.baseCurrencyCode || currencySymbol.count == 1 && "$¥£".contains(currencySymbol))
    }

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.labels.category ?? "Category").font(.headline)
                if model.provenance.categorySuggested { SuggestedBadge() }
                Spacer()
                Button { showAllCategories = true } label: { AllLinkLabel() }
                    .accessibilityLabel("All categories")
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 160 : 88), spacing: 8)], spacing: 8) {
                ForEach(model.categoryShortcuts()) { c in
                    let selected = model.draft.categoryId == c.id
                    Button { model.selectCategory(selected ? nil : c.id) } label: {
                        // The symbol carries the category's colour; the name is in the label colour, because yellow,
                        // orange, green, mint and cyan text on white is far below 4.5:1.
                        VStack(spacing: 4) {
                            Image(systemName: c.symbol).font(.title3).accessibilityHidden(true)
                                .foregroundStyle(selected ? Theme.onBrand : Theme.color(c.colorIdentifier))
                            Text(c.name).font(.caption.weight(.medium)).lineLimit(2).multilineTextAlignment(.center)
                                .foregroundStyle(selected ? Theme.onBrand : Color.primary)
                        }
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .padding(4)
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
                .navigationTitle(model.labels.category ?? "Category")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { showAllCategories = false } } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    /// The account the money left or arrived in, most recently used first.
    private var methodSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(model.labels.source).font(.headline)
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
                .accessibilityLabel(model.labels.source)
            }
        }
    }

    /// Transfer: where the money went, chosen from the person's own records, grouped.
    private var destinationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.labels.destination ?? "To").font(.headline)
            Button { showDestinations = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: destinationSymbol).font(.title3).foregroundStyle(Theme.brand).frame(width: 28).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.destinationTitle(model.destination) ?? "Choose where the money went")
                            .font(.body.weight(model.destination == nil ? .regular : .semibold))
                            .foregroundStyle(model.destination == nil ? Color.secondary : Color.primary)
                        if let p = model.effectivePurpose {
                            Text(p.title).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .padding(12)
                .frame(minHeight: 52)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.stitch) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(model.labels.destination ?? "To"), \(model.destinationTitle(model.destination) ?? "not chosen")")
            .accessibilityHint("Shows your accounts, cards, loans, investments and other destinations.")
            .accessibilityIdentifier("quickAdd.destination")
        }
    }

    private var destinationSymbol: String {
        for (_, options) in model.destinationGroups {
            if let o = options.first(where: { $0.destination == model.destination }) { return o.symbol }
        }
        return "arrow.right.circle"
    }

    private var destinationPicker: some View {
        NavigationStack {
            List {
                ForEach(model.destinationGroups, id: \.group) { entry in
                    Section(entry.group.title) {
                        ForEach(entry.options) { o in
                            Button {
                                model.chooseDestination(o.destination)
                                showDestinations = false
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: o.symbol).foregroundStyle(Theme.brand).frame(width: 26).accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(o.title).foregroundStyle(.primary)
                                        if let sub = o.subtitle { Text(sub).font(.caption).foregroundStyle(.secondary) }
                                    }
                                    Spacer()
                                    if model.destination == o.destination { Image(systemName: "checkmark").foregroundStyle(Theme.brand) }
                                }
                                .frame(minHeight: 44)
                            }
                            .accessibilityAddTraits(model.destination == o.destination ? .isSelected : [])
                        }
                    }
                }
            }
            .navigationTitle("Where did it go?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { showDestinations = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    /// Merchant for an expense, "Received from" for income, "Person" for a personal payment. Hidden for a transfer
    /// between the person's own accounts, where nobody else is involved.
    @ViewBuilder
    private var counterpartySection: some View {
        if let label = model.labels.counterparty {
            let isPerson = label == "Person" || model.activity.isPersonalPayment
            VStack(alignment: .leading, spacing: 8) {
                Text(label).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                TextField(model.labels.counterpartyPlaceholder,
                          text: isPerson ? Binding(get: { model.personName }, set: { model.setPersonName($0) })
                                         : Binding(get: { model.draft.merchant }, set: { model.setMerchant($0) }))
                    .textInputAutocapitalization(.words)
                    .textContentType(isPerson ? .name : .organizationName)
                    .submitLabel(.done)
                    .focused($textFocused)
                    .padding(12)
                    .frame(minHeight: 44)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityLabel(label)
                    .accessibilityIdentifier("quickAdd.counterparty")
                let names = textFocused && !isPerson ? model.merchantSuggestions() : []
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
    }

    /// "+ Description" and "+ Note": optional, and out of the way until wanted.
    private var extrasSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !showDescription || !showNote {
                HStack(spacing: 8) {
                    if !showDescription {
                        extraButton("Description", systemImage: "text.alignleft", id: "quickAdd.addDescription") {
                            showDescription = true
                            descriptionFocused = true
                        }
                    }
                    if !showNote {
                        extraButton("Note", systemImage: "note.text", id: "quickAdd.addNote") {
                            showNote = true
                            noteFocused = true
                        }
                    }
                }
            }
            if showDescription {
                extraField("Description", prompt: "What it was for (optional)", systemImage: "text.alignleft",
                           text: Binding(get: { model.draft.title }, set: { model.setDescription($0) }), focus: $descriptionFocused) {
                    model.setDescription("")
                    showDescription = false
                }
            }
            if showNote {
                extraField("Note", prompt: "Add a note (optional)", systemImage: "note.text",
                           text: Binding(get: { model.draft.notes }, set: { model.setNotes($0) }), focus: $noteFocused, multiline: true) {
                    model.setNotes("")
                    showNote = false
                }
            }
        }
    }

    private func extraButton(_ title: String, systemImage: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { action() }
        } label: {
            Label("+ \(title)", systemImage: systemImage)
                .labelStyle(.titleAndIcon)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(Theme.brand.opacity(0.10), in: Capsule())
                .foregroundStyle(Theme.brand)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add \(title.lowercased())")
        .accessibilityIdentifier(id)
    }

    private func extraField(_ title: String, prompt: String, systemImage: String, text: Binding<String>, focus: FocusState<Bool>.Binding,
                            multiline: Bool = false, remove: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage).foregroundStyle(.secondary).frame(width: 22).padding(.top, 12).accessibilityHidden(true)
            TextField(prompt, text: text, axis: multiline ? .vertical : .horizontal)
                .lineLimit(multiline ? 1...4 : 1...1)
                .focused(focus)
                .padding(.vertical, 12)
                .accessibilityLabel(title)
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(title.lowercased())")
        }
        .padding(.horizontal, 8)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// What the money was for, when it isn't ordinary. Collapsed for an expense or income, so an everyday entry
    /// stays short; shown for a transfer, where the destination suggests one.
    @ViewBuilder
    private var purposeSection: some View {
        let choices = model.purposeChoices
        if !choices.isEmpty && !(model.draft.type == .transfer && choices.count < 2) {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { showPurposes.toggle() }
                } label: {
                    HStack {
                        Text(purposeTitle).font(.subheadline.weight(.semibold))
                        if model.draft.type == .transfer, model.chosenPurpose == nil, model.destination != nil { SuggestedBadge() }
                        Spacer()
                        Text(purposeSummary).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                        Image(systemName: showPurposes ? "chevron.up" : "chevron.down").font(.footnote).foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(purposeTitle), \(purposeSummary)")
                .accessibilityIdentifier("quickAdd.purpose")
                if showPurposes {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 260 : 150), spacing: 8)],
                              alignment: .leading, spacing: 8) {
                        ForEach(choices) { p in
                            chip(MovementPurposes.chipTitle(p, type: model.draft.type), systemImage: p.symbol, selected: isSelected(p)) {
                                model.choosePurpose(p)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    Text("Zelle, Venmo or PayPal only say how money moved. You choose what it was for.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var purposeTitle: String {
        switch model.draft.type {
        case .transfer: "Purpose"
        case .expense: "Another purpose"
        default: "What was it for?"
        }
    }

    private func isSelected(_ p: TransactionPurpose) -> Bool {
        if let e = model.effectivePurpose { return e == p }
        return p == .expense || p == .income
    }

    private var purposeSummary: String {
        guard let p = model.effectivePurpose else { return model.draft.type == .income ? "Ordinary income" : "Ordinary expense" }
        return MovementPurposes.chipTitle(p, type: model.draft.type)
    }

    /// The fields an advanced activity needs: a loan's breakdown, the person's debt, the expense a reimbursement pays
    /// back, or the form an international transfer or trade continues in.
    @ViewBuilder
    private var activitySection: some View {
        switch model.activity {
        case .loanPayment:
            loanSection
        case .personal(let p):
            personalSection(p)
        case .international:
            handOffCard("International transfer", systemImage: "globe",
                        text: "Transfers abroad keep the amount sent and the amount received, each in its own currency, with any fee. Nothing is converted for you.",
                        button: "Continue to International Transfer") { showInternational = true }
        case .investmentTrade:
            handOffCard("Buy or sell an investment", systemImage: "chart.bar.xaxis",
                        text: "A purchase with money already in your investment account changes your holding only. The cash was counted when you moved it in, so it isn't counted again.",
                        button: "Continue to Trade") { showTrade = true }
        default:
            EmptyView()
        }
    }

    private var loanSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Payment", selection: Binding(get: { model.loanPaymentKind }, set: { model.setLoanPaymentKind($0) })) {
                Text(LoanPaymentKind.regular.title).tag(LoanPaymentKind.regular)
                Text(LoanPaymentKind.extra.title).tag(LoanPaymentKind.extra)
            }
            .pickerStyle(.segmented)
            Text("Payment breakdown").font(.subheadline.weight(.semibold))
            Toggle("I'll add the breakdown later", isOn: Binding(get: { model.addsBreakdownLater }, set: { model.setBreakdownLater($0) }))
                .tint(Theme.brand)
                .accessibilityIdentifier("quickAdd.breakdownLater")
            if model.addsBreakdownLater {
                Text("The cash you paid is recorded now. What you owe changes only once you add the principal and interest from your statement.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                VStack(spacing: 8) {
                    breakdownField("Principal", $model.allocationText.principal, id: "allocation.principal")
                    breakdownField("Interest", $model.allocationText.interest, id: "allocation.interest")
                    breakdownField("Fees", $model.allocationText.fees, id: "allocation.fees")
                    if model.selectedLoan?.kind.hasEscrow == true {
                        breakdownField("Escrow", $model.allocationText.escrow, id: "allocation.escrow")
                        breakdownField("Insurance", $model.allocationText.insurance, id: "allocation.insurance")
                    }
                    breakdownField("Other charges", $model.allocationText.other, id: "allocation.other")
                }
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func breakdownField(_ title: String, _ value: Binding<String>, id: String) -> some View {
        LabeledContent(title) {
            TextField("0", text: value).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                .accessibilityLabel(title)
                .accessibilityIdentifier(id)
        }
        .frame(minHeight: 44)
    }

    @ViewBuilder
    private func personalSection(_ p: TransactionPurpose) -> some View {
        let debts = model.debtChoices
        if !debts.isEmpty || p == .reimbursement {
            VStack(alignment: .leading, spacing: 8) {
                Text(p == .reimbursement ? "Expense it pays back" : (model.labels.detail ?? "Related debt or receivable"))
                    .font(.subheadline.weight(.semibold))
                if p == .reimbursement {
                    Picker("Expense", selection: Binding(get: { model.linkedExpenseId }, set: { model.selectLinkedExpense($0) })) {
                        Text("Not linked").tag(UUID?.none)
                        ForEach(model.reimbursableExpenses) { e in
                            Text("\(e.title), \(CurrencyMath.format(e.amountMinorUnits, currencyCode: e.currencyCode)), \(e.date.formatted(date: .abbreviated, time: .omitted))")
                                .tag(UUID?.some(e.id))
                        }
                    }
                    .frame(minHeight: 44)
                } else {
                    Picker("Record", selection: Binding(get: { model.debtId }, set: { model.selectDebt($0) })) {
                        if p == .moneyLent || p == .moneyBorrowed { Text("New record for this person").tag(UUID?.none) }
                        else { Text("Choose").tag(UUID?.none) }
                        ForEach(debts) { d in
                            Text("\(d.counterparty), \(CurrencyMath.format(d.remainingMinorUnits, currencyCode: d.currencyCode)) \(d.direction.balanceTitle.lowercased())")
                                .tag(UUID?.some(d.id))
                        }
                    }
                    .frame(minHeight: 44)
                }
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func handOffCard(_ title: String, systemImage: String, text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(.secondary)
            Button(action: action) {
                Text(button).font(.headline).frame(maxWidth: .infinity, minHeight: 48).foregroundStyle(Theme.onBrand)
            }
            .buttonStyle(.borderedProminent).tint(Theme.brand)
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// Inline guidance for what's still missing, and a short preview of what saving will do. Both appear only when
    /// the entry needs them, so an ordinary expense shows neither.
    @ViewBuilder
    private var guidanceSection: some View {
        let issues = model.entry.isEmpty ? model.issues.filter { $0.field != .breakdown } : model.issues
        if !issues.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(issues) { issue in
                    Label(issue.message, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(Theme.warning)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("quickAdd.guidance")
        }
        let impact = model.impact
        if !impact.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("What this does").font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                ForEach(impact) { line in
                    HStack(alignment: .firstTextBaseline) {
                        Text(line.label).font(.subheadline)
                        Spacer(minLength: 8)
                        if let amount = line.amountMinorUnits {
                            Text(CurrencyMath.format(amount, currencyCode: model.draft.currencyCode)).font(.subheadline.monospacedDigit().weight(.semibold))
                        } else if let detail = line.detail {
                            Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(12)
            .background(Theme.brand.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityIdentifier("quickAdd.impact")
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
        let duplicates = model.obligation.recordsNoPayment ? [] : model.possibleDuplicates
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
                if model.draft.type == .income || model.draft.type == .expense {
                    Toggle(model.draft.type == .expense ? "Refund (reduces spending)" : "Reversal (reduces income)",
                           isOn: Binding(get: { model.draft.isRefund }, set: { model.setRefund($0) }))
                }
                Button { openFullEditor() } label: {
                    Label("Open Full Editor", systemImage: "square.and.pencil").frame(minHeight: 44)
                }
                ReceiptCaptureMenu(capture: $capture) {
                    Label("Scan a Receipt Instead", systemImage: "doc.viewfinder").frame(minHeight: 44)
                }
                .disabled(capture.isProcessing)
                .accessibilityHint("Opens the receipt for review. What you typed here stays.")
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
            Text("More details").font(.headline).frame(minHeight: 44)
        }
        .tint(Theme.brand)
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

    private var keyboardShown: Bool { amountFocused || textFocused || descriptionFocused || noteFocused }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                // Closes the keyboard (the number pad has no return key). It sits in this bar rather than above the
                // keyboard: on iOS 26 a keyboard toolbar button floats over the Save button.
                if keyboardShown {
                    Button { textFocused = false; amountFocused = false; descriptionFocused = false; noteFocused = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.headline)
                            .frame(minWidth: 50, minHeight: 50)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Done")
                    .accessibilityHint("Hides the keyboard.")
                    .accessibilityIdentifier("quickAdd.keyboardDone")
                }
                if model.offersSaveToInbox {
                    Button { model.saveToInbox() } label: {
                        Group {
                            if dynamicTypeSize.isAccessibilitySize {
                                Image(systemName: "tray.and.arrow.down")
                            } else {
                                Label("Later", systemImage: "tray.and.arrow.down")
                            }
                        }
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
                        Text(model.canSave || model.phase == .saving ? saveTitle : disabledSaveTitle).font(.headline)
                            .lineLimit(2).minimumScaleFactor(0.5).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    // Disabled: teal text on a pale teal tint (above 4.5:1 in both modes). The earlier white text on a
                    // half-transparent teal was about 2:1, so "Enter an Amount" was hard to read.
                    .foregroundStyle(model.canSave || model.phase == .saving ? Theme.onBrand : Theme.brandText)
                    .background(model.canSave || model.phase == .saving ? Theme.brand : Theme.brand.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!model.canSave)
                // The visible words come first, so VoiceOver and Voice Control use what the button shows.
                .accessibilityLabel(model.canSave || model.phase == .saving ? saveTitle : "\(disabledSaveTitle), \(saveTitle)")
                .accessibilityHint(model.canSave ? "" : (model.issues.first?.message ?? model.obligationIssues.first?.errorDescription ?? "Enter an amount first."))
                .accessibilityIdentifier("quickAdd.save")
            }
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(.bar)
        // The bar sits above the keyboard: past this size it would leave no room for the form.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var saveTitle: String {
        if model.obligation != .none { return model.composition.saveTitle }
        switch model.activity {
        case .loanPayment: return "Save Loan Payment"
        case .cardRepayment: return "Save Card Payment"
        case .personal, .purposed: return model.draft.type == .income ? "Save Income" : "Save Payment"
        default: return model.composition.saveTitle
        }
    }

    /// Says what the button still needs, so a disabled Save is never a mystery.
    private var disabledSaveTitle: String {
        if model.needsHandOff { return "Continue Above" }
        if model.entry.minorUnits ?? 0 <= 0 && !model.needsNoAmount { return "Enter an Amount" }
        if case .missingName? = model.obligationIssues.first { return "Enter a Name" }
        switch model.issues.first?.field {
        case .destination: return model.selectedLoan == nil && model.activity == .loanPayment ? "Choose a Loan" : "Choose Where It Went"
        case .person: return "Enter a Name"
        case .debt: return "Choose a Record"
        case .breakdown: return "Check the Breakdown"
        case .currency: return "Check the Currency"
        default: return saveTitle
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
                if let o = model.lastObligation {
                    Text(o.summary(now: .now, calendar: .current)).font(.subheadline).multilineTextAlignment(.center)
                }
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

    /// A bill or subscription was set up without a payment, so it says so instead of "Saved".
    private func scheduledPanel(_ title: String, kind: ObligationKind) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "calendar.badge.checkmark")
                .font(.system(size: 52))
                .foregroundStyle(Theme.brand)
                .accessibilityHidden(true)
            VStack(spacing: 4) {
                Text(kind == .bill ? "Bill Scheduled" : "Subscription Saved").font(.title2.weight(.semibold))
                Text(title).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let o = model.lastObligation {
                    Text(o.summary(now: .now, calendar: .current)).font(.subheadline).multilineTextAlignment(.center)
                }
            }
            .accessibilityElement(children: .combine)
            Button { dismiss() } label: {
                Text("Done").font(.headline).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(Theme.onBrand)
            }
            .buttonStyle(.borderedProminent).tint(Theme.brand)
            HStack(spacing: 12) {
                Button { model.undo { _ in false } } label: {
                    Label("Undo", systemImage: "arrow.uturn.backward").frame(maxWidth: .infinity, minHeight: 44)
                }
                Button { model.addAnother() } label: {
                    Label("Add Another", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .buttonStyle(.bordered)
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
        showEditor(.composed(model.composition))
    }

    /// Back from the full editor with everything typed there.
    private func returnToSimple(_ c: TransactionComposition) {
        model.adopt(c)
        showEditor(nil)
    }

    private func showEditor(_ route: TransactionEditorRoute?) {
        textFocused = false; amountFocused = false; descriptionFocused = false; noteFocused = false
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { fullEditor = route }
    }

    private func review(_ r: TransactionRecord) { showEditor(.edit(r)) }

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

