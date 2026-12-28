#if DEBUG
import SwiftUI

/// Every shared component on one screen, in the look the app has right now: light or dark, any text size, increased
/// contrast. Only in Debug builds: Settings → Developer Diagnostics, or a launch with `--tallyseam-gallery`. Everything in it
/// is made up.
struct ComponentGallery: View {
    static let launchArgument = "--tallyseam-gallery"
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains(launchArgument) }

    @State private var period = "Month"
    @State private var kind = "Expense"
    @State private var isOn = true
    @State private var name = ""
    @State private var date = Date.now
    @State private var isHidden = true
    @State private var isOpen = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                panels
                buttons
                cards
                controls
                messages
                colours
                type
            }
            .padding(Space.m)
        }
        .readableWidth()
        .brandScreen()
        .navigationTitle("Components")
        .safeAreaInset(edge: .bottom) {
            BottomActionArea {
                Button("Primary") {}.buttonStyle(.tally(.primary))
                Button("Secondary") {}.buttonStyle(.tally(.secondary))
            }
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title).font(Typography.sectionTitle).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private var panels: some View {
        group("Stitched panels") {
            VStack(spacing: Space.xs) {
                PeriodStepper(title: "December 2026") { _ in }
                PanelSegmentedControl(label: "Period", selection: period, options: ["Month", "Year"].map { .init(value: $0, title: $0) }) { period = $0 }
            }
            .hero()
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text("Tracked Net Worth").font(Typography.secondary).foregroundStyle(Theme.onPanelSecondary)
                Text("$48,250.00").font(Typography.heroAmount).amountLine()
            }
            .hero()
            HStack(spacing: Space.s) {
                ForEach([44, 72, 104], id: \.self) { side in
                    Color.clear.frame(width: side, height: side)
                        .background(Theme.heroGradient, in: SeamShape(cornerRadius: Radius.panel))
                        .overlay { SeamStitch(color: Theme.panelStitch, cornerRadius: Radius.panel) }
                }
            }
        }
    }

    private var buttons: some View {
        group("Buttons") {
            Button { } label: { Label("Primary", systemImage: "checkmark") }.buttonStyle(.tally(.primary))
            Button { } label: { Label("Secondary", systemImage: "tray") }.buttonStyle(.tally(.secondary))
            Button("Delete All Data") {}.buttonStyle(.tally(.destructive))
            Button("Record as Transfer Instead") {}.buttonStyle(.tally(.caution))
            Button("Can't be used") {}.buttonStyle(.tally(.primary)).disabled(true)
            EvenButtons { Button("Undo") {}; Button("Review") {} }.buttonStyle(.tally(.secondary))
            HStack(spacing: Space.s) {
                Button("Compact") {}.buttonStyle(.quiet)
                Button("Remove", role: .destructive) {}.buttonStyle(.quiet)
                PrivacyEyeButton(subject: "Income", isHidden: $isHidden)
            }
            SaveButtonLabel(title: "Saving…", isActive: true, isWorking: true)
        }
    }

    private var cards: some View {
        group("Cards") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.s), GridItem(.flexible())], spacing: Space.s) {
                SummaryCard(title: "Income", value: "$5,200.00", systemImage: "arrow.down.circle.fill", tint: Theme.income, isHidden: isHidden, eye: $isHidden)
                SummaryCard(title: "Expenses", value: "$1,284.60", systemImage: "arrow.up.circle.fill", tint: Theme.expense)
            }
            VStack(spacing: Space.s) {
                AmountRow(label: "Cash", amount: "$1,240.00", systemImage: "banknote")
                AmountRow(label: "Borrowed from people for the apartment", amount: "-$123,456,789.00", systemImage: "person.2")
            }
            .card()
        }
    }

    private var controls: some View {
        group("Controls") {
            VStack(alignment: .leading, spacing: Space.s) {
                Picker("Kind", selection: $kind) { ForEach(["Expense", "Income", "Transfer"], id: \.self) { Text($0) } }.pickerStyle(.segmented)
                TextRow("Name") { stacked in
                    TextField("Enter a name", text: $name).multilineTextAlignment(stacked ? .leading : .trailing)
                }
                DateRow("Date", date: $date)
                Toggle("Remind me before it's due", isOn: $isOn)
                ExpandableSection("More options", isExpanded: $isOpen) {
                    Text("What was folded away").foregroundStyle(Theme.textSecondary)
                }
            }
            .card()
        }
    }

    private var messages: some View {
        group("Messages") {
            NoticeCard(.information, title: "Good to Know", text: "Every number stays on this iPhone.")
            NoticeCard(.warning, title: "Check This", text: "This looks like a payment you already recorded.")
            NoticeCard(.success, title: "Saved", text: "The payment was recorded.")
            NoticeCard(.failure, title: "Not Saved", text: "The payment couldn't be saved. Try again.")
            LoadingState(title: "Reading the receipt…").card()
            EmptyStateView(title: "No Budgets", systemImage: "gauge.with.dots.needle.33percent", message: "Set a monthly limit to track progress.",
                           actionTitle: "Add Budget") {}
        }
    }

    private var colours: some View {
        group("Colours") {
            ForEach(Self.palette, id: \.name) { item in
                HStack(spacing: Space.s) {
                    RoundedRectangle.tally(Radius.small).fill(item.color).frame(width: 44, height: 28)
                        .overlay { RoundedRectangle.tally(Radius.small).strokeBorder(Theme.controlBorder) }
                        .accessibilityHidden(true)
                    Text(item.name)
                }
            }
        }
    }

    private static let palette: [(name: String, color: Color)] = [
        ("Primary action", Theme.primaryAction), ("Secondary action", Theme.secondaryAction), ("Background", Theme.background), ("Surface", Theme.surface),
        ("Elevated", Theme.elevated), ("Text", Theme.textPrimary), ("Secondary text", Theme.textSecondary), ("Income", Theme.income),
        ("Expense", Theme.expense), ("Warning", Theme.warning), ("Success", Theme.success), ("Destructive", Theme.destructiveFill), ("Coral", Theme.coral)
    ]

    private var type: some View {
        group("Type") {
            Text("Screen title").font(Typography.screenTitle)
            Text("$12,345.67").font(Typography.heroAmount)
            Text("$1,284.60").font(Typography.cardAmount)
            Text("Section title").font(Typography.sectionTitle)
            Text("Card title").font(Typography.cardTitle)
            Text("Body text for what people read").font(Typography.body)
            Text("Secondary text").font(Typography.secondary).foregroundStyle(Theme.textSecondary)
            Text("Helper text under a field").font(Typography.helper).foregroundStyle(Theme.textSecondary)
        }
    }
}

#Preview("Light") { NavigationStack { ComponentGallery() } }
#Preview("Dark") { NavigationStack { ComponentGallery() }.preferredColorScheme(.dark) }
#Preview("Largest text") { NavigationStack { ComponentGallery() }.dynamicTypeSize(.accessibility5) }
#endif
