import SwiftData
import SwiftUI

// Money lent to people and borrowed from people. Money lent is owed to the person (a receivable); money borrowed is
// owed by them (a liability). A repayment lowers what is owed and is never income or spending. Names are typed by
// the person; Contacts is never read.

struct PersonalLendingView: View {
    @Environment(AppContainer.self) private var app
    @FullLedger private var ledger
    @Query private var settings: [AppSettings]
    @State private var adding: PersonalDebtDirection?
    @State private var showSettled = false

    private var preferredCurrency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        let ledger = self.ledger
        let rows = ledger.debts.map { PersonalDebtLine(debt: $0, balance: PersonalDebtMath.balance($0, entries: ledger.debtEntries)) }
            .sorted { ($0.debt.date, $0.debt.id.uuidString) > ($1.debt.date, $1.debt.id.uuidString) }
        let open = rows.filter { $0.debt.closedAt == nil && !$0.balance.isSettled }
        let settled = rows.filter { $0.debt.closedAt != nil || $0.balance.isSettled }
        BrandList {
            if rows.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Lent & Borrowed", systemImage: "person.2.fill").font(.headline)
                        Text("Keep track of money you lent to someone or borrowed from someone. Getting it back is not income, and paying it back is not spending.")
                            .font(.subheadline).foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.vertical, 4)
                }
            }
            section("Owed to Me", rows: open.filter { $0.debt.direction == .lent })
            section("I Owe", rows: open.filter { $0.debt.direction == .borrowed })
            Section {
                Button { adding = .lent } label: { Label("Add Money I Lent", systemImage: "arrow.up.right.circle") }
                    .accessibilityIdentifier("lending.addLent")
                Button { adding = .borrowed } label: { Label("Add Money I Borrowed", systemImage: "arrow.down.left.circle") }
                    .accessibilityIdentifier("lending.addBorrowed")
            }
            if !settled.isEmpty {
                Section {
                    DisclosureGroup("Settled (\(settled.count))", isExpanded: $showSettled) {
                        ForEach(settled) { row in
                            NavigationLink { PersonalDebtDetailView(debtId: row.debt.id) } label: { PersonalDebtRow(debt: row.debt, balance: row.balance) }
                        }
                    }
                }
            }
        }
        .brandScreen()
        .unavailable(when: RecordsRead.failed($ledger))
        .navigationTitle("Lent & Borrowed")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $adding) { PersonalDebtEditorView(route: .new(direction: $0, currencyCode: preferredCurrency, transaction: nil)) }
    }

    @ViewBuilder
    private func section(_ title: String, rows: [PersonalDebtLine]) -> some View {
        if !rows.isEmpty {
            Section {
                ForEach(rows) { row in
                    NavigationLink { PersonalDebtDetailView(debtId: row.debt.id) } label: { PersonalDebtRow(debt: row.debt, balance: row.balance) }
                }
            } header: {
                Text(title)
            } footer: {
                Text(Self.totals(rows)).monospacedDigit()
            }
        }
    }

    /// One total per currency; currencies are never added together.
    private static func totals(_ rows: [PersonalDebtLine]) -> String {
        var byCurrency: [String: Int64] = [:]
        for row in rows { byCurrency[row.debt.currencyCode, default: 0] = byCurrency[row.debt.currencyCode, default: 0].addingClamped(row.balance.remainingMinorUnits) }
        return "Total " + byCurrency.sorted { $0.key < $1.key }.map { $0.value.loanMoney($0.key) }.joined(separator: " · ")
    }
}

struct PersonalDebtLine: Identifiable {
    var debt: PersonalDebtRecord
    var balance: PersonalDebtBalance
    var id: UUID { debt.id }
}

private struct PersonalDebtRow: View {
    let debt: PersonalDebtRecord
    let balance: PersonalDebtBalance

    var body: some View {
        let total = balance.totalLentOrBorrowedMinorUnits
        let done = total > 0 ? Double(truncating: NSDecimalNumber(decimal: Decimal(total - balance.remainingMinorUnits) / Decimal(total))) : 0
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(debt.counterparty).font(.body.weight(.medium))
                Spacer()
                Text(balance.remainingMinorUnits.loanMoney(debt.currencyCode)).monospacedDigit()
            }
            LoanProgressBar(fraction: done)
            Text(caption).font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(debt.counterparty), \(debt.direction.balanceTitle.lowercased()) \(balance.remainingMinorUnits.loanMoney(debt.currencyCode)). \(caption)")
    }

    private var caption: String {
        var text = "\(debt.direction == .lent ? "Lent" : "Borrowed") \(balance.totalLentOrBorrowedMinorUnits.loanMoney(debt.currencyCode)) on \(LoanText.day(debt.date))"
        if balance.isSettled { text += " · Settled" } else if let due = debt.dueDate { text += " · Due \(LoanText.day(due))" }
        return text
    }
}

