# Architecture

## Overview

- **UI:** SwiftUI with an MVVM-style split. Views read live data with `@Query` and call repositories to change it.
  Form state and filtering live in pure value types (`TransactionDraft`, `TransactionFilter`), not in views.
- **Persistence:** SwiftData with a single local store. `cloudKitDatabase: .none` is set explicitly.
- **Dependency injection:** `AppContainer` (`@Observable`, `@MainActor`) holds `PersistenceService`, the repositories and
  `FinanceCalculationService`. It is injected with `.environment(...)`, and tests build their own in-memory containers.

```
View ──@Query──▶ SwiftData (read)
 │
 └─▶ Repository (TransactionRepository / ReferenceDataRepository) ──▶ ModelContext.save()
 │
 └─▶ FinanceCalculationService (pure, on TransactionRecord snapshots)
```

## Data model

| Model | Notes |
|---|---|
| `MoneyTransaction` | Lives in `Transaction.swift`. Renamed to avoid a clash with `SwiftUI.Transaction`. |
| `SpendingCategory` | Lives in `Category.swift`. Renamed to avoid the Objective-C `Category` typedef. |
| `PaymentMethod` | Stores only the last four digits, never a full number. Apple Pay can link to the card behind it. |
| `Receipt` | Image file in Application Support; the record holds only a relative path. |
| `RecurringBill` | An obligation only. It is never counted as spending. |
| `Budget`, `AppSettings` | `AppSettings` is a single row. |

- **Enums:** stored as raw `String` values with typed computed accessors.
- **Snapshots:** each model has a matching `Codable` `*Record` value type where needed. `TransactionRecord` is what calculations use.
- **Schema versioning:** `TallySeamSchemaV1`–`V14` plus `TallySeamMigrationPlan` (lightweight stages only). The latest
  version references the live models; an older version keeps a frozen copy of any model that changed after it
  (V1 freezes `MoneyTransaction`, V3 freezes `StatementTransaction`). A model that has shipped is never edited in
  place: add a field in a new version. Every upgrade is tested on an on-disk store written with the old schema
  ([release/MIGRATION_VERIFICATION.md](release/MIGRATION_VERIFICATION.md)).
  | Version | Change |
  |---|---|
  | 1.0.0 | Initial models |
  | 2.0.0 | `MoneyTransaction.countedMonth` (count in another month) |
  | 3.0.0 | Statement import tables (new models only) |
  | 4.0.0 | `StatementTransaction.runningBalance` |
  | 5.0.0 | `Investment`, `MonthlySnapshot` (new models only) |
  | 6.0.0 | Split expenses: `SplitPerson`, `TransactionSplit`, `SplitLedgerEntry` (new models only) |
  | 7.0.0 | Subscription types (new models only) |
  | 8.0.0 | Momentum: `DailyFinancialReview` (no amounts) |
  | 9.0.0 | Momentum: `InboxDraft` (unfinished entries in the Financial Inbox) |
  | 10.0.0 | Momentum: `TallyAchievementRecord` (facts only, no amounts) |
  | 11.0.0 | Momentum Part 2: `SpendingReserve`, `SavingsGoal`, `GoalContribution`, `ExchangeRate`, `Remittance` (new models only) |
  | 12.0.0 | Tally Liabilities: `TransactionClassification`, `LoanAccount`, `LoanPayment`, `LoanBalanceEvent`, `LoanRateChange`, `PersonalDebt`, `PersonalDebtEntry` (new models only; `MoneyTransaction` unchanged) |
  | 13.0.0 | `InboxDraftPurpose`: the purpose, loan or person of a Finish Later draft, kept until the draft is finished or discarded (new model only) |
  | 14.0.0 | `BillTerms`: pays automatically, reminders off, start, trial end and cancelled dates of a bill or subscription (new model only) |
- **Fixed identifiers:** bundle ID `io.github.aravindmarri.tallyseam`, store file `Application Support/Store/TallySeam.store`,
  backup tag `TallySeam-Backup` (the tag used by early builds is still read).

## Financial rules

