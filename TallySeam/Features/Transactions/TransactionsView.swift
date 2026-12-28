import SwiftUI
import SwiftData

struct TransactionsView: View {
    @Environment(AppContainer.self) private var app
    // Animated, so a confirmed delete removes its row once, after the delete is saved.
    @Query(sort: \MoneyTransaction.transactionDate, order: .reverse, animation: .default) private var transactions: [MoneyTransaction]
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query private var settings: [AppSettings]
    @Query private var classifications: [TransactionClassification]

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// The transaction that is open: beside the list where there is room, otherwise over it.
    @State private var selected: UUID?
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var topColumn = NavigationSplitViewColumn.sidebar
    @State private var filter = TransactionFilter()
    @State private var showFilters = false
    @State private var editorRoute: TransactionEditorRoute?
    @State private var capture = FinancialInboxCapture()
    @State private var pendingDelete: TransactionRecord?
    @State private var errorMessage: String?
    @State private var deleteFailure: String?

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    private var sheetIsOpen: Bool { app.quickCapture != nil || editorRoute != nil || showFilters }

    private var filtered: [MoneyTransaction] {
        // Search and bounds are worked out once per pass, and only stored fields are read.
        let prepared = PreparedTransactionFilter(filter)
        guard prepared.isActive else { return transactions }
        return transactions.filter { prepared.matches($0) }
    }

