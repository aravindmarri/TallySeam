import CryptoKit
import Foundation

// The hand-over between the Share extension and TallySeam: a small, protected folder in an App Group that only these two
// have (docs/SHARE_EXTENSION.md).
//
// - **Isolated.** Its own App Group. The widgets, the complications and the watch app have another one, so they can't
//   reach these files.
// - **Protected.** Complete file protection: unreadable while the iPhone is locked. Not in device backups, not in
//   TallySeam's backups. Random names; the original name is only in the note.
// - **Whole or not at all.** A file is copied in small pieces under a temporary name, then renamed, and its note is
//   written last. Without a note it doesn't exist for TallySeam, and it is deleted when it has been there for an hour.
// - **Untrusted when read.** Every note is checked (size, version, name, age, format, limits, the file's real size), and
//   the content against its fingerprint before it is used. What doesn't pass is deleted.
// - **Bounded.** At most 20 files and 7 days. Reviewing or removing a file and Delete All Data remove it.

/// Lets the extension stop a copy when the person taps Cancel.
final class ShareCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false

    init() {}

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped
    }

    func cancel() {
        lock.lock()
        stopped = true
        lock.unlock()
    }
}

/// A finished copy without a note yet. TallySeam doesn't see it until it is saved.
struct PreparedSharedFile: Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var format: SharedFileFormat
    var suggestedKind: SharedFileKind
    var byteCount: Int
    var sha256: String
}

struct ShareHandover: Sendable {
    static let appGroupIdentifier = "group.io.github.aravindmarri.tallyseam.share"

    let folder: URL
    /// Free bytes for something the person asked for; nil when iOS doesn't say. Replaced in tests.
    var freeSpace: @Sendable (URL) -> Int64? = { ShareHandover.availableSpace(at: $0) }

    init(folder: URL) { self.folder = folder }

