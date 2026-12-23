import SwiftData
import SwiftUI

/// What Transaction Details is asking or showing about the transaction's bill. The list owns it, because a sheet or an
/// alert attached to a section goes to each of its rows and doesn't open.
struct TransactionObligationPrompt {
    /// The bill being asked about, kept by value so the question survives the change it makes.
    struct Subject: Equatable {
        var id: UUID
        var title: String
    }

    var converting: ObligationKind?
    var linking = false
    var editing: BillEditorRoute?
    var unlinking: Subject?
    var stopping: Subject?
    var errorMessage: String?
}

/// The bill or subscription a recorded expense belongs to, and what can be done about it. Everything here keeps the
/// transaction itself: its amount, account, date, receipt, notes, split and statement match never change.
/// Goes with `transactionObligationPrompts` on the list.
struct TransactionObligationSection: View {
    @Query private var bills: [RecurringBill]
    @Query private var categories: [SpendingCategory]
    let record: TransactionRecord
    @Binding var prompt: TransactionObligationPrompt

    init(record: TransactionRecord, prompt: Binding<TransactionObligationPrompt>) {
        self.record = record
        _prompt = prompt
        // A transaction without a bill matches nothing: no bill shares an id with a transaction.
        let id = record.recurringBillId ?? record.id
        _bills = Query(filter: #Predicate<RecurringBill> { $0.id == id })
    }

    private func kind(of bill: RecurringBill) -> ObligationKind {
        guard let c = categories.first(where: { $0.id == bill.categoryId }) else { return .bill }
        return SubscriptionMath.isSubscriptionCategory(name: c.name, symbol: c.symbol, kind: c.kind) ? .subscription : .bill
    }

    var body: some View {
        if let bill = bills.first {
            linked(bill, kind: kind(of: bill))
        } else if record.transactionType == .expense, !record.isRefund {
            Section {
                Button { prompt.converting = .bill } label: { Label("Convert to Bill", systemImage: ExpenseKind.bill.symbol) }
                    .accessibilityIdentifier("transaction.convert.bill")
                Button { prompt.converting = .subscription } label: { Label("Convert to Subscription", systemImage: ExpenseKind.subscription.symbol) }
                    .accessibilityIdentifier("transaction.convert.subscription")
                Button { prompt.linking = true } label: { Label("Link to Existing Bill or Subscription", systemImage: "link") }
                    .accessibilityIdentifier("transaction.link")
            } header: { Text("Bill or Subscription") } footer: {
                Text("This payment stays as it is and is still counted once.")
            }
        }
    }

    private func linked(_ bill: RecurringBill, kind: ObligationKind) -> some View {
        let subject = TransactionObligationPrompt.Subject(id: bill.id, title: bill.title)
        return Section {
            NavigationLink { BillDetailView(bill: bill) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Label(bill.title, systemImage: kind == .bill ? ExpenseKind.bill.symbol : ExpenseKind.subscription.symbol)
                    Text(schedule(bill, kind: kind)).font(.caption).foregroundStyle(Theme.textSecondary)
                }
            }
            .accessibilityIdentifier("transaction.obligation")
            Button { prompt.editing = .edit(bill) } label: { Label("Edit Future Payments", systemImage: "calendar") }
            if bill.isActive, bill.recurrenceRule != .once {
                Button { prompt.stopping = subject } label: { Label("Stop Repeating", systemImage: "stop.circle") }
            }
            Button { prompt.unlinking = subject } label: { Label("Unlink from \(kind.title)", systemImage: "personalhotspot.slash") }
                .accessibilityIdentifier("transaction.unlink")
        } header: { Text(kind.title) } footer: {
            Text("Edit, at the top, changes only this payment. Edit Future Payments changes the \(kind.noun) and leaves past payments as they are.")
        }
    }