    /// Groups by calendar day, newest first.
    private func sections(_ items: [MoneyTransaction]) -> [(day: Date, items: [MoneyTransaction])] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: items) { cal.startOfDay(for: $0.transactionDate) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0] ?? []) }
    }

    var body: some View {
        // One list and one open transaction, also while iPhone Duo opens or closes: what is typed in a sheet of either stays.
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $topColumn) {
            list
                .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 420)
        } detail: {
            NavigationStack {
                if let selected {
                    TransactionDetailView(transactionID: selected)
                } else if transactions.isEmpty {
                    // The list says it already.
                    Theme.background.ignoresSafeArea()
                } else {
                    ContentUnavailableView("No Transaction Selected", systemImage: "list.bullet.rectangle",
                                           description: Text("Choose one from the list to see it here."))
                        // A sheet beside the fold covers half of it, and there is nothing to choose until the sheet closes.
                        .opacity(sheetIsOpen ? 0 : 1)
                        .brandScreen()
                }
            }
            // Its own identity, so nothing of the one shown before stays, nor a screen opened from it.
            .id(selected)
        }
        .navigationSplitViewStyle(.balanced)
        // A deleted transaction closes, wherever it was deleted.
        .onChange(of: transactions.count) { _, _ in
            if let id = selected, !transactions.contains(where: { $0.id == id }) { selected = nil }
        }
        .sheet(item: $editorRoute) { route in TransactionEditorView(route: route) }
        .financialInboxCapture($capture, currency: currency)
        .sheet(isPresented: $showFilters) { TransactionFilterView(filter: $filter) }
        .deleteFailureNotice($deleteFailure)
        .alert("Delete Transaction?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), presenting: pendingDelete) { r in
            Button("Delete", role: .destructive) { delete(r) }
            Button("Cancel", role: .cancel) {}
        } message: { r in
            Text("\(Self.listName(of: r)), \(CurrencyMath.format(r.amountMinorUnits, currencyCode: r.currencyCode)). This can't be undone.")
        }
        .alert("Something Went Wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    private var list: some View {
        let categoryByID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        let purposes = purposeByTransaction
        let items = filtered
        return Group {
            if transactions.isEmpty {
                EmptyStateView(title: "No Transactions",
                               systemImage: "list.bullet.rectangle",
                               message: "Record income and expenses to see them here. Everything stays on this iPhone.",
                               actionTitle: "Add Transaction") { app.presentQuickCapture() }
            } else if items.isEmpty {
                if filter.hasActiveFilters {
                    EmptyStateView(title: "No Matches", systemImage: "line.3.horizontal.decrease.circle",
                                   message: "No transactions match the current filters.",
                                   actionTitle: "Clear Filters") { filter = TransactionFilter(searchText: filter.searchText) }
                } else {
                    ContentUnavailableView.search(text: filter.searchText)
                }
            } else {
                BrandSelectionList(selection: $selected) {
                    ForEach(sections(items), id: \.day) { section in
                        Section(section.day.formatted(date: .abbreviated, time: .omitted)) {
                            ForEach(section.items) { t in
                                row(t, category: t.categoryId.flatMap { categoryByID[$0] }, purpose: purposes[t.id])
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .brandScreen()
        // "No Transactions" would be wrong when they can't be read.
        .unavailable(when: RecordsRead.failed(_transactions.fetchError))
        .screenTitle("Transactions")
        .searchable(text: $filter.searchText, prompt: "Merchant or title")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { showFilters = true } label: {
                    Label("Filters", systemImage: filter.hasActiveFilters ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .accessibilityLabel(filter.hasActiveFilters ? "Filters, active" : "Filters")
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button { app.presentQuickCapture(.new(.expense)) } label: { Label("Quick Add Expense", systemImage: "bolt.fill") }
                    Button { app.presentQuickCapture(.new(.income)) } label: { Label("Quick Add Income", systemImage: "arrow.down.circle") }
                    Button { app.presentQuickCapture(.new(.transfer)) } label: { Label("Transfer", systemImage: "arrow.left.arrow.right") }
                    Button { app.presentQuickCapture(.newObligation(.bill)) } label: { Label("Bill", systemImage: ExpenseKind.bill.symbol) }
                    Button { app.presentQuickCapture(.newObligation(.subscription)) } label: {
                        Label("Subscription", systemImage: ExpenseKind.subscription.symbol)
                    }
                    Button { editorRoute = .new(currencyCode: currency) } label: { Label("Full Editor", systemImage: "square.and.pencil") }
                    if capture.cameraAvailable {
                        Button { capture.start(.camera) } label: { Label("Scan Receipt", systemImage: "doc.viewfinder") }
                    }
                    Button { capture.start(.photoLibrary) } label: { Label("Receipt from Photos", systemImage: "photo") }
                } label: {
                    Label("Add Transaction", systemImage: "plus")
                } primaryAction: {
                    app.presentQuickCapture()
                }
                .accessibilityLabel("Add transaction")
                .accessibilityHint("Opens Quick Add. Touch and hold for more options.")
            }
        }
    }

    /// Each transaction's purpose, so the list says "Loan payment" or "Money lent" instead of a bare "Expense".
    private var purposeByTransaction: [UUID: TransactionPurpose] {
        Dictionary(classifications.map { ($0.transactionId, TransactionPurpose(rawValue: $0.purposeRaw) ?? .unclassified) },
                   uniquingKeysWith: { a, _ in a })
    }

    private func row(_ t: MoneyTransaction, category: SpendingCategory?, purpose: TransactionPurpose?) -> some View {
        let record = t.record
        return NavigationLink(value: t.id) {
            TransactionRow(transaction: t, category: category, purpose: purpose)
        }
        // Marks the open one in the list beside it.
        .listRowBackground(horizontalSizeClass == .regular && selected == t.id ? Theme.surfaceSelected : Theme.surface)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            AskFirstDeleteButton { pendingDelete = record }
        }
        .swipeActions(edge: .leading) {
            Button { app.presentQuickCapture(.repeating(record)) } label: { Label("Repeat", systemImage: "arrow.clockwise") }
                .tint(Theme.brand)
            Button { editorRoute = .duplicate(record) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                .tint(.indigo)
        }
        .contextMenu {
            Button { app.presentQuickCapture(.repeating(record)) } label: { Label("Repeat Today", systemImage: "arrow.clockwise") }
            Button { editorRoute = .edit(record) } label: { Label("Edit", systemImage: "pencil") }
            Button { editorRoute = .duplicate(record) } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            Button(role: .destructive) { pendingDelete = record } label: { Label("Delete", systemImage: "trash") }
        }
    }

    /// The name the row shows first (the merchant when there is one), so the question names the row that was swiped.
    static func listName(of r: TransactionRecord) -> String {
        if let merchant = r.merchant?.trimmingCharacters(in: .whitespacesAndNewlines), !merchant.isEmpty { return merchant }
        return r.title
    }

    /// Deletes after the alert's Delete. The repository saves the delete and its links in one save and rolls back on an
    /// error, so a failed delete leaves the transaction and its row exactly as they were.
    private func delete(_ r: TransactionRecord) {
        pendingDelete = nil
        do { try app.transactions.delete(id: r.id) } catch { deleteFailure = error.localizedDescription }
    }
}

/// A `TransactionFilter` with the search text and date bounds worked out once, matched on a
/// transaction's stored fields so no full record is built per row. Gives the same result as
/// `TransactionFilter.matches(_:calendar:)`.
struct PreparedTransactionFilter: Sendable {
    let filter: TransactionFilter
    let query: String
    let start: Date?
    let end: Date?

    init(_ filter: TransactionFilter, calendar: Calendar = .current) {
        self.filter = filter
        query = filter.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        start = filter.startDate.map { calendar.startOfDay(for: $0) }
        end = filter.endDate.map { calendar.dayRange(containing: $0).end }
    }

    /// False when nothing is set, so every transaction matches.
    var isActive: Bool { filter.hasActiveFilters || !query.isEmpty }

    func matches(_ t: MoneyTransaction) -> Bool {
        matches(type: t.transactionType, categoryId: t.categoryId, paymentMethodId: t.paymentMethodId,
                transferDestinationPaymentMethodId: t.transferDestinationPaymentMethodId,
                date: t.transactionDate, title: t.title, merchant: t.merchant)
    }

    func matches(type: TransactionType, categoryId: UUID?, paymentMethodId: UUID?, transferDestinationPaymentMethodId: UUID?,
                 date: Date, title: String, merchant: String?) -> Bool {
        if !filter.types.isEmpty && !filter.types.contains(type) { return false }
        if let c = filter.categoryId, categoryId != c { return false }
        if let p = filter.paymentMethodId, paymentMethodId != p && transferDestinationPaymentMethodId != p { return false }
        if let start, date < start { return false }
        if let end, date >= end { return false }
        if !query.isEmpty {
            let inTitle = title.localizedCaseInsensitiveContains(query)
            let inMerchant = merchant?.localizedCaseInsensitiveContains(query) ?? false
            if !inTitle && !inMerchant { return false }
        }
        return true
    }
}

struct TransactionFilterView: View {
    @Binding var filter: TransactionFilter
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]

    var body: some View {
        NavigationStack {
            BrandForm {
                Section("Type") {
                    ForEach([TransactionType.expense, .income, .transfer, .adjustment]) { type in
                        Toggle(isOn: Binding(get: { filter.types.contains(type) },
                                             set: { on in if on { filter.types.insert(type) } else { filter.types.remove(type) } })) {
                            Label(type.displayName, systemImage: type.symbol)
                        }
                    }
                }
                Section("Category") {
                    Picker("Category", selection: $filter.categoryId) {
                        Text("Any").tag(UUID?.none)
                        ForEach(categories) { c in Text("\(c.name) (\(c.kind.displayName))").tag(Optional(c.id)) }
                    }
                }
                Section("Payment Method") {
                    Picker("Payment method", selection: $filter.paymentMethodId) {
                        Text("Any").tag(UUID?.none)
                        ForEach(methods) { m in Text(m.name).tag(Optional(m.id)) }
                    }
                }
                Section("Date") {
                    optionalDate("From", $filter.startDate)
                    optionalDate("To", $filter.endDate)
                }
                Section {
                    Button("Clear All Filters", role: .destructive) { filter = TransactionFilter(searchText: filter.searchText) }
                        .disabled(!filter.hasActiveFilters)
                }
            }
            .brandScreen()
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    @ViewBuilder
    private func optionalDate(_ label: String, _ value: Binding<Date?>) -> some View {
        Toggle(label, isOn: Binding(get: { value.wrappedValue != nil },
                                    set: { value.wrappedValue = $0 ? Calendar.current.startOfDay(for: .now) : nil }))
        if let current = value.wrappedValue {
            DatePicker(label, selection: Binding(get: { current }, set: { value.wrappedValue = $0 }), displayedComponents: .date)
                .labelsHidden()
        }
    }
}
