import SwiftUI

/// The unlock digest: a medal reveal, one message and Continue. Shown over Home only when nothing
/// else is on screen, never during saving, authentication or a warning. No sound, flashing or
/// confetti; with Reduce Motion the medal fades in without scaling. One optional light haptic.
struct TallyCelebrationView: View {
    let digest: TallyCelebrationDigest
    var haptics: Bool
    var onSeeAll: (() -> Void)?
    let onContinue: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var revealed = false
    @AccessibilityFocusState private var focused: Bool

    init(digest: TallyCelebrationDigest, haptics: Bool, onSeeAll: (() -> Void)? = nil, onContinue: @escaping () -> Void) {
        self.digest = digest
        self.haptics = haptics
        self.onSeeAll = onSeeAll
        self.onContinue = onContinue
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea().accessibilityHidden(true)
            card
                .padding(28)
                .scaleEffect(reduceMotion || revealed ? 1 : 0.92)
                .opacity(revealed ? 1 : 0)
        }
        .onAppear {
            withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .spring(response: 0.45, dampingFraction: 0.8)) { revealed = true }
            focused = true
        }
        .sensoryFeedback(.impact(weight: .light), trigger: revealed) { _, new in new && haptics }
    }

    private var card: some View {
        let definitions = digest.definitions
        return VStack(spacing: 14) {
            if let first = definitions.first {
                TallyMedalView(artwork: first.artwork, state: .earned, size: 120)
                    .scaleEffect(reduceMotion || revealed ? 1 : 0.6)
                    .rotationEffect(.degrees(reduceMotion || revealed ? 0 : -8))
            }
            if definitions.count > 1 {
                HStack(spacing: 8) {
                    ForEach(definitions.dropFirst().prefix(4), id: \.id) { TallyMedalView(artwork: $0.artwork, state: .earned, size: 36) }
                }
            }
            Text(digest.headline).font(.title3.weight(.bold)).multilineTextAlignment(.center)
                .accessibilityFocused($focused)
            Text(digest.message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if definitions.count > 1 {
                Text(names(definitions)).font(.footnote).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            Button(action: onContinue) {
                Text("Continue").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brand)
            .foregroundStyle(Theme.onBrand)
            if let onSeeAll {
                Button("See Achievements", action: onSeeAll).font(.subheadline).frame(minHeight: 44)
            }
        }
        .padding(24)
        .frame(maxWidth: 420)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay { SeamStitch(inset: 6, cornerRadius: 24) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private func names(_ list: [TallyAchievementDefinition]) -> String {
        let shown = list.prefix(4).map(\.name)
        let extra = list.count - shown.count
        return shown.joined(separator: ", ") + (extra > 0 ? " and \(extra) more" : "")
    }
}

/// Celebration preferences: turn the unlock digest and its haptic on or off. Achievements are still
/// earned and listed either way.
struct TallyCelebrationSettingsView: View {
    @Environment(AppContainer.self) private var app

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(get: { app.achievements.celebrationsEnabled },
                                     set: { app.achievements.setCelebrationsEnabled($0, now: .now) })) {
                    Label("Celebrate New Achievements", systemImage: "sparkles")
                }
                Toggle(isOn: Binding(get: { app.achievements.hapticsEnabled }, set: { app.achievements.setHapticsEnabled($0) })) {
                    Label("Light Haptic", systemImage: "hand.tap")
                }
                .disabled(!app.achievements.celebrationsEnabled)
            } footer: {
                Text("A short message over Home when you earn something, shown once and never during saving, unlocking or a warning. No sounds and no notifications. With celebrations off, achievements are still earned and listed. Reduce Motion is always respected.")
            }
            Section {
                LabeledContent("Sharing", value: "Off")
                LabeledContent("Leaderboards", value: "None")
            } footer: {
                Text(app.achievements.canRecordFacts
                     ? "Achievements stay on this iPhone. Their history is included only in your encrypted backups."
                     : "Achievements stay on this iPhone and are worked out from your own records.")
            }
        }
        .brandScreen()
        .navigationTitle("Celebrations")
    }
}
