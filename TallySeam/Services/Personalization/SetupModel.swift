import Foundation
import Observation
import SwiftData

/// A page of the guide.
enum SetupStep: Hashable, Sendable {
    case welcome, choose, section(SetupSection), finish
}

/// Runs Getting Started: which pages there are, where someone is, and what they chose. `AppContainer` holds it, not a view, so
/// the app lock can take the screen away without losing anything.
///
/// Nothing is written before the last page's button. Closing TallySeam before that leaves everything as it was, and the
/// guide simply starts again. The records go into one save, the device preferences follow only when it succeeded, and only
/// what differs from how it was when the guide opened is written, so running it twice changes nothing.
@MainActor
@Observable
final class SetupModel {
    let mode: OnboardingMode
    var chosen: Set<SetupSection>
    /// The pages after the welcome page, for `NavigationStack`.
    var path: [SetupStep] = []
    var draft: SetupDraft
    private(set) var original: SetupDraft
    /// What the currency goes back to when its question is skipped.
    private var startingCurrency: String
    private(set) var isFinishing = false
    private(set) var isAsking = false
    var errorMessage: String?
    /// iOS doesn't let TallySeam send notifications.
    private(set) var notificationsDenied = false
    /// Someone's own records are in TallySeam already.
    let hasRecords: Bool
    /// Opened from the last page to change one thing: Continue leads back there.
    private(set) var returnsToFinish = false

    /// Unowned: the container holds this.
    @ObservationIgnored private unowned let app: AppContainer
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date

    init(mode: OnboardingMode, app: AppContainer, defaults: UserDefaults = .standard, locale: Locale = .current, now: @escaping () -> Date = { .now }) {
        self.mode = mode
        self.app = app
        self.defaults = defaults
        self.now = now
        chosen = mode == .firstLaunch ? SetupSection.quick : []
        hasRecords = ((try? app.persistence.context.fetchCount(FetchDescriptor<MoneyTransaction>())) ?? 0) > 0
        let current = Self.current(app: app, defaults: defaults)
        original = current
        draft = current
        startingCurrency = current.currency
        // A new installation has the currency of its region already. This is for a guide that was left open before 2.4.1,
        // when it started with US dollars everywhere. Only a suggestion: it can be changed on the first page. Records that
        // are there already, such as a backup restored before the guide, keep their currency.
        if mode == .firstLaunch, current.currency == CurrencyMath.defaultCode, !OnboardingDecision.hasUserData(app.persistence.context),
           let suggested = SetupDraft.suggestedCurrency(locale) {
            startingCurrency = suggested
            draft.setCurrency(suggested)
        }
    }

    /// Everything as it is set now, from the one place each choice is kept.
    static func current(app: AppContainer, defaults: UserDefaults) -> SetupDraft {
        var d = SetupDraft()
        let profile = UserProfile(defaults: defaults)
        d.name = profile.displayName
        d.includesName = profile.includesNameWhenSharing
        if let settings = try? app.persistence.settings() {
            d.currency = settings.preferredCurrencyCode
            d.firstWeekday = WeekStart.valid(settings.firstDayOfWeek)
            d.appearance = settings.preferredAppearance
            d.privacy.requiresUnlock = settings.requireBiometricUnlock
        }
        d.goals = PersonalizationStore(defaults: defaults).goals
        d.budget.saved = ((try? app.budgets.all()) ?? []).filter(\.isActive)
        let allowance = AllowancePreferences(defaults: defaults)
        d.budget.includesBills = allowance.includeBills
        d.budget.rollover = allowance.rollover
        d.budget.showsOnHome = allowance.showOnHome
        d.intelligence = IntelligenceFeature.on(defaults)
        d.reminders.checkIns = app.engagement.settings
        d.reminders.bills = BillReminderSettings.load(defaults)
        d.reminders.wantsStatements = app.statementFollowUps.isWanted && d.reminders.checkIns.isOn(.statements)
        let privacy = DisplayPrivacy(defaults: defaults)
        d.privacy.hidesIncome = privacy.hidesIncome
        d.privacy.hidesNetWorth = privacy.hidesNetWorth
        d.privacy.hidesInBackground = privacy.hidesInBackground
        d.privacy.showsWidgetAmounts = WidgetPreferences(defaults: defaults).showAmounts
        d.privacy.showsWatchAmounts = WatchPreferences(defaults: defaults).showAmounts
        return d
    }

    // MARK: Where someone is

    var step: SetupStep { path.last ?? .welcome }

    /// Every page of this run, in order.
    var steps: [SetupStep] { [.welcome, .choose] + SetupSection.allCases.filter(chosen.contains).map(SetupStep.section) + [.finish] }

    /// How far along, from 0 to 1, and in words.
    var progress: (value: Double, text: String)? {
        guard let i = steps.firstIndex(of: step), i > 0 else { return nil }
        return (Double(i) / Double(steps.count - 1), "Step \(i) of \(steps.count - 1)")
    }

