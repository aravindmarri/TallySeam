import SwiftUI
import SwiftData

// What Home adds for someone's own goals: a greeting, a short list of places, and what isn't set up yet. All of it is small,
// and Home is complete without any of it.

/// "Good morning, Aravind". Nothing without a name.
struct HomeGreetingLine: View {
    @Environment(AppContainer.self) private var app
    @AppStorage(UserProfile.displayNameKey) private var name = ""

    var body: some View {
        if let text = HomeGreeting.text(name: name, hour: app.finance.calendar.component(.hour, from: .now)) {
            Text(text)
                .font(Typography.secondary)
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("home.greeting")
        }
    }
}

/// "For You": at most three places that fit the goals and have no card of their own on Home.
struct HomeShortcutsCard: View {
    @Environment(AppContainer.self) private var app
    @AppStorage(PersonalizationStore.goalsKey) private var goals = ""

    var body: some View {
        let shortcuts = HomeLayout.shortcuts(for: FinancialFocus.decode(goals))
        if !shortcuts.isEmpty {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack {
                    Text("For You").font(Typography.cardTitle).accessibilityAddTraits(.isHeader)
                    Spacer()
                    NavigationLink { FocusSettingsView() } label: {
                        Text("Edit").font(Typography.secondary).frame(minWidth: Theme.minTapTarget, minHeight: Theme.minTapTarget, alignment: .trailing).contentShape(Rectangle())
                    }
                    .accessibilityLabel("Edit what Home puts first")
                    .accessibilityIdentifier("home.focus.edit")
                }
                ForEach(shortcuts) { shortcut in
                    row(shortcut)
                        .buttonStyle(.plain)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("home.shortcut.\(shortcut.rawValue)")
                }
            }
            .card()
        }
    }

    @ViewBuilder
    private func row(_ shortcut: HomeShortcut) -> some View {
        switch shortcut {
        case .importStatement: Button { app.selectedTab = .scan } label: { HomeRowLabel(title: shortcut.title, detail: shortcut.detail, systemImage: shortcut.systemImage) }
        case .monthlyReview: Button { app.presentStory(.month) } label: { HomeRowLabel(title: shortcut.title, detail: shortcut.detail, systemImage: shortcut.systemImage) }
        default:
            NavigationLink {
                switch shortcut {
                case .loans: LoansDashboardView()
                case .savingsGoals: SavingsGoalsView()
                case .subscriptions: SubscriptionsView()
                case .splits: SplitsView()
                case .insights: InsightsView()
                default: InvestmentsView()
                }
            } label: { HomeRowLabel(title: shortcut.title, detail: shortcut.detail, systemImage: shortcut.systemImage) }
        }
    }
}

struct HomeRowLabel: View {
    let title: String
    var detail: String?
    let systemImage: String

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: systemImage).foregroundStyle(Theme.brand).frame(minWidth: 28).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Theme.textPrimary)
                if let detail { Text(detail).font(Typography.helper).foregroundStyle(Theme.textSecondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: Space.xs)
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
        }
        .frame(minHeight: Theme.minTapTarget)
        .contentShape(Rectangle())
    }
}

/// The goals again, after Getting Started.
struct FocusSettingsView: View {
    @AppStorage(PersonalizationStore.goalsKey) private var goals = ""

    init() {}

    var body: some View {
        BrandList {
            Section {
                FocusRows(goals: Binding(get: { FinancialFocus.decode(goals) }, set: { goals = FinancialFocus.encode($0) }))
            } header: {
                Text("What would you like help with?")
            } footer: {
                Text("Home puts these first. Nothing is hidden, and Home only changes when you change this.")
            }
        }
        .navigationTitle("My Goals")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// "Finish Setting Up": what Getting Started left open. Each line can be turned down for good, and so can the list.
struct SetupChecklistCard: View {
    @Environment(AppContainer.self) private var app
    @AppStorage(PersonalizationStore.guidanceKey) private var guidance: PersonalizationStore.Guidance = .notStarted
    @AppStorage(PersonalizationStore.declinedKey) private var declined = ""
    @AppStorage(BillReminderSettings.enabledKey) private var remindsOfBills = false
    let hasBudget: Bool
    let hasPaymentMethod: Bool
    let hasStatement: Bool
    let addBudget: () -> Void
    let addPaymentMethod: () -> Void
    @State private var confirmsHiding = false

    private var open: [SetupTask] {
        var done: Set<SetupTask> = []
        if hasBudget { done.insert(.budget) }
        if hasPaymentMethod { done.insert(.paymentMethod) }
        if hasStatement { done.insert(.firstStatement) }
        if remindsOfBills { done.insert(.billReminders) }
        return PersonalizationStore.open(guidance: guidance, declined: PersonalizationStore.decode(declined), done: done)
    }

    var body: some View {
        let tasks = open
        if !tasks.isEmpty {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack {
                    Text("Finish Setting Up").font(Typography.cardTitle).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { confirmsHiding = true } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                            .frame(minWidth: Theme.minTapTarget, minHeight: Theme.minTapTarget).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hide this list")
                    .accessibilityIdentifier("home.setup.hide")
                }
                ForEach(tasks) { task in
                    HStack(spacing: 0) {
                        row(task).buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityIdentifier("home.setup.\(task.rawValue)")
                        Menu {
                            Button("Don't Suggest This", systemImage: "hand.raised") { withMotion(.content) { PersonalizationStore().decline(task) } }
                        } label: {
                            // Named on the label itself: on iOS 26 a name set only on the Menu can be lost.
                            Label("More for \(task.title)", systemImage: "ellipsis").labelStyle(.iconOnly).foregroundStyle(Theme.textSecondary)
                                .frame(minWidth: Theme.minTapTarget, minHeight: Theme.minTapTarget).contentShape(Rectangle())
                        }
                        .accessibilityLabel("More for \(task.title)")
                    }
                }
            }
            .card()
            .alert("Hide This List?", isPresented: $confirmsHiding) {
                Button("Hide") { withMotion(.content) { PersonalizationStore().dismissGuidance() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("It won't come back. You can set all of this up in Settings at any time.")
            }
        }
    }

    @ViewBuilder
    private func row(_ task: SetupTask) -> some View {
        switch task {
        case .budget: Button(action: addBudget) { HomeRowLabel(title: task.title, systemImage: task.systemImage) }
        case .paymentMethod: Button(action: addPaymentMethod) { HomeRowLabel(title: task.title, systemImage: task.systemImage) }
        case .firstStatement: Button { app.selectedTab = .scan } label: { HomeRowLabel(title: task.title, systemImage: task.systemImage) }
        case .billReminders: NavigationLink { BillReminderSettingsView() } label: { HomeRowLabel(title: task.title, systemImage: task.systemImage) }
        }
    }
}
