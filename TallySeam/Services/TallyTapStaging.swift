import Foundation

// Tally Tap background capture (Option A of the Phase 10 proposal, built in Momentum Phase 19 after review).
//
// Phase 10 kept a capture only in memory until TallySeam was unlocked, so it was lost if iOS ended TallySeam first.
// Now the Shortcuts action also writes the capture, exactly as the automation sent it, to its own small file:
//
// - **Write-only.** The action creates one new file and never opens an existing file or the database. It learns
//   nothing about existing records, so running it can't reveal any.
// - **Protected.** `completeUnlessOpen`: a file can be created while the iPhone is locked but can't be read until it's
//   unlocked. Excluded from device backups, not in TallySeam backups.
// - **Untrusted when read.** Only inside TallySeam's app lock, each file is checked (size, version, its name, age)
//   and the capture goes through the same validation as a new one. Anything else is deleted unread.
// - **Never twice.** The capture's id becomes the draft's id, so a file left behind by a crash between saving the
//   draft and deleting the file can't make a second draft.
// - Bounded: at most 20 files of 4 KB, kept at most 7 days. Turning Tally Tap off and Delete All Data remove them.

struct StagedPaymentCapture: Codable, Equatable, Sendable {
    static let currentVersion = 1

    var version = StagedPaymentCapture.currentVersion
    var id: UUID
    var capturedAt: Date
    var amountText: String?
    var merchant: String?
    var cardLabel: String?
    var currencyCode: String?

    var input: PaymentCaptureInput {
        PaymentCaptureInput(amountText: amountText, merchant: merchant, cardLabel: cardLabel, currencyCode: currencyCode)
    }
}

enum TallyTapStagingError: Error, Equatable {
    case full
}

struct TallyTapStaging: Sendable {
    static let maximumFiles = PaymentCaptureLimits.queue
    static let maximumFileBytes = 4_096
    static let maximumFieldLength = 200
    static let maximumAge: TimeInterval = 7 * 24 * 60 * 60
    static let maximumClockSkew: TimeInterval = 5 * 60

    let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "TallyTap/Staging", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    /// Called by the Shortcuts action after the capture was accepted. Creates one new file; reads nothing.
    func stage(_ input: PaymentCaptureInput, id: UUID, capturedAt: Date) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUnlessOpen])
        var excluded = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? excluded.setResourceValues(values)
        // File names only (no contents) to keep the folder bounded.
        let names = (try? fm.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []
        guard names.filter({ $0.hasSuffix(".json") }).count < Self.maximumFiles else { throw TallyTapStagingError.full }
        func clip(_ s: String?) -> String? { s.map { String($0.prefix(Self.maximumFieldLength)) } }
        let staged = StagedPaymentCapture(id: id, capturedAt: capturedAt, amountText: clip(input.amountText), merchant: clip(input.merchant),
                                          cardLabel: clip(input.cardLabel), currencyCode: clip(input.currencyCode))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(staged).write(to: url(for: id), options: [.withoutOverwriting, .completeFileProtectionUnlessOpen])
    }

    /// Inside the app lock only. Every file is untrusted: one that is too large, unreadable, from another version,
    /// misnamed, too old or dated ahead is deleted without being used. Oldest first.
    func pending(now: Date) -> [StagedPaymentCapture] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var result: [StagedPaymentCapture] = []
        for url in files {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let fits = url.pathExtension == "json" && (values?.fileSize.map { $0 <= Self.maximumFileBytes } ?? false)
            let contents = fits ? try? Data(contentsOf: url) : nil
            // It can't be read right now (the iPhone was locked meanwhile): it stays for the next look.
            if fits, contents == nil, let written = values?.contentModificationDate, abs(now.timeIntervalSince(written)) <= Self.maximumAge { continue }
            guard let data = contents,
                  let staged = try? decoder.decode(StagedPaymentCapture.self, from: data),
                  staged.version == StagedPaymentCapture.currentVersion, url.deletingPathExtension().lastPathComponent == staged.id.uuidString,
                  staged.capturedAt <= now.addingTimeInterval(Self.maximumClockSkew), now.timeIntervalSince(staged.capturedAt) <= Self.maximumAge
            else {
                try? fm.removeItem(at: url)
                continue
            }
            result.append(staged)
        }
        return result.sorted { $0.capturedAt != $1.capturedAt ? $0.capturedAt < $1.capturedAt : $0.id.uuidString < $1.id.uuidString }
            .prefix(Self.maximumFiles).map { $0 }
    }

    func remove(id: UUID) {
        try? FileManager.default.removeItem(at: url(for: id))
    }

    /// False when something is still there.
    @discardableResult
    func removeAll() -> Bool {
        try? FileManager.default.removeItem(at: folder)
        return !FileManager.default.fileExists(atPath: folder.path(percentEncoded: false))
    }

    private func url(for id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }
}