1. **Money storage:** amounts are `Int64` minor units using ISO 4217 exponents (JPY 0, KWD 3, others 2).
   Conversions go through `Decimal`, and money is never stored as a `Double`. Charts may convert to `Double` only for plotting.
2. **Direction:** amounts are always non-negative magnitudes, and `transactionType` gives the direction. `isRefund` reverses the
   amount within its bucket: a refunded expense lowers expenses, and a reversed income lowers income.
3. **What counts:** only `income` and `expense` count toward cash flow. `transfer` and `adjustment` never do.
4. **Credit cards:** a purchase on a card is an `expense`, counted on the day of the purchase. Paying the card bill is a `transfer`
   from the bank account to the card, so it isn't counted again. The editor warns when an expense looks like a card payment and
   offers a one-tap switch to Transfer. It never changes the data without the user's action.
5. **Date ranges:** ranges include their start and exclude their end, and are built with the user's `Calendar`.
   Calculations use `transactionDate`, never `createdAt`.
6. **Currencies:** summaries include only the selected currency. Other currencies are counted and reported as excluded, never converted.
7. **Net cash flow:** income minus expenses. It is never presented as a balance or net worth.
8. **Bills and receipts:** neither is ever summed as spending. A bill counts once, through its recorded payment
   ([TRANSACTIONS.md](TRANSACTIONS.md)).
9. **Purposes:** a transaction counts by its type until the person confirms a purpose for it. A confirmed purpose can take it
   out of spending or income (money lent or borrowed, a transfer between own accounts, a reimbursement) or count only part of
   it (a loan payment counts its interest and charges, not its principal). Budgets and Daily Allowance count a loan payment
   in full. The rules are in [LIABILITIES.md](LIABILITIES.md).

## Statement import and reconciliation

Full rules: [STATEMENT_IMPORT.md](STATEMENT_IMPORT.md).

```
Files picker ─▶ StatementImportService ─▶ DocumentFormatDetector
                   │                         ├─ PDFStatementReader (PDFKit text, Vision OCR for scanned pages)
                   │                         ├─ PlainTextDocumentReader
                   │                         └─ CSVParser ─▶ CSVImportView (column mapping)
                   ▼
             StatementPreview  (DocumentClassifier, StatementHeaderExtractor, StatementLineParser)
                   │  Save & Find Matches
                   ▼
StatementRepository ─▶ ImportedStatement / StatementTransaction / ReconciliationMatch
        │                 ▲
        │                 └── StatementReconciliationService (pure, deterministic scoring)
        ├─ review: confirm · reject · create · skip · undo · bulk · pair transfers
        └─ StatementBalanceValidator ─▶ verdict (verified / differences / not proven)
```

- **No double counting:** statement models are never summed. Income and spending come only from `MoneyTransaction`. A
  statement line counts only once it is confirmed against, or turned into, a transaction. Card payments and own-account
  transfers become one `transfer` transaction, which can be backed by one line on each account's statement.
- **User approval:** matching only proposes. Transactions are created, and amounts changed, only by explicit user actions,
  each in one all-or-nothing save with undo. Dates are never overwritten by posting dates.
- **Reconciled** means every line is reviewed and the statement's balance is verified by `StatementBalanceValidator`.
- **On-device assistance:** `StatementDescriptionAssisting` has a rule-based implementation used everywhere, and an
  optional Apple Intelligence implementation (iOS 26, `FoundationModels`, availability-gated, off by default). Model answers
  are checked (`DescriptionAnswerParser`) and only ever suggest a merchant name, a category from the user's own list and an
  explanation. They never compute totals or change records.
- **Performance:** matching computes day numbers and merchant keys once and compares each line only with transactions
  within the date reach (binary search). PDF pages are read and OCR'd one at a time.
- **Privacy:** documents are read from the picker's security-scoped URL into memory and not copied. Only the last four
  digits of account numbers are kept, and PDF passwords are never stored. Statement data is included in encrypted
  backups, and can be deleted separately while transactions are kept.

## Data safety

