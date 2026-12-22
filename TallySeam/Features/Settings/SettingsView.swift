import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(AppContainer.self) private var app
    @Query private var settings: [AppSettings]

    var body: some View {
        NavigationStack {
            List {
                Section("Organize") {
                    NavigationLink { CategoriesView() } label: { Label("Categories", systemImage: "square.grid.2x2") }
                    NavigationLink { PaymentMethodsView() } label: { Label("Payment Methods", systemImage: "creditcard") }
                    NavigationLink { BillsView() } label: { Label("Recurring Bills", systemImage: "calendar.badge.clock") }
                    NavigationLink { BudgetsView() } label: { Label("Budgets", systemImage: "gauge.with.dots.needle.33percent") }
                    NavigationLink { InvestmentsView() } label: { Label("Investments", systemImage: "chart.line.uptrend.xyaxis") }
                    NavigationLink { LoansDashboardView() } label: { Label("Loans & Debts", systemImage: "building.columns") }
                        .accessibilityIdentifier("settings.loans")
                    NavigationLink { SplitsView() } label: { Label("Splits", systemImage: "person.2") }
                    NavigationLink { SubscriptionsView() } label: { Label("Subscriptions", systemImage: "repeat.circle") }
                }
                Section("Capture") {
                    // Momentum Phase 10: payment drafts from the user's own Shortcuts automation. Off until turned on.
                    NavigationLink { TallyTapSettingsView() } label: { Label("Tally Tap", systemImage: "wave.3.right.circle") }
                }
                Section("Progress") {
                    NavigationLink { TallyAchievementsView() } label: { Label("Achievements", systemImage: "rosette") }
                }
                if let s = settings.first {
                    PreferencesSection(settings: s)
                }
                if let s = settings.first {
                    SecuritySection(settings: s)
                }
                BillRemindersSection()
                DailyReminderSettingsSection()
                SmartSuggestionsSection()
                // Momentum Phase 16: only once the watch app is installed.
                WatchSettingsSection()
                Section("Data") {
                    NavigationLink { DataManagementView() } label: { Label("Backup & Data", systemImage: "externaldrive") }
                    // Momentum Phase 18: sealed snapshots to share with family, by file and passphrase only.
                    NavigationLink { FamilySharingView() } label: { Label("Family Sharing", systemImage: "person.2.badge.key") }
                }
                Section("Developer Diagnostics") {
                    NavigationLink { DeveloperDiagnosticsView() } label: { Label("Developer Diagnostics", systemImage: "stethoscope") }
                }
                Section("About") {
                    Button { app.onboarding = .reopened } label: { Label("Getting Started", systemImage: "hand.wave") }
                    NavigationLink { PrivacyInfoView() } label: { Label("Privacy", systemImage: "lock.shield") }
                    NavigationLink { AboutDeveloperView() } label: { Label("About the Developer", systemImage: "person.crop.circle") }
                    Link(destination: URL(string: "https://aravindmarri.github.io/TallySeam/support.html")!) {
                        Label("Support Website", systemImage: "questionmark.circle")
                    }
                    LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                }
            }
            .brandScreen()
            .navigationTitle("Settings")
        }
    }
}

private struct PreferencesSection: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Section("Preferences") {
            Picker("Currency", selection: $settings.preferredCurrencyCode) {
                ForEach(CurrencyMath.supportedCodes, id: \.self) { Text($0).tag($0) }
            }
            Picker("Appearance", selection: Binding(get: { settings.preferredAppearance },
                                                    set: { settings.preferredAppearance = $0 })) {
                ForEach(AppearancePreference.allCases) { Text($0.displayName).tag($0) }
            }
        }
    }
}

/// Optional local reminders before bills are due. Off by default; permission is asked only when turned on.
private struct BillRemindersSection: View {
    @Environment(AppContainer.self) private var app
    @AppStorage(BillReminderSettings.enabledKey) private var isEnabled = false
    @AppStorage(BillReminderSettings.daysBeforeKey) private var daysBefore = BillReminderSettings.defaultDaysBefore
    @AppStorage(BillReminderSettings.minuteOfDayKey) private var minuteOfDay = BillReminderSettings.defaultMinuteOfDay
    @AppStorage(BillReminderSettings.showDetailsKey) private var showDetails = false
    @State private var authorization: ReminderAuthorization?
    @State private var isAsking = false

