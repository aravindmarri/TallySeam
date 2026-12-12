import SwiftUI

/// Settings for the optional Daily Tally reminder. Off by default; notification permission is asked
/// only when the user turns it on. Reminder text never includes amounts, accounts or descriptions.
struct DailyReminderSettingsSection: View {
    @Environment(AppContainer.self) private var app
    @AppStorage(DailyReminderSettings.enabledKey) private var isEnabled = false
    @AppStorage(DailyReminderSettings.minuteOfDayKey) private var minuteOfDay = DailyReminderSettings.defaultMinuteOfDay
    @AppStorage(DailyReminderSettings.weekdaysKey) private var weekdaysText = DailyReminderSettings.encodeWeekdays(DailyReminderSettings.allWeekdays)
    @AppStorage(DailyReminderSettings.pausedUntilKey) private var pausedThrough = ""
    @State private var authorization: ReminderAuthorization?
    @State private var isAsking = false

    private var weekdays: Set<Int> { DailyReminderSettings.decodeWeekdays(weekdaysText) }
    private var pausedDay: DayKey? { DayKey(string: pausedThrough) }
    private var isPaused: Bool { pausedDay.map { $0 >= DayKey(.now, calendar: .current) } ?? false }

    private var time: Binding<Date> {
        Binding(get: { Calendar.current.date(bySettingHour: minuteOfDay / 60, minute: minuteOfDay % 60, second: 0, of: .now) ?? .now },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); minuteOfDay = (c.hour ?? 20) * 60 + (c.minute ?? 30) })
    }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { isEnabled }, set: turn)) { Label("Daily Tally Reminder", systemImage: "sun.horizon") }
                .disabled(isAsking)
            if isEnabled {
                DatePicker("Time", selection: time, displayedComponents: .hourAndMinute)
                weekdayPicker
                if isPaused {
                    Button("Resume Reminders") { pausedThrough = "" }
                } else {
                    Button("Pause for a Week") { pausedThrough = DayKey(.now, calendar: .current).adding(days: 6).string }
                }
            }
        } header: {
            Text("Daily Tally")
        } footer: {
            Text(footer)
        }
        .task { authorization = await app.dailyReminders.authorization() }
        .onChange(of: minuteOfDay) { app.dailyReminders.refresh() }
        .onChange(of: weekdaysText) { app.dailyReminders.refresh() }
        .onChange(of: pausedThrough) { app.dailyReminders.refresh() }
    }

    private var weekdayPicker: some View {
        let symbols = Calendar.current.veryShortStandaloneWeekdaySymbols
        let names = Calendar.current.standaloneWeekdaySymbols
        let order = (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: 6) {
            ForEach(order, id: \.self) { day in
                let on = weekdays.contains(day)
                Button { toggle(day) } label: {
                    Text(symbols[day - 1])
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(on ? Theme.onBrand : Color.primary)
                        .background(on ? Theme.brand : Theme.surface, in: Circle())
                        .overlay { Circle().strokeBorder(on ? Color.clear : Theme.stitch) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(names[day - 1])
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Reminder days")
    }

    private func toggle(_ day: Int) {
        var days = weekdays
        if days.contains(day) { days.remove(day) } else { days.insert(day) }
        weekdaysText = DailyReminderSettings.encodeWeekdays(days)
    }

    private var footer: String {
        if authorization == .denied {
            return "Notifications are turned off for TallySeam. To get reminders, open the iPhone Settings app, find TallySeam and turn on Notifications."
        }
        var text = "A gentle reminder to review the day, scheduled on this iPhone. It never shows amounts, accounts or descriptions, and it skips days you've already reviewed."
        if isEnabled && weekdays.isEmpty { text += " Choose at least one day to get reminders." }
        if isPaused, let day = pausedDay {
            text += " Paused through " + day.noon(in: .current).formatted(.dateTime.month(.abbreviated).day()) + "."
        }
        return text
    }

    private func turn(_ on: Bool) {
        guard on else {
            isEnabled = false
            app.dailyReminders.refresh()
            return
        }
        isAsking = true
        Task {
            var status = await app.dailyReminders.authorization()
            if status == .notDetermined {
                status = await app.dailyReminders.requestAuthorization() ? .allowed : .denied
            }
            authorization = status
            isEnabled = status == .allowed
            isAsking = false
            app.dailyReminders.refresh()
        }
    }
}
