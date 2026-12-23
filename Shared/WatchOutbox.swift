import Foundation

// What the watch keeps about the payments noted on it, until the iPhone says what became of each. Foundation only, so the
// rules are tested with the iPhone app. A capture stays here, on disk, from the moment it is noted: closing the app,
// restarting the watch or being away from the iPhone for days loses nothing, and the same capture can be sent again
// without becoming a second entry (the iPhone goes by its id).

struct WatchOutboxItem: Codable, Equatable, Sendable, Identifiable {
    enum State: String, Codable, Sendable {
        /// Not on the iPhone yet, as far as the watch knows. The system or a retry still has to deliver it.
        case waiting
        /// Handed over to the iPhone, which hasn't answered yet.
        case sent
        /// The iPhone keeps it, and puts it into the Financial Inbox once TallySeam is open and unlocked.
        case received
        /// In the Financial Inbox. Its wording is no longer kept here.
        case inInbox
        /// The iPhone can't use it.
        case refused
    }

    var capture: WatchCapture
    var state = State.waiting
    /// When the state last changed.
    var changedAt: Date
    /// The last try to hand it over failed.
    var lastTryFailed = false

    var id: UUID { capture.id }

    /// The iPhone has it, so it doesn't have to be sent again.
    var isSettled: Bool { state == .received || state == .inInbox || state == .refused }

    /// After a failed try at once, otherwise once the answer is late.
    func offersRetry(now: Date) -> Bool {
        guard !isSettled else { return false }
        return lastTryFailed || now.timeIntervalSince(changedAt) >= 20
    }
}

struct WatchOutbox: Codable, Equatable, Sendable {
    static let currentVersion = 1
    /// The most payments that can wait at once. More would mean the watch hasn't met its iPhone for a long time.
    static let limit = 20
    /// How long a payment that is in the inbox stays in the list, so what happened to it can be seen.
    static let keepsFinishedFor: TimeInterval = 12 * 60 * 60
    /// How long one the iPhone refused stays, unless it is removed.
    static let keepsRefusedFor: TimeInterval = 7 * 24 * 60 * 60
    /// The iPhone normally answers in seconds. After this long without an answer a payment is sent again.
    static let answerTime: TimeInterval = 10 * 60
    /// One that waits on the iPhone is asked about again after a day, in case the last answer never came.
    static let asksAgainAfter: TimeInterval = 24 * 60 * 60

    var version = WatchOutbox.currentVersion
    /// Newest first.
    private(set) var items: [WatchOutboxItem] = []

    /// Not confirmed by the iPhone yet.
    var unsettled: [WatchOutboxItem] { items.filter { !$0.isSettled } }

    subscript(id: UUID) -> WatchOutboxItem? { items.first { $0.id == id } }

    /// Keeps a new capture. False when it's already here or too many are waiting.
    mutating func add(_ capture: WatchCapture, now: Date) -> Bool {
        guard self[capture.id] == nil, unsettled.count < Self.limit else { return false }
        items.insert(WatchOutboxItem(capture: capture, changedAt: now), at: 0)
        return true
    }

    /// The system finished handing it over, or couldn't.
    mutating func handedOver(_ id: UUID, succeeded: Bool, now: Date) {
        change(id) { item in
            guard !item.isSettled else { return }
            item.state = succeeded ? .sent : .waiting
            item.lastTryFailed = !succeeded
            item.changedAt = now
        }
    }

    /// What the iPhone says. The inbox is the last word: an answer that arrives late never takes it back.
    mutating func apply(_ receipt: WatchReceipt, now: Date) {
        change(receipt.id) { item in
            guard item.state != .inInbox else { return }
            item.lastTryFailed = false
            switch receipt.outcome {
            case .received: item.state = .received
            case .full: item.state = .waiting
            case .refused: item.state = .refused
            case .inInbox:
                item.state = .inInbox
                item.capture.amountText = ""
                item.capture.note = ""
            }
            item.changedAt = now
        }
    }

    /// What should be handed over now: everything the iPhone hasn't confirmed, except what the system is still
    /// delivering (`underway`) and what was sent so recently that the answer is still to come. Sending one again is how
    /// the watch asks about it: the iPhone answers a capture it already has.
    func toSend(underway: Set<UUID>, now: Date, retryingNow: Bool = false) -> [WatchCapture] {
        items.reversed().filter { item in
            guard !underway.contains(item.id) else { return false }
            let quietFor = abs(now.timeIntervalSince(item.changedAt))
            switch item.state {
            case .waiting: return true
            case .sent: return retryingNow || quietFor >= Self.answerTime
            case .received: return quietFor >= Self.asksAgainAfter
            case .inInbox, .refused: return false
            }
        }.map(\.capture)
    }

    /// Payments that waited too long are refused, as the iPhone would; finished ones leave after a while.
    mutating func tidy(now: Date) {
        for item in items where !item.isSettled && now.timeIntervalSince(item.capture.createdAt) > WatchCaptureRules.maximumAge {
            change(item.id) { $0.state = .refused; $0.changedAt = now }
        }
        items.removeAll { item in
            let age = now.timeIntervalSince(item.changedAt)
            switch item.state {
            case .inInbox: return age > Self.keepsFinishedFor
            case .refused: return age > Self.keepsRefusedFor
            // The inbox answer only comes once TallySeam is opened on the iPhone.
            case .received: return now.timeIntervalSince(item.capture.createdAt) > WatchCaptureRules.keptOnPhone
            case .waiting, .sent: return false
            }
        }
    }

    mutating func remove(_ id: UUID) { items.removeAll { $0.id == id } }

    /// Delete All Data on the iPhone: what was noted before it goes too.
    mutating func forget(before date: Date) { items.removeAll { $0.capture.createdAt <= date } }

    private mutating func change(_ id: UUID, _ body: (inout WatchOutboxItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        body(&items[i])
    }
}

/// Keeps the outbox in one small file on the watch: readable after the first unlock since a restart (the iPhone may answer
/// while the watch is off the wrist), and never in a backup.
struct WatchOutboxStore: Sendable {
    static let fileName = "Outbox.json"
    static let maximumBytes = 64 * 1024

    let folder: URL

    init(folder: URL) { self.folder = folder }

    private var fileURL: URL { folder.appending(path: Self.fileName) }

    func write(_ outbox: WatchOutbox) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try WatchLinkCoding.encode(outbox).write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        var file = fileURL
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
    }

    /// Empty when there is none. A file that can't be read is left alone: the watch may not have been unlocked yet.
    func read() throws -> WatchOutbox {
        guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else { return WatchOutbox() }
        let data = try Data(contentsOf: fileURL)
        guard let outbox = WatchLinkCoding.decode(WatchOutbox.self, from: data, maximumBytes: Self.maximumBytes),
              outbox.version == WatchOutbox.currentVersion else { return WatchOutbox() }
        return outbox
    }

    func delete() { try? FileManager.default.removeItem(at: fileURL) }
}
