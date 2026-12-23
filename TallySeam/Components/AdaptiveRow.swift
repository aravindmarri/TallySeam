import SwiftUI

/// Two parts of a row: side by side, or one under the other at the accessibility text sizes, where a name and an
/// amount no longer fit next to each other.
struct AdaptiveRow<Leading: View, Trailing: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let alignment: VerticalAlignment
    private let leading: Leading
    private let trailing: Trailing

    init(alignment: VerticalAlignment = .center, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.alignment = alignment
        self.leading = leading()
        self.trailing = trailing()
    }

    /// Whether the parts go under each other at this text size.
    nonisolated static func stacks(at size: DynamicTypeSize) -> Bool { size.isAccessibilitySize }

    var body: some View {
        if Self.stacks(at: dynamicTypeSize) {
            VStack(alignment: .leading, spacing: 4) {
                leading
                trailing
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: alignment, spacing: 12) {
                leading
                Spacer(minLength: 0)
                trailing.layoutPriority(1)
            }
        }
    }
}

extension View {
    /// An amount: it shrinks to stay on one line, so a number is never split between its digits. Only a narrow row makes it
    /// smaller: without its own height, a stack at the largest text sizes squeezed it to a fraction of the text around it.
    func amountLine() -> some View { lineLimit(1).minimumScaleFactor(0.4).fixedSize(horizontal: false, vertical: true) }

    /// Keeps a form open when it is swiped down after something in it was changed, so typing isn't lost by accident.
    /// Cancel still closes it. `value` is what the person can type or choose; what the form fills in as it opens
    /// doesn't count.
    func keepsTyping<Value: Equatable>(_ value: Value, always: Bool = false) -> some View {
        modifier(KeepsTyping(value: value, always: always))
    }

    /// Runs when the app comes back or the day changes while it is open.
    func onPossibleNewDay(perform action: @escaping () -> Void) -> some View { modifier(PossibleNewDay(action: action)) }
}

private struct KeepsTyping<Value: Equatable>: ViewModifier {
    let value: Value
    let always: Bool
    @State private var start: Value?
    @State private var isOpen = false

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(always || (start != nil && start != value))
            .onChange(of: value, initial: true) { _, new in
                if !isOpen { start = new }
            }
            .task {
                // Forms fill in what they edit as they appear; from then on a change is the person's.
                try? await Task.sleep(for: .milliseconds(400))
                isOpen = true
            }
    }
}

private struct PossibleNewDay: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in if phase == .active { action() } }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in action() }
    }
}

/// A name in a list row: one line, so rows stay even. At the accessibility text sizes a line holds only a few letters, so it may
/// take three.
private struct TitleLine: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View { content.lineLimit(typeSize.isAccessibilitySize ? 3 : 1) }
}

extension View {
    func titleLine() -> some View { modifier(TitleLine()) }
}
