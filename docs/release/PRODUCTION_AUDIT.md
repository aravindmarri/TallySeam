# Production audit: 2.2, for release 2.2.1

Audited: `main` at `39908e98f4a6f529a1bf492cfb79a5b242e9263e` (tag `v2.2`, schema 14.0.0), 22 December 2026.
Corrections: branch `release/2.2-production-audit`, version 2.2.1, no database change.

## How it was checked

- Six independent reviews of the code: money, saved data, bills and journeys, screens and accessibility, speed, privacy and the App Store.
- A reference ledger worked out by a separate program ([FINANCIAL_RECONCILIATION.md](FINANCIAL_RECONCILIATION.md)).
- The app's own tests on the simulator, new tests for each confirmed defect, and simulator screenshots.
- "Read" means the code was followed by hand. Nothing here was run on a physical iPhone.

| Severity | Found | Fixed in 2.2.1 | Left |
|---|---|---|---|
| P0 | 1 | 1 | None |
| P1 | 16 | 15 | PA-01 |
| P2 | 40 | 34 | FIN-06, UX-12, PERF-03, PERF-04, PERF-06, PERF-08 |
| P3 | 19 | 8 | FIN-08, QA-14, PER-10, UX-14, UX-15, UX-16, UX-17, PERF-09, PERF-10, PA-12, PA-13 |

P0: loss of data in ordinary use. P1: must be right before release. P2: should be right. P3: small.

## Findings

### PER-01 · P0 · Some edits to lent or borrowed money made later backups impossible to restore

- **Feature:** Loans & Debts, Backup. **Where:** `Services/LiabilityRepository.swift` (update, delete entry, transaction edits), `Services/LiabilityBackup.swift`
- **Steps:** Lend 100.00, record 80.00 repaid, edit the amount lent to 50.00, export a backup, import it on a new iPhone. Three more edits led to the same state: deleting an added amount, moving the linked transaction past the due date, changing the currency.
- **Expected:** The edit is refused, or the backup restores. **Actual in 2.2:** The edit was saved and the app said the backup was saved. Restore refused the whole file.
- **Cause:** Editing did not enforce the rules that restore checks, and restore is all or nothing. **Effect:** Everything in the backup was unreachable, not only the debt. Permanent if the iPhone was lost.
- **Correction:** The edits are refused with a reason. Restore accepts such debts, so backups already made by 2.0 to 2.2 open. Export checks its own file and warns.
- **Test:** `ReleaseIntegrityTests`: four edit tests and `testABackupWrittenWithAnOverpaidDebtStillOpens`. **Status:** Fixed

### FIN-01 · P1 · A split settlement received in Quick Add counted as income

- **Feature:** Quick Add, Splits. **Where:** `Services/MoneyMovement.swift`
- **Steps:** Split 100.00 with Alex; record Alex's 50.00 as Income, Split settlement.
- **Expected:** Income 0, Alex owes 0. **Actual in 2.2:** Income 50.00, Alex still owes 50.00.
- **Cause:** The purpose was a label only; Settle Up decides the balance. **Effect:** Income and the balance owed were wrong.
- **Correction:** The purpose is no longer offered for money received. Settle Up records it.
- **Test:** `MoneyMovementTests`. **Status:** Fixed

### FIN-02 · P1 · An expense already reduced by a loan or a reimbursement could also be split

- **Feature:** Splits. **Where:** `Services/SplitRepository.swift`
- **Steps:** Split a 662.77 loan payment whose interest is 100.00.
- **Expected:** Refused. **Actual in 2.2:** Spending rose from 100.00 to 331.39.
- **Cause:** Only the opposite order was guarded. **Effect:** Wrong spending in every report.
- **Correction:** Splitting is refused with a reason. Removing a split is always allowed.
- **Test:** `ReleaseIntegrityTests.testALoanPaymentOrAReimbursedExpenseCannotBeSplit`. **Status:** Fixed

### PER-02 · P1 · Restore put an old split back on a transaction already on the iPhone

- **Feature:** Restore. **Where:** `Services/SplitRepository.swift`
- **Steps:** Export, remove a split, edit the expense, import.
- **Expected:** Existing data is unchanged. **Actual in 2.2:** The old split returned with its old amounts.
- **Cause:** Splits were restored without checking who added the transaction. **Effect:** A balance owed that no longer exists.
- **Correction:** Splits are restored only for transactions added by that restore.
- **Test:** `ReleaseIntegrityTests.testRestoringNeverPutsAnOldSplitBack`. **Status:** Fixed

