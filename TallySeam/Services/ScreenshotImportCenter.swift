import Foundation
import Observation
import SwiftData

// Momentum Phase 8: importing screenshots the user picked with the system photo picker. Only the
// images the user selects are read: no photo library access, no monitoring of new screenshots, no
// clipboard. Reading happens on this iPhone, at most two images at a time, and nothing is saved until
// the user reviews an item and chooses Record or Save to Inbox. The list itself lives in memory for
// this session only.

/// A picked image, loaded only when its turn comes, so a batch never holds every original in memory.
protocol ScreenshotImageSource: Sendable {
    /// The image bytes, or nil when they can't be loaded.
    func loadData() async -> Data?
}

/// Bytes already in memory (tests, and images handed over by another screen).
struct InMemoryScreenshotSource: ScreenshotImageSource {
    let data: Data
    func loadData() async -> Data? { data }
}

enum ScreenshotImportFailure: Error, Equatable, Sendable {
    case couldNotLoad, tooLarge, notAnImage, noText, readFailed, cancelled

    var message: String {
        switch self {
        case .couldNotLoad: "The screenshot couldn't be loaded from Photos."
        case .tooLarge: "This image is larger than \(ScreenshotProcessor.maximumImageBytes / 1_048_576) MB, so it wasn't read."
        case .notAnImage: "This file couldn't be read as an image."
        case .noText: "No text was found in this image. You can still enter the payment yourself."
        case .readFailed: "The text in this image couldn't be read."
        case .cancelled: "Reading was stopped before this screenshot was finished."
        }
    }

    /// Worth trying again with the same picked image.
    var canRetry: Bool { self == .couldNotLoad || self == .readFailed || self == .cancelled }
}

/// Reads one screenshot: limits, normalization (metadata removed), on-device OCR with positions, and
/// the deterministic extraction. Pure apart from OCR; never touches the store.
struct ScreenshotProcessor: Sendable {
    /// Checked before decoding. The image header is checked again by `ImageNormalizer`.
    static let maximumImageBytes = 25 * 1_048_576
    /// Tall phone screenshots keep enough detail for small text at this size.
    static let maximumDimension: CGFloat = 3_200

    struct Output: Sendable {
        /// Re-encoded JPEG without metadata. Memory only unless the user keeps it with a transaction.
        var jpeg: Data
        var fingerprint: String?
        var fileHash: String
        var extraction: CaptureExtraction
    }

    var recognizer: any ScreenshotTextRecognizing

    func process(_ data: Data, defaultCurrency: String, now: Date, calendar: Calendar) async -> Result<Output, ScreenshotImportFailure> {
        guard !data.isEmpty else { return .failure(.notAnImage) }
        guard data.count <= Self.maximumImageBytes else { return .failure(.tooLarge) }
        if Task.isCancelled { return .failure(.cancelled) }
        let fileHash = ScreenshotImageHash.sha256(data)
        let normalized = await Task.detached(priority: .userInitiated) {
            ImageNormalizer.normalize(data, maxDimension: Self.maximumDimension)
        }.value
        guard let image = normalized else { return .failure(.notAnImage) }
        if Task.isCancelled { return .failure(.cancelled) }
        let fingerprint = ImageFingerprint.fingerprint(for: image.cgImage)
        let fragments: [OCRFragment]
        do {
            fragments = try await recognizer.recognizeFragments(in: image.cgImage)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch ReceiptOCRError.noTextFound {
            return .failure(.noText)
        } catch {
            return .failure(.readFailed)
        }
        if Task.isCancelled { return .failure(.cancelled) }
        guard !fragments.isEmpty else { return .failure(.noText) }
        let extraction = await Task.detached(priority: .userInitiated) {
            ScreenshotExtractor.extract(lines: ScreenshotLineAssembler.lines(from: fragments), defaultCurrency: defaultCurrency,
                                        now: now, calendar: calendar)
        }.value
        return .success(Output(jpeg: image.jpeg, fingerprint: fingerprint, fileHash: fileHash, extraction: extraction))
    }
}

/// What the import needs from the store: a date window of transactions, drafts, receipt image
/// fingerprints, payment methods and a category suggestion. Reads only.
@MainActor
protocol CaptureLookup: AnyObject {
    func transactions(around date: Date, radiusDays: Int, calendar: Calendar) throws -> [TransactionRecord]
    func drafts() throws -> [InboxDraftRecord]
    func receiptFingerprints() throws -> [ReceiptFingerprintEntry]
    func paymentMethods() throws -> [CapturePaymentMethod]
    func categorySuggestion(merchant: String?, kind: CategoryKind) -> CategorySuggestion?
    /// The user's own categories (Phase 9: spoken category words are matched to these only).
    func categoryOptions() -> [CategoryOption]
}

extension CaptureLookup {
    func categoryOptions() -> [CategoryOption] { [] }
}

@MainActor
final class StoreCaptureLookup: CaptureLookup {
    private let context: ModelContext
    private let suggester: any CategorySuggesting
    private var cached: QuickCaptureLoader.Snapshot?

