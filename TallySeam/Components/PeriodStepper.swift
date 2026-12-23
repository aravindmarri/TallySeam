import SwiftUI

/// The month or year shown, between the arrows to the one before and after it. The title has its own line at the
/// accessibility text sizes: between the arrows "September 2026" lost its year.
struct PeriodStepper: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    var previousLabel = "Previous month"
    var nextLabel = "Next month"
    var titleIdentifier = "period.title"
    /// False when there is nothing later to show.
    var hasNext = true
    /// Moves back (-1) or on (1).
    let move: (Int) -> Void

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) {
                name.frame(maxWidth: .infinity)
                HStack { previous; Spacer(); next }
            }
        } else {
            HStack { previous; Spacer(); name; Spacer(); next }
        }
    }

    /// One line at every text size: at the largest sizes it shrinks rather than hyphenating ("Decem-ber").
    private var name: some View {
        Text(title).font(.headline).lineLimit(1).minimumScaleFactor(0.5)
            .contentTransition(.opacity)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(titleIdentifier)
    }

    private var previous: some View { arrow("chevron.backward", label: previousLabel) { move(-1) } }
    private var next: some View { arrow("chevron.forward", label: nextLabel) { move(1) }.disabled(!hasNext) }

    private func arrow(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(minWidth: Theme.minTapTarget, minHeight: Theme.minTapTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }
}
