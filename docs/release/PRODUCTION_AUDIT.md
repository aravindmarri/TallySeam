# Production audit: 2.4, for release 2.4.1

Audited: `main` at `72acd944813e70b56560bc9b419a7dceb4be94f0` (tag `v2.4`, schema 14.0.0), 24 December 2026.
Corrections: version 2.4.1, no database change. The first part of this page is the audit; "Settled after the audit" is the work that followed. **`v2.4` does not contain them.**
The audit before this one is [PRODUCTION_AUDIT_2.2.md](PRODUCTION_AUDIT_2.2.md). Its results are history, not evidence for 2.4.

## How it was checked

- The code was read: every money service, backup, lock, statements, sharing, widgets, watch and nearly every screen. Some
  small parts were only skimmed: the Money Wrapped pages, the achievements screens, the Catch Up session, diagnostics.
- The unit tests that need no Apple framework ran on Linux, against stand-ins for SwiftUI and SwiftData. That finds wrong
  results, not what Xcode or an iPhone would do differently.
- Xcode compiled the corrected code on GitHub's Macs and ran every unit test there.
- **Nothing was run on a physical iPhone or Apple Watch.**

| Test run | Code | Found | Passed | Failed | Skipped | Cancelled | Blocked |
|---|---|---:|---:|---:|---:|---:|---:|
| Xcode 26.6, iPhone 17 Pro, iOS 26.5 simulator ([run 51501668105](https://github.com/aravindmarri/tallyseam/actions/runs/51501668105)) | `d5d4808`, same files as `v2.4` | 2,169 | 2,169 | 0 | 0 | 0 | 0 |
| The same tests in the TestFlight run ([run 51505348863](https://github.com/aravindmarri/tallyseam/actions/runs/51505348863)) | `v2.4` | 2,169 | 2,169 | 0 | 0 | 0 | 0 |
| The unsigned device archive in run 51501668105 | same | 1 job | 0 | 0 | 0 | 1 | 0 |
| Xcode 26.6, iPhone 17 Pro, iOS 26.5 simulator ([run 51518549959](https://github.com/aravindmarri/tallyseam/actions/runs/51518549959)) | **with the corrections** | 2,191 | 2,191 | 0 | 0 | 0 | 0 |
| XCTest on the oldest iOS those Macs have, 26.2 ([run 51521637732](https://github.com/aravindmarri/tallyseam/actions/runs/51521637732)) | with the corrections | 2,047 | 2,047 | 0 | 0 | 0 | 0 |
| The same simulator, last code ([run 51539924341](https://github.com/aravindmarri/tallyseam/actions/runs/51539924341)) | 2.4.1, `0200cf3` | 2,191 | 2,191 | 0 | 0 | 0 | 0 |
| The unsigned device archive, last code ([run 51539924341](https://github.com/aravindmarri/tallyseam/actions/runs/51539924341)) | 2.4.1, `0200cf3` | 1 job | 1 | 0 | 0 | 0 | 0 |
| The unsigned device archive ([run 51518549959](https://github.com/aravindmarri/tallyseam/actions/runs/51518549959)) | with the corrections | 1 job | 1 | 0 | 0 | 0 | 0 |
| **Final app code:** Xcode 26.6, iPhone 17 Pro, iOS 26.5 simulator ([run 51645976857](https://github.com/aravindmarri/tallyseam/actions/runs/51645976857)) | 2.4.1, `62cf193` | 2,238 | 2,238 | 0 | 0 | 0 | 0 |
| **Final app code:** the unsigned device archive, all five parts (same run) | 2.4.1, `62cf193` | 1 job | 1 | 0 | 0 | 0 | 0 |
| **Corrected screen tests:** design, privacy, Quick Add, sharing cards, largest text ([run 51642868823](https://github.com/aravindmarri/tallyseam/actions/runs/51642868823)) | 2.4.1, `85f577c` | 24 | 24 | 0 | 0 | 0 | 0 |
| The new setup in the same run, stopped by the time limit | 2.4.1, `85f577c` | 7 | 2 | 0 | 0 | 5 | 0 |
| **Corrected screen tests:** the whole new setup, Home for someone's goals, profile, statement reminders ([run 51661455186](https://github.com/aravindmarri/tallyseam/actions/runs/51661455186)) | 2.4.1, `3e84a5c` | 7 | 6 | 1 | 0 | 0 | 0 |
| **Every main screen at the largest text and the first journeys**, smallest iPhone ([run 51658090903](https://github.com/aravindmarri/tallyseam/actions/runs/51658090903)); it stops at the first failure | 2.4.1, `3e84a5c` | 3 | 2 | 1 | 0 | 0 | 0 |
| **Cards, Family Sharing and Apple Watch settings** ([run 51642865921](https://github.com/aravindmarri/tallyseam/actions/runs/51642865921)); receipts and check-ins after them ran into the time limit | 2.4.1, `85f577c` | 9 | 5 | 4 | 0 | 0 | 0 |
| Every Apple Watch screen, 40 and 49 mm ([run 51643607051](https://github.com/aravindmarri/tallyseam/actions/runs/51643607051)) | 2.4.1, `90139ee` | 14 screens | 14 | 0 | 0 | 0 | 0 |
| Linux, stand-ins, during the audit | with the first corrections | 1,912 | 1,903 | 7 | 0 | 0 | 2 |
| Python checks of the repository tools | with the corrections | 203 | 203 | 0 | 0 | 0 | 0 |
| Every area and nine journeys on the simulator ([run 51518555818](https://github.com/aravindmarri/tallyseam/actions/runs/51518555818)) | 2.4.1, `c38e32f` | 9 | 8 | 1 | 0 | 0 | 0 |
| Every area and the journeys, smallest iPhone and iPhone 17 Pro ([run 51539933416](https://github.com/aravindmarri/tallyseam/actions/runs/51539933416)) | 2.4.1, `0200cf3` | 12 | 11 | 1 | 0 | 0 | 0 |
| The new setup, profile and statement reminders ([run 51588294931](https://github.com/aravindmarri/tallyseam/actions/runs/51588294931)) | 2.4.1, `ed9245a`, same app code | 7 | 6 | 1 | 0 | 0 | 0 |
| Year page and record tools again, tests corrected ([run 51550502001](https://github.com/aravindmarri/tallyseam/actions/runs/51550502001)) | 2.4.1, `cbf1d4e`, same app code | 13 | 13 | 0 | 0 | 0 | 0 |
| Loans, investments, bills, subscriptions, deleting, store pictures ([run 51539930193](https://github.com/aravindmarri/tallyseam/actions/runs/51539930193)) | 2.4.1, `0200cf3` | 17 | 16 | 1 | 0 | 0 | 0 |
| Widgets, Siri, sharing, year page, record tools ([run 51521637732](https://github.com/aravindmarri/tallyseam/actions/runs/51521637732)) | 2.4.1, `c38e32f` | 40 | 38 | 2 | 0 | 0 | 0 |
| Screen checks of Home, privacy, check-ins and design ([run 51521597698](https://github.com/aravindmarri/tallyseam/actions/runs/51521597698)) | 2.4.1, `c38e32f` | 46 | 34 | 5 | 0 | 7 | 0 |
| The same ([run 51513075249](https://github.com/aravindmarri/tallyseam/actions/runs/51513075249)) | `v2.4` | 46 | 34 | 3 | 0 | 9 | 0 |
| Screen tests, 10 chosen ones ([run 51485741082](https://github.com/aravindmarri/tallyseam/actions/runs/51485741082)) | `79539ed`, older than `v2.4` | 10 | 8 | 2 | 0 | 0 | 0 |

Rows with a commit before the last one are the audit's own results and stay here as history.

The 7 Linux failures and the 2 blocked tests (one class crashes) are the same without the corrections, and pass in Xcode. They
need parts of Apple's frameworks that Linux doesn't have. The sixteen screen test failures were
read as coming from the tests, not from the app: how a test types, an order of Home from 2.3, an old name in Money Wrapped, rows that were not scrolled into view, a
tap in the middle of the screen that opened a row (twice, the same journey), a picture in Photos that the test could not open, a slow simulator, and a reminder whose time had passed before iOS was allowed to send it. So
sharing from Photos and the arrival of a reminder were still unproven then. They stay unproven until rows 5 and 6 of [DEVICE_RELEASE_CHECKLIST.md](DEVICE_RELEASE_CHECKLIST.md) are done on an iPhone. The tests were
corrected without removing a check. The cancelled ones ran into the time limit of the Mac. The seven tests of the new setup were
among them. They ran later: six passed, and the seventh typed 2500 before the 4050.00 that was already there, so the budget became
25,004,050.00 and the daily allowance, correctly, 806,582.25. All of them were corrected. The one failure on the final code is a tap on a switch that the busy simulator missed (its recording shows it); the same steps passed twice in that test, and the test now checks the switch. The other failure held the Add button, and the simulator ended the hold as a tap (also recorded); the test now holds it again. Of the four in Cards, Family Sharing and Apple Watch settings, two compared a password with the dots that its field shows, one stopped scrolling too early in Settings, and one saw one new card where two were expected; its recording is damaged, so whether the tap was missed isn't proven. The ones that ran again on the final code are in the table; the others are repeated with the release.

| Severity | Found | Fixed in 2.4.1 | Left |
|---|---:|---:|---|
| P0 | 0 | 0 | None found |
| P1 | 5 | 1, and RA-20 and RA-21 with the release | RA-22 (signed build) and RA-23 (device tests). Neither is a fault of the app's code |
| P2 | 9 | 8 | None. RA-26 was settled in the repository settings |
| P3 | 21 | 21 | None in the app. The blog's server (RA-33) is the maintainer's |

P0: data loss, exposed amounts, wrong totals with real consequences. P1: blocks a release. P2: important. P3: small.

"Fixed, tested" means a test fails without the correction or checks it directly, on Linux. "Fixed, unseen" means that the code
was type-checked, but nobody has looked at the screen.

## Fixed: P1

### RA-05 · P1 · A return on a card statement was read as a purchase

- **Feature:** Statement import. **Where:** `Services/StatementParsing.swift`
- **Steps:** Import a card statement with -25.00 under "Purchases".
- **Expected:** Money back. **Actual:** A purchase of 25.00, so spending was 50.00 too high once added. The review shows each line first.
- **Cause:** The section heading won over the minus sign. **Correction:** A negative amount among purchases is money back.
- **Test:** `ReleaseAuditTests.testAReturnAmongTheCardsPurchasesIsMoneyBack`. **Status:** Fixed, tested

## Fixed: P2

### RA-01 · P2 · Widgets and Apple Watch showed no figures with a Buddhist or Japanese calendar

- **Feature:** Widgets, Apple Watch. **Where:** `Shared/TallyGlance.swift`
- **Steps:** Set the iPhone's calendar to Buddhist, open TallySeam, look at a widget.
- **Expected:** Today's allowance. **Actual:** The day was written with the year 2569 and compared with 2026, so it never matched.
- **Cause:** The day was formatted with the person's calendar. **Correction:** Stored days always use the Gregorian calendar.
- **Test:** `ReleaseAuditTests.testTheWidgetsFollowAnIPhoneWithAnotherCalendar`. **Status:** Fixed, tested

### RA-02 · P2 · A family snapshot could name the wrong month in another time zone

- **Feature:** Family Sharing. **Where:** `Services/FamilySharing.swift`, `Features/Family/FamilySharingViews.swift`
- **Steps:** Share March from New York, open the snapshot in Los Angeles.
- **Expected:** March, with the same due days. **Actual:** February, and bills due a day early.
- **Cause:** The start of the month was shown in the reader's time zone. **Correction:** The month and days are the sender's.
- **Test:** `ReleaseAuditTests.testAFamilySnapshotNamesTheSendersMonthAndDaysEverywhere`. **Status:** Fixed, tested

### RA-03 · P2 · Delete All Data could say everything was deleted while waiting files remained

- **Feature:** Delete All Data. **Where:** `Services/BackupService.swift`, `SharedItemsCenter.swift`, `WatchBridge.swift`,
  `PaymentCaptureCenter.swift`, `TallyGlanceBuilder.swift`, `SharedImport/ShareHandover.swift`, `Features/Settings/DataManagementView.swift`
- **Steps:** Make one waiting file (a shared receipt, a watch payment, widget data) impossible to delete, then delete all data.
- **Expected:** The app says what is left. **Actual:** "All data was deleted."
- **Cause:** Errors from deleting those files were dropped. **Correction:** Each step reports back. The app names what is left and
  offers to try again.
- **Test:** `ReleaseAuditTests.testDeleteAllDataNeverClaimsSuccessWhileWaitingFilesRemain`, `testRemovingWaitingFilesSaysWhetherTheyAreGone`.
  **Status:** Fixed, tested

### RA-06 · P2 · Printed dates were refused with an Islamic, Persian, Hebrew or Indian calendar

- **Feature:** Statement import, receipts. **Where:** `Services/StatementParsing.swift`, `Services/ReceiptParserService.swift`
- **Steps:** Use one of those calendars on the iPhone and read a statement line dated 31 January.
- **Expected:** January 31. **Actual:** The date was refused, or checked against another calendar's months.
- **Cause:** The day and month were checked with the person's calendar. **Correction:** Printed dates are Gregorian.
- **Test:** `ReleaseAuditTests.testPrintedDatesAreReadWithEveryCalendar` (fails without the correction). **Status:** Fixed, tested

### RA-07 · P2 · An exchange rate could not be typed where the decimal separator is a comma

- **Feature:** Tally Global. **Where:** `Models/TallyGlobal.swift`, `Features/Global/TallyGlobalViews.swift`
- **Steps:** Set the region to Germany, add the rate 83.25.
- **Expected:** The rate is saved. **Actual:** The number pad has a comma and no point, a comma was refused, and Save stayed off.
- **Cause:** Only a point was accepted. **Correction:** In those regions a comma is read as the point. Elsewhere "1,234" is still refused.
- **Test:** `ReleaseAuditTests.testARateCanBeTypedWithTheCommaOfTheNumberPad`. **Status:** Fixed, tested

### RA-18 · P2 · A page of a scanned statement that couldn't be read was left out without a word

- **Feature:** Statement import. **Where:** `Services/DocumentReading.swift`, `Services/StatementParsing.swift`, `Features/Import/StatementPreviewView.swift`
- **Steps:** Import a PDF with two pages where text recognition fails on the second.
- **Expected:** The review names the page. **Actual:** The page's payments were missing. Only a balance that didn't add up could show it.
- **Cause:** The error was treated as an empty page. **Correction:** The page is listed, and the balance can't count as proven without it. Blank pages are fine.
- **Test:** `ReleaseAuditTests.testAStatementWithAnUnreadPageIsNeverComplete` (passes on Linux),
  `DocumentReadingTests.testAPageThatCannotBeReadIsReported` (passes in Xcode). **Status:** Fixed, tested

## Fixed: P3

| ID | Feature | Steps, and what happened | Cause and correction | Files | Test and status |
|---|---|---|---|---|---|
| RA-04 | Apple Watch, Tally Tap | Open TallySeam while a waiting payment can't be read yet (iPhone locked): the payment was deleted | A read error was treated as damage. The file is kept and read next time | `WatchCaptureStaging.swift`, `TallyTapStaging.swift` | `testAWaitingPaymentThatCannotBeReadRightNowIsKept`. Fixed, tested |
| RA-08 | Quick Add | Choose a bill in EUR, then repeat a favorite in USD: the currency changed and the amount was lost | The bill's currency stayed behind. It is put back when the bill is left | `QuickCaptureModel.swift` | `QuickAddObligationTests` (3 checks fail without it). Fixed, tested |
| RA-09 | Splits | Alex owes 20 EUR and nothing in USD: the list said "settled" | Only the main currency was looked at. Every currency is listed | `SplitCalculations.swift`, `SplitsView.swift` | `testMoneyOwedInAnotherCurrencyIsNotSettled`. Fixed, tested |
| RA-10 | Transactions, Bills, Subscriptions, Splits, Investments, Net Worth, Loans, Lent & Borrowed, Goals, Forecast, CSV import | When the database can't be read, these showed an empty list or 0.00. Saving could replace a split, and an import could add duplicates | The read error was dropped. They say that records can't be read right now, and those two don't save | Those views, `ReportingLedger.swift`, `RootTabView.swift` | `DesignSystemUITests` extended for Transactions, not run. Fixed, unseen |
| RA-11 | Statement import | Correct a statement's balance and tap Save with the keyboard still up: the correction was lost | The value was taken only when the field was left. It is taken while typing | `StatementPreviewView.swift` | No test. Fixed, unseen |
| RA-12 | Loan estimates | A payment below the interest was explained as "10000" instead of $100.00 | Cents were printed. The amount is formatted | `LoanAmortization.swift`, loan views | `testAPaymentBelowTheInterestIsExplainedInMoney`. Fixed, tested |
| RA-13 | Largest text | Monthly check-in fields, watch status rows and the Money Wrapped page were cut off or crowded. Amounts in Savings Goals and Tally Global broke in the middle ("$1,800.0" and "0"), the period in Reports was cut off, and "Copy Passphrase" broke inside the word | Fixed rows. They stack, amounts stay on one line, and the page has room below | `ReportsView.swift`, `SavingsGoalsViews.swift`, `TallyGlobalViews.swift`, `FamilySharingViews.swift`, `InvestmentsView.swift`, `WatchPhoneViews.swift`, `MoneyWrappedViews.swift` | Goals, Tally Global and Reports: fixed, seen on the smallest iPhone. The others: fixed, unseen |
| RA-35 | VoiceOver | "More" beside each row of Home's "Finish Setting Up", and the options of a catch-up session, could be read as an unnamed button | On iOS 26 a name set only on the menu can be lost. It is on the label too | `HomePersonalization.swift`, `CatchUpSessionView.swift` | The screen audit counts unnamed buttons. Fixed, unseen |
| RA-14 | Reports | "No change" had an arrow pointing down | The arrow had two states. It has three | `ReportsView.swift` | Fixed, unseen |
| RA-15 | Splits | An empty amount was called "more than the total" | Wrong message. It asks for an amount for each person | `SplitsView.swift` | Fixed, unseen |
| RA-16 | Statement import | The preview said balance checks "come in later updates", but they exist | Old text. Corrected | `StatementPreviewView.swift` | Fixed, unseen |
| RA-17 | Tally Global | A rate of 0.00004 was shown as 0 | Four decimals only. Small rates show their digits | `TallyGlobalViews.swift` | Fixed, unseen |
| RA-19 | Tally Tap | The settings said that waiting payments are lost when TallySeam closes. They are kept for up to 7 days | Old text. Corrected | `TallyTapSettingsView.swift`, `PaymentCaptureCenter.swift` | Fixed, unseen |

## Settled after the audit

The audit left RA-20 to RA-34 open. They were worked on the same day, in 2.4.1. "Fixed, tested" means here that the tests passed in Xcode.

| ID | Sev. | What was wrong | What was done | Test or evidence | Status |
|---|---|---|---|---|---|
| RA-20 | P1 | The published privacy policy was older than the app | The text in `site/` covers every part of 2.4.1. It is published after the merge | `tools/check_app_store.py --site-only` | Ready; published with the release |
| RA-21 | P1 | The App Store screenshots showed 2.2.1, and there were none for Apple Watch | Ten iPhone screens in two sizes and five Apple Watch screens, taken from 2.4.1 | `appstore/screenshots/en-US` | Done, looked at |
| RA-22 | P1 | No signed build with the corrections | The TestFlight run of `v2.4.1` signs and checks all five parts, after the maintainer's approval | The run of the tag | Open until that run |
| RA-23 | P1 | Nothing was tried on an iPhone or Apple Watch | A simulator can't show it: [DEVICE_RELEASE_CHECKLIST.md](DEVICE_RELEASE_CHECKLIST.md) | None yet | **Open: maintainer** |
| RA-24 | P2 | Paying a bill that Daily Allowance had set aside made today look overspent | The payment releases what was set aside and is taken off the month once, never off the day: [MOMENTUM.md](../MOMENTUM.md) | `TallyDailyAllowanceTests` (9 new), `FinancialAcceptanceTests` | Fixed, tested |
| RA-25 | P2 | A large statement stopped the screen | Only transactions that can fit are compared, in the background, with progress and Cancel: [PERFORMANCE_REPORT.md](PERFORMANCE_REPORT.md) | `StatementScaleTests`; same matches as the old matcher | Fixed, tested |
| RA-26 | P2 | The merge checks of `main` were relaxed | Required again since 24 December | Repository settings | Done |
| RA-27 | P3 | Two "Cash" after setting up and restoring | The Cash that TallySeam makes by itself has one fixed ID. Accounts that a person made are never joined | `NewInstallationTests` | Fixed, tested |
| RA-28 | P3 | US dollars whatever the region | A new installation starts with the region's currency, USD when it isn't supported. Existing records never change | `NewInstallationTests` | Fixed, tested |
| RA-29 | P3 | The forecast left out bills unpaid from earlier months | Every due date that passed without a payment is owed once, with its own section and a way to the bill | `SavingsGoalsTests` (5 new) | Fixed, tested |
| RA-30 | P3 | Largest text: cut-off titles, short chart labels, a small amount in Quick Add, "Overall" broken in the word | Titles move into the bar, charts and choices change their layout, the amount grows with the text | `LargestTextTests`; pictures at the largest text ([run 51642868823](https://github.com/aravindmarri/tallyseam/actions/runs/51642868823)) | Fixed, seen on the smallest iPhone. The two buttons of a savings goal, found in these pictures, now stand under each other |
| RA-31 | P3 | Dates such as 20240131 were not read | Read as year, month, day. Impossible days are refused, and other orders without separators are never guessed | `NumberTextTests` | Fixed, tested |
| RA-32 | P3 | Arabic, Hindi and other digits were refused | Every amount field reads them. Mixed or malformed numbers are still refused | `NumberTextTests` | Fixed, tested |
| RA-33 | P3 | The maintainer's blog sends an incomplete certificate chain | No TallySeam page is affected: website, privacy policy and support load over HTTPS. The app no longer links to the blog. The server needs its intermediate certificate | Live check | App: done. Server: **open, maintainer** |
| RA-34 | P3 | On the 40 mm watch, text sat behind the button at the bottom | The button is at the end of the page and scrolls with it | Pictures of every watch screen on 40 and 49 mm were looked at ([run 51643607051](https://github.com/aravindmarri/tallyseam/actions/runs/51643607051)) | Fixed, seen |

## Checked and correct

- **Money:** the twelve rules in [FINANCIAL_RECONCILIATION.md](FINANCIAL_RECONCILIATION.md), through the real store, on Linux.
- **Restore:** a backup of a restored backup is the same, and restoring twice adds nothing.
- **Privacy:** no networking code, no analytics, no third-party library: [PRIVACY_AUDIT.md](PRIVACY_AUDIT.md).
- **Apple Intelligence** only suggests a category and words. No code path lets it save, confirm or add up anything.
- **Debug tools and demo data** are compiled only into debug builds. `ci_verify_app.sh` looks for them in the finished app.
- **`WatchDeliveryTests`** pass in Xcode with the corrections.
- **Both verification scripts** were read. They check all five parts, their signatures, App Groups and privacy manifests. Their
  Python part is covered by `tools/tests/test_ci_products.py`.