    private func schedule(_ bill: RecurringBill, kind: ObligationKind) -> String {
        guard bill.isActive else { return bill.recurrenceRule == .once ? "One time, finished" : "Not active" }
        let day = bill.nextDueDate.formatted(date: .abbreviated, time: .omitted)
        return kind == .bill ? "Next due \(day)" : "Next renewal \(day)"
    }
}

extension View {
    /// The sheets and questions of `TransactionObligationSection`, on the list that shows it.
    func transactionObligationPrompts(_ prompt: Binding<TransactionObligationPrompt>, record: TransactionRecord) -> some View {
        modifier(TransactionObligationPrompts(prompt: prompt, record: record))
    }
}

private struct TransactionObligationPrompts: ViewModifier {
    @Environment(AppContainer.self) private var app
    @Binding var prompt: TransactionObligationPrompt
    let record: TransactionRecord

    func body(content: Content) -> some View {
        content
            .sheet(item: $prompt.converting) { ConvertToObligationView(record: record, kind: $0) }
            .sheet(isPresented: $prompt.linking) { LinkToObligationView(record: record) }
            .sheet(item: $prompt.editing) { BillEditorView(route: $0) }
            .alert("Unlink This Payment?", isPresented: shown(\.unlinking), presenting: prompt.unlinking) { _ in
                Button("Unlink") { run { try app.obligations.unlink(transactionId: record.id, now: .now) } }
                Button("Cancel", role: .cancel) {}
            } message: { bill in
                Text("The transaction stays and is still counted as spending. \(bill.title) no longer lists it as a payment. If it was the latest one, that payment is due again.")
            }
            .alert("Stop Repeating?", isPresented: shown(\.stopping), presenting: prompt.stopping) { bill in
                Button("Stop Repeating") { run { try app.obligations.cancel(billId: bill.id, now: .now) } }
                Button("Cancel", role: .cancel) {}
            } message: { bill in
                Text("No more payments of \(bill.title) are expected. Every payment you recorded stays, and you can start it again later.")
            }
            .alert("Something Went Wrong", isPresented: shown(\.errorMessage), presenting: prompt.errorMessage) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
    }

    private func shown<V>(_ path: WritableKeyPath<TransactionObligationPrompt, V?>) -> Binding<Bool> {
        Binding(get: { prompt[keyPath: path] != nil }, set: { if !$0 { prompt[keyPath: path] = nil } })
    }

    private func run(_ action: () throws -> Void) {
        do { try action() } catch { prompt.errorMessage = error.localizedDescription }
    }
}

