#if DEBUG
import SwiftUI
import WidgetKit

/// Debug builds only: the complications' own views (SharedUI), in the shapes a watch face gives them, on one screen. A
/// watch face can't be set from a script, so this is what the picture of the complications shows. In a corner the watch
/// bends the text along the edge; outside a face it's written underneath.
struct WatchComplicationsDemo: View {
    init() {}

    private var state: GlanceState { WatchDemo.requested == .complicationsPrivate ? .actionsOnly : .ready(WatchDemo.sample) }

    var body: some View {
        let allowance = AllowanceFace(state)
        let rings = RingsFace(state)
        let today = ActionFace.today(state, at: .now, calendar: .current)
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                AllowanceGlanceView(face: allowance, layout: .rectangular, palette: .watch).shape(height: 64)
                RingsGlanceView(face: rings, layout: .rectangular, palette: .watch).shape(height: 64)
                ActionGlanceView(face: today, layout: .rectangular, palette: .watch).shape(height: 64)
                LockScreenActionView(action: .addExpense, layout: .rectangular, palette: .watch).shape(height: 64)
                HStack {
                    LockScreenActionView(action: .addExpense, layout: .circular, palette: .watch).frame(width: 46, height: 46).clipShape(Circle())
                    LockScreenActionView(action: .addIncome, layout: .circular, palette: .watch).frame(width: 46, height: 46).clipShape(Circle())
                    ActionGlanceView(face: today, layout: .circular, palette: .watch).frame(width: 46, height: 46).clipShape(Circle())
                }
                .frame(maxWidth: .infinity)
                HStack {
                    AllowanceGlanceView(face: allowance, layout: .circular, palette: .watch).frame(width: 46, height: 46).clipShape(Circle())
                    RingsGlanceView(face: rings, layout: .circular, palette: .watch).frame(width: 46, height: 46).clipShape(Circle())
                    corner(AllowanceGlanceView(face: allowance, layout: .corner, palette: .watch))
                    corner(RingsGlanceView(face: rings, layout: .corner, palette: .watch))
                }
                .frame(maxWidth: .infinity)
                AllowanceGlanceView(face: allowance, layout: .inline, palette: .watch).font(.caption2)
                Text(rings.short).font(.caption2)
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle("Complications")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func corner(_ view: some View) -> some View { view.frame(width: 30, height: 30) }
}

private extension View {
    func shape(height: CGFloat) -> some View {
        padding(8).frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .background(WatchTheme.surface, in: WatchTheme.shape)
    }
}
#endif
