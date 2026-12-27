import SwiftData
import SwiftUI

/// Settings > Widgets: how much widgets may show, what they look like today, what a quick action does, how to add them and the
/// Control Center buttons, and what they can and can't see.
struct WidgetSettingsView: View {
    @Environment(AppContainer.self) private var app
    @Query private var settings: [AppSettings]
    @AppStorage(DisplayPrivacy.hideIncomeKey) private var hidesIncome = false
    @AppStorage(DisplayPrivacy.hideNetWorthKey) private var hidesNetWorth = false
    @AppStorage(DisplayPrivacy.hideInBackgroundKey) private var hidesInBackground = false
    @State private var glance: TallyGlance?
    @State private var saves = 0
    @State private var choices = 0

    private var preferences: WidgetPreferences { WidgetPreferences() }

    private var state: GlancePrivacyState {
        GlancePrivacyState(scope: .widgets, settings: settings.first, app: app,
                           hidesAmountsInApp: hidesIncome || hidesNetWorth || hidesInBackground, revision: choices)
    }

    var body: some View {
        let state = state
        BrandList {
            if !TallyGlanceStore().isAvailable { unavailable }
            privacyLevel(state)
            if state.privacy.level > .maximum { details(state) }
            homeScreenPreview
            lockScreen(state)
            quickAction
            Section("Add to the Home Screen") {
                NumberedSteps(steps: WidgetGuide.homeScreen)
            }
            Section("Add to the Lock Screen") {
                NumberedSteps(steps: WidgetGuide.lockScreen)
            }
            controlCenter
            watch
            privacy
        }
        .brandScreen()
        .navigationTitle("Widgets")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: PreviewToken(privacy: state.privacy, saves: saves, choices: choices)) {
            var next = TallyGlanceWriter.current(app: app, privacy: state.privacy)
            next.quickAction = preferences.quickAction.rawValue
            glance = next
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in saves &+= 1 }
        .glancePrivacyChanges($choices)
    }

    private struct PreviewToken: Equatable {
        var privacy: GlancePrivacy
        var saves: Int
        var choices: Int
    }

    /// What a widget is being given right now, in the place it is in.
    private func shown(onLockScreen: Bool) -> GlanceState {
        .at(.now, glance: glance?.forWidget(onLockScreen: onLockScreen), isAvailable: true, calendar: .current)
    }

    /// Said plainly instead of leaving the widgets empty.
    private var unavailable: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Widgets can't read TallySeam in this version").font(.subheadline.weight(.semibold))
                    Text("This copy was built without the shared storage its widgets need, so they only open TallySeam. Everything else in TallySeam works.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("widgets.unavailable")
        }
    }

    // MARK: Privacy level

    private func privacyLevel(_ state: GlancePrivacyState) -> some View {
        Section {
            Text("Your widgets can help you track progress without displaying financial amounts. Choose what you're comfortable showing.")
                .font(Typography.secondary).foregroundStyle(Theme.textSecondary)
            PrivacyLevelRows(scope: .widgets, state: state)
        } header: {
            Text("Widget Privacy")
        } footer: {
            Text("The small pictures are examples. This is for your Home Screen. The Lock Screen and Apple Watch have settings of their own. To make a single widget more private, touch and hold it and choose Edit Widget.")
        }
    }

    private func details(_ state: GlancePrivacyState) -> some View {
        Section("Show in Widgets") { PrivacyDetailToggles(scope: .widgets, state: state) }
    }

    // MARK: Previews

    private var homeScreenPreview: some View {
        Section {
            HomeScreenWidgetPreviews(state: shown(onLockScreen: false), action: preferences.quickAction)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        } header: {
            Text("Preview: Home Screen")
        } footer: {
            Text("Drawn from today's records the way the widgets draw them. On a tinted Home Screen, iOS chooses the colors.")
        }
    }

    private func lockScreen(_ state: GlancePrivacyState) -> some View {
        Section {
            LockScreenWidgetPreviews(state: shown(onLockScreen: true), action: preferences.quickAction)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            Toggle(isOn: Binding(get: { state.privacy.level > .maximum && preferences.lockScreenShowsProgress }, set: preferences.setLockScreenShowsProgress)) {
                Label("Show Progress on the Lock Screen", systemImage: "lock.iphone")
            }
            .disabled(state.privacy.level == .maximum)
            .accessibilityIdentifier("widgets.lockScreenProgress")
        } header: {
            Text("Preview: Lock Screen")
        } footer: {
            Text("Lock Screen widgets only open TallySeam where you want it, unless you turn this on. Then they may show your rings and how many days are left in the month. They never show an amount or how your budget is going.")
        }
    }

    // MARK: Quick action

    private var quickAction: some View {
        Section {
            Picker(selection: Binding(get: { preferences.quickAction }, set: preferences.setQuickAction)) {
                ForEach(WidgetAction.choices, id: \.self) { Text($0.title).tag($0) }
            } label: {
                Label("Quick Action", systemImage: "bolt.fill")
            }
            .accessibilityIdentifier("widgets.quickAction")
        } footer: {
            Text("For the small Quick Actions widget and the Lock Screen's Quick Action. With Edit Widget, each one can have its own. An action opens TallySeam, after your app lock, and nothing is saved until you save it.")
        }
    }

    // MARK: Control Center

    private var controlCenter: some View {
        Section {
            ControlCenterPreview()
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            NumberedSteps(steps: WidgetGuide.controlCenter)
        } header: {
            Text("Control Center")
        } footer: {
            Text("The buttons only open TallySeam at that screen, after your app lock. They never show an amount, a count or anything else about you.")
        }
    }

    private var watch: some View {
        Section {
            NavigationLink { AppleWatchSettingsView() } label: { Label("Apple Watch Privacy", systemImage: "applewatch") }
                .accessibilityIdentifier("widgets.watch")
        } footer: {
            Text("What your watch shows is a separate choice.")
        }
    }

    // MARK: Privacy

    private var privacy: some View {
        Section {
            ForEach(WidgetGuide.privacy, id: \.text) { item in
                Label { Text(item.text).font(.subheadline) } icon: { Image(systemName: item.symbol).foregroundStyle(Theme.brand) }
            }
        } header: {
            Text("What Widgets Can See")
        } footer: {
            Text("iOS draws widgets ahead of time. After a stricter choice TallySeam rewrites its file at once and asks iOS for new pictures, which can take a moment to appear.")
        }
    }
}

