import SwiftUI

/// The rows for a bill or subscription that is recorded with an entry: a new one, or a payment of one that is already
/// set up. Quick Add and the full editor show the same rows. Everyday choices come first; the rest is under More Options.
struct ObligationFields: View {
    let kind: ObligationKind
    @Binding var choice: ObligationChoice
    /// The saved ones of this kind, best match first.
    let options: [ObligationOption]
    let types: [SubscriptionTypeOption]
    /// The entry it belongs to, for the name and the dates that are worked out.
    let draft: TransactionDraft
    let onCreate: () -> Void
    let onPay: (UUID) -> Void
    /// An already recorded transaction is being converted: it is paid, whatever the schedule.
    var isRecorded = false
    @State private var showMore = false

    private var setup: ObligationSetup { choice.setup ?? ObligationSetup(kind: kind) }
    private var paysExisting: Bool { if case .payExisting = choice { return true } else { return false } }

    var body: some View {
        if !options.isEmpty && !isRecorded {
            Picker("Which \(kind.noun)", selection: Binding(get: { paysExisting }, set: { $0 ? pay() : onCreate() })) {
                Text("New \(kind.title)").tag(false)
                Text("Already Set Up").tag(true)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("obligation.mode")
        }
        if paysExisting { existingRows } else { newRows }
    }

    private func pay() { if let first = options.first { onPay(first.id) } }

    // MARK: Pay one that is set up

    @ViewBuilder
    private var existingRows: some View {
        if case .payExisting(let id) = choice {
            row(kind.title) {
                Picker(kind.title, selection: Binding(get: { id }, set: { onPay($0) })) {
                    ForEach(options) { o in Text(o.title).tag(o.id) }
                }
                .accessibilityIdentifier("obligation.existing")
            }
            if let o = options.first(where: { $0.id == id }) {
                let expected = o.expectedAmountMinorUnits.map { CurrencyMath.format($0, currencyCode: o.currencyCode) } ?? "Amount varies"
                Text("\(expected), due \(o.nextDueDate.formatted(date: .abbreviated, time: .omitted))")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Set up a new one

    @ViewBuilder
    private var newRows: some View {
        if !isRecorded {
            Picker("Payment", selection: field(\.isPaid)) {
                Text("Paid").tag(true)
                Text("Not Paid Yet").tag(false)
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("obligation.paid")
        }
        LabeledContent("Name") {
            TextField(namePlaceholder, text: field(\.name))
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.words)
                .accessibilityLabel("\(kind.title) name")
                .accessibilityIdentifier("obligation.name")
        }
        .frame(minHeight: 44)
        if kind == .subscription, !types.isEmpty {
            row("Type") {
                Picker("Type", selection: field(\.typeId)) {
                    Text("Not set").tag(UUID?.none)
                    ForEach(types) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            }
        }
        row("Repeats") {
            Picker("Repeats", selection: field(\.rule)) {
                ForEach(kind == .subscription ? RecurrenceRule.repeating : [.monthly, .weekly, .yearly, .custom, .once]) { Text($0.displayName).tag($0) }
            }
            .accessibilityIdentifier("obligation.repeats")
        }
        if setup.rule == .custom {
            LabeledContent("Every how many days") {
                TextField("30", text: field(\.customIntervalText)).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    .accessibilityLabel("Every how many days")
            }
            .frame(minHeight: 44)
        }
        dateRow
        DisclosureGroup("More options", isExpanded: $showMore) { moreRows }
            .tint(Theme.brand)
            .accessibilityIdentifier("obligation.more")
    }

    @ViewBuilder
    private var dateRow: some View {
        if !setup.isPaid {
            DatePicker(kind == .bill ? "Due on" : "Starts on", selection: Binding(get: { firstDue }, set: { d in change { $0.dueDate = d } }),
                       displayedComponents: .date)
                .accessibilityIdentifier("obligation.due")
            LastDayToggle(rule: setup.rule, dueDate: firstDue, dueDay: field(\.dueDay))
        } else if setup.rule != .once, let next = setup.resolvedDueDate(paidOn: draft.date, now: .now, calendar: .current) {
            DatePicker(kind == .bill ? "Next due" : "Next renewal", selection: Binding(get: { next }, set: { d in change { $0.dueDate = d } }),
                       displayedComponents: .date)
                .accessibilityIdentifier("obligation.due")
            LastDayToggle(rule: setup.rule, dueDate: next, dueDay: Binding(get: { setup.resolvedDueDay(paidOn: draft.date, calendar: .current) },
                                                                           set: { d in change { $0.dueDay = d } }))
        }
    }

    private var firstDue: Date { setup.resolvedDueDate(paidOn: draft.date, now: .now, calendar: .current) ?? draft.date }

    @ViewBuilder
    private var moreRows: some View {
        Toggle("Amount changes each time", isOn: field(\.amountVaries))
        Toggle("Paid automatically", isOn: field(\.paysAutomatically))
        if setup.paysAutomatically {
            Text("A note for you. TallySeam records a payment only when you do.").font(.caption).foregroundStyle(.secondary)
        }
        Toggle("Remind me before it's due", isOn: field(\.remindersOn))
        if kind == .subscription {
            OptionalDateToggle(title: "Started on", date: field(\.startedOn), fallback: draft.date)
            OptionalDateToggle(title: "Free trial ends", date: field(\.trialEndsOn), fallback: Calendar.current.date(byAdding: .day, value: 14, to: draft.date) ?? draft.date)
        }
    }

    /// A menu with its name beside it. Outside a form, where Quick Add shows these rows, a menu alone hides its name.
    private func row(_ title: String, @ViewBuilder picker: () -> some View) -> some View {
        HStack {
            Text(title).accessibilityHidden(true)
            Spacer(minLength: 8)
            picker().labelsHidden().pickerStyle(.menu)
        }
        .frame(minHeight: 44)
    }

    private var namePlaceholder: String {
        var unnamed = setup
        unnamed.name = ""
        let name = unnamed.resolvedName(for: draft)
        return name.isEmpty ? (kind == .bill ? "Rent, Electricity" : "Streaming, Gym") : name
    }

    private func change(_ body: (inout ObligationSetup) -> Void) {
        guard case .create(var s) = choice else { return }
        body(&s)
        choice = .create(s)
    }

    private func field<V>(_ path: WritableKeyPath<ObligationSetup, V>) -> Binding<V> {
        Binding(get: { setup[keyPath: path] }, set: { v in change { $0[keyPath: path] = v } })
    }
}

/// Shown only when a monthly bill is due on a month's last day before the 31st, where the date alone can't say whether
/// it is due on that day or on the last day of every month.
struct LastDayToggle: View {
    let rule: RecurrenceRule
    let dueDate: Date
    @Binding var dueDay: Int?

    private var day: Int { Calendar.current.component(.day, from: dueDate) }
    private var isLast: Bool { dueDay == BillSchedule.lastDayOfMonth }

    var body: some View {
        if rule == .monthly, day < BillSchedule.lastDayOfMonth, BillSchedule.isLastDayOfMonth(dueDate, calendar: .current) {
            Toggle("Due on the last day of every month", isOn: Binding(get: { isLast }, set: { dueDay = $0 ? BillSchedule.lastDayOfMonth : day }))
                .accessibilityIdentifier("bill.lastDay")
            if !isLast {
                Text("Due on day \(BillSchedule.chosenDay(dueDay, dueDate: dueDate, calendar: .current)) of each month. A shorter month uses its last day.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// A date that may be left out: a switch, and the date once it is on.
struct OptionalDateToggle: View {
    let title: String
    @Binding var date: Date?
    let fallback: Date

    var body: some View {
        Toggle(title, isOn: Binding(get: { date != nil }, set: { date = $0 ? fallback : nil }))
        if let d = date {
            DatePicker(title, selection: Binding(get: { d }, set: { date = $0 }), displayedComponents: .date)
                .labelsHidden()
                .accessibilityLabel(title)
        }
    }
}

/// What is still missing, or what saving will do. One line, above the save button's scope, never a dialog.
struct ObligationEffectView: View {
    let issues: [ObligationIssue]
    let effect: String?

    var body: some View {
        if let issue = issues.first, let text = issue.errorDescription {
            Label(text, systemImage: "exclamationmark.circle").font(.footnote).foregroundStyle(Theme.warning)
                .accessibilityIdentifier("obligation.issue")
        } else if let effect {
            Label(effect, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
                .accessibilityIdentifier("obligation.effect")
        }
    }
}

extension View {
    /// The question before a likely duplicate, or a payment below the expected amount, is saved. Asked once. The answer carries the question, because closing the alert clears the binding. `onUseExisting` is offered when a bill with this name is already set up.
    func obligationDuplicateAlert(_ duplicate: Binding<ObligationDuplicate?>, onRecordAnyway: @escaping (ObligationDuplicate) -> Void,
                                  onUseExisting: ((ObligationDuplicate) -> Void)? = nil) -> some View {
        // The answer is acted on once this question has closed: saving can lead to the next question, and an alert set
        // while another one is closing isn't shown.
        func afterClosing(_ action: @escaping (ObligationDuplicate) -> Void, _ d: ObligationDuplicate) {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                action(d)
            }
        }
        return alert(duplicate.wrappedValue?.title ?? "Already Recorded?",
              isPresented: Binding(get: { duplicate.wrappedValue != nil }, set: { if !$0 { duplicate.wrappedValue = nil } }),
              presenting: duplicate.wrappedValue) { d in
            if case .nameAlreadyUsed = d {
                if let onUseExisting { Button("Pay That One") { afterClosing(onUseExisting, d) } }
                Button("Set Up Another") { afterClosing(onRecordAnyway, d) }
            } else if case .lessThanExpected = d {
                Button("Record as Paid") { afterClosing(onRecordAnyway, d) }
            } else {
                Button("Record Anyway") { afterClosing(onRecordAnyway, d) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { d in Text(d.message(now: .now, calendar: .current)) }
    }
}
