import Foundation

// Payments noted on Apple Watch, from the moment they reach this iPhone until they are in the Financial Inbox.
//
// iOS may hand TallySeam a capture in the background, with the iPhone locked, and end TallySeam again before anyone
// opens it. So a capture is written to its own small file before the watch is told that it arrived:
//
// - **Protected.** `completeUnlessOpen`: a file can be created while the iPhone is locked, but can't be read until it's
//   unlocked. Excluded from device backups, not in TallySeam backups.
// - **Whole or not at all.** It's written under another name first and moved into place, so a write that was cut short is
//   never confirmed to the watch and never read.
// - **Untrusted when read.** Only inside TallySeam's app lock, each file is checked again like a new arrival. Anything
//   else is deleted unread.
// - **Never twice.** The capture's id is the file's name, the draft's id, and stays in a list of handled ids (ids and
//   dates, nothing else) for longer than a watch can keep sending the same capture. A repeat finds the file, the draft or
//   the list; a draft that was finished or discarded doesn't come back.
// - Bounded: at most 50 files of 2 KB, kept at most 30 days. Delete All Data removes the folder.

struct WatchCaptureStaging: Sendable {
    static let maximumFiles = 50
    static let maximumAge = WatchCaptureRules.keptOnPhone
    /// Longer than `WatchCaptureRules.maximumAge`, after which a repeat is refused for its age.
    static let remembersHandledFor: TimeInterval = 14 * 24 * 60 * 60
    static let maximumHandled = 500
    static let maximumHandledBytes = 64 * 1024

    let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Watch/Captures", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    /// Keeps a checked capture and says what to tell the watch. Called on whatever thread the capture arrives on, and
    /// finished before iOS is told that TallySeam has taken it. Doesn't read any capture.
    func receive(_ capture: WatchCapture, now: Date) -> WatchReceipt.Outcome {
        if handled(now: now)[capture.id] != nil { return .inInbox }
        let fm = FileManager.default
        let url = url(for: capture.id)
        if isWaiting(capture.id) { return .received }
        let part = folder.appending(path: "\(capture.id.uuidString)-\(UUID().uuidString).part")
        do {
            try prepareFolder()
            guard waitingCount < Self.maximumFiles else { return .full }
            try WatchLinkCoding.encode(capture).write(to: part, options: [.withoutOverwriting, .completeFileProtectionUnlessOpen])
            try fm.moveItem(at: part, to: url)
            return .received
        } catch {
            try? fm.removeItem(at: part)
            // The same capture arriving twice at once: the other one is in place.
            return isWaiting(capture.id) ? .received : .full
        }
    }

    /// How many are kept. File names only.
    var waitingCount: Int {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        return names.filter { $0.hasSuffix(Self.suffix) }.count
    }

    /// Inside the app lock only. Oldest first. `dropped` are ids of files that can't be used any more, already deleted.
    func pending(now: Date) -> (captures: [WatchCapture], dropped: [UUID]) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else {
            return ([], [])
        }
        var captures: [WatchCapture] = []
        var dropped: [UUID] = []
        for url in files where url.lastPathComponent != Self.handledName {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            guard url.lastPathComponent.hasSuffix(Self.suffix) else {
                // Left behind by a write that was cut short. One being written right now is only seconds old.
                if let written = values?.contentModificationDate, abs(now.timeIntervalSince(written)) > 60 { try? fm.removeItem(at: url) }
                continue
            }
            let name = url.deletingPathExtension().lastPathComponent
            let fits = values?.fileSize.map { $0 <= WatchCapture.maximumBytes } ?? false
            let contents = fits ? try? Data(contentsOf: url) : nil
            // It can't be read right now (the iPhone was locked meanwhile): it stays for the next look.
            if fits, contents == nil, let written = values?.contentModificationDate, abs(now.timeIntervalSince(written)) < Self.maximumAge { continue }
            guard let data = contents,
                  let capture = WatchLinkCoding.decode(WatchCapture.self, from: data, maximumBytes: WatchCapture.maximumBytes),
                  capture.id.uuidString == name,
                  let checked = WatchCaptureRules.validated(capture, now: now, maximumAge: Self.maximumAge)
            else {
                try? fm.removeItem(at: url)
                if let id = UUID(uuidString: name) { dropped.append(id) }
                continue
            }
            captures.append(checked)
        }
        captures.sort { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
        return (captures, dropped)
    }

    /// The capture's draft is saved: its id is remembered first, then the file goes. Stopped in between, the file is read
    /// again and finds the list or the draft.
    func finish(_ id: UUID, now: Date) throws {
        var ids = handled(now: now)
        ids[id] = now
        if ids.count > Self.maximumHandled {
            for extra in ids.sorted(by: { $0.value < $1.value }).prefix(ids.count - Self.maximumHandled) { ids[extra.key] = nil }
        }
        try prepareFolder()
        let list = ids.map { Handled(id: $0.key, at: $0.value) }.sorted { $0.at < $1.at }
        try WatchLinkCoding.encode(list).write(to: handledURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try? FileManager.default.removeItem(at: url(for: id))
    }

    func wasHandled(_ id: UUID, now: Date) -> Bool { handled(now: now)[id] != nil }

    func isWaiting(_ id: UUID) -> Bool { FileManager.default.fileExists(atPath: url(for: id).path(percentEncoded: false)) }

    /// Removes a file whose capture was already handled.
    func discard(_ id: UUID) { try? FileManager.default.removeItem(at: url(for: id)) }

    /// Delete All Data. False when something is still there.
    @discardableResult
    func removeAll() -> Bool {
        try? FileManager.default.removeItem(at: folder)
        return !FileManager.default.fileExists(atPath: folder.path(percentEncoded: false))
    }

    // MARK: Files

    private struct Handled: Codable {
        var id: UUID
        var at: Date
    }

    private static let suffix = ".json"
    private static let handledName = "Handled.list"

    private var handledURL: URL { folder.appending(path: Self.handledName) }

    private func url(for id: UUID) -> URL { folder.appending(path: id.uuidString + Self.suffix) }

    private func handled(now: Date) -> [UUID: Date] {
        guard let data = try? Data(contentsOf: handledURL),
              let list = WatchLinkCoding.decode([Handled].self, from: data, maximumBytes: Self.maximumHandledBytes) else { return [:] }
        return Dictionary(list.filter { now.timeIntervalSince($0.at) < Self.remembersHandledFor }.map { ($0.id, $0.at) }, uniquingKeysWith: max)
    }

    private func prepareFolder() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        var excluded = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
    }
}
