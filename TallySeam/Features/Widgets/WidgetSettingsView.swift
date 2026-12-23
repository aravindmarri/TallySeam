import SwiftData
import SwiftUI

/// Settings > Widgets: whether widgets may show amounts, what they look like today, how to add them and the Control Center
/// buttons, and what they can and can't see.
struct WidgetSettingsView: View {
    @Environment(AppContainer.self) private var app
    @Query private var settings: [AppSettings]
    @AppStorage(WidgetPreferences.showAmountsKey) private var showAmounts = false
    @AppStorage(DisplayPrivacy.hideIncomeKey) private var hidesIncome = false
    @AppStorage(DisplayPrivacy.hideNetWorthKey) private var hidesNetWorth = false
    @AppStorage(DisplayPrivacy.hideInBackgroundKey) private var hidesInBackground = false
    @State private var glance: TallyGlance?
    @State private var saves = 0

    private var amounts: WidgetAmounts {
        WidgetAmounts(showAmounts: showAmounts, hidesIncome: hidesIncome, hidesNetWorth: hidesNetWorth, hidesInBackground: hidesInBackground)
    }

    private var lockIsOn: Bool { settings.first?.requireBiometricUnlock ?? false }

    /// What the widgets are being given right now.
    private var state: GlanceState {
        .at(.now, glance: glance, isAvailable: true, calendar: .current)
    }

    var body: some View {
        BrandList {
            if !TallyGlanceStore().isAvailable { unavailable }
            amountsSection
            homeScreenPreview
            lockScreenPreview
            Section("Add to the Home Screen") {
                NumberedSteps(steps: WidgetGuide.homeScreen)
            }
            Section("Add to the Lock Screen") {
                NumberedSteps(steps: WidgetGuide.lockScreen)
            }
            controlCenter
            privacy
        }
        .brandScreen()
        .navigationTitle("Widgets")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: previewToken) {
            glance = TallyGlanceWriter.current(app: app, amountsShown: amounts == .shown)
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in saves &+= 1 }
    }

    private var previewToken: Int {
        var h = Hasher()
        h.combine(amounts)
        h.combine(lockIsOn)
        h.combine(saves)
        return h.finalize()
    }

    // MARK: Amounts

    /// Said plainly instead of leaving the widgets empty.
    private var unavailable: some View {
        Section {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Widgets can't read TallySeam in this version").font(.subheadline.weight(.semibold))
                    Text("This copy was built without the shared storage its widgets need, so they show no figures. Everything else in TallySeam works.")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.warning)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("widgets.unavailable")
        }
    }

    private var amountsSection: some View {
        Section {
            Toggle(isOn: $showAmounts) { Label("Show Amounts in Widgets", systemImage: "dollarsign.circle") }
                .accessibilityIdentifier("widgets.showAmounts")
            if lockIsOn {
                note("App lock is on, so widgets say only “Locked” and never show an amount.", systemImage: "lock.fill")
                    .accessibilityIdentifier("widgets.note.lock")
            } else if amounts == .hiddenByPrivacyOptions {
                note("Widgets hide amounts too while you hide amounts in Settings > Privacy Options.", systemImage: "eye.slash")
                    .accessibilityIdentifier("widgets.note.hidden")
            }
        } footer: {
            Text("Off: widgets say whether today is on track and how many days are left, without an amount. On: anyone who can see your screen also sees what's left today and your daily allowance.")
        }
    }

    private func note(_ text: String, systemImage: String) -> some View {
        Label { Text(text).font(.footnote).foregroundStyle(Theme.textSecondary) } icon: { Image(systemName: systemImage).foregroundStyle(Theme.brand) }
    }

    // MARK: Previews

    private var homeScreenPreview: some View {
        Section {
            HomeScreenWidgetPreviews(state: state)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        } header: {
            Text("Preview: Home Screen")
        } footer: {
            Text("Drawn from today's records the way the widgets draw them. On a tinted Home Screen, iOS chooses the colors.")
        }
    }

    private var lockScreenPreview: some View {
        Section {
            LockScreenWidgetPreviews(state: state)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
        } header: {
            Text("Preview: Lock Screen")
        } footer: {
            Text("Each widget opens its own screen: Daily Allowance or Tally Rings. After midnight they move on to the new day by themselves for two days, then ask you to open TallySeam.")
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

    // MARK: Privacy

    private var privacy: some View {
        Section {
            ForEach(WidgetGuide.privacy, id: \.text) { item in
                Label { Text(item.text).font(.subheadline) } icon: { Image(systemName: item.symbol).foregroundStyle(Theme.brand) }
            }
        } header: {
            Text("What Widgets Can See")
        } footer: {
            Text("To hide amounts on a locked iPhone only, turn off Lock Screen Widgets under Allow Access When Locked in the iPhone's Face ID & Passcode settings.")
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
        ("doc", "One small file on this iPhone: today's allowance, your ring counts and how many entries wait in the inbox. The next two days are in it too, worked out from what is recorded now."),
        ("eye.slash", "Never a merchant, note, account, category, transaction, balance or income. Widgets can't open your records."),
        ("lock", "With app lock on, the file says only that TallySeam is locked."),
        ("trash", "Delete All Data removes the file and turns amounts off."),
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
                    .padding(6)
                    .background(Theme.surfaceSelected, in: Circle())
                Text(step).font(.subheadline).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Step \(index + 1). \(step)")
        }
    }
}
