import SwiftData
import SwiftUI
import UIKit

/// Settings for the daily reminder and the check-ins inside TallySeam, in one place. It starts with one choice and shows
/// the rest only when it matters. Everything is kept on this iPhone.
struct SmartCheckInsView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = EngagementSettings()
    @State private var smartTime: ReminderTimes?
    @State private var authorization: ReminderAuthorization?
    @State private var confirmsReset = false

    init() {}

    private var engagement: EngagementCoordinator { app.engagement }
    private var today: DayKey { DayKey(.now, calendar: .current) }
    private var isPaused: Bool { settings.isPaused(on: today) }

    var body: some View {
        BrandForm {
            if isPaused { pausedSection }
            timingSection
            if settings.timing != .off, settings.frequency != .inAppOnly { timeSection }
            frequencySection
            personalizationSection
            checkInsSection
            resetSection
        }
        .navigationTitle("Smart Check-Ins")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: engagement.version) { load() }
        // Notifications can be turned on or off in the iPhone Settings app in the meantime.
        .task(id: scenePhase) { if scenePhase == .active { authorization = await engagement.authorization() } }
        .alert("Reset Personalization?", isPresented: $confirmsReset) {
            Button("Reset", role: .destructive) { engagement.resetPersonalization() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Forgets learned times and answers to check-ins, and sets these choices back to how they started. Your reminder's time and days stay. Nothing you recorded changes.")
        }
    }

    private func load() {
        settings = engagement.settings
        smartTime = engagement.routine.smartTime?.times
    }

    // MARK: Sections

    private var pausedSection: some View {
        Section {
            Label(pausedText, systemImage: "pause.circle").accessibilityIdentifier("checkIns.paused")
            Button("Resume Reminders") { engagement.resume() }.accessibilityIdentifier("checkIns.resume")
        }
    }

    private var pausedText: String {
        guard let day = settings.daily.pausedThrough else { return "Paused" }
        return "Paused through " + day.noon(in: .current).formatted(.dateTime.month(.abbreviated).day())
    }

    private var timingSection: some View {
        Section {
            Picker("Reminder Timing", selection: Binding(get: { settings.timing }, set: setTiming)) {
                ForEach(ReminderTiming.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .disabled(engagement.isAsking)
            if authorization == .denied, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                Link(destination: url) { Label("Open Notification Settings", systemImage: "gear") }
                    .accessibilityIdentifier("checkIns.openSettings")
            }
        } header: {
            Text("Reminder Timing")
        } footer: {
            Text(authorization == .denied ? EngagementCoordinator.notificationsOff
                 : "Choose a time or let TallySeam suggest a convenient moment for your daily check-in. Personalization stays on this device.")
        }
    }

    @ViewBuilder
    private var timeSection: some View {
        if settings.timing == .smart {
            Section {
                LabeledContent("Around", value: smartTimeText)
                    .accessibilityIdentifier("checkIns.smartTime")
            } header: {
                Text("Smart Timing")
            } footer: {
                Text(smartTime == nil
                     ? "TallySeam picks a time once there is enough to go on. Until then your reminder comes at the time shown."
                     : "It moves a little at a time when another moment suits you better, and stays out of quiet hours. To keep one exact time, choose Fixed Time.")
            }
        } else {
            Section {
                DatePicker("Preferred Time", selection: TimeOfDay.binding(minute), displayedComponents: .hourAndMinute)
                    .frame(minHeight: Theme.minTapTarget)
                    .accessibilityIdentifier("checkIns.time")
                Toggle("Different Time on Weekends", isOn: hasWeekendTime).accessibilityIdentifier("checkIns.weekend")
                if settings.weekendMinute != nil {
                    DatePicker("Weekend Time", selection: TimeOfDay.binding(weekendMinute), displayedComponents: .hourAndMinute)
                        .frame(minHeight: Theme.minTapTarget)
                        .accessibilityIdentifier("checkIns.weekendTime")
                }
            } header: {
                Text("Fixed Time")
            } footer: {
                Text("Your reminder comes at exactly this time. It never shows amounts, accounts or descriptions, and it skips days you've already reviewed.")
            }
        }
    }

    private var frequencySection: some View {
        Section {
            Picker("How Often", selection: Binding(get: { settings.frequency }, set: { value in engagement.change { $0.frequency = value } })) {
                ForEach(EngagementFrequency.allCases) { Text($0.title).tag($0) }
            }
            .longChoicePicker()
            .accessibilityIdentifier("checkIns.frequency")
            if settings.frequency != .daily {
                WeekdayPicker(days: Binding(get: { settings.daily.weekdays }, set: { value in engagement.change { $0.daily.weekdays = value } }))
            }
            if !isPaused {
                Button("Pause for a Week") { engagement.pauseForAWeek() }.accessibilityIdentifier("checkIns.pause")
            }
        } header: {
            Text("Frequency")
        } footer: {
            Text(settings.frequency.explanation + (settings.frequency != .daily && settings.daily.weekdays.isEmpty ? " Choose at least one day." : "")
                 + " At most one check-in a day.")
        }
    }

    private var personalizationSection: some View {
        Section {
            Toggle("Learn My Routine", isOn: Binding(get: { settings.learnsRoutine }, set: { value in engagement.change { $0.learnsRoutine = value } }))
                .accessibilityIdentifier("checkIns.learn")
            NavigationLink { QuietHoursView() } label: { LabeledContent("Quiet Hours", value: quietText) }
                .accessibilityIdentifier("checkIns.quietHours")
            if settings.learnsRoutine {
                Button("Reset Learned Routine") { engagement.resetRoutine() }.accessibilityIdentifier("checkIns.resetRoutine")
            }
        } header: {
            Text("Personalization")
        } footer: {
            Text("With Learn My Routine on, TallySeam keeps the quarter hours it was used in over the last four weeks, on this iPhone only, to find a convenient time. Turning it off deletes them.")
        }
    }

    private var checkInsSection: some View {
        Section {
            NavigationLink { CheckInTopicsView() } label: { LabeledContent("Check-Ins", value: topicsText) }
                .accessibilityIdentifier("checkIns.topics")
        } footer: {
            Text("What TallySeam may ask about when you open it.")
        }
    }

    private var resetSection: some View {
        Section {
            Button("Reset Personalization") { confirmsReset = true }.accessibilityIdentifier("checkIns.reset")
        }
    }

    // MARK: Values

    private var smartTimeText: String {
        let times = smartTime ?? ReminderTimes(weekday: settings.daily.minuteOfDay, weekend: settings.weekendMinute)
        let weekday = CheckInContent.clockTime(settings.quietHours.nearestAllowed(times.weekday), calendar: .current)
        guard let weekend = times.weekend else { return weekday }
        return "\(weekday), weekends \(CheckInContent.clockTime(settings.quietHours.nearestAllowed(weekend), calendar: .current))"
    }

    private var quietText: String { QuietHoursView.text(settings.quietHours) }

    private var topicsText: String {
        let on = CheckInTopic.allCases.filter(settings.isOn).count
        return on == CheckInTopic.allCases.count ? "All on" : on == 0 ? "Off" : "\(on) of \(CheckInTopic.allCases.count) on"
    }

    private var minute: Binding<Int> {
        Binding(get: { settings.daily.minuteOfDay }, set: { engagement.setTime($0, weekend: settings.weekendMinute) })
    }

    private var weekendMinute: Binding<Int> {
        Binding(get: { settings.weekendMinute ?? settings.daily.minuteOfDay }, set: { engagement.setTime(settings.daily.minuteOfDay, weekend: $0) })
    }

    private var hasWeekendTime: Binding<Bool> {
        Binding(get: { settings.weekendMinute != nil },
                set: { engagement.setTime(settings.daily.minuteOfDay, weekend: $0 ? settings.daily.minuteOfDay : nil) })
    }

    private func setTiming(_ timing: ReminderTiming) {
        Task {
            await engagement.setTiming(timing)
            authorization = await engagement.authorization()
            load()
        }
    }
}

