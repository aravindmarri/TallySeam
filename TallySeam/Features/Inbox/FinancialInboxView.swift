import SwiftUI
import SwiftData
import PhotosUI

/// The Financial Inbox as a sheet from Home (inside the app lock; the privacy shield covers it).
struct FinancialInboxSheet: View {
    @Environment(\.dismiss) private var dismiss
    let route: FinancialInboxRoute

    var body: some View {
        NavigationStack {
            FinancialInboxView(filter: route.filter)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}

/// "Capture now. Review later. Record once." Everything waiting for a decision, in one list. Opening it
/// only reads: nothing is created, changed or deleted until the user acts on one item, and each action
/// goes through the existing receipt, statement, transaction or draft flow.
struct FinancialInboxView: View {
    @Environment(AppContainer.self) private var app
    @Query private var settings: [AppSettings]
    /// When set, only items whose payment happened on this day (from a Daily Tally review).
    var day: DayKey?

    @State private var model = FinancialInboxModel()
    @State private var filter: FinancialInboxService.Filter
    @State private var sort: FinancialInboxService.Sort = .priority
    @State private var search = ""
    @State private var selecting = false
    @State private var selection = Set<String>()
    @State private var pendingBatch: FinancialInboxBatch.Operation?
    @State private var resultMessage: String?
    @State private var confirmSuggestAgain = false
    @State private var capture = FinancialInboxCapture()

    init(filter: FinancialInboxService.Filter = .all, day: DayKey? = nil) {
        self.day = day
        _filter = State(initialValue: filter)
    }

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    /// Pairs marked "Not a Duplicate" on this iPhone.
    private var setAsideCount: Int { app.inboxDismissals.all.count }

    private var allItems: [FinancialInboxItem] {
        let items = model.snapshot?.items ?? []
        guard let day else { return items }
        return items.filter { $0.transactionDay == day }
    }

    private var shown: [FinancialInboxItem] {
        FinancialInboxService.sort(FinancialInboxService.filter(allItems, filter: filter, search: search), by: sort)
    }

    var body: some View {
        let items = shown
        let groups = FinancialInboxService.recentAndOlder(items, now: .now, calendar: app.finance.calendar)
        let isEmpty = model.snapshot != nil && allItems.isEmpty
        List(selection: selecting ? $selection : nil) {
            Group {
                // The empty state carries its own headline, so the summary isn't repeated above it.
                if !isEmpty { summarySection }
                if model.loadFailed { failureSection }
                if isEmpty {
                    emptySection
                } else if model.snapshot != nil {
                    filterSection
                    if items.isEmpty {
                        Section { Text("Nothing matches. Try another filter or search.").foregroundStyle(Theme.textSecondary) }
                    }
                    if !groups.recent.isEmpty { itemSection(day == nil ? "Recent" : "This day", groups.recent) }
                    if !groups.older.isEmpty { itemSection("Older", groups.older) }
                } else if !model.loadFailed {
                    Section { ProgressView().frame(maxWidth: .infinity).accessibilityLabel("Reading your inbox") }
                }
                // Derived from loans and debts: transactions where a stored fact suggests a purpose. Not inbox items.
                if day == nil && !selecting && search.isEmpty { PurposeReviewSection() }
            }
            .listRowBackground(Theme.surface)
        }
        .environment(\.editMode, .constant(selecting ? .active : .inactive))
        .searchable(text: $search, prompt: "Search the inbox")
        .brandScreen()
        .readableWidth()
        .navigationTitle(day == nil ? "Financial Inbox" : "Inbox for this day")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) { if selecting { batchBar } }
        .task(id: model.key(app)) { model.refresh(app: app) }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in model.generation &+= 1 }
        .onReceive(NotificationCenter.default.publisher(for: FinancialInboxDismissals.didChange)) { _ in model.generation &+= 1 }
        .financialInboxCapture($capture, currency: currency, day: day)
        .alert(batchTitle, isPresented: Binding(get: { pendingBatch != nil }, set: { if !$0 { pendingBatch = nil } })) {
            if let op = pendingBatch {
                Button(batchButtonTitle(op), role: .destructive) { runBatch(op) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text(batchMessage) }
        .alert("Suggest them again?", isPresented: $confirmSuggestAgain) {
            Button("Suggest Again") { app.inboxDismissals.removeAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(setAsideCount == 1 ? "The pair you marked as not a duplicate is suggested again if it still looks like one. Nothing is changed or deleted."
                                    : "The \(setAsideCount) pairs you marked as not duplicates are suggested again if they still look like one. Nothing is changed or deleted.")
        }
        .alert("Financial Inbox", isPresented: Binding(get: { resultMessage != nil }, set: { if !$0 { resultMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(resultMessage ?? "") }
    }

    // MARK: Sections

    private var summarySection: some View {
        Section {
            if let s = model.snapshot?.summary {
                VStack(alignment: .leading, spacing: 4) {
                    Text(day == nil ? s.headline : dayHeadline).font(.title3.weight(.semibold))
                    if day == nil, let detail = s.detail { Text(detail).font(.subheadline).foregroundStyle(Theme.textSecondary) }
                    if day == nil, s.openStatementLines > 0 {
                        Text(s.statementsWithOpenLines == 1
                             ? "Includes 1 statement with \(s.openStatementLines) line\(s.openStatementLines == 1 ? "" : "s") to decide."
                             : "Includes \(s.statementsWithOpenLines) statements with \(s.openStatementLines) lines to decide.")
                            .font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .padding(.vertical, 4)
            }
        }
    }

    private var dayHeadline: String {
        let n = allItems.filter(\.isActionable).count
        return n == 0 ? "Nothing waiting for this day." : (n == 1 ? "1 item for this day" : "\(n) items for this day")
    }

    private var failureSection: some View {
        Section {
            Label("The inbox couldn't be read just now. Nothing was changed.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(Theme.warning)
            Button("Try Again") {
                model.invalidate()
                model.refresh(app: app)
            }
        }
    }

    private var emptySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "tray").font(.system(size: 36)).foregroundStyle(Theme.brand).accessibilityHidden(true)
                Text(day == nil ? "You're all caught up." : "Nothing waiting for this day.").font(.headline)
                Text("Capture something whenever you're ready.").font(.subheadline).foregroundStyle(Theme.textSecondary)
                Text("An empty inbox means nothing is waiting here. It doesn't check that your records are complete or reconciled.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
            if day == nil { addMenu }
        }
    }

    private var filterSection: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(FinancialInboxService.applicableFilters(allItems)) { f in
                        let selected = f == filter
                        Button { filter = f } label: {
                            Text(f.title)
                                .font(.subheadline.weight(selected ? .semibold : .regular))
                                .padding(.horizontal, 12)
                                .frame(minHeight: 36)
                                .background(selected ? Theme.brand.opacity(0.18) : Theme.surfaceSelected, in: Capsule())
                                .foregroundStyle(selected ? Theme.brand : Theme.textPrimary)
                                .frame(minHeight: ControlHeight.minTap)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 2)
            }
            .ownScrollMargins()
            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
        }
    }

    private func itemSection(_ title: String, _ items: [FinancialInboxItem]) -> some View {
        Section(title) {
            ForEach(items) { item in
                if selecting {
                    FinancialInboxRow(item: item)
                        .tag(item.id)
                        .selectionDisabled(!isBatchEligible(item))
                } else {
                    NavigationLink { FinancialInboxDetailView(itemId: item.id, model: model, order: shown) } label: {
                        FinancialInboxRow(item: item)
                    }
                }
            }
        }
    }

    // MARK: Toolbar and adding

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if day == nil && !selecting { addMenu }
            Menu {
                Picker("Sort", selection: $sort) {
                    ForEach(FinancialInboxService.Sort.allCases) { Text($0.title).tag($0) }
                }
                if allItems.contains(where: isBatchEligible) {
                    Button(selecting ? "Done Selecting" : "Select") {
                        selecting.toggle()
                        selection = []
                    }
                }
                if day == nil && !selecting && setAsideCount > 0 {
                    Button { confirmSuggestAgain = true } label: { Label("Suggest Set-Aside Duplicates Again", systemImage: "arrow.uturn.backward") }
                }
            } label: {
                Label("Sort and Select", systemImage: "ellipsis.circle")
            }
            .accessibilityLabel("Sort and select")
        }
    }

    /// Only ways of adding that work today. Later sources are never offered.
    private var addMenu: some View {
        Menu {
            ForEach(FinancialInboxCaptureMethod.available.filter { $0 != .camera || capture.cameraAvailable }, id: \.self) { m in
                Button { capture.start(m) } label: { Label(m.title, systemImage: m.systemImage) }
            }
        } label: {
            Label("Add to Inbox", systemImage: "plus")
        }
        .disabled(capture.isProcessing)
    }

    // MARK: Batch

    private func isBatchEligible(_ item: FinancialInboxItem) -> Bool {
        [FinancialInboxBatch.Operation.discardReceipts, .removeFiles, .notDuplicates, .discardDrafts, .removeScreenshots, .removeSharedFiles]
            .contains { FinancialInboxBatch.isEligible(item, for: $0) }
    }

    private var selectedItems: [FinancialInboxItem] { allItems.filter { selection.contains($0.id) } }

    private func count(_ op: FinancialInboxBatch.Operation) -> Int { selectedItems.filter { FinancialInboxBatch.isEligible($0, for: op) }.count }

    private var batchBar: some View {
        let ops: [FinancialInboxBatch.Operation] = [.discardReceipts, .discardDrafts, .removeFiles, .removeScreenshots, .removeSharedFiles, .notDuplicates]
            .filter { count($0) > 0 }
        return VStack(spacing: 8) {
            if ops.isEmpty {
                Text("Select receipts, unfinished entries, files, screenshots, shared files or possible duplicates. Recording always happens one item at a time.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
            }
            ForEach(ops, id: \.self) { op in
                Button(role: op == .notDuplicates || op == .removeFiles || op == .removeScreenshots ? nil : .destructive) { pendingBatch = op } label: {
                    Text(batchButtonTitle(op))
                }
                .buttonStyle(.tally(.secondary))
            }
        }
        .padding()
        .background(.bar)
    }

    private func batchButtonTitle(_ op: FinancialInboxBatch.Operation) -> String {
        let n = count(op)
        switch op {
        case .discardReceipts: return n == 1 ? "Discard 1 Receipt" : "Discard \(n) Receipts"
        case .discardDrafts: return n == 1 ? "Discard 1 Unfinished Entry" : "Discard \(n) Unfinished Entries"
        case .removeFiles: return n == 1 ? "Remove 1 File from Inbox" : "Remove \(n) Files from Inbox"
        case .notDuplicates: return n == 1 ? "Mark 1 Pair Not a Duplicate" : "Mark \(n) Pairs Not Duplicates"
        case .removeScreenshots: return n == 1 ? "Remove 1 Screenshot from List" : "Remove \(n) Screenshots from List"
        case .removeSharedFiles: return n == 1 ? "Remove 1 Shared File" : "Remove \(n) Shared Files"
        }
    }

    private var batchTitle: String { pendingBatch.map(batchButtonTitle) ?? "" }

    private var batchMessage: String {
        switch pendingBatch {
        case .discardReceipts: "The receipt images and what was read from them are deleted. No transaction is changed. This can't be undone."
        case .discardDrafts: "These unfinished entries are deleted. They were never recorded, so no total changes. This can't be undone."
        case .removeFiles: "The files are only forgotten by TallySeam for this session. Nothing saved is changed."
        case .notDuplicates: "Both transactions in each pair are kept exactly as they are. They won't be suggested again."
        case .removeScreenshots: "The screenshots are only removed from this session's list. Nothing was saved from them, so nothing else changes."
        case .removeSharedFiles: "TallySeam's copies are deleted. The originals stay in the apps you shared them from. This can't be undone."
        case nil: ""
        }
    }

    private func runBatch(_ op: FinancialInboxBatch.Operation) {
        let items = selectedItems.filter { FinancialInboxBatch.isEligible($0, for: op) }
        let result = FinancialInboxBatch.run(items, operation: op) { item in
            switch item.reference {
            case .receipt(let id): try app.receipts.discardUnattached(receiptId: id)
            case .draft(let id): try app.inboxDrafts.discard(id: id)
            case .importedFile(let id): app.importCenter.remove(id)
            case .duplicatePair:
                try app.inboxOperations.setAside(item)
            case .screenshot(let id): app.screenshots.remove(id)
            case .sharedFile(let id): app.sharedItems.remove(id)
            case .statement, .processing: throw RepositoryError.notFound
            }
        }
        selection.subtract(result.succeeded)
        if selection.isEmpty { selecting = false }
        resultMessage = result.message
    }
}

/// Home's single way into the inbox, inside the Daily Tally card. An empty inbox says only that nothing
/// is waiting; it never claims the records are complete.
struct FinancialInboxHomeRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let summary: FinancialInboxSummary
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                if !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: summary.isCaughtUp ? "tray" : "tray.full")
                        .font(.title3)
                        .foregroundStyle(Theme.brand)
                        .frame(width: 32)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Financial Inbox").font(.caption).foregroundStyle(Theme.textSecondary)
                    Text(summary.headline).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.textPrimary)
                    if let detail = summary.detail { Text(detail).font(.caption).foregroundStyle(Theme.textSecondary) }
                }
                Spacer()
                if !dynamicTypeSize.isAccessibilitySize {
                    Text(summary.isCaughtUp ? "Open" : "Review").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.brand)
                }
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
            }
            .padding(12)
            .frame(minHeight: 44)
            .background(Theme.brand.opacity(0.08), in: .tally(Radius.field))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Financial Inbox. \(summary.headline) \(summary.detail ?? "")")
        .accessibilityHint(summary.isCaughtUp ? "Opens the inbox to add something." : "Opens the inbox to review what's waiting.")
    }
}

