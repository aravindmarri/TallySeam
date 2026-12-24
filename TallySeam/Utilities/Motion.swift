import SwiftUI
import UIKit

/// The app's movements, named by what they are for, so the same thing always moves the same way. They are short and
/// settle without a bounce. With Reduce Motion there is none: a change is simply there.
enum Motion: String, CaseIterable, Sendable {
    /// A button reacting to a finger.
    case press
    /// A chip, a switch or another small control changing.
    case control
    /// An amount being shown again after it was hidden. Hiding is never animated.
    case reveal
    /// A card or a form section opening.
    case expand
    /// A number changing to another number.
    case value
    /// Part of a screen changing, such as the month on Home.
    case content
    /// Rings, bars and charts filling.
    case chart
    /// A medal appearing.
    case achievement
    /// The amount of a Money Wrapped page counting up. The longest there is.
    case story

    /// Seconds.
    var duration: Double {
        switch self {
        case .press: 0.12
        case .control: 0.2
        case .reveal: 0.18
        case .expand: 0.26
        case .value: 0.28
        case .content: 0.3
        case .chart: 0.5
        case .achievement: 0.5
        case .story: 0.8
        }
    }

    private var animation: Animation {
        switch self {
        case .press, .reveal, .chart, .story: .easeOut(duration: duration)
        case .control, .value, .content, .expand: .smooth(duration: duration)
        case .achievement: .spring(duration: duration, bounce: 0.12)
        }
    }

    /// The animation to use, or nil when movement is reduced.
    func resolved(reduceMotion: Bool) -> Animation? { reduceMotion ? nil : animation }
}

/// Runs a change with one of the app's movements, or at once with Reduce Motion.
@MainActor
func withMotion(_ motion: Motion, _ change: () -> Void) {
    withAnimation(motion.resolved(reduceMotion: UIAccessibility.isReduceMotionEnabled), change)
}

private struct MotionModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let motion: Motion
    let value: Value

    func body(content: Content) -> some View {
        content.animation(motion.resolved(reduceMotion: reduceMotion), value: value)
    }
}

private struct AmountTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.contentTransition(reduceMotion ? .identity : .numericText())
    }
}

extension View {
    /// Moves with `motion` when `value` changes; still with Reduce Motion.
    func motion<Value: Equatable>(_ motion: Motion, value: Value) -> some View {
        modifier(MotionModifier(motion: motion, value: value))
    }

    /// Digits roll when an amount changes; with Reduce Motion the new amount is simply shown.
    func amountTransition() -> some View { modifier(AmountTransition()) }
}

/// A button that dims, and gives a little, while it is pressed. With Reduce Motion it only dims.
struct PressFeedbackStyle: ButtonStyle {
    /// False for a button that has a disabled look of its own.
    var dimsWhenDisabled = true

    func makeBody(configuration: Configuration) -> some View {
        PressFeedback(configuration: configuration, dimsWhenDisabled: dimsWhenDisabled)
    }

    private struct PressFeedback: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        let dimsWhenDisabled: Bool

        var body: some View {
            configuration.label
                .opacity(isEnabled || !dimsWhenDisabled ? (configuration.isPressed ? 0.8 : 1) : 0.5)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
                .motion(.press, value: configuration.isPressed)
        }
    }
}
