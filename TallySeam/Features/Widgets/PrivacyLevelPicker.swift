import SwiftData
import SwiftUI

// The choice between the four privacy levels, for the widgets and once more for Apple Watch. What may really be shown is
// decided in Services/GlancePrivacy.swift; this screen asks, and says what the answer means.

extension WidgetPrivacyLevel {
    var title: String {
        switch self {
        case .maximum: "Maximum Privacy"
        case .progress: "Private Progress"
        case .status: "Spending Status"
        case .amounts: "Show Amounts"
        }
    }

    func summary(for scope: GlancePrivacyChoice.Scope) -> String {
        switch (self, scope) {
        case (.maximum, .widgets): "Keep your financial activity private and use widgets for quick actions."
        case (.maximum, .watch): "Keep your financial activity private and use your watch to note payments."
        case (.progress, _): "See your progress without revealing financial amounts."
        case (.status, _): "Understand how you're doing without displaying your money."
        case (.amounts, .widgets): "See selected financial amounts directly on your Home Screen."
        case (.amounts, .watch): "See selected financial amounts directly on your watch."
        }
    }

    /// What others may read, said before it is turned on. nil for the level that shows nothing.
    func warning(for scope: GlancePrivacyChoice.Scope, lockIsOn: Bool) -> String? {
        let place = scope == .widgets ? "your widgets" : "your watch"
        let locked = lockIsOn ? " App lock stays on, but they won't need to unlock TallySeam for it." : ""
        switch self {
        case .maximum: return nil
        case .progress:
            return "Anyone who sees \(place) can see your rings, your finished reviews and how many items wait. Never an amount, or how your budget is going.\(locked)"
        case .status:
            return "Anyone who sees \(place) can also see how today's allowance and your budget are going, and how many bills are coming up. Never an amount or a name.\(locked)"
        case .amounts:
            return "Anyone who sees \(place) can read what is left today, your daily limit and what is left of this month's budget. Never your income, balances, net worth or transactions."
        }
    }
}

/// Settings that decide what a glance may show, as they are now. Screens read it in `body` and are redrawn by
/// `glancePrivacyChanges`.
struct GlancePrivacyState {
    let choice: GlancePrivacyChoice
    let privacy: GlancePrivacy

    @MainActor
    init(scope: GlancePrivacyChoice.Scope, settings: AppSettings?, app: AppContainer, hidesAmountsInApp: Bool, revision: Int) {
        self.revision = revision
        let choice = GlancePrivacyChoice(scope: scope)
        let lock: AppLockPreference = settings.map { $0.requireBiometricUnlock ? .on : .off } ?? AppLockPreference(reading: app.reads.settings)
        self.choice = choice
        self.hidesAmountsInApp = hidesAmountsInApp
        privacy = .resolve(lock: lock, level: choice.level, levelWithLock: choice.levelWithLock, hidesAmountsInApp: hidesAmountsInApp, hidden: choice.hidden,
                           lockScreenShowsProgress: scope == .widgets && WidgetPreferences().lockScreenShowsProgress)
    }

    private let hidesAmountsInApp: Bool
    /// Counted up by `glancePrivacyChanges`. The choices aren't observed themselves, so reading it is what redraws a screen.
    private let revision: Int

    /// Why Show Amounts can't be chosen now. nil when it can.
    var amountsUnavailable: String? {
        if privacy.lockIsOn { return "Not available while App Lock is on: amounts could be read here without unlocking TallySeam." }
        if hidesAmountsInApp { return "Not available while you hide amounts in Settings > Privacy Options." }
        return nil
    }
}

/// The four levels, each with a small example. The choice that counts now is marked, which can be a stricter one than was
/// chosen; the notes below it say why.
struct PrivacyLevelRows: View {
    let scope: GlancePrivacyChoice.Scope
    let state: GlancePrivacyState

    var body: some View {
        ForEach(WidgetPrivacyLevel.allCases) { PrivacyLevelRow(level: $0, scope: scope, state: state) }
        if let note { noteRow(note.text, systemImage: note.symbol).accessibilityIdentifier("\(scope.rawValue).note.\(note.id)") }
    }

