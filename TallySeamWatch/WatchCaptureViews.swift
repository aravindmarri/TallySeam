import SwiftUI
import WatchKit

// Quick Capture: an amount, what it was for, send. What it becomes on the iPhone is an unfinished entry in the Financial
// Inbox, never a transaction.

/// The keypad fills the screen, so its keys are as large as the watch allows: about 35 points high on the smallest watch
/// that runs watchOS 10, 45 on the largest.
struct WatchAmountView: View {
    @Environment(WatchSessionModel.self) private var model
    let isIncome: Bool
    @Binding var path: [WatchRoute]
    @State private var entry: WatchAmountEntry?

    private static let spacing: CGFloat = 3
    private static let amountHeight: CGFloat = 26

    init(isIncome: Bool, path: Binding<[WatchRoute]>) {
        self.isIncome = isIncome
        _path = path
        #if DEBUG
        _entry = State(initialValue: WatchDemo.requested?.typed)
        #endif
    }

    private var current: WatchAmountEntry { entry ?? WatchAmountEntry(fractionDigits: CurrencyDecimals.count(for: model.currencyCode)) }

    var body: some View {
        GeometryReader { geo in
            let rowHeight = max(28, (geo.size.height - Self.amountHeight - 4 * Self.spacing) / 4)
            VStack(spacing: Self.spacing) {
                amount.frame(height: Self.amountHeight)
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: Self.spacing) {
                        ForEach(row, id: \.self) { key in keyButton(key) }
                    }
                    .frame(height: rowHeight)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .top)
        }
        .padding(.horizontal, 2)
        .ignoresSafeArea(edges: .bottom)
        .navigationTitle(isIncome ? "Income" : "Expense")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    path.append(.details(isIncome: isIncome, amountText: current.amountText))
                } label: {
                    // watchOS fills this button with the tint and would draw the arrow in the same colour.
                    Image(systemName: "arrow.forward").foregroundStyle(WatchTheme.onBrand).accessibilityLabel("Next")
                }
                .accessibilityHint("Say what it was for, then send")
                .accessibilityIdentifier("capture.next")
            }
        }
    }

    private var amount: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(current.text.isEmpty ? "0" : WatchCurrency.shown(current.text))
                .font(.system(.title3, design: .rounded).weight(.bold))
                .monospacedDigit()
                .foregroundStyle(current.text.isEmpty ? WatchTheme.secondary : WatchTheme.text)
                .privacySensitive()
            Text(model.currencyCode).font(.caption2.weight(.semibold)).foregroundStyle(isIncome ? WatchTheme.income : WatchTheme.expense)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        // The keys need the room; the amount is read out and shown again, larger, on the next screen.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Amount")
        .accessibilityValue(current.text.isEmpty ? "None" : "\(WatchCurrency.shown(current.text)) \(model.currencyCode)")
        .accessibilityIdentifier("capture.amount")
    }

    private var rows: [[String]] { [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], [".", "0", "delete"]] }

    private func keyButton(_ key: String) -> some View {
        Button {
            WKInterfaceDevice.current().play(.click)
            var next = current
            if key == "delete" { next.deleteLast() } else { next.type(Character(key)) }
            entry = next
        } label: {
            switch key {
            case "delete": Image(systemName: "delete.backward")
            case ".": Text(WatchCurrency.separator)
            default: Text(verbatim: key)
            }
        }
        .buttonStyle(WatchKeyStyle(corner: key == "." ? .leading : (key == "delete" ? .trailing : nil)))
        .disabled(key == "." && current.fractionDigits == 0)
        .accessibilityLabel(key == "delete" ? "Delete" : (key == "." ? "Decimal point" : key))
        .accessibilityIdentifier("key.\(key)")
    }
}