    func chooseQuick() { chosen = SetupSection.quick }
    func chooseEverything() { chosen = Set(SetupSection.allCases) }

    func toggle(_ section: SetupSection) {
        if chosen.remove(section) == nil { chosen.insert(section) }
    }

    /// Why this page can't be left yet, such as an amount that can't be read.
    var problem: String? { step == .section(.budget) ? draft.budget.problem(currency: draft.currency)?.errorDescription : nil }

    func next() {
        guard problem == nil else { return }
        if returnsToFinish {
            returnsToFinish = false
            path = Array(steps.dropFirst())
        } else if let i = steps.firstIndex(of: step), i + 1 < steps.count {
            path = Array(steps[1...(i + 1)])
        }
    }

    /// Leaves this page's questions as they were before the guide opened.
    func skipSection() {
        guard case .section(let section) = step else { return }
        restore(section)
        next()
    }

    func edit(_ section: SetupSection) {
        returnsToFinish = true
        chosen.insert(section)
        guard let i = steps.firstIndex(of: .section(section)) else { return }
        path = Array(steps[1...i])
    }

    private func restore(_ section: SetupSection) {
        switch section {
        case .personal:
            draft.name = original.name
            draft.includesName = original.includesName
            draft.setCurrency(startingCurrency)
            draft.firstWeekday = original.firstWeekday
        case .goals: draft.goals = original.goals
        case .payment: draft.payment = original.payment
        case .budget: draft.budget = original.budget
        case .intelligence: draft.intelligence = original.intelligence
        case .reminders:
            let details = draft.reminders.bills.showDetails
            draft.reminders = original.reminders
            // Belongs to Privacy & Security as well, where it may have been chosen.
            if chosen.contains(.privacy) { draft.reminders.bills.showDetails = details }
        case .privacy:
            draft.privacy = original.privacy
            if !chosen.contains(.reminders) { draft.reminders.bills.showDetails = original.reminders.bills.showDetails }
        case .appearance: draft.appearance = original.appearance
        }
    }

    // MARK: What asks iOS first

    /// Turns the app lock on or off here, after the owner confirmed it is them. Without that nothing changes.
    func setRequiresUnlock(_ on: Bool) async {
        guard !isAsking, on != draft.privacy.requiresUnlock else { return }
        isAsking = true
        let isConfirmed = await app.lock.confirmChange()
        isAsking = false
        if isConfirmed { draft.privacy.requiresUnlock = on } else { errorMessage = "The app lock wasn't changed because authentication didn't succeed." }
    }

    /// Changes the reminder choices. The first one that needs a notification is the moment iOS asks for permission; a "no"
    /// is kept, and isn't asked about again.
    func changeReminders(_ edit: (inout SetupReminders) -> Void) async {
        guard !isAsking else { return }
        let before = draft.reminders
        var after = before
        edit(&after)
        draft.reminders = after
        let isNew = (after.checkIns.timing != .off && before.checkIns.timing == .off) || (after.bills.isEnabled && !before.bills.isEnabled)
            || (after.wantsStatements && !before.wantsStatements)
        guard isNew else { return }
        isAsking = true
        let isAllowed: Bool = switch await app.dailyReminders.authorization() {
        case .allowed: true
        case .denied: false
        case .notDetermined: await app.dailyReminders.requestAuthorization()
        }
        isAsking = false
        notificationsDenied = !isAllowed
        if !isAllowed { draft.reminders.notificationsRefused(before: before) }
    }

    // MARK: The last page

    struct SummaryLine: Equatable, Identifiable {
        var section: SetupSection
        var value: String
        var id: SetupSection { section }
    }

    /// What was chosen, one line for each part that was gone through.
    func summary(existingMethods: [OnboardingPaymentSelection.Existing]) -> [SummaryLine] {
        SetupSection.allCases.filter(chosen.contains).map { SummaryLine(section: $0, value: value(of: $0, existing: existingMethods)) }
    }

    private func value(of section: SetupSection, existing: [OnboardingPaymentSelection.Existing]) -> String {
        switch section {
        case .personal:
            let name = PersonName.clean(draft.name)
            return name.isEmpty ? draft.currency : "\(name), \(draft.currency)"
        case .goals: return draft.goals.isEmpty ? "None chosen" : "\(draft.goals.count) chosen"
        case .payment:
            let added = draft.payment.outcomes(existing: existing).filter { if case .add = $0.outcome { true } else if case .turnOn = $0.outcome { true } else { false } }.count
            let active = existing.filter(\.isActive).count
            return added > 0 ? "\(added) added" : active > 0 ? "\(active) already set up" : "Later"
        case .budget:
            let budget = draft.budget, code = draft.currency
            if let monthly = budget.monthlyAmount(currency: code) { return CurrencyMath.format(monthly, currencyCode: code) }
            let limits = budget.setsCategories ? budget.categoryTexts.values.filter { !$0.allSatisfy(\.isWhitespace) }.count : 0
            if limits > 0 { return limits == 1 ? "1 category limit" : "\(limits) category limits" }
            return budget.savedBudget(for: nil, currency: code) == nil ? "Later" : "Unchanged"
        case .intelligence: return draft.intelligence.isEmpty ? "Off" : draft.intelligence.count == IntelligenceFeature.allCases.count ? "On" : "Partly on"
        case .reminders:
            let r = draft.reminders
            switch r.timing {
            case .smart: return "Smart Timing"
            case .off: return r.bills.isEnabled ? "Bills" : r.wantsStatements ? "Statements" : "Off"
            default: return CheckInContent.clockTime(r.checkIns.daily.minuteOfDay, calendar: app.finance.calendar)
            }
        case .privacy: return draft.privacy.requiresUnlock ? "App lock on" : "App lock off"
        case .appearance: return draft.appearance == .system ? "Match System" : draft.appearance.displayName
        }
    }