    /// Why it isn't what was chosen, or that nothing was chosen yet.
    private var note: (id: String, text: String, symbol: String)? {
        let these = scope == .widgets ? "your widgets offer quick actions and show" : "your watch offers quick actions and shows"
        return switch state.privacy.limit {
        case .appLock:
            ("lock", "App Lock is on, so \(these) nothing about you until you choose more above.", "lock.fill")
        case .unreadable:
            ("unreadable", "TallySeam can't read whether App Lock is on, so \(these) nothing about you.", "exclamationmark.triangle.fill")
        case .amountsNeedNoLock:
            ("lock", "You chose Show Amounts before you turned App Lock on. While it is on, no amount is shown here.", "lock.fill")
        case .amountsHiddenInApp:
            ("hidden", "You chose Show Amounts. While you hide amounts in Settings > Privacy Options, only the status is shown here.", "eye.slash")
        case nil:
            nil
        }
    }

    private func noteRow(_ text: String, systemImage: String) -> some View {
        Label { Text(text).font(Typography.helper).foregroundStyle(Theme.textSecondary) } icon: { Image(systemName: systemImage).foregroundStyle(Theme.brand) }
            .accessibilityElement(children: .combine)
    }
}

/// One level. It asks before it shows more, each row for itself: an alert on the list of rows would be there four times.
private struct PrivacyLevelRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let level: WidgetPrivacyLevel
    let scope: GlancePrivacyChoice.Scope
    let state: GlancePrivacyState
    @State private var isAsking = false

    var body: some View {
        let isOn = state.privacy.level == level
        let unavailable = level == .amounts ? state.amountsUnavailable : nil
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.s))
            : AnyLayout(HStackLayout(alignment: .center, spacing: Space.s))
        return Button {
            // Stricter is always at once. Showing more is said first.
            if level < state.privacy.level || isOn { choose() } else { isAsking = true }
        } label: {
            layout {
                PrivacyLevelExample(level: level)
                    .opacity(unavailable == nil ? 1 : 0.5)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(level.title).font(Typography.cardTitle).foregroundStyle(Theme.textPrimary)
                    if level == .status {
                        Label("Recommended", systemImage: "hand.thumbsup.fill").font(Typography.helper.weight(.semibold)).foregroundStyle(Theme.brandText)
                    }
                    Text(level.summary(for: scope)).font(Typography.helper).foregroundStyle(Theme.textSecondary)
                    if let unavailable {
                        Label(unavailable, systemImage: "lock.fill").font(Typography.helper).foregroundStyle(Theme.textSecondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(isOn ? Theme.brand : Theme.textSecondary)
            }
            .padding(.vertical, Space.xxs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(unavailable != nil)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([level.title, level == .status ? "Recommended" : nil, level.summary(for: scope), unavailable].compactMap { $0 }.joined(separator: ". "))
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("\(scope.rawValue).level.\(level)")
        .alert("Use \(level.title)?", isPresented: $isAsking) {
            Button("Use \(level.title)", action: choose)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(level.warning(for: scope, lockIsOn: state.privacy.lockIsOn) ?? "")
        }
    }

    private func choose() { withMotion(.expand) { state.choice.choose(level, lockIsOn: state.privacy.lockIsOn) } }
}

/// What can be left out within the level.
struct PrivacyDetailToggles: View {
    let scope: GlancePrivacyChoice.Scope
    let state: GlancePrivacyState

    var body: some View {
        toggle("Progress", "Rings, reviews and streaks.", "circle.circle", .progress)
        if state.privacy.level >= .status { toggle("Financial Status", "Today's allowance, your budget and what is coming up.", "gauge.with.dots.needle.33percent", .status) }
        toggle("Pending Review Count", "How many items wait in the Financial Inbox.", "tray.full", .counts)
        toggle("Friendly Messages", "Words that follow the time of day. Off: only the facts.", "sun.horizon", .messages)
    }

    private func toggle(_ title: String, _ text: String, _ symbol: String, _ detail: GlanceDetail) -> some View {
        Toggle(isOn: Binding(get: { !state.choice.hides(detail) }, set: { state.choice.set(detail, hidden: !$0) })) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(text).font(Typography.helper).foregroundStyle(Theme.textSecondary)
                }
            } icon: { Image(systemName: symbol) }
        }
        .accessibilityIdentifier("\(scope.rawValue).shows.\(detail.rawValue)")
    }
}

extension View {
    /// Counts up whenever a choice about widgets or the watch was changed, also from another screen.
    func glancePrivacyChanges(_ count: Binding<Int>) -> some View {
        onReceive(NotificationCenter.default.publisher(for: GlancePrivacyChoice.didChange)) { _ in count.wrappedValue &+= 1 }
    }
}
