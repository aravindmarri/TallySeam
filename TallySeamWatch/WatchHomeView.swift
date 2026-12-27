import SwiftUI

/// The first screen: today's allowance or today's review, the two ways to note a payment, Tally Rings and what waits in the
/// inbox, each only as far as the watch's own privacy level allows. With actions only, noting a payment is what is left, and
/// it always works.
struct WatchHomeView: View {
    @Environment(WatchSessionModel.self) private var model

    init() {}

    var body: some View {
        // The day changes while the app is open too.
        TimelineView(.everyMinute) { moment in
            let home = WatchHome.current(model.glance, today: TallyGlance.dayString(for: moment.date, calendar: .current))
            ScrollView {
                VStack(spacing: 8) {
                    if !model.isPhoneAppInstalled {
                        WatchMessageCard(symbol: "iphone", title: "Install TallySeam on your iPhone",
                                         text: "Your watch shows what your iPhone sends it. Payments you note here wait until then.")
                    } else {
                        top(home, at: moment.date)
                    }
                    WatchCaptureButtons()
                    if let summary = WatchDeliveryWords.summary(model.outbox) {
                        NavigationLink(value: WatchRoute.outbox) { WatchRow(symbol: "clock.arrow.circlepath", text: summary, tint: WatchTheme.warning) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("home.outbox")
                    }
                    if case .today(let glance) = home, model.isPhoneAppInstalled {
                        // Above it already when there is no allowance to show.
                        if glance.review != nil, glance.showsStatus { WatchTodayCard(glance: glance, date: moment.date, isHero: false) }
                        WatchRingsCard(rings: glance.rings)
                        if let count = glance.inboxCount { WatchInboxCard(count: count) }
                    }
                    if WatchDeliveryWords.summary(model.outbox) == nil, !model.outbox.items.isEmpty {
                        NavigationLink(value: WatchRoute.outbox) { WatchRow(symbol: "checkmark.circle", text: "Recently sent", tint: WatchTheme.income) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)
                .padding(.bottom, 8)
            }
        }
        .navigationTitle("Today")
    }

    @ViewBuilder
    private func top(_ home: WatchHome, at date: Date) -> some View {
        switch home {
        case .empty:
            WatchMessageCard(symbol: "iphone.gen3", title: "Nothing here yet",
                             text: "Open TallySeam on your iPhone to see today's allowance, rings and inbox. Sharing is in Settings, under Apple Watch.")
        case .actionsOnly:
            WatchMessageCard(symbol: "square.and.pencil", title: "Note a payment",
                             text: "It waits in your iPhone's Financial Inbox until you finish it there.")
        case .outOfDate:
            WatchMessageCard(symbol: "arrow.clockwise", title: "From an earlier day", text: "Open TallySeam on your iPhone to update.")
        case .today(let glance):
            if glance.showsStatus { WatchAllowanceCard(glance: glance) } else { WatchTodayCard(glance: glance, date: date, isHero: true) }
        }
    }
}

/// Today's review, a review that is ready, or how the day stands. Counts and states only.
struct WatchTodayCard: View {
    let glance: TallyGlance
    let date: Date
    let isHero: Bool

    var body: some View {
        let face = ActionFace.today(.ready(glance), at: date, calendar: .current)
        // What the cards around it say already.
        let lines = face.lines.filter { $0.symbol == "flame.fill" }
        VStack(alignment: .leading, spacing: 3) {
            Text(face.title).font(.caption2.weight(.semibold)).foregroundStyle(WatchTheme.brand)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: face.stateSymbol).foregroundStyle(face.tone == .good ? WatchTheme.income : (face.tone == .attention ? WatchTheme.warning : WatchTheme.brand))
                Text(face.headline).foregroundStyle(WatchTheme.text).fixedSize(horizontal: false, vertical: true)
            }
            .font(isHero ? .headline : .footnote.weight(.semibold))
            ForEach(lines) { Text($0.text).font(.caption2).foregroundStyle(WatchTheme.secondary).fixedSize(horizontal: false, vertical: true) }
            Text("Review it on your iPhone.").font(.caption2).foregroundStyle(WatchTheme.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .watchCard(isHero: isHero)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.today")
    }
}

/// Today's allowance: the amount when amounts are shown, and always the state in words.
struct WatchAllowanceCard: View {
    @Environment(\.isLuminanceReduced) private var isDimmed
    let glance: TallyGlance

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Daily Allowance").font(.caption2.weight(.semibold)).foregroundStyle(WatchTheme.brand)
            if let allowance = glance.allowance {
                let words = WatchAllowanceWords(allowance)
                if let amount = words.amount {
                    // Never left on the wrist for others to read.
                    Text(isDimmed ? "Raise to see" : amount)
                        .font(isDimmed ? .headline : .system(.title2, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(WatchTheme.text)
                        .privacySensitive()
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Image(systemName: words.symbol).foregroundStyle(WatchTheme.color(words.tone))
                    Text(words.headline).foregroundStyle(WatchTheme.text).fixedSize(horizontal: false, vertical: true)
                }
                .font(words.amount == nil ? .headline : .footnote.weight(.semibold))
                WatchSeam().padding(.vertical, 2)
                Text(words.detail).font(.caption2).foregroundStyle(WatchTheme.secondary)
            } else {
                let words = WatchNoAllowanceWords(glance)
                Text(words.headline).font(.headline).foregroundStyle(WatchTheme.text).fixedSize(horizontal: false, vertical: true)
                Text(words.detail).font(.caption2).foregroundStyle(WatchTheme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .watchCard(isHero: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityIdentifier("home.allowance")
    }

    private var spoken: String {
        guard let allowance = glance.allowance else { return WatchNoAllowanceWords(glance).spoken }
        return WatchAllowanceWords(allowance).spoken
    }
}

/// Add an expense or income. Side by side, one above the other when the text is large.
struct WatchCaptureButtons: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    init() {}

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
        layout {
            link("Expense", symbol: "minus", isIncome: false)
            link("Income", symbol: "plus", isIncome: true)
        }
    }

    private func link(_ title: String, symbol: String, isIncome: Bool) -> some View {
        NavigationLink(value: WatchRoute.amount(isIncome: isIncome)) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.body.weight(.bold)).foregroundStyle(isIncome ? WatchTheme.income : WatchTheme.expense)
                Text(title).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(minHeight: WatchTheme.minTap)
        }
        .buttonStyle(WatchActionStyle())
        .accessibilityLabel("Add \(title)")
        .accessibilityHint("Notes a payment for your iPhone's Financial Inbox")
        .accessibilityIdentifier(isIncome ? "home.addIncome" : "home.addExpense")
    }
}

struct WatchRingsCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let rings: [TallyGlance.Ring]

    var body: some View {
        if !rings.isEmpty {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                WatchRings(rings: rings).frame(width: 60, height: 60)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(rings.prefix(3)) { ring in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(ring.title).font(.caption2).foregroundStyle(WatchTheme.ring(ring.id))
                                .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.7)
                            Text(WatchRingWords.count(ring)).font(.caption.weight(.semibold)).foregroundStyle(WatchTheme.text)
                        }
                    }
                }
            }
            .watchCard()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(WatchRingWords.spoken(Array(rings.prefix(3))))
            .accessibilityIdentifier("home.rings")
        }
    }
}

