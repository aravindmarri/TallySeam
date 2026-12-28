import SwiftUI
import SwiftData

/// Recurring bills grouped by due status. Bills are reminders; only recorded payments count as spending.
struct BillsView: View {
    @Query(sort: \RecurringBill.nextDueDate) private var bills: [RecurringBill]
    @Query private var settings: [AppSettings]
    @State private var editing: BillEditorRoute?
    /// Opens the form for a new bill right away, once.
    var startsNew = false
    @State private var hasStarted = false

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        Group {
            if bills.isEmpty {
                EmptyStateView(title: "No Bills Yet", systemImage: "calendar.badge.clock",
                               message: "Bills are reminders of what you owe. They are not counted as spending until you record a payment.",
                               actionTitle: "Add Bill") { editing = .new(currencyCode: currency) }
            } else {
                list
            }
        }
        .brandScreen()
        .unavailable(when: RecordsRead.failed(_bills.fetchError))
        .screenTitle("Recurring Bills")
        .toolbar {
            Button { editing = .new(currencyCode: currency) } label: { Label("Add Bill", systemImage: "plus") }
                .accessibilityLabel("Add bill")
        }
        .sheet(item: $editing) { BillEditorView(route: $0) }
        .onAppear {
            guard startsNew, !hasStarted else { return }
            hasStarted = true
            editing = .new(currencyCode: currency)
        }
    }

    private var list: some View {
        let now = Date.now
        let groups = BillGroup.group(bills, now: now)
        return BrandList {
            ForEach(groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.bills) { bill in
                        NavigationLink { BillDetailView(bill: bill) } label: { BillRow(bill: bill, now: now) }
                    }
                }
            }
            Section {
                Text("Upcoming bills are not counted as spending. Recording a payment adds one expense, or links one you already recorded.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

/// Recurring Bills as a tapped reminder opens it: at one bill, or at the list.
struct BillsRoute: Identifiable, Equatable {
    let id = UUID()
    var billId: UUID?
    /// "Add a recurring bill" at the end of Getting Started.
    var startsNew = false
}

struct BillsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var bills: [RecurringBill]
    @State private var path: [UUID]
    private let startsNew: Bool

    init(route: BillsRoute) {
        _path = State(initialValue: route.billId.map { [$0] } ?? [])
        startsNew = route.startsNew
    }

    var body: some View {
        NavigationStack(path: $path) {
            BillsView(startsNew: startsNew)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
                .navigationDestination(for: UUID.self) { id in
                    if let bill = bills.first(where: { $0.id == id }) {
                        BillDetailView(bill: bill)
                    } else {
                        ContentUnavailableView("Bill Deleted", systemImage: "calendar.badge.exclamationmark")
                    }
                }
        }
    }
}

struct BillGroup {
    var title: String
    var bills: [RecurringBill]

    @MainActor
    static func group(_ bills: [RecurringBill], now: Date, calendar: Calendar = .current) -> [BillGroup] {
        var overdue: [RecurringBill] = [], soon: [RecurringBill] = [], later: [RecurringBill] = [], paused: [RecurringBill] = []
        for b in bills {
            switch BillSchedule.status(dueDate: b.nextDueDate, isActive: b.isActive, now: now, calendar: calendar) {
            case .overdue: overdue.append(b)
            case .dueToday, .dueSoon: soon.append(b)
            case .upcoming: later.append(b)
            case .inactive: paused.append(b)
            }
        }
        return [BillGroup(title: "Overdue", bills: overdue), BillGroup(title: "Due Soon", bills: soon),
                BillGroup(title: "Upcoming", bills: later), BillGroup(title: "Paused and Finished", bills: paused)]
            .filter { !$0.bills.isEmpty }
    }
}

struct BillRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let bill: RecurringBill
    let now: Date

    var body: some View {
        let status = BillSchedule.status(dueDate: bill.nextDueDate, isActive: bill.isActive, now: now, calendar: .current)
        AdaptiveRow(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(bill.title).foregroundStyle(Theme.textPrimary)
                Label(status.label, systemImage: status.symbol)
                    .font(.caption)
                    .foregroundStyle(BillRow.color(for: status))
            }
        } trailing: {
            VStack(alignment: dynamicTypeSize.isAccessibilitySize ? .leading : .trailing, spacing: 2) {
                Text(bill.expectedAmountMinorUnits.map { CurrencyMath.format($0, currencyCode: bill.currencyCode) } ?? "Varies")
                    .monospacedDigit()
                    .amountLine()
                Text(bill.nextDueDate, format: .dateTime.month(.abbreviated).day())
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func color(for status: BillDueStatus) -> Color {
        switch status {
        case .overdue: Theme.expense
        case .dueToday, .dueSoon: Theme.warning
        case .upcoming, .inactive: Theme.textSecondary
        }
    }
}

enum BillEditorRoute: Identifiable {
    case new(currencyCode: String)
    case edit(RecurringBill)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let b): b.id.uuidString
        }
    }
}

