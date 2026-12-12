import SwiftUI
import WatchKit

// Momentum Phase 16: TallySeam on Apple Watch. Today's allowance status, Tally Rings and the inbox count from the
// iPhone's privacy-filtered glance, and Quick Capture, which sends a note of a payment to the iPhone's Financial
// Inbox for the user to finish there. Nothing on the watch records a transaction.

@main
struct TallySeamWatchApp: App {
    @State private var model = WatchSessionModel.shared

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(model)
                .task { model.start() }
        }
    }
}

struct WatchRootView: View {
    var body: some View {
        NavigationStack {
            TabView {
                WatchTodayView()
                WatchCaptureView()
            }
            .tabViewStyle(.verticalPage)
        }
        .tint(WidgetStyle.brand)
    }
}

// MARK: Today

struct WatchTodayView: View {
    @Environment(WatchSessionModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let glance = model.glance {
                    if glance.appLockOn {
                        Label("TallySeam is locked", systemImage: "lock.fill").font(.headline)
                        Text("Your iPhone's app lock is on, so your watch shows nothing else. Open TallySeam on your iPhone.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        let stale = !glance.day.isEmpty && glance.isStale(today: TallyGlance.dayString(for: .now, calendar: .current))
                        WatchAllowanceCard(glance: glance, isStale: stale)
                        if !glance.rings.isEmpty { WatchRingsCard(rings: glance.rings) }
                        if let count = glance.inboxCount { WatchInboxCard(count: count) }
                        if stale {
                            Text("From an earlier day. Open TallySeam on your iPhone to update.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                } else {
                    Label("Today", systemImage: "iphone").font(.headline)
                    Text("Open TallySeam on your iPhone to see today's allowance, rings and inbox here.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Today")
        .containerBackground(WidgetStyle.brand.gradient.opacity(0.35), for: .tabView)
    }
}

struct WatchAllowanceCard: View {
    let glance: TallyGlance
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Daily Allowance").font(.caption2).foregroundStyle(.secondary)
            if let a = glance.allowance {
                if let left = a.leftTodayMinorUnits, !isStale {
                    Text(WidgetStyle.money(magnitude: left.magnitude, a.currencyCode))
                        .font(.title3.weight(.semibold)).monospacedDigit().privacySensitive()
                        .foregroundStyle(color(a.status))
                }
                Text(headline(a)).font(.footnote)
                Text(a.daysLeft == 1 ? "Last day of the month" : "\(a.daysLeft) days left").font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("Set an overall monthly budget on your iPhone to see it here.").font(.footnote)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func headline(_ a: TallyGlance.Allowance) -> String {
        switch a.status {
        case "overToday": a.leftTodayMinorUnits == nil ? "Over today's allowance" : "over today's allowance"
        case "budgetUsedUp": "Budget used up"
        default: a.leftTodayMinorUnits == nil ? "On track today" : "left to spend today"
        }
    }

    private func color(_ status: String) -> Color {
        switch status {
        case "overToday": WidgetStyle.warning
        case "budgetUsedUp": WidgetStyle.expense
        default: WidgetStyle.income
        }
    }
}

struct WatchRingsCard: View {
    let rings: [TallyGlance.Ring]

    var body: some View {
        HStack(spacing: 10) {
            NestedRings(rings: rings, lineWidth: 5).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 1) {
                ForEach(rings) { ring in
                    Text("\(ring.title): \(count(ring))").font(.caption2).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tally Rings. " + rings.map { "\($0.title), \(count($0))" }.joined(separator: "; "))
    }

    private func count(_ ring: TallyGlance.Ring) -> String {
        guard let completed = ring.completed, let total = ring.total else { return "not started" }
        return ring.isComplete ? "done" : "\(completed) of \(total)"
    }
}

struct WatchInboxCard: View {
    let count: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(count == 0 ? "Inbox clear" : (count == 1 ? "1 entry to finish" : "\(count) entries to finish"),
                  systemImage: count == 0 ? "tray" : "tray.full")
                .font(.footnote.weight(.semibold))
            if count > 0 {
                Text("Finish them in TallySeam on your iPhone.").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Quick Capture

struct WatchCaptureView: View {
    @Environment(WatchSessionModel.self) private var model
    @State private var entry = WatchAmountEntry()
    @State private var isIncome = false
    @State private var note = ""
    @State private var result: SendResult?

    enum SendResult: Identifiable {
        case sent, failed
        var id: Self { self }
    }

    /// The allowance currency when the iPhone sent one, else this watch's region currency, else US dollars.
    private var currencyCode: String {
        if let code = model.glance?.allowance?.currencyCode { return code }
        let local = Locale.current.currency?.identifier.uppercased() ?? ""
        return local.count == 3 && local.allSatisfy({ $0.isASCII && $0.isLetter }) ? local : "USD"
    }

    private var canSend: Bool {
        !entry.amountText.isEmpty || !WatchCaptureRules.clean(note).isEmpty
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    typeButton("Expense", income: false)
                    typeButton("Income", income: true)
                }
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(entry.text.isEmpty ? "0" : entry.text).font(.title2.weight(.semibold)).monospacedDigit()
                    Text(currencyCode).font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                keypad
                TextField("What for? Speak or scribble", text: $note)
                    .accessibilityLabel("What it was for")
                Button {
                    send()
                } label: {
                    Label("Send to iPhone", systemImage: "iphone.and.arrow.forward")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSend)
                Text("It waits in your iPhone's Financial Inbox until you finish it there.")
                    .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if model.waitingToSend > 0 {
                    Text(model.waitingToSend == 1 ? "1 waiting to reach your iPhone" : "\(model.waitingToSend) waiting to reach your iPhone")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Quick Capture")
        .sheet(item: $result) { r in
            VStack(spacing: 8) {
                Image(systemName: r == .sent ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.largeTitle).foregroundStyle(r == .sent ? WidgetStyle.income : WidgetStyle.warning)
                    .accessibilityHidden(true)
                Text(r == .sent ? "Sent to your iPhone" : "Couldn't send").font(.headline)
                Text(r == .sent ? "Finish it in TallySeam's Financial Inbox." : "Open TallySeam on your iPhone once, then try again.")
                    .font(.footnote).multilineTextAlignment(.center)
            }
        }
    }

    private func typeButton(_ title: String, income: Bool) -> some View {
        Button(title) { isIncome = income }
            .font(.caption.weight(isIncome == income ? .bold : .regular))
            .buttonStyle(.bordered)
            .tint(isIncome == income ? WidgetStyle.brand : .gray)
            .accessibilityAddTraits(isIncome == income ? .isSelected : [])
    }

    private var keypad: some View {
        let keys: [Character] = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "⌫"]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
            ForEach(keys, id: \.self) { key in
                Button {
                    if key == "⌫" { entry.deleteLast() } else { entry.type(key) }
                } label: {
                    Text(String(key)).font(.body.monospacedDigit()).frame(maxWidth: .infinity, minHeight: 26)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel(key == "⌫" ? "Delete" : (key == "." ? "Point" : String(key)))
            }
        }
    }

    private func send() {
        let capture = WatchCapture(createdAt: .now, isIncome: isIncome, amountText: entry.amountText, currencyCode: currencyCode,
                                   note: String(WatchCaptureRules.clean(note).prefix(WatchCapture.maximumNoteLength)))
        if model.send(capture) {
            WKInterfaceDevice.current().play(.success)
            entry.clear()
            note = ""
            isIncome = false
            result = .sent
        } else {
            WKInterfaceDevice.current().play(.failure)
            result = .failed
        }
    }
}