/// The words of the guide.
enum WidgetGuide {
    static let homeScreen = [
        "Touch and hold an empty place on the Home Screen until the apps jiggle.",
        "Tap Edit, then Add Widget. On iOS 17, tap the plus button.",
        "Search for TallySeam, swipe to the size you like and tap Add Widget.",
    ]
    static let lockScreen = [
        "Touch and hold the Lock Screen, tap Customize, then choose Lock Screen.",
        "Tap the space under the time, or the line above it.",
        "Choose TallySeam and tap a widget.",
    ]
    static var controlCenter: [String] {
        if #available(iOS 18.0, *) {
            [
                "Open Control Center and tap the plus button at the top.",
                "Tap Add a Control and search for TallySeam.",
                "Tap a button to add it. It also fits the bottom corners of the Lock Screen and the Action button.",
            ]
        } else {
            [
                "These buttons need iOS 18 or later.",
                "On iOS 17, open the Shortcuts app and find the same actions under TallySeam. They also work with Siri, Spotlight and the Action button.",
            ]
        }
    }
    static let privacy: [(symbol: String, text: String)] = [
        ("doc", "One small file on this iPhone with only what your choice allows, for today and the next two days. What you don't show isn't in it."),
        ("eye.slash", "Never a merchant, note, account, category, transaction, balance or income. Widgets can't open your records."),
        ("lock", "With app lock on, widgets offer quick actions and the file holds nothing about you until you choose more for that time. It never holds an amount then."),
        ("trash", "Delete All Data removes the file and starts these choices over."),
    ]
}

/// Steps with their numbers, read as "Step 1. …".
private struct NumberedSteps: View {
    let steps: [String]

    var body: some View {
        ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(index + 1)")
                    .font(.footnote.weight(.bold).monospacedDigit())
                    .foregroundStyle(Theme.brandText)
                    .padding(8)
                    .background(Theme.surfaceSelected, in: Circle())
                Text(step).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(index + 1). \(step)")
        }
    }
}
