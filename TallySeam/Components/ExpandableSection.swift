import SwiftUI

/// A row that opens and closes the rows under it. Used instead of `DisclosureGroup`, which clips what it contains: a
/// switch at the row's trailing edge was cut off. The rows are ordinary rows of whatever holds them, a form or a stack,
/// so they get its full width and spacing.
struct ExpandableSection<Label: View, Content: View>: View {
    @Binding var isExpanded: Bool
    private let identifier: String
    private let content: Content
    private let label: Label

    init(isExpanded: Binding<Bool>, identifier: String = "expandable", @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        _isExpanded = isExpanded
        self.identifier = identifier
        self.content = content()
        self.label = label()
    }

    var body: some View {
        Button { withMotion(.expand) { isExpanded.toggle() } } label: {
            HStack(spacing: 8) {
                label.multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.footnote.weight(.semibold))
                    .rotationEffect(.degrees(isExpanded ? -180 : 0))
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.brand)
            .frame(maxWidth: .infinity, minHeight: Theme.minTapTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityIdentifier(identifier)
        if isExpanded { content.transition(.opacity) }
    }
}

extension ExpandableSection where Label == Text {
    init(_ title: String, isExpanded: Binding<Bool>, identifier: String = "expandable", @ViewBuilder content: () -> Content) {
        self.init(isExpanded: isExpanded, identifier: identifier, content: content) { Text(title) }
    }
}