/// Turns a recorded expense into the first payment of a new bill or subscription.
struct ConvertToObligationView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SubscriptionType.displayOrder) private var types: [SubscriptionType]
    let record: TransactionRecord
    let kind: ObligationKind
    @State private var choice: ObligationChoice
    @State private var pendingDuplicate: ObligationDuplicate?
    @State private var allowed: Set<ObligationDuplicate.Check> = []
    @State private var errorMessage: String?
    @State private var didSave = false

    init(record: TransactionRecord, kind: ObligationKind) {
        self.record = record
        self.kind = kind
        _choice = State(initialValue: .create(ObligationSetup(kind: kind)))
    }

    private var hasChanges: Bool {
        guard var s = choice.setup else { return false }
        s.typeId = nil
        return s != ObligationSetup(kind: kind)
    }

    private var draft: TransactionDraft { TransactionDraft(editing: record) }
    private var issues: [ObligationIssue] { ObligationRules.issues(choice, draft: draft, options: [], now: .now, calendar: .current) }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    LabeledContent(record.merchant ?? record.title, value: CurrencyMath.format(record.amountMinorUnits, currencyCode: record.currencyCode))
                    LabeledContent("Paid on", value: record.transactionDate.formatted(date: .abbreviated, time: .omitted))
                } footer: { Text("This payment is kept. No second payment is recorded, so your total spending doesn't change.") }
                Section(kind.title) {
                    ObligationFields(kind: kind, choice: $choice, options: [],
                                     types: types.map { SubscriptionTypeOption(id: $0.id, name: $0.name, symbol: $0.symbol) },
                                     draft: draft, onCreate: {}, onPay: { _ in }, isRecorded: true)
                    ObligationEffectView(issues: issues, effect: nil)
                }
                if kind == .subscription {
                    Section { Text("The payment moves to the Subscriptions category, which is how TallySeam keeps subscriptions together.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary) }
                }
            }
            .brandScreen()
            .navigationTitle(kind == .bill ? "Convert to Bill" : "Convert to Subscription")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).disabled(didSave || !issues.isEmpty).accessibilityIdentifier("convert.save")
                }
            }
            .obligationDuplicateAlert($pendingDuplicate, onRecordAnyway: { d in
                pendingDuplicate = nil
                allowed.insert(d.check)
                save()
            })
            .alert("Couldn't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
            .interactiveDismissDisabled(hasChanges)
            .onAppear {
                guard kind == .subscription, case .create(var s) = choice, s.typeId == nil,
                      let name = SubscriptionMath.suggestedTypeName(for: record.merchant ?? record.title) else { return }
                s.typeId = types.first { $0.name == name }?.id
                choice = .create(s)
            }
        }
    }

    private func save() {
        guard !didSave, let setup = choice.setup else { return }
        do {
            try app.obligations.convert(transactionId: record.id, to: setup, allowing: allowed, now: .now)
            didSave = true
            dismiss()
        } catch let duplicate as ObligationDuplicate {
            pendingDuplicate = duplicate
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Links a recorded expense to a bill or subscription that is already set up.
struct LinkToObligationView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    let record: TransactionRecord
    @State private var options: [ObligationOption] = []
    @State private var selected: UUID?
    @State private var pendingDuplicate: ObligationDuplicate?
    @State private var allowed: Set<ObligationDuplicate.Check> = []
    @State private var errorMessage: String?
    @State private var didSave = false

    var body: some View {
        NavigationStack {
            Group {
                if options.isEmpty {
                    EmptyStateView(title: "Nothing to Link To", systemImage: "link",
                                   message: "You have no active bills or subscriptions in \(record.currencyCode).", actionTitle: "Close") { dismiss() }
                } else {
                    list
                }
            }
            .brandScreen()
            .navigationTitle("Link Payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Link", action: save).disabled(didSave || selected == nil) }
            }
            .obligationDuplicateAlert($pendingDuplicate, onRecordAnyway: { d in
                pendingDuplicate = nil
                allowed.insert(d.check)
                save()
            })
            .alert("Couldn't Link", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
            .onAppear(perform: load)
        }
    }

    private var list: some View {
        BrandList {
            Section {
                ForEach(options) { o in
                    Button { selected = o.id } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(o.title).foregroundStyle(Theme.textPrimary)
                                Text("\(o.kind.title), due \(o.nextDueDate.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            if let e = o.expectedAmountMinorUnits {
                                Text(CurrencyMath.format(e, currencyCode: o.currencyCode)).monospacedDigit().foregroundStyle(Theme.textSecondary)
                            }
                            if selected == o.id { Image(systemName: "checkmark").foregroundStyle(Theme.brand).accessibilityHidden(true) }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(selected == o.id ? .isSelected : [])
                }
            } footer: {
                Text("The payment is counted once, as it is now. If it pays what is due, the due date moves on. An older payment only joins the history.")
            }
        }
    }

    private func load() {
        let all = ((try? app.obligations.options()) ?? []).filter { $0.currencyCode == record.currencyCode }
        let match = ObligationAdvisor.match(merchant: record.merchant ?? record.title, options: all, currencyCode: record.currencyCode)
        options = all
        if let match { options.removeAll { $0.id == match.id }; options.insert(match, at: 0) }
        selected = match?.id
    }

    private func save() {
        guard !didSave, let selected else { return }
        do {
            try app.obligations.link(transactionId: record.id, toBill: selected, allowing: allowed, now: .now)
            didSave = true
            dismiss()
        } catch let duplicate as ObligationDuplicate {
            pendingDuplicate = duplicate
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
