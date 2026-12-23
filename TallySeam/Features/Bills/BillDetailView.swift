import SwiftUI
import SwiftData

struct BillDetailView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query private var transactions: [MoneyTransaction]
    @Query private var categories: [SpendingCategory]
    @Query private var allTerms: [BillTerms]
    let bill: RecurringBill
    @State private var editing: BillEditorRoute?
    @State private var payingBill: RecurringBill?
    @State private var confirmDelete = false
    @State private var confirmSkip = false
    @State private var confirmCancel = false
    /// Set while the bill is being deleted, so nothing here reads it any more.
    @State private var isDeleting = false
    @State private var errorMessage: String?

    init(bill: RecurringBill) {
        self.bill = bill
        let id = bill.id, key: UUID? = bill.id
        _transactions = Query(filter: #Predicate<MoneyTransaction> { $0.recurringBillId == key })
        _allTerms = Query(filter: #Predicate<BillTerms> { $0.billId == id })
    }

    private var kind: ObligationKind {
        guard let c = categories.first(where: { $0.id == bill.categoryId }) else { return .bill }
        return SubscriptionMath.isSubscriptionCategory(name: c.name, symbol: c.symbol, kind: c.kind) ? .subscription : .bill
    }

    var body: some View {
        if isDeleting { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).brandScreen() } else { content }
    }

    private var content: some View {
        let kind = self.kind
        let terms = allTerms.first?.record
        let payments = transactions.sorted { $0.transactionDate > $1.transactionDate }
        let status = BillSchedule.status(dueDate: bill.nextDueDate, isActive: bill.isActive, now: .now, calendar: .current)
        return BrandList {
            Section {
                LabeledContent(kind == .bill ? "Next due" : "Next renewal", value: bill.nextDueDate.formatted(date: .abbreviated, time: .omitted))
                LabeledContent("Status") {
                    // Not a Label: beside a title in a list, its icon column stretched the row to several times its height.
                    HStack(spacing: 6) {
                        Image(systemName: status.symbol).accessibilityHidden(true)
                        Text(statusText(status, terms: terms))
                    }
                    .foregroundStyle(BillRow.color(for: status))
                }
                LabeledContent("Expected", value: bill.expectedAmountMinorUnits
                    .map { CurrencyMath.format($0, currencyCode: bill.currencyCode) } ?? "Varies")
                LabeledContent("Repeats", value: repeatText)
                if let terms { termsRows(terms) }
                if let notes = bill.notes { Text(notes).foregroundStyle(Theme.textSecondary) }
            }
            if bill.isActive {
                Section {
                    Button { payingBill = bill } label: { Label("Record Payment", systemImage: "checkmark.circle.fill") }
                    Button { confirmSkip = true } label: { Label("Skip This Payment", systemImage: "forward.end") }
                }
            }
            costSection(payments)
            SubscriptionTypeSection(targetId: bill.id, categoryId: bill.categoryId, name: bill.title)
            paymentsSection(payments)
            Section {
                if bill.isActive {
                    Button("Pause \(kind.title)") { run { try app.obligations.pause(billId: bill.id) } }
                    if bill.recurrenceRule != .once { Button("Cancel \(kind.title)") { confirmCancel = true } }
                } else if bill.recurrenceRule != .once || payments.isEmpty {
                    Button("Resume \(kind.title)") { run { try app.obligations.resume(billId: bill.id, now: .now) } }
                }
                Button("Delete \(kind.title)", role: .destructive) { confirmDelete = true }
            } footer: {
                Text(bill.isActive ? "Pausing or cancelling keeps every payment you recorded."
                                   : "Due dates that passed while it was stopped are skipped when it resumes.")
            }
        }
        .brandScreen()
        .navigationTitle(bill.title)
        .toolbar { Button("Edit") { editing = .edit(bill) } }
        .sheet(item: $editing) { BillEditorView(route: $0) }
        .sheet(item: $payingBill) { BillPaymentView(bill: $0) }
        .alert("Skip this payment?", isPresented: $confirmSkip) {
            Button("Skip to Next Due Date") { run { try app.bills.skipPeriod(billId: bill.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("No transaction is recorded. The bill moves to its next due date.") }
        .alert("Cancel \(bill.title)?", isPresented: $confirmCancel) {
            Button("Cancel \(kind.title)", role: .destructive) { run { try app.obligations.cancel(billId: bill.id, now: .now) } }
            Button("Keep It", role: .cancel) {}
        } message: { Text("No more payments are expected. Payments you already recorded stay. This doesn't cancel it with the company.") }
        .alert("Delete \(bill.title)?", isPresented: $confirmDelete) {
            Button("Delete \(kind.title)", role: .destructive, action: delete)
            Button("Cancel", role: .cancel) {}
        } message: { Text("Payments you already recorded stay in your transactions.") }
        .alert("Something Went Wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    private var repeatText: String {
        BillSchedule.repeatText(rule: bill.recurrenceRule, customIntervalDays: bill.customIntervalDays, dueDate: bill.nextDueDate, calendar: .current)
    }

    @ViewBuilder
    private func paymentsSection(_ payments: [MoneyTransaction]) -> some View {
        Section("Payments") {
            if payments.isEmpty {
                Text("No payments recorded yet.").foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(payments) { t in
                    NavigationLink { TransactionDetailView(transactionID: t.id) } label: {
                        LabeledContent(t.transactionDate.formatted(date: .abbreviated, time: .omitted),
                                       value: CurrencyMath.format(t.amountMinorUnits, currencyCode: t.currencyCode))
                    }
                    .accessibilityIdentifier("bill.payment")
                }
            }
        }
    }

    private func statusText(_ status: BillDueStatus, terms: BillTermsRecord?) -> String {
        guard status == .inactive else { return status.label }
        if let day = terms?.cancelledOn { return "Cancelled \(day.formatted(date: .abbreviated, time: .omitted))" }
        return bill.recurrenceRule == .once ? "Finished" : status.label
    }

    @ViewBuilder
    private func termsRows(_ t: BillTermsRecord) -> some View {
        if t.paysAutomatically { LabeledContent("Payment", value: "Automatic") }
        if t.remindersOff { LabeledContent("Reminder", value: "Off") }
        if let day = t.startedOn { LabeledContent("Started", value: day.formatted(date: .abbreviated, time: .omitted)) }
        if let day = t.trialEndsOn { LabeledContent("Free trial ends", value: day.formatted(date: .abbreviated, time: .omitted)) }
    }

    /// What it is expected to cost, kept apart from what was really paid.
    @ViewBuilder
    private func costSection(_ payments: [MoneyTransaction]) -> some View {
        let monthly = SubscriptionMath.monthlyAmount(expected: bill.expectedAmountMinorUnits, rule: bill.recurrenceRule, customDays: bill.customIntervalDays)
        let yearly = SubscriptionMath.yearlyAmount(expected: bill.expectedAmountMinorUnits, rule: bill.recurrenceRule, customDays: bill.customIntervalDays)
        let paid = payments.filter { $0.currencyCode == bill.currencyCode }
        if monthly != nil || !paid.isEmpty {
            Section {
                if bill.isActive, let monthly, let yearly {
                    LabeledContent("Expected per month", value: CurrencyMath.format(monthly, currencyCode: bill.currencyCode))
                    LabeledContent("Expected per year", value: CurrencyMath.format(yearly, currencyCode: bill.currencyCode))
                }
                if !paid.isEmpty {
                    LabeledContent("Paid so far", value: CurrencyMath.format(paid.map { $0.record.clampedSignedMinorUnits }.clampedSum(), currencyCode: bill.currencyCode))
                }
            } header: { Text("Cost") } footer: { Text("Expected amounts are worked out from the schedule. Only recorded payments are spending.") }
        }
    }

    private func delete() {
        isDeleting = true
        Task { @MainActor in
            // One frame, so this screen has stopped reading the bill before it is gone.
            try? await Task.sleep(for: .milliseconds(80))
            do {
                try app.bills.delete(id: bill.id)
                dismiss()
            } catch {
                isDeleting = false
                errorMessage = error.localizedDescription
            }
        }
    }

    private func run<T>(_ action: () throws -> T) {
        do { _ = try action() } catch { errorMessage = error.localizedDescription }
    }
}

/// Records a bill payment: a new expense, or an expense that is already recorded.
struct BillPaymentView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case new = "New Expense", existing = "Existing Expense"
        var id: String { rawValue }
    }

    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \MoneyTransaction.transactionDate, order: .reverse) private var transactions: [MoneyTransaction]
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    let bill: RecurringBill
    @State private var mode: Mode = .new
    @State private var amountText: String
    @State private var date = Date.now
    @State private var paymentMethodId: UUID?
    @State private var selectedTransactionId: UUID?
    @State private var errorMessage: String?
    @State private var didSave = false
    @State private var answers: Set<ObligationDuplicate.Check> = []
    @State private var pendingDuplicate: ObligationDuplicate?

    init(bill: RecurringBill) {
        self.bill = bill
        _amountText = State(initialValue: bill.expectedAmountMinorUnits
            .map { TransactionDraft.editableAmount($0, currencyCode: bill.currencyCode) } ?? "")
        _paymentMethodId = State(initialValue: bill.paymentMethodId)
    }

    private var amount: Int64? {
        guard let v = CurrencyMath.parseTyped(amountText, currencyCode: bill.currencyCode), v > 0 else { return nil }
        return v
    }

    private var candidates: [TransactionRecord] {
        BillSchedule.paymentCandidates(transactions.map(\.record), dueDate: bill.nextDueDate,
                                       expectedAmount: bill.expectedAmountMinorUnits, currencyCode: bill.currencyCode,
                                       calendar: .current)
    }

    private var canSave: Bool { mode == .new ? amount != nil : selectedTransactionId != nil }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    Picker("Record as", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                if mode == .new { newSection } else { existingSection }
                Section {
                    Text(bill.recurrenceRule == .once ? "The bill is then finished. Only the payment is counted as spending."
                                                      : "The bill then moves to its next due date. Only the payment is counted as spending.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
            }
            .brandScreen()
            .keepsTyping(amountText)
            .navigationTitle("Pay \(bill.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(!canSave || didSave) }
            }
            .obligationDuplicateAlert($pendingDuplicate, onRecordAnyway: { d in
                answers.insert(d.check)
                save()
            })
            // An answer is for the payment it was asked about.
            .onChange(of: amountText) { answers = [] }
            .onChange(of: date) { answers = [] }
            .onChange(of: selectedTransactionId) { answers = [] }
            .onChange(of: mode) { answers = [] }
            .alert("Couldn't Record Payment", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private var newSection: some View {
        Section {
            if let same = candidates.first(where: { $0.amountMinorUnits == amount }) {
                Button {
                    mode = .existing
                    selectedTransactionId = same.id
                } label: {
                    Label("\(same.title) for this amount is already recorded on \(same.transactionDate.formatted(date: .abbreviated, time: .omitted)). Use it instead?",
                          systemImage: "square.on.square")
                        .font(.footnote)
                }
            }
            HStack {
                TextField("Amount", text: $amountText).keyboardType(.decimalPad)
                Text(bill.currencyCode).foregroundStyle(Theme.textSecondary)
            }
            DateRow("Paid on", date: $date)
            Picker("Paid with", selection: $paymentMethodId) {
                Text("Not specified").tag(UUID?.none)
                ForEach(methods.filter { $0.isActive || $0.id == paymentMethodId }) { (m: PaymentMethod) in
                    Text(m.name).tag(UUID?.some(m.id))
                }
            }
        } header: { Text("Payment") }
    }

    @ViewBuilder
    private var existingSection: some View {
        Section {
            if candidates.isEmpty {
                Text("No unlinked \(bill.currencyCode) expenses within 10 days of the due date.").foregroundStyle(Theme.textSecondary)
            } else {
                ForEach(candidates) { r in
                    Button { selectedTransactionId = r.id } label: { candidateRow(r) }
                }
            }
        } header: {
            Text("Choose the expense")
        } footer: {
            Text("Use this when the payment is already recorded, for example from a receipt, so it isn't counted twice.")
        }
    }

    private func candidateRow(_ r: TransactionRecord) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(r.title).foregroundStyle(Theme.textPrimary)
                Text(r.transactionDate.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Text(CurrencyMath.format(r.amountMinorUnits, currencyCode: r.currencyCode)).monospacedDigit().foregroundStyle(Theme.textPrimary)
            if selectedTransactionId == r.id {
                Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Selected")
            }
        }
    }

    private func save() {
        // A second tap while the sheet closes never records the payment twice.
        guard !didSave else { return }
        let payment: BillPayment
        if mode == .new {
            guard let amount else { return }
            payment = .newTransaction(amountMinorUnits: amount, date: date, paymentMethodId: paymentMethodId)
        } else {
            guard let id = selectedTransactionId else { return }
            payment = .existingTransaction(id: id)
        }
        do {
            try app.bills.markPaid(billId: bill.id, payment: payment, allowing: answers)
            didSave = true
            dismiss()
        } catch LiabilityError.possibleDuplicatePayment {
            pendingDuplicate = .periodAlreadyPaid(title: bill.title, paidOn: date, nextDueDate: bill.nextDueDate)
        } catch let duplicate as ObligationDuplicate {
            pendingDuplicate = duplicate
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
