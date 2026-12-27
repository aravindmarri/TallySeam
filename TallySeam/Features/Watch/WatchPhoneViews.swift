import SwiftData
import SwiftUI

// The iPhone side of TallySeam on Apple Watch. Captures from the watch become drafts only here, inside the app lock.
// Settings > Apple Watch is always there: without a watch or without the watch app it says what's missing.

extension View {
    /// Saves payments noted on Apple Watch as unfinished Financial Inbox drafts while TallySeam is unlocked and active,
    /// and tells the watch. Also gives a watch that just connected something to show.
    func watchCaptureProcessing() -> some View { modifier(WatchCaptureProcessor()) }
}

struct WatchCaptureProcessor: ViewModifier {
    @Environment(AppContainer.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task(id: token) { process() }
            .onChange(of: WatchBridge.shared.canSend) { _, can in
                if can, scenePhase == .active { TallyGlanceWriter.refresh(app: app) }
            }
    }

    private var token: Int {
        var h = Hasher()
        h.combine(WatchCaptureCenter.shared.arrivals)
        h.combine(WatchBridge.shared.canSend)
        h.combine(scenePhase == .active)
        h.combine(app.lock.isLocked)
        h.combine(app.onboarding == nil)
        return h.finalize()
    }

    private func process() {
        guard TallyTapGate.mayProcess(sceneIsActive: scenePhase == .active, appIsLocked: app.lock.isLocked,
                                      onboardingShowing: app.onboarding != nil) else { return }
        #if DEBUG
        // Demo data is never mixed with what a real watch sent.
        if ScreenshotDemo.isRequested { return }
        #endif
        let result = WatchCaptureCenter.shared.process(into: app.inboxDrafts, now: .now)
        WatchBridge.shared.confirm(result.receipts)
        // The watch's inbox count follows.
        if result.saved > 0 { TallyGlanceWriter.refresh(app: app) }
    }
}

/// Settings > Apple Watch, and "Apple Watch" in the Financial Inbox's Add menu.
struct AppleWatchSettingsView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @AppStorage(WatchPreferences.pausedKey) private var paused = false
    @Query private var settings: [AppSettings]
    @State private var choices = 0
    @AppStorage(DisplayPrivacy.hideIncomeKey) private var hidesIncome = false
    @AppStorage(DisplayPrivacy.hideNetWorthKey) private var hidesNetWorth = false
    @AppStorage(DisplayPrivacy.hideInBackgroundKey) private var hidesInBackground = false
    let showsDoneButton: Bool

    init(showsDoneButton: Bool = false) { self.showsDoneButton = showsDoneButton }

    private var status: WatchConnectionStatus {
        #if DEBUG
        if let demo = WatchConnectionStatus.demo { return demo }
        #endif
        return WatchBridge.shared.status(isPaused: paused)
    }

    private var privacy: GlancePrivacyState {
        GlancePrivacyState(scope: .watch, settings: settings.first, app: app, hidesAmountsInApp: hidesIncome || hidesNetWorth || hidesInBackground,
                           revision: choices)
    }

    private var waiting: Int { WatchCaptureCenter.shared.waitingCount }

    var body: some View {
        let privacy = privacy
        BrandForm {
            Section {
                WatchStatusRow(status: status)
                if waiting > 0 {
                    Label(waiting == 1 ? "1 payment from your watch isn't in the inbox yet" : "\(waiting) payments from your watch aren't in the inbox yet",
                          systemImage: "clock")
                }
            } header: {
                Text("Connection")
            } footer: {
                if waiting > 0 { Text("They are kept on this iPhone. If your Financial Inbox is full, finish or discard some entries there first.") }
            }
            if status.needsSetup { setupSection }
            Section {
                Toggle("Share with Apple Watch", isOn: Binding(get: { !paused }, set: { on in withMotion(.expand) { paused = !on } }))
                    .accessibilityIdentifier("watch.share")
            } footer: {
                if paused { Text("Your watch forgets what TallySeam sent it. Payments you note on the watch still arrive in the Financial Inbox.") }
            }
            if !paused {
                Section {
                    PrivacyLevelRows(scope: .watch, state: privacy)
                } header: {
                    Text("Apple Watch Privacy")
                } footer: {
                    Text("For TallySeam on your watch and its complications. The widgets on your iPhone have a choice of their own. The small pictures are examples.")
                }
                if privacy.privacy.level > .maximum {
                    Section("Show on Your Watch") { PrivacyDetailToggles(scope: .watch, state: privacy) }
                }
            }
            Section("On Your Watch") {
                step("circle.hexagongrid", "Today", "As much as you chose above: today's review, Tally Rings, what waits in the Financial Inbox, and how your Daily Allowance is going.")
                step("plus.circle", "Quick Capture", "Add an expense or income with the keypad, say what it was for, and send it. It waits in the Financial Inbox until you finish it. The watch never records a transaction.")
                step("watchface.applewatch.case", "Complications", "Touch and hold your watch face, tap Edit, and choose one from TallySeam: Quick Expense, Quick Income, Today, Daily Allowance or Tally Rings.")
            }
            Section("Privacy") {
                step("lock.shield", "Straight to your watch", "iPhone and Apple Watch exchange this directly through Apple's own connection. TallySeam has no server and no account.")
                step("eye.slash", "Never on your watch", "Merchants, accounts, balances, transactions and your database stay on this iPhone.")
                step("lock", "With app lock on", "Until you choose more above, your watch learns only that, and which currency the keypad uses. It never gets an amount then. You can still send a payment to the inbox.")
                step("trash", "Delete All Data", "Also clears what this iPhone keeps from your watch. Your watch forgets its copy the next time it connects.")
            }
        }
        .brandScreen()
        .navigationTitle("Apple Watch")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onChange(of: paused) { _, _ in TallyGlanceWriter.refresh(app: app) }
        // `GlanceRefresh` sends the watch its new copy.
        .glancePrivacyChanges($choices)
    }

    private var setupSection: some View {
        Section {
            if status == .notPaired {
                step("1.circle", "Pair your watch", "Open the Watch app on this iPhone and follow the steps there.")
                step("2.circle", "Install TallySeam", "In the Watch app, on My Watch, find TallySeam under Available Apps and tap Install.")
                step("3.circle", "Open it once", "Open TallySeam on your watch while your iPhone is nearby.")
            } else {
                step("1.circle", "Install TallySeam", "Open the Watch app on this iPhone. On My Watch, find TallySeam under Available Apps and tap Install.")
                step("2.circle", "Open it once", "Open TallySeam on your watch while your iPhone is nearby.")
            }
        } header: {
            Text("Set Up")
        } footer: {
            Text("TallySeam's watch app needs watchOS 10 or later.")
        }
    }

    private func step(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Theme.brand).frame(minWidth: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text).font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// How the watch and this iPhone stand, in one line and one sentence.
