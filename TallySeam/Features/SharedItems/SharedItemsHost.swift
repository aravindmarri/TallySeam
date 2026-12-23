import SwiftUI
import SwiftData

// "Share > TallySeam", inside the app. This runs from the root view, which is on screen only while TallySeam is unlocked, so
// nothing that was shared is read or shown before the app lock is passed.

extension View {
    /// Follows the shared files while TallySeam is unlocked and active, and shows new ones once, when nothing else is on
    /// screen: no sheet, no page inside a tab, no typing, no import. `isIdle` is asked again after a pause, because a task
    /// keeps the value it started with.
    func sharedItemsProcessing(mayPresent: Bool, isIdle: @escaping @MainActor () -> Bool) -> some View {
        modifier(SharedItemsHost(mayPresent: mayPresent, isIdle: isIdle))
    }
}

struct SharedItemsHost: ViewModifier {
    @Environment(AppContainer.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    /// Bumped on every save: a saved statement or receipt lets its shared file go.
    @State private var generation = 0
    let mayPresent: Bool
    let isIdle: @MainActor () -> Bool

    init(mayPresent: Bool, isIdle: @escaping @MainActor () -> Bool) {
        self.mayPresent = mayPresent
        self.isIdle = isIdle
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: Bindable(app).sharedItemsRoute) { _ in SharedItemsSheet() }
            .task(id: contents) { follow() }
            .task(id: turn) { await presentWhenIdle() }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in generation &+= 1 }
    }

    private var isUsable: Bool {
        TallyTapGate.mayProcess(sceneIsActive: scenePhase == .active, appIsLocked: app.lock.isLocked, onboardingShowing: app.onboarding != nil)
    }

    /// Everything a shared file's stay depends on.
    private var contents: Int {
        var h = Hasher()
        h.combine(isUsable)
        h.combine(generation)
        h.combine(app.screenshots.version)
        h.combine(app.importCenter.inboxVersion)
        return h.finalize()
    }

    private var turn: Int {
        var h = Hasher()
        h.combine(isUsable && mayPresent)
        h.combine(app.sharedItems.version)
        return h.finalize()
    }

    private func follow() {
        guard isUsable else { return }
        app.refreshSharedItems()
    }

    private func presentWhenIdle() async {
        guard isUsable, mayPresent else { return }
        // A closing sheet finishes first, and a payment capture or a screen asked for by a shortcut gets its turn. A sheet or
        // page that a screen opened itself says nothing when it closes, so this looks again until the files were shown.
        while !app.sharedItems.unseen.isEmpty {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            guard isIdle(), PresentationProbe.isClear, app.paymentCaptures.toReview.isEmpty, AppShortcutRouter.shared.pending == nil else { continue }
            if !app.sharedItems.unseen.isEmpty { app.presentSharedItems() }
            return
        }
    }
}
