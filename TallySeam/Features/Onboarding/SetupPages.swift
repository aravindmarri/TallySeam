import SwiftUI

// The short pages of Getting Started. Each asks one thing, and every answer can be changed in Settings.

struct SetupPersonalPage: View {
    @Bindable var model: SetupModel
    @FocusState private var isTyping: Bool

    var body: some View {
        SetupPage(model: model, section: .personal, title: "What should we call you?",
                  text: "Personalize your experience and identify the snapshots you choose to share.", isTyping: isTyping) {
            Section {
                NameField(name: $model.draft.name).focused($isTyping)
            } footer: {
                Text("Optional, and only on this iPhone. TallySeam never asks for an email, a phone number or an account.")
            }
            Section {
                Picker("Currency", selection: Binding(get: { model.draft.currency }, set: { model.draft.setCurrency($0) })) {
                    ForEach(CurrencyMath.choices(including: model.draft.currency), id: \.self) { Text($0).tag($0) }
                }
                .accessibilityIdentifier("setup.currency")
                Picker("Week Starts On", selection: $model.draft.firstWeekday) {
                    ForEach(WeekStart.choices, id: \.self) { Text(WeekStart.name($0)).tag($0) }
                }
                .accessibilityIdentifier("setup.weekStart")
            } footer: {
                Text("New entries start with this currency. Amounts in other currencies are never converted.")
            }
        }
    }
}

/// A name or nickname, at most as long as a shared snapshot allows.
struct NameField: View {
    @Binding var name: String

    var body: some View {
        TextRow("Name") { stacked in
            TextField("Name or nickname", text: $name)
                .multilineTextAlignment(stacked ? .leading : .trailing)
                .textContentType(.nickname)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .onChange(of: name) { _, new in
                    if new.count > PersonName.maximumLength { name = String(new.prefix(PersonName.maximumLength)) }
                }
                .accessibilityLabel("Name or nickname, optional")
                .accessibilityIdentifier("profile.name")
        }
    }
}

struct SetupGoalsPage: View {
    @Bindable var model: SetupModel

    var body: some View {
        SetupPage(model: model, section: .goals, title: "What would you like help with?",
                  text: "Choose as many as you like. Home puts these first, and everything else stays where it is.") {
            Section { FocusRows(goals: $model.draft.goals) } footer: {
                Text("This only arranges Home and its suggestions. It doesn't create a goal, a budget or a record.")
            }
        }
    }
}

struct FocusRows: View {
    @Binding var goals: Set<FinancialFocus>

    var body: some View {
        ForEach(FinancialFocus.allCases) { goal in
            SetupChoiceRow(title: goal.title, systemImage: goal.systemImage, isOn: goals.contains(goal)) {
                withMotion(.control) { if goals.remove(goal) == nil { goals.insert(goal) } }
            }
            .accessibilityIdentifier("focus.\(goal.rawValue)")
        }
    }
}

// MARK: Apple Intelligence

struct SetupIntelligencePage: View {
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var model: SetupModel
    @State private var availability = OnDeviceModelAvailability.current

    private var isOn: Bool { !model.draft.intelligence.isEmpty }

    var body: some View {
        SetupPage(model: model, section: .intelligence, title: "Would you like a little extra help?",
                  text: "Use Apple Intelligence on this iPhone to understand transaction descriptions and explain your spending insights.",
                  systemImage: "sparkles",
                  // Only a button that does something says "Enable".
                  primary: availability.isReady && !isOn ? "Enable Apple Intelligence" : "Continue",
                  secondary: availability.isReady ? "Continue without AI" : nil,
                  onPrimary: {
                      if availability.isReady, !isOn { model.draft.intelligence = Set(IntelligenceFeature.allCases) }
                      model.next()
                  },
                  onSecondary: {
                      model.draft.intelligence = []
                      model.next()
                  }) {
            if availability.isReady {
                Section {
                    IntelligenceRows(on: $model.draft.intelligence)
                } footer: {
                    Text(IntelligenceRows.promise)
                }
            } else {
                Section {
                    Label { Text(availability.status) } icon: { Image(systemName: "sparkles").foregroundStyle(Theme.textSecondary) }
                        .accessibilityIdentifier("setup.intelligence.unavailable")
                    Label { Text(OnDeviceModelAvailability.builtInHelp) } icon: { Image(systemName: "checkmark.circle").foregroundStyle(Theme.success) }
                } footer: {
                    Text("You can turn it on later in Settings > Smart Suggestions.")
                }
            }
        }
        // It can be turned on in the iPhone's Settings, or finish downloading, in the meantime.
        .onChange(of: scenePhase) { _, phase in if phase == .active { availability = .current } }
    }
}