struct WatchStatusRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let status: WatchConnectionStatus

    /// The picture goes above the words at the accessibility text sizes, where "Connected" broke in two beside it.
    private var layout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
    }

    var body: some View {
        layout {
            Image(systemName: status.systemImage)
                .font(.title3)
                .foregroundStyle(status.isWorking ? Theme.income : Theme.textSecondary)
                .frame(minWidth: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(status.title).font(.headline)
                Text(status.detail(now: .now)).font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("watch.status")
    }
}

extension WatchConnectionStatus {
    var title: String {
        switch self {
        case .unsupported: "Not available on this device"
        case .checking: "Checking…"
        case .notPaired: "No Apple Watch paired"
        case .appNotInstalled: "TallySeam isn't on your watch yet"
        case .paused: "Installed, sharing is off"
        case .connected: "Connected"
        }
    }

    func detail(now: Date) -> String {
        switch self {
        case .unsupported: "Apple Watch works with TallySeam on an iPhone."
        case .checking: "Asking iOS about your Apple Watch."
        case .notPaired: "TallySeam can show today at a glance and take a quick note on your wrist."
        case .appNotInstalled: "Your watch is paired. Install TallySeam on it to begin."
        case .paused: "You can still send payments from your watch to the Financial Inbox."
        case .connected(nil): "Your watch is updated when you leave or open TallySeam."
        case .connected(let sent?):
            "Last update sent " + (Calendar.current.isDate(sent, inSameDayAs: now)
                ? "today at \(sent.formatted(date: .omitted, time: .shortened))" : sent.formatted(date: .abbreviated, time: .shortened)) + "."
        }
    }

    var systemImage: String {
        switch self {
        case .unsupported, .notPaired: "applewatch.slash"
        case .checking, .appNotInstalled: "applewatch"
        case .paused: "pause.circle"
        case .connected: "applewatch.radiowaves.left.and.right"
        }
    }

    var needsSetup: Bool { self == .notPaired || self == .appNotInstalled }

    var isWorking: Bool { if case .connected = self { true } else { false } }

    #if DEBUG
    /// `--tallyseam-screenshots-watch=connected|notPaired|notInstalled` with the demo argument: a simulator has no paired
    /// watch, so the pictures of this screen say which state they show.
    static var demo: WatchConnectionStatus? {
        guard ScreenshotDemo.isRequested,
              let value = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--tallyseam-screenshots-watch=") })?.split(separator: "=").last
        else { return nil }
        switch value {
        case "connected": return .connected(lastSent: .now)
        case "notInstalled": return .appNotInstalled
        case "notPaired": return .notPaired
        default: return nil
        }
    }
    #endif
}