- **Category delete:** deleting a category that is in use requires a reassignment (move to a category of the same kind, or leave
  uncategorized). Budgets for the deleted category are deactivated, not deleted.
- **Payment method delete:** a payment method with history can only be deactivated, so past records keep it.
- **Transaction delete:** deleting a transaction always asks for confirmation. Duplicating opens an unsaved draft.
- **Store errors:** on a store-open failure the app shows an error. It never resets the store.
- **Amount cap:** one amount is at most `CurrencyMath.maximumMinorUnits` (10^13 minor units) where it enters the app:
  typing, CSV, statements, receipts and backups. Models clamp stored amounts into 0...cap when they become values, so rows
  stored before the cap still work; the stored data is not rewritten and there is no schema change. Totals use
  `addingClamped` and `clampedSum` (`Utilities/MoneyLimits.swift`), which stop at ±`Int64.max` instead of trapping.
- **Restore:** `BackupService` shortens over-long text, brings amounts above the cap down to it, then validates the whole
  payload, including every section, before anything is written. Receipt images must pass `BackupImageCheck` (JPEG, at most
  25 MB and 4096 px a side) or are left out. Everything is added in one save; on failure the context is rolled back and
  images written so far are deleted. Restore only adds. Backups from a newer file or payload version are refused.
- **Delete All Data:** every delete and the default inserts happen in one save, rolled back on failure, so nothing is
  deleted unless everything is. The app-lock setting is kept; other settings reset. Image files are removed after the save,
  and any left over are removed at the next launch.

## Launch animation

`App/LaunchAnimation.swift` plays once per process (`LaunchSplashGate`), on a cold launch only, and never in the Debug screenshot
mode or over the startup error screen. `LaunchSplashHost` shows the app at once and puts the animation above it: the icon's T drawn
with `Shape` and `trim` (`StitchedTShape`, `SeamLineShape`, using the icon script's measurements, checked by
`tools/tests/test_launch_logo.py`), then the name and tagline. It dissolves once the reveal (about 0.85 s) is done and the app
has appeared; a tap skips it. With Reduce Motion, or when opening the store took over 0.3 s (the store opens in `App.init`,
before the first frame, so any slow start is spent on the static launch screen), the finished logo fades in instead of being
drawn. While it shows, the app underneath is hidden from VoiceOver, and `LockGate` holds its first automatic Face ID prompt
until it has gone (`launchAnimationVisible` environment value), so the prompt's privacy cover never cuts into it; the app is
locked throughout. The decisions are in `LaunchSplashRules` and unit-tested. The static launch screen
(`TallySeam/Info.plist`, merged with the generated keys) is the `LaunchBackground` colour the animation starts on, so there is no
flash. The lock, the privacy cover and onboarding sit underneath it as before; only the timing of the first prompt changes.

## Getting started guide

`Features/Onboarding` shows two steps (welcome, "How do you usually pay?") in place of the tabs, inside the lock. `OnboardingDecision`
runs once at launch, after seeding: the guide opens by itself only when the `onboarding.completed` flag (UserDefaults) is unset and
the store holds nothing the user made (transactions, payment methods, bills, budgets, receipts, statements, investments,
check-ins, split people, own categories, or an enabled lock). Seeded categories, settings and subscription types don't count. An
existing user gets the flag set. Finishing or skipping sets it too. The payment step reuses active methods, turns inactive ones back
on and creates only missing types, so repeating it adds nothing. Settings → Getting Started reopens it. No schema change.

## Bill reminders

`Services/BillReminders.swift`. `BillReminderPlanner` is pure: for each active bill it takes the next due date and the ones after it
(walking forward past an unpaid old date), up to 3 per bill within 120 days, at the chosen time 0, 1, 2, 3 or 7 days before, and keeps
the 60 soonest (iOS allows 64 pending). By default a reminder has no bill name or amount, and bills due the same day share one.
`BillReminderService` replaces every pending notification whose id starts with `bill-reminder.` on each refresh, so a paid, edited,
paused or deleted bill never leaves a stale reminder. `RootTabView` refreshes when any bill changes and when the app becomes active;
the Settings section refreshes when a choice changes. Each refresh also removes delivered reminders that no longer apply
(`BillReminderPlanner.staleDelivered`): all of TallySeam's when reminders are off, detailed ones when details are off or
their bill is deleted, paused or paid, and the shared one when no active bill is left. Other apps' notifications are never
touched. Choices live in UserDefaults (off by default). Permission is requested only when the user turns reminders on. No
schema change.