### PER-03 · P1 · A card tracked as a loan was lost on restore when its payment method had been deleted

- **Feature:** Restore, Loans. **Where:** `Services/ReferenceDataRepository.swift`, `Services/LiabilityBackup.swift`
- **Steps:** Track a card as a loan, delete the card, export, import on a new iPhone.
- **Expected:** The loan is restored. **Actual in 2.2:** The loan and its history were skipped.
- **Cause:** Deleting left a dangling reference; restore refused it. **Effect:** A debt disappeared.
- **Correction:** Deleting clears the reference; restore clears an unknown card and keeps the loan.
- **Test:** `ReleaseIntegrityTests.testACardLoanSurvivesTheDeletionOfItsCard`. **Status:** Fixed

### PER-04 · P1 · A monthly check-in on the Japanese calendar made the backup impossible to restore

- **Feature:** Check-in, Backup. **Where:** `Services/InvestmentCalculations.swift`, `Utilities/DateUtilities.swift`
- **Steps:** Set the iPhone calendar to Japanese, check in, export, import.
- **Expected:** The backup restores. **Actual in 2.2:** The month was stored as year 8, and restore refused the file.
- **Cause:** Stored months used the device's calendar. **Effect:** Same data-loss class as PER-01, for few people.
- **Correction:** Stored months are Gregorian on every calendar.
- **Test:** `ReleaseIntegrityTests.testStoredMonthsAndExportsIgnoreTheDeviceCalendar`. **Status:** Fixed

### PER-05 · P1 · A failed save could be written later, so a retry saved twice

- **Feature:** Splits, investments, budgets, categories, settings. **Where:** Every repository without a rollback (also reported as PERF-02)
- **Steps:** Fill the storage, record a settle-up, see the error, free space, record it again.
- **Expected:** One entry. **Actual in 2.2:** Two entries.
- **Cause:** The failed change stayed pending in the shared context. **Effect:** Duplicated money after a rare error.
- **Correction:** One shared `saveOrRollBack()` used by every save.
- **Test:** Existing repository tests. A failing disk was not reproduced; the fix was read, not observed. **Status:** Fixed

### PER-06 · P1 · The update from 2.0 and 2.1 had no migration test

- **Feature:** Migration. **Where:** `Tests/`
- **Steps:** Search the tests for schema 12 and 13 stores.
- **Expected:** Every upgrade is tested. **Actual in 2.2:** None existed.
- **Cause:** Missing tests; no defect was found. **Effect:** The update most people will take was unproven.
- **Correction:** Tests write 12.0.0 and 13.0.0 stores with loans, debts, bills and drafts and open them in the current version. A damaged store is shown to be left untouched.
- **Test:** `ReleaseMigrationTests` (4). **Status:** Fixed

### QA-01 · P1 · Choosing another bill kept the first bill's amount and name

- **Feature:** Quick Add, full editor. **Where:** `Features/QuickCapture/QuickCaptureModel.swift`, `TransactionEditorView.swift`
- **Steps:** Quick Add, Bill, Already Set Up, change Rent to Phone.
- **Expected:** 60.00, Phone. **Actual in 2.2:** 1,500.00 named Rent, recorded against Phone.
- **Cause:** The form could not tell its own values from typed ones. **Effect:** A wrong payment on a wrong bill.
- **Correction:** Values the form filled in are replaced; typed ones stay.
- **Test:** `ReleaseRegressionTests.testChoosingAnotherBill…`. **Status:** Fixed

### QA-02 · P1 · A one-time bill stayed finished after its payment was deleted

- **Feature:** Bills. **Where:** `Services/TransactionRepository.swift`, `BillRepository.swift`
- **Steps:** Pay a one-time bill, delete the payment.
- **Expected:** Owed again. **Actual in 2.2:** Finished, no reminder.
- **Cause:** Deleting did not look at the bill. **Effect:** A forgotten bill.
- **Correction:** Deleting makes it owed again.
- **Test:** `ReleaseRegressionTests.testDeletingAOneTimeBillsPayment…`. **Status:** Fixed

### QA-03 · P1 · Deleting a bill's latest payment skipped a month

