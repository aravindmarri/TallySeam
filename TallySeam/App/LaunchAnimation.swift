import SwiftUI
import UIKit

// The launch animation: on the brand teal of the static launch screen, the icon's T is drawn (bar,
// then stem), its seams are stitched, and the name and tagline rise in. It then dissolves into
// whatever the app shows first: the lock screen, the getting-started guide or the tabs.
//
// It is only a cover. The app underneath is created and shown at the same time, so the animation
// never delays startup, and the lock, the privacy cover and onboarding work exactly as without it.
// It shows no financial data. It plays once per process (a cold launch), never on return from the
// background, never over the startup error screen and never in the Debug screenshot mode.

/// Decides whether the launch animation plays: once per process, and never in the Debug screenshot mode.
@MainActor
final class LaunchSplashGate {
    static let shared = LaunchSplashGate()

    private var hasPlayed = false

    init() {}

    /// True the first time it is called in this process (unless the launch arguments rule it out),
    /// false every time after that.
    func claim(arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        guard !hasPlayed else { return false }
        hasPlayed = true
        return Self.isAllowed(arguments: arguments)
    }

    nonisolated static func isAllowed(arguments: [String]) -> Bool {
        #if DEBUG
        // The App Store screenshot UI tests capture the app itself, not the animation.
        if arguments.contains(ScreenshotDemo.launchArgument) { return false }
        #endif
        return true
    }
}

/// One part of the animation, in seconds from the start.
struct LaunchStep: Equatable, Sendable {
    let delay: Double
    let duration: Double

    var end: Double { delay + duration }
}

/// When each part of the animation happens. A step with no duration is shown complete at once.
struct LaunchTimeline: Equatable, Sendable {
    /// Fades in everything at once (Reduce Motion only; otherwise immediate).
    let fadeIn: LaunchStep
    let bar: LaunchStep
    let stem: LaunchStep
    let barSeam: LaunchStep
    let stemSeam: LaunchStep
    let title: LaunchStep
    let tagline: LaunchStep
    /// How long the completed logo stays before dissolving.
    let hold: Double
    let dissolve: Double
    /// How far the name and tagline rise as they fade in, in points.
    let rise: CGFloat

    var revealEnd: Double {
        [fadeIn, bar, stem, barSeam, stemSeam, title, tagline].map(\.end).max() ?? 0
    }

    /// Start to the end of the dissolve, when nothing waits for the app to be ready.
    var total: Double { revealEnd + hold + dissolve }

    /// About 1.1 seconds in all.
    static let standard = LaunchTimeline(
        fadeIn: LaunchStep(delay: 0, duration: 0),
        bar: LaunchStep(delay: 0, duration: 0.28),
        stem: LaunchStep(delay: 0.12, duration: 0.30),
        barSeam: LaunchStep(delay: 0.28, duration: 0.26),
        stemSeam: LaunchStep(delay: 0.42, duration: 0.24),
        title: LaunchStep(delay: 0.46, duration: 0.30),
        tagline: LaunchStep(delay: 0.58, duration: 0.26),
        hold: 0,
        dissolve: 0.28,
        rise: 10)

    /// Reduce Motion: nothing is drawn or moves. The finished logo, name and tagline fade in together,
    /// stay briefly and dissolve.
    static let reducedMotion = LaunchTimeline(
        fadeIn: LaunchStep(delay: 0, duration: 0.25),
        bar: LaunchStep(delay: 0, duration: 0),
        stem: LaunchStep(delay: 0, duration: 0),
        barSeam: LaunchStep(delay: 0, duration: 0),
        stemSeam: LaunchStep(delay: 0, duration: 0),
        title: LaunchStep(delay: 0, duration: 0),
        tagline: LaunchStep(delay: 0, duration: 0),
        hold: 0.30,
        dissolve: 0.25,
        rise: 0)
}

/// The icon's T, exactly as tools/make_app_icon.py draws it, scaled to points.
enum LaunchLogo {
    /// The T in the icon script's 1024-pixel icon. tools/tests/test_launch_logo.py checks these
    /// against tools/make_app_icon.py.
    enum Icon {
        static let left: CGFloat = 250
        static let right: CGFloat = 774
        static let top: CGFloat = 247
        static let bottom: CGFloat = 777
        static let barHeight: CGFloat = 130
        static let stemWidth: CGFloat = 130
        static let cornerRadius: CGFloat = 34
        static let seamWidth: CGFloat = 18
        static let seamDash: CGFloat = 46
        static let seamGap: CGFloat = 34
        static let barSeamInset: CGFloat = 35
        static let stemSeamInset: CGFloat = 30

