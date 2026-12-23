import SwiftUI
import PhotosUI

// Momentum Phase 8: picking screenshots and following the import. The system photo picker runs
// outside TallySeam and hands over only the images the user selects, so no photo library permission is
// asked for and nothing else in Photos is read. The list below lives in memory for this session.

/// A picked photo, loaded only when its turn comes.
struct PhotosPickerScreenshotSource: ScreenshotImageSource, @unchecked Sendable {
    let item: PhotosPickerItem

    func loadData() async -> Data? {
        try? await item.loadTransferable(type: Data.self)
    }
}

extension View {
    /// The system photo picker (several images, in the order chosen), then the screenshot list.
    func screenshotImport(isPresented: Binding<Bool>, currency: String) -> some View {
        modifier(ScreenshotImportModifier(isPresented: isPresented, currency: currency))
    }
}

struct ScreenshotImportModifier: ViewModifier {
    @Environment(AppContainer.self) private var app
    @Binding var isPresented: Bool
    let currency: String
    @State private var picked: [PhotosPickerItem] = []
    @State private var showList = false
    @State private var message: String?

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $isPresented, selection: $picked, maxSelectionCount: ScreenshotImportCenter.maximumPerImport,
                          selectionBehavior: .ordered, matching: .images)
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                start(items)
                picked = []
            }
            .sheet(isPresented: $showList) { ScreenshotBatchSheet(currency: currency) }
            .alert("Screenshots", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(message ?? "") }
    }

    private func start(_ items: [PhotosPickerItem]) {
        let sources: [any ScreenshotImageSource] = items.map { PhotosPickerScreenshotSource(item: $0) }
        let lookup = StoreCaptureLookup(context: app.persistence.context, suggester: app.categorySuggester)
        let skipped = app.screenshots.add(sources, settings: .init(defaultCurrency: currency, calendar: app.finance.calendar), lookup: lookup)
        if skipped > 0 {
            message = "Up to \(ScreenshotImportCenter.maximumPerImport) screenshots are read at a time. \(skipped) were left out: pick them again after these."
        }
        showList = true
    }
}