    init(context: ModelContext, suggester: any CategorySuggesting) {
        self.context = context
        self.suggester = suggester
    }

    func transactions(around date: Date, radiusDays: Int, calendar: Calendar) throws -> [TransactionRecord] {
        let day = calendar.startOfDay(for: date)
        guard let start = calendar.date(byAdding: .day, value: -radiusDays, to: day),
              let end = calendar.date(byAdding: .day, value: radiusDays + 1, to: day) else { return [] }
        return try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.transactionDate >= start && $0.transactionDate < end }))
            .map(\.record)
    }

    func drafts() throws -> [InboxDraftRecord] { try InboxDraftRepository(context: context).drafts() }

    func receiptFingerprints() throws -> [ReceiptFingerprintEntry] {
        try context.fetch(FetchDescriptor<Receipt>()).map { ReceiptFingerprintEntry(id: $0.id, fingerprint: $0.imageFingerprint) }
    }

    func paymentMethods() throws -> [CapturePaymentMethod] {
        try context.fetch(FetchDescriptor<PaymentMethod>(sortBy: [SortDescriptor(\.createdAt)])).map {
            CapturePaymentMethod(id: $0.id, name: $0.name, type: $0.type, lastFour: $0.lastFourDigits, isActive: $0.isActive)
        }
    }

    /// From the merchant name and the user's own history only. The screenshot's text isn't passed on.
    func categorySuggestion(merchant: String?, kind: CategoryKind) -> CategorySuggestion? {
        if cached == nil { cached = try? QuickCaptureLoader.load(context: context, limit: 500) }
        guard let snapshot = cached else { return nil }
        return suggester.suggest(merchant: merchant, receiptText: nil, kind: kind, categories: snapshot.categories.map(\.option),
                                 history: snapshot.records)
    }

    func categoryOptions() -> [CategoryOption] {
        if cached == nil { cached = try? QuickCaptureLoader.load(context: context, limit: 500) }
        return cached?.categories.map(\.option) ?? []
    }
}

/// One picked screenshot and where it is in the import.
struct ScreenshotImportItem: Identifiable, Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case waiting
        case reading
        case ready
        case failed(ScreenshotImportFailure)
        /// A transaction was saved for it, or the screenshot was attached to an existing one.
        case recorded(UUID)
        /// The user said it was already recorded, so nothing was saved.
        case alreadyRecorded
    }

    let id: UUID
    let addedAt: Date
    /// Order in the user's selection, from 1.
    var position: Int
    var phase: Phase
    var review: CaptureReview?
    /// Every row of a list screenshot, once its review was opened. Keeps the user's corrections.
    var rowBatch: ScreenshotRowBatch?
    var lastRowTransactionId: UUID?
    /// Normalized JPEG (no metadata), memory only, for the preview; saved only if the user keeps it.
    var previewJPEG: Data?
    var fingerprint: String?
    /// SHA-256 of the picked file, memory only, for exact repeat detection.
    var fileHash: String?

    var isFinished: Bool {
        switch phase {
        case .recorded, .alreadyRecorded: true
        default: false
        }
    }

    /// Read and waiting for the user's decision.
    var needsReview: Bool { phase == .ready }

    var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }
}

