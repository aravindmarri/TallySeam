import Foundation
import Observation
import SwiftData

enum AppTab: Hashable {
    case home, transactions, scan, reports, settings
}

/// Dependency container injected through the SwiftUI environment.
@MainActor
@Observable
final class AppContainer {
    let persistence: PersistenceService
    let finance: FinanceCalculationService
    let transactions: TransactionRepository
    let referenceData: ReferenceDataRepository
    let receipts: ReceiptRepository
    let bills: BillRepository
    let budgets: BudgetRepository
    let budgetCalculator: BudgetCalculationService
    let backup: BackupService
    let statements: StatementRepository
    let investments: InvestmentRepository
    let splits: SplitRepository
    let subscriptions: SubscriptionRepository
    let reminders: BillReminderService
    let dailyReviews: DailyReviewRepository
    let dailyReminders: DailyReminderService
    /// Smart Check-Ins: at most one gentle question a day, and the reminder times that suit.
    let engagement: EngagementCoordinator
    /// When each account's next statement may be ready, and the reminders someone asked for about it.
    let statementFollowUps: StatementFollowUpCenter
    @ObservationIgnored private var engagementFacts: StoreEngagementFacts?
    /// Unfinished Quick Capture entries saved to the Financial Inbox (schema 9.0.0).
    let inboxDrafts: InboxDraftRepository
    /// Quick Add 3.0: loan payments, purposes and personal debts recorded with their transaction in one save.
    let movements: MoneyMovementRepository
    /// Bills and subscriptions recorded, linked or set up together with a transaction, in one save.
    let obligations: ObligationRepository
    /// "Not a duplicate" decisions made in the Financial Inbox (pairs of ids only, no amounts).
    let inboxDismissals: FinancialInboxDismissals
    /// Files picked this session (Import tab and Financial Inbox). Memory only.
    let importCenter: ImportCenterModel
    /// The Catch-Up session, if any. Only navigation is stored, in device preferences.
    let catchUp: CatchUpSessionController
    /// Tally Achievements and flexible streaks, and the unlock celebrations waiting to be shown.
    let achievements: TallyAchievementCenter
    /// Financial screenshots picked this session and what was read from them. Memory only: nothing is
    /// kept until the person saves a transaction or an inbox draft.
    let screenshots: ScreenshotImportCenter
    /// Tally Tap (Phase 10): payment captures from the user's Shortcuts automation, waiting in memory until TallySeam
    /// is unlocked, then saved as unconfirmed inbox drafts. The same instance the Shortcuts action reaches.
    let paymentCaptures: PaymentCaptureCenter
    /// Files shared from Photos, Files or another app, waiting in the protected hand-over until they are reviewed.
    let sharedItems: SharedItemsCenter
    /// Money set aside from this month's spending (Phase 11, schema 11.0.0). Titles and amounts the person typed.
    let reserves: SpendingReserveRepository
    /// Savings goals and their contributions (Phase 14, schema 11.0.0). Never transactions.
    let goals: SavingsGoalRepository
    /// Exchange rates the user entered and transfers abroad (Phase 15, schema 11.0.0).
    let global: TallyGlobalRepository
    /// Transaction purposes, loans, loan payments and personal debts (schema 12.0.0).
    let liabilities: LiabilityRepository
    let lock: AppLockController
    /// The reads that decide what may be shown and what the Daily Allowance is worked out from.
    @ObservationIgnored let reads: StoreReads
    let diagnostics: DiagnosticsService
    let textRecognizer: any ReceiptTextRecognizing
    let categorySuggester: any CategorySuggesting
    var selectedTab: AppTab = .home
    /// Quick Capture, when it is showing. Every entry point (Home, Transactions, and later widgets,
    /// Siri or Shortcuts) opens it by setting this; `RootTabView` presents it inside the app lock.
    var quickCapture: QuickCaptureRoute?
    /// The Daily Tally review, when it is showing, for this day. Presented by `RootTabView` inside the app lock.
    var dailyReview: DailyReviewRoute?
    /// The Financial Inbox, when it is showing. Presented by `RootTabView` inside the app lock.
    var inbox: FinancialInboxRoute?
    /// Catch-Up, when it is showing. Presented by `RootTabView` inside the app lock.
    var catchUpRoute: CatchUpRoute?
    /// New Tally Tap captures to review, when showing. Presented by `RootTabView` inside the app lock.
    var tallyTap: TallyTapRoute?
    /// The files shared with TallySeam, when showing. Presented by `RootTabView` inside the app lock.
    var sharedItemsRoute: SharedItemsRoute?
    /// The Daily Allowance opened from an App Shortcut (Phase 12). Presented by `RootTabView` inside the app lock.
    var allowanceRoute: DailyAllowanceRoute?
    /// The camera for a receipt, asked for by Control Center or a shortcut. The Import tab opens it and clears this when
    /// the camera closes.
    var receiptScan: ReceiptScanRoute?
    /// The Tally Rings opened from their widget or a shortcut. Presented by `RootTabView` inside the app lock.
    var ringsRoute: TallyRingsRoute?
    /// Recurring Bills opened from a tapped reminder. Presented by `RootTabView` inside the app lock.
    var billsRoute: BillsRoute?
    /// Tally Voice opened by Siri or a shortcut, with what was said. Presented by `RootTabView` inside the app lock, and
    /// forgotten when it closes or TallySeam locks.
    var siriEntryRoute: SiriEntryRoute?
    /// A finished month or week to look back on, opened from an invitation or a reminder. Presented by `RootTabView`
    /// inside the app lock.
    var storyRoute: ReviewStoryRoute?
    /// The monthly balance check-in or the time of the daily reminder, opened from a check-in. Presented by `RootTabView`.
    var checkInRoute: CheckInRoute?
    /// A backup, a restore or another job in Backup & Data is running. Nothing interrupts it.
    var isWorkingOnData = false
    /// A receipt photo is being read; its review opens next. Nothing else opens in between.
    var isReadingReceipt = false
    let onboardingStore: OnboardingStore
    /// The getting-started guide, when it is showing. Shown inside the lock, in place of the tabs.
    var onboarding: OnboardingMode?
    /// What someone chose in it so far. Here, not in the view, because the app lock takes the view away.
    private(set) var setup: SetupModel?