- **Feature:** Bills. **Where:** `Services/BillRepository.swift`
- **Steps:** Bill due Dec 28: pay, delete, pay again.
- **Expected:** Next due Jan 28. **Actual in 2.2:** Next due Feb 28 with one payment.
- **Cause:** The due date stayed where the deleted payment had moved it. **Effect:** A missed bill.
- **Correction:** The due date goes back when that payment had moved it. The delete question says so. Nothing is guessed when the schedule changed since.
- **Test:** `ReleaseRegressionTests`, `ReleaseIntegrityTests.testDeletingAnOlderPaymentLeavesTheDueDate`. **Status:** Fixed

### UX-01 · P1 · Paying a bill raised the forecast

- **Feature:** Cash-Flow Forecast. **Where:** `Services/SavingsPlan.swift`
- **Steps:** Open the forecast before and after paying this month's rent.
- **Expected:** The same projection. **Actual in 2.2:** The balance rose by the rent, in every month.
- **Cause:** This month counted only bills still ahead. **Effect:** An over-optimistic plan.
- **Correction:** Bills paid this month stay in this month.
- **Test:** `ReleaseIntegrityTests.testPayingABillLeavesTheForecastUnchanged`. **Status:** Fixed

### UX-02 · P1 · Transaction rows were unreadable at the largest text sizes

- **Feature:** Accessibility. **Where:** `Components/TransactionRow.swift`
- **Steps:** Text size AX5, open Transactions.
- **Expected:** Name and full amount. **Actual in 2.2:** "Cor…" and an amount split between its digits.
- **Cause:** A fixed one-line row. **Effect:** The main list was unusable with large text.
- **Correction:** Name and amount go under each other and the amount stays on one line.
- **Test:** `PhaseFAccessibilityTests`, largest-text simulator tour. **Status:** Fixed

### PERF-01 · P1 · A long statement froze its screen

- **Feature:** Statement review. **Where:** `Features/Import/StatementDetailView.swift`
- **Steps:** Open a 200-line statement with 12 statements saved.
- **Expected:** Responds at once. **Actual in 2.2:** About 1 to 12 seconds for each update (measured on a copy of the lookup, not on an iPhone).
- **Cause:** Every line looked through every saved match. **Effect:** The app looked hung.
- **Correction:** Suggestions are grouped once per update.
- **Test:** `ReleaseScreenRuleTests.testSuggestionsForALongStatement…`, `ReleasePerformanceTests`. **Status:** Fixed

### PA-01 · P1 · The published privacy policy is older than the app

- **Feature:** Website. **Where:** `site/privacy.html`
- **Steps:** Settings, Privacy, Privacy Policy.
- **Expected:** The policy for this version. **Actual in 2.2:** The 6 December text, without voice, Tally Tap or Family Sharing.
- **Cause:** The website is published by hand. **Effect:** A guideline 5.1.1(i) risk.
- **Correction:** The text is updated in the repository. **The maintainer must run "Publish website (manual)" after the merge.**
- **Test:** `check_app_store.py`. **Status:** **Open: maintainer**

### PA-02 · P1 · Review notes left out most features and were wrong about notifications

- **Feature:** App Store. **Where:** `appstore/review_notes.txt`
- **Steps:** Read the notes.
- **Expected:** Every feature described. **Actual in 2.2:** Loans, voice, goals and more were missing.
- **Cause:** Written for 1.6. **Effect:** A guideline 2.3.1 risk.
- **Correction:** Rewritten for this version.
- **Test:** `check_app_store.py`. **Status:** Fixed

### PA-04 · P1 · The App Store screenshots showed the 1.6 interface

- **Feature:** App Store. **Where:** `appstore/screenshots/`
- **Steps:** Compare with the app.
- **Expected:** The current screens. **Actual in 2.2:** The old Home and Reports.
- **Cause:** Not replaced since 8 December. **Effect:** A guideline 2.3 risk.
- **Correction:** Replaced with images from the 2.2 simulator runs; these six screens look the same in 2.2.1.
- **Test:** `check_app_store.py` (size and format). **Status:** Fixed

### QA-L1 · P2 · A bill on the 29th, 30th or 31st drifted after February

- **Feature:** Bills, loans. **Where:** `Services/BillSchedule.swift`
- **Steps:** Bill due Jan 30; pay January and February.
- **Expected:** March 30. **Actual in 2.2:** March 31, and the 28th in some loan cases.
- **Cause:** The day was not stored. **Effect:** Wrong due dates and reminders.
- **Correction:** The day is kept in a field monthly and yearly bills did not use, so the database is unchanged. "Always on the last day of the month" is a choice.
- **Test:** `ReleaseIntegrityTests`: six month-end tests. **Status:** Fixed

