import SwiftUI
import SwiftData

/// What the editor sheet is doing. Duplicates open as a new, unsaved draft; nothing is saved until the user taps Save.
enum TransactionEditorRoute: Identifiable {
    case new(currencyCode: String)
    case edit(TransactionRecord)
    case duplicate(TransactionRecord)
    /// A new transaction started in Quick Capture and continued in the full editor.
    case draft(TransactionDraft)
    /// A Quick Add entry continued in the full editor with what it was for (a loan payment, money lent, a purpose).
    case continued(TransactionDraft, CarriedPurpose)
    /// A Quick Add entry shown in the full editor in the same sheet, whole: its purpose, its bill and the inbox draft it finishes.
    case composed(TransactionComposition)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let r): "edit-\(r.id)"
        case .duplicate(let r): "dup-\(r.id)"
        case .draft: "draft"
        case .continued: "continued"
        case .composed(let c): "composed-\(c.entryId)"
        }
    }
    var title: String {
        switch self {
        case .new: "New Transaction"
        case .edit: "Edit Transaction"
        case .duplicate: "Duplicate"
        case .draft, .continued, .composed: "New Transaction"
        }
    }
    var draft: TransactionDraft {
        switch self {
        case .new(let code): return TransactionDraft(currencyCode: code)
        case .edit(let r): return TransactionDraft(editing: r)
        case .duplicate(let r): return TransactionDraft.duplicating(r)
        case .draft(let d): return d
        case .composed(let c): return c.draft
        case .continued(let d, let c):
            // A loan payment is money paid out: Quick Add keeps it as a transfer to the loan, the editor as an expense.
            if let type = c.requiredType, d.type != type {
                var e = d
                e.type = type
                e.transferDestinationPaymentMethodId = nil
                e.categoryId = nil
                return e
            }
            return d
        }
    }
}

