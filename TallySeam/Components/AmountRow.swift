import SwiftUI

/// A name and its amount. Side by side while both fit in full; otherwise the amount goes under the name. It never gets
/// smaller to fit beside the name: that left amounts too small to read.
struct AmountRow: View {
    let label: String
    let amount: String
    var systemImage: String?
    /// What VoiceOver says for the amount, when it isn't what is shown (a hidden amount).
    var spokenAmount: String?
    var amountStyle: Color = Theme.textPrimary
    var labelStyle: Color = Theme.textSecondary

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    name.lineLimit(1)
                    Spacer(minLength: 10)
                    value.lineLimit(1)
                }
            }
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    // The amount starts at the edge, where a long one has the whole width.
                    VStack(alignment: .leading, spacing: 2) {
                        row { name }
                        value.amountLine()
                    }
                } else {
                    row {
                        VStack(alignment: .leading, spacing: 2) {
                            name
                            value.amountLine()
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(spokenAmount ?? amount)
    }

    /// The symbol, when there is one, before the rest. Not a Label: a list gives its icon more room than it measures, and
    /// the name was then cut short.
    @ViewBuilder
    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if let systemImage {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: systemImage).foregroundStyle(Theme.brand).frame(minWidth: 26).accessibilityHidden(true)
                content()
            }
        } else {
            content()
        }
    }

    private var name: some View { Text(label).foregroundStyle(labelStyle) }

    private var value: some View {
        Text(amount).monospacedDigit().foregroundStyle(amountStyle).amountTransition()
    }
}