struct WatchInboxCard: View {
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(count == 0 ? "All caught up" : (count == 1 ? "1 entry to finish" : "\(count) entries to finish"))
                    .foregroundStyle(WatchTheme.text)
            } icon: {
                Image(systemName: count == 0 ? "tray" : "tray.full").foregroundStyle(WatchTheme.brand)
            }
            .font(.footnote.weight(.semibold))
            if count > 0 {
                Text("In the Financial Inbox on your iPhone.").font(.caption2).foregroundStyle(WatchTheme.secondary)
            }
        }
        .watchCard()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.inbox")
    }
}

/// Why there's nothing to show, and what to do.
struct WatchMessageCard: View {
    let symbol: String
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).font(.title3).foregroundStyle(WatchTheme.brand).accessibilityHidden(true)
            Text(title).font(.headline).foregroundStyle(WatchTheme.text).fixedSize(horizontal: false, vertical: true)
            Text(text).font(.footnote).foregroundStyle(WatchTheme.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .watchCard(isHero: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home.message")
    }
}

struct WatchRow: View {
    let symbol: String
    let text: String
    let tint: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(tint).accessibilityHidden(true)
            Text(text).foregroundStyle(WatchTheme.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.caption2).foregroundStyle(WatchTheme.secondary).accessibilityHidden(true)
        }
        .font(.footnote.weight(.semibold))
        .frame(minHeight: 28)
        .watchCard()
        .contentShape(Rectangle())
    }
}