/// One row: what it is, what it says, and what it needs. Receipt thumbnails load lazily, at row size.
struct FinancialInboxRow: View {
    let item: FinancialInboxItem

    var body: some View {
        HStack(spacing: 12) {
            if case .receipt(let id) = item.reference {
                ReceiptThumbnail(relativePath: ReceiptStorageService.relativePath(for: id), size: 44)
            } else {
                Image(systemName: item.source.systemImage)
                    .font(.title3)
                    .foregroundStyle(Theme.brand)
                    .frame(width: 44, height: 44)
                    .background(Theme.brand.opacity(0.12), in: .tally(Radius.small))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).titleLine()
                Text(item.detail).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(2)
                FinancialInboxStatusLabel(status: item.status, isSessionOnly: item.isSessionOnly)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.source.title), \(item.title), \(item.detail), \(item.status.title)")
    }
}

/// The status as an icon and words, never colour alone.
struct FinancialInboxStatusLabel: View {
    let status: FinancialInboxStatus
    var isSessionOnly = false

    var body: some View {
        HStack(spacing: 8) {
            Label(status.title, systemImage: status.systemImage)
                .foregroundStyle(status.needsAttention ? Theme.warning : (status == .possibleMatch ? Theme.brand : Theme.textSecondary))
            if isSessionOnly {
                Text("This session").foregroundStyle(Theme.textSecondary)
            }
        }
        .font(.caption2.weight(.semibold))
        .labelStyle(.titleAndIcon)
    }
}

extension FinancialInboxModel {
    /// The key for the current state of the store, the session's files and the day.
    func key(_ app: AppContainer) -> Key {
        Key(generation: generation, day: app.finance.calendar.startOfDay(for: .now),
            documentsVersion: app.importCenter.inboxVersion, isReading: app.importCenter.isReading,
            screenshotsVersion: app.screenshots.version, sharedVersion: app.sharedItems.version)
    }

    /// Rebuilds the inbox if anything it depends on changed. Reads only.
    func refresh(app: AppContainer) {
        let context = app.persistence.context
        let documents = app.importCenter.documents
        let reading = app.importCenter.readingMessage
        let dismissed = app.inboxDismissals.all
        let statements = app.statements
        let calendar = app.finance.calendar
        let screenshots = app.screenshots.items
        let shared = app.sharedItems.waiting
        refresh(key: key(app)) {
            try? FinancialInboxLoader.input(context: context, documents: documents, readingMessage: reading, dismissed: dismissed,
                                            statementRepository: statements, now: .now, calendar: calendar, screenshots: screenshots, shared: shared)
        }
    }
}