// MARK: Detail

struct PersonalDebtDetailView: View {
    let debtId: UUID
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @FullLedger private var ledger
    @State private var entryKind: PersonalDebtEntryKind?
    @State private var editing: PersonalDebtRecord?
    @State private var confirmDelete = false
    @State private var errorMessage: String?
    @State private var pendingEntryDelete: PersonalDebtEntryRecord?
    @State private var deleteFailure: String?

    var body: some View {
        let ledger = self.ledger
        Group {
            if let debt = ledger.debts.first(where: { $0.id == debtId }) {
                content(debt, ledger: ledger)
            } else {
                ContentUnavailableView("Record Deleted", systemImage: "trash")
            }
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .deleteFailureNotice($deleteFailure)
        .askFirstDelete("Delete This Entry?", item: $pendingEntryDelete) { e in
            "\(e.kind.title) on \(LoanText.day(e.date)). What is still owed is worked out again without it."
                + (e.transactionId != nil ? " The linked transaction is kept." : "")
        } perform: { e in
            do { try app.liabilities.deleteDebtEntry(id: e.id) } catch { deleteFailure = error.localizedDescription }
        }
    }

    private func content(_ debt: PersonalDebtRecord, ledger: LiabilityLedger) -> some View {
        let balance = PersonalDebtMath.balance(debt, entries: ledger.debtEntries)
        let code = debt.currencyCode
        let entries = ledger.debtEntries.filter { $0.debtId == debt.id }.sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) }
        let lent = debt.direction == .lent
        return BrandList {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(debt.direction.balanceTitle).font(.subheadline).foregroundStyle(Theme.textSecondary)
                    Text(balance.remainingMinorUnits.loanMoney(code)).font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                        .minimumScaleFactor(0.6).lineLimit(1)
                        .accessibilityIdentifier("personalDebt.remaining")
                    if balance.isSettled {
                        Label(lent ? "Paid back in full" : "You've paid this back", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.income)
                    }
                }
                .padding(.vertical, 4)
                LabeledContent(lent ? "Lent in total" : "Borrowed in total", value: balance.totalLentOrBorrowedMinorUnits.loanMoney(code))
                LabeledContent(lent ? "Paid back to you" : "Paid back", value: balance.repaidMinorUnits.loanMoney(code))
                if balance.forgivenMinorUnits > 0 { LabeledContent("Forgiven", value: balance.forgivenMinorUnits.loanMoney(code)) }
                if balance.interestMinorUnits > 0 {
                    LabeledContent(lent ? "Interest received" : "Interest paid", value: balance.interestMinorUnits.loanMoney(code))
                }
            }
            if !balance.isSettled && debt.closedAt == nil {
                Section {
                    Button { entryKind = .repayment } label: {
                        Label(lent ? "Record Repayment Received" : "Record Repayment", systemImage: "plus.circle.fill")
                    }
                    .accessibilityIdentifier("personalDebt.repayment")
                    Button { entryKind = .interest } label: { Label(lent ? "Record Interest Received" : "Record Interest Paid", systemImage: "percent") }
                    Button { entryKind = .increase } label: { Label(lent ? "Lent More" : "Borrowed More", systemImage: "plus.forwardslash.minus") }
                    Button { entryKind = .forgiven } label: { Label(lent ? "Forgive Part" : "Part Was Forgiven", systemImage: "hand.raised") }
                } footer: {
                    Text(lent ? "A repayment lowers what you are owed. It is not income. Interest is tracked separately and counts as income only when you link the transaction that paid it."
                              : "A repayment lowers what you owe. It is not spending. Interest is tracked separately.")
                }
            }
            Section("Details") {
                LabeledContent(lent ? "Lent to" : "Borrowed from", value: debt.counterparty)
                LabeledContent("Date", value: LoanText.day(debt.date))
                if let due = debt.dueDate { LabeledContent("Due", value: LoanText.day(due)) }
                if let rate = debt.rateMilliPercent { LabeledContent("Agreed interest", value: "\(LoanRate.format(rate)) a year") }
                if debt.transactionId != nil { LabeledContent("Original transaction", value: "Linked") }
                if !debt.notes.isEmpty { Text(debt.notes) }
            }
            Section("History") {
                if entries.isEmpty {
                    Text("Nothing recorded yet.").foregroundStyle(Theme.textSecondary)
                } else {
                    ForEach(entries) { e in
                        LabeledContent {
                            Text(e.amountMinorUnits.loanMoney(code)).monospacedDigit()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(e.kind.title)
                                Text(LoanText.day(e.date) + (e.transactionId != nil ? " · Linked transaction" : "") + (e.note.isEmpty ? "" : " · \(e.note)"))
                                    .font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            AskFirstDeleteButton { pendingEntryDelete = e }
                        }
                    }
                }
            }
            Section {
                Button(debt.closedAt == nil ? "Mark as Closed" : "Reopen") {
                    do { try app.liabilities.setDebtClosed(debt.closedAt == nil, debtId: debt.id, now: .now) } catch { errorMessage = error.localizedDescription }
                }
                Button("Delete", role: .destructive) { confirmDelete = true }
            }
        }
        .brandScreen()
        .navigationTitle(debt.counterparty)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Edit") { editing = debt } }
        .sheet(item: $entryKind) { PersonalDebtEntryView(debt: debt, kind: $0, remainingMinorUnits: balance.remainingMinorUnits) }
        .sheet(item: $editing) { PersonalDebtEditorView(route: .edit($0)) }
        .alert("Delete This Record?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                do {
                    try app.liabilities.deleteDebt(id: debt.id)
                    dismiss()
                } catch { errorMessage = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its history is deleted. Linked transactions are kept and count by their type again.")
        }
    }
}