/// The hours in which TallySeam starts nothing by itself.
struct QuietHoursView: View {
    @Environment(AppContainer.self) private var app
    @State private var hours = QuietHours()

    init() {}

    var body: some View {
        BrandForm {
            Section {
                Toggle("Quiet Hours", isOn: $hours.isEnabled).accessibilityIdentifier("quietHours.on")
                if hours.isEnabled {
                    DatePicker("From", selection: TimeOfDay.binding($hours.start), displayedComponents: .hourAndMinute)
                        .frame(minHeight: Theme.minTapTarget)
                        .accessibilityIdentifier("quietHours.from")
                    DatePicker("To", selection: TimeOfDay.binding($hours.end), displayedComponents: .hourAndMinute)
                        .frame(minHeight: Theme.minTapTarget)
                        .accessibilityIdentifier("quietHours.to")
                }
            } footer: {
                Text("During these hours there are no check-ins and no smart reminders. A reminder time you picked yourself is kept, and bill reminders have their own settings.")
            }
        }
        .navigationTitle("Quiet Hours")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { hours = app.engagement.settings.quietHours }
        .onChange(of: hours) { _, new in app.engagement.change { $0.quietHours = new } }
    }

    static func text(_ hours: QuietHours) -> String {
        guard hours.isEnabled, hours.start != hours.end else { return "Off" }
        return CheckInContent.clockTime(hours.start, calendar: .current) + " to " + CheckInContent.clockTime(hours.end, calendar: .current)
    }
}

