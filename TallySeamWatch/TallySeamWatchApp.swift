import SwiftUI
import WatchKit

// TallySeam on Apple Watch. Today's allowance status, Tally Rings and the inbox count from the iPhone's privacy-filtered
// glance, and Quick Capture, which sends a note of a payment to the iPhone's Financial Inbox for the user to finish
// there. Nothing on the watch records a transaction.

@main
struct TallySeamWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(WatchSessionModel.shared)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { WatchSessionModel.shared.resume() }
        }
    }
}

/// The session starts with the app, not with its first screen: watchOS may start TallySeam in the background only to hand
/// over what the iPhone sent.
final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        WatchSessionModel.shared.start()
    }

    func handle(_ backgroundTasks: Set<WKRefreshBackgroundTask>) {
        var fromPhone: Set<WKRefreshBackgroundTask> = []
        for task in backgroundTasks {
            if task is WKWatchConnectivityRefreshBackgroundTask { fromPhone.insert(task) } else { task.setTaskCompletedWithSnapshot(false) }
        }
        if !fromPhone.isEmpty { WatchSessionModel.shared.finish(fromPhone) }
    }
}

/// Where the first screen leads.
enum WatchRoute: Hashable {
    case amount(isIncome: Bool)
    case details(isIncome: Bool, amountText: String)
    case delivery(UUID)
    case outbox
    #if DEBUG
    case complications
    #endif
}

struct WatchRootView: View {
    @State private var path: [WatchRoute]

    init() {
        #if DEBUG
        _path = State(initialValue: WatchDemo.requested?.path ?? [])
        #else
        _path = State(initialValue: [])
        #endif
    }

    var body: some View {
        NavigationStack(path: $path) {
            WatchHomeView()
                .navigationDestination(for: WatchRoute.self) { route in
                    switch route {
                    case .amount(let isIncome): WatchAmountView(isIncome: isIncome, path: $path)
                    case .details(let isIncome, let amountText): WatchDetailsView(isIncome: isIncome, amountText: amountText, path: $path)
                    case .delivery(let id): WatchDeliveryView(id: id, path: $path)
                    case .outbox: WatchOutboxView()
                    #if DEBUG
                    case .complications: WatchComplicationsDemo()
                    #endif
                    }
                }
        }
        .tint(WatchTheme.brand)
        .onOpenURL(perform: open)
    }

    /// A tap on the Quick Expense or Quick Income complication. What is being typed already is never thrown away for it.
    private func open(_ url: URL) {
        let isIncome: Bool
        switch WidgetLink(url) {
        case .addExpense: isIncome = false
        case .addIncome: isIncome = true
        default: return
        }
        switch path.first {
        case .amount, .details: return
        default: path = [.amount(isIncome: isIncome)]
        }
    }
}