## Diagnostics

`Services/Diagnostics` is separate from financial data. `DiagnosticsService` (injected as `AppLogger`, shared instance by default) checks
the user's choice and writes under one lock; `LocalLogStore` keeps JSON Lines files; `DiagnosticPrivacyFilter` allows only catalog
events; `CrashDiagnosticsService` listens to MetricKit only while wanted; `DiagnosticExportService` validates and zips. It starts before
the database and adds no SwiftData models. At launch, `performLaunchMaintenance()` runs off the main thread, even when
diagnostics are off: it applies the 7-day and 5 MB limits and deletes a leftover export. See [DIAGNOSTICS.md](DIAGNOSTICS.md).

## Future: split transactions

A parent transaction holds the total, and child `TransactionSplit` rows (category, amount) add up to it.
Category totals will come from the children, while cash flow counts the parent once.

## Momentum Part 2 (Phases 11–20)

- **Pure services, thin views.** Each feature has a pure, synchronous service that takes record snapshots and returns
  a report (`DailyAllowanceService`, `TallyInsightsService`, `SavingsPlanService`, `TallyGlobalService`,
  `MoneyWrappedService`, `FamilySharingService`), tested with synthetic data and timed at 1k/10k/50k records.
  Repositories own SwiftData writes and backup sections; views only fetch, call and display.
- **No invented money.** Every amount is a sum of recorded minor units, a user-typed amount or rate, or a clearly
  labelled projection (forecasts, conversions). The optional on-device language model receives facts without numbers
  and its reply is dropped if it contains a digit or currency symbol.
- **Records stay separate from plans.** Reserves, goals, contributions, rates and family snapshots never create or
  change a transaction. Only "Record Money Sent" creates expenses, in the same save as its own row.
- **Extensions.** `Shared/` (glance data, watch link) and `SharedUI/` (widget views) compile into the app, the widget
  extension, the watch app and its complications. The extensions build in CI as separate schemes but are not embedded
  until the maintainer's App Group and profiles exist.
- **Home.** `HomeTodaySection` owns the Daily Tally, Rings, Inbox, Catch-Up and Confidence models and refreshes them
  on any save; `HomeTodayCard` renders one compact card.

## Tally Liabilities and transaction purposes

Full design: [LIABILITIES.md](LIABILITIES.md).

- **One event, linked rows.** A loan payment is one `MoneyTransaction`. Its purpose (`TransactionClassification`) and
  its breakdown (`LoanPayment`) are rows that point at it. Totals are a projection over records
  (`LedgerReporting.reportingRecords`, after `SplitMath.personalRecords`), in two modes: spending for reports and cash
  plan for budgets and Daily Allowance. Nothing is stored as a total.
- **Pure services.** `LoanMath` (balance as of a day, totals, history), `LoanAmortization`, `ExtraPaymentSimulator`,
  `RepaymentPlanner`, `ClassificationAdvisor`, `DebtInsights`, `TransactionExplainer` and `NetWorthStatement` take
  record snapshots and return values. They import only Foundation.
- **One writer.** `LiabilityRepository` owns every write to the seven tables, one save per action with rollback on
  error. `TransactionRepository`, `BillRepository`, the inbox and statement review call it before their own save when
  a transaction or bill is edited or deleted, so links change in the same save.
- **Views.** `Features/Liabilities/`. `@ReportingLedger` and `@FullLedger` wrap the queries a screen needs, so totals
  update when a purpose or breakdown changes. Entry points are Settings, Reports, the net worth card and a
  transaction's own screen; there is no new tab.
- **Backup.** `BackupLiabilityData` is the optional `liabilities` section: validated before anything is written,
  restored add-only.