/// How screens open the list again (from the inbox, for example).
struct ScreenshotBatchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let currency: String
    var initialItem: UUID?

    var body: some View {
        NavigationStack {
            ScreenshotBatchView(currency: currency, initialItem: initialItem)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct ScreenshotReviewRoute: Identifiable, Hashable {
    let id: UUID
}

/// Progress for the batch, each screenshot's own result, and the way into each review. There is no
/// "record all": every screenshot is reviewed and saved on its own.
struct ScreenshotBatchView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    let currency: String
    var initialItem: UUID?
    @State private var reviewing: ScreenshotReviewRoute?
    @State private var openedInitial = false

    private var center: ScreenshotImportCenter { app.screenshots }

    var body: some View {
        BrandList {
            progressSection
            if center.items.isEmpty {
                Section {
                    Text("No screenshots in this session.").foregroundStyle(Theme.textSecondary)
                }
            } else {
                Section {
                    ForEach(center.items) { item in row(item) }
                } header: {
                    Text("This Session")
                } footer: {
                    Text("Read on this iPhone. Nothing is saved until you review a screenshot and choose Record or Save to Inbox. Screenshots you haven't reviewed wait in the Financial Inbox until TallySeam closes.")
                }
            }
        }
        .brandScreen()
        .navigationTitle("Screenshots")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $reviewing) { route in
            ScreenshotReviewView(itemId: route.id, currency: currency)
        }
        .task {
            guard !openedInitial else { return }
            openedInitial = true
            if let initialItem { reviewing = ScreenshotReviewRoute(id: initialItem) }
        }
    }

    // MARK: Progress

    private var progressSection: some View {
        let total = center.items.count
        let read = center.readCount
        let ready = center.items.filter(\.needsReview).count
        let recorded = center.items.filter(\.isFinished).count
        let failed = center.items.filter(\.isFailed).count
        return Section {
            if center.isReading {
                VStack(alignment: .leading, spacing: 8) {
                    ScreenshotScanningLabel(text: "Reading \(min(read + 1, total)) of \(total) on this iPhone")
                    ProgressView(value: Double(read), total: Double(max(total, 1)))
                        .tint(Theme.brand)
                        .accessibilityLabel("\(read) of \(total) read")
                }
                .padding(.vertical, 4)
                Button(role: .cancel) { center.cancel() } label: { Label("Stop Reading", systemImage: "stop.circle") }
            } else if total > 0 {
                VStack(alignment: .leading, spacing: 4) {
                    Text(ready == 0 ? "Nothing waiting for review" : (ready == 1 ? "1 screenshot to review" : "\(ready) screenshots to review"))
                        .font(.headline)
                    Text([recorded > 0 ? "\(recorded) done" : nil, failed > 0 ? "\(failed) couldn't be read" : nil]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            if let next = center.next(after: nil) {
                Button { reviewing = ScreenshotReviewRoute(id: next) } label: {
                    Label("Review Next", systemImage: "arrow.forward.circle.fill")
                }
            }
            Button { dismiss() } label: { Label(center.items.contains(where: \.needsReview) ? "Leave the Rest in the Inbox" : "Close", systemImage: "tray") }
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ item: ScreenshotImportItem) -> some View {
        let content = HStack(spacing: 12) {
            ScreenshotThumbnail(data: item.previewJPEG, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text(title(item)).lineLimit(1)
                Text(detail(item)).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(2)
                ScreenshotPhaseLabel(item: item)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        switch item.phase {
        case .ready:
            Button { reviewing = ScreenshotReviewRoute(id: item.id) } label: { content }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the review for this screenshot.")
        case .failed(let failure):
            VStack(alignment: .leading, spacing: 8) {
                content
                HStack {
                    if failure.canRetry {
                        Button("Read Again") { center.retry(item.id) }.buttonStyle(.quiet)
                    }
                    Button("Remove") { center.remove(item.id) }.buttonStyle(.quiet)
                }
            }
        default:
            content
        }
    }

    private func title(_ item: ScreenshotImportItem) -> String {
        if let name = item.review?.draft.resolvedTitle, !name.isEmpty { return name }
        return "Screenshot \(item.position)"
    }

    private func detail(_ item: ScreenshotImportItem) -> String {
        switch item.phase {
        case .waiting: return "Waiting to be read"
        case .reading: return "Reading on this iPhone…"
        case .failed(let failure): return failure.message
        case .recorded: return "Recorded"
        case .alreadyRecorded: return "Already recorded. Nothing was saved again."
        case .ready:
            guard let review = item.review else { return "" }
            var parts: [String] = []
            if let amount = review.draft.amountMinorUnits { parts.append(CurrencyMath.format(amount, currencyCode: review.draft.currencyCode)) }
            parts.append(review.classification.title)
            if review.extraction.isMultiTransaction { parts.append("\(review.extraction.rows.count) transactions listed") }
            return parts.joined(separator: " · ")
        }
    }
}

/// The item's state in words and an icon, never colour alone.
struct ScreenshotPhaseLabel: View {
    let item: ScreenshotImportItem

    var body: some View {
        let d = describe
        return Label(d.text, systemImage: d.image)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(d.color)
            .labelStyle(.titleAndIcon)
    }

    private var describe: (text: String, image: String, color: Color) {
        switch item.phase {
        case .waiting: return ("Waiting", "tray.and.arrow.down", Theme.textSecondary)
        case .reading: return ("Reading", "text.viewfinder", Theme.brand)
        case .failed: return ("Couldn't be read", "exclamationmark.triangle", Theme.warning)
        case .recorded: return ("Recorded", "checkmark.circle.fill", Theme.income)
        case .alreadyRecorded: return ("Already recorded", "checkmark.circle", Theme.textSecondary)
        case .ready:
            guard let review = item.review else { return ("Ready", "checklist", Theme.brand) }
            if review.status.neverRecorded { return ("\(review.status.title): nothing to record", review.status.systemImage, Theme.warning) }
            if review.status.isWaiting { return ("Payment \(review.status.title.lowercased())", "clock", Theme.textSecondary) }
            if review.hasUnreviewedDuplicate { return ("Possible match", "link.badge.plus", Theme.brand) }
            if !review.fieldsNeedingAttention.isEmpty || review.extraction.isMultiTransaction {
                return ("Needs confirmation", "exclamationmark.bubble", Theme.warning)
            }
            return ("Extraction completed", "checkmark.seal", Theme.brand)
        }
    }
}

/// A small preview, decoded off the main thread at thumbnail size.
struct ScreenshotThumbnail: View {
    let data: Data?
    var size: CGFloat = 48
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "rectangle.on.rectangle").foregroundStyle(Theme.brand)
            }
        }
        .frame(width: size, height: size * 1.4)
        .background(Theme.brand.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
        .task(id: data?.count) {
            guard let data else { image = nil; return }
            let pixels = Int(size * 3 * 1.4)
            let decoded = await Task.detached(priority: .utility) { ImageNormalizer.thumbnail(data, maxPixel: pixels).map(DecodedImage.init) }.value
            image = decoded.map { UIImage(cgImage: $0.cgImage) }
        }
    }
}

/// "Reading…" with a short, gentle pulse that stops by itself; still with Reduce Motion.
struct ScreenshotScanningLabel: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            if reduceMotion {
                Image(systemName: "text.viewfinder").foregroundStyle(Theme.brand)
            } else {
                Image(systemName: "text.viewfinder").foregroundStyle(Theme.brand)
                    .symbolEffect(.pulse, options: .repeat(3))
            }
            Text(text).font(.subheadline.weight(.semibold))
        }
        .accessibilityElement(children: .combine)
    }
}
