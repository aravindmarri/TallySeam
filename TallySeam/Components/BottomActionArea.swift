import SwiftUI

/// The buttons at the bottom of a full-screen page: one under the other, equally wide, 12 points apart. Put it in a bottom
/// safe-area inset, so they can be reached at any text size while the page scrolls.
struct BottomActionArea<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        VStack(spacing: Space.s) { content }
            // On an iPad the buttons stay a comfortable width.
            .frame(maxWidth: 480)
            .padding(.horizontal, Space.xl)
            .padding(.top, Space.s)
            .padding(.bottom, Space.xs)
            .frame(maxWidth: .infinity)
            .bottomActionBackground()
    }
}

/// The screen's own background behind buttons at the bottom. What scrolls beneath fades into it, so there is no edge where
/// one colour stops and another begins.
private struct BottomActionBackground: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        content.background(alignment: .top) {
            Theme.background
                .ignoresSafeArea(edges: .bottom)
                .overlay(alignment: .top) {
                    if reduceTransparency {
                        Rectangle().fill(Theme.divider).frame(height: 1)
                    } else {
                        LinearGradient(colors: [Theme.background.opacity(0), Theme.background], startPoint: .top, endPoint: .bottom)
                            .frame(height: Space.m)
                            .offset(y: -Space.m)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

extension View {
    func bottomActionBackground() -> some View { modifier(BottomActionBackground()) }
}

/// Two buttons of the same rank: side by side and equally wide while both names fit on one line, else one under the other.
struct EvenButtons<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            EqualWidthRow(columns: 2, spacing: Space.s) { content.lineLimit(1) }
            VStack(spacing: Space.s) { content }
        }
    }
}
