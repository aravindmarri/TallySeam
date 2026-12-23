import SwiftUI
import SwiftData
import Observation

/// Files imported in this session and their reading state. Files are read from the picker's
/// security-scoped URLs into memory; nothing is copied to storage or saved to the database here.
/// One instance lives in `AppContainer` (Phase 5), so the Import tab and the Financial Inbox show the
/// same files. It is still memory only: everything here is gone when TallySeam closes.
@MainActor
@Observable
final class ImportCenterModel {
    var documents: [ImportedDocument] = []
    var readingMessage: String?
    var errorMessage: String?
    /// What a CSV import added, shown once its screen has closed.
    var resultMessage: String?
    /// The running file import, so it can be cancelled.
    private var importTask: Task<Void, Never>?
    /// Identifies the latest import, so an older one that finishes late doesn't clear its task.
    private var importGeneration = 0

    /// Files read from one pick; more are left for another pick.
    static let maximumFilesPerImport = 20

    var isReading: Bool { readingMessage != nil }
    var isImporting: Bool { importTask != nil }

    func startImport(_ urls: [URL], service: StatementImportService, currency: String) {
        importTask?.cancel()
        importGeneration += 1
        let generation = importGeneration
        importTask = Task {
            await self.importFiles(urls, service: service, currency: currency)
            if self.importGeneration == generation { self.importTask = nil }
        }
    }

    /// Stops after the file being read; files already read stay in the list.
    func cancelImport() { importTask?.cancel() }

    func importFiles(_ urls: [URL], service: StatementImportService, currency: String) async {
        let skipped = max(0, urls.count - Self.maximumFilesPerImport)
        let urls = Array(urls.prefix(Self.maximumFilesPerImport))
        for (i, url) in urls.enumerated() {
            if Task.isCancelled { break }
            let name = url.lastPathComponent
            readingMessage = urls.count > 1 ? "Reading \(i + 1) of \(urls.count): \(name)" : "Reading \(name)…"
            guard let data = Self.readFile(url) else {
                documents.insert(ImportedDocument(filename: name, format: .unknown, byteCount: 0, fingerprint: "",
                                                  content: .failed("The file couldn't be read, or it's larger than \(DocumentLimits.maximumFileBytes / 1_048_576) MB.")), at: 0)
                continue
            }
            let doc = await service.read(filename: name, data: data, defaultCurrency: currency) { page, total in
                Task { @MainActor [weak self] in
                    // A late update must not bring back the message once reading has finished.
                    guard let self, self.readingMessage != nil else { return }
                    self.readingMessage = "Reading \(name): page \(page) of \(total)"
                }
            }
            documents.insert(doc, at: 0)
        }
        readingMessage = nil
        if skipped > 0 {
            errorMessage = "Only the first \(Self.maximumFilesPerImport) files were read. Choose the other \(skipped) separately."
        }
    }

    /// Why a shared file couldn't be read, in the reader's own words.
    struct SharedReadFailure: Error, Equatable { var message: String }

    /// A file shared with TallySeam (SharedItemsCenter), already read from its hand-over. It joins the same list as a picked
    /// one, once: the same file picked by hand is found by its fingerprint. A file that can't be read isn't listed.
    func importShared(filename: String, data: Data, service: StatementImportService, currency: String) async -> Result<UUID, SharedReadFailure> {
        let fingerprint = DocumentFingerprint.sha256(data)
        if let known = documents.first(where: { $0.fingerprint == fingerprint }) { return .success(known.id) }
        readingMessage = "Reading \(filename)…"
        defer { readingMessage = nil }
        let doc = await service.read(filename: filename, data: data, defaultCurrency: currency)
        if case .failed(let reason) = doc.content { return .failure(SharedReadFailure(message: reason)) }
        if let known = documents.first(where: { $0.fingerprint == fingerprint }) { return .success(known.id) }
        documents.insert(doc, at: 0)
        return .success(doc.id)
    }

    /// Tries a password on a protected PDF. The password is used for this read only.
    func unlock(_ id: UUID, password: String, service: StatementImportService, currency: String) async -> Bool {
        guard let index = documents.firstIndex(where: { $0.id == id }), case .needsPassword(let data) = documents[index].content else { return false }
        let filename = documents[index].filename
        readingMessage = "Opening \(filename)…"
        defer { readingMessage = nil }
        let doc = await service.read(filename: filename, data: data, password: password, defaultCurrency: currency)
        if case .failed(let message) = doc.content, message == DocumentReadError.wrongPassword.localizedDescription {
            errorMessage = message
            return false
        }
        // The list may have changed while the file was read (a file removed or another import
        // added), so the document is found again by id rather than by its old position.
        guard let current = documents.firstIndex(where: { $0.id == id }) else { return false }
        documents[current] = doc
        return true
    }

    func remove(_ id: UUID) { documents.removeAll { $0.id == id } }

    /// Forgets every file read this session (Delete All Data). Stops a running import first.
    func clear() {
        importTask?.cancel()
        importTask = nil
        documents = []
        readingMessage = nil
        errorMessage = nil
        resultMessage = nil
    }

    private static func readFile(_ url: URL) -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= DocumentLimits.maximumFileBytes else { return nil }
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }
}

/// Statement, CSV and file import section of the Import tab.
struct ImportCenterSection: View {
    @Environment(AppContainer.self) private var app
    @Bindable var model: ImportCenterModel
    let currency: String
    /// Hands a photo or screenshot to the receipt scanner.
    let onImage: (Data) -> Void