    init(persistence: PersistenceService,
         receiptStorage: ReceiptStorageService,
         finance: FinanceCalculationService = FinanceCalculationService(),
         textRecognizer: any ReceiptTextRecognizing = VisionReceiptOCRService(),
         categorySuggester: any CategorySuggesting = HeuristicCategorySuggestionService(),
         authenticator: any DeviceAuthenticating = LocalDeviceAuthenticator(),
         diagnostics: DiagnosticsService = .shared,
         onboardingStore: OnboardingStore = OnboardingStore(),
         notificationScheduler: any NotificationScheduling = SystemNotificationScheduler(),
         reminderDefaults: UserDefaults = .standard,
         inboxDismissals: FinancialInboxDismissals = FinancialInboxDismissals(),
         catchUpPreferences: CatchUpPreferences = CatchUpPreferences(),
         achievementPreferences: TallyAchievementPreferences = TallyAchievementPreferences(),
         screenshotRecognizer: any ScreenshotTextRecognizing = VisionReceiptOCRService(),
         paymentCaptures: PaymentCaptureCenter? = nil,
         shareHandover: ShareHandover? = nil,
         reads: StoreReads? = nil) {
        self.persistence = persistence
        self.diagnostics = diagnostics
        self.onboardingStore = onboardingStore
        self.finance = finance
        self.transactions = TransactionRepository(context: persistence.context, logger: diagnostics)
        self.referenceData = ReferenceDataRepository(context: persistence.context)
        self.receipts = ReceiptRepository(context: persistence.context, storage: receiptStorage)
        self.bills = BillRepository(context: persistence.context)
        self.budgets = BudgetRepository(context: persistence.context)
        self.budgetCalculator = BudgetCalculationService(finance: finance)
        self.backup = BackupService(context: persistence.context, storage: receiptStorage, logger: diagnostics)
        self.statements = StatementRepository(context: persistence.context)
        self.investments = InvestmentRepository(context: persistence.context, logger: diagnostics)
        self.splits = SplitRepository(context: persistence.context)
        self.subscriptions = SubscriptionRepository(context: persistence.context)
        self.reminders = BillReminderService(context: persistence.context, scheduler: notificationScheduler)
        self.dailyReviews = DailyReviewRepository(context: persistence.context)
        self.dailyReminders = DailyReminderService(reviews: dailyReviews, scheduler: notificationScheduler, defaults: reminderDefaults)
        self.engagement = EngagementCoordinator(defaults: reminderDefaults, reminders: dailyReminders)
        self.statementFollowUps = StatementFollowUpCenter(context: persistence.context, reminders: dailyReminders, defaults: reminderDefaults, calendar: { finance.calendar })
        self.inboxDrafts = InboxDraftRepository(context: persistence.context, logger: diagnostics)
        self.movements = MoneyMovementRepository(context: persistence.context)
        self.obligations = ObligationRepository(context: persistence.context)
        self.inboxDismissals = inboxDismissals
        self.importCenter = ImportCenterModel()
        self.catchUp = CatchUpSessionController(preferences: catchUpPreferences)
        // Achievement history lives in the store (schema 10.0.0), so it is durable, backed up and deleted with everything else.
        self.achievements = TallyAchievementCenter(store: SwiftDataAchievementRecordStore(context: persistence.context),
                                                   preferences: achievementPreferences)
        self.screenshots = ScreenshotImportCenter(recognizer: screenshotRecognizer)
        self.paymentCaptures = paymentCaptures ?? .shared
        self.sharedItems = SharedItemsCenter(store: shareHandover)
        self.reserves = SpendingReserveRepository(context: persistence.context)
        self.goals = SavingsGoalRepository(context: persistence.context)
        self.global = TallyGlobalRepository(context: persistence.context)
        self.liabilities = LiabilityRepository(context: persistence.context, calendar: finance.calendar)
        let reads = reads ?? .live(persistence.context)
        self.reads = reads
        self.lock = AppLockController(preference: AppLockPreference(reading: reads.settings), authenticator: authenticator)
        self.textRecognizer = textRecognizer
        self.categorySuggester = categorySuggester

        let calendar = finance.calendar, sharedItems = sharedItems
        statementFollowUps.waitingFiles = { [weak sharedItems] in
            (sharedItems?.waiting ?? []).filter { $0.file.kind == .statement }.map { StatementWaitingFile(id: $0.id, sharedOn: DayKey($0.file.sharedAt, calendar: calendar)) }
        }
        let facts = StoreEngagementFacts(app: self)
        engagementFacts = facts
        engagement.facts = facts
        dailyReminders.highlights = { [weak facts] now, calendar in
            facts?.highlights(now: now, calendar: calendar, settings: EngagementSettings.load(reminderDefaults), history: EngagementStore(defaults: reminderDefaults).history)
                ?? ReminderHighlights()
        }
    }