/// One switch for each thing a check-in can be about.
struct CheckInTopicsView: View {
    @Environment(AppContainer.self) private var app
    @State private var topicsOff: Set<CheckInTopic> = []

    init() {}

    var body: some View {
        BrandForm {
            Section {
                ForEach(CheckInTopic.allCases) { topic in
                    Toggle(isOn: Binding(get: { !topicsOff.contains(topic) }, set: { set(topic, on: $0) })) {
                        Label(topic.title, systemImage: topic.systemImage)
                    }
                    .accessibilityIdentifier("checkIns.topic.\(topic.rawValue)")
                }
            } footer: {
                Text("TallySeam asks about one thing at a time, at most once a day, and doesn't ask twice about something you've dismissed. Turned off here, it is still where it always was: on Home, in Reports and in the Financial Inbox.")
            }
        }
        .navigationTitle("Check-Ins")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { topicsOff = app.engagement.settings.topicsOff }
    }

    private func set(_ topic: CheckInTopic, on: Bool) {
        if on { topicsOff.remove(topic) } else { topicsOff.insert(topic) }
        let off = topicsOff
        app.engagement.change { $0.topicsOff = off }
    }
}

/// Seven round buttons, starting with the first day of the week chosen in Settings. At the largest text sizes they take two rows.
struct WeekdayPicker: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query private var appSettings: [AppSettings]
    @Binding var days: Set<Int>

    init(days: Binding<Set<Int>>) { _days = days }

    var body: some View {
        let order = WeekStart.order(from: WrappedLoader.weekCalendar(.current, settings: appSettings.first).firstWeekday)
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: 8) {
                    HStack(spacing: 8) { ForEach(order.prefix(4), id: \.self, content: day) }
                    HStack(spacing: 8) { ForEach(order.suffix(3), id: \.self, content: day) }
                }
            } else {
                HStack(spacing: 8) { ForEach(order, id: \.self, content: day) }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Days")
    }

    private func day(_ day: Int) -> some View {
        let isOn = days.contains(day)
        return Button {
            if isOn { days.remove(day) } else { days.insert(day) }
        } label: {
            Text(Calendar.current.veryShortStandaloneWeekdaySymbols[day - 1])
                .font(.subheadline.weight(.semibold))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: Theme.minTapTarget)
                .foregroundStyle(isOn ? Theme.onBrand : Theme.textPrimary)
                .background(isOn ? Theme.brand : Theme.surface, in: Capsule())
                .overlay { Capsule().strokeBorder(isOn ? Color.clear : Theme.controlBorder) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Calendar.current.standaloneWeekdaySymbols[day - 1])
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
