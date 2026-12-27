import SwiftData
import SwiftUI

/// Decides when the widgets' and the watch's copy of today is worked out again (`TallyGlanceWriter`). Writing and redrawing
/// happen only when that copy would say something new.
///
/// - At once: TallySeam comes to the front or leaves it, the app lock or a choice about what may be shown changes,
///   something arrives in the Financial Inbox or leaves it, and the day, the time zone or the clock changes.
/// - A few times more, further and further apart, when the records couldn't be read or the copy couldn't be written.
/// - Shortly after the last of a run of saves: recording, editing, importing, reviewing or restoring anything.
struct GlanceRefresh: ViewModifier {
    /// Long enough that a run of saves (an import, Undo) is worked out once.
    static let pauseAfterSaving = Duration.seconds(2)
    /// How long to wait before each try after a failed one. After the last, the next save or the next visit tries again.
    static let pausesAfterFailing: [Duration] = [.seconds(2), .seconds(10), .seconds(30), .seconds(120)]

    /// Everything a glance depends on that isn't a saved record.
    struct Choices: Equatable {
        var lockIsOn: Bool
        var currency: String
        var firstWeekday: Int
        /// Goes up with every choice in Settings > Widgets and Settings > Apple Watch.
        var privacyChoices: Int
        var hidesIncome: Bool
        var hidesNetWorth: Bool
        var hidesInBackground: Bool
        var rollover: AllowanceRolloverMode
        var includeBills: Bool
        var weeklyGoal: Int
        /// What the Financial Inbox and the reminders keep outside the records.
        var statementReminders: Int
        var sharedItems: Int
        var screenshots: Int
        var openDocuments: Int
        var setAside: Int
    }

    @Environment(AppContainer.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Query private var settings: [AppSettings]
    @AppStorage(DisplayPrivacy.hideIncomeKey) private var hidesIncome = false
    @AppStorage(DisplayPrivacy.hideNetWorthKey) private var hidesNetWorth = false
    @AppStorage(DisplayPrivacy.hideInBackgroundKey) private var hidesInBackground = false
    @AppStorage(AllowancePreferences.rolloverKey) private var rollover: AllowanceRolloverMode = .off
    @AppStorage(AllowancePreferences.includeBillsKey) private var includeBills = true
    @AppStorage(TallyRingsPreferences.weeklyGoalKey) private var weeklyGoal = TallyRingsConfig.defaultWeeklyGoal
    @State private var saves = 0
    @State private var privacyChoices = 0
    @State private var setAside = 0
    /// Failed tries in a row.
    @State private var failures = 0

    private var choices: Choices {
        Choices(lockIsOn: settings.first?.requireBiometricUnlock ?? false, currency: settings.first?.preferredCurrencyCode ?? "",
                firstWeekday: settings.first?.firstDayOfWeek ?? 0, privacyChoices: privacyChoices, hidesIncome: hidesIncome,
                hidesNetWorth: hidesNetWorth, hidesInBackground: hidesInBackground, rollover: rollover, includeBills: includeBills,
                weeklyGoal: weeklyGoal, statementReminders: app.statementFollowUps.version, sharedItems: app.sharedItems.version,
                screenshots: app.screenshots.version, openDocuments: app.importCenter.documents.count, setAside: setAside)
    }

    func body(content: Content) -> some View {
        content
            // Also when this appears: after unlocking, TallySeam is already in front.
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active || phase == .background { refresh() }
            }
            .onReceive(NotificationCenter.default.publisher(for: GlancePrivacyChoice.didChange)) { _ in privacyChoices &+= 1 }
            .onReceive(NotificationCenter.default.publisher(for: FinancialInboxDismissals.didChange)) { _ in setAside &+= 1 }
            .onChange(of: choices) { _, _ in refresh() }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in saves &+= 1 }
            .task(id: saves) {
                guard saves > 0, (try? await Task.sleep(for: Self.pauseAfterSaving)) != nil else { return }
                refresh()
            }
            .task(id: failures) {
                guard failures > 0, failures <= Self.pausesAfterFailing.count,
                      (try? await Task.sleep(for: Self.pausesAfterFailing[failures - 1])) != nil else { return }
                refresh()
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in refresh() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in refresh() }
    }

    private func refresh() {
        TallyGlanceWriter.refresh(app: app)
        failures = TallyGlanceWriter.needsAnotherTry ? min(failures + 1, Self.pausesAfterFailing.count + 1) : 0
    }
}

extension View {
    /// Keeps the widgets and Apple Watch up to date while TallySeam is open and as it leaves.
    func glanceRefresh() -> some View { modifier(GlanceRefresh()) }
}
