import SwiftUI

/// The Delete swipe action of a row whose removal is confirmed in an alert first.
///
/// It has no destructive role on purpose. A swipe button with `role: .destructive` tells the list that the row is
/// gone: the list animates it out at once and, because nothing was deleted, puts it back a moment later. That made
/// the transaction list close up and jump while the confirmation was showing. The red tint keeps the native look,
/// and the destructive role stays on the Delete button inside the alert. Use it with
/// `.swipeActions(edge: .trailing, allowsFullSwipe: false)` so a full swipe never deletes without the question.
struct AskFirstDeleteButton: View {
    var title: LocalizedStringKey = "Delete"
    let action: () -> Void

    var body: some View {
        Button(action: action) { Label(title, systemImage: "trash") }
            .tint(.red)
    }
}