### QA-L2 · P2 · A smaller payment silently finished the period

- **Feature:** Bills. **Where:** `Services/BillRepository.swift`, `ObligationRepository.swift`
- **Steps:** Pay 100.00 of a 150.00 bill.
- **Expected:** The person is told. **Actual in 2.2:** The bill moved on without a word.
- **Cause:** Partial payments are not tracked. **Effect:** A remainder forgotten.
- **Correction:** A clear question names the remainder and the next due date. Cancel saves nothing.
- **Test:** `ReleaseIntegrityTests.testASmallerPaymentIsAskedAbout…`. **Status:** Fixed

### QA-L3 · P2 · A tapped reminder opened the app, not the bill

- **Feature:** Reminders. **Where:** `App/TallySeamAppShortcuts.swift`, `BillsView.swift`
- **Steps:** Tap a bill reminder.
- **Expected:** The bill. **Actual in 2.2:** Home.
- **Cause:** The tap was not handled. **Effect:** Extra searching.
- **Correction:** The tap opens the bill once the app is unlocked and nothing else is open. The notification still carries no name or amount.
- **Test:** `AppShortcutTests`; the tap itself needs an iPhone. **Status:** Fixed

### QA-04 · P2 · No "already paid" question after a late payment

- **Feature:** Bills. **Where:** `Services/BillSchedule.swift`
- **Steps:** Bill due Dec 1, paid Dec 20, recorded again.
- **Expected:** Asked. **Actual in 2.2:** Paid twice.
- **Cause:** The check stopped near the next due date. **Effect:** Duplicate payment.
- **Correction:** Also asked when a payment lies within a day and nothing is due.
- **Test:** `ReleaseRegressionTests.testASecondPaymentOnTheSameDay…`. **Status:** Fixed

### QA-05 · P2 · Payments of a deleted bill could never be linked again

- **Feature:** Bills. **Where:** `Services/BillRepository.swift`
- **Steps:** Delete a paid bill, create it again, link the payment.
- **Expected:** Linked. **Actual in 2.2:** Refused.
- **Cause:** A dead link counted as a link. **Effect:** Lost history.
- **Correction:** A deleted bill counts as no link.
- **Test:** `ReleaseRegressionTests.testAPaymentOfADeletedBill…`. **Status:** Fixed

### QA-07 · P2 · A one-time bill stayed finished when its payment became income

- **Feature:** Bills. **Where:** `Services/TransactionRepository.swift`
- **Steps:** Edit the payment's type to Income.
- **Expected:** Owed again. **Actual in 2.2:** Finished.
- **Cause:** Same as QA-02. **Effect:** A forgotten bill.
- **Correction:** Same fix.
- **Test:** `ReleaseRegressionTests.testAOneTimeBillsPaymentThatBecomesIncome…`. **Status:** Fixed

### QA-08 · P2 · CSV import missed a spoken entry that posted later

- **Feature:** CSV. **Where:** `Services/CSVTransactionService.swift`
- **Steps:** Voice entry Dec 21, bank row Dec 22.
- **Expected:** Duplicate found. **Actual in 2.2:** Counted twice.
- **Cause:** Voice entries were left out of the date window. **Effect:** Duplicate spending.
- **Correction:** Included.
- **Test:** `ReleaseRegressionTests.testAVoiceEntryMatches…`. **Status:** Fixed

### QA-09 · P2 · Importing TallySeam's own CSV changed currencies (also PER-08)

- **Feature:** CSV. **Where:** `Services/CSVTransactionService.swift`
- **Steps:** Export 3,000 yen, import as USD.
- **Expected:** Yen. **Actual in 2.2:** 3,000.00 dollars.
- **Cause:** The Currency column was ignored. **Effect:** Wrong money.
- **Correction:** The column is read; a currency TallySeam doesn't support is refused.
- **Test:** `ReleaseRegressionTests.testReimportingAnExport…`. **Status:** Fixed

### QA-10 · P2 · Unlinking and linking a late payment moved the bill twice

- **Feature:** Bills. **Where:** `Services/ObligationRepository.swift`
- **Steps:** Due Dec 1, paid Dec 20, unlink, link.
- **Expected:** Jan 1. **Actual in 2.2:** Feb 1.
- **Cause:** Unlink kept the date. **Effect:** A skipped month.
- **Correction:** Unlinking puts the period back.
- **Test:** `ReleaseRegressionTests.testUnlinkingAndRelinking…`. **Status:** Fixed

