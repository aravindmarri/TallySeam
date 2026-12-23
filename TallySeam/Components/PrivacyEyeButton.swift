import SwiftUI

/// The eye beside a title: hides or shows the amounts that belong to it. A button of its own, never part of the card's
/// link. Hiding happens at once, so nothing lingers on screen; showing again fades in.
struct PrivacyEyeButton: View {
    /// What it hides, as VoiceOver says it: "Income", "Net worth".
    let subject: String
    @Binding var isHidden: Bool
    var tint: Color = Theme.textSecondary

    var body: some View {
        Button {
            if isHidden { withMotion(.reveal) { isHidden = false } } else { isHidden = true }
        } label: {
            Image(systemName: isHidden ? "eye.slash" : "eye")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(tint)
                .contentTransition(.identity)
                .frame(minWidth: Theme.minTapTarget, minHeight: Theme.minTapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackStyle())
        .accessibilityLabel(Self.label(subject, isHidden: isHidden))
        .accessibilityInputLabels([isHidden ? "Show \(subject.lowercased())" : "Hide \(subject.lowercased())"])
    }

    nonisolated static func label(_ subject: String, isHidden: Bool) -> String {
        isHidden ? "\(subject), hidden. Show \(subject.lowercased())." : "Hide \(subject.lowercased())"
    }
}