// MARK: Editors

enum PersonalDebtRoute: Identifiable {
    /// With a transaction, the record takes its amount, date and currency and the transaction is marked as lent or borrowed.
    case new(direction: PersonalDebtDirection, currencyCode: String, transaction: TransactionRecord?)
    case edit(PersonalDebtRecord)

    var id: String {
        switch self {
        case .new(let d, _, let t): "new-\(d.rawValue)-\(t?.id.uuidString ?? "")"
        case .edit(let d): d.id.uuidString
        }
    }
}

struct PersonalDebtEditorView: View {
    let route: PersonalDebtRoute
    var onSaved: () -> Void = {}
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var amountText = ""
    @State private var currencyCode = CurrencyMath.defaultCode
    @State private var date = Date.now
    @State private var hasDue = false
    @State private var dueDate = Date.now
    @State private var rateText = ""
    @State private var notes = ""
    @State private var message: String?
    @State private var loaded = false

    private var direction: PersonalDebtDirection {
        switch route {
        case .new(let d, _, _): d
        case .edit(let d): d.direction
        }
    }

    /// The amount, date and currency come from a linked transaction and are changed by editing that transaction.
    private var lockedToTransaction: Bool {
        switch route {
        case .new(_, _, let t): t != nil
        case .edit(let d): d.transactionId != nil
        }
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    TextField(direction == .lent ? "Who did you lend it to?" : "Who did you borrow it from?", text: $name)
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("personalDebt.name")
                    if lockedToTransaction {
                        LabeledContent("Amount", value: (CurrencyMath.parseTyped(amountText, currencyCode: currencyCode) ?? 0).loanMoney(currencyCode))
                        LabeledContent("Date", value: LoanText.day(date))
                    } else {
                        TextField("Amount", text: $amountText).keyboardType(.decimalPad).monospacedDigit()
                            .accessibilityIdentifier("personalDebt.amount")
                        Picker("Currency", selection: $currencyCode) {
                            ForEach(CurrencyMath.choices(including: currencyCode), id: \.self) { Text($0).tag($0) }
                        }
                        DateRow("Date", date: $date, in: ...Date.now)
                    }
                } footer: {
                    Text(footer)
                }
                Section("Optional") {
                    Toggle("Has a due date", isOn: $hasDue)
                    if hasDue { DatePicker("Due", selection: $dueDate, in: date..., displayedComponents: .date) }
                    LabeledContent("Agreed yearly interest") {
                        TextField("%", text: $rateText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                            .accessibilityLabel("Agreed yearly interest")
                    }
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(1...4)
                }
                if let message {
                    Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                }
            }
            .keepsTyping([name, amountText, rateText, notes])
            .navigationTitle(direction.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("personalDebt.save") }
            }
            .onAppear(perform: load)
        }
    }

    private var footer: String {
        if lockedToTransaction {
            return "The amount and date come from the linked transaction. That transaction stops counting as \(direction == .lent ? "spending" : "income")."
        }
        return direction == .lent
            ? "This records that the money is owed to you. It doesn't add a transaction; to take the money out of spending, open the transaction that paid it and choose “Money I lent”."
            : "This records that you owe the money. It doesn't add income or a deposit; if the money arrived as a transaction, open it and choose “Money I borrowed”."
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        switch route {
        case .new(_, let code, let t):
            currencyCode = t?.currencyCode ?? code
            if let t {
                amountText = TransactionDraft.editableAmount(t.amountMinorUnits, currencyCode: t.currencyCode)
                date = t.transactionDate
                name = t.merchant ?? ""
            }
        case .edit(let d):
            name = d.counterparty
            amountText = TransactionDraft.editableAmount(d.originalMinorUnits, currencyCode: d.currencyCode)
            currencyCode = d.currencyCode
            date = d.date
            hasDue = d.dueDate != nil
            dueDate = d.dueDate ?? d.date
            rateText = d.rateMilliPercent.map { LoanRate.format($0).replacingOccurrences(of: "%", with: "") } ?? ""
            notes = d.notes
        }
    }

    private func save() {
        message = nil
        guard let amount = CurrencyMath.parseTyped(amountText, currencyCode: currencyCode), amount > 0 else { message = "Enter an amount above zero."; return }
        var rate: Int?
        let r = rateText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !r.isEmpty {
            guard let parsed = LoanRate.parse(r) else { message = LiabilityError.invalidRate.errorDescription; return }
            rate = parsed
        }
        do {
            switch route {
            case .new(let direction, _, let t):
                try app.liabilities.createDebt(PersonalDebtRecord(direction: direction, counterparty: name, originalMinorUnits: amount,
                                                                  currencyCode: currencyCode, date: date, dueDate: hasDue ? dueDate : nil,
                                                                  rateMilliPercent: rate, notes: notes, transactionId: t?.id, createdAt: .now), now: .now)
            case .edit(var d):
                d.counterparty = name
                d.originalMinorUnits = amount
                d.currencyCode = currencyCode
                d.date = date
                d.dueDate = hasDue ? dueDate : nil
                d.rateMilliPercent = rate
                d.notes = notes
                try app.liabilities.updateDebt(d, now: .now)
            }
            onSaved()
            dismiss()
        } catch { message = error.localizedDescription }
    }
}