### QA-11 · P2 · Skipping a loan's reminder left the loan a period behind

- **Feature:** Loans. **Where:** `Services/BillRepository.swift`
- **Steps:** Skip This Payment.
- **Expected:** Both move. **Actual in 2.2:** Only the bill moved.
- **Cause:** Two dates, one updated. **Effect:** Conflicting dates.
- **Correction:** Both move in one save.
- **Test:** `ReleaseRegressionTests.testSkippingALoansReminder…`. **Status:** Fixed

### QA-12 · P2 · Add Another offered bills as they were before the save

- **Feature:** Quick Add. **Where:** `QuickCaptureModel.swift`
- **Steps:** Pay a one-time bill, Add Another.
- **Expected:** Not offered. **Actual in 2.2:** Offered.
- **Cause:** The list was not reloaded. **Effect:** Confusion.
- **Correction:** Reloaded.
- **Test:** `ReleaseRegressionTests.testAddAnother…`. **Status:** Fixed

### QA-15 · P2 · A free trial was due on its start date

- **Feature:** Subscriptions. **Where:** `Services/TransactionComposition.swift`
- **Steps:** Trial ends Jan 20, date left alone.
- **Expected:** Due Jan 20. **Actual in 2.2:** Due today.
- **Cause:** The trial end was not used. **Effect:** A false overdue mark.
- **Correction:** The trial end is the default due date.
- **Test:** `ReleaseRegressionTests.testAnUnpaidTrial…`. **Status:** Fixed

### FIN-03 · P2 · A family snapshot showed a different budget figure

- **Feature:** Family Sharing. **Where:** `Services/FamilySharing.swift`
- **Steps:** Share budgets with a loan payment recorded.
- **Expected:** 662.77, as in Budgets. **Actual in 2.2:** 100.00.
- **Cause:** Different counting rule. **Effect:** Conflicting figures.
- **Correction:** The same rule as Budgets.
- **Test:** `LedgerReconciliationTests`. **Status:** Fixed

### FIN-04 · P2 · The forecast counted loan payments twice

- **Feature:** Forecast. **Where:** `Services/SavingsPlan.swift`
- **Steps:** Record payments, then turn on the reminder.
- **Expected:** 662.77 a month. **Actual in 2.2:** 1,325.54.
- **Cause:** Older payments had no bill. **Effect:** A too pessimistic plan.
- **Correction:** Payments of a loan with a reminder count as bills.
- **Test:** `ReleaseIntegrityTests.testLoanPaymentsRecordedBefore…`. **Status:** Fixed

### FIN-05 · P2 · A false price increase on a loan bill

- **Feature:** Insights. **Where:** `Services/TallyInsights.swift`
- **Steps:** Two equal payments, one with a breakdown.
- **Expected:** No increase. **Actual in 2.2:** "100.00 to 662.77".
- **Cause:** It compared reduced amounts. **Effect:** A wrong insight.
- **Correction:** Paid amounts are compared.
- **Test:** `ReleaseIntegrityTests.testAnEqualPayment…`. **Status:** Fixed

### FIN-06 · P2 · A new budget limit also changes past months

- **Feature:** Budgets, allowance. **Where:** `Features/Budgets/BudgetsView.swift`
- **Steps:** Carry-over on; change this month's budget.
- **Expected:** Last month's limit stays. **Actual in 2.2:** Last month uses the new limit.
- **Cause:** One row holds the limit for every month. **Effect:** Carry-over can be wrong. It is off by default.
- **Correction:** The editor says it. A history of limits needs a database change.
- **Test:** None. **Status:** Disclosed, see KNOWN_LIMITATIONS

### FIN-07 · P2 · Net worth rose when money was lent

- **Feature:** Net Worth. **Where:** `Services/NetWorthOverview.swift`
- **Steps:** Check in, then lend 500.00.
- **Expected:** Unchanged, or a note. **Actual in 2.2:** 500.00 higher, no note.
- **Cause:** Cash is from the check-in; debts are live. **Effect:** A misleading total for up to a month.
- **Correction:** The screen says money moved since the check-in.
- **Test:** `NetWorthOverviewTests`. **Status:** Fixed

### PER-07 · P2 · CSV export wrote other calendars' years