    @State private var showPicker = false
    @State private var showScreenshots = false
    @State private var showVoice = false
    @State private var csvRequest: CSVImportRequest?
    @State private var csvFileId: UUID?
    @State private var passwordFor: ImportedDocument?
    @State private var csvResult: String?
    @State private var pendingRemove: ImportedDocument?

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "doc.on.doc").font(.system(size: 40)).foregroundStyle(.tint).accessibilityHidden(true)
                Text("Import Statements & Files").font(.title3.weight(.semibold))
                Text("Bank and credit card statements (PDF, CSV, TXT), receipts and screenshots. Everything is read on this iPhone; nothing is uploaded.")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 6)
            Button { showPicker = true } label: { Label("Choose Files", systemImage: "folder") }
                .disabled(model.isReading)
            // Momentum Phase 8: payment confirmations, read and reviewed one by one before anything is saved.
            Button { showScreenshots = true } label: { Label("Import Financial Screenshot", systemImage: "rectangle.on.rectangle") }
            // Momentum Phase 9: a spoken or typed sentence, reviewed before anything is saved.
            Button { showVoice = true } label: { Label("Speak or Type an Entry", systemImage: "mic") }
            if let message = model.readingMessage {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(message).font(.footnote).foregroundStyle(Theme.textSecondary)
                    if model.isImporting {
                        Spacer()
                        Button("Cancel") { model.cancelImport() }.buttonStyle(.borderless)
                    }
                }
            }
        }
        .fileImporter(isPresented: $showPicker, allowedContentTypes: DocumentFormat.importableTypes, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                model.startImport(urls, service: StatementImportService(recognizer: app.textRecognizer), currency: currency)
            case .failure(let error):
                model.errorMessage = error.localizedDescription
            }
        }
        .screenshotImport(isPresented: $showScreenshots, currency: currency)
        .tallyVoice(isPresented: $showVoice, currency: currency)
        if !model.documents.isEmpty {
            Section {
                ForEach($model.documents) { $doc in
                    row($doc)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            AskFirstDeleteButton(title: "Remove") { pendingRemove = doc }
                        }
                }
            } header: {
                Text("Imported Files")
            } footer: {
                Text("Open a statement to check what was read, then save it to find matching transactions. Swipe to remove a file from this list.")
            }
            .sheet(item: $csvRequest, onDismiss: finishCSV) { request in
                CSVImportView(table: request.table) { message in csvResult = message }
            }
            .sheet(item: $passwordFor) { doc in
                PDFPasswordView(filename: doc.filename) { password in
                    Task {
                        _ = await model.unlock(doc.id, password: password,
                                               service: StatementImportService(recognizer: app.textRecognizer), currency: currency)
                    }
                }
            }
            .askFirstDelete("Remove This File?", item: $pendingRemove, actionTitle: "Remove") { d in
                "\(d.filename). What was read from it and not saved is lost; nothing already saved changes."
            } perform: { d in
                model.remove(d.id)
            }
        }
    }

    /// Once the CSV screen has closed. The file leaves the list (and the Financial Inbox) so it isn't imported twice by
    /// accident; the result is shown by the Import tab, because this section goes away with its last file.
    private func finishCSV() {
        guard let message = csvResult else { return }
        csvResult = nil
        if let id = csvFileId { model.remove(id) }
        model.resultMessage = message
    }

    @ViewBuilder
    private func row(_ doc: Binding<ImportedDocument>) -> some View {
        let d = doc.wrappedValue
        switch d.content {
        case .statement:
            NavigationLink {
                StatementPreviewView(document: doc)
            } label: {
                fileLabel(d, detail: statementDetail(d), symbol: "doc.text.magnifyingglass", tint: .accentColor)
            }
        case .csv(let table):
            Button {
                csvFileId = d.id
                csvRequest = CSVImportRequest(table: table)
            } label: {
                fileLabel(d, detail: "Transaction export · \(max(0, table.rows.count - 1)) rows · Tap to map columns", symbol: "tablecells", tint: .accentColor)
            }
        case .image(let data):
            Button { onImage(data) } label: {
                fileLabel(d, detail: "Image · Tap to read as a receipt", symbol: "photo", tint: .accentColor)
            }
        case .needsPassword:
            Button { passwordFor = d } label: {
                fileLabel(d, detail: "Password protected · Tap to enter the password", symbol: "lock.doc", tint: Theme.warning)
            }
            .disabled(model.isReading)
        case .failed(let reason):
            fileLabel(d, detail: reason, symbol: "exclamationmark.triangle", tint: Theme.warning)
        }
    }

    private func statementDetail(_ d: ImportedDocument) -> String {
        guard case .statement(let p) = d.content else { return "" }
        var parts = [p.kind.displayName, p.parse.lines.count.counted("transaction")]
        if !p.parse.issues.isEmpty { parts.append("\(p.parse.issues.count) to check") }
        return parts.joined(separator: " · ")
    }

    private func fileLabel(_ d: ImportedDocument, detail: String, symbol: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(tint).frame(minWidth: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.filename).lineLimit(1).foregroundStyle(Theme.textPrimary)
                Text(detail).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Asks for a PDF's password. It's passed straight to PDFKit and never stored or logged.
struct PDFPasswordView: View {
    @Environment(\.dismiss) private var dismiss
    let filename: String
    let onSubmit: (String) -> Void
    @State private var password = ""

    init(filename: String, onSubmit: @escaping (String) -> Void) {
        self.filename = filename
        self.onSubmit = onSubmit
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    SecureField("PDF password", text: $password).textContentType(.password)
                } footer: {
                    Text("“\(filename)” is protected. The password is used only to open it now and is never saved.")
                }
            }
            .brandScreen()
            .navigationTitle("Open PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Open") {
                        let p = password
                        password = ""
                        dismiss()
                        onSubmit(p)
                    }
                    .disabled(password.isEmpty)
                }
            }
        }
    }
}
