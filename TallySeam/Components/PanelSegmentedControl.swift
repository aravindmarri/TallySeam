import SwiftUI

/// One of a few choices on a green panel, where the system's segmented control can't be read. The chosen one is a cream key
/// set into the track by the same distance on every side, with corners that share their centre with the track's. Elsewhere
/// the system's own control is used.
struct PanelSegmentedControl<Value: Hashable>: View {
    struct Option: Identifiable {
        let value: Value
        let title: String
        var hint = ""
        var identifier = ""
        var id: Value { value }
    }

    /// The distance between the track's edge and the key.
    static var keyInset: CGFloat { 3 }

    let label: String
    let selection: Value
    let options: [Option]
    let choose: (Value) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option($0) }
        }
        .background(.white.opacity(0.14), in: SeamShape(cornerRadius: Radius.segmented))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func option(_ option: Option) -> some View {
        let isChosen = option.value == selection
        return Button { if !isChosen { choose(option.value) } } label: {
            Text(option.title)
                .font(Typography.compactButton).lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(isChosen ? Theme.panelInk : Theme.onPanel)
                .padding(.horizontal, Space.xs)
                .frame(maxWidth: .infinity, minHeight: ControlHeight.minTap)
                .background(isChosen ? Theme.cream : .clear, in: SeamShape(cornerRadius: Radius.segmented, inset: Self.keyInset))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .motion(.control, value: isChosen)
        .accessibilityAddTraits(isChosen ? [.isSelected] : [])
        .accessibilityHint(option.hint)
        .accessibilityIdentifier(option.identifier)
    }
}