- **Feature:** CSV. **Where:** `Services/CSVTransactionService.swift`
- **Steps:** Buddhist calendar, export.
- **Expected:** 2026-09-21. **Actual in 2.2:** 2569-09-21.
- **Cause:** Device calendar. **Effect:** Unusable dates.
- **Correction:** Gregorian dates.
- **Test:** `ReleaseIntegrityTests.testStoredMonths…`. **Status:** Fixed

### PER-09 · P2 · A restored loan came back without its payments, unmentioned

- **Feature:** Restore. **Where:** `Services/LiabilityBackup.swift`
- **Steps:** Export, delete a loan, import.
- **Expected:** A clear note. **Actual in 2.2:** A generic count.
- **Cause:** Restore adds only what is missing. **Effect:** An overstated debt.
- **Correction:** The summary names how many loans need their balance checked.
- **Test:** `ReleaseIntegrityTests.testARestoredLoan…`. **Status:** Fixed

### UX-03 · P2 · Quick Add's bottom bar covered the form at the largest text

- **Feature:** Accessibility. **Where:** `QuickCaptureView.swift`
- **Steps:** AX5 with the keyboard up.
- **Expected:** The form is usable. **Actual in 2.2:** Only the amount was visible.
- **Cause:** Unlimited text size in the bar. **Effect:** Hard to use.
- **Correction:** The bar's text size is limited and Later becomes an icon.
- **Test:** Largest-text simulator tour. **Status:** Fixed

### UX-04 · P2 · Other amounts broke between digits at the largest text

- **Feature:** Accessibility. **Where:** Net Worth, Bills, Budgets, Home
- **Steps:** AX5.
- **Expected:** Whole numbers. **Actual in 2.2:** "$18,500.0" / "0".
- **Cause:** Two-line amounts. **Effect:** Misreading an amount.
- **Correction:** Amounts shrink on one line; bill and budget rows stack.
- **Test:** `PhaseFAccessibilityTests`, simulator tour. **Status:** Fixed for money; chart height and the period menu remain

### UX-05 · P2 · Swiping a receipt review closed lost the photo

- **Feature:** Receipts. **Where:** `ReceiptReviewView.swift`
- **Steps:** Import, take a photo, swipe down.
- **Expected:** It stays. **Actual in 2.2:** Lost.
- **Cause:** No guard. **Effect:** Lost work.
- **Correction:** Only Save, Save for Later or Discard closes it.
- **Test:** Read; needs a device check. **Status:** Fixed

### UX-06 · P2 · Forms closed on a swipe and lost typing

- **Feature:** 25 forms. **Where:** `Components/AdaptiveRow.swift` (`keepsTyping`)
- **Steps:** Type in a form, swipe down.
- **Expected:** It stays open. **Actual in 2.2:** Closed.
- **Cause:** No guard. **Effect:** Lost typing.
- **Correction:** A changed form stays open; Cancel closes it.
- **Test:** Read; needs a device check. **Status:** Fixed

### UX-07 · P2 · A blank check-in saved zeros

- **Feature:** Check-in. **Where:** `InvestmentsView.swift`
- **Steps:** Save an empty check-in.
- **Expected:** Not possible. **Actual in 2.2:** Zeros recorded.
- **Cause:** Blank meant 0. **Effect:** A false net worth.
- **Correction:** At least one balance is needed, and blanks are named as 0.
- **Test:** `ReleaseScreenRuleTests`. **Status:** Fixed

### UX-08 · P2 · "Budget used up" when over budget

- **Feature:** Daily Allowance. **Where:** `DailyAllowanceViews.swift`
- **Steps:** Spend 900.00 over.
- **Expected:** "Over budget". **Actual in 2.2:** "900.00 Budget used up".
- **Cause:** The sign was dropped. **Effect:** Misreading.
- **Correction:** The headline says it.
- **Test:** `TallyDailyAllowanceTests`. **Status:** Fixed

### UX-09 · P2 · Investments showed 0.00 while Net Worth showed the check-in

- **Feature:** Investments. **Where:** `InvestmentsView.swift`
- **Steps:** Check in with investments, no holdings.
- **Expected:** The same amount. **Actual in 2.2:** 0.00.
- **Cause:** Two sources. **Effect:** Conflicting figures.
- **Correction:** The check-in amount and its month are shown.
- **Test:** Simulator tour. **Status:** Fixed

### UX-10 · P2 · An import's result could be lost

