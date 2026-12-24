import SwiftUI
import SwiftData

// MARK: - Shared helpers

private extension Int64 {
    func money(_ code: String) -> String { CurrencyMath.format(self, currencyCode: code) }
}

/// "Sai owes you $20.00" / "You owe Sai $15.00" / "Settled".
enum BalanceText {
    static func text(_ name: String, _ balance: Int64, _ code: String) -> String {
        if balance > 0 { return "\(name) owes you \(balance.money(code))" }
        if balance < 0 { return "You owe \(name) \(balance.magnitudeClamped.money(code))" }
        return "\(name) · settled"
    }
    static func color(_ balance: Int64) -> Color { balance > 0 ? Theme.income : (balance < 0 ? Theme.expense : Theme.textSecondary) }
}

// MARK: - Home card

/// Money other people owe the person: shared expenses and money lent. Shown on Home only while something is
/// outstanding. The two are kept in different places, so each row opens its own screen.
struct OwedToMeCard: View {
    @Query private var people: [SplitPerson]
    @Query private var shares: [TransactionSplit]
    @Query private var splitLedger: [SplitLedgerEntry]
    @Query private var transactions: [MoneyTransaction]
    @FullLedger private var ledger
    /// Money lent and borrowed is part of net worth, so it is hidden with it. Shared expenses aren't.
    @AppStorage(DisplayPrivacy.hideNetWorthKey) private var hidesNetWorth = false
    let currencyCode: String

    var body: some View {
        let known = Set(people.map(\.id))
        let balances = SplitMath.balances(splits: shares.map(\.value), ledger: splitLedger.map(\.value),
                                          transactions: transactions.map(\.record), currencyCode: currencyCode)
            .filter { known.contains($0.key) && $0.value != 0 }.map(\.value)
        let split = Totals(owedToMe: balances.filter { $0 > 0 }.clampedSum(), iOwe: balances.filter { $0 < 0 }.clampedSum().magnitudeClamped)
        let open = ledger.debts.filter { $0.closedAt == nil && $0.currencyCode == currencyCode }
            .map { (direction: $0.direction, left: PersonalDebtMath.balance($0, entries: ledger.debtEntries).remainingMinorUnits) }
            .filter { $0.left > 0 }
        let lent = Totals(owedToMe: open.filter { $0.direction == .lent }.map(\.left).clampedSum(),
                          iOwe: open.filter { $0.direction == .borrowed }.map(\.left).clampedSum())
        if !split.isEmpty || !lent.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Money Owed to Me").font(.headline).accessibilityAddTraits(.isHeader)
                if !split.isEmpty {
                    NavigationLink { SplitsView() } label: { row("Splits", systemImage: "person.2", split) }
                        .accessibilityIdentifier("home.owed.splits")
                }
                if !lent.isEmpty {
                    NavigationLink { PersonalLendingView() } label: { row("Lent & Borrowed", systemImage: "arrow.left.arrow.right", lent, isHidden: hidesNetWorth) }
                        .accessibilityIdentifier("home.owed.lending")
                }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
        }
    }

    private struct Totals {
        var owedToMe: Int64
        var iOwe: Int64
        var isEmpty: Bool { owedToMe == 0 && iOwe == 0 }
    }

    private func row(_ title: String, systemImage: String, _ t: Totals, isHidden: Bool = false) -> some View {
        HStack {
            AdaptiveRow {
                Label(title, systemImage: systemImage).font(.subheadline)
            } trailing: {
                amounts(t, isHidden: isHidden)
            }
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func amounts(_ t: Totals, isHidden: Bool) -> some View {
        VStack(alignment: .trailing, spacing: 2) {
            if isHidden {
                Text(DisplayPrivacy.mask).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                    .accessibilityLabel(DisplayPrivacy.spokenMask)
            }
            if !isHidden, t.owedToMe > 0 {
                Text(t.owedToMe.money(currencyCode)).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.income)
                    .amountLine()
            }
            if !isHidden, t.iOwe > 0 {
                Text("You owe \(t.iOwe.money(currencyCode))").font(.caption.monospacedDigit()).foregroundStyle(Theme.textSecondary)
            }
        }
    }
}

// MARK: - People and balances

