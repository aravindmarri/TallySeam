import Foundation
import Observation
import WatchConnectivity
import WatchKit
import WidgetKit

// The watch side of the link with TallySeam on iPhone (see Shared/WatchLink.swift).
//
// - The latest privacy-filtered glance, kept in the watch's own App Group container for the complications. Never a
//   transaction, merchant, account or the database.
// - The payments noted here, kept on disk (Shared/WatchOutbox.swift) until the iPhone says what became of each. A payment
//   is written down first and handed over second. The system's queue delivers it even when TallySeam isn't running; while
//   the iPhone is in reach it is also sent directly, for a quick answer. The iPhone makes one entry of both.

@MainActor
@Observable
final class WatchSessionModel: NSObject {
    static let shared: WatchSessionModel = {
        #if DEBUG
        if let demo = WatchDemo.requested { return demo.makeModel() }
        #endif
        return WatchSessionModel()
    }()

    enum KeepResult: Equatable {
        case kept(UUID)
        /// `WatchOutbox.limit` are waiting already.
        case tooMany
        case notSaved
    }

    var glance: TallyGlance? { keeper.glance }
    private(set) var outbox = WatchOutbox()
    /// The currency TallySeam uses on the iPhone.
    private(set) var phoneCurrency: String?
    /// False only once iOS and watchOS have said that TallySeam isn't on the iPhone.
    private(set) var isPhoneAppInstalled = true

    /// The glance and its copy for the complications.
    private var keeper: WatchGlanceKeeper
    /// Trying again after the copy couldn't be written or removed.
    @ObservationIgnored private var retrying: Task<Void, Never>?
    private let outboxStore: WatchOutboxStore
    /// False while the file can't be read (before the watch's first unlock). It must not be written over then.
    private var outboxIsLoaded = false
    /// Sent directly and not answered yet.
    private var asking: Set<UUID> = []
    /// Off for pictures: nothing is read, written or sent.
    private let isLive: Bool

    init(store: TallyGlanceStore = TallyGlanceStore(),
         outboxStore: WatchOutboxStore = WatchOutboxStore(folder: URL.applicationSupportDirectory.appending(path: "Outbox"))) {
        keeper = WatchGlanceKeeper(store: store)
        self.outboxStore = outboxStore
        isLive = true
        super.init()
        loadOutbox()
    }

    #if DEBUG
    init(demoGlance: TallyGlance?, outbox: WatchOutbox, currency: String) {
        keeper = WatchGlanceKeeper(demo: demoGlance)
        outboxStore = WatchOutboxStore(folder: FileManager.default.temporaryDirectory)
        isLive = false
        super.init()
        self.outbox = outbox
        phoneCurrency = currency
    }
    #endif

    /// The iPhone's currency, else the allowance's, else this watch's region currency, else US dollars.
    var currencyCode: String {
        if let code = phoneCurrency ?? glance?.allowance?.currencyCode { return code }
        let local = Locale.current.currency?.identifier.uppercased() ?? ""
        return local.count == 3 && local.allSatisfy({ $0.isASCII && $0.isLetter }) ? local : "USD"
    }