- **Feature:** Import. **Where:** `ImportCenter.swift`
- **Steps:** Import the only CSV file.
- **Expected:** A result. **Actual in 2.2:** Its message had no screen left to appear on.
- **Cause:** The message belonged to a list that emptied. **Effect:** Uncertainty, repeat imports.
- **Correction:** The Import tab shows it.
- **Test:** Read; needs a device check. **Status:** Fixed

### UX-11 · P2 · Delete All Data did not name what it deletes

- **Feature:** Settings. **Where:** `DataManagementView.swift`
- **Steps:** Read the text.
- **Expected:** Loans, goals and more named. **Actual in 2.2:** Not named.
- **Cause:** Older text. **Effect:** An uninformed deletion.
- **Correction:** Rewritten.
- **Test:** `check_sources.py`. **Status:** Fixed

### UX-12 · P2 · The app lock clears an unsaved entry, untold (also PERF-07)

- **Feature:** App lock. **Where:** `DataManagementView.swift`
- **Steps:** Lock on, type, leave the app.
- **Expected:** The person knows. **Actual in 2.2:** Not mentioned.
- **Cause:** Privacy by design. **Effect:** Lost typing.
- **Correction:** The setting says so.
- **Test:** Read. **Status:** Disclosed

### UX-13 · P2 · Low contrast text

- **Feature:** Accessibility. **Where:** Payment methods, paused budgets, receipt badges
- **Steps:** Look at the rows.
- **Expected:** Readable. **Actual in 2.2:** Pale teal on white.
- **Cause:** Secondary text inside a tinted button. **Effect:** Hard to read.
- **Correction:** Plain rows and the theme's text colours.
- **Test:** Simulator tour. **Status:** Fixed

### PERF-03 · P2 · Every save recalculates all of Home

- **Feature:** Speed. **Where:** `Features/Dashboard/`
- **Steps:** Save with 50,000 transactions.
- **Expected:** No pause. **Actual in 2.2:** About 2 to 3 seconds of work in tests at 50,000; not noticeable at 1,000.
- **Cause:** Everything is worked out live. **Effect:** A pause for very large histories only.
- **Correction:** None before release.
- **Test:** Performance tests. **Status:** Open, see KNOWN_LIMITATIONS

### PERF-04 · P2 · Matching a large statement has no progress

- **Feature:** Statements. **Where:** `StatementReconciliationService.swift`
- **Steps:** 300 lines near 1,000 transactions.
- **Expected:** Progress. **Actual in 2.2:** A pause of about a second.
- **Cause:** Runs on the main thread. **Effect:** A short freeze.
- **Correction:** None before release: the faster scorer was not proven identical.
- **Test:** Performance tests. **Status:** Open, see KNOWN_LIMITATIONS

### PERF-05 · P2 · Home and Budgets stayed on the old month after midnight

- **Feature:** Home, Budgets. **Where:** `DashboardViewModel.swift`, `BudgetsView.swift`
- **Steps:** Leave it open over December 31.
- **Expected:** January. **Actual in 2.2:** December.
- **Cause:** The month was set once. **Effect:** A new expense seemed missing.
- **Correction:** The month follows unless another was chosen.
- **Test:** `ReleaseScreenRuleTests.testHomeFollowsTheNewMonth`. **Status:** Fixed

### PERF-06 · P2 · Totals use the old time zone until the app restarts

- **Feature:** Travel. **Where:** `Services/FinanceCalculationService.swift`
- **Steps:** Fly with the app open, record a purchase.
- **Expected:** The local day. **Actual in 2.2:** The old zone's day until relaunch.
- **Cause:** The calendar is read at launch. **Effect:** A purchase near midnight can sit in another month until relaunch. Stored data is right.
- **Correction:** None before release.
- **Test:** None. **Status:** Open, see KNOWN_LIMITATIONS

### PERF-08 · P2 · Many screens load every transaction

- **Feature:** Speed. **Where:** Transactions, Reports
- **Steps:** Search 50,000 transactions.
- **Expected:** Smooth. **Actual in 2.2:** Work on each key.
- **Cause:** Simple queries. **Effect:** Very large histories only.
- **Correction:** None before release.
- **Test:** `ReleasePerformanceTests`. **Status:** Open, see KNOWN_LIMITATIONS

### PA-03 · P2 · The App Store description was for 1.6

- **Feature:** App Store. **Where:** `description.txt`
- **Steps:** Read it.
- **Expected:** Current. **Actual in 2.2:** No loans, voice or goals.
- **Cause:** Old text. **Effect:** Guideline 2.3.
- **Correction:** Rewritten.
- **Test:** `check_app_store.py`. **Status:** Fixed