    /// nil in a build without the App Group: sharing then says so, and the app shows nothing waiting.
    static func live() -> ShareHandover? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier).map {
            ShareHandover(folder: $0.appendingPathComponent("SharedFiles", isDirectory: true))
        }
    }

    // MARK: The extension's side

    /// Copies a file in small pieces, so even a large one never has to fit in memory. Nothing in it is read beyond the first
    /// bytes, which say what format it is. A copy that fails or is stopped leaves nothing behind.
    func copy(from source: URL, name: String, declared: SharedFileFormat? = nil,
              cancellation: ShareCancellation? = nil) -> Result<PreparedSharedFile, SharedFileProblem> {
        guard let input = try? FileHandle(forReadingFrom: source) else { return .failure(.unreadable) }
        defer { try? input.close() }
        guard let header = try? input.read(upToCount: SharedFileFormat.headerBytes) ?? Data() else { return .failure(.unreadable) }
        let format: SharedFileFormat
        switch SharedFileFormat.detect(name: name, header: header, declared: declared) {
        case .success(let found): format = found
        case .failure(let problem): return .failure(problem)
        }
        let tooLarge = SharedFileProblem.tooLarge(maximumBytes: format.maximumBytes)
        let expected = (try? source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard expected <= format.maximumBytes else { return .failure(tooLarge) }
        guard prepareFolder() else { return .failure(.unavailable) }
        if let free = freeSpace(folder), free < Int64(expected) + ShareLimits.freeSpaceReserve { return .failure(.noSpace) }

        let id = UUID()
        let partial = url(id, .partial)
        var finished = false
        defer { if !finished { try? FileManager.default.removeItem(at: partial) } }
        guard FileManager.default.createFile(atPath: partial.path, contents: nil, attributes: [.protectionKey: FileProtectionType.complete]),
              let output = try? FileHandle(forWritingTo: partial) else { return .failure(.unavailable) }
        defer { try? output.close() }

        var hash = SHA256()
        var count = 0
        do {
            try input.seek(toOffset: 0)
            while true {
                if cancellation?.isCancelled == true { return .failure(.cancelled) }
                let more = try Self.inPool { () -> Bool in
                    guard let piece = try input.read(upToCount: ShareLimits.chunkBytes), !piece.isEmpty else { return false }
                    count += piece.count
                    guard count <= format.maximumBytes else { throw tooLarge }
                    hash.update(data: piece)
                    try output.write(contentsOf: piece)
                    return true
                }
                if !more { break }
            }
            try output.synchronize()
            try output.close()
            try FileManager.default.moveItem(at: partial, to: url(id, .file))
        } catch let problem as SharedFileProblem {
            return .failure(problem)
        } catch {
            return .failure(Self.isOutOfSpace(error) ? .noSpace : .unreadable)
        }
        finished = true
        guard count > 0 else {
            discard(id)
            return .failure(.empty)
        }
        return .success(PreparedSharedFile(id: id, name: SharedFile.displayName(name, format: format), format: format,
                                           suggestedKind: format.suggestedKind(name: name, header: header), byteCount: count,
                                           sha256: hash.finalize().map { String(format: "%02x", $0) }.joined()))
    }

    /// Writes the note, which makes the copy exist for TallySeam. Refused when the copy is gone (Delete All Data ran
    /// meanwhile) or as many files as are kept already wait.
    func save(_ prepared: PreparedSharedFile, as kind: SharedFileKind, now: Date) -> Result<SharedFile, SharedFileProblem> {
        guard fileSize(prepared.id) == prepared.byteCount else { return .failure(.unreadable) }
        guard pending(now: now).count < ShareLimits.maximumWaiting else { return .failure(.tooManyWaiting) }
        let file = SharedFile(id: prepared.id, name: prepared.name, format: prepared.format,
                              kind: prepared.format.kinds.contains(kind) ? kind : prepared.suggestedKind,
                              byteCount: prepared.byteCount, sha256: prepared.sha256, sharedAt: now)
        do {
            try write(file)
            return .success(file)
        } catch {
            return .failure(Self.isOutOfSpace(error) ? .noSpace : .unavailable)
        }
    }

    /// Forgets a copy that wasn't saved.
    func discard(_ id: UUID) {
        for part in Part.allCases { try? FileManager.default.removeItem(at: url(id, part)) }
    }

    // MARK: TallySeam's side

    /// The files waiting, oldest first, each checked. Expired ones and anything that doesn't pass are deleted.
    func pending(now: Date) -> [SharedFile] {
        var result: [SharedFile] = []
        for entry in contents() where entry.pathExtension == Part.note.rawValue {
            switch check(entry, now: now) {
            case .good(let file): result.append(file)
            // Protected while the iPhone is locked: it stays for the next look.
            case .locked: continue
            case .bad:
                try? FileManager.default.removeItem(at: entry)
                if let id = UUID(uuidString: entry.deletingPathExtension().lastPathComponent) { discard(id) }
            }
        }
        return result.sorted { ($0.sharedAt, $0.id.uuidString) < ($1.sharedAt, $1.id.uuidString) }
    }

    /// Deletes what an interrupted share left behind, files past their time, and anything that doesn't belong here. A copy
    /// younger than an hour stays: the extension may still be making it.
    func cleanUp(now: Date) {
        _ = pending(now: now)
        for entry in contents() where entry.pathExtension != Part.note.rawValue {
            let note = entry.deletingPathExtension().appendingPathExtension(Part.note.rawValue)
            if entry.pathExtension == Part.file.rawValue, FileManager.default.fileExists(atPath: note.path) { continue }
            if let age = Self.age(of: entry, now: now), age < ShareLimits.abandonedAfter { continue }
            try? FileManager.default.removeItem(at: entry)
        }
    }

    /// The content, only when it is exactly what was shared.
    func read(_ file: SharedFile) -> Result<Data, SharedFileProblem> {
        guard fileSize(file.id) == file.byteCount, file.byteCount <= file.format.maximumBytes,
              let data = try? Data(contentsOf: url(file.id, .file)) else { return .failure(.unreadable) }
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return hash == file.sha256 ? .success(data) : .failure(.damaged)
    }

    /// Keeps a changed kind, or that the file was shown. Never brings back a note that is gone.
    func update(_ file: SharedFile) {
        guard fileSize(file.id) != nil, FileManager.default.fileExists(atPath: url(file.id, .note).path) else { return }
        try? write(file)
    }

    /// The note goes first: if this is interrupted, what is left is an ordinary leftover copy.
    func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(id, .note))
        discard(id)
    }

    /// Delete All Data. False when something is still there.
    @discardableResult
    func removeAll() -> Bool {
        try? FileManager.default.removeItem(at: folder)
        return !FileManager.default.fileExists(atPath: folder.path)
    }

    /// Where a waiting file is, for a small preview.
    func location(of file: SharedFile) -> URL { url(file.id, .file) }

    // MARK: Files

    private enum Part: String, CaseIterable { case note = "json", file = "shared", partial }

    private func url(_ id: UUID, _ part: Part) -> URL { folder.appendingPathComponent("\(id.uuidString).\(part.rawValue)") }

    private func contents() -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey])) ?? []
    }

    private func prepareFolder() -> Bool {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
        } catch { return false }
        var excluded = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
        return true
    }

    private func write(_ file: SharedFile) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(file).write(to: url(file.id, .note), options: [.atomic, .completeFileProtection])
    }

    /// Size of the copy; nil when it isn't there or isn't an ordinary file.
    private func fileSize(_ id: UUID) -> Int? {
        guard let values = try? url(id, .file).resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), values.isRegularFile == true else { return nil }
        return values.fileSize
    }

    private enum Checked { case good(SharedFile), locked, bad }

    private func check(_ entry: URL, now: Date) -> Checked {
        guard let size = (try? entry.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= ShareLimits.maximumNoteBytes else { return .bad }
        guard let data = try? Data(contentsOf: entry) else {
            return (Self.age(of: entry, now: now) ?? .infinity) < ShareLimits.maximumAge ? .locked : .bad
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard var file = try? decoder.decode(SharedFile.self, from: data), file.version == SharedFile.currentVersion,
              entry.deletingPathExtension().lastPathComponent == file.id.uuidString,
              file.sharedAt <= now.addingTimeInterval(ShareLimits.maximumClockSkew), now < file.expiresAt,
              file.byteCount > 0, file.byteCount <= file.format.maximumBytes, fileSize(file.id) == file.byteCount,
              file.format.kinds.contains(file.kind),
              file.sha256.utf8.count == 64, file.sha256.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return .bad }
        file.name = SharedFile.displayName(file.name, format: file.format)
        return .good(file)
    }

    /// Since the file was last written; also right when the clock was set back.
    private static func age(of entry: URL, now: Date) -> TimeInterval? {
        (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate.map { abs(now.timeIntervalSince($0)) }
    }

    private static func availableSpace(at folder: URL) -> Int64? {
        #if canImport(Darwin)
        return (try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        #else
        return nil
        #endif
    }

    private static func isOutOfSpace(_ error: any Error) -> Bool {
        let e = error as NSError
        if e.domain == NSPOSIXErrorDomain && e.code == Int(ENOSPC) { return true }
        if e.domain == NSCocoaErrorDomain && e.code == CocoaError.fileWriteOutOfSpace.rawValue { return true }
        return (e.userInfo[NSUnderlyingErrorKey] as? NSError).map(isOutOfSpace) ?? false
    }

    /// Frees each piece before the next one is read.
    private static func inPool<T>(_ work: () throws -> T) throws -> T {
        #if canImport(Darwin)
        return try autoreleasepool { try work() }
        #else
        return try work()
        #endif
    }
}
