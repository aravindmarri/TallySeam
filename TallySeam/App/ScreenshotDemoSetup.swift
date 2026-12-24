#if DEBUG
import Foundation
import SwiftData

/// Debug-only states of Getting Started and of what follows from it, for the screenshots and UI tests, on top of the demo
/// data (ScreenshotDemo.swift). `--tallyseam-setup=<state>` picks one. The name is made up.
enum DemoSetup: String, CaseIterable {
    // A page of the guide, with everything chosen.
    case welcome, choose, personal, goals, payment, budget, intelligence, reminders, privacy, appearance, finish
    /// Home after the guide: a name, goals and two things left to set up.
    case home
    /// A statement that is expected soon, and one whose day has passed.
    case statementSoon, statementLate

    static let argumentPrefix = "--tallyseam-setup="
    static let name = "Sam Rivera"

    static var requested: DemoSetup? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(argumentPrefix) }.flatMap { DemoSetup(rawValue: String($0.dropFirst(argumentPrefix.count))) }
    }

    /// The demo shares these preferences with the app, so each launch starts without them.
    static func forgetEarlierLaunches(_ defaults: UserDefaults = .standard) {
        UserProfile(defaults: defaults).reset()
        PersonalizationStore(defaults: defaults).reset()
        for feature in IntelligenceFeature.allCases { defaults.removeObject(forKey: feature.preferenceKey) }
    }

    @MainActor
    func show(in app: AppContainer, now: Date) throws {
        let profile = UserProfile(), personal = PersonalizationStore()
        switch self {
        case .home:
            profile.setDisplayName(Self.name)
            personal.setGoals([.monthlyBudget, .payOffDebt, .saveMore, .bankStatements])
            personal.startGuidance()
        case .statementSoon, .statementLate:
            let calendar = app.finance.calendar, context = app.persistence.context
            let account = FinancialAccount(institutionName: "Northwind Bank", nickname: "Rewards Credit Card", accountType: .creditCard, lastFourDigits: nil,
                                           currencyCode: "USD", linkedPaymentMethodId: nil)
            let issued = calendar.date(byAdding: .day, value: -29, to: now) ?? now
            let statement = ImportedStatement(sessionId: UUID(), accountId: account.id, originalFilename: "synthetic-statement.pdf", fingerprint: "demo-statement",
                                              documentKind: .creditCardStatement, currencyCode: "USD", importedAt: issued)
            statement.periodEnd = issued
            statement.reconciliationStatus = .reconciled
            context.insert(account)
            context.insert(statement)
            try context.save()
            let day = DayKey(now, calendar: calendar).adding(days: self == .statementSoon ? 2 : -3)
            Task { await app.statementFollowUps.turnOn(account.id, chosenDay: day, now: now) }
        default:
            app.onboarding = .reopened
            let model = app.setupModel(.reopened)
            model.chooseEverything()
            if self != .choose { model.draft.name = Self.name }
            if self == .finish {
                model.draft.goals = [.monthlyBudget, .billsAndSubscriptions, .understandFinances]
                model.draft.includesName = true
            }
            if let i = model.steps.firstIndex(of: step), i > 0 { model.path = Array(model.steps[1...i]) }
        }
    }

    private var step: SetupStep {
        switch self {
        case .choose: .choose
        case .finish: .finish
        default: SetupSection(rawValue: rawValue).map(SetupStep.section) ?? .welcome
        }
    }
}
#endif