        static var width: CGFloat { right - left }
        static var height: CGFloat { bottom - top }
    }

    /// Width of the T on the launch screen, in points.
    static let width: CGFloat = 112
    static var height: CGFloat { width * Icon.height / Icon.width }

    /// Points per icon pixel when the T fills `rect`'s width.
    static func scale(for rect: CGRect) -> CGFloat { rect.width / Icon.width }

    /// An icon-pixel position mapped into `rect`, whose top-left is the T's top-left.
    static func point(x: CGFloat, y: CGFloat, in rect: CGRect) -> CGPoint {
        let s = scale(for: rect)
        return CGPoint(x: rect.minX + (x - Icon.left) * s, y: rect.minY + (y - Icon.top) * s)
    }
}

/// The T's white body. `bar` grows the bar out from the centre; `stem` grows the stem down from the bar.
/// At 1 and 1 it is the icon's T exactly: two rounded rectangles of the same corner radius.
struct StitchedTShape: Shape {
    var bar: Double
    var stem: Double

    nonisolated var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(bar, stem) }
        set { bar = newValue.first; stem = newValue.second }
    }

    nonisolated func path(in rect: CGRect) -> Path {
        let s = LaunchLogo.scale(for: rect)
        let radius = LaunchLogo.Icon.cornerRadius * s
        let barHeight = LaunchLogo.Icon.barHeight * s
        var path = Path()

        let barWidth = rect.width * CGFloat(min(max(bar, 0), 1))
        if barWidth > 0.01 {
            let r = min(radius, barWidth / 2)
            path.addRoundedRect(in: CGRect(x: rect.midX - barWidth / 2, y: rect.minY, width: barWidth, height: barHeight),
                                cornerSize: CGSize(width: r, height: r), style: .circular)
        }

        let progress = CGFloat(min(max(stem, 0), 1))
        if progress > 0 {
            // Starts hidden behind the bar, so the stem appears to grow out of it.
            let stemHeight = barHeight + (rect.height - barHeight) * progress
            let stemWidth = LaunchLogo.Icon.stemWidth * s
            path.addRoundedRect(in: CGRect(x: rect.midX - stemWidth / 2, y: rect.minY, width: stemWidth, height: stemHeight),
                                cornerSize: CGSize(width: radius, height: radius), style: .circular)
        }
        return path
    }
}

/// The centre line of one of the T's seams. Stroked with dashes and trimmed, it is stitched in from
/// the start (left end of the bar, top of the stem).
struct SeamLineShape: Shape {
    enum Seam { case bar, stem }

    let seam: Seam

    nonisolated func path(in rect: CGRect) -> Path {
        let icon = LaunchLogo.Icon.self
        let centreX = (icon.left + icon.right) / 2
        let start: CGPoint
        let end: CGPoint
        switch seam {
        case .bar:
            let y = icon.top + icon.barHeight / 2
            start = LaunchLogo.point(x: icon.left + icon.barSeamInset, y: y, in: rect)
            end = LaunchLogo.point(x: icon.right - icon.barSeamInset, y: y, in: rect)
        case .stem:
            start = LaunchLogo.point(x: centreX, y: icon.top + icon.barHeight + icon.stemSeamInset, in: rect)
            end = LaunchLogo.point(x: centreX, y: icon.bottom - icon.stemSeamInset, in: rect)
        }
        var path = Path()
        path.move(to: start)
        path.addLine(to: end)
        return path
    }

    /// The icon's stitch: round-capped dashes, scaled from icon pixels to points.
    nonisolated static func stitch(scale s: CGFloat) -> StrokeStyle {
        StrokeStyle(lineWidth: LaunchLogo.Icon.seamWidth * s, lineCap: .round,
                    dash: [LaunchLogo.Icon.seamDash * s, LaunchLogo.Icon.seamGap * s])
    }
}

/// The T with its seams, at any stage of drawing. The seams are cut through in the background colour,
/// as on the icon.
struct StitchedTMark: View {
    var bar: Double
    var stem: Double
    var barSeam: Double
    var stemSeam: Double
    var seamColor: Color
    var width: CGFloat = LaunchLogo.width

