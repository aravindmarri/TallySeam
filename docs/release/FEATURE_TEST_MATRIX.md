# Feature test matrix

Every feature of TallySeam 2.2.1, where it opens, what it stores and what checks it. Unit tests are in `TallySeam/Tests`,
simulator journeys in `TallySeamUITests`. Findings are in [PRODUCTION_AUDIT.md](PRODUCTION_AUDIT.md).

**Manual status:** *Seen* means simulator screenshots were looked at. *Code only* means read, not seen running. *Device
needed* means a simulator can't prove it. Nothing here was tested by hand on an iPhone.

| Feature | Entry point | Operations | Destination | Persistence | Tests | Manual status | Findings |
|---|---|---|---|---|---|---|---|
| Home summary and month | Home tab | Change month, view totals | Home, in place | Reads transactions | FinanceCalculationTests, CountedMonthAndAccountsTests, UIAuditFixTests, AuditTourUITests | Seen | None |
| Today card, Daily Tally | Home, Today | Review day, close day, history, reminder | DailyReviewView, DailyCalendarView | DailyFinancialReview | TallyDailyTests, TallyDailyIntegrationTests, NavigationExperienceUITests | Card seen; day review: code only; reminder: device needed | UX-04 |
| Tally Rings | Home, Today; Daily review | View rings, info | TallyRings screens | Worked out, not stored | TallyRingsTests, TallyRingsIntegrationTests | Seen | UX-04 |
| Tally Confidence | Home, Today | View score and next steps | TallyConfidenceDetailView | Worked out, not stored | TallyConfidenceTests, TallyConfidenceIntegrationTests | Seen | UX-04 |
| Achievements and streaks | Home, Today; Settings | View, share medal | TallyAchievementsView | TallyAchievementRecord | TallyAchievementsTests, TallyAchievementHistoryTests, TallyAchievementsIntegrationTests | Seen | UX-04 |
| Catch Up | Home suggestion | Start, resume, postpone | Catch Up sheet | Session and preferences | TallyCatchUpTests, TallyCatchUpIntegrationTests | Code only | None |
| Daily allowance and reserves | Home; Budgets, Plan; Shortcut | View, set aside, edit, delete | Daily allowance details | SpendingReserve | TallyDailyAllowanceTests | Seen | UX-06, UX-08 |
| Quick Add | Add button; Home; Shortcut | Add expense, income, transfer; repeat; undo; finish later | Quick Add sheet | MoneyTransaction, InboxDraft | QuickCaptureTests, QuickCaptureIntegrationTests, QuickAddMovementIntegrationTests, QuickAddObligationTests, QuickAddShowcaseUITests, ReleaseJourneyTests | Seen; edge cases not covered in the last UI run | UX-03, QA-01, QA-12, FIN-01 |
| Full Editor | Quick Add; transaction Edit; inbox | Add, edit, back to Quick Add | TransactionEditorView | MoneyTransaction | TransactionTests, TransactionCarryTests, QuickAddObligationTests, NavigationExperienceUITests | Seen | None |
| Transactions list | Transactions tab | Search, filter, open, edit, delete | TransactionDetailView | MoneyTransaction | TransactionTests, RepositoryTests, AuditCrawlUITests | Seen | UX-02 |
| Transaction purpose | Transaction details; Full Editor | Set, change, clear | Purpose form | TransactionClassification | MoneyMovementTests, LiabilityIntegrationTests | Code only | None |
| Bill or subscription from a transaction | Transaction details | Convert, link, unlink | Sheet on the same transaction | RecurringBill, BillTerms | ObligationRulesTests, ObligationIntegrationTests | Code only | UX-06 |
| Recurring bills | Home; Settings | Add, edit, pay, pause, delete, history | BillsView, BillDetailView | RecurringBill, BillTerms | BillBudgetTests, ObligationIntegrationTests, ReleaseFindingsTests, ReleaseIntegrityTests, ReleaseRegressionTests | Seen | UX-04, UX-06, UX-15, QA-L1, QA-L2, QA-02 to QA-05, QA-07 |
| Bill reminders | Settings | On or off, days before, time, details | iPhone notifications | App preferences | BillReminderTests, AppShortcutTests | Device needed | QA-L3 |
| Subscriptions | Settings; Insights | Add, change type, pause, resume | SubscriptionsView, bill details | SubscriptionLink, SubscriptionType | SubscriptionTypeTests | Seen | None |
| Budgets | Home; Settings; allowance | Add, edit, pause, delete, change month | BudgetsView | Budget | BillBudgetTests | Seen | UX-04, UX-06, UX-13, UX-16, FIN-06, PERF-05 |
| Savings goals | Budgets, Plan | Add, edit, contribute, withdraw, delete | GoalDetailView | SavingsGoal, GoalContribution | SavingsGoalsTests | List seen; forms: code only | UX-04, UX-06, UX-15 |
| Cash-flow forecast | Budgets, Plan | 3, 6 or 12 months; what-if | Forecast screen | Not stored | SavingsGoalsTests, ReleaseIntegrityTests | Seen | UX-01, FIN-04 |
| Tracked Net Worth | Home | View parts and history | NetWorthDetailView, then each part | MonthlySnapshot and live records | NetWorthOverviewTests, NavigationExperienceUITests | Seen | UX-04, UX-09 |
| Monthly check-in | Net Worth; Investments | Record, replace a month | MonthlyCheckInView | MonthlySnapshot | InvestmentTests, BalanceValidationTests | Code only | UX-06, UX-07 |
| Investments | Net Worth; Settings | Add, edit, trade, delete, chart | InvestmentsView | Investment | InvestmentTests, InvestmentIntegrityTests | Seen; trade form: code only | UX-04, UX-06, UX-09, UX-15 |
| Loans & Debts | Reports; Net Worth; Settings | Set up, pay, correct balance, plan, delete | LoansDashboardView, LoanDetailView | LoanAccount, LoanPayment, LoanBalanceEvent, LoanRateChange | LiabilityMathTests, LiabilityIntegrationTests, ReleaseIntegrityTests, ReleaseMigrationTests | Code only | UX-06, UX-15, PER-01, PER-03, QA-11 |
| Lent & Borrowed | Home; Net Worth; Loans | Add, record repayment, delete | PersonalLendingView | PersonalDebt, PersonalDebtEntry | LiabilityIntegrationTests, MoneyMovementTests, ReleaseIntegrityTests | Code only | UX-06, UX-15, PER-01, FIN-07 |
| Splits | Home; transaction details; Settings | Split, settle, rename, delete | SplitsView | TransactionSplit, SplitPerson, SplitLedgerEntry | SplitTests, ReleaseIntegrityTests | List seen; forms: code only | UX-06, UX-15, FIN-01, FIN-02, PER-02 |
| Financial Inbox | Home; Today | Open, finish, discard | FinancialInboxView | InboxDraft, InboxDraftPurpose, pending Receipt | FinancialInboxTests, FinancialInboxIntegrationTests | Seen; entry details: code only | None |
| Receipt scan | Home; Quick Add; Transactions; Daily; Import | Capture, read, review, save, later | ReceiptReviewView | Receipt and image file | ReceiptParserTests, ReceiptServicesTests, ReceiptStorageTests | Code only; camera: device needed | UX-05, UX-13, UX-14 |
| Screenshot import | Home; Import | Choose, read, review, save | ScreenshotReviewView | MoneyTransaction, InboxDraft | ScreenshotExtractionTests, ScreenshotReviewTests, ScreenshotImportIntegrationTests | First screen seen; review: code only | None |
| Tally Voice | Home; Import; Shortcut | Speak or type, review, save | TallyVoiceView | MoneyTransaction, InboxDraft | VoiceParserTests, VoiceReviewTests, VoiceIntegrationTests, VoiceCaptureControllerTests | First screen seen; speech: device needed | None |
| Tally Tap | Shortcuts automation; Settings | Capture, map card, review | TallyTapReviewView, TallyTapSettingsView | Staged captures, InboxDraft | TallyTapStagingTests, TallyTapReviewTests, TallyTapIntegrationTests, PaymentCaptureFlowTests, PaymentCaptureValidationTests | Settings seen; capture: device needed | UX-06 |
| Statement import | Import | Read, check, match, add, delete | StatementPreviewView, StatementDetailView | ImportedStatement, StatementTransaction, ImportSession | StatementImportTests, StatementLayoutTests, StatementReviewTests, PhaseDImportTests | Import tab seen; statement screens: code only | UX-06, UX-10, PERF-01, PERF-04 |
| Reconciliation | Import; statement | Confirm, release a match | ReconciliationOverviewView | ReconciliationMatch, MerchantAlias | ReconciliationTests | Code only | None |
| CSV import | Import; Settings, Backup & Data | Map columns, preview, add | CSVImportView | MoneyTransaction, saved mapping | CSVTests, FuzzTests, ReleaseRegressionTests | Code only | UX-06, UX-10, UX-16, QA-08, QA-09 |
| Reports | Reports tab | Choose period, charts | ReportsView | Not stored | ReportCalculationTests, FinanceCalculationTests | Seen | UX-04, UX-16 |
| Insights | Reports | View, open subscriptions | InsightsView | Not stored | TallyInsightsTests | Seen | UX-16, FIN-05 |
| Tally Global | Reports | Rates, money sent abroad | TallyGlobalViews | ExchangeRate, Remittance | TallyGlobalTests | Seen | UX-04, UX-06, UX-15 |
| Money Wrapped | Reports | View, share | MoneyWrappedViews | Not stored | MoneyWrappedTests | Seen | None |
| Categories | Settings | Add, edit, reassign, delete | CategoriesView | SpendingCategory | RepositoryTests, PersistenceTests | Seen | UX-06, UX-16 |
| Payment methods | Settings | Add, set up several, deactivate, delete | PaymentMethodsView | PaymentMethod | RepositoryTests, CountedMonthAndAccountsTests | Seen | UX-06, UX-13, UX-16 |
| Backup and restore | Settings, Backup & Data | Export, encrypt, restore, clean up | DataManagementView | Backup file; all records | PhaseDBackupTests, PhaseEBackupTests, UpdateSafetyTests, ReleaseIntegrityTests | Seen; file sharing: device needed | UX-06, UX-16, PER-01 to PER-04, PER-09 |
| Delete All Data | Settings, Backup & Data | Type the word, delete | DataManagementView | Removes all records and images | PrivacyDataTests | Seen | UX-11 |
| App lock and privacy cover | Settings, Backup & Data | On or off, unlock | LockGate | AppSettings | PrivacyDataTests | Device needed | UX-12 |
| Family Sharing | Settings | Create, open, remove a snapshot | FamilySharingView | Encrypted file, saved snapshots | FamilySharingTests | First screen seen; sharing: device needed | UX-06, FIN-03, PA-11 |
| Onboarding | First launch; Settings | Go through, skip, reopen | OnboardingView | AppSettings | OnboardingTests, InstallReadinessTests | Seen | None |
| Currency and appearance | Settings | Choose | Settings, in place | AppSettings | PersistenceTests | Seen | None |
| App Shortcuts and Siri | Shortcuts, Siri, Spotlight | Open a screen | Root sheet | None | AppShortcutTests | Device needed | UX-17 |
| Widgets | Home and Lock Screen | View, open app | App | Shared glance data | TallyGlanceTests | Device needed | None |
| Apple Watch | Watch app and complication | View, note a payment | Financial Inbox | InboxDraft | WatchLinkTests | Device needed | None |
| Launch animation | App launch | None | Home | None | LaunchAnimationTests, LaunchAnimationUITests | Device needed for timing | None |
| Diagnostics | Settings | View, share, clear | DeveloperDiagnosticsView | Local log | DiagnosticsTests | Code only; the UI run could not open it | None |