private struct WatchKeyStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    /// The two keys at the bottom follow the rounded corner of the screen.
    let corner: HorizontalEdge?

    func makeBody(configuration: Configuration) -> some View {
        let radius: CGFloat = 10
        let shape = UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: corner == .leading ? 26 : radius,
                                           bottomTrailingRadius: corner == .trailing ? 26 : radius, topTrailingRadius: radius, style: .continuous)
        configuration.label
            .font(.system(.title3, design: .rounded).weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .minimumScaleFactor(0.6)
            .foregroundStyle(WatchTheme.text.opacity(isEnabled ? 1 : 0.3))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(configuration.isPressed ? WatchTheme.keyPressed : WatchTheme.key, in: shape)
            .contentShape(Rectangle())
    }
}

/// How amounts are typed and read here. What is sent always has a plain point (`WatchCaptureRules.isAmountText`).
enum WatchCurrency {
    static var separator: String { Locale.current.decimalSeparator ?? "." }

    static func shown(_ text: String) -> String { text.replacingOccurrences(of: ".", with: separator) }
}

/// What it was for, by dictation, scribble or keyboard, and Send.
struct WatchDetailsView: View {
    @Environment(WatchSessionModel.self) private var model
    let isIncome: Bool
    let amountText: String
    @Binding var path: [WatchRoute]
    @State private var note: String
    @State private var problem: String?

    init(isIncome: Bool, amountText: String, path: Binding<[WatchRoute]>) {
        self.isIncome = isIncome
        self.amountText = amountText
        _path = path
        #if DEBUG
        _note = State(initialValue: WatchDemo.requested?.note ?? "")
        #else
        _note = State(initialValue: "")
        #endif
    }

    private var cleanNote: String { String(WatchCaptureRules.clean(note).prefix(WatchCapture.maximumNoteLength)) }
    private var canSend: Bool { !amountText.isEmpty || !cleanNote.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                // First, so it is seen without scrolling.
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(WatchTheme.warning)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(isIncome ? "Income" : "Expense").font(.caption2.weight(.semibold))
                        .foregroundStyle(isIncome ? WatchTheme.income : WatchTheme.expense)
                    Text(amountText.isEmpty ? "No amount yet" : "\(WatchCurrency.shown(amountText)) \(model.currencyCode)")
                        .font(amountText.isEmpty ? .headline : .system(.title3, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(WatchTheme.text)
                        .privacySensitive()
                }
                .watchCard(isHero: true)
                .accessibilityElement(children: .combine)

                TextField("What was it for?", text: $note)
                    .frame(minHeight: WatchTheme.minTap)
                    .privacySensitive()
                    .accessibilityLabel(isIncome ? "What the income was for" : "What the expense was for")
                    .accessibilityHint("Speak, scribble or type")
                    .accessibilityIdentifier("capture.note")

                if problem == nil {
                    Text(canSend ? "It waits in your Financial Inbox. Nothing is recorded until you finish it on your iPhone."
                         : "Go back to enter an amount, or say what it was for.")
                        .font(.caption2).foregroundStyle(WatchTheme.secondary)
                }
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 8)
        }
        // Always on the screen, whatever the watch's size.
        .safeAreaInset(edge: .bottom, spacing: 4) {
            Button { send() } label: { Label("Send to iPhone", systemImage: "arrow.up.forward.app") }
                .buttonStyle(WatchActionStyle(isPrimary: true))
                .disabled(!canSend)
                .accessibilityIdentifier("capture.send")
                .padding(.horizontal, 2)
                // The words scroll away under it, not around it.
                .background(.black)
        }
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func send() {
        let capture = WatchCapture(createdAt: .now, isIncome: isIncome, amountText: amountText, currencyCode: model.currencyCode, note: cleanNote)
        switch model.keep(capture) {
        case .kept(let id):
            // Kept on the watch. The next screen says how far it has got.
            WKInterfaceDevice.current().play(.start)
            path = [.delivery(id)]
        case .tooMany:
            fail("\(WatchOutbox.limit) payments are still waiting. Bring your iPhone near to send them first.")
        case .notSaved:
            fail("It couldn't be kept on your watch. Try again.")
        }
    }

    private func fail(_ message: String) {
        problem = message
        WKInterfaceDevice.current().play(.failure)
        AccessibilityNotification.Announcement(message).post()
    }
}