    var body: some View {
        let stitch = SeamLineShape.stitch(scale: width / LaunchLogo.Icon.width)
        ZStack {
            StitchedTShape(bar: bar, stem: stem)
                .fill(.white)
            SeamLineShape(seam: .bar)
                .trim(from: 0, to: barSeam)
                .stroke(seamColor, style: stitch)
            SeamLineShape(seam: .stem)
                .trim(from: 0, to: stemSeam)
                .stroke(seamColor, style: stitch)
        }
        .frame(width: width, height: width * LaunchLogo.Icon.height / LaunchLogo.Icon.width)
    }
}

/// The launch colours. The background is the `LaunchBackground` colour, which the static launch screen
/// also uses (Info.plist `UILaunchScreen`), so the hand-over from it shows no change at all.
struct LaunchPalette {
    static let colorName = "LaunchBackground"

    let background: Color
    let colorScheme: ColorScheme

    /// The launch screen follows the system appearance, not the appearance chosen in TallySeam's settings
    /// (which can override the window's), so the colour is resolved for the screen's own appearance.
    @MainActor
    static func current() -> LaunchPalette {
        let style = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen.traitCollection.userInterfaceStyle ?? UITraitCollection.current.userInterfaceStyle
        let isDark = style == .dark
        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let resolved = UIColor(named: colorName, in: Bundle(for: AppContainer.self), compatibleWith: traits)?
            .resolvedColor(with: traits)
            ?? UIColor(red: 15 / 255, green: 118 / 255, blue: 110 / 255, alpha: 1)
        return LaunchPalette(background: Color(uiColor: resolved), colorScheme: isDark ? .dark : .light)
    }
}

/// The animated cover itself. Calls `onRevealFinished` once the logo, name and tagline are complete;
/// the host then dissolves it away. A tap skips the rest.
struct LaunchSplashView: View {
    static let tagline = "Your money. Your device. Your control."

    let timeline: LaunchTimeline
    var onRevealFinished: () -> Void
    var onSkip: () -> Void

    @State private var palette: LaunchPalette
    @State private var fade = 0.0
    @State private var bar = 0.0
    @State private var stem = 0.0
    @State private var barSeam = 0.0
    @State private var stemSeam = 0.0
    @State private var title = 0.0
    @State private var taglineShown = 0.0

    init(timeline: LaunchTimeline, onRevealFinished: @escaping () -> Void, onSkip: @escaping () -> Void) {
        self.timeline = timeline
        self.onRevealFinished = onRevealFinished
        self.onSkip = onSkip
        _palette = State(initialValue: LaunchPalette.current())
    }

    var body: some View {
        ZStack {
            palette.background
                .ignoresSafeArea()
            VStack(spacing: 28) {
                StitchedTMark(bar: bar, stem: stem, barSeam: barSeam, stemSeam: stemSeam, seamColor: palette.background)
                VStack(spacing: 8) {
                    Text(verbatim: "TallySeam")
                        .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                        .opacity(title)
                        .offset(y: CGFloat(1 - title) * timeline.rise)
                    Text(Self.tagline)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .opacity(taglineShown)
                        .offset(y: CGFloat(1 - taglineShown) * timeline.rise)
                }
                .foregroundStyle(.white)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
            .padding(.horizontal, 32)
            .opacity(fade)
        }
        .environment(\.colorScheme, palette.colorScheme)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSkip)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "TallySeam. \(Self.tagline)"))
        .accessibilityIdentifier("launch.splash")
        .task { await play() }
    }

    private func play() async {
        let t = timeline
        run(t.fadeIn, Self.reveal) { fade = 1 }
        run(t.bar, Self.draw) { bar = 1 }
        run(t.stem, Self.draw) { stem = 1 }
        run(t.barSeam, Self.draw) { barSeam = 1 }
        run(t.stemSeam, Self.draw) { stemSeam = 1 }
        run(t.title, Self.reveal) { title = 1 }
        run(t.tagline, Self.reveal) { taglineShown = 1 }
        try? await Task.sleep(for: .seconds(t.revealEnd + t.hold))
        guard !Task.isCancelled else { return }
        onRevealFinished()
    }

    private func run(_ step: LaunchStep, _ curve: (Double) -> Animation, _ change: () -> Void) {
        if step.duration <= 0 {
            change()
        } else {
            withAnimation(curve(step.duration).delay(step.delay), change)
        }
    }

    /// Strokes: a soft start and a long, gentle finish.
    private nonisolated static func draw(_ duration: Double) -> Animation {
        .timingCurve(0.6, 0, 0.2, 1, duration: duration)
    }

    /// Fades and rises: quick to start, slow to settle.
    private nonisolated static func reveal(_ duration: Double) -> Animation {
        .timingCurve(0.2, 0.7, 0.2, 1, duration: duration)
    }
}

