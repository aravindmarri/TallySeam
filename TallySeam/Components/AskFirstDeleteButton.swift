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

extension View {
    /// The question asked before a swiped row is deleted: an alert with the destructive button and Cancel. `item` is
    /// the row waiting for an answer; Cancel or a swipe-away keeps it.
    func askFirstDelete<Item>(_ title: LocalizedStringKey, item: Binding<Item?>, actionTitle: LocalizedStringKey = "Delete",
                              message: @escaping (Item) -> String, perform: @escaping (Item) -> Void) -> some View {
        alert(title, isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }),
              presenting: item.wrappedValue) { value in
            Button(actionTitle, role: .destructive) { perform(value) }
            Button("Cancel", role: .cancel) {}
        } message: { value in
            Text(message(value))
        }
    }

    /// Why a confirmed delete didn't happen, shown above the list until dismissed. It is not a second alert: one
    /// presented while the confirmation alert is still closing can be dropped by the system, and the person would
    /// never learn that nothing was deleted. VoiceOver reads it as soon as it appears.
    func deleteFailureNotice(_ message: Binding<String?>) -> some View {
        modifier(DeleteFailureNotice(message: message))
    }
}

private struct DeleteFailureNotice: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .top, spacing: 0) {
                if let message {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(Theme.warning)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button("OK") { self.message = nil }
                            .font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("deleteFailure.dismiss")
                    }
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                    .padding(.top, 6)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("deleteFailure.notice")
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.default, value: message)
            .onChange(of: message) { _, text in
                if let text { AccessibilityNotification.Announcement(text).post() }
            }
    }
}