    /// Locks TallySeam when the app lock is on. What was said to Siri is forgotten with it, so unlocking never opens the
    /// same payment for review a second time.
    func lockIfEnabled(_ isEnabled: Bool) { follow(isEnabled ? .on : .off) }

    /// Reads the app lock choice again and goes by it. Called as TallySeam leaves the screen, and to try again after the
    /// choice couldn't be read.
    func followLockPreference() { follow(AppLockPreference(reading: reads.settings)) }

    /// Opens the lock: after reading the choice again when it couldn't be read, and with Face ID or the passcode when it
    /// is on.
    func unlock() async {
        if lock.isPreferenceUnreadable { followLockPreference() }
        await lock.unlock()
    }

    private func follow(_ preference: AppLockPreference) {
        lock.follow(preference)
        if lock.isLocked { siriEntryRoute = nil }
    }

    /// Opens Quick Capture. Ignored while the getting-started guide is showing.
    func presentQuickCapture(_ route: QuickCaptureRoute = .new(.expense)) {
        guard onboarding == nil else { return }
        quickCapture = route
    }

    /// Opens the Daily Tally review for `day` (today when nil). Ignored while the getting-started guide is showing.
    func presentDailyReview(_ day: DayKey? = nil) {
        guard onboarding == nil else { return }
        dailyReview = DailyReviewRoute(day: day ?? DayKey(.now, calendar: finance.calendar))
    }

    /// Opens the Financial Inbox. Ignored while the getting-started guide is showing. Opening it only reads.
    func presentInbox(_ route: FinancialInboxRoute = FinancialInboxRoute()) {
        guard onboarding == nil else { return }
        inbox = route
    }

    /// Opens the files shared with TallySeam. Ignored while the getting-started guide is showing.
    func presentSharedItems() {
        guard onboarding == nil else { return }
        sharedItemsRoute = SharedItemsRoute()
    }

    /// Opens Catch-Up. Ignored while the getting-started guide is showing. Opening it only reads.
    func presentCatchUp(_ route: CatchUpRoute = CatchUpRoute()) {
        guard onboarding == nil else { return }
        catchUpRoute = route
    }

    /// Opens the review of the last full month or week. Ignored while the getting-started guide is showing.
    func presentStory(_ period: WrappedPeriod) {
        guard onboarding == nil else { return }
        storyRoute = ReviewStoryRoute(period: period)
    }

    /// The guide's state, the same one until the guide is closed.
    func setupModel(_ mode: OnboardingMode) -> SetupModel {
        if let setup, setup.mode == mode { return setup }
        let model = SetupModel(mode: mode, app: self)
        setup = model
        return model
    }

    func closeSetup() {
        setup = nil
        onboarding = nil
    }

    /// The most recent day whose records changed after its review, if there is one.
    func latestChangedDay(now: Date) -> DayKey? { engagementFacts?.latestChangedDay(now: now, calendar: finance.calendar) }

    static func live() throws -> AppContainer {
        let persistence = try DiagnosticsService.shared.measure(.databaseOpen) { try PersistenceService() }
        try persistence.seedDefaultsIfNeeded()
        let container = AppContainer(persistence: persistence, receiptStorage: try ReceiptStorageService.live(), shareHandover: .live())
        _ = try? container.receipts.removeOrphanedImages()
        container.sharedItems.cleanUp(now: .now)
        // Decided once, after seeding, so seeded defaults never make a fresh install look like an existing one.
        if OnboardingDecision.shouldShowAtLaunch(context: persistence.context, store: container.onboardingStore) {
            container.onboarding = .firstLaunch
        }
        return container
    }

    /// In-memory container for SwiftUI previews and tests. Contains only system categories.
    static func preview() -> AppContainer {
        // swiftlint:disable:next force_try
        let persistence = try! PersistenceService(inMemory: true)
        try? persistence.seedDefaultsIfNeeded()
        let storage = ReceiptStorageService(rootURL: FileManager.default.temporaryDirectory.appending(path: "TallySeamPreview"))
        return AppContainer(persistence: persistence, receiptStorage: storage)
    }
}