struct TransactionEditorView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]

    @Query(sort: \SubscriptionType.displayOrder) private var subscriptionTypes: [SubscriptionType]
    @Query(sort: \LoanAccount.createdAt) private var loans: [LoanAccount]

    @State private var draft: TransactionDraft
    /// The bill or subscription this entry creates or pays.
    @State private var obligation: ObligationChoice = .none
    @State private var obligationOptions: [ObligationOption] = []
    @State private var pendingDuplicate: ObligationDuplicate?
    @State private var answers = ObligationAnswers()
    /// The bill whose values filled the form in, so choosing another one replaces them.
    @State private var filledFrom: ObligationOption?
    @State private var entryId = UUID()
    @State private var inboxDraftId: UUID?
    @State private var errorMessage: String?
    /// Set once the store saved: a second tap on Save while the sheet closes never inserts the transaction twice.
    @State private var didSave = false
    /// Set when the loan already has a payment of this amount on this day: the person decides.
    @State private var confirmDuplicate = false
    /// The currency the record had when the editor opened (editing only).
    private let originalCurrency: String?
    @State private var addingMethodFor: MethodSlot?
    @FocusState private var amountFocused: Bool
    private let navigationTitle: String

    /// What the transaction is for, carried from Quick Add or from the transaction being duplicated. Saved with it.
    @State private var carried: CarriedPurpose?
    private let duplicatedFrom: UUID?

    /// Set when Quick Add shows this editor in its own sheet: gives the entry back to the simple form.
    private let onSimple: ((TransactionComposition) -> Void)?
    /// Closes the editor without closing the sheet it is shown in. nil dismisses the sheet.
    private let onCancel: (() -> Void)?
    /// The draft as it opened, to know whether something would be lost.
    private let original: TransactionDraft

    init(route: TransactionEditorRoute, onSimple: ((TransactionComposition) -> Void)? = nil, onCancel: (() -> Void)? = nil) {
        self.onSimple = onSimple
        self.onCancel = onCancel
        original = route.draft
        _draft = State(initialValue: route.draft)
        if case .composed(let c) = route {
            _carried = State(initialValue: c.carried)
            _obligation = State(initialValue: c.obligation)
            _entryId = State(initialValue: c.entryId)
            _inboxDraftId = State(initialValue: c.inboxDraftId)
        }
        if case .continued(_, let c) = route { _carried = State(initialValue: c) }
        if case .duplicate(let r) = route { duplicatedFrom = r.id } else { duplicatedFrom = nil }
        navigationTitle = route.title
        if case .edit(let r) = route { originalCurrency = r.currencyCode } else { originalCurrency = nil }
    }

    private var categoryKinds: [UUID: CategoryKind] {
        Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.kind) })
    }
    private var applicableCategories: [SpendingCategory] {
        guard let kind = draft.type.categoryKind else { return [] }
        return categories.filter { $0.kind == kind }
    }
    /// Active methods, plus any inactive one already selected (so editing old records doesn't lose it).
    private var selectableMethods: [PaymentMethod] {
        methods.filter { $0.isActive || $0.id == draft.paymentMethodId || $0.id == draft.transferDestinationPaymentMethodId }
    }
    private var showRepaymentWarning: Bool {
        let name = draft.categoryId.flatMap { id in categories.first { $0.id == id }?.name }
        return CreditCardRepaymentDetector.shouldWarn(type: draft.type, title: draft.title, merchant: draft.merchant, categoryName: name)
    }
    private var isRepaymentTransfer: Bool {
        let dest = draft.transferDestinationPaymentMethodId.flatMap { id in methods.first { $0.id == id }?.type }
        return CreditCardRepaymentDetector.isRepaymentTransfer(type: draft.type, destinationType: dest)
    }

    var body: some View {
        NavigationStack {
            form
                .brandScreen()
                .navigationTitle(navigationTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbarContent }
                .safeAreaInset(edge: .bottom) { saveBar }
                .scrollDismissesKeyboard(.interactively)
                .interactiveDismissDisabled(draft != original || obligation != .none)
                .onChange(of: draft.type) { _, newType in typeChanged(to: newType) }
                .onChange(of: draft.isRefund) { _, on in if on { obligation = .none } }
                .obligationDuplicateAlert($pendingDuplicate, onRecordAnyway: recordAnyway, onUseExisting: payDuplicate)
                .alert("Can't Save", isPresented: errorBinding) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text(errorMessage ?? "")
                }
                .alert("Record Another Payment?", isPresented: $confirmDuplicate) {
                    Button("Record Anyway") { save(allowsSameDayDuplicate: true) }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("A payment of this amount on this day is already recorded for this loan. Record a second one only if you paid twice.")
                }
                .onAppear {
                    if draft.editingId == nil { obligationOptions = (try? app.obligations.options()) ?? [] }
                    if draft.editingId == nil && draft.amountText.isEmpty { amountFocused = true }
                    applyLastUsedMethod()
                    loadDuplicatedPurpose()
                }
                .sheet(item: $addingMethodFor) { slot in
                    PaymentMethodEditorView(route: .new) { id in
                        switch slot {
                        case .source: draft.paymentMethodId = id
                        case .destination: draft.transferDestinationPaymentMethodId = id
                        }
                    }
                }
        }
    }

    private var form: some View {
        Form {
            typeSection
            amountSection
            if showsKinds { kindSection }
            if obligation != .none { obligationSection }
            if showRepaymentWarning { repaymentWarningSection }
            detailsSection
            if draft.type.categoryKind != nil { categorySection }
            paymentSection
            notesSection
            if let carried, kind == nil { purposeSection(carried) }
        }
    }

    // MARK: What an expense is for

    /// Offered for a new expense. What a recorded transaction was for is changed on its own screen.
    private var showsKinds: Bool { draft.editingId == nil && draft.type == .expense && !draft.isRefund }

    /// nil when it has another purpose, shown under What It Was.
    private var kind: ExpenseKind? {
        switch obligation {
        case .create(let s): return s.kind == .bill ? .bill : .subscription
        case .payExisting(let id): return obligationOptions.first { $0.id == id }?.kind == .subscription ? .subscription : .bill
        case .none: break
        }
        switch carried?.purpose {
        case nil: return .regular
        case .loanPayment?: return .loanPayment
        case .moneyLent? where carried?.personalDebtId == nil: return .moneyLent
        default: return nil
        }
    }

    private var openLoans: [LoanRecord] { loans.map(\.record).filter { $0.status.isOpen && $0.currencyCode == draft.currencyCode } }

    private var kindSection: some View {
        Section {
            Picker("Kind", selection: Binding(get: { kind }, set: { if let k = $0 { choose(k) } })) {
                if kind == nil { Text(carried?.purpose.title ?? "Other").tag(ExpenseKind?.none) }
                ForEach(ExpenseKind.allCases) { k in Label(k.title, systemImage: k.symbol).tag(ExpenseKind?.some(k)) }
            }
            .accessibilityIdentifier("editor.kind")
            if carried?.purpose == .loanPayment {
                Picker("Loan", selection: Binding(get: { carried?.loanId }, set: { carried = CarriedPurpose(purpose: .loanPayment, loanId: $0, loanPaymentKind: .regular) })) {
                    Text("Choose").tag(UUID?.none)
                    ForEach(openLoans, id: \.id) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                if openLoans.isEmpty {
                    Text("You have no open loans in \(draft.currencyCode). Add one under Loans & Debts first.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if kind == .moneyLent {
                LabeledContent("Person") {
                    TextField("Name", text: Binding(get: { carried?.counterparty ?? "" }, set: { carried?.counterparty = $0 }))
                        .multilineTextAlignment(.trailing)
                        .textContentType(.name)
                        .accessibilityLabel("Person")
                }
            }
        } footer: {
            switch kind {
            case .loanPayment?: Text("Counted as paying the loan. Add the principal and interest later from the loan.")
            case .moneyLent?: Text("Tracked as money owed to you, not as spending.")
            default: EmptyView()
            }
        }
    }

    private var obligationSection: some View {
        let kind: ObligationKind = self.kind == .subscription ? .subscription : .bill
        return Section {
            ObligationFields(kind: kind, choice: $obligation,
                             options: ObligationAdvisor.ranked(obligationOptions, kind: kind, merchant: draft.merchant, currencyCode: draft.currencyCode),
                             types: subscriptionTypes.map { SubscriptionTypeOption(id: $0.id, name: $0.name, symbol: $0.symbol) },
                             draft: draft, onCreate: { create(kind) }, onPay: pay)
            ObligationEffectView(issues: obligationIssues,
                                 effect: ObligationText.effect(of: obligation, draft: draft, options: obligationOptions, now: .now, calendar: .current))
        } header: { Text(kind.title) }
    }

    private var obligationIssues: [ObligationIssue] {
        ObligationRules.issues(obligation, draft: draft, options: obligationOptions, now: .now, calendar: .current)
    }

    private func choose(_ k: ExpenseKind) {
        guard k != kind else { return }
        withAnimation {
            let wasSubscription = kind == .subscription
            obligation = .none
            carried = nil
            if wasSubscription, draft.categoryId.map(subscriptionCategoryIds.contains) == true { draft.categoryId = nil }
            switch k {
            case .regular: break
            case .bill: create(.bill)
            case .subscription: create(.subscription)
            case .loanPayment:
                carried = CarriedPurpose(purpose: .loanPayment, loanId: openLoans.count == 1 ? openLoans[0].id : nil, loanPaymentKind: .regular)
                draft.categoryId = nil
            case .cardPayment: convertToTransfer()
            case .moneyLent: carried = CarriedPurpose(purpose: .moneyLent, counterparty: "", debtDirection: .lent)
            }
        }
    }

    private var subscriptionCategoryIds: Set<UUID> {
        Set(categories.filter { SubscriptionMath.isSubscriptionCategory(name: $0.name, symbol: $0.symbol, kind: $0.kind) }.map(\.id))
    }

    private func create(_ k: ObligationKind) {
        if let filledFrom { draft.clearValues(filledFrom: filledFrom) }
        filledFrom = nil
        var setup = ObligationSetup(kind: k)
        if k == .subscription {
            if let id = categories.first(where: { subscriptionCategoryIds.contains($0.id) })?.id { draft.categoryId = id }
            let name = SubscriptionMath.suggestedTypeName(for: setup.resolvedName(for: draft))
            setup.typeId = name.flatMap { n in subscriptionTypes.first { $0.name == n }?.id }
        } else if draft.categoryId.map(subscriptionCategoryIds.contains) == true {
            draft.categoryId = nil
        }
        obligation = .create(setup)
    }

    /// Blank fields are filled from the bill; what was typed stays.
    private func pay(_ id: UUID) {
        guard let o = obligationOptions.first(where: { $0.id == id }) else { return }
        if let filledFrom { draft.clearValues(filledFrom: filledFrom) }
        filledFrom = o
        obligation = .payExisting(id)
        if draft.amountText.isEmpty, o.currencyCode == draft.currencyCode, let expected = o.expectedAmountMinorUnits {
            draft.amountText = TransactionDraft.editableAmount(expected, currencyCode: o.currencyCode)
        }
        if draft.merchant.isEmpty { draft.merchant = o.title }
        if draft.categoryId == nil { draft.categoryId = o.categoryId }
        if draft.paymentMethodId == nil { draft.paymentMethodId = o.paymentMethodId }
    }

    private func payDuplicate(_ d: ObligationDuplicate) {
        guard case .nameAlreadyUsed(let id, _, _) = d else { return }
        pendingDuplicate = nil
        pay(id)
    }

    private func recordAnyway(_ d: ObligationDuplicate) {
        pendingDuplicate = nil
        answers.allow(d.check, draft: draft, choice: obligation)
        save()
    }

    // MARK: Sections

    private var typeSection: some View {
        Section {
            Picker("Type", selection: $draft.type) {
                // Same order as Quick Add (Expense, Income, Transfer), with Adjustment last.
                ForEach([TransactionType.expense, .income, .transfer, .adjustment]) { type in
                    Text(type.displayName).tag(type)
                }
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }

    private var amountSection: some View {
        Section {
            HStack {
                TextField("0.00", text: $draft.amountText)
                    .keyboardType(.decimalPad)
                    .font(.largeTitle.weight(.semibold).monospacedDigit())
                    .focused($amountFocused)
                    .accessibilityLabel("Amount")
                Picker("Currency", selection: $draft.currencyCode) {
                    ForEach(CurrencyMath.choices(including: draft.currencyCode), id: \.self) { code in
                        Text(code).tag(code)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            if draft.type == .income || draft.type == .expense {
                Toggle(refundLabel, isOn: $draft.isRefund)
            }
        } header: {
            Text("Amount")
        } footer: {
            // The rules Save would apply, said before Save, so it never fails with an unexplained error.
            if let issue = inlineIssue {
                Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning)
            } else if draft.editingId != nil, let original = originalCurrency, original != draft.currencyCode {
                Text("Changing the currency keeps the digits you typed; nothing is converted. Check the amount is in \(draft.currencyCode).")
            }
        }
    }

    /// The first thing that would stop Save, once the person has typed an amount. Merchant, description and notes
    /// are never required.
    private var inlineIssue: String? {
        guard !draft.amountText.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return draft.validationErrors(categoryKinds: categoryKinds).first?.errorDescription
    }

    private var refundLabel: String {
        draft.type == .expense ? "Refund (reduces spending)" : "Reversal (reduces income)"
    }

    private var repaymentWarningSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("Looks like a credit-card payment", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.warning)
                Text("Card purchases are already counted as expenses when you make them. Recording the card payment as an expense would count that spending twice.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button(action: convertToTransfer) {
                    Text("Record as Transfer Instead").foregroundStyle(Theme.onBrand)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.warning)
            }
            .padding(.vertical, 4)
        }
    }

    private var detailsSection: some View {
        Section {
            // Merchant, description and notes are each optional and stored on their own: a blank one is never an error.
            if draft.type != .transfer {
                LabeledContent(draft.type == .income ? "Received from" : "Merchant") {
                    TextField(draft.type == .income ? "Enter payer" : "Enter merchant", text: $draft.merchant)
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.words)
                }
            }
            LabeledContent("Description") {
                TextField("Optional", text: $draft.title).multilineTextAlignment(.trailing)
            }
            DatePicker("Date", selection: $draft.date, displayedComponents: .date)
            if draft.type == .income || draft.type == .expense {
                Picker("Counts in", selection: $draft.countedMonthOffset) {
                    ForEach(Array(CountedMonth.allowedOffsets).reversed(), id: \.self) { offset in
                        Text(countedMonthLabel(offset)).tag(offset)
                    }
                }
                if draft.countedMonthOffset == 0, draft.type == .income, isNearMonthEnd {
                    Button("Pay for next month? Count it in \(monthName(offset: 1))") {
                        withAnimation { draft.countedMonthOffset = 1 }
                    }
                    .font(.footnote)
                }
            }
        } header: {
            Text("Details")
        } footer: {
            if draft.countedMonthOffset != 0, draft.type == .income || draft.type == .expense {
                Text("Counted in \(monthName(offset: draft.countedMonthOffset))'s totals, budgets and reports. It stays dated \(draft.date.formatted(date: .abbreviated, time: .omitted)) in your transaction list.")
            }
        }
    }

    /// The last 7 days of the date's month, when an early salary or rent payment is likely.
    private var isNearMonthEnd: Bool {
        let cal = Calendar.current
        let end = cal.monthRange(containing: draft.date).end
        return (cal.dateComponents([.day], from: cal.startOfDay(for: draft.date), to: end).day ?? 99) <= 7
    }

    private func monthName(offset: Int) -> String {
        let d = Calendar.current.date(byAdding: .month, value: offset, to: draft.date) ?? draft.date
        return d.formatted(.dateTime.month(.wide))
    }

    private func countedMonthLabel(_ offset: Int) -> String {
        switch offset {
        case 0: "\(monthName(offset: 0)) (date's month)"
        case 1: "\(monthName(offset: 1)) (next month)"
        default: "\(monthName(offset: offset)) (previous month)"
        }
    }

    private var categorySection: some View {
        Section("Category") {
            Picker("Category", selection: $draft.categoryId) {
                Text("Uncategorized").tag(UUID?.none)
                ForEach(applicableCategories) { (c: SpendingCategory) in
                    Label(c.name, systemImage: c.symbol).tag(UUID?.some(c.id))
                }
            }
        }
    }

    private var paymentSection: some View {
        Section(draft.type == .transfer ? "Accounts" : "Payment") {
            methodPicker(paymentLabel, selection: $draft.paymentMethodId)
            if draft.type == .transfer {
                methodPicker("To", selection: $draft.transferDestinationPaymentMethodId)
            }
            Button {
                addingMethodFor = draft.type == .transfer && draft.paymentMethodId != nil ? .destination : .source
            } label: {
                Label(selectableMethods.isEmpty ? "Add a Card or Cash" : "Add Payment Method", systemImage: "plus.circle")
            }
            .font(.subheadline)
            if draft.type == .transfer {
                Text(transferNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var transferNote: String {
        isRepaymentTransfer
            ? "Credit-card payment: not counted as spending, because the purchases were already recorded."
            : "Transfers move money between your own accounts and are never counted as income or spending."
    }

    private func methodPicker(_ title: String, selection: Binding<UUID?>) -> some View {
        Picker(title, selection: selection) {
            Text("Not specified").tag(UUID?.none)
            ForEach(selectableMethods) { (m: PaymentMethod) in
                Text(Self.label(m)).tag(UUID?.some(m.id))
            }
        }
    }

    private var notesSection: some View {
        Section("Notes") {
            TextField("Notes", text: $draft.notes, axis: .vertical)
                .lineLimit(3...6)
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { if let onCancel { onCancel() } else { dismiss() } }
        }
        if let onSimple {
            ToolbarItem(placement: .primaryAction) {
                Button { onSimple(composition) } label: { Image(systemName: "rectangle.compress.vertical") }
                    .accessibilityLabel("Back to Quick Add")
                    .accessibilityHint("Shows the short form with everything you entered.")
                    .accessibilityIdentifier("editor.simple")
                    // Quick Add has no adjustments, and an amount it can't read would be lost.
                    .disabled(draft.type == .adjustment || !amountIsReadable)
            }
        }
    }

    private var composition: TransactionComposition {
        TransactionComposition(entryId: entryId, draft: draft, carried: carried, obligation: obligation, inboxDraftId: inboxDraftId)
    }

    private var amountIsReadable: Bool {
        let text = draft.amountText.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || CurrencyMath.parseTyped(text, currencyCode: draft.currencyCode) != nil
    }

    private var canSave: Bool {
        guard !didSave, obligationIssues.isEmpty else { return false }
        if carried?.purpose == .loanPayment, carried?.loanId == nil { return false }
        if kind == .moneyLent, (carried?.counterparty ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if draft.amountText.trimmingCharacters(in: .whitespaces).isEmpty {
            return obligation.recordsNoPayment && obligation.setup?.amountVaries == true
        }
        return inlineIssue == nil
    }

    /// One button that names what is stored, where Quick Add has it.
    private var saveBar: some View {
        Button { save() } label: {
            Text(composition.saveTitle).font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(canSave ? Theme.onBrand : Theme.brandText)
                .background(canSave ? Theme.brand : Theme.brand.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!canSave)
        .accessibilityIdentifier("editor.save")
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    // MARK: Actions

    /// For a brand-new transaction, preselect the payment method used most recently for this type.
    private func applyLastUsedMethod() {
        guard draft.editingId == nil, draft.paymentMethodId == nil, draft.receiptId == nil, draft.amountText.isEmpty,
              let records = try? app.transactions.allRecords() else { return }
        let activeIds = Set(methods.filter(\.isActive).map(\.id))
        draft.paymentMethodId = records
            .filter { $0.transactionType == draft.type && $0.paymentMethodId.map(activeIds.contains) == true }
            .max { ($0.transactionDate, $0.createdAt) < ($1.transactionDate, $1.createdAt) }?
            .paymentMethodId
    }

    private func typeChanged(to newType: TransactionType) {
        if let c = draft.categoryId, categoryKinds[c] != newType.categoryKind { draft.categoryId = nil }
        if newType != .income && newType != .expense { draft.isRefund = false }
        if newType != .expense {
            obligation = .none
            if carried?.purpose == .moneyLent { carried = nil }
        }
    }

    private func convertToTransfer() {
        withAnimation {
            draft.type = .transfer
            draft.categoryId = nil
            draft.isRefund = false
        }
    }

    private var paymentLabel: String {
        switch draft.type {
        case .transfer: "From"
        case .income: "Received to"
        default: "Paid with"
        }
    }

    private static func label(_ m: PaymentMethod) -> String {
        var s = m.name
        if let l = m.lastFourDigits { s += " •••• \(l)" }
        if !m.isActive { s += " (inactive)" }
        return s
    }

    /// The purpose a duplicate copies from its original, where one still applies (never a link to one expense).
    private func loadDuplicatedPurpose() {
        guard carried == nil, let id = duplicatedFrom,
              let c = try? app.liabilities.classification(transactionId: id) else { return }
        carried = CarriedPurpose.forCopy(of: c, payment: try? app.liabilities.payment(transactionId: id))
    }

    private func purposeSection(_ c: CarriedPurpose) -> some View {
        let loanName: (UUID) -> String? = { id in (try? app.liabilities.loan(id: id))?.name }
        let amount = CurrencyMath.parseTyped(draft.amountText, currencyCode: draft.currencyCode)
        return Section {
            LabeledContent("For", value: c.summary(loanName: loanName))
            if let a = c.allocation, let amount, !a.isValid(forPayment: amount) {
                Text("The breakdown no longer adds up to this amount, so it's left out. Add it again from the loan.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let type = c.requiredType, draft.type != type {
                Text("A loan payment is money paid out. Change the type back to \(type.displayName), or remove the loan payment.")
                    .font(.footnote).foregroundStyle(Theme.warning)
            }
            Button("Remove", role: .destructive) { carried = nil }
        } header: {
            Text("What It Was")
        } footer: {
            Text("Saved with the transaction, the same way Quick Add saves it.")
        }
    }

    private func save(allowsSameDayDuplicate: Bool = false) {
        guard !didSave else { return }
        do {
            if draft.editingId == nil, let type = carried?.requiredType, draft.type != type {
                errorMessage = "A loan payment is money paid out. Change the type back to \(type.displayName), or remove the loan payment."
                return
            }
            let composer = TransactionComposer(transactions: app.transactions, movements: app.movements, obligations: app.obligations,
                                               drafts: app.inboxDrafts)
            try composer.save(composition, allowing: answers.allowed(draft: draft, choice: obligation), allowsSameDayDuplicate: allowsSameDayDuplicate, categoryKinds: categoryKinds,
                              fallbackTitle: TransactionRepository.fallbackTitle(for: draft, context: app.persistence.context), now: .now)
            didSave = true
            dismiss()
        } catch LiabilityError.possibleDuplicatePayment {
            confirmDuplicate = true
        } catch let duplicate as ObligationDuplicate {
            pendingDuplicate = duplicate
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Which account picker a newly added payment method should fill.
private enum MethodSlot: String, Identifiable {
    case source, destination
    var id: String { rawValue }
}