/// One switch for all of it, and one for each thing it helps with. The same rows in Getting Started and in Settings.
struct IntelligenceRows: View {
    static let promise = "It runs on this iPhone and nothing is sent anywhere. It only suggests words: amounts, totals, matches, budgets and records are never worked out or changed by it."

    @Binding var on: Set<IntelligenceFeature>
    var isEnabled = true
    @State private var isExpanded = false

    var body: some View {
        Toggle(isOn: Binding(get: { !on.isEmpty }, set: { on = $0 ? Set(IntelligenceFeature.allCases) : [] })) {
            Label("Use Apple Intelligence", systemImage: "sparkles")
        }
        .disabled(!isEnabled)
        .accessibilityIdentifier("intelligence.all")
        ExpandableSection("Choose What It Helps With", isExpanded: $isExpanded, identifier: "intelligence.choose") {
            ForEach(IntelligenceFeature.allCases) { feature in
                Toggle(isOn: Binding(get: { on.contains(feature) }, set: { if $0 { on.insert(feature) } else { on.remove(feature) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feature.title)
                        Text(feature.detail).font(Typography.helper).foregroundStyle(Theme.textSecondary)
                    }
                }
                .disabled(!isEnabled)
                .accessibilityIdentifier("intelligence.\(feature.rawValue)")
            }
        }
    }
}

// MARK: Privacy

struct SetupPrivacyPage: View {
    @Environment(AppContainer.self) private var app
    @Bindable var model: SetupModel

    var body: some View {
        SetupPage(model: model, section: .privacy, title: "How private would you like your finances to be?",
                  text: "Each choice is separate. Hiding an amount never changes it.") {
            Section {
                row("Require \(app.lock.biometryName)",
                    app.lock.isAvailable ? "Locks TallySeam when you leave it. You confirm it's you now, and each time you open it."
                        : "Set up a passcode in the iPhone Settings app first.",
                    isOn: Binding(get: { model.draft.privacy.requiresUnlock }, set: { on in Task { await model.setRequiresUnlock(on) } }), id: "lock")
                    .disabled(!app.lock.isAvailable || model.isAsking)
            } header: { Text("App Lock") }
            Section("On Screen") {
                row("Hide Income", "On Home, with what income could be worked out from.", isOn: $model.draft.privacy.hidesIncome, id: "income")
                row("Hide Net Worth", "On Home and in Net Worth.", isOn: $model.draft.privacy.hidesNetWorth, id: "netWorth")
                row("Hide Amounts When You Leave the App", "Both are hidden again each time. The app switcher never shows TallySeam's screen.",
                    isOn: $model.draft.privacy.hidesInBackground, id: "background")
            }
            Section {
                row("Hide Amounts in Widgets", "Widgets show your progress, not money. Settings > Widgets has more choices.", isOn: inverted(\.showsWidgetAmounts), id: "widgets")
                row("Hide Amounts on Apple Watch", "The same for your watch.", isOn: inverted(\.showsWatchAmounts), id: "watch")
                row("Keep Notifications Private", "Reminders never name a bill or an amount.",
                    isOn: Binding(get: { !model.draft.reminders.bills.showDetails }, set: { model.draft.reminders.bills.showDetails = !$0 }), id: "notifications")
            } header: {
                Text("Outside the App")
            }
            Section {
                row("Include My Name When Sharing",
                    PersonName.clean(model.draft.name).isEmpty ? "Add a name in Personal Details first." : "Starts new shares with “\(PersonName.clean(model.draft.name))”. You see each one before it goes, and can leave the name out.",
                    isOn: $model.draft.includesName, id: "name")
                    .disabled(PersonName.clean(model.draft.name).isEmpty)
            } header: {
                Text("Sharing")
            } footer: {
                Text("Nothing is ever shared by itself.")
            }
        }
    }

