#if DEBUG
import AppIntents
import Foundation
import UIKit

/// Debug-only states for the pictures and UI tests of "Add an Entry" and Family Sharing, on top of the demo data
/// (ScreenshotDemo.swift). `--tallyseam-entry=<state>` picks one. Everything in them is made up.
///
/// A UI test can't speak to Siri, so the `siri…` states run the app's own action, the same code Siri and Shortcuts run, with
/// the words Siri would have passed on. A UI test can't rely on Apple's file picker either, so the `family…` states stand
/// in for the file it would have given; reading, checking and opening that file is the app's own code.
enum DemoEntry: String, CaseIterable {
    /// One sentence with everything in it.
    case siriSentence
    /// The same behind the app lock: it waits, unseen, until TallySeam is unlocked.
    case siriLocked
    /// Two amounts and no currency: both are left to the user.
    case siriUnclear
    /// "Prepare an Entry", with values from a shortcut.
    case siriDetails
    /// The first sentence, said when TallySeam is next opened from the background: a UI test can have something open then.
    case siriReturning
    // What "Open a Snapshot" is given: a good file, and four that don't open.
    case familySnapshot, familyCutShort, familyTooLarge, familyNewer, familyBackup

    static let argumentPrefix = "--tallyseam-entry="
    /// Opens the demo files. Made up, and used for nothing else.
    static let passphrase = "DEMX-PASS-FKRP-CTUR-ESXX"
    static let senderName = "Sam"

    static var requested: DemoEntry? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(argumentPrefix) }.flatMap { DemoEntry(rawValue: String($0.dropFirst(argumentPrefix.count))) }
    }

    var isLocked: Bool { self == .siriLocked }
    var authenticator: any DeviceAuthenticating { isLocked ? DemoAuthenticator() : LocalDeviceAuthenticator() }

    // MARK: Siri and Shortcuts

    var sentence: String? {
        switch self {
        case .siriSentence, .siriLocked, .siriReturning: "Spent 15 dollars on lunch at Corner Cafe yesterday with my Everyday Debit card"
        case .siriUnclear: "Paid 20 or 25 for groceries at Fresh Mart"
        case .siriDetails, .familySnapshot, .familyCutShort, .familyTooLarge, .familyNewer, .familyBackup: nil
        }
    }

    /// What Siri or Shortcuts would do, right after the launch it causes or once TallySeam comes back.
    @MainActor
    func run(now: Date, calendar: Calendar) async throws {
        guard self == .siriReturning else { return try await runAction(now: now, calendar: calendar) }
        let returns = AsyncStream<Void> { found in
            _ = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil) { _ in
                found.yield()
                found.finish()
            }
        }
        for await _ in returns { try await runAction(now: .now, calendar: calendar) }
    }

    /// Runs the action Siri or Shortcuts would run.
    @MainActor
    func runAction(now: Date, calendar: Calendar) async throws {
        if let sentence {
            let action = AddEntryIntent()
            action.entry = sentence
            _ = try await action.perform()
        } else if self == .siriDetails {
            let action = PrepareEntryIntent()
            action.kind = .income
            action.amount = IntentCurrencyAmount(amount: 2_500, currencyCode: "USD")
            action.name = "Synthetic Payroll"
            action.date = calendar.date(byAdding: .day, value: -2, to: now)
            _ = try await action.perform()
        }
    }

    // MARK: Family Sharing

    /// The file "Open a Snapshot" is given instead of asking Apple's file picker. nil when the state isn't about one.
    func familyFile(now: Date = .now, calendar: Calendar = .current) throws -> URL? {
        guard let contents = try familyFileContents(now: now, calendar: calendar) else { return nil }
        let folder = FileManager.default.temporaryDirectory.appending(path: "TallySeamDemoFamily", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "\(rawValue).\(FamilySharingService.fileExtension)")
        try contents.write(to: url, options: .atomic)
        return url
    }

    func familyFileContents(now: Date, calendar: Calendar) throws -> Data? {
        func sealed() throws -> Data {
            try FamilySharingService.seal(try Self.snapshot(now: now, calendar: calendar), passphrase: Self.passphrase,
                                          iterations: BackupCrypto.allowedIterations.lowerBound)
        }
        switch self {
        case .siriSentence, .siriLocked, .siriUnclear, .siriDetails, .siriReturning: return nil
        case .familySnapshot: return try sealed()
        case .familyCutShort: return try sealed().dropLast(40)
        case .familyTooLarge: return try sealed() + Data(count: FamilySharingService.maximumFileBytes)
        case .familyNewer:
            var file = try sealed()
            let label = Data("\"version\":\(BackupCrypto.version)".utf8)
            if let range = file.range(of: label) { file.replaceSubrange(range, with: Data("\"version\":9".utf8)) }
            return file
        case .familyBackup:
            return try BackupCrypto.encrypt(Data("{}".utf8), password: Self.passphrase, iterations: BackupCrypto.allowedIterations.lowerBound)
        }
    }

    /// Always the same id, so opening it again replaces the one that was kept.
    static func snapshot(now: Date, calendar: Calendar) throws -> FamilySnapshot {
        let groceries = UUID(), dining = UUID(), home = UUID()
        func record(_ amount: Int64, _ type: TransactionType = .expense, _ category: UUID? = nil) -> TransactionRecord {
            TransactionRecord(transactionDate: now, amountMinorUnits: amount, currencyCode: "USD", title: "Demo", transactionType: type, categoryId: category)
        }
        func budget(_ category: UUID?, _ amount: Int64) -> FamilyBudgetInput {
            FamilyBudgetInput(categoryId: category, amountMinorUnits: amount, currencyCode: "USD", effectiveStartMonth: calendar.monthRange(containing: now).start,
                              isActive: true)
        }
        let goal = SavingsGoalRecord(title: "Beach trip", targetMinorUnits: 180_000, currencyCode: "USD", targetDate: nil, symbol: "airplane", createdAt: now)
        let saved = [GoalContributionRecord(goalId: goal.id, amountMinorUnits: 72_000, date: now, note: "", createdAt: now)]
        let options = FamilyShareOptions(includeTotals: true, includeCategories: true, includeBudgets: true, includeBills: true, includeGoals: true,
                                         senderName: senderName, message: "Here's how the month is going.")
        let input = FamilyShareInput(
            records: [record(320_000, .income), record(41_280, .expense, groceries), record(18_640, .expense, dining), record(98_000, .expense, home)],
            categoryNames: [groceries: "Groceries", dining: "Dining", home: "Home"],
            budgets: [budget(nil, 220_000), budget(groceries, 50_000), budget(dining, 15_000)],
            bills: [FamilyBillInput(title: "Internet", dueDate: calendar.date(byAdding: .day, value: 6, to: now) ?? now, amountMinorUnits: 6_500,
                                    currencyCode: "USD", isActive: true)],
            goals: [SavingsPlanService.progress(goal, contributions: saved, now: now, calendar: calendar)],
            currencyCode: "USD", month: now, now: now, calendar: calendar)
        return try FamilySharingService.make(options, input: input, id: UUID(uuidString: "DE300000-0000-4000-8000-000000000001") ?? UUID())
    }
}
#endif
