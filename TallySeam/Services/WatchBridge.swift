import Foundation
import Observation
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

// The iPhone side of TallySeam on Apple Watch (docs/WATCH_SETUP.md).
//
// - The watch gets the same privacy-filtered glance as the widgets (`TallyGlance`), sent when TallySeam goes to the
//   background or comes back, with a privacy level of its own (Services/GlancePrivacy.swift). Amounts only after the user
//   chooses them for the watch; with TallySeam's app lock on, the watch gets only that fact and the currency for its
//   keypad until the user chooses otherwise, and never an amount.
// - A payment noted on the watch arrives as a `WatchCapture`. It's checked, kept in a protected file
//   (`WatchCaptureStaging`), and saved as an unfinished Financial Inbox draft only while TallySeam is open and unlocked
//   (the same gate as Tally Tap). It's never recorded as a transaction until the user finishes it on the iPhone.
// - Every capture is answered with a `WatchReceipt`, also when it arrives again, so the watch knows what became of it.
// - The session starts with TallySeam, not with its first screen: iOS may start TallySeam in the background just to hand
//   over a capture.

/// The Apple Watch choices, kept with the other device preferences (UserDefaults, not backed up, reset by Delete All).
struct WatchPreferences: @unchecked Sendable {
    static let pausedKey = "watch.paused"
    static let lastSentKey = "watch.lastSent"
    static let eraseBeforeKey = "watch.eraseBefore"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// What the watch may show. Its own choice, apart from the widgets' on the iPhone.
    var privacy: GlancePrivacyChoice { GlancePrivacyChoice(scope: .watch, defaults: defaults) }
    /// Off by default: the watch shows no money.
    var showAmounts: Bool { privacy.showsAmounts }
    /// On when the user turned "Share with Apple Watch" off. Off by default once the watch app is installed.
    var isPaused: Bool { defaults.bool(forKey: Self.pausedKey) }
    /// When the watch was last given something to show, for the Apple Watch screen.
    var lastSent: Date? { defaults.object(forKey: Self.lastSentKey) as? Date }
    /// When Delete All Data last ran. Payments noted on a watch before it are refused, and a watch that was out of reach
    /// learns of it later. A date, nothing else.
    var eraseBefore: Date? { defaults.object(forKey: Self.eraseBeforeKey) as? Date }

    func setShowAmounts(_ on: Bool) { privacy.setShowsAmounts(on) }
    func setPaused(_ on: Bool) { defaults.set(on, forKey: Self.pausedKey) }
    func setLastSent(_ date: Date?) { defaults.set(date, forKey: Self.lastSentKey) }

    /// Back to how a new iPhone starts.
    func reset() {
        privacy.reset()
        for key in [Self.pausedKey, Self.lastSentKey] { defaults.removeObject(forKey: key) }
    }

    /// Delete All Data: the choices go, and what was noted on a watch until now is not taken any more.
    func eraseEverything(now: Date) {
        reset()
        defaults.set(now, forKey: Self.eraseBeforeKey)
    }
}

/// Where watch captures are saved: `InboxDraftRepository` in the app, a fake in tests.
@MainActor
protocol WatchCaptureDraftStore: AnyObject {
    /// Saves a new draft with this id, or returns the one that already has it.
    func saveNewDraft(_ draft: TransactionDraft, id: UUID, source: InboxDraftSource, now: Date) throws -> InboxDraftRecord
}

extension InboxDraftRepository: WatchCaptureDraftStore {}

/// Captures from the watch, from their arrival to their draft. What waits is on disk (`WatchCaptureStaging`); this only
/// says that something may be waiting.
@MainActor
@Observable
final class WatchCaptureCenter {
    static let shared = WatchCaptureCenter(staging: WatchCaptureStaging())

    struct ProcessingResult: Equatable, Sendable {
        /// Now drafts in the inbox.
        var saved = 0
        /// Couldn't be saved (the inbox is full, or the save failed). They stay waiting.
        var failed = 0
        /// What to tell the watch.
        var receipts: [WatchReceipt] = []
    }

    /// Goes up when a capture arrives, so the root view looks again.
    private(set) var arrivals = 0
    /// How many are waiting to become drafts. File names only.
    private(set) var waitingCount = 0
    let staging: WatchCaptureStaging

    init(staging: WatchCaptureStaging) {
        self.staging = staging
        waitingCount = staging.waitingCount
    }

