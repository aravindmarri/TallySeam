import SwiftUI

/// One figure on Home. With `eye`, the figure can be hidden from the card itself.
struct SummaryCard: View {
    let title: String
    let value: String
    let systemImage: String
    let tint: Color
    /// The figure is hidden, here or through another card.
    var isHidden = false
    /// Shows the eye button beside the title.
    var eye: Binding<Bool>?

    /// Two cards per row, one at accessibility text sizes so the amounts have room.
    static func columnCount(for size: DynamicTypeSize) -> Int {
        size.isAccessibilitySize ? 1 : 2
    }

    /// The same, and one per row when an amount is too long to be read at half the width.
    static func columnCount(for size: DynamicTypeSize, longestValue: Int) -> Int {
        longestValue > (size > .xLarge ? 11 : 13) ? 1 : columnCount(for: size)
    }

    private var shown: String { DisplayPrivacy.text(value, hidden: isHidden) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The icon is decoration: VoiceOver reads the card's title and value, never a symbol name.
            HStack(spacing: 8) {
                Image(systemName: systemImage).foregroundStyle(tint).accessibilityHidden(true)
                Text(title).foregroundStyle(Theme.textSecondary)
            }
            .font(.subheadline.weight(.medium))
            .padding(.trailing, eye == nil ? 0 : 24)
            Text(shown)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(isHidden ? Theme.textSecondary : Theme.textPrimary)
                .amountLine()
                .amountTransition()
                // Follows the figure, never the hiding of it: a hidden one goes at once and its digits don't roll.
                .motion(.value, value: value)
        }
        .card()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(DisplayPrivacy.spoken(value, hidden: isHidden))")
        .overlay(alignment: .topTrailing) {
            if let eye {
                PrivacyEyeButton(subject: title, isHidden: eye).padding(2)
                    .accessibilityIdentifier("home.hide\(title)")
            }
        }
    }
}