/// The launch animation's decisions, kept apart from the views so they can be tested.
enum LaunchSplashRules {
    /// A store that took longer than this to open has already kept the user on the launch screen.
    static let slowStartThreshold: Duration = .milliseconds(300)

    /// Plays on the one cold launch of the process, and only when the data opened.
    static func plays(claimed: Bool, opened: Bool) -> Bool { claimed && opened }

    /// After a slow start, or with Reduce Motion, the finished logo is shown at once instead of being drawn.
    static func timeline(reduceMotion: Bool, slowStart: Bool) -> LaunchTimeline {
        reduceMotion || slowStart ? .reducedMotion : .standard
    }

    static func isSlowStart(_ opening: Duration) -> Bool { opening > slowStartThreshold }

    /// Dissolves only once the reveal is complete and the app underneath has appeared.
    static func shouldDismiss(revealFinished: Bool, contentAppeared: Bool) -> Bool {
        revealFinished && contentAppeared
    }

    /// The automatic Face ID prompt waits until the animation has gone, so its privacy cover never cuts into it.
    /// The app stays locked, with the lock screen underneath, the whole time.
    static func mayPromptForUnlock(launchAnimationVisible: Bool, isLocked: Bool) -> Bool {
        !launchAnimationVisible && isLocked
    }
}

private struct LaunchAnimationVisibleKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while the launch animation covers the app.
    var launchAnimationVisible: Bool {
        get { self[LaunchAnimationVisibleKey.self] }
        set { self[LaunchAnimationVisibleKey.self] = newValue }
    }
}

/// Shows `content` at once and, while `isPresented`, the launch animation above it. The animation is
/// dissolved away once the reveal is complete and the content has appeared.
///
/// The data store is opened in `TallySeamApp.init`, before the first frame, so a slow start happens on the
/// static launch screen (the same brand colour). After a slow start the finished logo is shown straight away
/// instead of being drawn, so nobody who has already waited watches the drawing. The animation never adds a
/// wait of its own beyond its own length, and a tap skips it.
struct LaunchSplashHost<Content: View>: View {
    @Binding var isPresented: Bool
    private let slowStart: Bool
    private let content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var contentAppeared = false
    @State private var revealFinished = false
    /// Set as the dissolve starts: the fading splash no longer takes taps, so a tap on the screen underneath
    /// (such as "Get started") is never swallowed while the splash fades out.
    @State private var isDismissing = false

    init(isPresented: Binding<Bool>, slowStart: Bool = false, @ViewBuilder content: () -> Content) {
        _isPresented = isPresented
        self.slowStart = slowStart
        self.content = content()
    }

    var body: some View {
        ZStack {
            content
                .environment(\.launchAnimationVisible, isPresented)
                // Hidden from VoiceOver while covered, so nothing underneath can be reached by accident.
                .accessibilityHidden(isPresented)
                .onAppear { contentAppeared = true }
            if isPresented {
                LaunchSplashView(timeline: timeline,
                                 onRevealFinished: { revealFinished = true },
                                 onSkip: { if contentAppeared { dismiss() } })
                    .allowsHitTesting(!isDismissing)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .onChange(of: LaunchSplashRules.shouldDismiss(revealFinished: revealFinished, contentAppeared: contentAppeared)) { _, ready in
            if ready { dismiss() }
        }
    }

    private var timeline: LaunchTimeline {
        LaunchSplashRules.timeline(reduceMotion: reduceMotion, slowStart: slowStart)
    }

    private func dismiss() {
        guard isPresented, !isDismissing else { return }
        isDismissing = true
        withAnimation(.easeInOut(duration: timeline.dissolve)) { isPresented = false }
    }
}

#Preview("Launch animation") {
    LaunchSplashView(timeline: .standard, onRevealFinished: {}, onSkip: {})
}
