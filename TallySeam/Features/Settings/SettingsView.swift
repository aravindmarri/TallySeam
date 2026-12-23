import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(AppContainer.self) private var app
    @Query private var settings: [AppSettings]

    var body: some View {
        NavigationStack {
            BrandList {
                ProfileSection()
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
                    NavigationLink { SiriEntryGuideView() } label: { Label("Siri & Shortcuts", systemImage: "text.bubble") }
                        .accessibilityIdentifier("settings.siriShortcuts")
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
                DisplayPrivacySection()
                Section {
                    NavigationLink { WidgetSettingsView() } label: { Label("Widgets", systemImage: "square.grid.2x2.fill") }
                        .accessibilityIdentifier("settings.widgets")
                } footer: {
                    Text("Today on your Home Screen and Lock Screen, and buttons for Control Center.")
                }
                BillRemindersSection()
                Section {
                    NavigationLink { SmartCheckInsView() } label: { Label("Smart Check-Ins", systemImage: "sun.horizon") }
                        .accessibilityIdentifier("settings.smartCheckIns")
                } footer: {
                    Text("Your daily reminder, when it comes, and what TallySeam may ask about.")
                }
                Section {
                    NavigationLink { StatementRemindersView() } label: { Label("Statement Reminders", systemImage: "doc.badge.clock") }
                        .accessibilityIdentifier("settings.statementReminders")
                } footer: {
                    Text("When each account's next statement may be ready, and whether you'd like a reminder.")
                }
                SmartSuggestionsSection()
                Section {
                    NavigationLink { AppleWatchSettingsView() } label: { Label("Apple Watch", systemImage: "applewatch") }
                        .accessibilityIdentifier("settings.appleWatch")
                } footer: {
                    Text("What your watch shows, and how to install TallySeam on it.")
                }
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
                        .accessibilityIdentifier("settings.privacyInfo")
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

/// Which amounts Home and Net Worth show. The same choices as the eyes beside the amounts.
private struct DisplayPrivacySection: View {
    @AppStorage(DisplayPrivacy.hideIncomeKey) private var hidesIncome = false
    @AppStorage(DisplayPrivacy.hideNetWorthKey) private var hidesNetWorth = false
    @AppStorage(DisplayPrivacy.hideInBackgroundKey) private var hidesInBackground = false

    var body: some View {
        Section {
            Toggle(isOn: $hidesIncome) { Label("Hide Income", systemImage: "eye.slash") }
                .accessibilityIdentifier("settings.hideIncome")
            Toggle(isOn: $hidesNetWorth) { Label("Hide Net Worth", systemImage: "eye.slash") }
                .accessibilityIdentifier("settings.hideNetWorth")
            Toggle(isOn: $hidesInBackground) {
                Label("Hide Sensitive Amounts When App Enters Background", systemImage: "rectangle.on.rectangle.slash")
            }
            .accessibilityIdentifier("settings.hideInBackground")
        } header: {
            Text("Privacy Options")
        } footer: {
            Text("Covers amounts on Home and in Net Worth, for when someone can see your screen. Hiding income also hides net cash flow and the share of income you spent. The monthly review and Money Wrapped follow these choices too. Nothing you saved changes, and reports, exports and backups still have every amount. This isn't a lock: anyone using your unlocked iPhone can show them again, so use the app lock for that. The app switcher never shows the app. While any of these is on, TallySeam's widgets and your Apple Watch show no amounts either.")
        }
    }
}

private struct PreferencesSection: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Section {
            Picker("Currency", selection: $settings.preferredCurrencyCode) {
                ForEach(CurrencyMath.supportedCodes, id: \.self) { Text($0).tag($0) }
            }
            Picker("Week Starts On", selection: Binding(get: { WeekStart.valid(settings.firstDayOfWeek) },
                                                        set: { settings.firstDayOfWeek = WeekStart.valid($0) })) {
                ForEach(WeekStart.choices, id: \.self) { Text(WeekStart.name($0)).tag($0) }
            }
            .accessibilityIdentifier("settings.weekStart")
            Picker("Appearance", selection: Binding(get: { settings.preferredAppearance },
                                                    set: { settings.preferredAppearance = $0 })) {
                ForEach(AppearancePreference.allCases) { Text($0.displayName).tag($0) }
            }
        } header: {
            Text("Preferences")
        } footer: {
            Text("The first day of the week sets the calendars, your weekly review goal, Tally Insights and the weekly recap. Days you already reviewed stay reviewed.")
        }
    }
}

/// The same choices on a page of their own, for Home's list.
struct BillReminderSettingsView: View {
    init() {}

    var body: some View {
        BrandList { BillRemindersSection() }
            .navigationTitle("Bill Reminders")
            .navigationBarTitleDisplayMode(.inline)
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
    @Environment(\.scenePhase) private var scenePhase
    // The same two switches the statement lines and Tally Insights read.
    @AppStorage(DescriptionAssistantFactory.preferenceKey) private var helpsWithDescriptions = false
    @AppStorage(InsightExplainer.preferenceKey) private var explainsInsights = false
    @State private var availability = OnDeviceModelAvailability.current

    private var on: Binding<Set<IntelligenceFeature>> {
        Binding(get: {
            var on: Set<IntelligenceFeature> = []
            if helpsWithDescriptions { on.insert(.descriptions) }
            if explainsInsights { on.insert(.insights) }
            return on
        }, set: {
            helpsWithDescriptions = $0.contains(.descriptions)
            explainsInsights = $0.contains(.insights)
        })
    }

    var body: some View {
        Section {
            IntelligenceRows(on: on, isEnabled: availability.isReady)
        } header: {
            Text("Smart Suggestions")
        } footer: {
            Text(availability.isReady ? IntelligenceRows.promise : availability.status + " " + OnDeviceModelAvailability.builtInHelp)
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { availability = .current } }
    }
}

/// The name and picture at the top of Settings, or an offer to add one.
private struct ProfileSection: View {
    @AppStorage(UserProfile.displayNameKey) private var name = ""

    var body: some View {
        Section {
            NavigationLink { PersonalProfileView() } label: {
                HStack(spacing: Space.s) {
                    ProfileAvatar(name: name, size: 52)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name.isEmpty ? "Personal Profile" : name).font(Typography.cardTitle)
                        Text(name.isEmpty ? "Add a name or nickname, if you like" : "Personal Profile")
                            .font(Typography.secondary).foregroundStyle(Theme.textSecondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, Space.xxs)
                .accessibilityElement(children: .combine)
            }
            .accessibilityIdentifier("settings.profile")
        }
    }
}

struct PrivacyInfoView: View {
    var body: some View {
        BrandList {
            Section {
                Label("Works fully offline", systemImage: "airplane")
                Label("No account, ads or analytics", systemImage: "person.crop.circle.badge.xmark")
                Label("Data stays on this iPhone and its backups", systemImage: "iphone")
                Label("No iCloud sync", systemImage: "icloud.slash")
                Label("Receipts read on-device with Apple Vision", systemImage: "text.viewfinder")
                Label("Bill reminders scheduled on this iPhone", systemImage: "bell.badge")
            }
            Section("Smart Check-Ins") {
                Text("Reminder times and check-ins are worked out on this iPhone from what you recorded and reviewed. Learn My Routine is off unless you turn it on; then the quarter hours TallySeam was used in are kept for four weeks. No amounts, names or places are part of it, it isn't in TallySeam's backups, and you can reset it at any time.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            Section("Your Profile and Goals") {
                Text("Your name, what you want help with and how Home follows it stay on this iPhone, outside TallySeam's backups. Your name leaves it only inside a snapshot or picture you share, and only when you include it.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            Section("Statement Reminders") {
                Text("When the next statement may be ready is estimated on this iPhone from the dates of statements you imported. Nothing is read from a bank, and reminders never name an account or an amount.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            Section("Apple Watch") {
                Text("With TallySeam on your Apple Watch, your iPhone sends it today's allowance status, your rings and how many entries wait in the inbox, directly and without a server. Amounts are off unless you turn them on, and with app lock on it sends none of this. Payments you note on the watch wait in the Financial Inbox until you finish them.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            Section("Sharing to TallySeam") {
                Text("Share > TallySeam puts a protected copy of the file on this iPhone, in a place only TallySeam and its share screen can reach: widgets and the Apple Watch can't. Nothing in it is read until TallySeam is open and unlocked, and nothing is recorded until you confirm it. The copy is deleted when you save or remove it, or after 7 days. It isn't part of any backup.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            Section("Optional Diagnostics") {
                Text("Developer Diagnostics is off unless you turn it on. \(DeveloperDiagnosticsView.privacyText) Records are deleted after 7 days.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            Section {
                Text("TallySeam stores your records in an encrypted-at-rest database protected by iOS Data Protection. It never connects to your bank and never stores full card numbers.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
                Text("Your iPhone backups include TallySeam's data, whether to iCloud Backup or to a computer. On a computer, turn on Encrypt Local Backup.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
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
        BrandList {
            Section {
                VStack(spacing: 12) {
                    Text("•   A   •   M   •")
                        .font(.system(.title2, design: .serif).weight(.medium))
                        .accessibilityLabel("A M")
                    Text("Aravind Marri").font(.title3.weight(.semibold))
                    Text("Developer of TallySeam").font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section("About Me") {
                VStack(alignment: .leading, spacing: 12) {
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
