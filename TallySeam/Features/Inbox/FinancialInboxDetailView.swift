import SwiftUI
import SwiftData

/// One inbox item, with its evidence and only the actions that fit it. Recording, attaching and
/// confirming always go through the existing receipt, statement and transaction flows; nothing is
/// merged, deleted or overwritten here, and a suggestion is never applied without the user.
struct FinancialInboxDetailView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query private var settings: [AppSettings]
    let model: FinancialInboxModel
    /// The list's order when the item was opened, for Review Next.
    let order: [FinancialInboxItem]
    @State private var itemId: String
    @State private var capture = FinancialInboxCapture()
    @State private var review: ReceiptReviewState?
    @State private var quickCapture: QuickCaptureRoute?
    @State private var csvRequest: CSVImportRequest?
    @State private var csvFileId: UUID?
    @State private var passwordFor: ImportedDocument?
    @State private var confirmAction: FinancialInboxAction?
    @State private var attachTarget: TransactionRecord?
    @State private var message: String?
    @State private var matchRecords: [UUID: TransactionRecord] = [:]
    @State private var openingReview = false
    @State private var screenshotList: ScreenshotListRequest?
    /// A captured payment (Phase 10) opens its Tally Tap review, never Quick Add.
    @State private var tallyTapReview: TallyTapReviewRequest?
    @State private var showsSharedFiles = false

    init(itemId: String, model: FinancialInboxModel, order: [FinancialInboxItem]) {
        _itemId = State(initialValue: itemId)
        self.model = model
        self.order = order
    }

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    private var item: FinancialInboxItem? { model.snapshot?.item(id: itemId) }
    /// The next item still waiting, in the order the list showed.
    private var next: FinancialInboxItem? {
        FinancialInboxService.next(after: itemId, in: order.compactMap { model.snapshot?.item(id: $0.id) })
    }

    var body: some View {
        BrandList {
            if let item {
                header(item)
                content(item)
                if !item.notes.isEmpty {
                    Section("Good to Know") {
                        ForEach(item.notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(Theme.textSecondary) }
                    }
                }
                if let next { nextSection(next) }
            } else {
                doneSection
            }
        }
        .brandScreen()
        .navigationTitle(item?.source.title ?? "Done")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: item?.matches.map(\.transactionId)) { loadMatchRecords() }
        // Kept current while pushed: an action here saves, and the item then leaves or changes state.
        .task(id: model.key(app)) { model.refresh(app: app) }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in model.generation &+= 1 }
        .onReceive(NotificationCenter.default.publisher(for: FinancialInboxDismissals.didChange)) { _ in model.generation &+= 1 }
        .financialInboxCapture($capture, currency: currency)
        .sheet(item: $review) { ReceiptReviewView(state: $0) }
        .sheet(item: $screenshotList) { request in ScreenshotBatchSheet(currency: currency, initialItem: request.itemId) }
        .sheet(item: $quickCapture) { route in
            QuickCaptureView(route: route, currencyCode: currency, app: app)
        }
        .sheet(item: $tallyTapReview) { request in
            NavigationStack { TallyTapReviewView(draftId: request.draftId) }
        }
        .sheet(isPresented: $showsSharedFiles) { SharedItemsSheet() }
        .sheet(item: $csvRequest) { request in
            CSVImportView(table: request.table) { text in
                // Imported: the file leaves the inbox so it can't be imported twice by accident.
                if let id = csvFileId { app.importCenter.remove(id) }
                message = text
            }
        }
        .sheet(item: $passwordFor) { doc in
            PDFPasswordView(filename: doc.filename) { password in
                Task {
                    _ = await app.importCenter.unlock(doc.id, password: password,
                                                      service: StatementImportService(recognizer: app.textRecognizer), currency: currency)
                    if let error = app.importCenter.errorMessage {
                        app.importCenter.errorMessage = nil
                        message = error
                    }
                }
            }
        }
        .alert(confirmTitle, isPresented: Binding(get: { confirmAction != nil }, set: { if !$0 { confirmAction = nil } })) {
            if let action = confirmAction {
                Button(action.title, role: action == .notADuplicate ? nil : .destructive) { perform(action) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text(confirmMessage) }
        .alert("Attach this receipt?", isPresented: Binding(get: { attachTarget != nil }, set: { if !$0 { attachTarget = nil } }), presenting: attachTarget) { t in
            Button("Attach to \(t.title)") { attach(to: t) }
            Button("Cancel", role: .cancel) {}
        } message: { t in
            Text("\(t.title), \(CurrencyMath.format(t.amountMinorUnits, currencyCode: t.currencyCode)), \(t.transactionDate.formatted(date: .abbreviated, time: .omitted)). The transaction's amount and details stay exactly as they are.")
        }
        .alert("Financial Inbox", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    // MARK: Common

    private func header(_ item: FinancialInboxItem) -> some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                if case .receipt(let id) = item.reference {
                    ReceiptThumbnail(relativePath: ReceiptStorageService.relativePath(for: id), size: 88)
                } else {
                    Image(systemName: item.source.systemImage).font(.title).foregroundStyle(Theme.brand).frame(width: 44).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.headline)
                    Text(item.detail).font(.subheadline).foregroundStyle(Theme.textSecondary)
                    FinancialInboxStatusLabel(status: item.status, isSessionOnly: item.isSessionOnly)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var doneSection: some View {
        Section {
            Label("This item is no longer waiting.", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.income)
            if let n = next {
                Button("Review Next: \(n.title)") { itemId = n.id }
            }
            Button("Back to Inbox") { dismiss() }
        }
    }

    private func nextSection(_ n: FinancialInboxItem) -> some View {
        Section {
            Button { itemId = n.id } label: { Label("Review Next: \(n.title)", systemImage: "arrow.forward.circle") }
        }
    }

    @ViewBuilder
    private func content(_ item: FinancialInboxItem) -> some View {
        switch item.reference {
        case .receipt(let id): receiptContent(item, id: id)
        case .statement(let id): statementContent(id: id)
        case .importedFile(let id): fileContent(item, id: id)
        case .duplicatePair(let a, let b): duplicateContent(item, a, b)
        case .draft(let id): draftContent(id: id)
        case .screenshot(let id): screenshotContent(item, id: id)
        case .sharedFile: sharedFileContent
        case .processing:
            Section { HStack { ProgressView(); Text(item.detail).foregroundStyle(Theme.textSecondary) } }
        }
    }

    // MARK: Receipts

    @ViewBuilder
    private func receiptContent(_ item: FinancialInboxItem, id: UUID) -> some View {
        Section {
            Button { openReceiptReview(id) } label: { Label("Review Receipt", systemImage: "doc.text.magnifyingglass") }
                .disabled(openingReview)
            Button { dismiss() } label: { Label("Leave for Later", systemImage: "tray") }
            Button(role: .destructive) { confirmAction = .discardReceipt } label: { Label("Discard Receipt", systemImage: "trash") }
        } footer: {
            Text("Review checks the values read from the receipt, then saves an expense. Nothing is saved until you confirm.")
        }
        if !item.matches.isEmpty {
            Section {
                ForEach(item.matches) { m in matchRow(m) }
            } header: {
                Text("Possible Matches")
            } footer: {
                Text("If you already entered this purchase, attach the receipt to it instead of saving a second expense. Different payment methods are never treated as the same payment.")
            }
        }
    }

    private func matchRow(_ m: FinancialInboxMatch) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let t = matchRecords[m.transactionId] {
                HStack {
                    Text(t.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    Text(CurrencyMath.format(t.amountMinorUnits, currencyCode: t.currencyCode)).monospacedDigit()
                }
                Text(t.transactionDate.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Label(m.strength.title, systemImage: m.strength == .possible ? "questionmark.circle" : "link")
                .font(.caption.weight(.semibold)).foregroundStyle(Theme.brand)
            ForEach(m.reasons, id: \.self) { Text("• \($0)").font(.caption).foregroundStyle(Theme.textSecondary) }
            if let t = matchRecords[m.transactionId], t.receiptId == nil {
                Button("Attach to This Transaction") { attachTarget = t }.buttonStyle(.quiet)
            }
        }
        .padding(.vertical, 4)
    }

    private func loadMatchRecords() {
        guard let ids = item?.matches.map(\.transactionId), !ids.isEmpty else { matchRecords = [:]; return }
        var found: [UUID: TransactionRecord] = [:]
        for id in ids { if let t = try? app.transactions.fetch(id: id) { found[id] = t.record } }
        matchRecords = found
    }

    /// Rebuilds the review from the stored image and text (no new OCR) and opens it.
    private func openReceiptReview(_ id: UUID) {
        guard let receipt = try? app.receipts.fetch(id: id) else { message = RepositoryError.notFound.localizedDescription; return }
        openingReview = true
        let storage = app.receipts.storage
        let path = receipt.imageRelativePath
        let text = receipt.extractedText, fingerprint = receipt.imageFingerprint, code = receipt.currencyCode
        Task {
            let data = await Task.detached(priority: .userInitiated) { storage.loadData(relativePath: path) }.value
            openingReview = false
            guard let data else {
                message = "The receipt image couldn't be found on this iPhone. You can discard this receipt."
                return
            }
            let recent = try? QuickCaptureLoader.load(context: app.persistence.context, limit: 500)
            review = ReceiptReviewState.stored(id: id, jpegData: data, fingerprint: fingerprint, text: text, currencyCode: code,
                                               defaultCurrency: currency, suggester: app.categorySuggester,
                                               categories: recent?.categories.map(\.option) ?? [], history: recent?.records ?? [])
        }
    }

    private func attach(to t: TransactionRecord) {
        guard let item else { return }
        do {
            try app.inboxOperations.attach(item, toTransaction: t.id)
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: Statements

    @ViewBuilder
    private func statementContent(id: UUID) -> some View {
        Section {
            NavigationLink { StatementDetailView(statementId: id) } label: { Label("Review Statement", systemImage: "doc.text.magnifyingglass") }
        } footer: {
            Text("Confirm, add or skip each line there. Lines are never matched or added without you.")
        }
    }

    // MARK: Session files

    @ViewBuilder
    private func fileContent(_ item: FinancialInboxItem, id: UUID) -> some View {
        let binding = documentBinding(id)
        Section {
            if let doc = binding?.wrappedValue {
                switch doc.content {
                case .statement:
                    if let binding {
                        NavigationLink { StatementPreviewView(document: binding) } label: { Label("Check and Save Statement", systemImage: "doc.text.magnifyingglass") }
                    }
                case .csv(let table):
                    Button {
                        csvFileId = id
                        csvRequest = CSVImportRequest(table: table)
                    } label: { Label("Map Columns and Import", systemImage: "tablecells") }
                case .image(let data):
                    Button { capture.image = .init(data: data, fileId: id) } label: { Label("Read as Receipt", systemImage: "doc.viewfinder") }
                        .disabled(capture.isProcessing)
                case .needsPassword:
                    Button { passwordFor = doc } label: { Label("Enter Password", systemImage: "lock.open") }
                        .disabled(app.importCenter.isReading)
                case .failed:
                    Button { capture.start(.files) } label: { Label("Choose the File Again", systemImage: "folder") }
                }
            }
            Button { app.importCenter.remove(id) } label: { Label("Remove from Inbox", systemImage: "xmark.circle") }
        } footer: {
            Text("Files picked this session stay in memory only and are gone when TallySeam closes. Saving a statement keeps what was read, not the file.")
        }
    }

    private func documentBinding(_ id: UUID) -> Binding<ImportedDocument>? {
        let center = app.importCenter
        guard let index = center.documents.firstIndex(where: { $0.id == id }) else { return nil }
        let fallback = center.documents[index]
        return Binding(get: { center.documents.first { $0.id == id } ?? fallback },
                       set: { new in if let i = center.documents.firstIndex(where: { $0.id == id }) { center.documents[i] = new } })
    }

    // MARK: Possible duplicates

    @ViewBuilder
    private func duplicateContent(_ item: FinancialInboxItem, _ a: UUID, _ b: UUID) -> some View {
        Section {
            NavigationLink { TransactionDetailView(transactionID: a) } label: { duplicateLabel(a, title: "First") }
            NavigationLink { TransactionDetailView(transactionID: b) } label: { duplicateLabel(b, title: "Second") }
        } header: {
            Text("Compare")
        } footer: {
            Text("Both are kept until you decide. To remove one, open it and delete it there. Nothing is merged or deleted from the inbox.")
        }
        Section {
            Button { confirmAction = .notADuplicate } label: { Label("Not a Duplicate", systemImage: "checkmark.circle") }
        }
    }

    private func duplicateLabel(_ id: UUID, title: String) -> some View {
        let t = try? app.transactions.fetch(id: id)?.record
        return VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(Theme.textSecondary)
            if let t {
                HStack {
                    Text(t.title).lineLimit(1)
                    Spacer()
                    Text(CurrencyMath.format(t.amountMinorUnits, currencyCode: t.currencyCode)).monospacedDigit()
                }
                Text([t.transactionDate.formatted(date: .abbreviated, time: .shortened), t.source.displayName,
                      t.receiptId == nil ? nil : "Has a receipt"].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            } else {
                Text("This transaction no longer exists.").foregroundStyle(Theme.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Screenshots (Momentum Phase 8)

    @ViewBuilder
    private func screenshotContent(_ item: FinancialInboxItem, id: UUID) -> some View {
        Section {
            if let shot = app.screenshots.item(id) {
                HStack(spacing: 12) {
                    ScreenshotThumbnail(data: shot.previewJPEG, size: 56)
                    ScreenshotPhaseLabel(item: shot)
                }
            }
            if item.actions.contains(.reviewScreenshot) {
                Button { screenshotList = ScreenshotListRequest(itemId: id) } label: {
                    Label("Review Screenshot", systemImage: "doc.text.magnifyingglass")
                }
            }
            if item.actions.contains(.readScreenshotAgain) {
                Button { app.screenshots.retry(id) } label: { Label("Read Again", systemImage: "arrow.clockwise") }
            }
            if item.actions.contains(.removeScreenshot) {
                Button(role: .destructive) { confirmAction = .removeScreenshot } label: { Label("Remove from List", systemImage: "trash") }
            }
        } footer: {
            Text("Screenshots are read on this iPhone and kept only for this session. Nothing is saved until you review one and choose Record or Save to Inbox.")
        }
    }

    // MARK: Shared files

    private var sharedFileContent: some View {
        Section {
            Button { showsSharedFiles = true } label: { Label("Review Shared Files", systemImage: "square.and.arrow.down.on.square") }
            Button(role: .destructive) { confirmAction = .removeSharedFile } label: { Label("Remove Shared File", systemImage: "trash") }
        } footer: {
            Text("Review opens the receipt, screenshot or statement import for it. Nothing is recorded until you confirm it there.")
        }
    }

    // MARK: Drafts

    @ViewBuilder
    private func draftContent(id: UUID) -> some View {
        if (try? app.inboxDrafts.draft(id: id))?.source.needsPaymentConfirmation == true {
            Section {
                Button { tallyTapReview = TallyTapReviewRequest(draftId: id) } label: {
                    Label("Review Payment", systemImage: "checkmark.seal")
                }
                Button(role: .destructive) { confirmAction = .discardDraft } label: { Label("Discard Draft", systemImage: "trash") }
            } footer: {
                Text("Captured by your Shortcuts automation and not confirmed yet. The review asks whether it went through and shows the final amount before anything is recorded.")
            }
        } else {
            Section {
                Button {
                    guard let record = try? app.inboxDrafts.draft(id: id) else { message = RepositoryError.notFound.localizedDescription; return }
                    // A captured payment is never finished in Quick Add: it opens its own review.
                    if record.source.needsPaymentConfirmation { tallyTapReview = TallyTapReviewRequest(draftId: id) } else { quickCapture = .draft(record) }
                } label: { Label("Finish Entry", systemImage: "square.and.pencil") }
                Button(role: .destructive) { confirmAction = .discardDraft } label: { Label("Discard Entry", systemImage: "trash") }
            } footer: {
                Text("Finishing opens Quick Add with what you saved. It's recorded only when you tap Save there.")
            }
        }
    }

    // MARK: Confirmed actions

    private var confirmTitle: String {
        switch confirmAction {
        case .discardReceipt: "Discard this receipt?"
        case .discardDraft: "Discard this unfinished entry?"
        case .notADuplicate: "Keep both transactions?"
        case .removeScreenshot: "Remove this screenshot from the list?"
        case .removeSharedFile: "Remove this shared file?"
        default: ""
        }
    }

    private var confirmMessage: String {
        switch confirmAction {
        case .discardReceipt: "The receipt image and what was read from it are deleted. No transaction is changed. This can't be undone."
        case .discardDraft: "It was never recorded, so no total changes. This can't be undone."
        case .notADuplicate: "Both stay exactly as they are, and this pair won't be suggested again."
        case .removeScreenshot: "Nothing was saved from it, so no total changes. The image and what was read are forgotten."
        case .removeSharedFile: "TallySeam's copy is deleted. The original stays in the app you shared it from. This can't be undone."
        default: ""
        }
    }

    private func perform(_ action: FinancialInboxAction) {
        guard let item else { return }
        do {
            switch (action, item.reference) {
            case (.discardReceipt, .receipt(let id)): try app.receipts.discardUnattached(receiptId: id)
            case (.discardDraft, .draft(let id)): try app.inboxDrafts.discard(id: id)
            case (.notADuplicate, .duplicatePair): try app.inboxOperations.setAside(item)
            case (.removeScreenshot, .screenshot(let id)): app.screenshots.remove(id)
            case (.removeSharedFile, .sharedFile(let id)): app.sharedItems.remove(id)
            default: return
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Opens the screenshot list at one screenshot's review.
struct ScreenshotListRequest: Identifiable {
    let itemId: UUID
    var id: UUID { itemId }
}
