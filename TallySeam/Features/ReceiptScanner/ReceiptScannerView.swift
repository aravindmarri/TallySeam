import SwiftUI
import SwiftData
import PhotosUI
import AVFoundation

struct ReceiptScannerView: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \Receipt.importedAt, order: .reverse) private var receipts: [Receipt]
    @Query private var transactions: [MoneyTransaction]
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query private var settings: [AppSettings]

    @State private var model = ReceiptScannerViewModel()
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var cameraDenied = false

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    private var cameraAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    var body: some View {
        NavigationStack {
            BrandList {
                ImportCenterSection(model: app.importCenter, currency: currency) { data in Task { await process(data) } }
                SavedStatementsSection()
                importSection
                recentSection
            }
            .brandScreen()
            .navigationTitle("Import")
            .navigationDestination(for: UUID.self) { TransactionDetailView(transactionID: $0) }
            .overlay { if model.isProcessing { processingOverlay } }
            .onChange(of: photoItem) { _, item in
                guard let item else { return }
                Task { await load(item) }
            }
            .fullScreenCover(isPresented: $showCamera, onDismiss: { app.receiptScan = nil }) {
                CameraPicker { data in Task { await process(data) } }
                    .ignoresSafeArea()
            }
            .sheet(item: $model.review) { state in
                ReceiptReviewView(state: state)
            }
            .alert("Import", isPresented: Binding(get: { app.importCenter.resultMessage != nil || app.importCenter.errorMessage != nil },
                                                  set: { if !$0 { app.importCenter.resultMessage = nil; app.importCenter.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(app.importCenter.resultMessage ?? app.importCenter.errorMessage ?? "") }
            .cameraDeniedAlert(isPresented: $cameraDenied)
            .alert("Couldn't Import", isPresented: errorBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.errorMessage ?? "")
            }
        }
        // Scan Receipt from Control Center or a shortcut.
        .task(id: app.receiptScan) { startRequestedScan() }
    }

    /// Opens the camera. Without one, or when TallySeam may not use it, this screen with its photo button is the answer;
    /// a receipt already being read or reviewed is never interrupted.
    private func startRequestedScan() {
        guard app.receiptScan != nil else { return }
        guard cameraAvailable, !CameraAccess.isRefused, !model.isProcessing, model.review == nil else {
            cameraDenied = cameraAvailable && CameraAccess.isRefused
            app.receiptScan = nil
            return
        }
        showCamera = true
    }

    private var importSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "doc.text.viewfinder")
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text("Scan a Receipt").font(.title3.weight(.semibold))
                Text("Text is read on this iPhone with Apple Vision. Nothing is uploaded, and you review every field before it's saved.")
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 8)
            PhotosPicker(selection: $photoItem, matching: .images) {
                Label("Choose Photo or Screenshot", systemImage: "photo.on.rectangle")
            }
            if cameraAvailable {
                Button { if CameraAccess.isRefused { cameraDenied = true } else { showCamera = true } } label: { Label("Take Photo", systemImage: "camera") }
            }
        }
        .disabled(model.isProcessing)
    }

    private var recentSection: some View {
        Section("Recent Receipts") {
            if receipts.isEmpty {
                Text("No receipts imported.").foregroundStyle(Theme.textSecondary)
            } else {
                let recent = Array(receipts.prefix(20))
                let linked = Self.linkedTransactions(transactions, receiptIds: Set(recent.map(\.id)))
                ForEach(recent) { receipt in
                    recentRow(receipt, linked: linked[receipt.id])
                }
            }
        }
    }

    /// The first transaction linked to each receipt, found in one pass over the transactions.
    static func linkedTransactions(_ transactions: [MoneyTransaction], receiptIds: Set<UUID>) -> [UUID: MoneyTransaction] {
        var linked: [UUID: MoneyTransaction] = [:]
        guard !receiptIds.isEmpty else { return linked }
        for t in transactions {
            guard let id = t.receiptId, receiptIds.contains(id), linked[id] == nil else { continue }
            linked[id] = t
        }
        return linked
    }

    @ViewBuilder
    private func recentRow(_ receipt: Receipt, linked: MoneyTransaction?) -> some View {
        let row = HStack(spacing: 12) {
            ReceiptThumbnail(relativePath: receipt.imageRelativePath, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(linked?.merchant ?? linked?.title ?? receipt.extractedMerchant ?? "Receipt").lineLimit(1)
                Text(receipt.importedAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if let linked {
                Text(CurrencyMath.format(linked.amountMinorUnits, currencyCode: linked.currencyCode))
                    .monospacedDigit()
            }
        }
        if let linked {
            NavigationLink(value: linked.id) { row }
        } else {
            row
        }
    }

    private var processingOverlay: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("Reading receipt…").font(.subheadline)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
    }

    private func load(_ item: PhotosPickerItem) async {
        defer { photoItem = nil }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                model.errorMessage = "The selected item couldn't be loaded."
                return
            }
            await process(data)
        } catch {
            model.errorMessage = "The selected item couldn't be loaded."
        }
    }

    private func process(_ data: Data) async {
        app.isReadingReceipt = true
        defer { app.isReadingReceipt = false }
        let options = categories.map { CategoryOption(id: $0.id, name: $0.name, kind: $0.kind) }
        await model.process(imageData: data, currencyCode: currency, recognizer: app.textRecognizer,
                            suggester: app.categorySuggester, categories: options, history: transactions.map(\.record))
    }
}

/// Loads a stored receipt image from disk and shows it as a small thumbnail.
struct ReceiptThumbnail: View {
    @Environment(AppContainer.self) private var app
    let relativePath: String
    var size: CGFloat = 44
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "doc.text").foregroundStyle(Theme.textSecondary)
            }
        }
        .frame(width: size, height: size)
        .background(Theme.surfaceSelected)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
        .task(id: relativePath) {
            // Read and decode off the main actor, at thumbnail size (3x the point size) instead of the full image.
            let storage = app.receipts.storage
            let path = relativePath
            let maxPixel = Int(size * 3)
            let decoded = await Task.detached(priority: .utility) {
                storage.loadData(relativePath: path).flatMap { ImageNormalizer.thumbnail($0, maxPixel: maxPixel) }.map(DecodedImage.init)
            }.value
            image = decoded.map { UIImage(cgImage: $0.cgImage) }
        }
    }
}

/// Wraps UIImagePickerController for taking a receipt photo with the camera.
struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(parent: CameraPicker) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                parent.onImage(data)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

/// Whether the camera can be opened. iOS asks the first time; after a refusal it only shows a black picture, so the
/// person is told where to change it.
enum CameraAccess {
    static func isRefused(_ status: AVAuthorizationStatus) -> Bool { status == .denied || status == .restricted }
    static var isRefused: Bool { isRefused(AVCaptureDevice.authorizationStatus(for: .video)) }
}

extension View {
    func cameraDeniedAlert(isPresented: Binding<Bool>) -> some View {
        alert("Camera Is Off for TallySeam", isPresented: isPresented) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow the camera for TallySeam in the Settings app, or choose a photo instead.")
        }
    }
}
