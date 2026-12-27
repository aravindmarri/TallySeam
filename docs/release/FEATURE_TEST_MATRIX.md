# Feature test matrix

Every feature of TallySeam 2.4.1, where it opens, what it stores and what checks it. Unit tests are in `TallySeam/Tests`,
simulator journeys in `TallySeamUITests`.

**The unit tests named here passed in Xcode with the corrections of 2.4.1** ([run 51645976857](https://github.com/aravindmarri/tallyseam/actions/runs/51645976857),
[PRODUCTION_AUDIT.md](PRODUCTION_AUDIT.md)). Results of the tests ending in `UITests` are in [PRODUCTION_AUDIT.md](PRODUCTION_AUDIT.md).

**Manual status** describes simulator pictures. *Seen* means they were looked at in 2.2.2 or 2.3, before the new design, and is no evidence for
2.4. *Seen in 2.4* means commit `79539ed`, *seen in 2.4.1* commit `c38e32f`. *Code only* means read, not seen running. *Device needed* means a simulator can't prove it.
Nothing here was tested by hand on an iPhone.

**Findings:** RA numbers are in [PRODUCTION_AUDIT.md](PRODUCTION_AUDIT.md), the others in [PRODUCTION_AUDIT_2.2.md](PRODUCTION_AUDIT_2.2.md).

| Feature | Entry point | Operations | Destination | Persistence | Tests | Manual status | Findings |
|---|---|---|---|---|---|---|---|
| Home summary, month or year | Home tab | Choose month or year, move, back to today, view totals | Home, in place | Reads transactions; the choice is in AppSettings | FinanceCalculationTests, CountedMonthAndAccountsTests, UIAuditFixTests, DashboardPeriodTests, YearDashboardUITests, AuditTourUITests | Seen in 2.4.1 | RA-30 |
| Today card, Daily Tally | Home, Today | Review day, close day, history, reminder | DailyReviewView, DailyCalendarView | DailyFinancialReview | TallyDailyTests, TallyDailyIntegrationTests, NavigationExperienceUITests | Card seen in 2.4.1; day review: code only; reminder: device needed | UX-04 |
| Tally Rings | Home, Today; Daily review | View rings, info | TallyRings screens | Worked out, not stored | TallyRingsTests, TallyRingsIntegrationTests | Seen in 2.4.1 | UX-04 |
| Tally Confidence | Home, Today | View score and next steps | TallyConfidenceDetailView | Worked out, not stored | TallyConfidenceTests, TallyConfidenceIntegrationTests | Seen in 2.4.1 | UX-04 |
| Achievements and streaks | Home, Today; Settings | View, share medal | TallyAchievementsView | TallyAchievementRecord | TallyAchievementsTests, TallyAchievementHistoryTests, TallyAchievementsIntegrationTests | Seen in 2.4.1 | UX-04, RA-30 |
| Catch Up | Home suggestion | Start, resume, postpone | Catch Up sheet | Session and preferences | TallyCatchUpTests, TallyCatchUpIntegrationTests | Code only | None |
| Daily allowance and reserves | Home; Budgets, Plan; Shortcut | View, set aside, edit, delete | Daily allowance details | SpendingReserve | TallyDailyAllowanceTests | Seen in 2.4.1 | UX-06, UX-08, RA-24 |
| Quick Add | Add button; Home; Shortcut | Add expense, income, transfer; repeat; undo; finish later | Quick Add sheet | MoneyTransaction, InboxDraft | QuickCaptureTests, QuickCaptureIntegrationTests, QuickAddMovementIntegrationTests, QuickAddObligationTests, QuickAddShowcaseUITests, ReleaseJourneyTests | Seen in 2.4.1, with wrong and very long amounts | UX-03, QA-01, QA-12, FIN-01, RA-08, RA-30 |
| Full Editor | Quick Add; transaction Edit; inbox | Add, edit, back to Quick Add | TransactionEditorView | MoneyTransaction | TransactionTests, TransactionCarryTests, QuickAddObligationTests, NavigationExperienceUITests | Seen in 2.4.1 | None |
| Transactions list | Transactions tab | Search, filter, open, edit, delete | TransactionDetailView | MoneyTransaction | TransactionTests, RepositoryTests, AuditCrawlUITests | Seen in 2.4.1 | UX-02, RA-10 |
| Transaction purpose | Transaction details; Full Editor | Set, change, clear | Purpose form | TransactionClassification | MoneyMovementTests, LiabilityIntegrationTests | Code only | None |
| Bill or subscription from a transaction | Transaction details | Convert, link, unlink | Sheet on the same transaction | RecurringBill, BillTerms | ObligationRulesTests, ObligationIntegrationTests | Code only | UX-06 |
| Recurring bills | Home; Settings | Add, edit, pay, pause, delete, history | BillsView, BillDetailView | RecurringBill, BillTerms | BillBudgetTests, ObligationIntegrationTests, ReleaseFindingsTests, ReleaseIntegrityTests, ReleaseRegressionTests | Seen in 2.4.1 | UX-04, UX-06, UX-15, QA-L1, QA-L2, QA-02 to QA-05, QA-07, RA-10 |
| Bill reminders | Settings | On or off, days before, time, details | iPhone notifications | App preferences | BillReminderTests, AppShortcutTests | Device needed | QA-L3 |
| Subscriptions | Settings; Insights | Add, change type, pause, resume | SubscriptionsView, bill details | SubscriptionLink, SubscriptionType | SubscriptionTypeTests | Seen in 2.4.1 | RA-10 |
| Budgets | Home; Settings; allowance | Add, edit, pause, delete, change month | BudgetsView | Budget | BillBudgetTests | Seen in 2.4.1 | UX-04, UX-06, UX-13, UX-16, FIN-06, PERF-05 |
| Savings goals | Budgets, Plan | Add, edit, contribute, withdraw, delete | GoalDetailView | SavingsGoal, GoalContribution | SavingsGoalsTests | List seen in 2.4.1; forms: code only | UX-04, UX-06, UX-15, RA-10 |
| Cash-flow forecast | Budgets, Plan | 3, 6 or 12 months; what-if | Forecast screen | Not stored | SavingsGoalsTests, ReleaseIntegrityTests | Seen in 2.4.1 | UX-01, FIN-04, RA-10, RA-29 |
| Tracked Net Worth | Home | View parts and history | NetWorthDetailView, then each part | MonthlySnapshot and live records | NetWorthOverviewTests, NavigationExperienceUITests | Seen in 2.4.1 with hidden amounts | UX-04, UX-09, RA-10 |
| Monthly check-in | Net Worth; Investments | Record, replace, correct or delete a month | MonthlyCheckInView | MonthlySnapshot | InvestmentTests, BalanceValidationTests, FeatureConnectionTests | Seen in 2.4.1 | UX-06, UX-07, RA-13 |
| Investments | Net Worth; Settings | Add, edit, trade, delete, chart | InvestmentsView | Investment | InvestmentTests, InvestmentIntegrityTests | Seen in 2.4.1 | UX-04, UX-06, UX-09, UX-15, RA-10 |
| Update Price | Investments, a holding | Type a price, preview, save | UpdatePriceView | Investment (price and date) | InvestmentPriceUpdateTests, RecordToolsUITests | Code only | None |
| Check Records | Loans & Debts, More | Check, open a finding, run again | CheckRecordsView | Nothing stored | LoanRecordCheckTests, RecordToolsUITests | Seen in 2.4.1 | None |
| Loans & Debts | Reports; Net Worth; Settings | Set up, pay, correct balance, plan, delete | LoansDashboardView, LoanDetailView | LoanAccount, LoanPayment, LoanBalanceEvent, LoanRateChange | LiabilityMathTests, LiabilityIntegrationTests, ReleaseIntegrityTests, ReleaseMigrationTests | List, loan and payment seen in 2.4.1; other forms: code only | UX-06, UX-15, PER-01, PER-03, QA-11, RA-10, RA-12 |
| Lent & Borrowed | Home; Net Worth; Loans | Add, record repayment, delete | PersonalLendingView | PersonalDebt, PersonalDebtEntry | LiabilityIntegrationTests, MoneyMovementTests, ReleaseIntegrityTests | Code only | UX-06, UX-15, PER-01, FIN-07, RA-10 |
| Splits | Home; transaction details; Settings | Split, settle, rename, delete | SplitsView | TransactionSplit, SplitPerson, SplitLedgerEntry | SplitTests, ReleaseIntegrityTests | List seen in 2.4.1; forms: code only | UX-06, UX-15, FIN-01, FIN-02, PER-02, RA-09, RA-10, RA-15 |
| Financial Inbox | Home; Today | Open, finish, discard | FinancialInboxView | InboxDraft, InboxDraftPurpose, pending Receipt | FinancialInboxTests, FinancialInboxIntegrationTests | Seen in 2.4.1; shared files in it seen too | None |
| Receipt scan | Home; Quick Add; Transactions; Daily; Import | Capture, read, review, save, later | ReceiptReviewView | Receipt and image file | ReceiptParserTests, ReceiptServicesTests, ReceiptStorageTests | Review of a shared receipt seen in 2.4.1; camera: device needed | UX-05, UX-13, UX-14, RA-06 |
| Screenshot import | Home; Import | Choose, read, review, save | ScreenshotReviewView | MoneyTransaction, InboxDraft | ScreenshotExtractionTests, ScreenshotReviewTests, ScreenshotRowsTests, ScreenshotImportIntegrationTests | Seen in 2.4.1 | None |
| Tally Voice | Home; Import; Shortcut | Speak or type, review, save | TallyVoiceView | MoneyTransaction, InboxDraft | VoiceParserTests, VoiceReviewTests, VoiceIntegrationTests, VoiceCaptureControllerTests | First screen seen in 2.4.1; speech: device needed | None |
| Tally Tap | Shortcuts automation; Settings | Capture, map card, review | TallyTapReviewView, TallyTapSettingsView | Staged captures, InboxDraft | TallyTapStagingTests, TallyTapReviewTests, TallyTapIntegrationTests, PaymentCaptureFlowTests, PaymentCaptureValidationTests | Settings seen in 2.4.1; capture: device needed | UX-06, RA-04 |
| Statement import | Import | Read, check, match, add, delete | StatementPreviewView, StatementDetailView | ImportedStatement, StatementTransaction, ImportSession | StatementImportTests, StatementLayoutTests, StatementReviewTests, StatementScaleTests, PhaseDImportTests, WholeJourneyUITests | Review of a statement seen in 2.4.1; matching and saved statement: code only | UX-06, UX-10, PERF-01, PERF-04, RA-05, RA-06, RA-11, RA-16, RA-25 |
| Reconciliation | Import; statement | Confirm, release a match | ReconciliationOverviewView | ReconciliationMatch, MerchantAlias | ReconciliationTests | Code only | None |
| CSV import | Import; Settings, Backup & Data | Map columns, preview, add | CSVImportView | MoneyTransaction, saved mapping | CSVTests, FuzzTests, ReleaseRegressionTests | Code only | UX-06, UX-10, UX-16, QA-08, QA-09, RA-31 |
| Learned names | Import, Saved Statements | View, forget one or all | LearnedNamesView | MerchantAlias | FeatureConnectionTests, ReconciliationTests | Code only | None |
| Sharing into TallySeam | Another app's share sheet; Financial Inbox | Share, review, later, remove | SharedItemsSheet, then the import for that file | Protected files, at most 7 days | ShareHandoverTests, SharedItemsTests, ShareUITests | List and reviews seen in 2.4.1; share sheet in another app: device needed | None |
| Reports | Reports tab | Choose period, charts | ReportsView | Not stored | ReportCalculationTests, FinanceCalculationTests | Seen in 2.4.1 | UX-04, UX-16, RA-14 |
| Insights | Reports | View, open subscriptions | InsightsView | Not stored | TallyInsightsTests | Seen in 2.4.1 | UX-16, FIN-05 |
| Tally Global | Reports | Rates, money sent abroad | TallyGlobalViews | ExchangeRate, Remittance | TallyGlobalTests | Seen in 2.4.1 | UX-04, UX-06, UX-15, RA-07, RA-17 |
| Money Wrapped | Reports | View, share | MoneyWrappedViews | Not stored | MoneyWrappedTests | List seen in 2.4.1; pages: seen in 2.3 or before | RA-13 |
| Categories | Settings | Add, edit, reassign, delete | CategoriesView | SpendingCategory | RepositoryTests, PersistenceTests | Seen in 2.4.1 | UX-06, UX-16 |
| Payment methods | Settings | Add, set up several, deactivate, delete | PaymentMethodsView | PaymentMethod | RepositoryTests, CountedMonthAndAccountsTests | Seen in 2.4.1 | UX-06, UX-13, UX-16 |
| Backup and restore | Settings, Backup & Data | Export, encrypt, restore, clean up | DataManagementView | Backup file; all records | PhaseDBackupTests, PhaseEBackupTests, UpdateSafetyTests, ReleaseIntegrityTests | Export seen in 2.4.1; restoring from a file: device needed | UX-06, UX-16, PER-01 to PER-04, PER-09, RA-27 |
| Delete All Data | Settings, Backup & Data | Type the word, delete | DataManagementView | Removes all records and images | PrivacyDataTests | Seen in 2.4.1 | UX-11, RA-03 |
| App lock and privacy cover | Settings, Backup & Data | On or off, unlock | LockGate | AppSettings | PrivacyDataTests | Device needed | UX-12 |
| Family Sharing | Settings | Create, open, remove a snapshot | FamilySharingView | Encrypted file, saved snapshots | FamilySharingTests, CardsAndFamilyUITests | First screen seen in 2.4.1; sharing: device needed | UX-06, FIN-03, PA-11, RA-02 |
| Getting Started | First launch; Settings | Quick or full setup, skip, go back, reopen | OnboardingView | Saved on the last page only: AppSettings, Budget, PaymentMethod, preferences | OnboardingTests, PersonalizationTests, InstallReadinessTests, PersonalizationUITests | Seen in 2.4.1 | RA-28 |
| Personal Profile | Settings | Name, include it when sharing | PersonalProfileView | Preferences on this iPhone, not in backups | PersonalizationTests, PersonalizationUITests | Seen in 2.4.1 | None |
| Statement Reminders | After an import; Settings | Choose a date, snooze, turn off | StatementFollowUps screens | Preferences on this iPhone, not in backups | StatementPredictionTests, StatementFollowUpCenterTests, PersonalizationUITests | Seen in 2.4.1; delivery: device needed | None |
| Currency, appearance and first day of the week | Settings | Choose | Settings, in place | AppSettings | PersistenceTests | Seen in 2.4.1 | None |
| App Shortcuts and Siri | Shortcuts, Siri, Spotlight | Open a screen | Root sheet | None | AppShortcutTests | Device needed | UX-17 |
| Add an Entry (Siri, Shortcuts) | Siri, Shortcuts, Action button; Settings | Say or pass an entry, review, record or finish later | TallyVoiceSheet | MoneyTransaction, InboxDraft | SiriSentenceTests, SiriEntryTests, SiriEntryUITests | Device needed | None |
| Widgets | Home and Lock Screen; Settings | View, open a screen, show or hide amounts | Daily Allowance, Tally Rings | Shared glance data | TallyGlanceTests, WidgetGlanceTests, WidgetRefreshTests, WidgetPrivacyRulesTests, WidgetFactsTests, WidgetsUITests | Small ones on the simulator's Home Screen seen in 2.4.1; medium and Lock Screen: preview only | RA-01 |
| Control Center buttons (iOS 18) | Control Center, Lock Screen, Action button | Open a screen | Quick Add, receipt camera, Daily review, Financial Inbox, Daily Allowance | None | WidgetEntryPointTests | Gallery seen in 2.4.1; the action: device needed | None |
| Apple Watch | Watch app and complications; Settings | View, note a payment, see what became of it | Financial Inbox | Protected files, then InboxDraft | WatchLinkTests, WatchDeliveryTests, WatchSettingsUITests | Seen in 2.4.1 on 40 and 49 mm; delivery: device needed | RA-01, RA-04, RA-13 |
| Smart Check-Ins | Home; Settings | Answer, later, dismiss, choose times and topics | CheckInSheet, SmartCheckInsView | App preferences | EngagementDecisionTests, EngagementCoordinatorTests, SmartCheckInsIntegrationTests, SmartCheckInsUITests | Notifications: device needed | None |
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
| G | The same payment from a statement and by hand | `StatementReviewTests`, `ReconciliationTests`, `CSVTests`; on screen until it is reconciled: `WholeJourneyUITests` |
| H | Update from an earlier version | [MIGRATION_VERIFICATION.md](MIGRATION_VERIFICATION.md) |
| I | Backup, new iPhone, restore | `PhaseEBackupTests`, `FinancialIntegrityTests`, `ReleaseIntegrityTests`; on screen with the file picker: `WholeJourneyUITests` |
| J | Offline | `InstallReadinessTests` (no request is made); the rest needs an iPhone in Airplane Mode |
| K | Net worth from stored records | `ReleaseJourneyTests`, `NetWorthOverviewTests` |
| L | Interrupted entry and receipt | `FinancialInboxIntegrationTests`, `QuickAddObligationTests`; closing the app mid-entry loses the entry |

## The ten people of the 2.4 audit

Followed through the code and the tests above. **None was played from start to end on a device or on the corrected build.**

| | Person | Result |
|---|---|---|
| A | First time | Skip leaves nothing behind. The region's currency: corrected (RA-28) |
| B | On a budget | $2,500.00 over 31 days gives $80.64. Paying a bill that was set aside no longer looks like overspending: corrected (RA-24) |
| C | Several cards | A card payment counts once. A return on a statement was read as a purchase: corrected (RA-05) |
| D | Family | The month could be wrong in another time zone: corrected (RA-02). Opening one's own file from Files was never confirmed |
| E | Investor | Purchases aren't spending; old prices show their date |
| F | With debt | Only principal lowers a loan. Paying part of a bill isn't tracked: a known limit |
| G | Private | Hidden amounts stay hidden in 2.4 pictures. Face ID, widgets and watch need a device |
| H | Existing customer | No change of the database in 2.4. The update was never tried on a device |
| I | Accessibility | The largest text was corrected (RA-30). VoiceOver was not tried |
| J | Ten years of records | Works. A large statement is compared in the background: corrected (RA-25) |
