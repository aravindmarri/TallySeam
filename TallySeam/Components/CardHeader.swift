import SwiftUI

/// The header of a card that opens a screen: its icon, its title and one chevron, with a 44-point tap area. The arrow
/// always belongs to the whole card, and goes to the screen the title names.
struct CardHeader: View {
    let title: String
    var systemImage: String?

    var body: some View {
        HStack {
            if let systemImage {
                Label(title, systemImage: systemImage).font(.headline)
            } else {
                Text(title).font(.headline)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .frame(minHeight: 44)
    }
}