    func start() {
        guard isLive, WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// TallySeam came to the front: what's still here is tried again.
    func resume() {
        settleGlance()
        loadOutbox()
        deliver()
    }

    // MARK: Payments noted here

    /// Writes the payment down, then hands it over. What it says afterwards comes from `outbox`.
    func keep(_ capture: WatchCapture) -> KeepResult {
        guard isLive else { return .notSaved }
        loadOutbox()
        guard outboxIsLoaded, WatchCaptureRules.validated(capture, now: .now) != nil else { return .notSaved }
        var next = outbox
        next.tidy(now: .now)
        guard next.add(capture, now: .now) else { return .tooMany }
        do { try outboxStore.write(next) } catch { return .notSaved }
        outbox = next
        deliver()
        return .kept(capture.id)
    }

    /// Takes one off the watch. What the iPhone already has stays there.
    func remove(_ id: UUID) {
        change { $0.remove(id) }
        cancelTransfers { $0 == id }
    }

    /// Hands over everything the iPhone hasn't confirmed. Safe at any time: the same payment never becomes two entries.
    func deliver(retryingNow: Bool = false) {
        guard isLive, outboxIsLoaded else { return }
        change { $0.tidy(now: .now) }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        let underway = Set(session.outstandingUserInfoTransfers.compactMap { WatchLinkCoding.captureId(from: $0.userInfo) })
        for capture in outbox.toSend(underway: underway, now: .now, retryingNow: retryingNow) {
            guard let message = Self.message(for: capture) else { continue }
            session.transferUserInfo(message)
        }
        guard session.isReachable else { return }
        for item in outbox.unsettled where !asking.contains(item.id) {
            guard let message = Self.message(for: item.capture) else { continue }
            let id = item.id
            asking.insert(id)
            session.sendMessage(message, replyHandler: { [weak self] reply in
                let receipts = WatchLinkCoding.receipts(from: reply)
                Self.onMain { self?.asking.remove(id); self?.apply(receipts) }
            }, errorHandler: { [weak self] _ in
                // The queued copy is still on its way.
                Self.onMain { self?.asking.remove(id) }
            })
        }
    }

    private static func message(for capture: WatchCapture) -> [String: Any]? {
        guard let data = try? WatchLinkCoding.encode(capture), data.count <= WatchCapture.maximumBytes else { return nil }
        return [WatchLinkKeys.capture: data]
    }

    private func cancelTransfers(_ matches: (UUID) -> Bool) {
        guard isLive, WCSession.default.activationState == .activated else { return }
        for transfer in WCSession.default.outstandingUserInfoTransfers {
            if let id = WatchLinkCoding.captureId(from: transfer.userInfo), matches(id) { transfer.cancel() }
        }
    }

    private func loadOutbox() {
        guard isLive, !outboxIsLoaded, let saved = try? outboxStore.read() else { return }
        outbox = saved
        outboxIsLoaded = true
    }

    /// Changes the outbox and writes it when something changed. If writing fails the next change writes it all.
    private func change(_ body: (inout WatchOutbox) -> Void) {
        guard isLive else { return }
        loadOutbox()
        guard outboxIsLoaded else { return }
        var next = outbox
        body(&next)
        guard next != outbox else { return }
        outbox = next
        try? outboxStore.write(next)
    }

    // MARK: What arrives

    fileprivate func apply(_ receipts: [WatchReceipt]) {
        guard !receipts.isEmpty else { return }
        let before = outbox
        change { o in for r in receipts { o.apply(r, now: .now) } }
        // It has arrived one way, so the other copy needn't.
        cancelTransfers { outbox[$0]?.isSettled ?? false }
        let arrived = outbox.items.contains { $0.state != .refused && $0.isSettled && before[$0.id]?.isSettled == false }
        let refused = outbox.items.contains { $0.state == .refused && before[$0.id]?.isSettled == false }
        guard WKApplication.shared().applicationState == .active else { return }
        if refused { WKInterfaceDevice.current().play(.failure) } else if arrived { WKInterfaceDevice.current().play(.success) }
    }

    fileprivate func finished(_ id: UUID, succeeded: Bool) {
        change { $0.handedOver(id, succeeded: succeeded, now: .now) }
    }

    fileprivate func apply(glance: TallyGlance?, erase: Bool, eraseBefore: Date?, currency: String?) {
        if let eraseBefore {
            let had = Set(outbox.items.map(\.id))
            change { $0.forget(before: eraseBefore) }
            let left = Set(outbox.items.map(\.id))
            cancelTransfers { had.contains($0) && !left.contains($0) }
        }
        // Neither: a message without a glance changes nothing that is shown.
        guard erase || glance != nil else { return }
        phoneCurrency = erase ? nil : currency
        if keeper.receive(erase ? nil : glance) { WidgetCenter.shared.reloadAllTimelines() }
        retryGlanceIfNeeded()
    }

    /// Writes or removes the complications' copy when that failed before, and has them drawn again.
    private func settleGlance() {
        if keeper.retry() { WidgetCenter.shared.reloadAllTimelines() }
        retryGlanceIfNeeded()
    }

    /// A few tries while TallySeam runs. After them the next message, or the next time it is opened, tries again.
    private func retryGlanceIfNeeded() {
        guard keeper.isUnsaved else {
            retrying?.cancel()
            retrying = nil
            return
        }
        guard isLive, retrying == nil else { return }
        retrying = Task { [weak self] in
            for seconds in [2, 10, 30] {
                guard (try? await Task.sleep(for: .seconds(seconds))) != nil, let self else { return }
                if self.keeper.retry() { WidgetCenter.shared.reloadAllTimelines() }
                if !self.keeper.isUnsaved { break }
            }
            self?.retrying = nil
        }
    }

    fileprivate func activated(phoneAppInstalled: Bool) {
        isPhoneAppInstalled = phoneAppInstalled
        deliver()
    }

    // MARK: In the background

    /// watchOS started TallySeam to take something from the iPhone. It may go on sleeping once that is done.
    func finish(_ tasks: Set<WKRefreshBackgroundTask>) {
        Task {
            for _ in 0..<15 {
                try? await Task.sleep(for: .seconds(1))
                if WCSession.default.activationState == .activated, !WCSession.default.hasContentPending { break }
            }
            for task in tasks { task.setTaskCompletedWithSnapshot(false) }
        }
    }

    /// In the order things arrived.
    private nonisolated static func onMain(_ body: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated(body) }
    }
}

extension WatchSessionModel: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        guard activationState == .activated else { return }
        handle(session.receivedApplicationContext)
        let installed = session.isCompanionAppInstalled
        Self.onMain { self.activated(phoneAppInstalled: installed) }
    }

    nonisolated func sessionCompanionAppInstalledDidChange(_ session: WCSession) {
        let installed = session.isCompanionAppInstalled
        Self.onMain { self.activated(phoneAppInstalled: installed) }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Self.onMain { self.deliver() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handle(applicationContext)
    }

    /// What became of payments sent earlier.
    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any]) {
        let receipts = WatchLinkCoding.receipts(from: userInfo)
        Self.onMain { self.apply(receipts) }
    }

    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: (any Error)?) {
        guard let id = WatchLinkCoding.captureId(from: userInfoTransfer.userInfo) else { return }
        let succeeded = error == nil
        Self.onMain { self.finished(id, succeeded: succeeded) }
    }

    private nonisolated func handle(_ context: [String: Any]) {
        guard !context.isEmpty else { return }
        let erase = (context[WatchLinkKeys.erase] as? Bool) == true
        let glance = WatchLinkCoding.glance(from: context)
        let eraseBefore = WatchLinkCoding.eraseBefore(in: context)
        let currency = WatchLinkCoding.currency(in: context)
        Self.onMain { self.apply(glance: glance, erase: erase, eraseBefore: eraseBefore, currency: currency) }
    }
}