    /// Checks, keeps and answers what a watch sent. Runs where WatchConnectivity calls, before iOS is told that the
    /// capture was taken. nil when there's no capture in the message, or not even its id can be read.
    nonisolated static func receipt(for message: [String: Any], staging: WatchCaptureStaging, eraseBefore: Date?, now: Date) -> WatchReceipt? {
        guard let id = WatchLinkCoding.captureId(from: message) else { return nil }
        guard let capture = WatchLinkCoding.capture(from: message, now: now) else {
            // One that is too old may be here already, or handled.
            return WatchReceipt(id: id, outcome: staging.wasHandled(id, now: now) ? .inInbox : (staging.isWaiting(id) ? .received : .refused))
        }
        if let eraseBefore, capture.createdAt <= eraseBefore { return WatchReceipt(id: id, outcome: .refused) }
        return WatchReceipt(id: id, outcome: staging.receive(capture, now: now))
    }

    func noteArrival() {
        arrivals += 1
        waitingCount = staging.waitingCount
    }

    /// Saves every waiting capture as an unfinished draft. Call only while TallySeam is unlocked (`TallyTapGate`).
    /// A capture that can't be saved stays waiting. One that was handled before is only answered again.
    @discardableResult
    func process(into store: any WatchCaptureDraftStore, now: Date) -> ProcessingResult {
        var result = ProcessingResult()
        let pending = staging.pending(now: now)
        result.receipts = pending.dropped.map { WatchReceipt(id: $0, outcome: staging.wasHandled($0, now: now) ? .inInbox : .refused) }
        for capture in pending.captures {
            if staging.wasHandled(capture.id, now: now) {
                staging.discard(capture.id)
                result.receipts.append(WatchReceipt(id: capture.id, outcome: .inInbox))
                continue
            }
            do {
                _ = try store.saveNewDraft(Self.draft(from: capture), id: capture.id, source: .watch, now: now)
                try staging.finish(capture.id, now: now)
                result.saved += 1
                result.receipts.append(WatchReceipt(id: capture.id, outcome: .inInbox))
            } catch {
                result.failed += 1
            }
        }
        waitingCount = staging.waitingCount
        return result
    }

    /// Delete All Data: waiting captures go too. False when one is still there.
    @discardableResult
    func reset() -> Bool {
        waitingCount = 0
        return staging.removeAll()
    }

    /// The draft a capture becomes. An amount is kept only when it fits the currency exactly (no rounding); otherwise
    /// what was typed goes into the notes so the user can see it and enter it.
    static func draft(from capture: WatchCapture) -> TransactionDraft {
        var d = TransactionDraft(currencyCode: capture.currencyCode, date: capture.createdAt)
        d.type = capture.isIncome ? .income : .expense
        d.title = capture.note
        if !capture.amountText.isEmpty {
            if let minor = minorUnits(capture.amountText, currencyCode: capture.currencyCode), minor > 0 {
                d.amountText = TransactionDraft.editableAmount(minor, currencyCode: capture.currencyCode)
            } else {
                d.notes = "Typed on Apple Watch: \(capture.amountText) \(capture.currencyCode). Check the amount."
            }
        }
        return d
    }

    /// Exact minor units for a plain amount, or nil when it has more decimals than the currency or is too large.
    static func minorUnits(_ text: String, currencyCode: String) -> Int64? {
        guard WatchCaptureRules.isAmountText(text) else { return nil }
        let decimals = text.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
        guard decimals <= CurrencyMath.exponent(for: currencyCode),
              let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return CurrencyMath.minorUnits(from: value, currencyCode: currencyCode)
    }
}

/// What the Apple Watch screen says about the connection.
enum WatchConnectionStatus: Equatable, Sendable {
    /// Not an iPhone that can have an Apple Watch.
    case unsupported
    /// iOS hasn't answered yet.
    case checking
    case notPaired
    case appNotInstalled
    /// Installed, and "Share with Apple Watch" is off.
    case paused
    /// Installed and sharing. `lastSent` is nil until something was sent.
    case connected(lastSent: Date?)

    static func current(isSupported: Bool, isActivated: Bool, isPaired: Bool, isAppInstalled: Bool, isPaused: Bool,
                        lastSent: Date?) -> WatchConnectionStatus {
        guard isSupported else { return .unsupported }
        guard isActivated else { return .checking }
        guard isPaired else { return .notPaired }
        guard isAppInstalled else { return .appNotInstalled }
        return isPaused ? .paused : .connected(lastSent: lastSent)
    }
}

/// The WatchConnectivity session. Sends nothing without a paired watch that has TallySeam installed.
@MainActor
@Observable
final class WatchBridge: NSObject {
    static let shared = WatchBridge()

    /// True once the session is active and the paired watch has TallySeam's watch app.
    private(set) var isWatchAppInstalled = false
    private(set) var isPaired = false
    private(set) var isActivated = false
    /// When the watch was last given something to show.
    private(set) var lastSent: Date?
    /// Answers for the watch that couldn't go out yet. As TallySeam starts, what waits is saved before iOS has the
    /// connection ready.
    @ObservationIgnored private(set) var unsent: [WatchReceipt] = []

    var canSend: Bool { isActivated && isPaired && isWatchAppInstalled }

