import Foundation
import Observation

// The app's side of "Share > TallySeam" (SharedImport/ShareHandover.swift). Files shared from Photos, Files or another app
// wait in the protected hand-over folder until the person reviews them here, with the imports that were there before: the
// receipt scanner, the screenshot list and the statement and CSV import. Nothing is recorded by this file.
//
// A file leaves the folder only when it is safe somewhere else, or when the person removes it:
// - A receipt, once it is saved for later (a pending receipt with the same id, so an interruption can't make two).
// - A screenshot, once it is recorded, saved to the inbox or removed: the screenshot list is in memory only.
// - A statement, once it is saved; a CSV file, once its rows are added; either, when it is removed.
// Until then closing TallySeam loses nothing: the file is simply waiting again.

/// The sheet "Shared with TallySeam". Presented by `RootTabView` inside the app lock.
struct SharedItemsRoute: Identifiable, Equatable {
    var id = UUID()
}

/// What the app's records say about a shared file. Reads only.
struct SharedItemsRecords {
    /// A receipt with this id is stored.
    var hasReceipt: (UUID) -> Bool = { _ in false }
    /// When a statement with this fingerprint was saved.
    var statementSaved: (String) -> Date? = { _ in nil }
}

@MainActor
@Observable
final class SharedItemsCenter {
    /// Where a file was opened in this session.
    enum Place: Equatable, Sendable {
        case screenshots(UUID)
        case files
    }

    struct Item: Identifiable, Equatable, Sendable {
        var file: SharedFile
        /// Set while the screenshot list or the imported files hold it. It then shows there, not a second time.
        var place: Place?
        /// Why it couldn't be opened, in the words of the import that tried.
        var problem: String?
        var isOpening = false

        var id: UUID { file.id }
        /// Still to be opened from here.
        var isWaiting: Bool { place == nil }
    }

    private(set) var items: [Item] = []
    /// Changes whenever the list does, so the inbox follows it.
    private(set) var version = 0
    @ObservationIgnored let store: ShareHandover?

    init(store: ShareHandover?) { self.store = store }

    var waiting: [Item] { items.filter(\.isWaiting) }
    /// Not shown yet: the sheet opens by itself for these, once.
    var unseen: [Item] { items.filter { $0.isWaiting && $0.file.shownAt == nil } }

    func item(_ id: UUID) -> Item? { items.first { $0.id == id } }

    // MARK: Following the folder and the imports

    /// Reads the folder again and lets go of what is safe elsewhere. Only while TallySeam is unlocked and active.
    func refresh(now: Date, records: SharedItemsRecords, screenshots: [ScreenshotImportItem], documents: [ImportedDocument]) {
        guard let store else { return }
        var next: [Item] = []
        for file in store.pending(now: now) {
            var item = item(file.id) ?? Item(file: file)
            let shownAt = file.shownAt ?? item.file.shownAt
            item.file = file
            item.file.shownAt = shownAt
            // Saved just before TallySeam was closed, or in this session.
            let isSaved = records.hasReceipt(file.id) || (records.statementSaved(file.sha256).map { $0 >= file.sharedAt } ?? false)
            if isSaved || isDone(item, screenshots: screenshots, documents: documents) {
                store.remove(file.id)
            } else {
                next.append(item)
            }
        }
        set(next)
    }

    /// The import that held it no longer needs it: recorded, saved, imported or removed there.
    private func isDone(_ item: Item, screenshots: [ScreenshotImportItem], documents: [ImportedDocument]) -> Bool {
        switch item.place {
        case .screenshots(let id): screenshots.first { $0.id == id }?.isFinished ?? true
        case .files: !documents.contains { $0.fingerprint == item.file.sha256 }
        case nil: false
        }
    }

    /// Deletes what interrupted shares left behind and what is past its 7 days. At launch.
    func cleanUp(now: Date) { store?.cleanUp(now: now) }

    // MARK: What the person does

    func choose(_ kind: SharedFileKind, for id: UUID) {
        guard var item = item(id), item.isWaiting, item.file.format.kinds.contains(kind) else { return }
        item.file.kind = kind
        item.problem = nil
        replace(item)
        store?.update(item.file)
    }

    func markShown(now: Date) {
        for var item in unseen {
            item.file.shownAt = now
            replace(item)
            store?.update(item.file)
        }
    }

