import SwiftUI

/// The top of Home: the month or the year shown, the one before and after it, Month or Year, and the way back to
/// today's. The way back takes its place beside the choice, so nothing below moves when it appears.
struct DashboardPeriodSelector: View {
    let text: DashboardPeriodText
    let choose: (DashboardPeriod) -> Void
    let move: (Int) -> Void
    let showCurrent: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(spacing: Space.xs) {
            PeriodStepper(title: text.title, previousLabel: text.previous, nextLabel: text.next, titleIdentifier: "home.period.title", move: move)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: Space.xs) { choice; wayBack }
            } else {
                HStack(spacing: Space.s) { choice; wayBack }
            }
        }
        .hero()
    }

    /// Month or Year: the chosen one is a cream key on the green panel.
    private var choice: some View {
        PanelSegmentedControl(label: "Period shown on Home", selection: text.period, options: [
            .init(value: .month, title: "Month", hint: "Shows one month at a time.", identifier: "home.period.month"),
            .init(value: .year, title: "Year", hint: "Shows the whole year together.", identifier: "home.period.year")
        ], choose: choose)
    }

    @ViewBuilder
    private var wayBack: some View {
        if !text.isCurrent {
            Button(action: showCurrent) {
                Label(text.back, systemImage: "arrow.uturn.backward")
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(minWidth: Theme.minTapTarget, minHeight: Theme.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: false)
            .transition(.opacity)
            .accessibilityLabel(text.period == .month ? "Back to this month" : "Back to this year")
            .accessibilityIdentifier("home.period.current")
        }
    }
}
