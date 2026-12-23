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
        VStack(spacing: 8) {
            PeriodStepper(title: text.title, previousLabel: text.previous, nextLabel: text.next, titleIdentifier: "home.period.title", move: move)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 8) { choice; wayBack }
            } else {
                HStack(spacing: 12) { choice; wayBack }
            }
        }
        .hero()
    }

    /// Month or Year: the chosen one is a cream key on the green panel.
    private var choice: some View {
        HStack(spacing: 0) {
            option(.month, "Month")
            option(.year, "Year")
        }
        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Period shown on Home")
    }

    private func option(_ period: DashboardPeriod, _ name: String) -> some View {
        let isChosen = text.period == period
        return Button { if !isChosen { choose(period) } } label: {
            Text(name)
                .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
                .foregroundStyle(isChosen ? Theme.heroStart : Color.white)
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity, minHeight: Theme.minTapTarget)
                .background(isChosen ? Theme.cream : Color.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous).inset(by: 3))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? [.isSelected] : [])
        .accessibilityHint(period == .month ? "Shows one month at a time." : "Shows the whole year together.")
        .accessibilityIdentifier("home.period.\(period.rawValue)")
    }

    @ViewBuilder
    private var wayBack: some View {
        if !text.isCurrent {
            Button(action: showCurrent) {
                Label(text.back, systemImage: "arrow.uturn.backward")
                    .font(.subheadline.weight(.semibold)).lineLimit(1)
                    .minimumScaleFactor(0.6)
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