    private func inverted(_ key: WritableKeyPath<SetupPrivacy, Bool>) -> Binding<Bool> {
        Binding(get: { !model.draft.privacy[keyPath: key] }, set: { model.draft.privacy[keyPath: key] = !$0 })
    }

    private func row(_ title: String, _ detail: String, isOn: Binding<Bool>, id: String) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(Typography.helper).foregroundStyle(Theme.textSecondary)
            }
        }
        .accessibilityIdentifier("setup.privacy.\(id)")
    }
}

// MARK: Appearance

struct SetupAppearancePage: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable var model: SetupModel

    var body: some View {
        SetupPage(model: model, section: .appearance, title: "How should TallySeam look?",
                  text: "Tap one to see it right away. Text size, contrast and motion follow your iPhone.") {
            Section {
                let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: Space.m)) : AnyLayout(HStackLayout(alignment: .top, spacing: Space.s))
                layout { ForEach(AppearancePreference.allCases, content: choice) }
                    .padding(.vertical, Space.xs)
            }
        }
    }

    private func choice(_ appearance: AppearancePreference) -> some View {
        let isOn = model.draft.appearance == appearance
        return Button { withMotion(.content) { model.draft.appearance = appearance } } label: {
            VStack(spacing: Space.xs) {
                AppearanceSample(appearance: appearance)
                    .overlay { RoundedRectangle.tally(Radius.field).strokeBorder(isOn ? Theme.brand : Theme.controlBorder, lineWidth: isOn ? 3 : 1) }
                Label {
                    Text(appearance == .system ? "Match System" : appearance.displayName).multilineTextAlignment(.center)
                } icon: {
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle").foregroundStyle(isOn ? Theme.brand : Theme.textSecondary)
                }
                .font(Typography.secondary)
                .foregroundStyle(Theme.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(appearance == .system ? "Match System" : appearance.displayName)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("setup.appearance.\(appearance.rawValue)")
    }
}

/// A small Home in the app's own colours, drawn from the same tokens as the real one.
private struct AppearanceSample: View {
    let appearance: AppearancePreference

    var body: some View {
        ZStack {
            switch appearance {
            case .light: home.environment(\.colorScheme, .light)
            case .dark: home.environment(\.colorScheme, .dark)
            case .system:
                home.environment(\.colorScheme, .light)
                home.environment(\.colorScheme, .dark)
                    // The trailing half, as in the iPhone's own Settings.
                    .mask { HStack(spacing: 0) { Color.clear; Color.black } }
            }
        }
        .frame(height: 132)
        .frame(maxWidth: 160)
        .clipShape(.tally(Radius.field))
    }

    private var home: some View {
        VStack(spacing: Space.xxs) {
            SeamShape(cornerRadius: Radius.small).fill(Theme.heroGradient)
                .overlay { SeamStitch(color: Theme.panelStitch, cornerRadius: Radius.small) }
                .overlay(alignment: .leading) { Capsule().fill(Theme.cream).frame(width: 30, height: 5).padding(.leading, 12) }
                .frame(height: 44)
            HStack(spacing: Space.xxs) { card(Theme.income); card(Theme.expense) }
            card(Theme.brand)
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }

    private func card(_ tint: Color) -> some View {
        RoundedRectangle.tally(6).fill(Theme.surface)
            .overlay { RoundedRectangle.tally(6).strokeBorder(Theme.divider) }
            .overlay(alignment: .leading) { Capsule().fill(tint).frame(width: 18, height: 5).padding(.leading, Space.xxs) }
    }
}
