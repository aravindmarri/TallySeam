import Foundation
import Observation
import WatchConnectivity
import WidgetKit

// Momentum Phase 16: the watch side of the link with TallySeam on iPhone (see Shared/WatchLink.swift).
// The watch keeps only the latest privacy-filtered glance, in its own App Group container for the complications. It
// never holds a transaction, merchant, account or the database.

@MainActor
@Observable
final class WatchSessionModel: NSObject {
    static let shared = WatchSessionModel()

    private(set) var glance: TallyGlance?
    /// Captures sent but not yet delivered to the iPhone.
    private(set) var waitingToSend = 0
    private let store: TallyGlanceStore

    init(store: TallyGlanceStore = TallyGlanceStore()) {
        self.store = store
        super.init()
        glance = store.read()
    }

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
        refreshWaiting()
    }

    /// Queues a capture for the iPhone. The system delivers it when the iPhone is reachable, even later.
    func send(_ capture: WatchCapture) -> Bool {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WatchCaptureRules.validated(capture, now: .now) != nil,
              let data = try? WatchLinkCoding.encode(capture), data.count <= WatchCapture.maximumBytes else { return false }
        WCSession.default.transferUserInfo([WatchLinkKeys.capture: data])
        refreshWaiting()
        return true
    }

    func refreshWaiting() {
        guard WCSession.isSupported() else { return }
        waitingToSend = WCSession.default.outstandingUserInfoTransfers.filter(\.isTransferring).count
    }

    fileprivate func apply(_ glance: TallyGlance?, erase: Bool) {
        if erase {
            self.glance = nil
            store.delete()
        } else if let glance {
            self.glance = glance
            try? store.write(glance)
        } else {
            return
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}

extension WatchSessionModel: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: (any Error)?) {
        guard activationState == .activated else { return }
        handle(session.receivedApplicationContext)
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handle(applicationContext)
    }

    nonisolated func session(_ session: WCSession, didFinish userInfoTransfer: WCSessionUserInfoTransfer, error: (any Error)?) {
        Task { @MainActor in self.refreshWaiting() }
    }

    private nonisolated func handle(_ context: [String: Any]) {
        let erase = (context[WatchLinkKeys.erase] as? Bool) == true
        let glance = WatchLinkCoding.glance(from: context)
        Task { @MainActor in self.apply(glance, erase: erase) }
    }
}
