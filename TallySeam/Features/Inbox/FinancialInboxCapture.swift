import SwiftUI
import SwiftData
import PhotosUI

/// Adding to the Financial Inbox: a receipt photo (camera or library), statements and other files, or
/// an entry to finish later, payment screenshots (read in this session, saved only after review), or a
/// spoken or typed sentence (Tally Voice, reviewed before anything is saved). A receipt image is saved for later right away (protected on this iPhone,
/// as a pending receipt with no transaction) and then opened for review, so closing the app never
/// loses it. Files stay in memory for this session, as in the Import tab.
struct FinancialInboxCapture: Equatable {
    struct ImageRequest: Equatable {
        var id = UUID()
        var data: Data
        /// The session file it came from, removed from the list once the receipt is saved.
        var fileId: UUID?
        /// The shared file it came from (SharedItemsCenter), which leaves the hand-over once the receipt is saved.
        var sharedId: UUID?
        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    }

    var request: FinancialInboxCaptureMethod?
    var image: ImageRequest?
    var isProcessing = false
    /// The camera was refused in iPhone Settings, so a message is shown instead of a black picture.
    var cameraDenied = false

    @MainActor var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    mutating func start(_ method: FinancialInboxCaptureMethod) {
        guard method.isAvailable else { return }
        if method == .camera, CameraAccess.isRefused {
            cameraDenied = true
            return
        }
        request = method
    }
}

extension View {
    /// `day`: the day being reviewed (Catch-Up, or the inbox filtered to a day). Tally Voice uses it when no day is said.
    func financialInboxCapture(_ capture: Binding<FinancialInboxCapture>, currency: String, day: DayKey? = nil) -> some View {
        modifier(FinancialInboxCaptureModifier(capture: capture, currency: currency, day: day))
    }
}

struct FinancialInboxCaptureModifier: ViewModifier {
    @Environment(AppContainer.self) private var app
    @Binding var capture: FinancialInboxCapture
    let currency: String
    var day: DayKey?
    @State private var scanner = ReceiptScannerViewModel()
    @State private var photoItem: PhotosPickerItem?
    @State private var review: ReceiptReviewState?
    @State private var quickCapture: QuickCaptureRoute?
    @State private var errorMessage: String?

    func body(content: Content) -> some View {
        content
            .fullScreenCover(isPresented: presenting(.camera)) {
                CameraPicker { data in Task { await process(data, fileId: nil) } }
                    .ignoresSafeArea()
            }
            .cameraDeniedAlert(isPresented: $capture.cameraDenied)
            .photosPicker(isPresented: presenting(.photoLibrary), selection: $photoItem, matching: .images)
            // Momentum Phase 8: several payment screenshots, through the system photo picker only.
            .screenshotImport(isPresented: presenting(.bankingScreenshot), currency: currency)
            // Momentum Phase 9: Tally Voice, recognized on this iPhone and reviewed before anything is saved.
            .tallyVoice(isPresented: presenting(.voice), currency: currency, day: day)
            // Momentum Phase 10: Tally Tap is set up once in Settings; from the inbox it opens the same settings.
            .sheet(isPresented: presenting(.shortcutsPayment)) {
                NavigationStack { TallyTapSettingsView(showsDoneButton: true) }
            }
            // Payments are noted on the watch itself; from the inbox this says how, and whether the watch is connected.
            .sheet(isPresented: presenting(.watch)) {
                NavigationStack { AppleWatchSettingsView(showsDoneButton: true) }
            }
            // Sharing starts in another app, so from here it is explained, with what is already waiting.
            .sheet(isPresented: presenting(.shareSheet)) { ShareGuideView() }
            // Siri and Shortcuts start outside TallySeam, so this explains what to say.
            .sheet(isPresented: presenting(.appIntent)) {
                NavigationStack { SiriEntryGuideView(showsDoneButton: true) }
            }
            .fileImporter(isPresented: presenting(.files), allowedContentTypes: DocumentFormat.importableTypes, allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    app.importCenter.startImport(urls, service: StatementImportService(recognizer: app.textRecognizer), currency: currency)
                case .failure(let error):
                    errorMessage = error.localizedDescription
                }
            }
            .onChange(of: capture.request) { _, request in
                guard request == .quickCaptureDraft else { return }
                capture.request = nil
                quickCapture = .new(.expense)
            }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task { await load(item) }
            }
            .onChange(of: capture.image) { _, request in
                guard let request else { return }
                capture.image = nil
                Task { await process(request.data, fileId: request.fileId, sharedId: request.sharedId) }
            }
            .onChange(of: scanner.isProcessing) { _, busy in capture.isProcessing = busy }
            .sheet(item: $review) { ReceiptReviewView(state: $0) }
            .sheet(item: $quickCapture) { route in
                QuickCaptureView(route: route, currencyCode: currency, app: app)
            }
            .overlay {
                if scanner.isProcessing {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("Reading receipt on this iPhone…").font(.subheadline)
                    }
                    .padding(24)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .accessibilityElement(children: .combine)
                }
            }
            .alert("Couldn't Add", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
    }

    private func presenting(_ method: FinancialInboxCaptureMethod) -> Binding<Bool> {
        Binding(get: { capture.request == method }, set: { if !$0 && capture.request == method { capture.request = nil } })
    }

    private func load(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            errorMessage = "The selected photo couldn't be loaded."
            return
        }
        await process(data, fileId: nil)
    }

    /// Reads the image on this iPhone, saves it as a pending receipt, then opens the review. If saving
    /// for later fails, the review still opens as a new import so nothing is lost silently.
    private func process(_ data: Data, fileId: UUID?, sharedId: UUID? = nil) async {
        app.isReadingReceipt = true
        defer { app.isReadingReceipt = false }
        let recent = try? QuickCaptureLoader.load(context: app.persistence.context, limit: 500)
        await scanner.process(imageData: data, currencyCode: currency, recognizer: app.textRecognizer, suggester: app.categorySuggester,
                              categories: recent?.categories.map(\.option) ?? [], history: recent?.records ?? [])
        if let message = scanner.errorMessage {
            scanner.errorMessage = nil
            errorMessage = message
            if let sharedId { app.sharedItems.failed(sharedId, message) }
            return
        }
        guard var state = scanner.review else { return }
        scanner.review = nil
        do {
            state.storedReceiptId = try app.receipts.savePending(state.receipt, id: sharedId)
            if let fileId { app.importCenter.remove(fileId) }
            if let sharedId { app.sharedItems.remove(sharedId) }
        } catch {
            errorMessage = "The receipt couldn't be saved for later. You can still review it and save it now."
        }
        review = state
    }
}

/// "Receipt" wherever it is offered: take or choose a photo right here, without leaving the screen or losing what was
/// typed. Pair it with `financialInboxCapture` on the same screen.
struct ReceiptCaptureMenu<Content: View>: View {
    @Binding var capture: FinancialInboxCapture
    @ViewBuilder let label: () -> Content

    var body: some View {
        if capture.cameraAvailable {
            Menu {
                Button { capture.start(.camera) } label: { Label("Take a Photo", systemImage: "camera") }
                Button { capture.start(.photoLibrary) } label: { Label("Choose a Photo", systemImage: "photo") }
            } label: { label() }
        } else {
            Button { capture.start(.photoLibrary) } label: { label() }
        }
    }
}
