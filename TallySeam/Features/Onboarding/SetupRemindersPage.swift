import SwiftUI
import UIKit

/// "When would you like TallySeam to check in?" The choices of Smart Check-Ins and of bill reminders, in one place. iOS asks
/// for permission at the first one that needs it, never before.
struct SetupRemindersPage: View {
    @Bindable var model: SetupModel
    @State private var showsMore = false

    private var reminders: SetupReminders { model.draft.reminders }

    var body: some View {
        SetupPage(model: model, section: .reminders, title: "When would you like TallySeam to check in?",
                  text: "At most one gentle question a day, and never while you're in the middle of something.") {
            timingSection
            if model.notificationsDenied { deniedSection }
            topicsSection
            moreSection
        }
    }

    private var timingSection: some View {
        Section {
            ForEach(SetupTiming.allCases) { timing in
                SetupChoiceRow(title: timing.title, detail: detail(timing), systemImage: symbol(timing), isOn: reminders.timing == timing, isExclusive: true) {
                    change { $0.choose(timing) }
                }
                .disabled(model.isAsking)
                .accessibilityIdentifier("setup.timing.\(timing.rawValue)")
                if timing == .custom, reminders.timing == .custom {
                    DatePicker("Time", selection: TimeOfDay.binding($model.draft.reminders.checkIns.daily.minuteOfDay), displayedComponents: .hourAndMinute)
                        .frame(minHeight: Theme.minTapTarget)
                        .accessibilityIdentifier("setup.time")
                }
            }
        } header: {
            Text("Daily Reminder")
        } footer: {
            Text(reminders.timing == .smart
                 ? "With Smart Timing, TallySeam keeps the quarter hours it was used in over the last four weeks, on this iPhone only, to find a convenient time. You can turn this off, which deletes them."
                 : "Without reminders, check-ins wait until you open TallySeam.")
        }
    }

    private var deniedSection: some View {
        Section {
            Label(EngagementCoordinator.notificationsOff, systemImage: "bell.slash").font(Typography.secondary)
                .accessibilityIdentifier("setup.notificationsOff")
            if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                Link(destination: url) { Label("Open Notification Settings", systemImage: "gear") }
            }
        }
    }

    private var topicsSection: some View {
        Section {
            topic(.daily, "Daily Spending Check-In")
            topic(.weekly, "Weekly Activity Review")
            topic(.monthly, "Monthly Financial Review")
            Toggle(isOn: Binding(get: { reminders.bills.isEnabled }, set: { on in change { $0.bills.isEnabled = on } })) {
                Label("Bills and Subscriptions", systemImage: "calendar.badge.clock")
            }
            .disabled(model.isAsking)
            .accessibilityIdentifier("setup.topic.bills")
            Toggle(isOn: Binding(get: { reminders.wantsStatements }, set: { on in change { $0.set(.statements, on: on) } })) {
                Label("Bank and Card Statements", systemImage: "doc.text.magnifyingglass")
            }
            .disabled(model.isAsking)
            .accessibilityIdentifier("setup.topic.statements")
            topic(.balances, "Monthly Balance Check-In")
        } header: {
            Text("What About")
        } footer: {
            Text("Bill reminders come the day before a bill is due. For statements, TallySeam asks after an import when the next one may be ready. It isn't connected to your bank.")
        }
    }

    private var moreSection: some View {
        Section {
            ExpandableSection("More Options", isExpanded: $showsMore, identifier: "setup.reminders.more") {
                Picker("How Often", selection: Binding(get: { reminders.checkIns.frequency }, set: { value in change { $0.setFrequency(value) } })) {
                    ForEach(EngagementFrequency.allCases) { Text($0.title).tag($0) }
                }
                if reminders.checkIns.frequency != .daily { WeekdayPicker(days: $model.draft.reminders.checkIns.daily.weekdays) }
                if reminders.checkIns.timing == .fixed {
                    Toggle("Different Time on Weekends", isOn: Binding(get: { reminders.checkIns.weekendMinute != nil },
                                                                       set: { model.draft.reminders.checkIns.weekendMinute = $0 ? reminders.checkIns.daily.minuteOfDay : nil }))
                    if reminders.checkIns.weekendMinute != nil {
                        DatePicker("Weekend Time", selection: TimeOfDay.binding(Binding(get: { reminders.checkIns.weekendMinute ?? reminders.checkIns.daily.minuteOfDay },
                                                                                       set: { model.draft.reminders.checkIns.weekendMinute = $0 })),
                                   displayedComponents: .hourAndMinute)
                            .frame(minHeight: Theme.minTapTarget)
                    }
                }
                Toggle("Quiet Hours", isOn: $model.draft.reminders.checkIns.quietHours.isEnabled)
                if reminders.checkIns.quietHours.isEnabled {
                    DatePicker("From", selection: TimeOfDay.binding($model.draft.reminders.checkIns.quietHours.start), displayedComponents: .hourAndMinute)
                        .frame(minHeight: Theme.minTapTarget)
                    DatePicker("To", selection: TimeOfDay.binding($model.draft.reminders.checkIns.quietHours.end), displayedComponents: .hourAndMinute)
                        .frame(minHeight: Theme.minTapTarget)
                }
                Toggle("Show Bill Names and Amounts", isOn: $model.draft.reminders.bills.showDetails)
            }
        } footer: {
            if showsMore { Text(reminders.checkIns.frequency.explanation + " Reminders show no names or amounts unless you turn that on for bills.") }
        }
    }

    private func topic(_ topic: CheckInTopic, _ title: String) -> some View {
        Toggle(isOn: Binding(get: { reminders.checkIns.isOn(topic) }, set: { model.draft.reminders.set(topic, on: $0) })) {
            Label(title, systemImage: topic.systemImage)
        }
        .accessibilityIdentifier("setup.topic.\(topic.rawValue)")
    }

    private func change(_ edit: @escaping (inout SetupReminders) -> Void) { Task { await model.changeReminders(edit) } }

    private func detail(_ timing: SetupTiming) -> String? {
        switch timing {
        case .morning, .afternoon, .evening: timing.minute.map { "Around \(CheckInContent.clockTime($0, calendar: .current))" }
        case .smart: "TallySeam finds a convenient time"
        case .custom, .off: nil
        }
    }

    private func symbol(_ timing: SetupTiming) -> String {
        switch timing {
        case .morning: "sunrise"
        case .afternoon: "sun.max"
        case .evening: "moon.stars"
        case .custom: "clock"
        case .smart: "wand.and.stars"
        case .off: "bell.slash"
        }
    }
}