struct SplitsView: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \SplitPerson.name) private var people: [SplitPerson]
    @Query private var shares: [TransactionSplit]
    @Query private var ledger: [SplitLedgerEntry]
    @Query private var transactions: [MoneyTransaction]
    @Query private var settings: [AppSettings]
    @State private var newName = ""
    @State private var paymentRoute: SplitPaymentRoute?
    @State private var errorMessage: String?

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        let balances = SplitMath.openBalances(splits: shares.map(\.value), ledger: ledger.map(\.value),
                                              transactions: transactions.map(\.record), mainCode: currency)
        BrandList {
            Section {
                Text("Split an expense from its transaction screen. Only your share counts in reports and budgets, and money paid back to you isn't counted as income.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            Section("People") {
                ForEach(people.filter(\.isActive)) { p in
                    NavigationLink { SplitPersonView(personID: p.id) } label: {
                        AdaptiveRow {
                            Label(p.name, systemImage: "person.crop.circle")
                        } trailing: {
                            VStack(alignment: .trailing, spacing: 2) {
                                let open = balances[p.id] ?? []
                                if open.isEmpty { Text("settled").foregroundStyle(BalanceText.color(0)) }
                                ForEach(open, id: \.currencyCode) { b in
                                    Text(balanceLabel(b)).foregroundStyle(BalanceText.color(b.minorUnits))
                                }
                            }
                            .font(.subheadline.monospacedDigit())
                        }
                    }
                }
                HStack {
                    TextField("Add a person", text: $newName).submitLabel(.done).onSubmit(addPerson)
                    Button("Add", action: addPerson).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            if !people.filter(\.isActive).isEmpty {
                Section {
                    Button { paymentRoute = .new(personId: nil) } label: { Label("Record a Payment or IOU", systemImage: "arrow.left.arrow.right") }
                }
            }
        }
        .brandScreen()
        .unavailable(when: RecordsRead.failed(_people.fetchError, _shares.fetchError, _ledger.fetchError, _transactions.fetchError))
        .navigationTitle("Splits")
        .sheet(item: $paymentRoute) { SplitPaymentView(route: $0) }
        .alert("Couldn't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    private func balanceLabel(_ b: SplitBalance) -> String {
        b.minorUnits > 0 ? "owes you \(b.minorUnits.money(b.currencyCode))" : "you owe \(b.minorUnits.magnitudeClamped.money(b.currencyCode))"
    }

    private func addPerson() {
        do { try app.splits.addPerson(name: newName); newName = "" } catch { errorMessage = error.localizedDescription }
    }
}

/// One person: balance, shared expenses and payments.
struct SplitPersonView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query private var match: [SplitPerson]
    @Query private var shares: [TransactionSplit]
    @Query(sort: \SplitLedgerEntry.date, order: .reverse) private var ledger: [SplitLedgerEntry]
    @Query private var transactions: [MoneyTransaction]
    @Query private var settings: [AppSettings]
    @State private var paymentRoute: SplitPaymentRoute?
    @State private var renaming = false
    @State private var name = ""
    @State private var errorMessage: String?
    @State private var pendingEntryDelete: SplitLedgerEntry?
    @State private var deleteFailure: String?
    private let personID: UUID

    init(personID: UUID) {
        self.personID = personID
        _match = Query(filter: #Predicate<SplitPerson> { $0.id == personID })
    }

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        if let p = match.first {
            content(p)
        } else {
            ContentUnavailableView("Person Removed", systemImage: "person.slash")
        }
    }

    private func content(_ p: SplitPerson) -> some View {
        let mine = shares.filter { $0.personId == p.id }
        let entries = ledger.filter { $0.personId == p.id }
        let byId = Dictionary(transactions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let open = SplitMath.openBalances(splits: mine.map(\.value), ledger: entries.map(\.value),
                                          transactions: transactions.map(\.record), mainCode: currency)[p.id] ?? []
        return BrandList {
            Section {
                ForEach(open.isEmpty ? [SplitBalance(minorUnits: 0, currencyCode: currency)] : open, id: \.currencyCode) { b in
                    Text(BalanceText.text(p.name, b.minorUnits, b.currencyCode))
                        .font(.title3.weight(.semibold)).foregroundStyle(BalanceText.color(b.minorUnits))
                }
                Button { paymentRoute = .new(personId: p.id) } label: { Label("Record a Payment or IOU", systemImage: "arrow.left.arrow.right") }
            }
            Section("Shared Expenses") {
                let rows: [(TransactionSplit, MoneyTransaction)] = mine.compactMap { s -> (TransactionSplit, MoneyTransaction)? in
                    byId[s.transactionId].map { (s, $0) }
                }.sorted { $0.1.transactionDate > $1.1.transactionDate }
                if rows.isEmpty { Text("No shared expenses yet.").foregroundStyle(Theme.textSecondary) }
                ForEach(rows, id: \.0.id) { row in
                    let s = row.0, t = row.1
                    NavigationLink { TransactionDetailView(transactionID: t.id) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(t.merchant ?? t.title).titleLine()
                                Text(t.transactionDate.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Text("\(s.shareMinorUnits.money(t.currencyCode)) of \(t.amountMinorUnits.money(t.currencyCode))")
                                .font(.subheadline.monospacedDigit()).foregroundStyle(Theme.textSecondary)
                        }
                    }
                }
            }
            Section("Payments and IOUs") {
                if entries.isEmpty { Text("Nothing recorded yet.").foregroundStyle(Theme.textSecondary) }
                ForEach(entries) { e in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(e.kind.displayName)
                            Text([e.date.formatted(date: .abbreviated, time: .omitted), e.note, e.linkedTransactionId == nil ? nil : "linked to a transaction"]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Text(e.amountMinorUnits.money(e.currencyCode)).monospacedDigit()
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        AskFirstDeleteButton { pendingEntryDelete = e }
                    }
                }
            }
            Section {
                Button("Rename") { name = p.name; renaming = true }
                Button("Remove from Lists", role: .destructive) {
                    do { try app.splits.archivePerson(p); dismiss() } catch { errorMessage = error.localizedDescription }
                }
            } footer: {
                Text("Removing hides \(p.name) from pickers. Shared expenses and payments are kept.")
            }
        }
        .brandScreen()
        .navigationTitle(p.name)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $paymentRoute) { SplitPaymentView(route: $0) }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") { do { try app.splits.renamePerson(p, to: name) } catch { errorMessage = error.localizedDescription } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Couldn't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .deleteFailureNotice($deleteFailure)
        .askFirstDelete("Delete This Entry?", item: $pendingEntryDelete) { e in
            "\(e.kind.displayName), \(e.amountMinorUnits.money(e.currencyCode)), \(e.date.formatted(date: .abbreviated, time: .omitted)). The balance with \(p.name) is worked out again without it."
        } perform: { e in
            do { try app.splits.deleteEntry(e) } catch { deleteFailure = error.localizedDescription }
        }
    }
}

// MARK: - Record a payment or IOU

enum SplitPaymentRoute: Identifiable {
    case new(personId: UUID?)
    var id: String {
        switch self {
        case .new(let p): p?.uuidString ?? "new"
        }
    }
}

struct SplitPaymentView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SplitPerson.name) private var people: [SplitPerson]
    @Query(sort: \MoneyTransaction.transactionDate, order: .reverse) private var transactions: [MoneyTransaction]
    @Query private var ledger: [SplitLedgerEntry]
    @Query private var settings: [AppSettings]
    @State private var personId: UUID?
    @State private var kind: SplitLedgerKind = .theyPaidMe
    @State private var amountText = ""
    @State private var date = Date.now
    @State private var note = ""
    @State private var linkedId: UUID?
    @State private var errorMessage: String?

    init(route: SplitPaymentRoute) {
        if case .new(let p) = route { _personId = State(initialValue: p) }
    }

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    private var amount: Int64? { CurrencyMath.parseTyped(amountText, currencyCode: currency) }

    /// Transactions this payment could be: money in for "they paid me", money out for "I paid them".
    private var linkCandidates: [MoneyTransaction] {
        let used = Set(ledger.compactMap(\.linkedTransactionId))
        let type: TransactionType? = kind == .theyPaidMe ? .income : (kind == .iPaidThem ? .expense : nil)
        guard let type else { return [] }
        return transactions.filter { $0.transactionType == type && $0.currencyCode == currency && !used.contains($0.id) }.prefix(40).map { $0 }
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    Picker("Person", selection: $personId) {
                        Text("Choose").tag(UUID?.none)
                        ForEach(people.filter(\.isActive)) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    Picker("What happened", selection: $kind) {
                        ForEach(SplitLedgerKind.allCases) { Text($0.displayName).tag($0) }
                    }
                    LabeledContent("Amount (\(currency))") {
                        TextField("0", text: $amountText).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    DateRow("Date", date: $date)
                    TextField("Note (optional)", text: $note)
                } footer: {
                    switch kind {
                    case .theyPaidMe: Text("Lowers what they owe you.")
                    case .iPaidThem: Text("Lowers what you owe them.")
                    case .iOwe: Text("They paid for something of yours. Your share counts as spending when you pay them back.")
                    }
                }
                if kind != .iOwe {
                    Section {
                        Picker("Transaction", selection: $linkedId) {
                            Text("None").tag(UUID?.none)
                            ForEach(linkCandidates) { t in
                                Text("\(t.transactionDate.formatted(date: .abbreviated, time: .omitted)) · \(t.merchant ?? t.title) · \(t.amountMinorUnits.money(t.currencyCode))")
                                    .tag(UUID?.some(t.id))
                            }
                        }
                    } header: { Text("Link to a Transaction") } footer: {
                        Text(kind == .theyPaidMe
                             ? "Pick the Zelle or transfer you received, so it isn't counted as income."
                             : "Pick the payment you made, if it's recorded.")
                    }
                }
            }
            .brandScreen()
            .keepsTyping([amountText, note])
            .navigationTitle("Record Payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(personId == nil || amount == nil) }
            }
            .onChange(of: kind) { _, _ in linkedId = nil }
            .onChange(of: linkedId) { _, id in
                if amountText.isEmpty, let t = transactions.first(where: { $0.id == id }) {
                    amountText = TransactionDraft.editableAmount(t.amountMinorUnits, currencyCode: t.currencyCode)
                }
            }
            .alert("Couldn't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func save() {
        guard let personId, let amount else { return }
        do {
            try app.splits.record(kind: kind, personId: personId, amountMinorUnits: amount, currencyCode: currency, date: date,
                                  note: note, linkedTransactionId: kind == .iOwe ? nil : linkedId)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}

// MARK: - Split an expense

struct SplitEditorView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SplitPerson.name) private var people: [SplitPerson]
    let transaction: TransactionRecord
    @State private var selected: Set<UUID> = []
    @State private var includeMe = true
    @State private var equal = true
    @State private var customText: [UUID: String] = [:]
    @State private var newName = ""
    @State private var loaded = false
    @State private var errorMessage: String?

    /// What the person chose or typed.
    private struct Choices: Equatable {
        var selected: Set<UUID>
        var includeMe: Bool
        var equal: Bool
        var customText: [UUID: String]
        var newName: String
    }
    private var choices: Choices { Choices(selected: selected, includeMe: includeMe, equal: equal, customText: customText, newName: newName) }

    private var code: String { transaction.currencyCode }
    private var chosen: [SplitPerson] { people.filter { selected.contains($0.id) } }

    /// Other people's shares, or nil while the custom amounts don't make sense.
    private var shares: [UUID: Int64]? {
        if equal {
            let count = chosen.count + (includeMe ? 1 : 0)
            let all = SplitMath.equalShares(total: transaction.amountMinorUnits, count: count)
            guard !all.isEmpty else { return [:] }
            // The user takes the first (possibly one cent larger) share; others split the rest in order.
            let theirs = includeMe ? Array(all.dropFirst()) : all
            return Dictionary(uniqueKeysWithValues: zip(chosen.map(\.id), theirs))
        }
        var out: [UUID: Int64] = [:]
        for p in chosen {
            guard let v = CurrencyMath.parseTyped(customText[p.id] ?? "", currencyCode: code) else { return nil }
            out[p.id] = v
        }
        return SplitMath.sharesFit(Array(out.values), within: transaction.amountMinorUnits) ? out : nil
    }

    /// An empty or unreadable amount isn't too much money.
    private var lacksAnAmount: Bool {
        !equal && chosen.contains { CurrencyMath.parseTyped(customText[$0.id] ?? "", currencyCode: code) == nil }
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    LabeledContent("Expense", value: transaction.merchant ?? transaction.title)
                    LabeledContent("Total", value: transaction.amountMinorUnits.money(code))
                }
                Section("Split With") {
                    ForEach(people.filter { $0.isActive || selected.contains($0.id) }) { p in
                        Button { toggle(p.id) } label: {
                            HStack {
                                Image(systemName: selected.contains(p.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(p.id) ? Theme.brand : Theme.textSecondary)
                                    .accessibilityHidden(true)
                                Text(p.name).foregroundStyle(Theme.textPrimary)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(selected.contains(p.id) ? .isSelected : [])
                    }
                    HStack {
                        TextField("Add a person", text: $newName).submitLabel(.done).onSubmit(addPerson)
                        Button("Add", action: addPerson).disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if !chosen.isEmpty {
                    Section {
                        Picker("How", selection: $equal) {
                            Text("Equally").tag(true)
                            Text("By amount").tag(false)
                        }
                        .pickerStyle(.segmented)
                        if equal { Toggle("Include me", isOn: $includeMe) }
                        ForEach(chosen) { p in
                            if equal {
                                LabeledContent(p.name, value: (shares?[p.id] ?? 0).money(code))
                            } else {
                                LabeledContent(p.name) {
                                    TextField("0", text: Binding(get: { customText[p.id] ?? "" }, set: { customText[p.id] = $0 }))
                                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                                }
                            }
                        }
                        if let s = shares {
                            LabeledContent("Your share", value: SplitMath.myShare(amount: transaction.amountMinorUnits, others: Array(s.values)).money(code))
                                .fontWeight(.semibold)
                        } else {
                            Text(lacksAnAmount ? "Enter an amount for each person." : "Other people's shares add up to more than the total.").font(.footnote).foregroundStyle(Theme.expense)
                        }
                    } footer: {
                        Text("Only your share counts in reports and budgets. The full amount stays on the transaction so it still matches your statement.")
                    }
                }
            }
            .brandScreen()
            .keepsTyping(choices)
            .navigationTitle("Split Expense")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(shares == nil || !loaded) }
            }
            .onAppear(perform: load)
            .alert("Couldn't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func toggle(_ id: UUID) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    private func addPerson() {
        do { let p = try app.splits.addPerson(name: newName); selected.insert(p.id); newName = "" }
        catch { errorMessage = error.localizedDescription }
    }

    /// Opens an existing split as custom amounts so nothing shifts by a cent.
    private func load() {
        guard !loaded else { return }
        let existing: [TransactionSplit]
        do {
            existing = try app.splits.shares(for: transaction.id)
        } catch {
            // Without the saved split, Save would replace it unseen. Save stays off.
            errorMessage = "The split saved for this expense can't be read right now, so it can't be changed. Try again later."
            return
        }
        loaded = true
        guard !existing.isEmpty else { return }
        selected = Set(existing.map(\.personId))
        equal = false
        for s in existing { customText[s.personId] = TransactionDraft.editableAmount(s.shareMinorUnits, currencyCode: code) }
    }

    private func save() {
        guard let s = shares else { return }
        do { try app.splits.setSplit(transaction: transaction, shares: s); dismiss() } catch { errorMessage = error.localizedDescription }
    }
}

/// The split on a transaction's detail screen.
struct TransactionSplitSection: View {
    @Environment(AppContainer.self) private var app
    @Query private var shares: [TransactionSplit]
    @Query private var people: [SplitPerson]
    let record: TransactionRecord
    @State private var editing = false
    @State private var errorMessage: String?

    init(record: TransactionRecord) {
        self.record = record
        let id = record.id
        _shares = Query(filter: #Predicate<TransactionSplit> { $0.transactionId == id })
    }

    var body: some View {
        if record.transactionType == .expense && !record.isRefund {
            Section("Split") {
                if shares.isEmpty {
                    Button { editing = true } label: { Label("Split This Expense", systemImage: "person.2") }
                } else {
                    let names = Dictionary(people.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
                    LabeledContent("Your share",
                                   value: SplitMath.myShare(amount: record.amountMinorUnits, others: shares.map(\.shareMinorUnits)).money(record.currencyCode))
                    ForEach(shares) { s in
                        LabeledContent(names[s.personId] ?? "Someone", value: s.shareMinorUnits.money(record.currencyCode))
                    }
                    Button("Edit Split") { editing = true }
                    Button("Remove Split", role: .destructive) {
                        do { try app.splits.removeSplit(transactionId: record.id) } catch { errorMessage = error.localizedDescription }
                    }
                }
            }
            .sheet(isPresented: $editing) { SplitEditorView(transaction: record) }
            .alert("Couldn't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }
}
