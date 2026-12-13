import SwiftUI

struct SummaryCard: View {
    let title: String
    let value: String
    let systemImage: String
    let tint: Color
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Two cards per row, one at accessibility text sizes so the amounts have room.
    static func columnCount(for size: DynamicTypeSize) -> Int {
        size.isAccessibilitySize ? 1 : 2
    }

    /// Money values may wrap to a second line at accessibility sizes instead of truncating.
    static func valueLineLimit(for size: DynamicTypeSize) -> Int {
        size.isAccessibilitySize ? 2 : 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The icon is decoration: VoiceOver reads the card's title and value, never a symbol name.
            HStack(spacing: 6) {
                Image(systemName: systemImage).accessibilityHidden(true)
                Text(title)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(tint)
            Text(value)
                .font(.title3.weight(.semibold).monospacedDigit())
                .minimumScaleFactor(0.6)
                .lineLimit(Self.valueLineLimit(for: dynamicTypeSize))
                .contentTransition(.numericText())
        }
        .card()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(value)")
    }
}