    /// Saves everything that was changed, once. False when it couldn't be saved: then nothing was.
    func finish() -> Bool {
        guard !isFinishing else { return false }
        isFinishing = true
        // A part that was taken off the list again isn't set up, whatever was typed there.
        for section in SetupSection.allCases where !chosen.contains(section) { restore(section) }
        do {
            try saveRecords()
        } catch {
            app.persistence.context.rollback()
            isFinishing = false
            errorMessage = error.localizedDescription
            return false
        }
        savePreferences()
        // From here on this is how things are: a second tap finds nothing to change.
        original = Self.current(app: app, defaults: defaults)
        return true
    }

    private func saveRecords() throws {
        let settings = try app.persistence.settings()
        if draft.currency != original.currency { settings.preferredCurrencyCode = draft.currency }
        if draft.firstWeekday != original.firstWeekday { settings.firstDayOfWeek = draft.firstWeekday }
        if draft.appearance != original.appearance { settings.preferredAppearance = draft.appearance }
        if draft.privacy.requiresUnlock != original.privacy.requiresUnlock { settings.requireBiometricUnlock = draft.privacy.requiresUnlock }
        _ = try app.referenceData.stageOnboardingPaymentMethods(draft.payment)
        for change in try draft.budget.changes(currency: draft.currency) { try app.budgets.stage(change, now: now()) }
        if app.persistence.context.hasChanges { try app.persistence.context.saveOrRollBack() }
    }

    private func savePreferences() {
        let profile = UserProfile(defaults: defaults)
        if draft.name != original.name { profile.setDisplayName(draft.name) }
        if draft.includesName != original.includesName { profile.setIncludesNameWhenSharing(draft.includesName && !profile.displayName.isEmpty) }
        let personal = PersonalizationStore(defaults: defaults)
        if draft.goals != original.goals { personal.setGoals(draft.goals) }

        let allowance = AllowancePreferences(defaults: defaults)
        if draft.budget.includesBills != original.budget.includesBills { allowance.setIncludeBills(draft.budget.includesBills) }
        if draft.budget.rollover != original.budget.rollover { allowance.setRollover(draft.budget.rollover) }
        if draft.budget.showsOnHome != original.budget.showsOnHome { allowance.setShowOnHome(draft.budget.showsOnHome) }

        for feature in IntelligenceFeature.allCases where draft.intelligence.contains(feature) != original.intelligence.contains(feature) {
            defaults.set(draft.intelligence.contains(feature), forKey: feature.preferenceKey)
        }

        let privacy = draft.privacy, before = original.privacy
        for (key, new, old) in [(DisplayPrivacy.hideIncomeKey, privacy.hidesIncome, before.hidesIncome),
                                (DisplayPrivacy.hideNetWorthKey, privacy.hidesNetWorth, before.hidesNetWorth),
                                (DisplayPrivacy.hideInBackgroundKey, privacy.hidesInBackground, before.hidesInBackground)] where new != old {
            defaults.set(new, forKey: key)
        }
        // Only the choice for the time the app lock is off. With it on, both start with actions only.
        if privacy.showsWidgetAmounts != before.showsWidgetAmounts { WidgetPreferences(defaults: defaults).setShowAmounts(privacy.showsWidgetAmounts) }
        if privacy.showsWatchAmounts != before.showsWatchAmounts { WatchPreferences(defaults: defaults).setShowAmounts(privacy.showsWatchAmounts) }

        if draft.reminders.bills != original.reminders.bills {
            draft.reminders.bills.save(defaults)
            app.reminders.refresh()
        }
        if draft.reminders.wantsStatements != original.reminders.wantsStatements { app.statementFollowUps.setWanted(draft.reminders.wantsStatements) }
        if draft.reminders.checkIns != original.reminders.checkIns {
            let chosen = draft.reminders.checkIns
            app.engagement.change(now: now()) { $0 = chosen }
        }
        personal.startGuidance()
        if privacy != before { TallyGlanceWriter.refresh(app: app) }
    }
}
