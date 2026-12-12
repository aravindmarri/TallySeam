import Foundation
import Observation
#if canImport(WatchConnectivity)
import WatchConnectivity
#endif

// Momentum Phase 16: the iPhone side of TallySeam on Apple Watch.
//
// - The watch gets the same privacy-filtered glance as the widgets (`TallyGlance`), sent when TallySeam goes to the
//   background or comes back. Amounts only after the user turns on "Show Amounts on Apple Watch" (off by default);
//   with TallySeam's app lock on, the watch gets nothing but that fact.
// - A payment noted on the watch arrives as a `WatchCapture`. It's checked, kept in memory, and saved as an unfinished
//   Financial Inbox draft only while TallySeam is open and unlocked (the same gate as Tally Tap). It's never recorded
//   as a transaction until the user finishes it on the iPhone.
// - Nothing here runs until the watch app is installed, which needs the maintainer's watch setup
//   (docs/WATCH_SETUP.md). Until then the session reports no watch app and nothing is sent.

/// The Apple Watch choices, kept with the other device preferences (UserDefaults, not backed up, reset by Delete All).
struct WatchPreferences: @unchecked Sendable {
    static let showAmountsKey = "watch.showAmounts"
    static let pausedKey = "watch.paused"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Off by default: the watch shows states and counts, not money.
    var showAmounts: Bool { defaults.bool(forKey: Self.showAmountsKey) }
    /// On when the user turned "Share with Apple Watch" off. Off by default once the watch app is installed.
    var isPaused: Bool { defaults.bool(forKey: Self.pausedKey) }

    func setShowAmounts(_ on: Bool) { defaults.set(on, forKey: Self.showAmountsKey) }
    func setPaused(_ on: Bool) { defaults.set(on, forKey: Self.pausedKey) }

    func reset() {
        defaults.removeObject(forKey: Self.showAmountsKey)
        defaults.removeObject(forKey: Self.pausedKey)
    }
}

/// Where watch captures are saved: `InboxDraftRepository` in the app, a fake in tests.
@MainActor
protocol WatchCaptureDraftStore: AnyObject {
    func saveDraft(_ draft: TransactionDraft, replacing id: UUID?, source: InboxDraftSource, now: Date) throws -> InboxDraftRecord
}

extension InboxDraftRepository: WatchCaptureDraftStore {}

/// Captures from the watch waiting to be saved as drafts. Memory only.
@MainActor
@Observable
final class WatchCaptureCenter {
    static let shared = WatchCaptureCenter()
    static let queueLimit = 20
    static let rememberedIds = 200
    static let idMemory: TimeInterval = 24 * 60 * 60

    struct ProcessingResult: Equatable, Sendable {
        var saved = 0
        var failed = 0
    }

    private(set) var waiting: [WatchCapture] = []
    /// How many were saved to the inbox since TallySeam was last opened. Shown once, then cleared.
    private(set) var savedSinceShown = 0
    private var seen: [UUID: Date] = [:]

    init() {}

    /// Queues a checked capture. Refuses a repeat of one seen in the last day, and anything past the queue limit.
    @discardableResult
    func receive(_ capture: WatchCapture, now: Date) -> Bool {
        seen = seen.filter { now.timeIntervalSince($0.value) < Self.idMemory }
        guard seen[capture.id] == nil, waiting.count < Self.queueLimit else { return false }
        seen[capture.id] = now
        if seen.count > Self.rememberedIds, let oldest = seen.min(by: { $0.value < $1.value })?.key { seen[oldest] = nil }
        waiting.append(capture)
        return true
    }

    /// Saves every waiting capture as an unfinished draft. Call only while TallySeam is unlocked (`TallyTapGate`).
    /// A capture that can't be saved stays waiting.
    @discardableResult
    func process(into store: any WatchCaptureDraftStore, now: Date) -> ProcessingResult {
        var result = ProcessingResult()
        var still: [WatchCapture] = []
        for capture in waiting {
            do {
                _ = try store.saveDraft(Self.draft(from: capture), replacing: nil, source: .watch, now: now)
                result.saved += 1
            } catch {
                result.failed += 1
                still.append(capture)
            }
        }
        waiting = still
        savedSinceShown += result.saved
        return result
    }

    func markShown() { savedSinceShown = 0 }

    /// Delete All Data: waiting captures go too.
    func reset() {
        waiting = []
        seen = [:]
        savedSinceShown = 0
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

/// The WatchConnectivity session. Does nothing on an iPhone without a paired watch that has TallySeam installed.
@MainActor
@Observable
final class WatchBridge: NSObject {
    static let shared = WatchBridge()

    /// True once the session is active and the paired watch has TallySeam's watch app.
    private(set) var isWatchAppInstalled = false
    private(set) var isPaired = false

    var canSend: Bool { isPaired && isWatchAppInstalled }

    override init() { super.init() }

    func start() {
        #if canImport(WatchConnectivity)
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        #endif
    }

    /// Sends the current glance, or tells the watch to forget it when sharing is off.
    func send(_ glance: TallyGlance?, preferences: WatchPreferences = WatchPreferences()) {
        #if canImport(WatchConnectivity)
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, canSend else { return }
        let context: [String: Any]
        if let glance, !preferences.isPaused, let data = try? WatchLinkCoding.encode(glance.applyingPrivacyRules()) {
            context = [WatchLinkKeys.glance: data]
        } else {
            context = [WatchLinkKeys.erase: true]
        }
        try? WCSession.default.updateApplicationContext(context)
        #endif
    }

    /// Delete All Data, or sharing turned off: the watch forgets what it was sent.
    func erase() { send(nil) }

    fileprivate func update(paired: Bool, installed: Bool) {
        isPaired = paired
        isWatchAppInstalled = installed
    }
}

#if canImport(WatchConnectivity)
extension WatchBridge: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        let paired = activationState == .activated && session.isPaired
        let installed = activationState == .activated && session.isWatchAppInstalled
        Task { @MainActor in self.update(paired: paired, installed: installed) }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}

    /// Switching to another watch: start again for the new one.
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        session.activate()
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        let paired = session.isPaired
        let installed = session.isWatchAppInstalled
        Task { @MainActor in self.update(paired: paired, installed: installed) }
    }

    /// A capture from the watch. Checked here; nothing is saved until TallySeam is open and unlocked.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        let now = Date()
        guard let capture = WatchLinkCoding.capture(from: userInfo, now: now) else { return }
        Task { @MainActor in WatchCaptureCenter.shared.receive(capture, now: now) }
    }
}
#endif
