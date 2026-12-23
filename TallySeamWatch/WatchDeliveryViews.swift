import SwiftUI

// What became of the payments sent from this watch. Everything here comes from what the iPhone answered
// (Shared/WatchOutbox.swift): handed over is never called delivered.

/// The screen after Send. It follows the payment until the iPhone has it.
struct WatchDeliveryView: View {
    @Environment(WatchSessionModel.self) private var model
    let id: UUID
    @Binding var path: [WatchRoute]

    init(id: UUID, path: Binding<[WatchRoute]>) {
        self.id = id
        _path = path
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if let item = model.outbox[id] {
                    WatchDeliveryStatus(item: item)
                    TimelineView(.periodic(from: .now, by: 5)) { moment in
                        if item.offersRetry(now: moment.date) {
                            Button("Try Again") { model.deliver(retryingNow: true) }
                                .buttonStyle(WatchActionStyle())
                                .accessibilityHint("Sends it once more. It never becomes two entries.")
                                .accessibilityIdentifier("delivery.retry")
                        }
                    }
                } else {
                    Text("This payment is no longer on your watch.").font(.footnote).foregroundStyle(WatchTheme.secondary)
                }
                Button("Done") { path = [] }
                    .buttonStyle(WatchActionStyle(isPrimary: true))
                    .accessibilityIdentifier("delivery.done")
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 8)
        }
        .navigationTitle("Quick Capture")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct WatchDeliveryStatus: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: WatchOutboxItem

    private var isDone: Bool { item.state == .inInbox || item.state == .received }

    private var tint: Color {
        switch item.state {
        case .inInbox, .received: WatchTheme.income
        case .refused: WatchTheme.expense
        case .waiting, .sent: item.lastTryFailed ? WatchTheme.warning : WatchTheme.brand
        }
    }

    var body: some View {
        let words = WatchDeliveryWords(item)
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(tint.opacity(0.25), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: isDone ? 1 : (item.state == .sent ? 0.66 : 0.25))
                    .stroke(tint, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: isDone ? "checkmark" : words.symbol).font(.title3.weight(.bold)).foregroundStyle(tint)
            }
            .frame(width: 56, height: 56)
            .padding(.top, 4)
            .accessibilityHidden(true)
            Text(words.title).font(.headline).foregroundStyle(WatchTheme.text)
            Text(words.detail).font(.footnote).foregroundStyle(WatchTheme.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: item.state)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("delivery.status")
        // The words, not only the state: a try that failed leaves the state as it was, and brings Try Again.
        .onChange(of: words) { _, now in
            AccessibilityNotification.Announcement("\(now.title). \(now.detail)").post()
        }
    }
}

/// Every payment that isn't settled yet, and for a while the ones that are.
struct WatchOutboxView: View {
    @Environment(WatchSessionModel.self) private var model
    @State private var removing: WatchOutboxItem?

    init() {}

    var body: some View {
        List {
            if !model.outbox.unsettled.isEmpty {
                Button { model.deliver(retryingNow: true) } label: { Label("Send Again", systemImage: "arrow.clockwise") }
                    .buttonStyle(WatchActionStyle())
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .accessibilityHint("Sends what your iPhone hasn't confirmed. Nothing becomes two entries.")
                    .accessibilityIdentifier("outbox.retry")
            }
            ForEach(model.outbox.items) { item in
                row(item)
                    .listRowBackground(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(WatchTheme.surface))
                    .swipeActions {
                        Button(role: .destructive) { removing = item } label: { Label("Remove", systemImage: "trash") }
                    }
            }
            if model.outbox.items.isEmpty {
                Text("Nothing is waiting.").foregroundStyle(WatchTheme.secondary).listRowBackground(Color.clear)
            }
        }
        .navigationTitle("Sent")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Remove from Your Watch?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { item in
            Button("Remove", role: .destructive) { model.remove(item.id) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text(item.state == .waiting ? "It hasn't reached your iPhone, as far as your watch knows. You would have to enter it there."
                 : "What your iPhone already has stays there.")
        }
    }

    private func row(_ item: WatchOutboxItem) -> some View {
        let words = WatchDeliveryWords(item)
        return VStack(alignment: .leading, spacing: 2) {
            Text(WatchDeliveryWords.name(of: item.capture, glance: model.glance))
                .font(.footnote.weight(.semibold)).foregroundStyle(WatchTheme.text).lineLimit(2).privacySensitive()
            Label(words.title, systemImage: words.symbol).font(.caption2)
                .foregroundStyle(item.state == .refused || item.lastTryFailed ? WatchTheme.warning : WatchTheme.brand)
            Text(item.capture.createdAt, format: .dateTime.weekday(.abbreviated).hour().minute())
                .font(.caption2).foregroundStyle(WatchTheme.secondary)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Remove") { removing = item }
    }
}
