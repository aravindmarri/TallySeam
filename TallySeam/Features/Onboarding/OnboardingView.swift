import SwiftUI
import SwiftData

/// Getting Started, for a fresh install and from Settings > Getting Started. Someone picks what to set up, answers what they
/// like and skips the rest. Nothing is saved before the last page, and it never asks for an account, a number or a login.
struct OnboardingView: View {
    @Environment(AppContainer.self) private var app
    let mode: OnboardingMode
    let onFinish: (OnboardingOutcome) -> Void

    init(mode: OnboardingMode, onFinish: @escaping (OnboardingOutcome) -> Void) {
        self.mode = mode
        self.onFinish = onFinish
    }

    var body: some View {
        // The container's own, so it is still there after the app lock was on screen.
        if let model = app.setup, model.mode == mode {
            SetupFlow(model: model, onFinish: onFinish)
        } else {
            Theme.background.ignoresSafeArea().onAppear { _ = app.setupModel(mode) }
        }
    }
}

private struct SetupFlow: View {
    @Bindable var model: SetupModel
    let onFinish: (OnboardingOutcome) -> Void

    var body: some View {
        NavigationStack(path: $model.path) {
            OnboardingWelcomeStep(mode: model.mode, onContinue: model.next, onSkip: { onFinish(.dashboard) })
                .navigationDestination(for: SetupStep.self) { step in
                    Group {
                        switch step {
                        case .welcome, .choose: SetupChoosePage(model: model, onSkip: { onFinish(.dashboard) })
                        case .section(.personal): SetupPersonalPage(model: model)
                        case .section(.goals): SetupGoalsPage(model: model)
                        case .section(.payment): SetupPaymentPage(model: model)
                        case .section(.budget): SetupBudgetPage(model: model)
                        case .section(.intelligence): SetupIntelligencePage(model: model)
                        case .section(.reminders): SetupRemindersPage(model: model)
                        case .section(.privacy): SetupPrivacyPage(model: model)
                        case .section(.appearance): SetupAppearancePage(model: model)
                        case .finish: SetupFinishPage(model: model, onFinish: onFinish)
                        }
                    }
                    .toolbar { ToolbarItem(placement: .principal) { SetupProgressBar(model: model) } }
                }
        }
        .alert("Getting Started", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.errorMessage ?? "") }
    }
}

private struct OnboardingWelcomeStep: View {
    let mode: OnboardingMode
    let onContinue: () -> Void
    let onSkip: () -> Void

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: Space.xl) {
                    shield
                    VStack(spacing: Space.s) {
                        Text("Welcome to TallySeam")
                            .font(Typography.screenTitle)
                            .accessibilityAddTraits(.isHeader)
                        Text("Your money. Your goals. Your privacy.")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.brandText)
                        Text("Track spending, manage bills and understand your finances privately on your iPhone.")
                            .font(.title3)
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 480)
                .padding(Space.xl)
                // In the middle of the room above the buttons, a little higher than exact so it doesn't look low. With
                // larger text it grows down from the top and scrolls.
                .padding(.bottom, proxy.size.height > 500 ? Space.xxxl : 0)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .brandScreen()
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            OnboardingActions(primary: "Get started", secondary: mode == .firstLaunch ? "Skip for now" : "Not now",
                              onPrimary: onContinue, onSecondary: onSkip)
        }
    }

    /// The shield on a small green panel with the stitch, as on the app's icon.
    private var shield: some View {
        Image(systemName: "lock.shield.fill")
            .font(.system(size: 52))
            .foregroundStyle(Theme.cream)
            .frame(width: 112, height: 112)
            .background(Theme.heroGradient, in: SeamShape(cornerRadius: 28))
            .overlay { SeamStitch(color: Theme.panelStitch, cornerRadius: 28) }
            .accessibilityHidden(true)
    }
}

// MARK: Choosing what to set up

