import SwiftUI

// Pictures of the widgets inside TallySeam. They use the very views of the widget extension (SharedUI), with the same state,
// so they can't promise something the widgets don't do. VoiceOver hears "Preview" first.

struct HomeScreenWidgetPreviews: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    let state: GlanceState
    let action: WidgetAction

    private var palette: WidgetPalette { WidgetPalette(isDark: scheme == .dark, isHighContrast: contrast == .increased) }

    var body: some View {
        let allowance = AllowanceFace(state)
        let rings = RingsFace(state)
        let today = ActionFace.today(state, at: .now, calendar: .current)
        let upcoming = ActionFace.upcoming(state)
        let inbox = ActionFace.inbox(state)
        let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        VStack(spacing: 12) {
            row {
                tile(allowance.spoken, "widgets.preview.allowance.small") { AllowanceGlanceView(face: allowance, layout: .small, palette: palette) }
                tile(rings.spoken, "widgets.preview.rings.small") { RingsGlanceView(face: rings, layout: .small, palette: palette) }
            }
            tile(allowance.spoken, "widgets.preview.allowance.medium") { AllowanceGlanceView(face: allowance, layout: .medium, palette: palette) }
            row {
                tile(today.spoken, "widgets.preview.today.small") { ActionGlanceView(face: today, layout: .small, palette: palette) }
                tile(upcoming.spoken, "widgets.preview.upcoming.small") { ActionGlanceView(face: upcoming, layout: .small, palette: palette) }
            }
            row {
                tile(inbox.spoken, "widgets.preview.inbox.small") { ActionGlanceView(face: inbox, layout: .small, palette: palette) }
                tile(action.title, "widgets.preview.action.small") { QuickActionsGlanceView(action: action, layout: .small, palette: palette) }
            }
            tile(WidgetAction.four.map(\.title).formatted(.list(type: .and)), "widgets.preview.actions.medium") {
                QuickActionsGlanceView(action: action, layout: .medium, palette: palette)
            }
            tile(allowance.spokenWithBudget, "widgets.preview.allowance.large", height: 354) { AllowanceGlanceView(face: allowance, layout: .large, palette: palette) }
        }
        // iOS stops enlarging the text of a widget at about this size too.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func tile<Content: View>(_ spoken: String, _ id: String, height: CGFloat = 158, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(palette.background, in: .tally(Radius.widget))
            .overlay { RoundedRectangle.tally(Radius.widget).strokeBorder(Theme.divider, lineWidth: 1).accessibilityHidden(true) }
            .previewed(spoken, id)
    }
}

/// A small example of a level, for the list to choose from: a made-up widget, never the person's own figures.
struct PrivacyLevelExample: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    let level: WidgetPrivacyLevel

    private static let side: CGFloat = 150, scale: CGFloat = 0.6

    var body: some View {
        let palette = WidgetPalette(isDark: scheme == .dark, isHighContrast: contrast == .increased)
        let state = GlanceState.ready(.example(of: level))
        Group {
            switch level {
            case .maximum: QuickActionsGlanceView(action: .standard, layout: .small, palette: palette)
            case .progress: RingsGlanceView(face: RingsFace(state), layout: .small, palette: palette)
            case .status, .amounts: AllowanceGlanceView(face: AllowanceFace(state), layout: .small, palette: palette)
            }
        }
        .padding(14)
        .frame(width: Self.side, height: Self.side)
        .background(palette.background, in: .tally(Radius.widget))
        .overlay { RoundedRectangle.tally(Radius.widget).strokeBorder(Theme.divider, lineWidth: 2) }
        .dynamicTypeSize(.large)
        .scaleEffect(Self.scale)
        .frame(width: Self.side * Self.scale, height: Self.side * Self.scale)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct LockScreenWidgetPreviews: View {
    let state: GlanceState
    let action: WidgetAction
    private let palette = WidgetPalette(isDark: true, isFullColor: false)

    var body: some View {
        let allowance = AllowanceFace(state)
        let rings = RingsFace(state)
        VStack(spacing: 14) {
            AllowanceGlanceView(face: allowance, layout: .inline, palette: palette)
                .font(.subheadline.weight(.semibold))
                .previewed(allowance.spoken, "widgets.preview.allowance.inline")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    actionRectangle
                    actionCircle
                    ringsCircle(rings)
                }
                VStack(spacing: 12) {
                    actionRectangle
                    HStack(spacing: 12) {
                        actionCircle
                        ringsCircle(rings)
                    }
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { rectangles(allowance, rings) }
                VStack(spacing: 12) { rectangles(allowance, rings) }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(Theme.heroGradient, in: .tally(Radius.widget))
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var actionRectangle: some View {
        LockScreenActionView(action: action, layout: .rectangular, palette: palette)
            .frame(width: 160, height: 72)
            .previewed(action.sentence, "widgets.preview.action.rectangular")
    }

    private var actionCircle: some View {
        LockScreenActionView(action: action, layout: .circular, palette: palette)
            .frame(width: 66, height: 66)
            .clipShape(Circle())
            .previewed(action.sentence, "widgets.preview.action.circular")
    }

    @ViewBuilder
    private func rectangles(_ allowance: AllowanceFace, _ rings: RingsFace) -> some View {
        AllowanceGlanceView(face: allowance, layout: .rectangular, palette: palette)
            .frame(width: 150, height: 72)
            .previewed(allowance.spoken, "widgets.preview.allowance.rectangular")
        RingsGlanceView(face: rings, layout: .rectangular, palette: palette)
            .frame(width: 150, height: 72)
            .previewed(rings.spoken, "widgets.preview.rings.rectangular")
    }

    private func ringsCircle(_ face: RingsFace) -> some View {
        RingsGlanceView(face: face, layout: .circular, palette: palette)
            .frame(width: 66, height: 66)
            .clipShape(Circle())
            .previewed(face.spoken, "widgets.preview.rings.circular")
    }
}

/// The six Control Center buttons, as they look there.
struct ControlCenterPreview: View {
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], spacing: 14) {
            ForEach(TallySeamScreen.controls, id: \.self) { button in
                VStack(spacing: 6) {
                    Image(systemName: button.symbol).font(.title2)
                        .frame(width: 58, height: 58)
                        .background(.white.opacity(0.16), in: Circle())
                    Text(button.title).font(.caption).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(18)
        .background(Theme.heroGradient, in: .tally(Radius.widget))
        .foregroundStyle(.white)
        // A picture, like the previews above. Control Center doesn't enlarge its names either.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .previewed("Control Center buttons: \(TallySeamScreen.controls.map(\.title).formatted(.list(type: .and)))", "widgets.preview.controls")
    }
}

private extension View {
    func previewed(_ spoken: String, _ id: String) -> some View {
        // The buttons of a widget are links. In a picture of one they do nothing.
        allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Preview. \(spoken)")
            .accessibilityIdentifier(id)
    }
}