    /// Removed by the person, or safe in the app's own records now.
    func remove(_ id: UUID) {
        store?.remove(id)
        set(items.filter { $0.id != id })
    }

    /// Delete All Data. False when a file is still there.
    @discardableResult
    func erase() -> Bool {
        set([])
        return store?.removeAll() ?? true
    }

    // MARK: Opening

    /// The file's content, checked against its fingerprint. Says why on the item when it can't be used.
    func open(_ id: UUID) async -> Data? {
        guard let store, var item = item(id), !item.isOpening else { return nil }
        item.isOpening = true
        item.problem = nil
        replace(item)
        let file = item.file
        let result = await Task.detached(priority: .userInitiated) { store.read(file) }.value
        guard var current = self.item(id) else { return nil }
        current.isOpening = false
        switch result {
        case .success(let data):
            replace(current)
            return data
        case .failure(let problem):
            current.problem = problem.message
            replace(current)
            return nil
        }
    }

    func isHeld(_ id: UUID, in place: Place) {
        guard var item = item(id) else { return }
        item.place = place
        item.problem = nil
        replace(item)
    }

    func failed(_ id: UUID, _ message: String) {
        guard var item = item(id) else { return }
        item.problem = message
        replace(item)
    }

    private func replace(_ item: Item) { set(items.map { $0.id == item.id ? item : $0 }) }

    private func set(_ next: [Item]) {
        guard next != items else { return }
        items = next
        version &+= 1
    }
}

/// Loads a shared screenshot when its turn comes, like a picked one.
struct SharedScreenshotSource: ScreenshotImageSource {
    let store: ShareHandover
    let file: SharedFile

    func loadData() async -> Data? { try? store.read(file).get() }
}

// MARK: Into the existing imports

extension AppContainer {
    /// Reads what is waiting and lets go of what is safe in the app's records.
    func refreshSharedItems(now: Date = .now) {
        let receipts = receipts, statements = statements
        sharedItems.refresh(now: now, records: SharedItemsRecords(
            hasReceipt: { id in (try? receipts.fetch(id: id)) != nil },
            statementSaved: { fingerprint in (try? statements.duplicate(fingerprint: fingerprint))?.importedAt }
        ), screenshots: screenshots.items, documents: importCenter.documents)
    }

    /// Adds shared screenshots to the screenshot list, where each is read and reviewed. Returns how many were added.
    @discardableResult
    func openSharedScreenshots(_ ids: [UUID], currency: String, now: Date = .now) -> Int {
        guard let store = sharedItems.store else { return 0 }
        let chosen = ids.compactMap { sharedItems.item($0) }.filter { $0.isWaiting && !$0.isOpening && $0.file.kind == .screenshot }
            .prefix(ScreenshotImportCenter.maximumPerImport)
        guard !chosen.isEmpty else { return 0 }
        let before = Set(screenshots.items.map(\.id))
        let lookup = StoreCaptureLookup(context: persistence.context, suggester: categorySuggester)
        screenshots.add(chosen.map { SharedScreenshotSource(store: store, file: $0.file) },
                        settings: .init(defaultCurrency: currency, calendar: finance.calendar), lookup: lookup, now: now)
        // Added in the same order.
        let added = screenshots.items.filter { !before.contains($0.id) }
        for (item, shot) in zip(chosen, added) { sharedItems.isHeld(item.id, in: .screenshots(shot.id)) }
        return added.count
    }

    /// Reads a shared statement or CSV file into the imported files. Returns the document's id; nil when it couldn't be
    /// read, with the reason on the item.
    func openSharedDocument(_ id: UUID, currency: String) async -> UUID? {
        guard let item = sharedItems.item(id), item.isWaiting, let data = await sharedItems.open(id) else { return nil }
        let service = StatementImportService(recognizer: textRecognizer)
        switch await importCenter.importShared(filename: item.file.name, data: data, service: service, currency: currency) {
        case .success(let document):
            sharedItems.isHeld(id, in: .files)
            return document
        case .failure(let reason):
            sharedItems.failed(id, reason.message)
            return nil
        }
    }

    /// The document a shared file was opened as, while the imported files still hold it.
    func openedDocument(for id: UUID) -> UUID? {
        guard let item = sharedItems.item(id), item.place == .files else { return nil }
        return importCenter.documents.first { $0.fingerprint == item.file.sha256 }?.id
    }
}
