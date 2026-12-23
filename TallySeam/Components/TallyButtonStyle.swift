import SwiftUI

/// The app's one button look. Every kind has the same shape, height, padding and words; only the colours say which matters
/// most. Use it for every button with a background. Buttons that are only words, and those the system draws in a toolbar or
/// an alert, stay as they are.
struct TallyButtonStyle: ButtonStyle {
    enum Kind: CaseIterable {
        /// What most people came to do. One on a screen or in a group.
        case primary
        /// Everything else. As easy to hit as the main one, but quieter.
        case secondary
        /// Removes something, where the button itself is the last step.
        case destructive
        /// The main button of a warning.
        case caution
        /// The main button on a dark green screen, where the brand colour would hardly show: a cream key.
        case onPanel
    }

    enum Size: CaseIterable {
        /// As wide as its container, at least 52 points high.
        case regular
        /// As wide as its words, at least 44 points high: inside a row or a card.
        case compact
    }

    var kind: Kind = .primary
    var size: Size = .regular

    func makeBody(configuration: Configuration) -> some View { TallyButton(configuration: configuration, kind: kind, size: size) }

    private struct TallyButton: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        let kind: Kind
        let size: Size

        var body: some View {
            configuration.label
                .tallyButtonSurface(kind, size, isActive: isEnabled, removes: configuration.role == .destructive)
                .opacity(configuration.isPressed ? 0.8 : 1)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
                .motion(.press, value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == TallyButtonStyle {
    static func tally(_ kind: TallyButtonStyle.Kind, _ size: TallyButtonStyle.Size = .regular) -> TallyButtonStyle {
        TallyButtonStyle(kind: kind, size: size)
    }

    /// A small secondary button inside a row or a card.
    static var quiet: TallyButtonStyle { TallyButtonStyle(kind: .secondary, size: .compact) }
}

/// The shape and colours of a button. Also used by the Save button, which can be tapped while something is missing, to say
/// what, and so isn't a disabled button.
private struct TallyButtonSurface: ViewModifier {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiates
    let kind: TallyButtonStyle.Kind
    let size: TallyButtonStyle.Size
    let isActive: Bool
    let removes: Bool

    private var isFilled: Bool { kind != .secondary && isActive }

    private var foreground: Color {
        guard isActive else { return Theme.textSecondary }
        return switch kind {
        case .primary, .caution: Theme.onBrand
        case .secondary: removes ? Theme.destructive : Theme.brandText
        case .destructive: .white
        case .onPanel: Theme.panelInk
        }
    }

    private var fill: Color {
        guard isActive else { return Theme.secondaryAction }
        return switch kind {
        case .primary: Theme.primaryAction
        case .secondary: Theme.secondaryAction
        case .destructive: Theme.destructiveFill
        case .caution: Theme.warning
        case .onPanel: Theme.cream
        }
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle.tally(size == .regular ? Radius.button : Radius.field)
        content
            .font(size == .regular ? Typography.button : Typography.compactButton)
            // A list gives a label's symbol its own colour, which disappears on a filled button.
            .labelStyle(.titleAndIcon)
            .tint(foreground)
            .multilineTextAlignment(.center)
            .padding(.horizontal, size == .regular ? Space.m : Space.s)
            .padding(.vertical, size == .regular ? Space.s : Space.xs)
            .frame(maxWidth: size == .regular ? .infinity : nil, minHeight: size == .regular ? ControlHeight.button : ControlHeight.minTap)
            .foregroundStyle(foreground)
            .background(fill, in: shape)
            // The filled button keeps the outline's place, so the two kinds are exactly as big.
            .overlay { shape.strokeBorder(isFilled && !differentiates ? .clear : Theme.controlBorder, lineWidth: 1) }
            .contentShape(shape)
    }
}

extension View {
    func tallyButtonSurface(_ kind: TallyButtonStyle.Kind, _ size: TallyButtonStyle.Size = .regular, isActive: Bool = true,
                            removes: Bool = false) -> some View {
        modifier(TallyButtonSurface(kind: kind, size: size, isActive: isActive, removes: removes))
    }
}