### PA-05 · P2 · The privacy policy left out some records

- **Feature:** Website. **Where:** `site/privacy.html`
- **Steps:** Read it.
- **Expected:** Complete. **Actual in 2.2:** Loans, goals, drafts missing.
- **Cause:** Old text. **Effect:** Guideline 5.1.1.
- **Correction:** Completed; publishing is PA-01.
- **Test:** `check_app_store.py`. **Status:** Fixed

### PA-06 · P2 · "Makes no network requests" was too absolute

- **Feature:** Website, app. **Where:** `site/`, `SettingsView.swift`
- **Steps:** Compare with Tally Voice.
- **Expected:** Exact. **Actual in 2.2:** iOS can fetch speech files after a tap.
- **Cause:** Old text. **Effect:** A false claim.
- **Correction:** Reworded.
- **Test:** Read. **Status:** Fixed

### PA-07 · P2 · No message when the camera is refused

- **Feature:** Receipts. **Where:** `ReceiptScannerView.swift`
- **Steps:** Refuse the camera, tap Take Photo.
- **Expected:** A message. **Actual in 2.2:** None from the app.
- **Cause:** No check. **Effect:** A dead end.
- **Correction:** A message with Open Settings.
- **Test:** `ReleaseScreenRuleTests.testARefusedCamera…`. **Status:** Fixed

### PA-08 · P2 · Release documents described 1.6

- **Feature:** Documents. **Where:** `docs/`
- **Steps:** Read them.
- **Expected:** Current. **Actual in 2.2:** 1.6.
- **Cause:** Not updated. **Effect:** A wrong submission.
- **Correction:** Updated.
- **Test:** Read. **Status:** Fixed

## P3

| ID | Finding | What was done | Status |
|---|---|---|---|
| FIN-08 | Daily Tally shows money lent as "Spent" | It shows what was recorded; documented | Open, wording |
| FIN-09 | A rate change inside a promotion ended the promotional rate early | The change waits for the promotion's end | Fixed |
| FIN-10 | "This Year" on February 28 compared with one day less | Same calendar day | Fixed |
| FIN-11 | A day was an hour too long where clocks change at midnight | Days meet exactly | Fixed |
| QA-06 | The bill screen did not ask about a payment already recorded | Same question as Quick Add | Fixed |
| QA-13 | "Record anyway" stayed answered after the name changed | Asked again | Fixed |
| QA-14 | Finish Later drops "Counts in" another month | Needs a database change | Open, KNOWN_LIMITATIONS |
| QA-16 | A simulator journey looked for an old button and its failure was hidden | Finds the button by identifier; a failed journey now fails the run | Fixed |
| PER-10 | Backup text, app-lock save, CSV sign for transfers, no retry button | Text and app-lock save fixed | Partly |
| UX-14 | A pending receipt in the Import tab does nothing when tapped | It opens from the Financial Inbox | Open |
| UX-15 | Some forms have no second-tap guard | Suspected only, never reproduced | Open |
| UX-16 | "1 transactions" and "(s)" | Most corrected | Partly |
| UX-17 | A shortcut may not open over a form | Suspected; needs an iPhone | Open |
| PERF-09 | A large restore blocks the screen | One save, nothing half-written | Open |
| PERF-10 | Settings relied on autosave | App lock is saved at once | Partly |
| PA-10 | The build check ignored two privacy strings | Checked | Fixed |
| PA-11 | A sealed family file could stay in temporary storage | Cleared at launch | Fixed |
| PA-12 | blogs.aravindmarri.com sends an incomplete certificate chain | Server setting | **Open: maintainer** |
| PA-13 | A Tally Tap capture can be dropped after the clock is set back | Very rare | Open |

## Checked and correct

- Money is whole minor units everywhere, with clamped sums; transfers and card repayments count nowhere; currencies are never mixed.
- One entry can't be saved twice by a repeated tap or a retry.
- The database is never recreated or deleted when it can't be opened.
- Backups: AES-256-GCM, PBKDF2 with 600,000 rounds. A wrong password or a damaged file changes nothing. Restoring twice adds nothing.
- No network code, analytics or third-party packages. Speech is recognized on the iPhone only. The app lock covers sheets and shortcuts.
- The privacy manifest and permission texts match the code. Demo data is in debug builds only.
- Pull request #35 (2.1.1) holds nothing that is missing from `main`: only a changelog heading and an older version number.