## Whole journeys

| | Journey | Covered by |
|---|---|---|
| A | New person: guide, first entry, Home | `OnboardingTests`, simulator journey `AuditJourneyUITests` |
| B | Subscription paid, price changed, paused, resumed, cancelled | `ReleaseJourneyTests` |
| C | Upcoming bill paid, undone, paid again | `ReleaseJourneyTests` |
| D | Transfer between own accounts, undone | `ReleaseJourneyTests` |
| E | Card purchase, then the card is paid off | `ReleaseJourneyTests` |
| F | Expense made a bill, unlinked, linked again | `ReleaseJourneyTests`, `NavigationExperienceUITests` |
| G | The same payment from a statement and by hand | `StatementReviewTests`, `ReconciliationTests`, `CSVTests` |
| H | Update from an earlier version | [MIGRATION_VERIFICATION.md](MIGRATION_VERIFICATION.md) |
| I | Backup, new iPhone, restore | `PhaseEBackupTests`, `FinancialIntegrityTests`, `ReleaseIntegrityTests` |
| J | Offline | `InstallReadinessTests` (no request is made); the rest needs an iPhone in Airplane Mode |
| K | Net worth from stored records | `ReleaseJourneyTests`, `NetWorthOverviewTests` |
| L | Interrupted entry and receipt | `FinancialInboxIntegrationTests`, `QuickAddObligationTests`; closing the app mid-entry loses the entry |
