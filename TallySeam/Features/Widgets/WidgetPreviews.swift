import SwiftUI

// Pictures of the widgets inside TallySeam. They use the very views of the widget extension (SharedUI), with the same state,
// so they can't promise something the widgets don't do. VoiceOver hears "Preview" first.

struct HomeScreenWidgetPreviews: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    let state: GlanceState

    private var palette: WidgetPalette { WidgetPalette(isDark: scheme == .dark, isHighContrast: contrast == .increased) }

    var body: some View {
        let allowance = AllowanceFace(state)
        let rings = RingsFace(state)
        let row = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
        VStack(spacing: 12) {
            row {
                tile(allowance.spoken, "widgets.preview.allowance.small", height: 158) { AllowanceGlanceView(face: allowance, layout: .small, palette: palette) }
                tile(rings.spoken, "widgets.preview.rings.small", height: 158) { RingsGlanceView(face: rings, layout: .small, palette: palette) }
            }
            tile(allowance.spoken, "widgets.preview.allowance.medium", height: 158) { AllowanceGlanceView(face: allowance, layout: .medium, palette: palette) }
        }
        // iOS stops enlarging the text of a widget at about this size too.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func tile<Content: View>(_ spoken: String, _ id: String, height: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(palette.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.divider, lineWidth: 1).accessibilityHidden(true) }
            .previewed(spoken, id)
    }
}

struct LockScreenWidgetPreviews: View {
    let state: GlanceState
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
                    allowanceRectangle(allowance)
                    allowanceCircle(allowance)
                    ringsCircle(rings)
                }
                VStack(spacing: 12) {
                    allowanceRectangle(allowance)
                    HStack(spacing: 12) {
                        allowanceCircle(allowance)
                        ringsCircle(rings)
                    }
                }
            }
            RingsGlanceView(face: rings, layout: .rectangular, palette: palette)
                .frame(width: 160, height: 72)
                .previewed(rings.spoken, "widgets.preview.rings.rectangular")
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func allowanceRectangle(_ face: AllowanceFace) -> some View {
        AllowanceGlanceView(face: face, layout: .rectangular, palette: palette)
            .frame(width: 160, height: 72)
            .previewed(face.spoken, "widgets.preview.allowance.rectangular")
    }

    private func allowanceCircle(_ face: AllowanceFace) -> some View {
        AllowanceGlanceView(face: face, layout: .circular, palette: palette)
            .frame(width: 66, height: 66)
            .clipShape(Circle())
            .previewed(face.spoken, "widgets.preview.allowance.circular")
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
        .background(Theme.heroGradient, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .foregroundStyle(.white)
        // A picture, like the previews above. Control Center doesn't enlarge its names either.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .previewed("Control Center buttons: \(TallySeamScreen.controls.map(\.title).formatted(.list(type: .and)))", "widgets.preview.controls")
    }
}

private extension View {
    func previewed(_ spoken: String, _ id: String) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel("Preview. \(spoken)")
            .accessibilityIdentifier(id)
    }
}
