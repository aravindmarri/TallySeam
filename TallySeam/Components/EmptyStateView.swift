import SwiftUI

struct EmptyStateView: View {
    let title: String
    let systemImage: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle).foregroundStyle(Theme.onBrand)
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }
}