@MainActor
@Observable
final class ScreenshotImportCenter {
    static let maximumPerImport = 20
    static let maximumConcurrentReads = 2
    /// The session list never grows past this; the oldest finished items go first.
    static let maximumItems = 60

    struct Settings: Sendable {
        var defaultCurrency: String
        var calendar: Calendar
    }

    private(set) var items: [ScreenshotImportItem] = []
    /// Changes whenever the list changes, so the inbox key follows it.
    private(set) var version = 0
    private(set) var isReading = false

    private let processor: ScreenshotProcessor
    private var sources: [UUID: any ScreenshotImageSource] = [:]
    private var queue: [UUID] = []
    private var workers: [Task<Void, Never>] = []
    private var activeWorkers = 0
    /// Bumped by Cancel and Clear, so a worker that was stopped never touches the new state.
    private var generation = 0
    private var settings: Settings?
    private var lookup: (any CaptureLookup)?
    /// File hashes seen this session, including items already removed (memory only, ids only).
    private var seenFiles: [String: UUID] = [:]

    init(recognizer: any ScreenshotTextRecognizing) {
        processor = ScreenshotProcessor(recognizer: recognizer)
    }

    var readCount: Int { items.filter { $0.phase != .waiting && $0.phase != .reading }.count }
    var waitingCount: Int { items.filter { $0.phase == .waiting || $0.phase == .reading }.count }
    var reviewIds: [UUID] { items.filter(\.needsReview).map(\.id) }

    func item(_ id: UUID) -> ScreenshotImportItem? { items.first { $0.id == id } }

    /// The next item waiting for review after `id`, in selection order.
    func next(after id: UUID?) -> UUID? {
        let waiting = items.filter(\.needsReview)
        guard let id, let i = waiting.firstIndex(where: { $0.id == id }) else { return waiting.first?.id }
        return waiting.indices.contains(i + 1) ? waiting[i + 1].id : waiting.first { $0.id != id }?.id
    }

    /// Adds the picked screenshots and starts reading them. Returns how many were left out (more than
    /// 20 in one pick). Nothing is saved.
    @discardableResult
    func add(_ picked: [any ScreenshotImageSource], settings: Settings, lookup: (any CaptureLookup)?, now: Date = .now) -> Int {
        let accepted = Array(picked.prefix(Self.maximumPerImport))
        self.settings = settings
        self.lookup = lookup
        let start = (items.map(\.position).max() ?? 0) + 1
        for (offset, source) in accepted.enumerated() {
            let id = UUID()
            sources[id] = source
            items.append(ScreenshotImportItem(id: id, addedAt: now, position: start + offset, phase: .waiting))
            queue.append(id)
        }
        trim()
        changed()
        startWorkers()
        return picked.count - accepted.count
    }

    /// Stops reading. Finished items stay; unfinished ones can be retried. Never marks anything recorded.
    func cancel() {
        generation &+= 1
        for w in workers { w.cancel() }
        workers = []
        activeWorkers = 0
        for id in queue { setPhase(id, .failed(.cancelled)) }
        queue = []
        for i in items.indices where items[i].phase == .reading { items[i].phase = .failed(.cancelled) }
        isReading = false
        changed()
    }