    override init() {
        super.init()
        lastSent = WatchPreferences().lastSent
    }

    static var isSupported: Bool {
        #if canImport(WatchConnectivity)
        return WCSession.isSupported()
        #else
        return false
        #endif
    }

    func status(isPaused: Bool) -> WatchConnectionStatus {
        .current(isSupported: Self.isSupported, isActivated: isActivated, isPaired: isPaired, isAppInstalled: isWatchAppInstalled,
                 isPaused: isPaused, lastSent: lastSent)
    }

    func start() {
        #if canImport(WatchConnectivity)
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        #endif
    }

    /// What the watch is sent: the glance and the keypad's currency, or the word to forget them when sharing is off or
    /// there's nothing to show. Delete All Data's date always goes along, for a watch that was out of reach at the time.
    static func context(glance: TallyGlance?, currencyCode: String?, preferences: WatchPreferences) -> [String: Any] {
        var context: [String: Any] = [:]
        if let glance, !preferences.isPaused, let data = try? WatchLinkCoding.encode(glance.applyingPrivacyRules()) {
            context[WatchLinkKeys.glance] = data
            if let currencyCode { context[WatchLinkKeys.currency] = currencyCode }
        } else {
            context[WatchLinkKeys.erase] = true
        }
        if let date = preferences.eraseBefore { context[WatchLinkKeys.eraseBefore] = date.timeIntervalSince1970 }
        return context
    }

    /// Sends the current glance, or tells the watch to forget it when sharing is off. The system keeps only the newest and
    /// delivers it when the watch is in reach. False when the system didn't take it, so the watch may still show what it
    /// had; then it has to be sent again.
    @discardableResult
    func send(_ glance: TallyGlance?, currencyCode: String? = nil, preferences: WatchPreferences = WatchPreferences(), now: Date = .now) -> Bool {
        #if canImport(WatchConnectivity)
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, canSend else { return false }
        let context = Self.context(glance: glance, currencyCode: currencyCode, preferences: preferences)
        guard (try? WCSession.default.updateApplicationContext(context)) != nil else { return false }
        lastSent = context[WatchLinkKeys.glance] == nil ? nil : now
        preferences.setLastSent(lastSent)
        return true
        #else
        return false
        #endif
    }

    /// Tells the watch what became of its captures: now, or once the connection is ready. Queued by the system until the
    /// watch is in reach.
    func confirm(_ receipts: [WatchReceipt]) {
        guard !receipts.isEmpty else { return }
        let ids = Set(receipts.map(\.id))
        unsent = unsent.filter { !ids.contains($0.id) } + receipts
        sendReceipts()
    }

    private func sendReceipts() {
        #if canImport(WatchConnectivity)
        guard !unsent.isEmpty, WCSession.isSupported(), WCSession.default.activationState == .activated, canSend else { return }
        for start in stride(from: 0, to: unsent.count, by: WatchReceipt.maximumPerMessage) {
            let part = unsent[start..<min(start + WatchReceipt.maximumPerMessage, unsent.count)]
            WCSession.default.transferUserInfo(WatchLinkCoding.message(for: Array(part)))
        }
        unsent = []
        #endif
    }

    /// Delete All Data, or sharing turned off: the watch forgets what it was sent.
    func erase(preferences: WatchPreferences = WatchPreferences()) { send(nil, preferences: preferences) }

    fileprivate func update(activated: Bool, paired: Bool, installed: Bool) {
        isActivated = activated
        isPaired = paired
        isWatchAppInstalled = installed
        sendReceipts()
    }
}

#if canImport(WatchConnectivity)
extension WatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        report(session)
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) { report(session) }

    /// Switching to another watch: start again for the new one.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        report(session)
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) { report(session) }

    private nonisolated func report(_ session: WCSession) {
        let activated = session.activationState == .activated
        let paired = activated && session.isPaired
        let installed = activated && session.isWatchAppInstalled
        Task { @MainActor in self.update(activated: activated, paired: paired, installed: installed) }
    }

    /// A capture the system delivered, perhaps while the iPhone is locked. It's on disk before this returns; the answer
    /// goes back the same way.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        guard let receipt = take(userInfo) else { return }
        session.transferUserInfo(WatchLinkCoding.message(for: [receipt]))
    }

    /// The same capture sent directly because both are in reach: answered at once.
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        replyHandler(take(message).map { WatchLinkCoding.message(for: [$0]) } ?? [:])
    }

    private nonisolated func take(_ message: [String: Any]) -> WatchReceipt? {
        let receipt = WatchCaptureCenter.receipt(for: message, staging: WatchCaptureStaging(), eraseBefore: WatchPreferences().eraseBefore,
                                                 now: Date())
        if receipt?.outcome == .received { Task { @MainActor in WatchCaptureCenter.shared.noteArrival() } }
        return receipt
    }
}
#endif