private struct SetupChoosePage: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Bindable var model: SetupModel
    let onSkip: () -> Void

    private var isQuick: Bool { model.chosen == SetupSection.quick }
    private var isEverything: Bool { model.chosen.count == SetupSection.allCases.count }

    var body: some View {
        BrandList {
            SetupHeading(title: "Let's make TallySeam yours.",
                         text: "Choose what you'd like to set up. You can always change these preferences later.")
            Section {
                SetupChoiceRow(title: "Quick Setup", detail: "The essentials, in about a minute", systemImage: "bolt", isOn: isQuick, isExclusive: true) {
                    withMotion(.control) { model.chooseQuick() }
                }
                .accessibilityIdentifier("setup.quick")
                SetupChoiceRow(title: "Customize Everything", detail: "All eight parts. Skip any you like.", systemImage: "slider.horizontal.3", isOn: isEverything, isExclusive: true) {
                    withMotion(.control) { model.chooseEverything() }
                }
                .accessibilityIdentifier("setup.everything")
            }
            Section("Or Choose for Yourself") {
                ForEach(SetupSection.allCases) { section in
                    SetupChoiceRow(title: section.title, detail: section.detail, systemImage: section.systemImage, isOn: model.chosen.contains(section)) {
                        withMotion(.control) { model.toggle(section) }
                    }
                    .accessibilityIdentifier("setup.choose.\(section.rawValue)")
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            OnboardingActions(primary: "Continue", secondary: model.mode == .firstLaunch ? "Skip for now" : "Not now", isPrimaryEnabled: !model.chosen.isEmpty,
                              onPrimary: model.next, onSecondary: onSkip)
        }
    }
}

// MARK: Shared parts

/// How far along: a thin line in the navigation bar, and "Step 2 of 6" for VoiceOver.
private struct SetupProgressBar: View {
    let model: SetupModel

    var body: some View {
        if let progress = model.progress {
            Capsule().fill(Theme.surfaceSelected)
                .overlay(alignment: .leading) {
                    Capsule().fill(Theme.brand).frame(width: 120 * progress.value)
                }
                .frame(width: 120, height: 6)
                .motion(.control, value: progress.value)
                .accessibilityElement()
                .accessibilityLabel(progress.text)
                .accessibilityIdentifier("setup.progress")
        }
    }
}

/// The question at the top of a page.
struct SetupHeading: View {
    let title: String
    let text: String
    var systemImage: String?

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: Space.xs) {
                if let systemImage {
                    Image(systemName: systemImage).font(.title).foregroundStyle(Theme.brand).accessibilityHidden(true)
                }
                // Wraps instead of being cut off.
                Text(title)
                    .font(Typography.screenTitle)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(Theme.textSecondary)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: Space.xs, leading: Space.xxs, bottom: Space.xs, trailing: Space.xxs))
        }
    }
}

/// One question's page: the heading, its choices, and Continue and Skip where a thumb finds them. While something is typed
/// the buttons make room for the keyboard.
struct SetupPage<Content: View>: View {
    let model: SetupModel
    let section: SetupSection
    let title: String
    let text: String
    var systemImage: String?
    var isTyping = false
    var primary = "Continue"
    var secondary: String? = "Skip"
    var onPrimary: (() -> Void)?
    var onSecondary: (() -> Void)?
    @ViewBuilder let content: () -> Content

    var body: some View {
        BrandList {
            SetupHeading(title: title, text: text, systemImage: systemImage)
            content()
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if !isTyping {
                OnboardingActions(primary: primary, secondary: secondary, isPrimaryEnabled: model.problem == nil && !model.isAsking,
                                  onPrimary: onPrimary ?? model.next, onSecondary: onSecondary ?? model.skipSection)
            }
        }
    }
}

/// A row that is chosen or not, with a check mark, so colour is never the only sign.
struct SetupChoiceRow: View {
    let title: String
    var detail: String?
    let systemImage: String
    let isOn: Bool
    /// One of a group where choosing it lets go of the others.
    var isExclusive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Image(systemName: systemImage)
                    .foregroundStyle(Theme.brand)
                    .frame(minWidth: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Theme.textPrimary)
                    if let detail { Text(detail).font(Typography.helper).foregroundStyle(Theme.textSecondary) }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: Space.xs)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isOn ? Theme.brand : Theme.textSecondary)
                    .imageScale(.large)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: Theme.minTapTarget)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The buttons pinned to the bottom, so they stay reachable at any text size while the content scrolls. Both have the same
/// size and shape.
struct OnboardingActions: View {
    let primary: String
    var secondary: String?
    var isPrimaryEnabled = true
    let onPrimary: () -> Void
    let onSecondary: () -> Void

    var body: some View {
        BottomActionArea {
            Button(primary, action: onPrimary)
                .buttonStyle(.tally(.primary))
                .disabled(!isPrimaryEnabled)
                .accessibilityIdentifier("onboarding.primary")
            if let secondary {
                Button(secondary, action: onSecondary)
                    .buttonStyle(.tally(.secondary))
                    .accessibilityIdentifier("onboarding.secondary")
            }
        }
    }
}

#Preview {
    let app = AppContainer.preview()
    return OnboardingView(mode: .firstLaunch) { _ in }
        .environment(app)
        .modelContainer(app.persistence.container)
}