    private var time: Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: .now) ?? .now },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minuteOfDay = (c.hour ?? 9) * 60 + (c.minute ?? 0) })
    }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { isEnabled }, set: turn)) { Label("Bill Reminders", systemImage: "bell.badge") }
                .disabled(isAsking)
            if isEnabled {
                Picker("Remind Me", selection: $daysBefore) {
                    ForEach(BillReminderSettings.dayChoices, id: \.self) { Text(BillReminderSettings.daysBeforeLabel($0)).tag($0) }
                }
                DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                Toggle("Show Bill Names and Amounts", isOn: $showDetails)
            }
        } header: {
            Text("Reminders")
        } footer: {
            Text(footer)
        }
        .task { authorization = await app.reminders.authorization() }
        .onChange(of: daysBefore) { app.reminders.refresh() }
        .onChange(of: minuteOfDay) { app.reminders.refresh() }
        .onChange(of: showDetails) { app.reminders.refresh() }
    }

    private var footer: String {
        if authorization == .denied {
            return "Notifications are turned off for TallySeam. To get reminders, open the iPhone Settings app, find TallySeam and turn on Notifications."
        }
        var text = "Reminders for active recurring bills, including subscriptions you track as bills, are scheduled on this iPhone. Nothing is sent anywhere."
        if isEnabled && !showDetails { text += " They say only that a bill is due, so no names or amounts show on the Lock Screen." }
        return text
    }

    private func turn(_ on: Bool) {
        guard on else {
            isEnabled = false
            app.reminders.refresh()
            return
        }
        isAsking = true
        Task {
            var status = await app.reminders.authorization()
            if status == .notDetermined {
                status = await app.reminders.requestAuthorization() ? .allowed : .denied
            }
            authorization = status
            isEnabled = status == .allowed
            isAsking = false
            app.reminders.refresh()
        }
    }
}

/// Optional Apple Intelligence for statement suggestions. Off by default; the built-in rules always work.
private struct SmartSuggestionsSection: View {
    @AppStorage(DescriptionAssistantFactory.preferenceKey) private var useOnDeviceModel = false

    var body: some View {
        Section {
            Toggle(isOn: $useOnDeviceModel) { Label("Use Apple Intelligence", systemImage: "sparkles") }
                .disabled(!DescriptionAssistantFactory.isOnDeviceModelAvailable)
        } header: {
            Text("Smart Suggestions")
        } footer: {
            Text(DescriptionAssistantFactory.isOnDeviceModelAvailable
                 ? "Helps explain unusual statement descriptions and suggest merchant names, on this iPhone only. It never changes amounts or saves anything by itself."
                 : DescriptionAssistantFactory.onDeviceModelStatus + " The built-in rules work fully offline.")
        }
    }
}

struct PrivacyInfoView: View {
    var body: some View {
        List {
            Section {
                Label("Works fully offline", systemImage: "airplane")
                Label("No account, ads or analytics", systemImage: "person.crop.circle.badge.xmark")
                Label("Data stays on this iPhone and its backups", systemImage: "iphone")
                Label("No iCloud sync", systemImage: "icloud.slash")
                Label("Receipts read on-device with Apple Vision", systemImage: "text.viewfinder")
                Label("Bill reminders scheduled on this iPhone", systemImage: "bell.badge")
            }
            Section("Optional Diagnostics") {
                Text("Developer Diagnostics is off unless you turn it on. \(DeveloperDiagnosticsView.privacyText) Records are deleted after 7 days.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Text("TallySeam stores your records in an encrypted-at-rest database protected by iOS Data Protection. It never connects to your bank and never stores full card numbers.")
                    .font(.footnote).foregroundStyle(.secondary)
                Text("Your iPhone backups include TallySeam's data, whether to iCloud Backup or to a computer. On a computer, turn on Encrypt Local Backup.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                Link(destination: URL(string: "https://aravindmarri.github.io/TallySeam/privacy.html")!) {
                    Label("Privacy Policy", systemImage: "hand.raised")
                }
            } footer: {
                Text("The full privacy policy opens in your web browser. TallySeam never sends your records anywhere.")
            }
        }
        .brandScreen()
        .navigationTitle("Privacy")
    }
}

/// A short note about who made the app. Links open in Safari; the app itself never goes online.
struct AboutDeveloperView: View {
    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Text("•   A   •   M   •")
                        .font(.system(.title2, design: .serif).weight(.medium))
                        .accessibilityLabel("A M")
                    Text("Aravind Marri").font(.title3.weight(.semibold))
                    Text("Developer of TallySeam").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section("About Me") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Hi, I'm Aravind. I build software, and I like things that are simple and honest.")
                    Text("For a long time I tracked my money in notes and spreadsheets. Every month I'd sit down, add up my cash, my bank balance and my card bills, and try to answer one question: where did it all go?")
                    Text("I tried a lot of apps. Most wanted an account, a bank login or a subscription, and sent my spending to someone's server. My money is personal. I didn't want it living anywhere but my own phone.")
                    Text("So I built the app I wanted. TallySeam reads your receipts and statements on the iPhone itself, checks every number and stitches it all into one clear picture.")
                    Text("The name says it: a tally of every rupee, dollar and cent, joined at the seams. The dashed stitch on the icon is that seam.")
                    Text("No cloud, no ads, no tracking. Just you and your numbers. I hope it helps you the way it helps me.")
                    Text("— Aravind").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(.subheadline)
                .padding(.vertical, 4)
            }
            Section("Find Me") {
                Link(destination: URL(string: "https://aravindmarri.com")!) {
                    Label("Website", systemImage: "person.crop.square")
                }
                Link(destination: URL(string: "https://blogs.aravindmarri.com")!) {
                    Label("Blog", systemImage: "globe")
                }
                Link(destination: URL(string: "https://github.com/aravindmarri")!) {
                    Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            }
        }
        .brandScreen()
        .navigationTitle("About the Developer")
        .navigationBarTitleDisplayMode(.inline)
    }
}