struct BillEditorView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    let route: BillEditorRoute
    @State private var draft: BillDraft
    @State private var errorMessage: String?

    init(route: BillEditorRoute) {
        self.route = route
        switch route {
        case .new(let code):
            let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now)) ?? .now
            _draft = State(initialValue: BillDraft(currencyCode: code, nextDueDate: tomorrow))
        case .edit(let b):
            var d = BillDraft(currencyCode: b.currencyCode, nextDueDate: b.nextDueDate)
            d.editingId = b.id; d.title = b.title
            d.amountText = b.expectedAmountMinorUnits.map { TransactionDraft.editableAmount($0, currencyCode: b.currencyCode) } ?? ""
            d.categoryId = b.categoryId; d.paymentMethodId = b.paymentMethodId; d.rule = b.recurrenceRule
            d.customIntervalText = b.recurrenceRule == .custom ? b.customIntervalDays.map(String.init) ?? "" : ""
            d.dueDay = BillSchedule.dueDay(stored: b.customIntervalDays, rule: b.recurrenceRule, dueDate: b.nextDueDate, calendar: .current)
            d.notes = b.notes ?? ""; d.isActive = b.isActive
            _draft = State(initialValue: d)
        }
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                detailsSection
                scheduleSection
                linksSection
                remindersSection
                Section("Notes") {
                    TextField("Notes", text: $draft.notes, axis: .vertical).lineLimit(2...5)
                }
                if !draft.validationErrors.isEmpty {
                    Section {
                        ForEach(draft.validationErrors, id: \.self) { e in
                            Label(e.localizedDescription, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
                        }
                    }
                }
            }
            .brandScreen()
            .onAppear { if draft.terms == nil, let id = draft.editingId { draft.terms = try? app.bills.terms(billId: id) } }
            .keepsTyping(draft)
            .navigationTitle(draft.editingId == nil ? "New Bill" : isSubscription ? "Edit Subscription" : "Edit Bill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(!draft.validationErrors.isEmpty)
                }
            }
            .alert("Couldn't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private var detailsSection: some View {
        Section("Bill") {
            TextField("Name (e.g. Rent, Phone)", text: $draft.title)
            HStack {
                TextField("Expected amount (optional)", text: $draft.amountText).keyboardType(.decimalPad)
                Picker("Currency", selection: $draft.currencyCode) {
                    ForEach(CurrencyMath.supportedCodes, id: \.self) { Text($0).tag($0) }
                }
                .labelsHidden()
            }
            Toggle("Active", isOn: $draft.isActive)
        }
    }

    private var isSubscription: Bool {
        guard let c = categories.first(where: { $0.id == draft.categoryId }) else { return false }
        return SubscriptionMath.isSubscriptionCategory(name: c.name, symbol: c.symbol, kind: c.kind)
    }

    private var terms: Binding<BillTermsRecord> {
        Binding(get: { draft.terms ?? BillTermsRecord(billId: draft.editingId ?? UUID()) }, set: { draft.terms = $0 })
    }

    private var remindersSection: some View {
        Section {
            Toggle("Paid automatically", isOn: terms.paysAutomatically)
            Toggle("Remind me before it's due", isOn: Binding(get: { !terms.wrappedValue.remindersOff }, set: { terms.wrappedValue.remindersOff = !$0 }))
            if isSubscription {
                OptionalDateToggle(title: "Started on", date: terms.startedOn, fallback: .now)
                OptionalDateToggle(title: "Free trial ends", date: terms.trialEndsOn, fallback: draft.nextDueDate)
            }
        } footer: {
            Text("Paid automatically is a note for you. TallySeam records a payment only when you do.")
        }
    }

    private var scheduleSection: some View {
        Section("Schedule") {
            DateRow("Next due", date: $draft.nextDueDate)
            Picker("Repeats", selection: $draft.rule) {
                ForEach(isSubscription && draft.rule != .once ? RecurrenceRule.repeating : RecurrenceRule.allCases) { Text($0.displayName).tag($0) }
            }
            LastDayToggle(rule: draft.rule, dueDate: draft.nextDueDate, dueDay: $draft.dueDay)
            if draft.rule == .custom {
                TextField("Every how many days", text: $draft.customIntervalText).keyboardType(.numberPad)
            }
        }
    }

    private var linksSection: some View {
        Section("When Paid") {
            Picker("Category", selection: $draft.categoryId) {
                Text("Uncategorized").tag(UUID?.none)
                ForEach(categories.filter { $0.kind == .expense }) { (c: SpendingCategory) in
                    Label(c.name, systemImage: c.symbol).tag(UUID?.some(c.id))
                }
            }
            Picker("Pay with", selection: $draft.paymentMethodId) {
                Text("Not specified").tag(UUID?.none)
                ForEach(methods.filter { $0.isActive || $0.id == draft.paymentMethodId }) { (m: PaymentMethod) in
                    Text(m.name).tag(UUID?.some(m.id))
                }
            }
        }
    }

    private func save() {
        do {
            try app.bills.save(draft)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
