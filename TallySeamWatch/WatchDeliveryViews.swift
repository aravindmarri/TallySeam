import SwiftUI

// What became of the payments sent from this watch. Everything here comes from what the iPhone answered
// (Shared/WatchOutbox.swift): handed over is never called delivered.

/// The screen after Send. It follows the payment until the iPhone has it.
struct WatchDeliveryView: View {
    @Environment(WatchSessionModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    let id: UUID
    @Binding var path: [WatchRoute]

    init(id: UUID, path: Binding<[WatchRoute]>) {
        self.id = id
        _path = path
    }

    var body: some View {
        Group {
            if let item = model.outbox[id] {
                WatchDeliveryStatus(item: item) { buttons }
            } else {
                VStack(spacing: 8) {
                    Text("This payment is no longer on your watch.").font(.footnote).foregroundStyle(WatchTheme.secondary)
                        .multilineTextAlignment(.center)
                    buttons
                }
            }
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Quick Capture")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Done, and beside it Try Again when that can help. One under the other at the accessibility text sizes.
    private var buttons: some View {
        TimelineView(.periodic(from: .now, by: 5)) { moment in
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
            layout {
                if model.outbox[id]?.offersRetry(now: moment.date) == true {
                    Button("Try Again") { model.deliver(retryingNow: true) }
                        .buttonStyle(WatchActionStyle())
                        .accessibilityHint("Sends it once more. It never becomes two entries.")
                        .accessibilityIdentifier("delivery.retry")
                }
                Button("Done") { path = [] }
                    .buttonStyle(WatchActionStyle(isPrimary: true))
                    .accessibilityIdentifier("delivery.done")
            }
            // Side by side, "Try Again" has to stay on one line on the smallest watch.
            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
            .minimumScaleFactor(0.8)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// What became of a payment, and the buttons under it. The ring gets smaller, then goes, before the screen has to scroll:
/// the words say the same. The buttons scroll with the words, so they never cover them.
struct WatchDeliveryStatus<Buttons: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let item: WatchOutboxItem
    @ViewBuilder let buttons: Buttons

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
        ViewThatFits(in: .vertical) {
            page(words, ring: 56)
            page(words, ring: 36)
            page(words, ring: nil)
            ScrollView { page(words, ring: nil).padding(.bottom, 8) }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: item.state)
        // The words, not only the state: a try that failed leaves the state as it was, and brings Try Again.
        .onChange(of: words) { _, now in
            AccessibilityNotification.Announcement("\(now.title). \(now.detail)").post()
        }
    }

    private func page(_ words: WatchDeliveryWords, ring size: CGFloat?) -> some View {
        VStack(spacing: 8) {
            status(words, ring: size)
            buttons
        }
    }

    private func status(_ words: WatchDeliveryWords, ring size: CGFloat?) -> some View {
        VStack(spacing: 4) {
            if let size { ring(words, size: size) }
            Text(words.title).font(.headline).foregroundStyle(WatchTheme.text)
            Text(words.detail).font(.footnote).foregroundStyle(WatchTheme.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("delivery.status")
    }

    private func ring(_ words: WatchDeliveryWords, size: CGFloat) -> some View {
        let lineWidth: CGFloat = size < 50 ? 4 : 5
        return ZStack {
            Circle().stroke(tint.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: isDone ? 1 : (item.state == .sent ? 0.66 : 0.25))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: isDone ? "checkmark" : words.symbol)
                .font(size < 50 ? .footnote.weight(.bold) : .title3.weight(.bold)).foregroundStyle(tint)
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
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
                    .listRowBackground(WatchTheme.shape.fill(WatchTheme.surface))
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
                // "Waiting for your iPhone" needs two lines on every watch.
                .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            Text(item.capture.createdAt, format: .dateTime.weekday(.abbreviated).hour().minute())
                .font(.caption2).foregroundStyle(WatchTheme.secondary)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "Remove") { removing = item }
    }
}