    func retry(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), case .failed(let failure) = items[i].phase, failure.canRetry,
              sources[id] != nil else { return }
        items[i].phase = .waiting
        queue.append(id)
        changed()
        startWorkers()
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        sources[id] = nil
        queue.removeAll { $0 == id }
        changed()
    }

    /// Forgets everything (Delete All Data). Hashes go too.
    func clear() {
        generation &+= 1
        for w in workers { w.cancel() }
        workers = []
        activeWorkers = 0
        lookup = nil
        items = []
        sources = [:]
        queue = []
        seenFiles = [:]
        isReading = false
        changed()
    }

    /// Keeps the user's corrections while they edit. The inbox isn't rebuilt on every keystroke:
    /// `finishedEditing()` tells it once the review closes.
    func update(_ id: UUID, review: CaptureReview) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].review = review
    }

    func finishedEditing() { changed() }

    /// All the open rows of a list screenshot, with possible matches as the store is now and a category suggested for each.
    /// Corrections made earlier are kept.
    func rowBatch(for id: UUID) -> ScreenshotRowBatch? {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].phase == .ready, let review = items[i].review,
              review.extraction.isMultiTransaction else { return nil }
        let isNew = items[i].rowBatch == nil
        var batch = items[i].rowBatch ?? ScreenshotRowBatch(review: review)
        // Rows recorded one at a time in the meantime.
        batch.remove(review.finishedRows)
        for e in batch.entries {
            if isNew, let kind = e.review.recordingDraft.type.categoryKind, e.review.event != nil {
                batch.setSuggestion(e.id, lookup?.categorySuggestion(merchant: e.review.draft.merchant, kind: kind))
            }
            batch.setDuplicates(e.id, rowDuplicates(e.review))
        }
        items[i].rowBatch = batch
        return batch
    }

    func update(_ id: UUID, rowBatch: ScreenshotRowBatch) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].rowBatch = rowBatch
    }

    /// Rows that were recorded: they are closed in both ways of reviewing. The screenshot is done with its last row.
    func markRowsRecorded(_ id: UUID, rows: [Int: UUID]) {
        guard let i = items.firstIndex(where: { $0.id == id }), let last = rows.max(by: { $0.key < $1.key })?.value else { return }
        items[i].review?.finishedRows.formUnion(rows.keys)
        items[i].rowBatch?.remove(Set(rows.keys))
        items[i].lastRowTransactionId = last
        if items[i].review?.openRows.isEmpty ?? true { markRecorded(id, transactionId: last) } else { changed() }
    }

    /// The user is done with a list screenshot after recording some of its rows.
    func markRowsFinished(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), let last = items[i].lastRowTransactionId else { return }
        markRecorded(id, transactionId: last)
    }

    /// Transactions and unfinished entries that may be this row. Other rows of the same list are never its duplicates.
    func rowDuplicates(_ review: CaptureReview) -> CaptureDuplicateReport {
        guard let settings else { return CaptureDuplicateReport() }
        let date = review.isSettled(.date) ? review.draft.date : review.extraction.date.value
        let near = date.flatMap { d in
            try? lookup?.transactions(around: d, radiusDays: CaptureDuplicateFinder.searchRadiusDays(), calendar: settings.calendar)
        } ?? []
        return CaptureDuplicateFinder.report(for: review, itemId: UUID(), fileHash: nil, fingerprint: nil, seenFiles: [:], session: [],
                                             receipts: [], transactions: near, drafts: (try? lookup?.drafts()) ?? [], calendar: settings.calendar)
    }

    /// Called only after the repository saved (or attached) and the transaction was read back.
    func markRecorded(_ id: UUID, transactionId: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].phase = .recorded(transactionId)
        items[i].previewJPEG = nil
        sources[id] = nil
        changed()
    }

    func markAlreadyRecorded(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].phase = .alreadyRecorded
        items[i].previewJPEG = nil
        sources[id] = nil
        changed()
    }

    /// Saved as an unfinished inbox entry: the inbox shows the entry from then on, so the session item goes.
    func markSavedToInbox(_ id: UUID) { remove(id) }

    /// Duplicate evidence again, with the current values (after the user changed the amount or date).
    func refreshDuplicates(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), var review = items[i].review, let settings else { return }
        review.duplicates = duplicates(for: review, item: items[i], settings: settings)
        items[i].review = review
        changed()
    }

    // MARK: Reading

    private func startWorkers() {
        let current = generation
        while activeWorkers < Self.maximumConcurrentReads, !queue.isEmpty {
            activeWorkers += 1
            workers.append(Task { [weak self] in await self?.work(generation: current) })
        }
        isReading = activeWorkers > 0
    }

    /// One reader: takes the next waiting screenshot until none are left. At most two run at once, so
    /// a batch of 20 never decodes or reads more than two images at the same time.
    private func work(generation current: Int) async {
        while !Task.isCancelled, current == generation, let id = nextQueued() {
            await read(id, generation: current)
        }
        guard current == generation else { return }
        activeWorkers -= 1
        if activeWorkers <= 0 {
            activeWorkers = 0
            workers = []
            isReading = false
            changed()
        }
    }

    private func nextQueued() -> UUID? {
        guard !queue.isEmpty else { return nil }
        return queue.removeFirst()
    }

    /// Results from a reader that was stopped (Cancel, Clear) are dropped, even if the same screenshot
    /// is being read again by a newer reader.
    private func read(_ id: UUID, generation current: Int) async {
        guard let source = sources[id], let settings, item(id) != nil else { return }
        setPhase(id, .reading)
        let data = await source.loadData()
        guard current == generation else { return }
        guard let data else {
            setPhase(id, Task.isCancelled ? .failed(.cancelled) : .failed(.couldNotLoad))
            return
        }
        let result = await processor.process(data, defaultCurrency: settings.defaultCurrency, now: .now, calendar: settings.calendar)
        guard current == generation, let i = items.firstIndex(where: { $0.id == id }), items[i].phase == .reading else { return }
        switch result {
        case .failure(let failure):
            items[i].phase = .failed(failure)
            // Keep the source only when trying again could help; otherwise let the bytes go.
            if !failure.canRetry { sources[id] = nil }
        case .success(let output):
            var review = CaptureReview.make(output.extraction, defaultCurrency: settings.defaultCurrency, now: .now, calendar: settings.calendar)
            if let methods = try? lookup?.paymentMethods() { review.suggestPaymentMethods(methods) }
            if let kind = review.recordingDraft.type.categoryKind {
                review.suggestion = lookup?.categorySuggestion(merchant: review.draft.merchant.isEmpty ? nil : review.draft.merchant, kind: kind)
                review.draft.categoryId = review.suggestion?.categoryId
            }
            items[i].previewJPEG = output.jpeg
            items[i].fingerprint = output.fingerprint
            items[i].fileHash = output.fileHash
            review.duplicates = duplicates(for: review, item: items[i], settings: settings)
            if seenFiles[output.fileHash] == nil { seenFiles[output.fileHash] = id }
            items[i].review = review
            items[i].phase = .ready
            sources[id] = nil
        }
        changed()
    }

    private func duplicates(for review: CaptureReview, item: ScreenshotImportItem, settings: Settings) -> CaptureDuplicateReport {
        let session = items.filter { $0.id != item.id }.map { other in
            ScreenshotSessionEvidence(id: other.id, fileHash: other.fileHash, fingerprint: other.fingerprint,
                                      amountMinorUnits: other.review?.draft.amountMinorUnits, currencyCode: other.review?.draft.currencyCode,
                                      date: other.review.map { $0.isSettled(.date) ? $0.draft.date : $0.extraction.date.value } ?? nil)
        }
        let date = review.isSettled(.date) ? review.draft.date : review.extraction.date.value
        let transactions = date.flatMap { d in
            try? lookup?.transactions(around: d, radiusDays: CaptureDuplicateFinder.searchRadiusDays(), calendar: settings.calendar)
        } ?? []
        return CaptureDuplicateFinder.report(
            for: review, itemId: item.id, fileHash: item.fileHash, fingerprint: item.fingerprint, seenFiles: seenFiles, session: session,
            receipts: (try? lookup?.receiptFingerprints()) ?? [], transactions: transactions, drafts: (try? lookup?.drafts()) ?? [],
            calendar: settings.calendar)
    }

    private func setPhase(_ id: UUID, _ phase: ScreenshotImportItem.Phase) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].phase = phase
        changed()
    }

    /// Drops the oldest finished items past the session limit. Items waiting for review are never dropped.
    private func trim() {
        while items.count > Self.maximumItems, let oldest = items.firstIndex(where: \.isFinished) {
            sources[items[oldest].id] = nil
            items.remove(at: oldest)
        }
    }

    private func changed() { version &+= 1 }
}
