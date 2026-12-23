import SwiftUI
import SwiftData

/// "Shared with TallySeam": the files handed over by the share sheet. Each opens in the import that was there before (the
/// receipt review, the screenshot list, the statement or the CSV import); this screen itself reads and records nothing.
struct SharedItemsSheet: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query private var settings: [AppSettings]
    @State private var capture = FinancialInboxCapture()
    @State private var document: OpenedDocument?
    @State private var csvRequest: CSVImportRequest?
    @State private var csvDocumentId: UUID?
    @State private var csvResult: String?
    @State private var passwordFor: ImportedDocument?
    @State private var showsScreenshots = false
    @State private var pendingRemove: SharedItemsCenter.Item?
    @State private var message: String?

    /// A statement opened from here.
    private struct OpenedDocument: Identifiable, Hashable { let id: UUID }

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    private var items: [SharedItemsCenter.Item] { app.sharedItems.items }
    private var isBusy: Bool { capture.isProcessing || app.importCenter.isReading || items.contains(where: \.isOpening) }

    var body: some View {
        NavigationStack {
            BrandList {
                if items.isEmpty {
                    emptySection
                } else {
                    introduction
                    ForEach(items) { item in
                        SharedItemRow(item: item, isBusy: isBusy, choose: { app.sharedItems.choose($0, for: item.id) }, review: { review(item) },
                                      remove: { pendingRemove = item })
                    }
                }
            }
            // A file that was saved or removed closes its gap instead of jumping away.
            .motion(.content, value: items.map(\.id))
            .brandScreen()
            .navigationTitle("Shared with TallySeam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(items.isEmpty ? "Done" : "Later") { dismiss() }.accessibilityIdentifier("shared.close")
                }
            }
            .navigationDestination(item: $document) { opened in
                if let binding = binding(opened.id) {
                    StatementPreviewView(document: binding)
                } else {
                    ContentUnavailableView("Nothing to Review", systemImage: "checkmark.circle", description: Text("This file was already saved or removed."))
                }
            }
        }
        // What is here has been seen, so the sheet doesn't open by itself for it again.
        .task(id: app.sharedItems.version) { app.sharedItems.markShown(now: .now) }
        .financialInboxCapture($capture, currency: currency)
        .sheet(isPresented: $showsScreenshots) { ScreenshotBatchSheet(currency: currency) }
        // The result is said once that screen has closed, so iOS doesn't drop it.
        .sheet(item: $csvRequest, onDismiss: { message = csvResult; csvResult = nil }) { request in
            CSVImportView(table: request.table) { text in
                // Imported: the file leaves the list and the hand-over, so it can't be added twice by accident.
                if let csvDocumentId { app.importCenter.remove(csvDocumentId) }
                csvResult = text
            }
        }
        .sheet(item: $passwordFor) { doc in
            PDFPasswordView(filename: doc.filename) { password in Task { await unlock(doc, password: password) } }
        }
        .askFirstDelete("Remove This File?", item: $pendingRemove, actionTitle: "Remove") { item in
            "\(item.file.name). TallySeam's copy is deleted; the original stays in the app you shared it from."
        } perform: { item in remove(item) }
        .alert("Shared with TallySeam", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    // MARK: Parts

    private var introduction: some View {
        Section {
            Text(items.count == 1 ? "1 file is waiting for you." : "\(items.count) files are waiting for you.").font(.headline)
            let screenshots = items.filter { $0.isWaiting && $0.file.kind == .screenshot }
            if screenshots.count > 1 {
                Button { reviewScreenshots(screenshots.map(\.id)) } label: {
                    Label("Review \(screenshots.count) Screenshots Together", systemImage: "rectangle.on.rectangle")
                }
                .disabled(isBusy)
                .accessibilityIdentifier("shared.reviewScreenshots")
            }
        } footer: {
            Text("Nothing is recorded until you review and confirm it. Files you leave wait in the Financial Inbox, for up to 7 days after you shared them.")
        }
    }

    private var emptySection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("Nothing else is waiting here.", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(Theme.income)
                Text("Anything you left unfinished is in the Financial Inbox.").font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: Opening

    private func review(_ item: SharedItemsCenter.Item) {
        // Open already: back to where it is.
        if case .screenshots = item.place { showsScreenshots = true; return }
        if let id = app.openedDocument(for: item.id) { open(id); return }
        switch item.file.kind {
        case .receipt:
            Task {
                guard let data = await app.sharedItems.open(item.id) else { return }
                capture.image = .init(data: data, sharedId: item.id)
            }
        case .screenshot: reviewScreenshots([item.id])
        case .statement:
            Task {
                guard let id = await app.openSharedDocument(item.id, currency: currency) else { return }
                open(id)
            }
        case .undecided: break
        }
    }

    private func reviewScreenshots(_ ids: [UUID]) {
        if app.openSharedScreenshots(ids, currency: currency) > 0 { showsScreenshots = true }
    }

    private func open(_ id: UUID) {
        guard let doc = app.importCenter.documents.first(where: { $0.id == id }) else { return }
        switch doc.content {
        case .statement: document = OpenedDocument(id: id)
        case .csv(let table):
            csvDocumentId = id
            csvRequest = CSVImportRequest(table: table)
        case .needsPassword: passwordFor = doc
        case .image(let data): capture.image = .init(data: data, fileId: id)
        case .failed(let reason): message = reason
        }
    }

    private func unlock(_ doc: ImportedDocument, password: String) async {
        let isOpen = await app.importCenter.unlock(doc.id, password: password, service: StatementImportService(recognizer: app.textRecognizer), currency: currency)
        if let error = app.importCenter.errorMessage {
            app.importCenter.errorMessage = nil
            message = error
        } else if isOpen, let opened = app.importCenter.documents.first(where: { $0.fingerprint == doc.fingerprint }) {
            open(opened.id)
        }
    }

    /// Also takes it out of the list that has it open.
    private func remove(_ item: SharedItemsCenter.Item) {
        if case .screenshots(let id) = item.place { app.screenshots.remove(id) }
        if let id = app.openedDocument(for: item.id) { app.importCenter.remove(id) }
        app.sharedItems.remove(item.id)
    }

    private func binding(_ id: UUID) -> Binding<ImportedDocument>? {
        let center = app.importCenter
        guard let fallback = center.documents.first(where: { $0.id == id }) else { return nil }
        return Binding(get: { center.documents.first { $0.id == id } ?? fallback },
                       set: { new in if let i = center.documents.firstIndex(where: { $0.id == id }) { center.documents[i] = new } })
    }
}

/// One shared file: what it is, what the person says it is, and what to do with it.
private struct SharedItemRow: View {
    @Environment(AppContainer.self) private var app
    let item: SharedItemsCenter.Item
    let isBusy: Bool
    let choose: (SharedFileKind) -> Void
    let review: () -> Void
    let remove: () -> Void

    private var file: SharedFile { item.file }
    private var position: Int { app.sharedItems.items.firstIndex { $0.id == item.id } ?? 0 }

    init(item: SharedItemsCenter.Item, isBusy: Bool, choose: @escaping (SharedFileKind) -> Void, review: @escaping () -> Void, remove: @escaping () -> Void) {
        self.item = item
        self.isBusy = isBusy
        self.choose = choose
        self.review = review
        self.remove = remove
    }

    var body: some View {
        Section {
            HStack(alignment: .top, spacing: 12) {
                SharedFilePreview(file: file, store: app.sharedItems.store)
                VStack(alignment: .leading, spacing: 3) {
                    Text(file.name).font(.subheadline.weight(.semibold)).lineLimit(2).truncationMode(.middle)
                    Text(detail).font(.caption).foregroundStyle(Theme.textSecondary)
                    if let problem = item.problem {
                        Label(problem, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.warning)
                    } else if !item.isWaiting {
                        Label("Opened, not finished", systemImage: "hourglass").font(.caption.weight(.semibold)).foregroundStyle(Theme.brand)
                    }
                }
            }
            .accessibilityElement(children: .combine)
            if item.isWaiting && file.format.kinds.count > 1 {
                Picker("This is", selection: Binding(get: { file.kind }, set: choose)) {
                    ForEach(file.format.kinds, id: \.self) { kind in Text(kind == .undecided ? "Choose…" : kind.title).tag(kind) }
                }
                .disabled(isBusy)
                .accessibilityIdentifier("shared.kind.\(position)")
            } else {
                LabeledContent("This is", value: file.kind.title)
            }
            Button(action: review) {
                HStack {
                    Label(item.isWaiting ? "Review" : "Continue Review", systemImage: "doc.text.magnifyingglass")
                    if item.isOpening {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isBusy || (item.isWaiting && file.kind == .undecided))
            .accessibilityIdentifier("shared.review.\(position)")
            Button(role: .destructive, action: remove) { Label("Remove", systemImage: "trash") }
                .disabled(isBusy)
                .accessibilityIdentifier("shared.remove.\(position)")
        }
    }

    private var detail: String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(file.byteCount), countStyle: .file)
        let shared = file.sharedAt.formatted(date: .abbreviated, time: .shortened)
        let end = file.expiresAt.formatted(date: .abbreviated, time: .omitted)
        return "\(file.format.title) · \(size) · Shared \(shared) · Kept until \(end)"
    }
}

/// A small picture of a shared image, decoded at that size off the main thread; an icon for everything else.
private struct SharedFilePreview: View {
    let file: SharedFile
    let store: ShareHandover?
    @State private var image: UIImage?

    init(file: SharedFile, store: ShareHandover?) {
        self.file = file
        self.store = store
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: file.kind.systemImage).font(.title3).foregroundStyle(Theme.brand)
                    // The frame is as large as a picture's, whatever the text size.
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
        .frame(width: 48, height: 60)
        .background(Theme.brand.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
        .task(id: file.id) {
            guard file.format == .image, let store else { return }
            let location = store.location(of: file)
            let decoded = await Task.detached(priority: .utility) {
                (try? Data(contentsOf: location)).flatMap { ImageNormalizer.thumbnail($0, maxPixel: 180) }.map(DecodedImage.init)
            }.value
            image = decoded.map { UIImage(cgImage: $0.cgImage) }
        }
    }
}

/// How to share into TallySeam. iOS gives no app a way to add itself to the share sheet's first row, so it says how.
struct ShareGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppContainer.self) private var app
    @State private var showsFiles = false

    var body: some View {
        NavigationStack {
            BrandList {
                let count = app.sharedItems.items.count
                if count > 0 {
                    Section {
                        Button { showsFiles = true } label: {
                            Label(count == 1 ? "Review 1 Shared File" : "Review \(count) Shared Files", systemImage: "square.and.arrow.down.on.square")
                        }
                        .accessibilityIdentifier("shareGuide.review")
                    }
                }
                Section("From Photos, Files or Another App") {
                    step(1, "Open a receipt photo, a payment screenshot, a PDF statement or a CSV file. Up to \(ShareLimits.maximumFilesPerShare) at a time.")
                    step(2, "Tap Share, then TallySeam in the row of apps.")
                    step(3, "Say what it is if you're asked, and tap Save.")
                    step(4, "Open TallySeam. What you shared is waiting for your review.")
                }
                Section {
                    Text("In the row of apps, swipe to the end and tap More. Turn TallySeam on there, or add it to your favorites.")
                        .font(.subheadline)
                } header: {
                    Text("If You Don't See TallySeam")
                } footer: {
                    Text("It's offered only for images, PDF, CSV and text files. Apple Pay and your bank have no direct link with TallySeam: you share a screenshot or a file yourself.")
                }
                Section("Private") {
                    Text("The share sheet only puts a protected copy on this iPhone. Nothing in it is read until TallySeam is open and unlocked, nothing is recorded without you, and a copy you don't review is deleted after 7 days.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
            }
            .brandScreen()
            .navigationTitle("Share to TallySeam")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $showsFiles) { SharedItemsSheet() }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        Label { Text(text).font(.subheadline) } icon: { Image(systemName: "\(number).circle.fill").foregroundStyle(Theme.brand) }
            .accessibilityElement(children: .combine)
    }
}