/// Adds a repayment, interest, an increase or a forgiven amount by hand (no transaction is created). To link a
/// transaction that is already recorded, open that transaction and choose its purpose.
struct PersonalDebtEntryView: View {
    let debt: PersonalDebtRecord
    let kind: PersonalDebtEntryKind
    let remainingMinorUnits: Int64
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @State private var date = Date.now
    @State private var note = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    TextField("Amount", text: $amountText).keyboardType(.decimalPad).monospacedDigit()
                        .accessibilityIdentifier("personalDebtEntry.amount")
                    if kind == .repayment {
                        Button("Whole amount (\(remainingMinorUnits.loanMoney(debt.currencyCode)))") {
                            amountText = TransactionDraft.editableAmount(remainingMinorUnits, currencyCode: debt.currencyCode)
                        }
                    }
                    DateRow("Date", date: $date, in: ...Date.now)
                    TextField("Note (optional)", text: $note)
                } footer: {
                    Text(footer)
                }
                if let message {
                    Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                }
            }
            .keepsTyping([amountText, note])
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("personalDebtEntry.save") }
            }
        }
    }

    private var footer: String {
        switch kind {
        case .repayment:
            "This lowers what is owed and adds no transaction. If the money is already recorded as a transaction, open that transaction and choose its purpose instead, so it is counted once."
        case .interest: "Interest doesn't change what is owed."
        case .increase: "This raises what is owed on the same record."
        case .forgiven: "This lowers what is owed without any money moving."
        }
    }

    private func save() {
        message = nil
        guard let amount = CurrencyMath.parseTyped(amountText, currencyCode: debt.currencyCode), amount > 0 else { message = "Enter an amount above zero."; return }
        do {
            try app.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debt.id, kind: kind, amountMinorUnits: amount, date: date, note: note,
                                                                     createdAt: .now), now: .now)
            dismiss()
        } catch { message = error.localizedDescription }
    }
}
