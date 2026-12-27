# TallySeam Momentum

The Financial Habit & Intelligence Engine. Phases 1–10 were merged into `main` by PR #20 (squash commit `45f02bb`,
2026-12-12) after every required check passed. Phases 11–20 (Momentum Part 2, issue #21) are built on
`feature/tallyseam-momentum-part2` and land in one pull request at the end.

| Phase | Name | Status |
|---|---|---|
| 1–10 | Tally Confidence to Tally Tap | Merged (#20). Compiled and unit-tested in CI: 1,182 tests passed, 0 failed |
| 11 | Tally Daily Allowance | Schema 11.0.0. Compiled; its 35 tests passed in a CI checkpoint run |
| 12 | Apple Ecosystem | App Shortcuts compiled; 20 tests passed. The widget extension was compiled in CI only; it is embedded from 2.3 (`docs/WIDGETS_SETUP.md`) |
| 13 | Tally Intelligence | Compiled; its 20 tests passed in a CI checkpoint run |
| 14 | Savings Goals and Forecasting | Schema 11.0.0. Compiled; its 19 tests passed in a CI checkpoint run |
| 15 | Tally Global | Schema 11.0.0. Compiled; its 19 tests passed in a CI checkpoint run |
| 16 | Apple Watch | Watch app and complications, embedded in the app; signing needs the maintainer (`docs/WATCH_SETUP.md`). Its first 13 phone-side tests passed in a CI checkpoint run |
| 17 | Money Wrapped | Compiled; its 11 tests passed in a CI checkpoint run |
| 18 | Secure Family Sharing | Compiled; its 8 tests passed in a CI checkpoint run |
| 19 | Integration, Security and UI | Tally Tap staging, own security review (one fix), compact Home, integrity tests. Compiled; 1,336 of 1,336 tests passed in CI (`ee3fa24`) |
| 20 | Final QA and Delivery | Docs, privacy policy, changelog, App Store drafts. 18 Momentum screens captured from the compiled app on the iOS Simulator (light and dark) by the screenshots workflow; App Store screenshots captured |

> **Note, 23 December 2026 (version 2.3).** This page describes each phase as it was built. Since then the widget extension, the
> Apple Watch app and its complications have become part of the app, together with Control Center buttons and a share extension,
> and entries can be prepared with Siri and Shortcuts. Where a phase below says "not embedded" or "not shipped yet", read
> [WIDGETS_SETUP.md](WIDGETS_SETUP.md), [WATCH_SETUP.md](WATCH_SETUP.md), [SHARE_EXTENSION.md](SHARE_EXTENSION.md) and
> [SIRI_SETUP.md](SIRI_SETUP.md) for how it works now, and [APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md) for what the
> maintainer has to set up before a signed build. Nothing has been tried on a physical device yet.

**Tested in CI only.** "Passed" above means the tests ran in GitHub Actions (Xcode 26.6, iOS Simulator) and
passed. Nothing has been tried on a physical iPhone or Apple Watch. Checkpoint runs: Phases 11–13 (`d03b733`)
1,257 tests passed; Phases 14–15 (`bf20901`) 1,293 of 1,295 passed, the 2 failures were test setup (categories not
seeded) and were fixed; Phases 16–18 with Tally Tap staging (`49ae300`) 1,334 tests passed, 0 failed, 0 skipped,
with the widget extension and the watch app built; Phase 19 (`ee3fa24`) 1,336 tests passed, 0 failed, 0 skipped.

Base: `main` at `cef0014`, which contains the security work merged so far (Phase D #10, Phase E #11, Phase F #13,
accuracy fixes #14). The remote branches `chore/open-source-production-readiness` and `chore/repo-hardening` are
leftovers of squash-merged PRs #4 and #5; `on-device-receipt-reader` is an unrelated older experiment.

**Security audit status (maintainer clarification, 2026-12-10):** the later independent pre-release security audit
was conducted outside GitHub and is not recorded in the repository. PRs #10–#14 predate that audit and are
**not** evidence that its findings are fixed. The separate remediation work is unverified. It stays separate from
Momentum and must be integrated before public release. No vulnerability details are published here, and nothing in
this document claims the app has completed security validation. Phase 19 reviewed the Momentum Part 2 code itself
(one fix, see Phase 19); that review is not the audit remediation and does not replace it.

### Delivery and compilation (decided 2026-12-10, superseded 2026-12-12)

Superseded: the maintainer approved committing and merging Phases 1–10 (PR #20), and allowed checkpoint commits and
CI runs for Part 2. The original decision follows for the record.


There is no temporary CI checkpoint branch. All Momentum changes stay uncommitted on `feature/tallyseam-momentum`
until every phase is done; then, with the maintainer's approval for each step, they are committed once
(`git commit -s`, no AI attribution), pushed, and opened as one consolidated pull request. GitHub Actions is the
only compiler, so the Swift code is first compiled at that point. Until then a cumulative patch in project files is
the backup.

---

## Phase 1: Tally Confidence

### Objective

Give an explainable, deterministic answer to:

- How much of my recorded activity has been reviewed?
- How much of my recorded spending is reconciled against my imported statements?
- Which records need attention?
- Which account balances haven't been confirmed recently?
- What could I do next to improve my records?

It is **not** a credit score, a financial health rating, or a guarantee that every real-world transaction was recorded.
It never looks at income, debt, spending level or saving. It rewards complete, reviewed records.

### Implementation checklist

- [x] Inspect repository, branches and `main` (`cef0014`); confirm Phases D, E, F and accuracy fixes (#10, #11, #13, #14) are merged
- [x] Create `feature/tallyseam-momentum` from `main` (no local changes existed)
- [x] Review models and schema history (V1 to V7), dashboard, repositories, reconciliation, balance validation,
      duplicate detection, receipts, monthly check-in, theme, lock and privacy shield, backup and restore, tests
- [x] Decide: no schema change in Phase 1 (see "Architecture decisions")
- [x] `TallyConfidenceService` (pure calculation, indicators, aggregate, recommendations)
- [x] `TallyConfidenceLoader` (reads the store) and `TallyConfidenceModel` (cache with invalidation)
- [x] Home card, info sheet and "How it's calculated" detail screen
- [x] Unit tests, store integration tests, backup restore test, performance tests (1k, 10k, 50k)
- [x] Local static checks
- [ ] Compile and run the tests in CI (needs the maintainer's approval to push)
- [ ] Simulator and device check of the card (light/dark, Dynamic Type, VoiceOver, Reduce Motion)

### Architecture decisions

1. **Derived, never stored.** The report is worked out from existing records each time. Nothing new is persisted, so
   there is no schema change, no migration, and nothing extra in backups.
2. **Reuse, no second engine.**
   - Statement balances: `StatementBalanceValidator.validate` (via `StatementRepository.balanceInput`).
   - Spending reconciled: `ReconciliationSummaryService.coverage` (same rules as Home and the Reconciliation screen:
     reporting month, refunds subtract, transfers and other currencies left out).
   - Duplicates: `DuplicateDetectionService.findDuplicates`, applied within day/amount/currency groups.
   - Periods: `DateRange` (start-inclusive, end-exclusive) and `TransactionRecord.reportingDate(in:)` (counted month).
   - Money: `Int64` minor units and the existing clamped helpers. Percentages use integer basis points.
3. **What the data model can and can't say.** Findings that shaped the indicators:
   - `MoneyTransaction.isVerified` is always `true` (every creation path sets it), so it is not a "reviewed" flag and
     is not used. There is no per-transaction review state. Phase 1 therefore measures *record completeness*
     (amount, category, account), and keeps *statement support* as a separate, evidence-based count.
   - Current receipt flows save receipts already reviewed; pending receipts are counted only if older data has them.
   - `MonthlySnapshot` is one row per month and currency covering all accounts together. It is shown as "latest
     check-in" and is **not** assigned to individual accounts.
   - `FinancialAccount` exists only for payment methods that have had a statement imported; per-account balance
     review comes from each account's latest `ImportedStatement`.
   - Deleting a transaction leaves a confirmed statement line pointing at it. Tally Confidence treats such a line as
     open ("re-check"), never as confirmed. (A restore from backup already turns such lines back to unmatched.)
4. **Caching.** Home holds a `TallyConfidenceModel`. It recalculates only when its key changes: a database save
   (`ModelContext.didSave`, which covers edits, imports, reviews, deletes and backup restores), the selected month,
   the currency, the calendar day, or the transaction or statement-line count. Ordinary redraws reuse the report.
   The refresh fetches from the main context rather than reusing Home's query arrays, so it never reads an object a
   save just deleted.
5. **Extensibility.** `ConfidenceIndicatorKind` and the per-indicator builders are the extension point. Later phases
   (daily check-in consistency, Financial Inbox completion, catch-up progress, budget review, savings goal review)
   add a kind, a builder, and optionally a recommendation kind. The aggregate already averages whatever is measured.

### Scoring formula

Every indicator is one of: **measured** (numerator / denominator), **not enough yet**, or **doesn't apply**.
Only measured indicators take part in the overall figure.

| Indicator | Numerator | Denominator | Not measured when |
|---|---|---|---|
| Records complete | Transactions in the period with a positive amount within the money limit, a 3-letter currency and, for income and expenses (refunds included), a category. Transfers and adjustments never need a category. The account is optional, as in the editor, and only shown for information | Transactions whose reporting date is in the period (all currencies; counts need no conversion) | Fewer than 3 transactions in the period |
| Statement lines reviewed | Posted statement lines dated in the period that are confirmed, added or skipped (confirmed lines whose transaction was deleted excluded) | Posted (non-pending) statement lines dated in the period | No statements imported, or none dated in the period |
| Recent statements add up (was "Balances confirmed") | Accounts whose latest statement balance adds up (`BalanceVerdict.verified`) and ends within the last 45 days | Active bank and card accounts (debit card, credit card, bank transfer) with at least one imported statement | No such accounts, or none has a statement |

- Percent = `floor(numerator × 10,000 / denominator) / 100`, so it is never rounded up; 100% only when every item counts.
- Overall = `floor(mean of measured indicators' basis points) / 100`, shown with "based on N of 3".
- No records, or too few, means no overall figure at all (never 100%).
- Users who don't import statements, or have accounts with no statement, are not penalised: those parts are left out.
- Account freshness is measured from today, whichever month Home shows.

Shown alongside, never mixed into the percentage:

- **Recorded spending matched**: share of *recorded* spending in the reporting currency backed by a statement line.
  This is not a share of all real spending. Expenses in other currencies are counted and left out, never converted.
- Statement balance verdicts for statements overlapping the period (verified, differences, not proven).
- Statement-supported vs not statement-supported records. Being complete or manually entered never counts as bank-verified.

### Recommendations

At most three, deterministic, one per kind, in this priority order. Each appears only for an actual condition and
disappears when it's resolved.

1. Check a balance difference (statement whose checks show a difference) → that statement, or Reconciliation if several
2. Re-check statement lines matched to a deleted transaction → statement / Reconciliation
3. Review open statement lines (unmatched or suggested, across all statements) → statement / Reconciliation
4. Finish receipt reviews (pending receipts) → Import tab
5. Add details to transactions (missing category or valid amount in the period) → Transactions tab
6. Import a recent statement (stale account) → Import tab. Suppressed for an account whose latest statement still has
   open lines, so "import a newer one" never competes with "finish this one".
7. Check possible duplicates (worded "they may both be right") → Transactions tab
8. Import a statement (optional; only with records and bank/card accounts and no statements ever) → Import tab

No investment, savings, spending or debt advice is ever generated. Wording is neutral.

### Dashboard experience

- Card on Home under the quick actions, replacing the former "% of this month's spending verified" card (that figure
  is now on the detail screen, and still on the Reconciliation screen).
- Header "Tally Confidence" with the month, an info button (explanation sheet).
- Ring with the overall percentage and "N of 3" when there is a figure; otherwise "Not enough recorded yet".
- Three indicator rows ("12 of 15", "Doesn't apply", "Not enough yet") with a percentage when measured.
- "N items to look at" or "Everything recorded for this period is reviewed."
- Up to three recommendation rows, each opening the existing screen.
- "How it's calculated" opens the detail screen: every numerator and denominator, record and statement breakdowns,
  per-account balance state, latest check-in, and what the feature is and isn't.
- States: new user, not enough data, attention needed, in progress, all reviewed; plus "doesn't apply" texts for no
  statements and no accounts.
- Native SwiftUI, SF Symbols, `Theme` colours (brand colour, `card()`), light and dark through the existing
  dynamic colours. Ring animates once (0.7 s ease-out) and not at all with Reduce Motion. Stacks vertically at
  accessibility text sizes. Ring, indicator and recommendation rows are single VoiceOver elements with plain labels.
  Tap targets are at least 44 pt. No confetti, no third-party code.

### Files

Created:
- `TallySeam/Services/TallyConfidenceService.swift`: inputs, results, scoring, recommendations (pure)
- `TallySeam/Services/TallyConfidenceLoader.swift`: store → input; `TallyConfidenceModel` cache
- `TallySeam/Features/Dashboard/TallyConfidenceCard.swift`: Home section, card, ring, rows
- `TallySeam/Features/Dashboard/TallyConfidenceDetailView.swift`: detail screen and info sheet
- `TallySeam/Tests/TallyConfidenceTests.swift`: 33 unit tests
- `TallySeam/Tests/TallyConfidenceIntegrationTests.swift`: 9 store, backup, cache and performance tests
- `docs/MOMENTUM.md`: this document

Modified:
- `TallySeam/Features/Dashboard/DashboardView.swift`: adds the card; removes the old verified-spending card

No model, schema, entitlement, permission, Info.plist, privacy manifest, workflow or project.yml change.
New files are picked up by XcodeGen's folder sources.

### New tests

Unit (`TallyConfidenceTests`): empty database; too few records; history with nothing in the period; no statements;
fully reconciled; partially reconciled with floor rounding and pending lines; failed balance validation separate from
matching; unmatched transactions not penalised; deleted transaction reopens its line; duplicate rule reuse;
statement-confirmed pairs not duplicates; duplicate wording; refunds and transfers; transfer without destination;
multiple currencies never added; invalid values (zero, over limit, bad currency); missing category and account;
accounts without statements not counted; 45/46-day freshness boundary; latest statement decides; stale account with
open lines asks to review, not import; reporting-period boundaries and counted month; time-zone change; ordering,
uniqueness and cap of recommendations; removal once done; multi-statement destination; neutral language; aggregate
flooring; measure bounds; order independence; VoiceOver value text.

Integration (`TallyConfidenceIntegrationTests`): report from a real in-memory store (verdict from
`StatementBalanceValidator`); deleting a matched transaction through `TransactionRepository`; confirming the last line
through `StatementRepository`; backup `makePayload` → `restore` into a fresh store recalculates the same report;
nothing is written to the store; cache recalculates only on key change; service timing at 1k/10k/50k; determinism at
10k; store fetch + evaluate timing at 1k/10k/50k.

### Test results

| Check | Result |
|---|---|
| `python tools/check_sources.py` | OK (146 Swift files) |
| `python tools/check_app_store.py --release` | OK |
| `python tools/check_workflows.py` | OK |
| `tools/tests` (pytest) | 131 passed |
| Swift build and XCTest (new and existing) | **Not run.** No Mac and no Swift toolchain in the cloud session (installing one was blocked); pushing the branch for CI was declined for now (2026-12-10). All Swift tests are written but not run. |
| Simulator / device | **Not run.** |

### Performance results

**Not measured yet.** The performance tests print `TallyConfidencePerf ...` lines with median times for the service
and for store fetch + evaluate at 1,000, 10,000 and 50,000 synthetic transactions; their numbers will be recorded
here from the first CI run. Design notes: the work is linear in transactions and statement lines (period filter,
hash grouping for duplicates, lines grouped once per statement for balance checks); it runs only when the cache key
changes, never on a plain redraw; nothing runs at launch before Home appears.

### Security and privacy

- Fully offline, no new imports beyond Foundation, SwiftUI, SwiftData and Observation. No networking, analytics,
  telemetry, cloud AI or third-party code. No new permissions or entitlements.
- No LLM involvement; all figures are integer arithmetic over local records.
- Nothing is persisted; no new data in backups or diagnostics. The only diagnostic is the existing on-device
  `.calculation` timing (duration only, no values).
- The card lives on Home, inside `LockGate` and under `PrivacyShield`, so nothing shows before authentication or in
  the app switcher. The card shows counts and percentages only; amounts appear only on the detail screen.
- Tests use synthetic names and amounts only.
- Read-only: the integration tests check the store has no pending changes after a calculation.

### Remaining limitations

- Code has not been compiled. Expect possible compile fixes on the first CI run.
- "Records complete" measures completeness, not an explicit human review. A true "mark as reviewed" needs a new
  field (schema V8 + migration + backup format change); proposed for approval, not implemented.
- Possible duplicates can't be dismissed (that would also need persisted state), so two genuine identical purchases
  stay listed as "may both be right". They don't affect the percentage.
- Per-account balance review relies on imported statements; accounts never imported are listed but not measured.
- Deleting a transaction still leaves its statement line marked matched in the database (existing behaviour); Tally
  Confidence reports it as needing a re-check rather than changing the data.
- App Store screenshots of Home were taken before this card existed.

### Future integration points

- New `ConfidenceIndicatorKind` cases and builders for check-in consistency, Inbox completion, catch-up, budget
  review and savings goal review.
- `ConfidenceRecommendationKind` priority list for new actions.
- `TallyConfidenceModel.Key` for new invalidation inputs.

---

## Phase 1 integration changes (made during Phase 2)

Checked as asked; confirmed issues fixed without changing how the overall figure is built.

| Check | Finding | Change |
|---|---|---|
| Transfers penalised for no category | No: only income and expenses needed a category | None (now uses `TransactionType.categoryKind`, the editor's own rule) |
| Refunds and adjustments | Refunds follow the expense rule (need a category); adjustments need only a valid amount | None; tests added |
| Skipped lines described as reconciled | Counted as reviewed, never as matched or as statement support | Detail and info texts now say "skipped (reviewed, not matched)"; test added |
| Statement balance shown as current balance | **Issue.** "Balances confirmed" / "Confirmed Mar 31" could read as the account's balance today | Renamed to "Recent statements add up"; account rows say "Adds up · date" / "Older statement · date"; explanation says it checks the statement, not today's balance |
| Missing payment methods | **Issue.** The editor allows "Not specified", but Phase 1 counted a missing account as incomplete | The account no longer affects completeness; it is shown as "No account chosen (optional)" for information |
| Overall figure explainable | Yes: average of measured indicators, rounded down, "based on N of 3" | None |
| Deleted transaction references | Handled: such lines count as open, never confirmed | None; Quick Capture undo goes through `TransactionRepository.delete` |
| Quick Capture inflating confidence | A new manual entry is complete but never statement-supported; one entry gives no figure | "All reviewed" text no longer says "reviewed": "Every record this period has its details, and nothing is waiting for review." Test added |

---

## Phase 2: Quick Capture

### Objective

Record a typical expense in under 10 seconds, offline, with the same financial rules as the full editor.

### Implementation checklist

- [x] Verify branch, working tree and saved Phase 1 patch (patch matched the working tree byte for byte)
- [x] Confirm the security remediation is on the base commit; no unmerged security work
- [x] Review editor, `TransactionDraft`, `TransactionRepository`, `TransactionRecord`, `CurrencyMath`, category
      suggestions, payment methods, duplicate detection, card-repayment detector, receipt flow, Home, tabs, lock and
      privacy shield, Phase 1
- [x] Phase 1 follow-up checks and fixes (above)
- [x] Amount entry, suggestions, drafts and duplicate hints (pure)
- [x] Quick Capture model and sheet, save / add another / undo / review
- [x] Entry points: Home "Add", Transactions "+" (tap = Quick Add, hold = menu), empty state, swipe and context
      "Repeat"; routes to scan, full editor, transfer, recent
- [x] Tests: unit, store integration, failure, undo, refresh, performance (1k, 10k, 50k)
- [x] Local static checks
- [ ] Compile and run in CI (needs approval to push)
- [ ] Simulator and device check, including the under-10-seconds target

### Workflow

1. Tap **Add** on Home (or **+** in Transactions). The sheet opens with Expense selected, the date set to today and
   the keypad ready; no text field needs focusing.
2. Type the amount on the keypad.
3. Tap a category shortcut (most used first).
4. The last-used active account is preselected and marked "Last used"; tap another to change it.
5. Tap **Save Expense**.

After saving, a panel offers **Add Another** (keeps currency, date, type and account; clears amount, merchant,
category, notes, refund), **Undo**, **Review** (opens the full editor on the saved transaction) and **Done**.
A light success haptic plays (system haptic setting applies); no sound.

Optional on the same screen: merchant or description (with earlier merchants offered), "Frequent" favorites,
"Repeat a recent one", **More details** (date, refund/reversal, notes, open full editor, scan a receipt).
Income and Transfer are one tap away in the segmented control. Adjustments and the counted-month override stay in the
full editor, which receives the current draft unchanged.

### Architecture

- `Services/QuickCapture.swift` (pure): `AmountEntry`, `QuickCaptureSuggestions`, `QuickCaptureFavorite`,
  `QuickCaptureDrafts`, `QuickCaptureProvenance`.
- `Features/QuickCapture/QuickCaptureModel.swift`: `QuickCaptureRoute`, `TransactionSaving` (the repository conforms;
  tests inject failures), `QuickCaptureLoader` (one read on open), `QuickCaptureModel` (state machine
  editing → saving → saved).
- `Features/QuickCapture/QuickCaptureView.swift`: the sheet, `AmountKeypad`, `SuggestedBadge`.
- Navigation: `AppContainer.quickCapture` (route) and `AppContainer.presentQuickCapture(_:)`, presented by
  `RootTabView` inside the lock. Future widgets, Siri, Shortcuts or URL handling only need to set the route.
  The full editor opens inside the same sheet (since 2.2; `pendingEditorRoute` is gone) through
  `TransactionEditorRoute.composed(TransactionComposition)`.
- No new repository: saving is `TransactionRepository.save(_:categoryKinds:now:)`, which runs
  `TransactionDraft.makeRecord` (the editor's validation). Undo is `TransactionRepository.delete(id:)`.
- No schema change and nothing new persisted. Favorites are derived each time; pinned favorites would need a new model
  and are left for approval.
- Refresh: every save and undo is a context save, which posts `ModelContext.didSave`. Home's `@Query` lists, budget
  progress and reports re-read, and the Tally Confidence cache (Phase 1) recalculates. No calculation is duplicated.

### Suggestion rules (deterministic, local, no Apple Intelligence)

Built once when the sheet opens from the most recent 2,000 transactions; every lookup while typing is a dictionary read.

| Suggestion | Rule | Shown as |
|---|---|---|
| Category shortcuts | Categories of the right kind ranked by uses in the last 90 days, then all-time uses, then last use, then name; topped up with the remaining categories in their usual order. Deleted categories never appear | Grid; selection only when tapped |
| Category for a merchant | The user's latest category for that merchant (normalized name); otherwise the existing `HeuristicCategorySuggestionService` directory and keywords. Applied only while the user hasn't picked a category, and removed again if the merchant changes and no longer matches | Selected with a dashed outline and "Suggested" badge; VoiceOver hint says it is suggested |
| Account | Most recently used **active** method for the type | Preselected with "Last used" badge |
| Account for a merchant | Active method most used with that merchant | A "Usually paid with …" button; never applied automatically |
| Merchants | Earlier merchants matching what's typed, most recent first | Chips under the field |
| Favorites ("Frequent") | Same type, merchant, category, account and currency at least 3 times in 180 days; top 6 by count then recency. Inactive accounts are dropped. Fills details only; "Use last amount" is a separate tap | Cards |
| Recurring pattern | Last 3 to 6 occurrences each 25–35 days apart | "Monthly" label only; nothing is scheduled, no bill created |
| Recent | 5 newest transactions | "Repeat a recent one" |

Every suggestion can be changed or cleared. No transaction is ever created without Save.

### Repeat behaviour

`QuickCaptureDrafts.repeating` (from Quick Capture's recent list, or Transactions swipe/context "Repeat"):
new id on save, dated today, source manual. Copies type, amount (editable), currency, merchant, title, category (if it
still exists and fits), accounts (only if active), refund flag. Never copies receipt, bill payment, transfer group,
notes or counted-month override. Statement matches, splits and subscription links are stored against the old id, so
they are never carried. The existing "Duplicate" action is unchanged.

### Duplicate handling

- In-flight and repeated taps: the model saves only from the editing state; while saving and after success, Save
  does nothing (the success panel replaces it).
- Possible duplicates: `DuplicateDetectionService`'s rule (same amount and day, overlapping name) within the same
  currency, for expenses. Purchases on two different accounts are never matched. Includes manual, receipt and
  statement-imported transactions and anything saved earlier in the same session (so an accidental re-entry is noticed).
- Always a hint ("You can still save if this is another one"), never a block. Dates older than the loaded history load
  that one day on demand.

### Financial invariants kept

Integer minor units; currency-specific decimals (JPY 0, USD/EUR/INR 2, KWD 3) enforced as typed; amounts over
`CurrencyMath.maximumMinorUnits` refused as typed and by the repository; changing currency keeps the digits only if
they fit and never converts; expense, income, refund and transfer stay distinct; a card payment is offered as a
transfer (existing detector) and transfers never count as spending; no merging; transaction date chosen by the user,
no counted-month override from Quick Capture; validation is the editor's own (`makeRecord`). The title is the user's
merchant or description, otherwise the chosen category's name (or "Transfer" / "Card payment"); a merchant is never
invented.

### Privacy and security

Offline; no new network, telemetry, permissions, entitlements or dependencies. The sheet is presented inside
`LockGate`; `PrivacyShield` covers it whenever the app isn't active; if the app locks, the sheet and its in-memory
draft are discarded. Diagnostics record only the existing operation timings (no amounts, merchants or ids). Tests use
synthetic data.

### Files

Created: `TallySeam/Services/QuickCapture.swift`, `TallySeam/Features/QuickCapture/QuickCaptureModel.swift`,
`TallySeam/Features/QuickCapture/QuickCaptureView.swift`, `TallySeam/Tests/QuickCaptureTests.swift` (21 tests),
`TallySeam/Tests/QuickCaptureIntegrationTests.swift` (23 tests).

Modified: `App/AppContainer.swift` (route, hand-off), `App/RootTabView.swift` (presents the sheet),
`Features/Dashboard/DashboardView.swift` (Add opens Quick Capture), `Features/Transactions/TransactionsView.swift`
(+ menu, Repeat actions, empty state), `Features/Transactions/TransactionEditorView.swift` (`.draft` route),
Phase 1 files listed above, this document.

### New regression tests

Unit (`QuickCaptureTests`): USD typing and decimal limits; JPY/KWD/INR/EUR precision; oversized refusal; zero,
leading zeros, backspace, clear; starting from stored amounts; currency change never converts; display and VoiceOver
value; frequent categories (recency, deleted, wrong kind); recent methods exclude inactive; merchant category
(history beats directory, deleted category, transfer); merchant account; merchant matching; favorites derived without
amount or bill; monthly pattern; recent ordering; duplicates need same account, currency, day and name;
statement and receipt duplicates; session save/undo updates hints; time-zone day boundary; repeat copies only
everyday details; repeat drops deleted category; next entry; title from category, never a made-up merchant.

Integration (`QuickCaptureIntegrationTests`): four-step expense; income; card repayment as transfer and not spending;
transfer titles; zero/invalid amounts; missing title keeps the form; JPY/KWD/INR stored exactly; repeated taps save
once; failed persistence keeps the draft and retries; save and add another; undo removes only the new transaction;
undo refused once matched to a statement; statement-link check; repeat creates a fresh record and leaves the original;
suggestions marked and overridable, no silent account switch, inactive never default; cross-account purchases not
duplicates and warnings never block; save and undo post `didSave`; Quick Capture doesn't inflate Tally Confidence;
Home totals include the entry; older dates load that day; accessibility text; performance (below).

### Performance

| Target (not yet measured) | How it's tested |
|---|---|
| Sheet opens with one bounded read (2,000 newest transactions) and no full-history scan | `testOpenAndSavePerformanceWithLargeStores` at 1k/10k/50k stored transactions prints open and save times |
| Typing does no history scan: each keystroke is dictionary lookups | `testSuggestionAndKeystrokePerformance1k10k50k` prints suggestion build time and per-keystroke time |
| Nothing added to app launch | Quick Capture builds nothing until the sheet opens |

**Actual results: none yet.** The tests print `QuickCapturePerf ...` lines; numbers will be recorded here from the
first CI run. The "under 10 seconds" goal needs a timed check on a device.

### Remaining limitations

- Swift code (Phase 1 and 2) has not been compiled or run. Expect compile fixes on the first CI run.
- No simulator or device validation; no screenshots.
- Pinned favorites, dismissing a duplicate hint, and an explicit "reviewed" flag all need persisted data (schema V8);
  not done without approval.
- Suggestions learn from the newest 2,000 transactions only (by design, to keep opening fast).
- The custom keypad is used instead of the system decimal pad; a hardware keyboard can't type the amount.
- Undo is available only on the success panel, before "Add Another" or closing.
- Widgets, Siri, App Intents, Watch, voice and Apple Pay automation are not implemented; they can open Quick Capture by
  setting `AppContainer.quickCapture`.

### Test results (Phase 1 + 2)

| Check | Result |
|---|---|
| `python tools/check_sources.py` | OK (151 Swift files) |
| `python tools/check_app_store.py --release` | OK |
| `python tools/check_workflows.py` | OK |
| `tools/tests` (pytest) | 131 passed, 12 subtests passed |
| Swift build and XCTest | **Not run** (no toolchain; push for CI not approved). 86 new Swift tests written: Phase 1 42, Phase 2 44 |


---

## Phase 3: Tally Daily

### Objective

A calm daily habit of checking what was recorded today, in 10–30 seconds. Users add anything missing, see today's
activity and upcoming bills, and close the day. It rewards looking, never spending or not spending. There are no
streaks, no guilt and no reward loops.

### User flow

1. Home shows **Your Daily Tally**: date, status, today's count, spending and income per currency, items worth a
   look, the last seven days, and **Review Today**.
2. The review sheet shows the day's totals (transfers separate), its records (tap to edit), bills due in the next
   week (today only), and things worth a look (records missing a category, receipts waiting).
3. Actions: **Add Missing Transaction** (Quick Capture dated on that day, returning to the review), **Scan
   Receipt** (Import tab), **Review Transactions** (Transactions tab), **Everything Is Recorded**, **No Spending
   Today** (only on days with no spending), **No Financial Activity** (only on empty days), and **Review Later**.
4. Closing the day shows "Your day is reviewed." with a calm line, a light haptic and a small symbol bounce (none
   with Reduce Motion). **Review Again** reopens it. Closing never locks or changes a transaction.
5. **Review history** opens a month calendar. Any day that has started can be opened and reviewed. Future days
   can't be. There is a summary for the month and a legend. Missed days are grey, never red.

### States

| Day state | Meaning |
|---|---|
| Not reviewed | No review. An empty day is **never** read as "no spending" |
| Started | Opened and set aside with Review Later |
| Reviewed | Confirmed, and the records haven't changed since |
| Reviewed · no spending | User said there was no spending (income or transfers may exist) |
| No activity declared | User said nothing happened (only allowed with no records) |
| Needs another look | Reviewed, then records changed. The old review is kept, with an explanation |
| Upcoming | Future day. Can't be reviewed |

Home card status: Ready when you are · Review started · Your day is reviewed · No activity declared · Something
changed · Yesterday is still open. The last one shows only to people who have used daily reviews before.

Transitions: not reviewed → (Review Later) started → (confirm) reviewed. Reviewed → (relevant record change)
needs another look → (confirm again, revision + 1) reviewed. Review Later never downgrades a review. Declarations
must fit the records: "no activity" needs an empty day, "no spending" needs records without spending, and
"everything is recorded" needs at least one record.

### Persistence (schema 8.0.0, approved)

New model `DailyFinancialReview` (`Models/DailyReview.swift`), with one row per calendar day:
`id` (unique), `dayKey` "YYYY-MM-DD" (unique), `statusRaw`, `declarationRaw`, `timeZoneIdentifier`,
`firstReviewedAt`, `reviewedAt`, `updatedAt`, `revision`, `activityFingerprint`, `reviewedRecordCount`.
It stores no amounts, names, merchants or notes.

"Needs another look" is **derived, not stored**. `activityFingerprint` is the SHA-256 of the day's records' id,
amount, currency, type and refund flag. If the current hash differs, the day needs another look. This catches adds,
edits, deletes, Undo, moves between days and backup restores without hooking each write path. Notes, title,
merchant, category, payment method and reporting month are left out, so tidying those never reopens a day. A moved
record changes both its old day and its new day.

Uniqueness: both the store (`@Attribute(.unique)` on `dayKey`) and `DailyReviewRepository` (fetch then update) keep
one row per day.

### Migration

`TallySeamSchemaV8 = V7.models + [DailyFinancialReview]`, with a lightweight V7 → V8 stage. It adds a new table
only, like V3, V5, V6 and V7. Existing rows are untouched. Tests: `testVersion7StoreMigratesTo8AndKeepsEverything`,
plus the updated schema guards in `InstallReadinessTests`, `PhaseDBackupTests` and `UpdateSafetyTests`.

### Dates and time zones

- Daily reviews use the **real transaction date**, never the reporting-month override (`countedMonth`).
- `DayKey` is a Gregorian calendar date, whatever calendar the device uses.
- A reviewed day keeps the time zone it was reviewed in. Its records are always gathered in that zone, so
  travelling never reopens past days. Unreviewed days, and today, use the current time zone.
- Daylight-saving days are 23 or 25 hours, and a day whose midnight is skipped starts at its first real instant.
- A record added to a past day from the review is dated noon that day, so it can't slip into a neighbouring day.

### Notifications

- Optional, **off by default**, and permission is asked only when switched on. Default 8:30 PM. Users can choose
  the time and weekdays, or pause for a week. Settings are in UserDefaults (`dailyTally.reminders.*`).
- iOS runs no app code at reminder time. So reminders are one-off, dated, local notifications for the next 7 days
  (ids `daily-tally.YYYY-MM-DD`, one per day, so there are no duplicates). They are replanned when the app becomes
  active (this covers updates), when a day is reviewed, when settings change, and on time-zone or clock changes.
  Reviewed days are skipped, and their delivered reminders are removed. If the app isn't opened for a week,
  reminders stop rather than pile up.
- The 64-pending limit is shared: bill reminders are now capped at 56 (was 60) and daily reminders at 7.
- Text is fixed and private ("Ready for your Daily Tally?", "Take a moment to review today's records."), with no
  amounts, accounts or descriptions. There are no push notifications, no APNs and no new capabilities.
- Since 2.3 these reminders are part of Smart Check-Ins ([CHECK_INS.md](CHECK_INS.md)): the same reminders, with an optional
  smart time, and at most 8 pending. `DailyReminderSettingsSection` became `SmartCheckInsView`.

### Backup

There is a new optional `dailyReviews` section (`BackupDailyReviewData`). The payload version stays 1: older builds
skip the section and lose only review history. Validation refuses the whole backup for duplicate ids or days,
impossible or future days (more than 2 days after export), unknown statuses, a declaration that doesn't fit the
status, negative revisions or malformed fingerprints. An unknown time zone becomes the current one. Restore only
**adds** review rows for days without one. It never edits, deletes, matches or reconciles a transaction. A restored
day whose records differ shows "Needs another look". Delete All Data removes all reviews.

### Tally Confidence integration

There is a separate section, **Your daily reviews**, on the Tally Confidence detail screen. It shows days
reviewed out of days started, no-activity and no-spending days, and days changed since review. It is labelled
as the user's own confirmation, distinct from record completeness, statement-line review, validated statement
balances and statement-supported spending. **The Phase 1 overall figure and formula are unchanged.** A future
scoring revision could add `DailyReviewCoverage.measure` as a fourth indicator kind
(`ConfidenceIndicatorKind.dailyReview`), counted in the average only with approval. A review never sets
`isVerified` or touches statement matches.

### Quick Capture integration

`QuickCaptureRoute.newOnDay(type, day)` dates the draft on the reviewed day: now for today, noon for past days. A
"For Tuesday, December 8" banner shows when the date isn't today, and repeating keeps that day. Validation,
currency and payment-method rules are unchanged. Quick Capture opens over the review sheet, so saving or
cancelling returns to the review, which refreshes on every save. A failed save changes nothing, and Undo removes
the record (the day then matches its review again). Quick Capture's hand-offs (full editor, receipt) continue
from the review. Completing a review never creates a transaction.

### Tally Rings (Phase 4) preparation

`DailyRingSignals` gives deterministic inputs: daily record review (reviewed / started days), daily awareness
(looked at / started days) and weekly statement reconciliation (reviewed / all statement lines in a week). None of
them depends on amounts or purchase counts. No rings, streaks or achievements are built.

*Phase 4 note:* the Daily Review ring counts with `DailyReviewCoverage` directly. `DailyRingSignals` is not used:
its line-based statement signal was replaced by the stricter per-statement rule in the Statements ring. It is left
in place (tested, unused by the app) and can be removed at consolidation.

### Privacy and security

Fully offline, with no new dependencies, network access, capabilities or permissions. Notification permission is
the existing one and is asked only on opt-in. Every new screen is presented inside `LockGate` and under the privacy
shield. The card and sheets live in `RootTabView`, which is shown only when unlocked. Nothing is logged. Review rows
hold no financial amounts.

### Files

New: `Services/TallyDaily.swift` (pure rules), `Services/DailyReviewRepository.swift` (store, summaries, backup
section), `Services/DailyReminders.swift`, `Models/DailyReview.swift`, and `Features/Daily/` (`DailyTallyModel`,
`DailyTallyCard`, `DailyReviewView`, `DailyCalendarView`, `DailyReminderSettingsSection`,
`DailyReviewConfidenceSection`). Tests: `Tests/TallyDailyTests.swift` (38) and
`Tests/TallyDailyIntegrationTests.swift` (28).

Changed: `Models/Schema.swift` (V8), `Services/BackupService.swift` (section, restore, delete all, summary
count), `Services/BillReminders.swift` (cap 56), `App/AppContainer.swift`, `App/RootTabView.swift`,
`Features/Dashboard/DashboardView.swift`, `Features/Dashboard/TallyConfidenceDetailView.swift`,
`Features/Settings/SettingsView.swift`, `Features/QuickCapture/QuickCaptureModel.swift` and `QuickCaptureView.swift`.
Updated tests: `InstallReadinessTests`, `PhaseDBackupTests`, `UpdateSafetyTests`.

### Performance

The card, review and calendar each do one date-range fetch (at most 62 days, plus a 2-day margin) and never scan
the whole history. Review rows are few and read directly. `testWeekAndMonthSummariesWithLargeHistories` times
week and month summaries at 1k, 10k and 50k transactions (it prints `TallyDailyPerf`). **Actual results: none yet**
(not run). `transactionDate` has no index (SwiftData indexes need iOS 18), so each fetch is a table scan in SQLite.
It is expected to be fast at 50k but has not been measured.

### Remaining limitations

- Swift not compiled; 66 new tests and 3 updated tests not run. Nothing was tried on a simulator or a device.
- No real screenshots: the mockups in project files (`momentum/phase3-mockups/`) are conceptual.
- Scan Receipt leaves the review for the Import tab. The review reopens from Home, not automatically after a
  receipt is saved.
- Reminders stop after 7 days without opening the app (an iOS limitation, chosen over unconditional repeats that
  couldn't skip reviewed days).
- Catch-up for many missed days is left for Phase 6.

### Test results (Phase 1–3)

| Check | Result |
|---|---|
| `python tools/check_sources.py` | OK (163 Swift files) |
| `python tools/check_app_store.py --release` | OK |
| `python tools/check_workflows.py` | OK |
| `tools/tests` (pytest) | 131 passed, 12 subtests passed |
| Swift build and XCTest | **Not run** (no toolchain; CI push not approved). 152 new Swift tests written: Phase 1 42, Phase 2 44, Phase 3 66 |

---

## Phase 4: Tally Rings

### Objective

Show progress on three recurring reviews that keep records accurate (closing each day, reconciling imported
statements, and the monthly balance check-in) as three concentric rings. The rings measure only those reviews. They
never look at how much is earned, spent, owed or saved, are not a score, are never added together, and never verify
a transaction.

### Implementation checklist

- [x] Pure `TallyRingsService` (no SwiftData, no clock): kinds, availability, periods, progress, evidence, next step
- [x] Daily Review ring from Tally Daily's states, with an optional weekly goal kept apart from coverage
- [x] Statements ring from statement lines, the existing balance validator and the existence of linked transactions
- [x] Balance Check-In ring from monthly check-ins only (no per-account balances exist)
- [x] Loader with bounded reads, and a cached model that recalculates only when its key changes
- [x] Rings inside the existing "Your Daily Tally" card (no new Home card); Tally Rings screen; one screen per ring
- [x] Info sheet, VoiceOver values, Reduce Motion, increased contrast, Dynamic Type layout, one light haptic
- [x] Privacy-safe `TallyRingSummary` (counts only) for later phases
- [x] No schema change; weekly goal in UserDefaults
- [x] 31 unit and 31 integration tests written (not run)
- [x] Conceptual mockup board (`momentum/phase4-mockups/tally-rings-mockups.png` in project files)

### Architecture

| Piece | File | Role |
|---|---|---|
| `TallyRingsService` and value types | `Services/TallyRings.swift` | Pure rules. Input: today, first weekday, goal, tracking start, the week's `DailyDayState`s, per-statement counts and verdicts, check-in months. Output: `TallyRingSnapshot` |
| `TallyRingsLoader`, `TallyRingsModel`, `TallyRingsPreferences` | `Services/TallyRingsLoader.swift` | Reads the store into the input, keeps the latest snapshot, counts milestone transitions |
| `TallyRingsGraphic`, `TallyRingLegendRow`, `TallySingleRing` | `Features/Rings/TallyRingsGraphic.swift` | Drawing and accessible legend |
| `TallyRingsDetailView`, `TallyRingDetailView`, `TallyRingActionButton`, `TallyRingsInfoSheet` | `Features/Rings/TallyRingsViews.swift` | Screens; every action opens an existing screen |

Nothing is duplicated. Daily states come from `DailyReviewRepository.summaries` (Phase 3) and are counted with
`DailyReviewCoverage`. Statement balances use `StatementRepository.balanceInput` and `StatementBalanceValidator`.
Next steps open Daily Tally's review sheet, `StatementDetailView`, `ReconciliationOverviewView`, the Import tab or
`MonthlyCheckInView`.

### Formulas

| Ring | Completed | Total | Period | Not measured when |
|---|---|---|---|---|
| Daily Review (green, outer) | Days in the week, from the first review day and up to today, whose state is **reviewed** (everything recorded, no spending, or no activity) and unchanged since | Days in the week from the first review day up to today | Current calendar week, starting on the app's "First day of week" setting | No review has ever been made: "Review a day to start this ring." |
| Statements (lavender, middle) | Statements in the window that are **reconciled** (rule below) | Statements whose balance day (period end, or import date if no period) is in the window | Last 90 days, ending today | No statements: "Not applicable — no statements imported." None in the window: "No statements from the last 90 days." |
| Balance Check-In (gold, inner) | Tracked currencies with a check-in for the current month | The preferred currency plus every currency checked in during the last 3 months | Current calendar month | No check-ins ever: "No balance check-ins yet." |

A statement is reconciled only if **all** hold: no line is unmatched or suggested; every confirmed or created line
still points to an existing transaction; `StatementBalanceValidator` says `verified` (which needs opening and
closing balances, no unread lines, and lines that add up with no running-balance break); and at least one line was
confirmed or turned into a transaction. So importing, reviewing every line, skipping every line, missing balances,
unread lines, a balance difference or a deleted match each keep a statement open. The stored
`reconciliationStatus` is not trusted; status is derived fresh. Status order on screen: lines open, then deleted
matches, then balance differences, then balance not proven, then nothing confirmed.

Fractions are never stored. `coverageFraction = completed / total` only when the ring is measured and total > 0;
otherwise nil, and the ring draws a dashed track instead of 0 %. Nothing divides by zero.

### Goal versus coverage

The weekly goal is optional (No goal, 1–7 days; default 5). The count ("4 of 5 days so far") is always the
coverage. With a goal, the ring fills toward the goal: `min(completed, effectiveTarget) / effectiveTarget`, where
`effectiveTarget = min(goal, tracked days this week)`, so a first, partial week never asks for more days than it
has. Remaining days are the future tracked days plus today if it isn't reviewed. If the goal can no longer be met,
the screen says "Not this week", never "failed". Without a goal the ring shows coverage, and it is complete when every
elapsed day is reviewed.

### Edge cases

- Future days are never counted; days before the first review are never missed. A restored history counts from
  its first review day.
- A day that changed after its review drops out of the count and the ring says why (Tally Daily's explanation,
  e.g. "1 record was added after you reviewed this day."). Looking at it again restores it. The earlier review is
  kept.
- Started ("Review later") days are not reviewed; they're listed as "Started, not finished".
- Time zones and daylight saving follow Tally Daily: a reviewed day keeps the zone it was reviewed in, and weeks are
  calendar days, so a 23- or 25-hour day is still one day.
- Recording transactions, spending more, or earning less never adds progress: new records can only reopen a
  reviewed day.

### Home and screens

The rings sit inside the existing "Your Daily Tally" card rather than a new card. The card's week strip now shows
the current calendar week (the same days the ring counts) instead of the last seven days, so the strip is the ring's
breakdown and no number appears twice. At accessibility text sizes the rings stack above the legend. When today is
already reviewed, the card offers at most one next step from the Statements or Balance ring (only if measured).
Footer links: Tally Rings and Review history. The ⓘ button opens the explanation.

The Tally Rings screen shows the large rings, each ring with its count and period, and eight weeks of Daily Review
history (Tally Daily is the only ring with stored history; statement and balance rings show the current state).
Each ring screen shows the exact count, period, completion or reopened message, next step, evidence and the
counting rule. The goal picker is on the Daily Review screen; changing it updates the rings at once without a
reload and without a milestone.

Completion messages: "Your daily review is complete.", "Your imported statements are reconciled.", "Your balance
review is up to date." One `.success` haptic when a ring becomes complete during the day; staying complete, opening
the app on a new day, or lowering the goal never triggers it. No streaks, badges, confetti or continuous animation.

### Integration with Phases 1–3

- Tally Confidence: unchanged formula and report (tested). The rings are a separate surface, never summed into it.
- Quick Capture: an add, edit or Undo saves the context, and the card refreshes on `ModelContext.didSave`.
- Tally Daily: the source of truth. No new persistence or reminders.

### Persistence and backup

No schema change and no new model: schema stays 8.0.0. The only new stored value is `tallyRings.weeklyGoal`
(UserDefaults, an integer number of days, no financial data). Like other device preferences it is not in backups,
so a restore on a new device uses the default goal. Ring progress is derived, never stored or exported. Restored
reviews only feed the count; they never authorize changing or deleting a transaction.

### Accessibility

Each ring has an icon, a name and its count in words, so nothing depends on colour. VoiceOver reads each ring, for
example "Daily Review: 4 of 5 days so far. Weekly goal 5 days". Not-measured rings read their reason. Animation
runs only when values change and is skipped with Reduce Motion. Tracks are stronger with Increase Contrast. Tap
targets are at least 44 points. Ring colours: the brand colour, `Theme.ringStatement` and `Theme.ringBalance`, for graphics and icons,
not body text.

### Privacy and security

Fully offline. No new dependency, permission, entitlement, App Group, extension or network access. Nothing is
logged. The rings live inside Home, behind the app lock and privacy shield. `TallyRingSummary` holds counts, totals
and completion only (no amounts, names, merchants, accounts or dates other than the day), and nothing uses it yet.

### Performance

Per refresh: one week-range transaction fetch (via Tally Daily, 7 days plus a 2-day margin), up to 5 review rows for
the first review day, all statements and accounts (few), lines only for statements in the window, one fetch by id
to check linked transactions exist, and all monthly check-ins (few, no amounts read into the input). Never a
whole-history scan. The model recalculates only when its key changes (a save, a new day, the goal, week start or
currency). `testRingsWithLargeHistories` times a snapshot at 1k, 10k and 50k transactions with 12 statements of
40 lines and 24 check-ins (prints `TallyRingsPerf`). **Actual results: none yet** (not run).

### Files

New: `Services/TallyRings.swift`, `Services/TallyRingsLoader.swift`, `Features/Rings/TallyRingsGraphic.swift`,
`Features/Rings/TallyRingsViews.swift`. Tests: `Tests/TallyRingsTests.swift` (31) and
`Tests/TallyRingsIntegrationTests.swift` (31).

Changed: `Utilities/Theme.swift` (two ring colours), `Features/Daily/DailyTallyCard.swift` (rings in the card, ⓘ,
footer, haptic), `Features/Daily/DailyTallyModel.swift` (current calendar week), `Services/DailyReviewRepository.swift`
(`firstReviewDay()`).

### Tests

Unit: week boundaries (first weekday, month and year), awaiting state, future days, first use, clamped start,
every declaration, reopened days, goal versus coverage, mid-week and out-of-reach goals, first-week scaled goal,
statement status rules, not applicable, old statements, partial reconciliation, recommendation priority, check-ins
(none, this month, stale, several currencies, year boundary, no account balances), empty data, random bounds,
milestones, privacy summary, wording (no shame words), accessibility values, goal preference, stable keys.

Integration (in-memory SwiftData): empty store; real reviews; first use mid-week; started days; no-spending and
no-activity days; reopening after an add and re-review; edits, moves and deletes; Quick Capture add and Undo;
recording many transactions adds nothing; goal versus coverage; travel; daylight-saving week; reconciled statement
through the real validator; created lines; open lines despite a stored "reconciled"; all skipped; deleted match;
missing balances and unread lines; balance difference; partial reconciliation; old statements; statement without a
period; check-ins this month, last month and per currency with no amounts shown; backup restore (goal not in the
backup); schema still 8.0.0 with 21 models and no ring model; Tally Confidence unchanged; cached model and
milestones; goal change without a milestone; timing at 1k/10k/50k.

### Remaining limitations

- Swift not compiled; the 62 new tests have not run. Nothing was tried on a simulator or a device.
- No real screenshots: the mockup board is conceptual.
- Statement and balance rings have no history (past states aren't stored).
- The week strip shows days before the first review as "not reviewed" (grey), while the ring doesn't count them.
- The goal isn't backed up and resets to 5 days on a new device.
- `DailyRingSignals` (Phase 3) is now unused by the app and could be removed at consolidation.

### Future integration points

`TallyRingSnapshot.privacySafeSummary` (`TallyRingSummary`, Codable, counts only) is the interface for widgets,
App Intents or a Watch app in later phases. Streaks and achievements (Phase 7) can read the same snapshot; none are
built here.

### Test results (Phase 1–4, at the end of Phase 4)

| Check | Result |
|---|---|
| `python tools/check_sources.py` | OK (169 Swift files) |
| `python tools/check_app_store.py --release` | OK |
| `python tools/check_workflows.py` | OK |
| `tools/tests` (pytest) | 131 passed, 12 subtests passed |
| Swift build and XCTest | **Not run** (no toolchain; no push until the final consolidated delivery). 214 new Swift tests written: Phase 1 42, Phase 2 44, Phase 3 66, Phase 4 62 |
| Simulator / device | **Not run** |

---

## Phase 5: Tally Financial Inbox

### Objective

"Capture now. Review later. Record once." One place that shows what is still waiting to become a correct record:
receipts saved for later, unfinished Quick Add entries, statements with work left, files picked this session, and
possible duplicates. The inbox is a view over what the app already stores. Opening it creates, changes or deletes
nothing, and nothing in it is counted in any total until it is recorded through the existing flows.

### Implementation checklist

- [x] Pure `FinancialInboxService` (sources, 11 statuses, allowed transitions, actions, filters, sort, summary)
- [x] Loader that derives items from receipts, drafts, statements, session files and recent expenses; cached model
- [x] Receipt saved for later: a pending `Receipt` row with no transaction, reviewed later in the existing review
- [x] Possible matches for a receipt (existing reconciliation scorer, at most 3, evidence listed); attach with
      confirmation, amount never changed
- [x] Quick Add "Later": unfinished entries stored as `InboxDraft` (schema 9.0.0, approved), finished or discarded later
- [x] Statements with open lines, deleted matches, unread lines or balance problems shown as one item each
- [x] Files picked this session (reading, password needed, failed, ready) shown and recoverable; memory only
- [x] Possible duplicates from the last 60 days with "Not a Duplicate"; same rule now used by Tally Confidence
- [x] Batch actions limited to discarding, removing session files and "Not a Duplicate", each confirmed; no
      approve-all
- [x] Backup section for drafts; Delete All Data removes drafts and pending receipts and reports leftover image files
- [x] Home entry inside "Your Daily Tally"; Daily Review and Tally Confidence point to the inbox
- [x] Phase 6 hand-off: `FinancialInboxCatchUpIndex` (interface only)
- [x] 29 unit and 32 integration tests written (not run)
- [x] Conceptual mockup board (`momentum/phase5-mockups/tally-inbox-mockups.png` in project files)

### Schema 9.0.0 (approved 2026-12-10)

Approved for Quick Capture drafts only: one new model, `InboxDraft`, in `TallySeamSchemaV9` with a lightweight
V8 → V9 stage (adds one table, no relationships). `TallySeamCurrentSchema` is now V9 (22 models). Proposal:
`momentum/phase5-draft-schema-proposal.md` in project files.

Differences from the proposal, both narrower or safer:

- Only expense and income drafts are allowed. Transfers and adjustments are not offered as drafts (a transfer needs
  two accounts, and the brief asked only for unfinished Quick Add entries).
- An `isRefund` flag was added so an unfinished refund stays a refund when finished.

Rules: amount optional (when present, within the money limit), 3-letter uppercase currency, text within the backup
text limit, and at least an amount or some text. At most 1,000 drafts. Finishing a draft inserts the transaction
through the normal validation and deletes the draft in the same save; if that save fails, both stay as they were.
Undo removes the transaction and restores the draft in one save. Unknown category or payment method ids are dropped
when the draft is opened to finish it, never trusted, and the normal transaction validation runs on save. A draft is never read by totals, budgets, reports, balances,
reconciliation, Daily or Rings.

### Architecture

| Piece | File | Role |
|---|---|---|
| `FinancialInboxService`, items, statuses, transitions, `FinancialInboxMatcher`, `DuplicatePairFinder`, batch, catch-up index | `Services/FinancialInbox.swift` | Pure rules. No SwiftData, no clock |
| `FinancialInboxLoader`, `FinancialInboxModel`, `FinancialInboxDismissals`, `FinancialInboxRoute` | `Services/FinancialInboxLoader.swift` | Reads the store into the input; caches the snapshot by a key; stores "Not a duplicate" pair keys |
| `InboxDraft` | `Models/InboxDraft.swift` | The only new stored model |
| `InboxDraftRecord`, `InboxDraftRules`, `InboxDraftRepository`, `BackupInboxDraftData` | `Services/InboxDraftRepository.swift` | Draft validation, save, finish, undo, discard, backup |
| `FinancialInboxSheet`, `FinancialInboxView`, rows | `Features/Inbox/FinancialInboxView.swift` | List, filters, search, sort, selection and batch bar |
| `FinancialInboxDetailView` | `Features/Inbox/FinancialInboxDetailView.swift` | One item: evidence, actions, Review Next |
| `FinancialInboxCapture` | `Features/Inbox/FinancialInboxCapture.swift` | Add menu: camera, photo, file, or an entry to finish later |

Reused, not duplicated: receipt reading (`ReceiptScannerViewModel`, Vision on device), `ReceiptReviewView`,
`StatementReconciliationService.candidate` for receipt matches, `DuplicateDetectionService` and `ImageFingerprint`,
`StatementDetailView`, `StatementPreviewView`, `CSVImportView`, `PDFPasswordView`, `TransactionDetailView`, Quick
Capture, and the import center. The import center (`ImportCenterModel`) moved from the receipt scanner's local state
into `AppContainer`, so files picked in the Import tab and in the inbox are the same session list.

### Sources and states

| Source | Comes from | Shown when | Statuses |
|---|---|---|---|
| Receipt | `Receipt` rows not attached to any transaction | Saved for later (pending), or its transaction was deleted | Captured (no text read), Ready for review, Missing information, Possible match |
| Unfinished entry | `InboxDraft` rows | Always, until finished or discarded | Ready for review, Missing information (no amount) |
| Statement | `ImportedStatement` with its lines | Lines to decide, a deleted match, unread lines, or a balance that doesn't add up | Needs reconciliation, Possible match (suggested lines), Missing information |
| Session file | Files picked this session (memory only) | Until saved, removed, or the app closes | Reading, Password required, Couldn't be read, Ready for review |
| Possible duplicate | Two expenses in the last 60 days | Same amount, currency, day and similar merchant, not dismissed | Possible match |

Reviewed, Recorded and Dismissed are end states; such items leave the list (the detail screen says "no longer
waiting"). Attaching a receipt and "Not a Duplicate" go through `FinancialInboxOperations`, which asks
`FinancialInboxTransitions` first; for example nothing goes to Recorded except through a completed save or attach, and an
item that changed since it was shown is refused with a message. A restored "reviewed" receipt with no transaction is not trusted: it comes back
as an item with the note "It was saved with a transaction that has since been deleted."

### Matching and duplicates

- Receipt matches use the existing reconciliation scorer against expenses that have no receipt, in the same
  currency, within the scorer's window (2 days plus the 5-day extended search). Refunds and income are never
  candidates. Weak matches are dropped; at most 3 are shown with their reasons. A receipt never shows the card used,
  so that is listed as unknown evidence.
- Attaching asks first and says that the transaction's amount and details stay as they are. Only a transaction
  without a receipt can take one (one receipt per transaction in the current model).
- Possible duplicates: expenses only, same amount, currency and day, refund flag part of the key, merchant
  similarity from `DuplicateDetectionService`. Not paired: two transactions that are both supported by statement
  lines, or two with different known payment methods. Nothing is merged or deleted; "Compare" opens both
  transactions, and "Not a Duplicate" stores the pair key (UUIDs only, at most 500, in UserDefaults). The inbox menu
  (Sort and select) can suggest the pairs set aside again.
- Tally Confidence now uses the same duplicate rule and the same dismissals (below), so Home and the inbox agree.

### Capture and review flows

- Add to Inbox offers only what works today: Take Photo of a Receipt (when a camera exists), Choose Receipt Photo,
  Choose Statement or File, Start an Entry to Finish Later. Screenshots, voice, Siri, Watch and Share are not shown.
- A receipt photo is read on the device, saved as a pending receipt right away (the image goes to the existing
  protected receipt storage), then the review opens. If that save fails, the user is told and the review still opens.
- In the review: Save records the expense and marks the receipt reviewed in one save; Link attaches it; Leave for
  Later keeps it pending; Discard (confirmed) deletes the receipt row and then its image. A double tap can't save
  twice.
- Quick Add gains a "Later" button next to Save. It stores the entry as a draft and shows "Saved to Inbox". Finishing
  a draft opens Quick Add with the entry filled in; Save confirms it. If the draft was removed meanwhile, nothing is
  saved and the user is told.
- Statements open the existing statement screen; every line is still decided there one at a time.
- A session file can be previewed, mapped (CSV), read as a receipt, unlocked with a password, chosen again, or
  removed. A CSV file leaves the list after a successful import.

### Batch review

Select mode offers only: Discard receipts, Remove files, Not a Duplicate, Discard unfinished entries. Each asks for
confirmation with the count and runs item by item, reporting failures separately. There is no "approve all",
"record all" or "link all".

### Home and integration with Phases 1–4

- Home: a Financial Inbox row inside "Your Daily Tally" ("5 items waiting", "2 ready · 1 possible match"). No new
  Home card. The card's old "N items to look at" line is now "N records today are missing details".
- Daily Review: the "Worth a look" card links to "N inbox items from this day" and "N items waiting in your
  Financial Inbox", in place of the pending-receipts label.
- Tally Confidence: "Finish receipt reviews" and "Check possible duplicates" now open the inbox. **Rule change:**
  possible duplicates now use `DuplicatePairFinder`, so a refund no longer pairs with a purchase, two transactions on
  different known payment methods are not flagged, and dismissed pairs are excluded. Only the outstanding count and
  recommendations change; the indicator formulas are unchanged.
- Tally Rings and Tally Daily: drafts and pending receipts are not records, so they never change a day's state or a
  ring (tested).

### Persistence, backup and delete

- New stored data: `InboxDraft` rows (schema 9.0.0) and pending `Receipt` rows (an existing model and status).
  UserDefaults holds only "Not a duplicate" pair keys (no amounts).
- Backup: optional `drafts` section (payload version stays 1). Validated as a whole (at most 1,000, unique ids, the
  draft rules); one bad draft refuses the backup. Restore skips drafts that already exist and drops unknown payment
  methods. Older backups without the section restore as before. Dismissed duplicate pairs are a device preference
  and not backed up.
- Delete All Data removes drafts, pending receipts, session files and dismissals. It now returns a
  `DeleteAllDataResult` and, if some receipt image files couldn't be removed, says so instead of claiming success
  (the launch cleanup tries again).
- Fix: "Remove unattached receipts" in Settings now leaves receipts saved for later alone.
- Session files stay in memory only. No PDF is copied into persistent storage and no PDF password is kept.

### Privacy and security

Fully offline: on-device Vision only, no new network call, dependency, permission, entitlement or extension. Nothing
financial is logged. The inbox lives inside the app, behind the app lock and privacy shield; thumbnails load only
inside it. The separate pre-release security remediation is still unverified and is not part of this work. The PDF
reading path is unchanged; anything about its safety belongs to that separate audit.

### Performance

Per refresh: receipts not attached to a transaction; one date-range fetch of expenses without a receipt around those
receipts, bucketed by day; image fingerprints parsed once; statements with their lines; drafts; expenses from the
last 60 days for duplicates. No whole-history scan. The model recalculates only when its key changes (a save, a new
day, session files, a dismissal). `testInboxWithLargeHistories` times a snapshot at 1k, 10k and 50k transactions,
and `testLargeInbox` with 1,000 pending receipts, 1,000 drafts and 5,000 statement lines (both print
`FinancialInboxPerf`, bound under 20 seconds). **Actual results: none yet** (not run).

### Files

New: `Models/InboxDraft.swift`, `Services/InboxDraftRepository.swift`, `Services/FinancialInbox.swift`,
`Services/FinancialInboxLoader.swift`, `Features/Inbox/FinancialInboxView.swift`,
`Features/Inbox/FinancialInboxDetailView.swift`, `Features/Inbox/FinancialInboxCapture.swift`. Tests:
`Tests/FinancialInboxTests.swift` (29) and `Tests/FinancialInboxIntegrationTests.swift` (32).

Changed: `Models/Schema.swift` (V9), `Services/BackupService.swift` (drafts section, delete result, unattached fix),
`Services/ReceiptRepository.swift` (save pending, record, attach, discard), `Services/TransactionRepository.swift`
(`receiptAlreadyRecorded`), `Services/StatementImportService.swift` (`addedAt`), `Features/Import/ImportCenter.swift`,
`Features/ReceiptScanner/*` (stored-receipt review, shared import center), `App/AppContainer.swift`,
`App/RootTabView.swift`, `Features/QuickCapture/*` ("Later", drafts), `Features/Daily/DailyReviewView.swift`,
`Features/Daily/DailyTallyCard.swift`, `Services/TallyConfidenceService.swift`, `Services/TallyConfidenceLoader.swift`,
`Features/Dashboard/TallyConfidenceCard.swift`, `Features/Dashboard/TallyConfidenceDetailView.swift`,
`Features/Settings/DataManagementView.swift`.

Existing tests changed: `InstallReadinessTests` (V9 is latest, 22 models), `PhaseDBackupTests` (schema snapshot and
payload keys), `UpdateSafetyTests` (InboxDraft stored values), `TallyRingsIntegrationTests`
(`testSchemaIsStillVersionEightWithNoRingModels` renamed `testRingsAddNoStoredModels`: V8 has 21 models, V9 adds only
`InboxDraft`). **Phase 3 omission fixed:** the `expectedSchemaShape` snapshot in `PhaseDBackupTests` was missing
`DailyFinancialReview` since Phase 3; it now lists it, and `InboxDraft`.

### Tests

Unit: transitions, states, capture methods offered, receipt states and match evidence, duplicate rules and keys,
statement items, session files, processing, drafts and draft rules, JSON round trip, summary wording, empty state,
filters, recent and older, Review Next, day filter and catch-up index, batch eligibility and results, the dismissals
store, card repayments and transfers never matched or paired, an oversized file kept visible and recoverable, a
cancelled read leaving nothing, and words plus an icon for every status and source.

Integration (in-memory SwiftData): opening the inbox creates nothing; empty store; receipt saved for later; record
once; failed record keeps the receipt; match and attach without changing the amount; attach refused when the target
has a receipt; discard removes only the receipt; a deleted transaction brings its receipt back without trusting the
old status; unattached cleanup keeps pending receipts; receipt with no text and same-image flag; drafts never counted
until finished; invalid finish keeps the draft; update, discard and the 1,000 limit; Quick Capture "Later" and
finish; finishing a removed draft saves nothing; stale category and payment method dropped; statements (open,
reconciled, deleted match, unread lines); session files and passwords never stored; duplicates and "Not a
Duplicate"; refund versus purchase; backup round trip; restored reviewed status not trusted; invalid drafts section
refuses the backup; Delete All (complete and incomplete); V8 → V9 migration keeps everything; Confidence, Daily and
Rings; timing at 1k/10k/50k and a large inbox.

### Remaining limitations

- Swift not compiled; the 61 new tests have not run. Nothing was tried on a simulator or a device.
- No real screenshots: the mockup board is conceptual.
- A transaction holds one receipt, so a second receipt for the same purchase can't be attached (it can be recorded
  or discarded). Supporting a transaction with both a receipt and a statement line works.
- Session files are lost when the app closes (by design; no raw statement storage without approval).
- Screenshots, voice, Siri, Watch and Share capture are not built.
- Dismissed duplicate pairs are per device and not backed up.
- Two unverified migrations (8.0.0 and 9.0.0) are now stacked before the first CI compile.

### Future integration points

`FinancialInboxCatchUpIndex` groups waiting items by the day the payment happened (undated items kept apart) for a
Phase 6 Catch-Up Mode. Nothing of Phase 6 is built.

### Test results (Phase 1–5)

| Check | Result |
|---|---|
| `python tools/check_sources.py` | OK (178 Swift files) |
| `python tools/check_app_store.py --release` | OK |
| `python tools/check_workflows.py` | OK |
| `tools/tests` (pytest) | 131 passed, 12 subtests passed |
| Swift build and XCTest | **Not run** (no toolchain; no push until the final consolidated delivery). 275 new Swift tests written: Phase 1 42, Phase 2 44, Phase 3 66, Phase 4 62, Phase 5 61 |
| Simulator / device | **Not run** |

---

## Phase 6: Tally Catch-Up

### Objective

Help someone who stopped reviewing for a while come back without guilt or a wall of chores: see what is waiting,
pick a sensible way back, go through days one at a time, and finish with an honest summary. Catch-up never marks a
day reviewed, never records or deletes anything for the user, never estimates spending, and never claims that the
records are complete.

### Implementation checklist

- [x] Pure detection service `TallyCatchUpService`: days to review, days to look at again, receipts, unfinished
  entries, statements and their open lines, failed or locked session files, possible duplicates, a due monthly
  check-in.
- [x] Tracking-start policy (first review, first record entered, or a chosen day; never later than today).
- [x] Home: one catch-up row inside "Your Daily Tally" (no new card), shown only when useful, with "Not Now" and
  "Hide for a Week". It replaces the inbox row while shown, so no count appears twice.
- [x] Welcome Back with four ways back: Import a Statement, Review Your Financial Inbox, Review Day by Day, Start
  Fresh Today (plus the catch-up calendar).
- [x] Choose days: quick ranges of 3, 7, 14 and 30 days (shortened to the tracking start, repeats dropped) and a
  custom range of up to 365 days.
- [x] Guided day: totals by currency, transfers apart, the day's records, inbox items dated that day, statement
  lines dated that day, missing details; Add Missing Transaction (Quick Add dated that day), Scan Receipt, Inbox
  Items; Daily Tally's own declarations; Skip for Now, Next Day, Pause Session.
- [x] Smart recommendations with a reason each, at most five.
- [x] Statement-assisted catch-up (saved statements only; import offered as an option).
- [x] Session progress, pause and resume, worked out from the store; only navigation kept in preferences.
- [x] Live recalculation after any save.
- [x] Catch-up calendar on Daily Tally's calendar logic, calm colours, session days tinted.
- [x] Completion summary with attributable counts only.
- [x] Phase 7 completion events (facts only, no rewards).
- [x] No new notification system: Daily reminders unchanged.
- [x] Tests (29 unit, 31 integration including performance), mockup board, this section, cumulative patch.

### Architecture

| Layer | Type | Role |
|---|---|---|
| Rules (pure) | `TallyCatchUpService`, `TallyCatchUpConfig` | Tracking start, ranges, snapshot, stretches, tasks, recommendations, Home suggestion, sessions, progress, completion, Phase 7 events |
| Inputs | `CatchUpInput`, `CatchUpDay`, `CatchUpInboxCounts`, `CatchUpStatementInput` | Built from Daily Tally states, the Financial Inbox snapshot and saved statements. Days carry state, record count and review time only, no amounts |
| Loader (reads only) | `TallyCatchUpLoader` | Day states in batches of 62 days (Tally Daily's limit), statements, check-in due (Tally Rings' rule), statement coverage, records added, baseline and attribution |
| Preferences | `CatchUpPreferences` | The session's days and place, a "not now" day and a chosen start day, in UserDefaults |
| Models | `TallyCatchUpModel` (Home), `CatchUpSessionController` (app), `CatchUpWorkspace` (sheet) | Recalculate only when a key changes: a save, a new day, the inbox, or a catch-up preference |
| Screens | `Features/CatchUp/*` | Home row, Welcome Back, Choose Days, guided day, calendar, completion |

### Detection and eligibility

- A day is **to review** when Tally Daily says it is not reviewed or only started, and **to look at again** when it
  was reviewed and its records changed since (added, removed, amount, type or date). Reviewed days with any of the
  three declarations count as reviewed. Future days and today are never in a catch-up range.
- Each piece of work is counted once: a statement counts once however many lines are open (the lines are listed as
  part of it); a duplicate pair is one item; an inbox item is on its payment day or with the undated items, never
  both.
- **Stretches**: runs of at least 3 open days in a row (reopened days aren't part of a stretch; they get their own
  "Look again" step first).
- **Home** shows the row only for someone who already uses Daily Tally (any review history) and has at least 2 open
  days in the window, or has a paused session. One open day is left to Daily Tally's own card. "Not Now" hides it
  until tomorrow and "Hide for a Week" for 7 days; starting a session clears either.
- **Recommendations**, in order, at most 5: look again at changed days; review the longest stretch together (or
  review the open days); finish unfinished entries; review receipts; reconcile up to 2 saved statements with open
  work (those covering the range first); import a statement, only when a stretch exists and no saved statement's
  period covers it, worded "If you have a bank or card statement covering these days..."; record this month's
  check-in when due; check possible duplicates. No recommendation names an amount.

### Tracking-start policy

- A chosen start day wins. Otherwise the earlier of the first reviewed day and the day the first transaction was
  **entered** (its creation time, not its date), so older records imported later don't create a backlog. Never later
  than today. With neither, there is nothing to catch up on.
- Home looks at most 30 days back (from the start or 30 days ago, whichever is later, through yesterday). A restored
  backup can carry old entry times; the 30-day window still bounds the suggestion.
- Quick ranges never reach before the start. A custom range can (up to 365 days) because the user chose it.
- "Start Fresh Today" sets the chosen start to today and ends any session. No review is added or removed, nothing is
  deleted, and earlier days stay reviewable. "Use Automatic Start" goes back to the rule above.
- An update from an older version (V7 or V8 store) has no review history, so nobody is greeted with a backlog.

### Dates and time zones

Days are Gregorian calendar days (`DayKey`). A reviewed day keeps the time zone it was reviewed in (Tally Daily's
rule); other days use the current zone, so travelling moves "today" but never reopens a reviewed day. Daylight-saving
days are one day each (23 or 25 hours). A record at 11:59 PM stays on its day. Statement lines and inbox items are
placed by their transaction or payment date, never by the import or scan date.

### Sessions: progress, pause and resume

- A session is a range, a current day, skipped days and a start time (`CatchUpSession`, Codable). It starts at the
  first open day and marks nothing reviewed.
- Progress is recomputed from Tally Daily each time: reviewed this session (review time after the session began and
  unchanged since), reviewed earlier, skipped, remaining. A day reopened by an edit shows as open again.
- Skip for Now leaves the day open and moves on; Next Day never returns the current day; "Review Skipped Days"
  clears the skipped list. Pause keeps the place; closing the sheet pauses too. Home then offers "Pick up where you
  left off."
- Stored sessions are validated before use: a damaged, impossible or future session is removed, never trusted.

### Statement-assisted catch-up

Only statements already saved are named. Their lines in the chosen days are counted by status (matched or added,
skipped, to decide) from one bounded fetch, and the guided day lists the lines dated that day with a link to the
statement. A statement without a known period is never assumed to cover a day. Importing goes through the existing
import flow and Financial Inbox; catch-up never confirms a match, never closes a day because a statement covers it,
and says that a statement covers one account (cash and other cards may be missing).

### Financial Inbox integration

Counts come from the Phase 5 inbox snapshot (actionable items only) and `FinancialInboxCatchUpIndex`. The guided day
lists items whose payment date is that day; undated receipts, files and statements are kept apart ("1 inbox item has
no date, so it isn't tied to any day"). Receipts and unfinished entries are never activity on a day and never count
in totals until the user records or finishes them.

### Bulk safety

There is no "approve all", no auto-review and no inferred "no spending". Ranges only choose which days to visit. Each
day is closed by the user with Tally Daily's own rules: an empty day allows only "No financial activity", a day with
spending only "Everything is recorded", and "No spending" and "No financial activity" each ask for confirmation.

### Financial integrity

Integer minor units throughout; totals by currency with no conversion; refunds reduce spending; transfers (card
repayments included) are shown apart and never as spending; cross-account purchases are never suppressed as
duplicates; drafts and pending receipts are never in totals; no zero-value transaction is created; nothing is
reconciled, merged or deleted automatically. Catch-up metadata can't authorize any change to a record: the
controller only moves between days, and tests check that every session action leaves transactions, reviews,
statement lines, receipts and drafts unchanged.

### Persistence, backup and delete

**No schema change** (still 9.0.0, 22 models). New UserDefaults keys, days and a start time only:

| Key | Holds |
|---|---|
| `catchUp.session` | JSON: session id, range (first and last day), current day, skipped days, start time, pause time |
| `catchUp.postponedUntil` | A day ("YYYY-MM-DD") until which Home hides the row |
| `catchUp.startDay` | The chosen start day ("YYYY-MM-DD") |

No amount, name or record is stored. Preferences are not in backups, so a restore doesn't bring back or change a
session; restored reviews give the same catch-up days. Delete All Data also clears these keys. What was waiting when a
session began (`CatchUpBaseline`, ids only) is kept in memory; after TallySeam closes, the summary says those counts
can't be attributed instead of guessing. `InboxDraftRepository` keeps an in-memory log of drafts finished (ids and
times, at most 2,000) so a finished draft can be told apart from a discarded one.

### Integration with Phases 1–5

- **Confidence**: formulas unchanged; catch-up doesn't read or change them (tested).
- **Quick Capture**: "Add Missing Transaction" opens Quick Add dated the guided day at noon; Undo works as before.
- **Daily**: catch-up reuses its states, declarations, calendar logic and day cards (`DailyTotalsCard` and
  `DailyRecordsCard` were extracted from the review screen and are shared). "No spending" days now have an outlined
  check in the calendar and legend. The Daily calendar's "coming later" text is replaced by "Catch Up on Several Days".
- **Rings**: formulas unchanged; a review made during catch-up counts for its own week only (tested).
- **Inbox**: counts and the catch-up index come from it; the Home row carries the inbox count while shown.

### Phase 7 completion events

`MomentumCompletionEvent` (computed, never stored or shown as a reward): a session finished (days reviewed),
returned after a break of 7 days or more, 7 days reviewed in a session, inbox backlog cleared. Never based on amounts
or record counts.

### Notifications

No new notification or permission. Daily Tally's reminders are unchanged; the Home row is the route back.

### Privacy and security

Fully offline: no network call, dependency, analytics, permission, capability or extension. Nothing financial is
logged. Screens live inside the app lock and privacy shield. Preferences hold days and times only. The PDF and import
paths are unchanged; no PDF password or raw statement copy is kept. The separate pre-release security remediation is
still unverified and is not part of this work.

### Performance

Day states are read in 62-day batches (one bounded transaction fetch per batch) and reduced to state, record count
and review time, so a 365-day range never holds every record at once. Statement coverage is one date-range fetch.
Home recalculates only when its key changes. `testCatchUpWithLargeHistories` times Home's suggestion and a 365-day
range at 1k, 10k and 50k transactions in three currencies with transfers, refunds, reviews and 100 inbox items;
`testCatchUpWithALargeInbox` uses 1,000 receipts, 1,000 unfinished entries and a 2,000-line statement. Both print
`TallyCatchUpPerf` with a bound under 20 seconds. **Actual results: none yet** (not run).

### Files

New: `Services/TallyCatchUp.swift`, `Services/TallyCatchUpLoader.swift`, `Features/CatchUp/CatchUpWorkspace.swift`,
`Features/CatchUp/CatchUpWelcomeView.swift`, `Features/CatchUp/CatchUpSessionView.swift`,
`Features/CatchUp/CatchUpCalendarView.swift`, `Features/CatchUp/CatchUpHomeRow.swift`. Tests:
`Tests/TallyCatchUpTests.swift` (29) and `Tests/TallyCatchUpIntegrationTests.swift` (31).

Changed: `App/AppContainer.swift` (session controller, route, `presentCatchUp`), `App/RootTabView.swift` (sheet;
closing it pauses), `Features/Daily/DailyTallyCard.swift` (Home row and refresh key),
`Features/Daily/DailyReviewView.swift` (shared day cards), `Features/Daily/DailyCalendarView.swift` (entry point,
legend), `Features/Daily/DailyTallyModel.swift` (outlined "no spending" mark), `Features/Settings/DataManagementView.swift`
(Delete All clears catch-up preferences), `Services/InboxDraftRepository.swift` (finished-draft log). No existing
test was changed.

### Tests

Unit (29): tracking start; suggestion, preset (with the start clamp) and custom ranges; month, year and DST ranges;
empty store; new user not nudged; no missed days; one missed day left to Daily; several missed days; future days;
declarations and started days; reopened days first; stretches and their splits; inbox counted once with undated items
apart; tasks counted once; Home suggestion and postponing; import only as an option; reasons and no money in
recommendations; check-in only when due; session start marks nothing; progress this session versus earlier; skip;
next day; stored-session validation; completion attribution; Phase 7 events; calm wording; words and icons for every
task and step.

Integration (31, in-memory SwiftData): empty store; reading writes nothing; new user with records; imported old
records; returning user; declarations; reopened and moved records; historical Quick Add with Undo during a session;
session across a restart (baseline dropped); session actions never change records and damaged state is dropped;
Start Fresh; a 365-day range in batches; inbox items by date; failed and locked files; duplicates and cross-account
purchases; statement-assisted catch-up; currencies, refunds, transfers and card repayments; time zone change; DST
weeks; midnight; backup and restore; Delete All; V7 → V9 migration; Confidence unchanged; Rings per week; check-in;
Home refresh and postponing; opening outside onboarding; attribution and completion events; performance at
1k/10k/50k and a large inbox.

### Remaining limitations and risks

- Swift not compiled; the 60 new tests have not run. Nothing was tried on a simulator or a device. The 15 new or
  changed Swift source files depend on Phase 3–5 code that has not compiled either.
- No real screenshots: the mockup board is conceptual.
- Attribution of receipts, entries and statement lines is lost if TallySeam closes during a session (said in the
  summary, never guessed).
- A scanned receipt with no readable date starts with today's date on the review screen, where the date is shown and
  editable; catch-up doesn't change that flow.
- Chosen start day, "not now" and the session are per device and not backed up.
- Two unverified migrations (8.0.0 and 9.0.0) are still stacked before the first CI compile; Phase 6 adds none.

### Test results (Phase 1–6)

| Check | Result |
|---|---|
| `python tools/check_sources.py` | OK (187 Swift files) |
| `python tools/check_app_store.py --release` | OK |
| `python tools/check_workflows.py` | OK |
| `tools/tests` (pytest) | 131 passed, 12 subtests passed |
| Swift build and XCTest | **Not run** (no toolchain; no push until the final consolidated delivery). 335 new Swift tests written: Phase 1 42, Phase 2 44, Phase 3 66, Phase 4 62, Phase 5 61, Phase 6 60 |
| Simulator / device | **Not run** |

---

## Phase 7: Tally Achievements and Flexible Streaks

### Objective

Make looking after your records feel rewarding without pressure. Achievements celebrate habits the user actually
kept (reviewing days, reaching their own weekly goal, coming back after a break, reconciling a statement, recording a
check-in, saving an encrypted backup), never how much they earn, spend, save or own. Nothing is awarded for opening a
screen, nothing earned is taken away, there are no freezes, purchases, points or leaderboards, sharing is only ever
something the user asks for (2.3, below), and a missed day only ends the current streak.

### Storage decision: schema 10.0.0 (approved 2026-12-11)

Achievement history is kept in one small table of facts, `TallyAchievementRecord`, through
`SwiftDataAchievementRecordStore` (`isDurable == true`), which `AppContainer` uses. All 18 achievements work, and an
earned achievement stays earned. Proposal: `phase7-achievement-schema-proposal.md`.

The engine still supports a store that doesn't last (`InMemoryAchievementRecordStore`, used by previews and tests).
With it, the 7 achievements that need stored history (3 weekly, The Comeback, Back on Track, Data Guardian and The
Full Tally) show "Coming later" instead of being earned and lost at the next launch. Mockup screen 14 shows that
state; screens 1–13 show the app as built.

### Implementation checklist

- [x] Pure, deterministic engine: `TallyAchievementService` (catalog, evaluation, fact building, validation) and
  `TallyStreakService` (streaks and coverage). Same input, same output; no clock reads inside.
- [x] 18 achievements in 5 categories, each with an exact rule, unit, target, rule version and medal.
- [x] Flexible streaks: current, longest, calendar days reviewed, days of use, monthly coverage, this week against the
  Rings goal, weeks with the goal reached, comebacks.
- [x] Loader that only reads (`TallyAchievementLoader`), reusing Tally Daily, Tally Rings, Monthly Check-In and the
  statement services. No new engine for anything those already decide.
- [x] Fact store protocol (`TallyAchievementRecordStore`): SwiftData store for the app (schema 10.0.0), in-memory
  store for previews and tests.
- [x] Events recorded when they happen: a day confirmed (Back on Track), a catch-up session finished (The Comeback),
  an encrypted backup saved (Data Guardian). Weeks and reconciled statements are recorded when observed.
- [x] Achievements screen, detail screen with one next action, streak overview, long-term progress, Home row,
  Settings entry, celebration preferences.
- [x] Original SwiftUI medals: 5 shapes, 5 tones, stitched rim, SF Symbols and numerals.
- [x] Unlock celebration: one queued digest, shown once, only when Home is idle; Reduce Motion, haptics and an off
  switch respected; no sound or confetti.
- [x] Schema 10.0.0: `TallyAchievementRecord`, V9 → V10 lightweight stage, optional `achievements` backup section,
  Delete All Data.
- [x] Tests (46 unit, 25 integration including performance, 17 for stored history), mockup board, this section,
  cumulative patch.

### Architecture

| Layer | Type | Role |
|---|---|---|
| Rules (pure) | `TallyAchievementService`, `TallyAchievementDefinition`, `TallyAchievementID`, `TallyAchievementCategory`, `TallyAchievementMetric` | Catalog, evaluation into a `TallyAchievementSnapshot`, fact builders, fact validation |
| Rules (pure) | `TallyStreakService`, `TallyStreakInput`, `TallyStreakSummary` | Current and longest streak, gaps, coverage, month history |
| Facts | `TallyAchievementFact` (Codable value), `TallyAchievementKeys` | What happened, with a unique key, a time, a rule version and an origin. Mirrors `TallyAchievementRecord` |
| Store | `TallyAchievementRecordStore` (`@MainActor`) | `allFacts`, idempotent `insert` (by key, at most 10,000 rows), `markCelebrated`, `removeAll`. `SwiftDataAchievementRecordStore` in the app, `InMemoryAchievementRecordStore` in previews and tests |
| Model | `TallyAchievementRecord` (schema 10.0.0) | One row per fact; ids, days, dates and small counts only |
| Loader (reads only) | `TallyAchievementLoader` | Reviews, Daily states in 62-day batches, the Rings week, check-ins, statements not yet recorded |
| Coordinator | `TallyAchievementCenter` (`@Observable`, `AppContainer.achievements`) | Refresh on a key change, record events, queue and present celebrations, reset on Delete All |
| Preferences | `TallyAchievementPreferences` | Celebrations on/off, haptics on/off, the rule version last evaluated |
| Screens | `Features/Achievements/*` | Gallery, detail, streaks, long-term progress, celebration, preferences, medals, Home row |

### Achievement catalog (rule version 1)

| # | Achievement | Category | Rule | Evidence | Needs stored history |
|---|---|---|---|---|---|
| 1 | First Stitch | Consistency | Review 1 day with Daily Tally | Reviews | No |
| 2 | Getting Started | Consistency | Review 3 different days | Reviews | No |
| 3 | Momentum | Consistency | Review 7 different days | Reviews | No |
| 4 | Steady Steps | Consistency | Review 30 different days | Reviews | No |
| 5 | Century Club | Consistency | Review 100 different days | Reviews | No |
| 6 | Halfway There | Consistency | Review 180 different days | Reviews | No |
| 7 | A Year of Clarity | Consistency | Review 365 different days | Reviews | No |
| 8 | Weekly Rhythm | Consistency | Reach the Rings weekly goal in 1 week | Week facts | Yes |
| 9 | In the Groove | Consistency | Reach it in 4 different weeks | Week facts | Yes |
| 10 | Unstoppable | Consistency | Reach it in 12 different weeks | Week facts | Yes |
| 11 | The Comeback | Recovery | Finish a Catch-Up session with every day reviewed or skipped and at least 3 reviewed during it | Session facts | Yes |
| 12 | Back on Track | Recovery | Confirm a day Daily Tally showed as "Needs another look" | Re-check facts | Yes |
| 13 | Perfect Match | Accuracy | Fully reconcile 1 statement (Rings' rule) | Statements | No (stored once earned) |
| 14 | Reconciliation Pro | Accuracy | Fully reconcile 10 different statements | Statements | No (stored once earned) |
| 15 | Financial Clarity | Awareness | Record 1 monthly check-in | Check-ins | No (stored once earned) |
| 16 | Monthly Momentum | Awareness | Check-ins for 6 different months | Check-ins | No (stored once earned) |
| 17 | Data Guardian | Protection | Save an encrypted backup file | Backup facts | Yes |
| 18 | The Full Tally | Awareness | Earn First Stitch, Weekly Rhythm, Financial Clarity and Data Guardian | The four achievements | Yes |

Exact counting rules:

- **Reviewed day**: a calendar day confirmed at least once with any of Daily Tally's three declarations. Days reviewed
  during catch-up count. A day that later needs another look stays counted. Its date is the first confirmation.
- **Qualifying week**: recorded only when the Rings weekly goal in force *during that week* is reached during that
  week (Rings' own `dailyReview` ring: measured, a goal set, achieved, effective target at least 1). A reduced first
  week counts, as in Rings. Weeks before Phase 7 are never counted, because their goal isn't known. Changing the goal
  never adds or removes an earlier week. With no goal, weeks can't count and the detail asks to choose one.
- **Comeback**: one per catch-up session id, from Phase 6's `catchUpSessionFinished` completion event with at least
  3 days reviewed. A paused or abandoned session never counts.
- **Back on Track**: one per day, only when the day was in `needsAnotherReview` just before the confirmation.
  Confirming an unchanged day again earns nothing.
- **Reconciled statement**: Tally Rings' `.reconciled` status (every line decided, at least one tied to records,
  every linked transaction still present, balance proven). Counted once per file fingerprint, so importing the same
  document again never counts twice. Import alone, or skipping every line, isn't enough.
- **Check-in month**: a distinct month with at least one Monthly Check-In entered by the user, whatever its
  currencies or values (a check-in showing debt counts the same). Amounts are never read.
- **Encrypted backup**: recorded only after the encrypted `.tallyseambackup` file is saved; CSV exports and cancelled
  exports never count. At most one per day.

What never counts: opening any screen, the number or size of transactions, income, spending, balances, inbox captures
or discards, drafts, deleting anything, reminders, and tapping a celebration.

### Flexible streaks

| Figure | Rule |
|---|---|
| Current streak | Consecutive days whose Daily state is *reviewed* now, ending today if today is reviewed, otherwise yesterday. Today never breaks it while open |
| Gap | The day that ended the current streak: not reviewed, or needs another look (the overview offers "Have another look"), or the tracking start |
| Longest streak | The longest run of confirmed days ever, and at least the current streak |
| Calendar days reviewed | Distinct days confirmed at least once (catch-up included) |
| Days of use | Distinct days on which a review was first or last confirmed. Catching up on 4 days in one sitting is 4 reviewed days and 1 day of use |
| Monthly coverage | Reviewed days ÷ tracked days this month, from the tracking start (never before it), through today |
| This week | Reviewed days against the Rings goal (Rings' own figure) |
| Weeks with the goal reached, comebacks | From stored facts |

A day that changes after its review is a gap in the current streak until it is reviewed again (Daily's rule), but it
stays a reviewed day for milestones. Missing a day never removes an achievement. There are no streak freezes,
repairs or paid recovery, and no wording about losing or breaking.

### Historical and comeback rules

- Day milestones, statements and check-ins are worked out from existing records, so an existing user sees what they
  already did. They are saved silently as **existing history** the first time (no celebration; the detail screen says
  "Earned from history you had before achievements arrived.").
- Weeks, comebacks, re-checks and backups have no trustworthy history before Phase 7, so none is invented; they start
  counting from the first launch with schema 10.0.0 (the update adds an empty table).
- A restored backup's facts are marked **restored** and are never celebrated again.
- The first evaluation for a rule version is silent (`tallyAchievements.baselineRuleVersion`). An unlock earned but
  not yet shown when TallySeam closes is shown once at a later launch. (With the in-memory store used in previews, the
  first evaluation of every launch is silent, so nothing is celebrated twice.)

### Durable versus live

| Kind | Durable (stays once earned) | Live (follows the records) |
|---|---|---|
| Earned achievement | Yes: an `earned.<id>` fact with its date | — |
| Statements seen fully reconciled | Yes: a `statement.<fingerprint>` fact, so deleting or reopening it later doesn't lower the count | — |
| Weeks, comebacks, re-checks, backups | Yes, as facts | — |
| Progress counts for days and check-ins | — | Yes: deleting a check-in lowers the count shown (an earned achievement stays) |
| Current streak, this week, this month | — | Yes |

### Screens

- **Home**: one line inside "Your Daily Tally" (current streak, latest medal, earned count), shown once there is
  review history. No new card, ring or locked wall. It opens the gallery.
- **Achievements** (Home row, Settings › Progress › Achievements): earned count with a bar, recently earned (3),
  a compact streak card, "Up next" (the 3 closest), the collection by category, celebration preferences, and a
  footnote that achievements aren't proof that records are complete. A new user sees one first step instead.
- **Detail**: the medal, what it celebrates, earned date or "Not earned yet", how to earn it, progress in words,
  what counts, a weekly-goal picker on the weekly achievements, one next action, and Replay Celebration for earned
  medals. Actions only open existing screens: review today, review history, catch-up, reconciliation overview, scan
  or import, monthly check-in, Backup & Data. None creates a transaction.
- **Streaks** and **Long-term progress**: the figures above, milestone ladder, days reviewed per month.
- **Celebration preferences**: Celebrate New Achievements, Light Haptic, and how sharing works (2.3).

### Sharing (2.3)

Share Achievement is on every earned achievement (celebration, details, recently earned, long-term progress) and on
streak milestones. `AchievementShareContent` can only be made from an earned achievement or a reached milestone, and
holds only words from the catalog and from its own file: there is no way to hand it an amount, a merchant, an account, a
person, a note or a date. `AchievementSharePicture` draws it at 1080 × 1080, 1080 × 1350 or 1080 × 1920 pixels.
`AchievementShareView` shows that picture first; sending is the system share sheet. Adding the current streak is off
until it is turned on. Since 2.4 a name can be added, and the card has no address until `AppLinks.appStore` is set.

### Medals

Drawn in SwiftUI (`TallyMedalView`, `TallyMedalOutline`): round, hexagon, rosette (14 scallops), diamond, shield;
teal, lavender, gold, silver, bronze gradients with a dashed "stitch" ring, an SF Symbol and/or a numeral. Locked
medals are grey with a lock badge; "Coming later" shows a clock. Increase Contrast draws a stronger rim. The medal is
decorative (`accessibilityHidden`); the cell carries the label. No amounts, names or financial details appear in any
artwork.

### Unlock celebration

Newly earned achievements (origin *live*, celebrations on) are queued and shown as **one digest** ("3 achievements
earned") over Home, only when the app is unlocked and active, Home is selected and no sheet, editor, review,
inbox, catch-up or onboarding is open, after a short pause. It is a card with the medal, one message, Continue and
See Achievements. Reduce Motion fades without scale or rotation; the light haptic is optional; no sound, flashing or
confetti. VoiceOver focuses the headline and the card is modal. Each achievement is celebrated once; Replay never
changes anything. Turning celebrations off marks the queue as seen; achievements are still earned and listed.

### Integration with Phases 1–6

- **Confidence**: formula and inputs unchanged; achievements give no points and read no amounts (tested).
- **Quick Capture / Inbox**: capturing, finishing or discarding earns nothing.
- **Daily**: reviewed days and states come from Tally Daily. `DailyReviewModel.confirm` now returns a
  `DailyConfirmation` (day and previous state) so Back on Track is recorded exactly once.
- **Rings**: weeks use Rings' ring and goal (`tallyRings.weeklyGoal`); statement status uses Rings' rule
  (`TallyRingsLoader.statementInputs` was extracted for this, with the same behaviour).
- **Catch-Up**: the session's completion event records The Comeback once per session id.
- **Backup & Data**: a saved encrypted backup records Data Guardian; restore and Delete All are handled below.

### Persistence (schema 10.0.0, approved 2026-12-11)

`TallyAchievementRecord`: `id` (unique), `key` (unique), `kindRaw`, `achievementId?`, `occurredAt`, `ruleVersion`,
`celebratedAt?`, `originRaw`, `evidenceDay?` ("YYYY-MM-DD"), `evidenceId?` (UUID), `evidenceCount?`. No amount,
balance, income, merchant, title, note, account or institution name, file name or document; no relationships; nothing
that totals money reads it.

- `TallySeamSchemaV10` = V9 models + `TallyAchievementRecord`; `TallySeamCurrentSchema` is V10; one lightweight
  V9 → V10 stage, so every existing record is kept and the new table starts empty.
- Writes are idempotent by key and saved at once (rolled back on failure). A repeated id gets a new id rather than
  replacing a row. Rows a newer build wrote that this build can't read (unknown kind, malformed day) are left out,
  never guessed; an unknown origin reads as restored, so it is never celebrated as news.
- At most 10,000 rows in all: event facts stop at 9,982 (`maximumEventFacts`), which keeps room for one earned row
  per achievement, so an earned achievement is always written.

UserDefaults keys (device settings, not backed up, cleared by Delete All): `tallyAchievements.celebrations`,
`tallyAchievements.haptics`, `tallyAchievements.baselineRuleVersion`.

### Backup and restore

Encrypted backups carry an optional `achievements` section (`BackupAchievementData`, the facts only); it is left
out when there is no history, and the payload version stays 1, so older builds skip it and older backups without it
still restore.

- **Validation** refuses the whole backup (nothing is imported) if ids or keys repeat, there are more than 10,000
  facts, or any fact fails `isWellFormed`: key format and length, dates between 2000-01-01 and the export time plus
  2 days, rule version 1…current, text and evidence ranges, and evidence that matches its key. An unknown kind or
  origin fails to decode.
- **Restore** adds only facts whose key isn't on this iPhone (a local copy wins), skips earned facts for
  achievements this build doesn't have, marks every added fact restored and every earned one celebrated, and
  respects the cap. Achievements then earned from restored records are saved as restored too, so nothing replays.
  Restored facts never change, add or remove a transaction, review, statement or balance.
- **Delete All Data** deletes every `TallyAchievementRecord` in the same save as everything else, and clears the
  celebration preferences.

### Privacy and security

Fully offline: no network call, dependency, analytics, tracking, profile, leaderboard, cloud sync or sharing. No new
permission, capability or notification. Nothing financial is logged or stored by achievements. Screens are inside the
app lock and privacy shield, and celebrations wait until the app is unlocked. The separate pre-release security
remediation is still unverified and is not part of this work.

### Notifications

None. Achievements never schedule or trigger a notification; Daily reminders are unchanged.

### Accessibility

Every cell and row has a full label and value ("Earned. You reviewed your first day." / "Locked. 18 of 30 days.
Review 30 different days with Daily Tally."). Progress is in words as well as bars, so nothing depends on colour.
Dynamic Type layouts, Reduce Motion, Increase Contrast and VoiceOver focus on the celebration are handled.

### Performance

Reviews and states are read in 62-day batches; statements already recorded aren't re-checked; refresh runs only when
its key changes (save generation, fact generation, day, transaction count, weekly goal, first weekday).
`testAchievementsWithLargeHistories` builds 1k, 10k and 50k transactions, 730 reviewed days, 120 statements of 40
lines and 24 check-ins, times a first and a repeat evaluation, prints `TallyAchievementsPerf` and asserts under 20
seconds. **Actual results: none yet** (not run).

### Files

New: `Models/TallyAchievementRecord.swift`, `Services/TallyAchievements.swift`, `Services/TallyStreaks.swift`,
`Services/TallyAchievementLoader.swift`, `Services/TallyAchievementRecordStore.swift` (SwiftData store and backup
section), `Features/Achievements/TallyMedalView.swift`, `Features/Achievements/TallyAchievementsView.swift`,
`Features/Achievements/TallyAchievementDetailView.swift`, `Features/Achievements/TallyCelebrationView.swift`,
`Features/Achievements/TallyStreakViews.swift`. Tests: `Tests/TallyAchievementsTests.swift` (46),
`Tests/TallyAchievementsIntegrationTests.swift` (25) and `Tests/TallyAchievementHistoryTests.swift` (17).

Changed: `Models/Schema.swift` (V10, stage), `Services/BackupService.swift` (section, restore, Delete All),
`App/AppContainer.swift` (the center with the SwiftData store), `App/RootTabView.swift` (celebration overlay and idle check),
`Features/Daily/DailyTallyCard.swift` (Home row, refresh, gallery destination), `Features/Daily/DailyTallyModel.swift`
(`confirm` returns `DailyConfirmation`), `Features/Daily/DailyReviewView.swift` and
`Features/CatchUp/CatchUpSessionView.swift` (report confirmations and finished sessions),
`Features/Settings/DataManagementView.swift` (backup saved, restore, Delete All), `Features/Settings/SettingsView.swift`
(Progress section), `Services/TallyRingsLoader.swift` (shared statement inputs).

Existing tests changed for 10.0.0, as for 8.0.0 and 9.0.0: `InstallReadinessTests` (latest schema and model sets),
`PhaseDBackupTests` (payload keys, schema shape), `UpdateSafetyTests` (one row of the new model survives reopening),
`TallyRingsIntegrationTests` and `TallyCatchUpIntegrationTests` (current schema). `testRingsAddNoStoredModels` also
had a bug of its own (it would have failed on "RecurringBill", which contains the letters "ring"); it now checks
whole words. The unit cap test uses `maximumEventFacts`.

### Tests

Unit (46): catalog completeness, ids, artwork and wording (no money, score or guilt words); each metric; weeks with
goal changes and no goal; comebacks and re-checks; statements by fingerprint; check-in months; backups; the
combination; snapshot ordering; accessibility text; earned facts and origins; fact validation; streaks (today open,
gaps, changed days, catch-up, longest, coverage, days of use); the center (first run silent, digest, celebrations
off, non-durable store, idempotent events, observed facts, restore and reset, refresh key, replay, the cap).

Integration (25, in-memory SwiftData with the SwiftData fact store): empty store and reading writes nothing;
milestones dated by real reviews; a started review earns nothing; changed day reviewed again versus an unchanged one;
a finished catch-up session counts once; the weekly goal recorded once, and catching up last week later doesn't make
it qualify; a reconciled statement kept once earned, only full reconciliation counts and a document counts once,
statements live without stored history; check-ins; Data Guardian only after a saved encrypted backup; amounts and
transaction counts change nothing; Quick Capture and the inbox earn nothing; Confidence and Rings unchanged; streaks
follow Daily states, across DST and travel, read in bounded batches; restore without celebrations; Delete All; an
update starts calm; V7 → V9 migration; performance at 1k/10k/50k.

Stored history (17, SwiftData): each key written once and saved; the cap keeps room for every earned achievement;
a repeated id gets its own row; unreadable rows left out; celebrated marks and removal saved; the record holds no
financial field; achievements and an unshown unlock survive a restart (file store), each shown once; an earned
achievement stays when its check-in is deleted; the first launch saves history silently and only once; turning
celebrations off is permanent; V9 → V10 migration keeps every record and invents nothing; restore adds missing facts
as restored and celebrated with local copies kept; unknown achievements skipped; impossible facts refuse the whole
backup (repeated key or id, dates, rule version, malformed key, mismatched evidence, too many); an unknown kind
can't be decoded; a backup without the section restores; Delete All removes the history.

The integration tests now use the SwiftData store, and `testAchievementHistoryIsInTheSchemaAndBackups` checks
schema 10.0.0 and that the backup section holds facts only.

### Remaining limitations and risks

- Swift not compiled; the 88 new tests have not run; nothing tried on a simulator or a device. Phase 7 depends on
  Phase 3–6 code that hasn't compiled either.
- Progress for days and check-ins follows the records (deleting a check-in lowers the count, never an earned
  achievement).
- Data Guardian can't know where the file went or whether it is kept.
- Streak figures use the device's current Daily states; changing the first weekday changes which days form "this
  week", never past facts.
- No real screenshots: the mockup board is conceptual.
- Three unverified migrations (8.0.0, 9.0.0 and 10.0.0) are stacked before the first CI compile.
- A backup from a later build with a higher achievement rule version is refused, as approved; the rule version
  should only change with care.

### Test results (Phase 1–7)

| Check | Result |
|---|---|
| `python tools/check_sources.py` | OK (200 Swift files) |
| `python tools/check_app_store.py --release` | OK |
| `python tools/check_workflows.py` | OK |
| `tools/tests` (pytest) | 131 passed, 12 subtests passed |
| Swift build and XCTest | **Not run** (no toolchain; no push until the final consolidated delivery). 423 new Swift tests written: Phase 1 42, Phase 2 44, Phase 3 66, Phase 4 62, Phase 5 61, Phase 6 60, Phase 7 88 |
| Simulator / device | **Not run** |

---

## Phase 8: Tally Screenshot Intelligence

### Objective

"Screenshot. Extract. Review. Record once." The user picks payment screenshots they already have (a bank or card
confirmation, a wallet or P2P payment, a transfer or remittance, a shopping or restaurant receipt, a refund or a
salary notice). TallySeam reads them on the iPhone, shows every value with how it was read, and saves nothing until
the user chooses Record or Save to Inbox. Recording goes through the existing repositories with the same checks as
manual entry.

### Storage decision: no schema change (still 10.0.0)

Phase 8 needs no new model, no migration and no backup format change.

- **Superseded in Phase 9:** the pending label in draft notes below was removed. Notes are never read as a status,
  and a payment that hasn't gone through (or whose status is unclear) can't be saved to the inbox; see "Phase 8 safety
  follow-up" under Phase 9.
- Expense, refund and income screenshots the user saves for later become `InboxDraft` rows (schema 9.0.0) with
  `sourceRaw = "screenshot"`. A payment that hadn't finished is labelled in the draft's notes ("Pending when captured
  from a screenshot. Check that it went through before finishing.") and shows as **Payment pending** in the inbox
  while that label is there. Drafts are never counted.
- A recorded transaction is a normal `MoneyTransaction` with `sourceRaw = "screenshot"` (new
  `TransactionSource.screenshot`; older builds decode unknown values as manual, so backups stay readable).
- The screenshot image is stored only if the user turns on "Keep Screenshot with Transaction", through the existing
  receipt storage (re-encoded JPEG, no location or other metadata, no recognized text).
- Transfers, card payments, requests, failed payments and unreviewed screenshots stay in a session list in memory
  only. It is cleared when TallySeam closes and by Delete All Data.

What schema 11.0.0 would add, if wanted later (not proposed for approval now): a status column on `InboxDraft`
instead of the notes label, transfer drafts with a destination account, a kept screenshot on a draft, and a stored
source fingerprint for duplicate checks across launches.

### Implementation checklist

- [x] One OCR pipeline: `ReceiptOCRService.fragments(in:)` (Vision, on-device) is shared by receipts and screenshots;
  images go through the existing `ImageNormalizer`.
- [x] Positioned lines (`ScreenshotLineAssembler`), money scanning for 8 currencies (`ScreenshotMoneyScanner`),
  deterministic extraction (`ScreenshotExtractor`) for amount, currency, date, time, status, event, counterparty,
  masked account, reference, fees and the format the layout resembles.
- [x] Field states in words with concrete reasons (`CaptureField`): Clearly detected, Multiple possible values, Needs
  confirmation, Not found, Conflicting. No percentages.
- [x] Event classification and payment status rules (below), with the user deciding whenever it isn't clear.
- [x] Review model (`CaptureReview`): blockers for recording and for the inbox, row picking for list screenshots,
  payment-method suggestions from saved last four digits, duplicate decisions.
- [x] Batch reader (`ScreenshotImportCenter`): up to 20 per pick, two at a time, stop, retry, per-item results.
- [x] Duplicate evidence (`CaptureDuplicateFinder`): same file, near-identical image, recorded transactions,
  inbox drafts and other screenshots in the session. Suggestions only.
- [x] Actions (`CaptureActions`): record, save to inbox, attach to an existing transaction. Nothing else writes.
- [x] Screens: batch list and review (`Features/ScreenshotImport/`), zoomable preview, outcome screen with Review Next.
- [x] Entry points: Home quick actions, Financial Inbox "Add to Inbox", Import screen, Quick Capture, Daily Tally review
  and Catch-Up ("Scan or Import").
- [x] Inbox integration: Screenshots filter, new statuses Needs confirmation and Payment pending, Review / Read Again /
  Remove actions, batch removal.
- [x] Reusable capture interface: `FinancialCaptureSource` and `FinancialCaptureProposal` for future sources (voice,
  Apple Pay shortcut, Siri, share sheet, Watch). Only screenshots are implemented.
- [x] Tests (68 extraction, 24 review, 19 store and batch), mockup board, this section, cumulative patch.

### Pipeline

Pick (system photo picker, images only, ordered) → load the picked copy (25 MB limit) → normalize (longest side at
most 3,200 px) → Vision OCR → positioned lines (at most 2,000 fragments, 400 lines, 300 characters a line) → drop
secret lines (codes, passwords, PINs) and blank instruction-like lines → amounts, currency, dates, status, event,
names, account digits, reference → `CaptureReview` with blockers → duplicate evidence → the user reviews → Record
or Save to Inbox through the existing repositories.

It works without Apple Intelligence. The only optional model use is "Suggest a Cleaner Name": the existing
`DescriptionAssistantFactory` (the on-device model only if the user turned it on and it is available, otherwise the
built-in rules) receives the name already shown, never the screenshot's text, and changes nothing until the user taps
the suggestion. Amounts, dates, status and type are never suggested by a model. Text inside a screenshot is data:
lines that read like instructions ("ignore previous", "mark this as paid") are blanked before any rule reads them.

### Amount rules

- Integer minor units through `CurrencyMath`; no floating point and no conversion.
- Never the amount: available or current balance, credit limit, points or rewards, invoice or order numbers, phone
  numbers, dates, masked digits.
- Subtotal, tax, tip, discount, shipping and fees are listed for comparison and never used on their own. A labelled
  total is used when the subtotal and parts add up to it, or when it equals the payment plus the fees shown.
- Two labelled amounts that don't add up: Multiple possible values, the user chooses. The largest unlabelled amount
  differing from a labelled one: Conflicting. A number readable two ways in the currency (for example "1.234" in EUR
  or KWD): both offered, never guessed.
- List screenshots (statements, activity): up to 20 rows; rows are never summed. After 2.4.1 all rows are reviewed on one
  screen (`ScreenshotRowsForm`, `ScreenshotRowBatch`) and the chosen ones are recorded after one confirmation, each as
  its own transaction. Every row has its own date: printed on it, under it, or above its group. A row without a date, with
  an unclear type, that is pending, or that may already be recorded can't be recorded until the user settles it. Money in
  and rows at the bottom edge start off. One row at a time is still possible.

### Currency and dates

USD, INR, EUR, GBP, CAD, AUD, JPY and KWD (JPY has no decimals, KWD three; KWD is now offered in the currency pickers
when a draft uses it). Formats read: $1,234.56, ₹1,23,456.78, €1.234,56, £, ¥12,000, KWD 12.345, and ISO codes.
"$" alone needs confirmation (USD, CAD or AUD; a US-only format or the default currency is suggested). "¥" alone needs
confirmation. An unsupported currency is reported as not found.

Dates: named months, ISO dates, Today and Yesterday. A numeric date that works both ways (03/04/2026) is offered as
two choices and never guessed. Today and Yesterday, a date without a year (the most recent such day is suggested)
and a date after today need confirmation, except a scheduled payment's future date.

### Classification and status

| Screenshot says | Event | Recorded as |
|---|---|---|
| Requested, "payment request", "sent you a request" | Payment request | Never saved. Record the payment when it is paid |
| "Credit card payment", "payment to your card"; or "payment received", "thank you for your payment", autopay on a card screen | Credit card payment | Transfer to the card (not spending) |
| Refund, "refunded", "credited back" | Refund | Expense with refund on (lowers spending, never income) |
| Salary, payroll, direct deposit, dividend, interest paid | Income | Income |
| "Between your accounts", "to your savings", "self transfer" | Transfer between your accounts | Transfer (needs both accounts) |
| From … checking/savings and To … checking/savings | Transfer between your accounts, needs confirmation | Transfer |
| Sent to, paid to, beneficiary, P2P / remittance / UPI layout | Payment to or from someone | The user chooses expense, income or transfer |
| "Purchase", "order total", subscription, "you spent", shopping or wallet layout | Expense | Expense |
| Total with subtotal/tax/tip, or money out with no other clue | Expense, needs confirmation | Expense |
| Nothing clear | Not clear | The user chooses |

Statuses: completed, successful, pending, processing, scheduled, failed, declined, cancelled, reversed, refunded,
requested, unknown. Failed, declined, cancelled and reversed are never recorded or saved. Pending, processing and
scheduled can be saved to the inbox, labelled, and are never counted; they are recorded only after the user says "It
Went Through (Completed)". (Superseded in Phase 9: they now stay in the session list and can't be saved to the inbox
until the user says it went through.) Unknown is never treated as completed. A refund screenshot with a refunded status is a
refund, not a failure.

### Formats

Synthetic fixtures (52) cover layouts resembling Chase, Capital One, Wells Fargo, Bank of America, Discover, American
Express, Zelle, Venmo, PayPal, Cash App, Apple Wallet, PhonePe, Google Pay, Paytm, Wise, Remitly, Amazon and Walmart,
plus restaurant, subscription, salary, refund, pending, failed, cancelled, request, card-payment, international and
list cases. These are text patterns, not integrations: no bank, wallet or app is contacted, and other layouts may read
less well. Format names are used only as hints (for example, a P2P layout means "payment to or from someone").

### Duplicates

- Same file picked twice in a session (SHA-256 of the picked bytes, memory only) and near-identical images (64-bit
  dHash, distance ≤ 4) against the session and saved receipt images.
- Recorded transactions in the existing reconciliation window (same scoring as statement matching), at most 3
  suggestions. Different known payment methods never match; an unknown one lowers the score.
- Inbox drafts and other screenshots in the session with the same amount and day.
- The user chooses Same Payment, Same and Keep Screenshot (attach the image to the existing transaction, nothing else
  changes), It's a Different Payment, or It's Already Recorded. Nothing is merged, changed or deleted, and a legitimate
  repeat is never hidden.

### Batch

Up to 20 per pick, 60 items in the session at most (oldest finished ones go first). Two images are decoded and read at
a time. Stop Reading keeps finished results; unfinished and unloadable ones can be read again. A bad, oversized or
unreadable image fails on its own. There is no approve-all across screenshots: each one is reviewed and saved separately. Review
Next moves through the rest; Leave the Rest in the Inbox keeps them listed there for the session.

### Integration

| Feature | Effect |
|---|---|
| Tally Confidence | A recorded screenshot transaction is a normal record. Drafts are not records |
| Quick Capture | "Import a Payment Screenshot" button; drafts are finished in Quick Add as before |
| Tally Daily | "Import Payment Screenshot" in the review; a recorded transaction affects the day like any other entry |
| Tally Rings | Unchanged; nothing counts until recorded |
| Financial Inbox | Screenshots filter; session items and screenshot drafts; Needs confirmation and Payment pending |
| Catch-Up | "Scan or Import" menu; screenshot items counted among open inbox items |
| Achievements | Nothing for importing or the number of screenshots |
| Backup and restore | Drafts and transactions keep source "screenshot"; payload version stays 1 |
| Delete All Data | Clears the session list and hashes, plus drafts, transactions and kept images as before |

### Privacy and security

- Offline: no network, no cloud OCR or AI, no analytics, no third-party code, no new entitlements or Info.plist keys.
- No photo-library permission: the system picker hands over only the picked images. No library monitoring, no
  automatic screenshot inspection, no clipboard access, no capture of other apps, no banking app access, no
  credentials.
- Not kept: raw OCR text, full card or account numbers (only the last four digits are read, to match saved payment
  methods), one-time codes, passwords and PINs (dropped before extraction), image metadata. Unreviewed images live in
  memory for the session only.
- Nothing about screenshot contents is logged; OCR keeps the existing timing-only diagnostics.
- The separate pre-release security remediation is still unverified and must be addressed before public release.

### Files

New: `Services/ScreenshotText.swift`, `Services/ScreenshotMoney.swift`, `Services/CaptureFields.swift`,
`Services/ScreenshotExtraction.swift`, `Services/ScreenshotExtractor.swift`, `Services/CaptureReview.swift`,
`Services/CaptureDuplicates.swift`, `Services/ScreenshotImportCenter.swift`, `Services/CaptureActions.swift`
(the shared review, actions and duplicate files and types were renamed from `Screenshot…` to `Capture…` in Phase 9),
`Features/ScreenshotImport/ScreenshotImportViews.swift`, `Features/ScreenshotImport/ScreenshotReviewView.swift`;
tests `Tests/ScreenshotExtractionTests.swift` (68), `Tests/ScreenshotReviewTests.swift` (24),
`Tests/ScreenshotImportIntegrationTests.swift` (19).

The views folder is `ScreenshotImport`, not `Screenshots`: the repository's `.gitignore` ignores every `Screenshots/`
folder to keep real screenshots out of git, and that rule stays.

Changed: `Services/ReceiptOCRService.swift` (shared `fragments(in:)`), `Models/Transaction.swift` (source
screenshot), `Services/CSVTransactionService.swift` (CSV import's duplicate check treats screenshot transactions like manual and
receipt ones), `Services/ReceiptRepository.swift`
(`saveNewTransaction(source:)`), `Models/InboxDraft.swift` and `Services/InboxDraftRepository.swift` (draft source
screenshot), `Services/FinancialInbox.swift` and `Services/FinancialInboxLoader.swift` (screenshot items, statuses,
filter, actions, pending drafts), `Services/TallyCatchUp.swift` (screenshot count), `Utilities/CurrencyFormatter.swift`
(`choices(including:)`), `App/AppContainer.swift` (`screenshots` center), `Features/Inbox/*` (capture, detail, batch
removal), `Features/Import/ImportCenter.swift`, `Features/QuickCapture/QuickCaptureView.swift`,
`Features/Transactions/TransactionEditorView.swift` (currency choices), `Features/Daily/DailyReviewView.swift`,
`Features/CatchUp/CatchUpSessionView.swift`, `Features/Dashboard/DashboardView.swift`,
`Features/Settings/DataManagementView.swift` (Delete All clears the session).

Existing test changed: `FinancialInboxTests` (Phase 5). The banking-screenshot capture method is now available, the
two new statuses are actionable with priorities 0…12 (old order kept), and the Screenshots filter is not offered when
there are no screenshot items. No assertion was removed or loosened beyond those three facts.

### Tests (written, not run)

Extraction (68): the eight currencies and their formats, numbers read two ways, numbers that are never amounts, signs
and parentheses, one test per format (18) and per synthetic case (34) with expected amount, currency, status, event,
name, date, time, digits and reference; dates and times; secret and instruction lines; input bounds; line assembly;
the capture proposal; classification edge cases. The fixture expectations were also checked with a throwaway Python
port of the rules (52 of 52 match); that port is not part of the repository and is not evidence the Swift compiles.

Review (24): recording and inbox blockers; failed, declined, cancelled and reversed; pending drafts labelled and shown
as Payment pending; unknown status; requests; card payments; internal transfers; ambiguous amounts, currencies and
dates; list rows; duplicate decisions and finder rules (accounts, currency, type, refunds, images, drafts); inbox items,
filter and Catch-Up counts.

Store and batch (19, in-memory SwiftData): batches of 1, 10 and 20 read at most two at a time and save nothing; 20 per
pick; stop and retry; bad images; no text; the same file twice; a recorded transaction offered as a match; Delete All
clears the session; recording through the repository; a kept image without text or GPS; a pending inbox draft; failed
payments and card payments never stored as drafts; card payment recorded as a transfer; attaching changes nothing
else; backup and restore; Delete All; the lookup window; timings for matching against 1k/10k/50k transactions and a
full-screen extraction (printed as "ScreenshotPerf", not measured yet).

### Remaining limitations and risks

- Swift not compiled; the 111 new tests have not run; nothing tried on a simulator or a device. Phase 8 builds on
  Phase 1–7 code and three schema migrations that haven't compiled either.
- OCR quality on real screenshots is unknown; rules were written against synthetic text. Vision may split or merge
  lines differently from the fixtures.
- The pending label lives in the draft's notes; if the user deletes it, the draft shows as ready (treated as their
  decision).
- The session list is memory only, so unreviewed screenshots are gone after TallySeam closes (by design).
- Duplicate checks across launches rely on saved receipt images and recorded transactions, not on file hashes.
- Name capitalization uses Foundation and may differ slightly from the fixtures for names with apostrophes.

### Test results (Phase 1–8)

| Check | Result |
|---|---|
| `python tools/check_sources.py` | OK (214 Swift files) |
| `python tools/check_app_store.py --release` | OK |
| `python tools/check_workflows.py` | OK |
| `tools/tests` (pytest) | 131 passed, 12 subtests passed |
| Swift build and XCTest | **Not run** (no toolchain; no push until the final consolidated delivery). 534 new Swift tests written: Phase 1 42, Phase 2 44, Phase 3 66, Phase 4 62, Phase 5 61, Phase 6 60, Phase 7 88, Phase 8 111 |
| Simulator / device | **Not run** |

---

## Phase 9: Tally Voice

### Objective

"Speak. Review. Record." The user says, or types, what they paid or received in their own words ("Spent 12 dollars on
lunch at Chipotle", "Paid 1,500 rupees for fuel yesterday with my HDFC card"). TallySeam recognizes the speech on the
iPhone, reads the sentence with fixed rules into one or more payments, and shows each one as a Phase 8 capture review
with every value and its reason. Nothing is saved until the user chooses Record or Save to Inbox for that one payment.
It is free, works offline and doesn't need Apple Intelligence.

### Storage decision: no schema change (still 10.0.0, maintainer's choice 2026-12-11)

- A recorded payment is a normal `MoneyTransaction` with `sourceRaw = "voice"` (new `TransactionSource.voice`); an
  expense, refund or income saved for later is an `InboxDraft` with `sourceRaw = "voice"`. Both are existing String
  columns. Older builds decode the unknown value as manual, so backups stay readable; the payload version stays 1.
- No audio is ever written to a file. The recognized or typed text lives in memory only, until the sheet closes, the
  app locks or Delete All Data runs. It isn't saved, backed up, logged or written into notes.
- Pending payments are restricted (the option chosen on the decision card, instead of a schema 11.0.0 status column):
  a pending, processing or scheduled payment, or one whose status is unclear, can't be saved to the inbox. It stays in
  the review list until the user says "It Went Through (Completed)" and records it.

### Phase 8 safety follow-up (made in Phase 9)

- Phase 8's pending label in draft notes is gone. Notes are the user's text and are never read back as a status: a
  restored or edited draft whose notes look like the old label is an ordinary unfinished entry. The inbox's "Payment
  pending" status now applies only to session screenshots (memory only), never to stored drafts.
- `CaptureInboxBlocker` decides what may wait in the inbox: never failed, cancelled, requested, planned, unconfirmed or
  not-yet-completed payments, transfers or card payments.
- The shared review types were renamed for reuse: `ScreenshotReview` → `CaptureReview`, `ScreenshotActions` →
  `CaptureActions`, `ScreenshotDuplicateFinder` → `CaptureDuplicateFinder`, and the review sections moved to
  `Features/Capture/CaptureReviewSections.swift`, used by both the screenshot and the voice review. Screenshot behaviour
  and its 111 tests are unchanged apart from the type names.
- The rejected schema 11.0.0 proposal is kept for the record in `momentum/phase9-pending-status-schema-proposal.md`.

### Implementation checklist

- [x] Speech capture (`VoiceCaptureController`) behind protocols (`VoiceSpeechServices`, `VoiceRecognizing`), so the
  flow is tested with fake recognizers and no microphone.
- [x] On-device recognizers (`Services/VoiceSpeechEngines.swift`): SpeechAnalyzer with SpeechTranscriber on iOS 26
  (compiled only with the iOS 26 SDK, `#if compiler(>=6.2)` and `@available(iOS 26.0, *)`), otherwise SFSpeechRecognizer
  with `requiresOnDeviceRecognition = true`. There is no server fallback anywhere.
- [x] Permissions after an explanation, asked once; language-file download only from the user's tap.
- [x] Sentence reader (`VoiceText`, `VoiceDates`, `VoiceTransactionParser`): numbers, currencies, dates, statuses,
  types, names, accounts, several payments per sentence, codes and instructions.
- [x] Review (`VoiceSession`, `VoiceReviewItem`, `VoiceActions`): one Phase 8 `CaptureReview` per payment, payment
  methods and categories matched only to the user's own, shared duplicate checks, one action per payment.
- [x] Screens (`Features/Voice/`): start, permission explanation, language download, listening, edit text, typed entry,
  payments list, payment review, outcome; close confirmation while payments are open.
- [x] Entry points: Home ("Speak", sharing the screenshot row, so no new Home row), Quick Add ("Speak Instead"),
  Financial Inbox "Add to Inbox" ("Speak or Type an Entry"), Import, Daily Tally and Catch-Up ("Speak an Entry",
  dated on the day being reviewed).
- [x] Usage strings (`NSMicrophoneUsageDescription`, `NSSpeechRecognitionUsageDescription` in `project.yml`), privacy
  page, App Review notes, App Store readiness and threat model.
- [x] Reusable interface for later phases: `FinancialCaptureSource.voice` with `transactionSource`, `inboxSource` and
  `evidenceNoun`; `VoiceTransactionParser.parse(_:context:)` and `VoiceSession.make` take any text, so a later Siri,
  App Intent or Watch source can hand over a sentence for the same review without any new saving path.
- [x] Tests (23 parser, 13 review, 24 capture controller, 11 store), mockup board, this section, cumulative patch.

### Recording

- One short recording, started by the user's tap. No background or continuous listening, no wake word, no speaker
  identification or voice biometrics.
- At most 30 seconds. It stops on Stop, the time limit, a call or Siri taking the audio (interruption), the microphone
  going away (route change, media services reset, engine configuration change), the app leaving the foreground, or the
  recognizer ending or failing. Stopping keeps the words so far for review; Cancel, locking or closing forgets them.
  If the final text doesn't arrive within 3 seconds of stopping, the text so far is used.
- Audio session `.record` / `.measurement`, deactivated with `.notifyOthersOnDeactivation` when recording ends. Audio
  buffers exist only in memory while converting for the recognizer.
- Live text, a 0:00-of-0:30 clock and a waveform from the input level (−50 dB floor, 48 samples). Reduce Motion stops
  the waveform animation. The words can be corrected before review, and the transcript is capped at 1,000 characters.
- Typed entry uses the same reader and review without the microphone or any permission.

### Permissions and availability

- The microphone and speech recognition are asked for only after the user tapped Start Speaking and saw why. A "no"
  is final in the app: the screen explains, shows the Settings path as text (the app doesn't open URLs) and offers
  typing and Quick Add. Restricted speech recognition is explained the same way.
- Availability order: SpeechAnalyzer with installed language files, then SFSpeechRecognizer on-device, then offering
  Apple's language download ("Download from Apple", only on tap), then an explanation (unsupported language, no offline
  recognition on this device or iOS version, or temporarily unavailable). A recognizer that only works through a
  server is never used.

### Sentence rules

- Amounts: digits with separators ("1,500", "1,23,456"), words ("one hundred and twenty five", "twelve hundred"),
  "point" ("12 point 5", "three point five"), "dollars 50" and cents, lakh and crore ("1.5 lakh", "2 lakh 50
  thousand"), thousand and million. Exact decimals in integer minor units; a value the currency can't hold (12.50
  yen, or more than three KWD decimals) is never rounded: the amount is left for the user. A sign ("minus 5") and
  amounts larger than TallySeam accepts are never used, and an unread currency ("500 pesos") leaves the amount empty.
  A correction ("20, no 25 dollars"), run-together numbers ("five fifty") or a tip said with a total offer choices and
  pick none.
- Currencies: USD, INR, EUR, GBP, CAD, AUD, JPY and KWD by word, symbol or code. "Dollars" or "$" is the default
  currency when that is a dollar, otherwise needs confirmation among USD, CAD and AUD; "¥" needs confirmation;
  "dinars" suggests KWD; anything else is not found. Changing the currency reads the spoken number again with that
  currency's decimals. Nothing is converted.
- Dates on the device calendar: today, this morning, yesterday, the day before yesterday, N days ago, weekdays ("on
  Wednesday", "last Friday"), month and day with or without a year, "the 5th". Vague days ("a couple of days ago",
  "last week"), a day without a month, a day after today and a date readable two ways need confirmation. No day said:
  today, or the day being reviewed in Daily Tally or Catch-Up, suggested and confirmed by the user. A year after a
  month and day is never an amount.
- Status: completed by default only with a past-tense word ("spent", "paid", "got"); pending, processing, scheduled,
  failed, declined, cancelled, reversed, refunded, requested and planned ("need to pay", "will pay"). Planned,
  failed, cancelled and requested payments are never saved. An instruction to pay ("pay 50 dollars to the landlord")
  is not a payment; TallySeam never makes or starts one.
- Type: expense, income (salary, freelance, interest, reimbursement), refund, transfer between own accounts ("moved 500
  from checking to savings"), credit card payment ("paid my Chase credit card", recorded as a transfer to the card),
  family support (suggested, never assumed; recorded as an expense) and payments to or from someone (the user chooses).
- Up to 5 payments per sentence, split on "and", "then" and commas, with words like "spent" or a later day carried
  over only with a note to check. More are left out with a notice. There is no "record all".
- Names, categories and payment methods: the merchant or person said; what it was for becomes the title when no name
  was said. Category words map only to the user's own categories (by name and kind), otherwise to the existing
  history-based suggestion, otherwise none. Payment-method words match only active methods by name (with a few
  aliases such as Amex and BofA); several matches, an archived method or no match leave it blank with a note. Nothing
  is created.
- Codes and instructions: numbers after PIN, password, OTP, CVV, card number, account number and similar are blanked
  before reading and not kept. Requests to delete, change, export or send anything are ignored with a notice. The
  sentence is data: nothing in it runs a command or a tool.

### Optional on-device model

"Suggest a Cleaner Name" in the review uses the existing `DescriptionAssistantFactory` (the on-device model only if
the user turned it on and it is available). For voice, a suggestion is accepted only if every word was said, it has no
digits, links, "@" or new lines and is at most 60 characters (`VoiceAssistValidator`). It changes nothing until the
user taps it, and a model never sets an amount, currency, date, status, type, account or category, or saves anything.

### Integration

| Feature | Effect |
|---|---|
| Tally Confidence | A recorded voice transaction is a normal record. Drafts are not records |
| Quick Capture | "Speak Instead" opens Tally Voice; Quick Add from Tally Voice is offered where it helps |
| Tally Daily | "Speak an Entry" in the review, dated on that day unless another day is said |
| Tally Rings | Unchanged; nothing counts until recorded |
| Financial Inbox | "Speak or Type an Entry" in Add to Inbox; voice drafts show "from voice" |
| Catch-Up | "Speak an Entry" for the selected day |
| Achievements | Nothing for speaking or the number of entries |
| Backup and restore | Drafts and transactions keep source "voice"; what was said is not in the backup; payload version stays 1 |
| Delete All Data | Drafts and transactions as before; the transcript is memory only |

### Privacy and security

- Offline: recognition on the iPhone only; no Whisper, OpenAI, Google, Azure or other transcription service, no
  network, no analytics, no third-party code. Apple's language files are fetched by iOS only after the user's tap.
- Two new Info.plist usage strings, no new entitlements. No clipboard access, no Siri, App Intents, Watch or Apple Pay
  automation.
- Not kept: audio (never written), the transcript (memory only), spoken codes. Nothing about what was said is logged.
- The privacy page, App Review notes, App Store readiness table and threat model were updated.
- The separate pre-release security remediation is still unverified and must be addressed before public release.

### Files

New: `Services/VoiceText.swift`, `Services/VoiceDates.swift`, `Services/VoiceTransactionParser.swift`,
`Services/VoiceSession.swift`, `Services/VoiceCapture.swift`, `Services/VoiceSpeechEngines.swift`,
`Features/Voice/TallyVoiceView.swift`, `Features/Voice/VoiceCandidateView.swift`,
`Features/Capture/CaptureReviewSections.swift`; tests `Tests/VoiceParserTests.swift` (23),
`Tests/VoiceReviewTests.swift` (13), `Tests/VoiceCaptureControllerTests.swift` (24),
`Tests/VoiceIntegrationTests.swift` (11).

Changed: `Services/CaptureFields.swift` (planned status, family support, `FinancialCaptureSource.voice`),
`Services/CaptureReview.swift` (inbox blockers, planned, family support), `Services/CaptureActions.swift` (draft source
from the capture), `Services/ScreenshotExtraction.swift` (source and spoken amounts), `Models/Transaction.swift` and
`Models/InboxDraft.swift` (source voice), `Services/CategorySuggestionService.swift` (a "from the words you said"
suggestion source), `Services/FinancialInbox.swift` (voice capture method and drafts, no status from notes), `Features/ScreenshotImport/ScreenshotReviewView.swift` (shared sections), `Features/Inbox/*`,
`Features/Import/ImportCenter.swift`, `Features/QuickCapture/QuickCaptureView.swift`,
`Features/Daily/DailyReviewView.swift`, `Features/CatchUp/CatchUpSessionView.swift`,
`Features/Dashboard/DashboardView.swift`, `project.yml`, `site/privacy.html`, `appstore/review_notes.txt`,
`docs/APP_STORE_READINESS.md`, `docs/THREAT_MODEL.md`.

Existing tests changed: `FinancialInboxTests` and `ScreenshotExtractionTests` now expect the voice capture method to be
available, titled "Speak or Type an Entry". Phase 8 tests for the notes label now assert that notes are never a status.
No test was removed; the 534 earlier Momentum tests are all still there.

### Tests (written, not run)

Parser (23): everyday sentences, numbers in digits and words, "point", lakh and crore, the eight currencies, the dollar
family, ¥ and dinars, no rounding, unsupported, oversized and negative amounts, corrections, relative and two-way days,
future days, the reviewed day, statuses, transfers, card payments, family support, income and refunds, several
payments and the five-payment cap, PINs, instructions, empty and overlong text, re-reading in another currency, and
tokens. Expectations were checked with a throwaway Python port of the rules, which is not part of the repository and is
not evidence the Swift compiles.

Review (13): payment-method matching (active only, never a guess, archived, aliases), notes, card payments on both
sides, categories from the user's own list, titles, the shared blockers, pending, planned, failed and requests, family
support, currency re-reading, session states and no "record all", the model-name validator, sources.

Capture controller (24, fake recognizer): nothing asked before the explanation; a "no" never asked again; denied and
restricted; the availability order with no server; the older recognizer only on-device; unavailable reasons; download
only from the tap; nothing else while downloading; failed download; live text and capped waveform; starting twice; the
clock; the time limit; interruptions and a lost microphone; leaving the app; the recognizer ending by itself; failures;
the final-text timeout; a microphone that can't start; cancel forgets; stale events ignored; text cap and editing;
the level meter.

Store (11, in-memory SwiftData): recording through the repository with the named card and the user's category; several
payments one at a time; inbox drafts with source voice and no notes; pending, failed, planned and requested never
stored; a recorded transaction and an inbox draft offered as possible matches; instructions change nothing; backup and
restore without the sentence; Delete All; timings for matching against 1k/10k/50k transactions and for reading the
longest sentence 50 times (printed as "VoicePerf", not measured yet).

### Remaining limitations and risks

- Swift not compiled; the 71 new tests have not run; nothing tried on a simulator or a device. Phase 9 builds on
  Phase 1–8 code and three schema migrations that haven't compiled either.
- The SpeechAnalyzer path is compiled only with the iOS 26 SDK (Xcode 26 in CI) and has never run. Recognition quality,
  language-file downloads, permission prompts, interruptions and Bluetooth or wired microphones are untested.
- The reader understands English words (with Indian number words such as lakh and crore). In another language iOS
  may still recognize the speech, but the reader understands only digits, symbols and currency codes, so most fields
  will wait for the user.
- Spoken account numbers without the word "number" ("to account 123456789") are read as a possible amount that needs
  confirmation, not blanked.
- "Last week" suggests the same weekday a week ago, marked for confirmation.

### Test results (Phase 1–9)

| Check | Result |
|---|---|
| `python tools/check_sources.py` | OK (227 Swift files) |
| `python tools/check_app_store.py --release` | OK |
| `python tools/check_workflows.py` | OK |
| `tools/tests` (pytest) | 131 passed, 12 subtests passed |
| Swift build and XCTest | **Not run** (no toolchain; no push until the final consolidated delivery). 605 Momentum Swift tests written: Phase 1 42, Phase 2 44, Phase 3 66, Phase 4 62, Phase 5 61, Phase 6 60, Phase 7 88, Phase 8 111, Phase 9 71 |
| Simulator / device | **Not run** |

## Phase 10: Tally Tap (Apple Pay Shortcuts)

### Objective

"Tap. Capture. Review." A personal automation that the user sets up in Apple's Shortcuts app (the Wallet
"Transaction" trigger) can pass a payment's amount, merchant and card name to the action "Capture Payment to
TallySeam". TallySeam turns it into an unconfirmed Financial Inbox draft. The user checks it, confirms the payment went
through, and only then is a transaction recorded through the existing repository. No bank credentials or connections,
no financial APIs, no cloud, no external AI, no subscription and no tracking. TallySeam records payments; it never
processes them.

### Apple capabilities checked (2026-12-11)

References: [Shortcuts personal automation triggers](https://support.apple.com/en-us/guide/shortcuts/apd65c67538a/ios),
[AppIntent](https://developer.apple.com/documentation/appintents/appintent),
[IntentAuthenticationPolicy](https://developer.apple.com/documentation/appintents/intentauthenticationpolicy),
[openAppWhenRun](https://developer.apple.com/documentation/appintents/appintent/openappwhenrun),
[FinanceKit](https://developer.apple.com/financekit/) (read for comparison only; not used).

| Capability | What was found | Status |
|---|---|---|
| Wallet "Transaction" personal automation | Exists from iOS 17; runs when a chosen Wallet card is tapped; can be limited to cards, merchants and categories; runs immediately or after asking. May be labelled "Wallet" on iOS 26 | Documented by Apple; wording on iOS 26 **not verified** |
| Shortcut Input fields | Public guides show amount, merchant and the card or pass name. Apple documents no currency, no transaction date and no unique transaction id | **Not verified on a device** |
| When it runs | At tap time, before the payment is final; reported to run for declined payments, to time out (Feedback FB14035016, FB16379100) and to be unreliable on some iOS 18 builds; doesn't run in the Simulator | Public reports, **not verified** |
| App Intent in the main app target | Supported; no extension, App Group or entitlement needed | Documented |
| `authenticationPolicy` | Defaults to `.alwaysAllowed` (runs with the device locked). `.requiresLocalDeviceAuthentication` makes iOS ask for the passcode or Face ID first | Documented; prompt behaviour **not verified** |
| `openAppWhenRun` | Opens the app to run the action in the foreground. Deprecated in iOS 26 in favour of `supportedModes` | Documented |
| FinanceKit, PassKit, Wallet history | Not used. No entitlement, no merchant identifier, no private API. TallySeam can't read Wallet history and doesn't claim to | Decided |
| Regions and devices | Depends on Apple Pay availability; Apple Watch payments not checked | **Not verified** |

### Storage decision: no schema change (still 10.0.0)

- A capture is an `InboxDraft` with `sourceRaw = "shortcutsPayment"` (new `InboxDraftSource.shortcutsPayment`), and a
  recorded capture is a `MoneyTransaction` with `sourceRaw = "shortcutsPayment"` (new `TransactionSource`, shown as
  "Shortcuts payment capture"). Both are existing String columns. The brief's tentative id was `shortcuts_payment`;
  camelCase matches the other source values.
- **Restricted workflow instead of a stored status:** the validated source column itself means "never confirmed".
  `InboxDraftRepository.confirmDraft` refuses such a draft (`InboxDraftError.paymentNotConfirmed`); it is finished only
  through `confirmCapturedPayment(id:as:confirmation:…)`, which needs a `PaymentCaptureConfirmation` that can only be
  made from a Tally Tap review in which the user confirmed status, amount, currency, type and day. Nothing is read from
  notes, and no hidden metadata is stored. Keeping a draft never stores a confirmation.
- Not persisted: the automation's full input, card names sent, event ids, the currency reason and notices (memory only,
  at most 100 per session). Card-name links and settings are UserDefaults (`tallyTap.enabled`,
  `tallyTap.defaultCurrency`, `tallyTap.cardMappings`), not backed up, removed by Delete All.
- A write-only background staging store and a schema 11.0.0 capture-event model were **proposals**
  (`momentum/phase10-background-capture-proposal.md`). Update: Phase 19 built the staging store (Option A, no schema
  change); see "Phase 19: Tally Tap background staging".

### Implementation checklist

- [x] Input contract and validation (`Services/PaymentCapture.swift`): `PaymentCaptureInput`, `PaymentCaptureValidator`,
  `PaymentCaptureReading`, fixed `PaymentCaptureResponse` sentences, `TallyTapSettings`, card names and matching.
- [x] Queue and saving (`Services/PaymentCaptureCenter.swift`): `PaymentCaptureCenter` (memory queue, event ids,
  session context), `PaymentCaptureResolver` (currency, minor units, payment method, category), `TallyTapGate`,
  `TallyTapTestCapture`.
- [x] Review (`Services/TallyTapReview.swift`): states, `PaymentCaptureConfirmation`, `TallyTapReview` on the shared
  `CaptureReview`, `TallyTapActions` (record, keep, discard, full-editor finish, possible matches).
- [x] Action (`App/CapturePaymentIntent.swift`) with device authentication and `openAppWhenRun`.
- [x] Screens (`Features/TallyTap/`): settings, setup guide, test capture, privacy, troubleshooting, card names,
  captured list and payment review; Settings "Capture" row; Financial Inbox entry and "Review Payment".
- [x] Repository restriction, Quick Capture refusal, CSV duplicate window, Delete All.
- [x] Privacy page, App Review notes, App Store readiness, threat model, user guide `docs/TALLY_TAP_SETUP.md`.
- [x] 84 tests, mockup board, background proposal, this section, cumulative patch.

### App Intent architecture

1. **External input**: `CapturePaymentIntent` (four optional `String` parameters) builds a `PaymentCaptureInput`.
2. **Validation**: `PaymentCaptureValidator.validate` (pure, no store, no settings except on/off).
3. **Queue**: `PaymentCaptureCenter.receive` checks the switch, validates, checks a real event id, bounds the queue
   (20) and answers with a fixed `PaymentCaptureResponse`. The action ends here.
4. **Inside the app lock**: `TallyTapCaptureProcessor` (root view, only while unlocked, active and past onboarding;
   rule in `TallyTapGate`) runs `PaymentCaptureResolver` and saves each capture with `InboxDraftRepository.saveDraft`
   (source `shortcutsPayment`, created at the capture time), then reads it back. Only then is it "captured".
5. **Review**: `TallyTapReviewView` with `TallyTapReview` (shared capture review sections from Phases 8 and 9).
6. **Recording**: `TallyTapActions.record` → `confirmCapturedPayment` (transaction and draft removal in one save),
   read back before success.

### Input contract

| Field | Rule |
|---|---|
| Amount (text) | At most 32 characters: digits, separators, a sign or parentheses, one currency symbol and at most 3 letters. Exactly one amount or none. Above zero and within the app's limit. Read in integer minor units only once the currency is known; a value the currency can't hold exactly is left empty, never rounded |
| Merchant | Hidden and control characters removed, runs of 9+ digits removed (card or account numbers), more than 100 characters left out |
| Card or Pass | At most 60 characters and fewer than 8 digits, otherwise dropped. Used only to suggest a payment method |
| Currency Code | A supported ISO code or refused; must agree with the amount's symbol |
| Event id, transaction date | In the contract for future sources only (not offered by the action, because Apple documents none). An event id is 64 safe characters; a date must be within 31 days before or 1 day after the capture |
| Anything over 1,000 characters | The whole capture is refused as malformed |

Capture time (`createdAt`) and the payment's day (`date`, suggested from the capture time) are kept apart. There is no
field for card numbers, security codes, passwords, one-time codes, tokens, notes or a status.

### Authentication policy and app lock

- `authenticationPolicy = .requiresLocalDeviceAuthentication`, never the default `.alwaysAllowed`.
- TallySeam's app lock is a separate boundary: the action never reads the store, lists accounts or shows anything, and
  captures are saved and shown only inside `LockGate` once unlocked (`TallyTapGate`). Face ID and the app lock are never
  bypassed; the privacy cover is unchanged.
- If TallySeam is closed before it is unlocked, waiting captures are lost (documented in the app and the guide).

### Capture versus recording

Automatic capture can create at most an unconfirmed draft. Recording needs the user's "It Went Through: Record" (or
"Continue" for the full editor) in the review. There is no auto-record mode, no automatic ledger change,
reconciliation, account or category creation, deletion or payment.

### Shortcuts setup

Settings > Tally Tap > Setup Guide lists eight written steps (trigger, cards, how it runs, the action, field mapping,
keeping it to one action, test). No URL scheme is used: TallySeam can't open, create or change automations. Full user
guide: [`docs/TALLY_TAP_SETUP.md`](TALLY_TAP_SETUP.md).

### Payment-method mapping

- Card names (up to 20, label ≤ 60 characters, fewer than 8 digits) link to an existing payment method, on this iPhone.
- Resolution: remembered name (active only) → exactly one active method whose name matches (Tally Voice matcher) →
  nothing. Several matches, a paused, archived or deleted method, or no match leave it empty with a note. Nothing is
  created, and the action never sees the account list.
- In the review the payment method is used only while it exists and is active.

### Duplicates and idempotency

- The review reuses `CaptureDuplicateFinder`: recorded transactions near the day (statement reconciliation scoring,
  never across two different known payment methods) and other drafts with the same amount, currency and day, never the
  draft itself. Recording waits until the user compares; "Same Payment: Discard This Draft" removes only the draft.
- An event id is used only if genuinely sent, in memory for 24 hours (at most 200). Merchant plus amount is never a
  key: two identical coffees both become drafts. Nothing is merged, deleted or overwritten.
- CSV import's duplicate window now also covers `shortcutsPayment` transactions.

### Payment status and financial correctness

- Status always starts Unknown. Choices: completed, pending, declined, cancelled. Declined and cancelled can't be
  recorded or kept (discard only). Pending can be kept, still unconfirmed.
- A negative amount suggests a refund that needs confirming; a refund stays an expense refund, never income.
- The amount is a suggestion: tips, holds and conversions can change it, and the review says so.
- The full editor opens only after the same confirmation; Quick Capture refuses to finish a captured payment.

### Backup, restore and Delete All

Drafts and transactions keep source `shortcutsPayment` in backups (payload version 1). Restored drafts stay
unconfirmed; restoring twice adds nothing; unknown payment methods are dropped from drafts; a damaged source reads as
Quick Capture (Phase 5 rule), which is still only a draft finished by hand. Delete All removes drafts, settings, card
names and the memory queue. V7→V8→V9→V10 migrations are untouched.

### Privacy and security

No network, backend, bank, payment API, cloud AI, dependency, ads, tracking, new permission or entitlement. Nothing
about captures is logged. Intent title, description and answers contain no financial data, and the action isn't
donated. The setup guide and privacy screen say that other actions in the user's automation can expose data. Privacy
page, App Review notes, App Store readiness and threat model were updated. The separate pre-release security
remediation is still unverified.

### Integration with Phases 1–9

| Feature | Effect |
|---|---|
| Tally Confidence | Formula unchanged; drafts aren't records |
| Quick Capture | Refuses to finish a captured payment (asks for the review) |
| Tally Daily | Drafts carry their day, so the day's inbox list shows them; a capture is not a review |
| Tally Rings | Unchanged; nothing counts until recorded |
| Financial Inbox | New source "from Tally Tap", states from the draft, "Review Payment", "Set Up Tally Tap Payment Capture" in Add |
| Catch-Up | Counted once, as an ordinary draft |
| Achievements | Nothing for captures |
| Screenshot Intelligence, Tally Voice | Same review sections, field states and duplicate checks |

### Future integration (Phases 12 and 16)

`PaymentCaptureInput` already carries an event id and a transaction date, `FinancialCaptureSource.shortcutsPayment`
maps sources, and `PaymentCaptureCenter.receive` is the single entry point, so Siri, widgets, App Shortcuts or a Watch
source can reuse the same validation, authentication rule and review. `supportedModes` (iOS 26) replaces
`openAppWhenRun` there, after testing. Apple Watch payment triggers are not promised.

### Files

New: `App/CapturePaymentIntent.swift`, `Services/PaymentCapture.swift`, `Services/PaymentCaptureCenter.swift`,
`Services/TallyTapReview.swift`, `Features/TallyTap/TallyTapSettingsView.swift`,
`Features/TallyTap/TallyTapSetupGuideView.swift`, `Features/TallyTap/TallyTapReviewView.swift`,
`Features/TallyTap/TallyTapCaptureHost.swift`, `docs/TALLY_TAP_SETUP.md`; tests
`Tests/PaymentCaptureValidationTests.swift` (23), `Tests/PaymentCaptureFlowTests.swift` (23),
`Tests/TallyTapReviewTests.swift` (17), `Tests/TallyTapIntegrationTests.swift` (21).

Changed: `Models/Transaction.swift`, `Models/InboxDraft.swift`, `Services/CaptureFields.swift`,
`Services/FinancialInbox.swift`, `Services/ScreenshotExtraction.swift`, `Services/InboxDraftRepository.swift`,
`Services/CSVTransactionService.swift`, `Features/QuickCapture/QuickCaptureModel.swift`,
`Features/QuickCapture/QuickCaptureView.swift`, `Features/Inbox/FinancialInboxDetailView.swift`,
`Features/Inbox/FinancialInboxCapture.swift`, `Features/Capture/CaptureReviewSections.swift`, `App/AppContainer.swift`,
`App/RootTabView.swift`, `Features/Settings/SettingsView.swift`, `Features/Settings/DataManagementView.swift`,
`site/privacy.html`, `appstore/review_notes.txt`, `docs/APP_STORE_READINESS.md`, `docs/THREAT_MODEL.md`.

Existing tests changed: `FinancialInboxTests` and `ScreenshotExtractionTests` now expect the Tally Tap capture method
and source to be available. No test was removed; the 605 earlier Momentum tests are all still there.

### Tests (written, not run)

Validation (23): plain input, symbols and codes, conflicting and unsupported currencies, nothing usable, one amount
only, zero and oversized amounts, negative amounts, exact minor units, overlong and malformed input, control and
direction characters, long numbers in names, card names that could hold numbers, event ids, date bounds, instructions
as text, currency reasons, fixed answers, settings and card names.

Capture flow (23, fake store): title and authentication policy, disabled, queued only, refused input, bounded queue,
30 concurrent captures, the app-lock gate, event ids once and for 24 hours, refused captures not remembered, repeats
without an id kept, the saved draft's values, capture time, save failure and retry, read-back failure, removing a
waiting capture, unreadable captures dropped, inexact amounts left empty, default currency and card names (paused,
archived, unknown), categories (existing expense only), refunds, reset, bounded session context, test capture.

Review (17): unknown status blocks recording, one-step confirmation, declined and cancelled, pending, missing amount,
possible match, states, currency re-reading (JPY empty, KWD 5.490), refunds, paused and deleted methods, deleted and
suggested categories, notes never status, capture time versus day, the full editor's confirmation, the confirmation
token, keeping, session-only explanations.

Store (21, in-memory SwiftData): capture to inbox (source, status, day), inbox states, disabled keeps drafts,
recording only after confirmation and never twice, declined never recorded, repository refusal, Quick Capture refusal,
keep, discard, full-editor finish, a recorded match, a different known card is never a match, two captures compared,
backup and restore (unconfirmed, no card names, no multiplication), damaged source, Delete All, schema still 10.0.0,
timings for matching and category suggestions at 1k/10k/50k transactions, a full queue into a store with 1,000
transactions and 980 drafts, and 2,000 validations of the longest input (printed as "TallyTapPerf", not measured yet).

These tests use synthetic values and simulated invocations. They can't show that iOS delivers a real automation.

### Test results (Phase 1–10)

| Check | Result |
|---|---|
| `python tools/check_sources.py` | OK (239 Swift files) |
| `python tools/check_app_store.py --release` | OK |
| `python tools/check_workflows.py` | OK |
| `tools/tests` (pytest) | 131 passed, 12 subtests passed |
| `git check-ignore` on every new path | Nothing ignored |
| Swift build and XCTest | **Not run** (no toolchain; no push until the final consolidated delivery). 689 Momentum Swift tests written: Phase 1 42, Phase 2 44, Phase 3 66, Phase 4 62, Phase 5 61, Phase 6 60, Phase 7 88, Phase 8 111, Phase 9 71, Phase 10 84 |
| Simulator / device | **Not run** |
| Performance | **Not measured** |

### Physical-device validation plan (Tally Tap)

"Real payment" means the step needs an actual contactless Apple Pay payment. **No real payment is made without the
maintainer's explicit approval.** Use the smallest purchase possible and record only synthetic notes.

| ID | Step | Expected | Real payment |
|---|---|---|---|
| DEV-TAP-01 | Shortcuts > Automation > new personal automation. Find the payment trigger | Trigger name (Transaction or Wallet) and options noted for the iOS version | No |
| DEV-TAP-02 | Add an action and search "TallySeam" | "Capture Payment to TallySeam" listed with Amount, Merchant, Card or Pass, Currency Code | No |
| DEV-TAP-03 | Open the variable picker for each field | Record which Shortcut Input fields exist (amount, merchant, card name, currency, date, id) | No |
| DEV-TAP-04 | Run the action by hand in Shortcuts with synthetic text, Tally Tap off, then on | "Tally Tap is disabled." then "Open TallySeam to review."; TallySeam opens | No |
| DEV-TAP-05 | Lock the iPhone and let a test automation (for example Time of Day, run immediately) run the action | iOS asks for Face ID or passcode before the action runs | No |
| DEV-TAP-06 | App lock on: run the action | TallySeam opens locked; no draft until unlocked; then "Payment draft captured." | No |
| DEV-TAP-07 | Run, then force-quit TallySeam before unlocking | Capture lost; nothing claims it was captured | No |
| DEV-TAP-08 | Settings > Tally Tap > Test Capture | Result labelled TEST; inbox and totals unchanged | No |
| DEV-TAP-09 | Pay with a chosen card, app in the foreground | Draft with amount, merchant and card suggestion; status Unknown; nothing in totals | **Yes** |
| DEV-TAP-10 | Pay with TallySeam closed | TallySeam opens; draft after unlocking | **Yes** |
| DEV-TAP-11 | Pay with the iPhone locked (Express or double-click) | Note whether the automation runs and what iOS asks | **Yes** |
| DEV-TAP-12 | Pay with a card whose name isn't linked, and with two similar card names | No silent choice; note shown | **Yes** |
| DEV-TAP-13 | Airplane Mode on, pay | Capture works with no network | **Yes** |
| DEV-TAP-14 | Automation runs twice (re-run the automation or two quick taps) | Two drafts, each showing the other as a possible match | **Yes** (or manual re-run) |
| DEV-TAP-15 | A declined payment (if one occurs naturally) | Draft can be marked Declined and discarded; never recorded | Opportunistic only |
| DEV-TAP-16 | Confirm and Record a captured payment | Recorded once; Daily, Rings and Confidence change only now | No (uses an earlier draft) |
| DEV-TAP-17 | Turn Tally Tap off; disable the automation in Shortcuts | Action answers disabled; existing drafts stay | No |
| DEV-TAP-18 | Install an update over a build with waiting drafts | Drafts kept and still unconfirmed | No |
| DEV-TAP-19 | VoiceOver, largest Dynamic Type, Increase Contrast, Reduce Motion on every Tally Tap screen | Readable and usable | No |
| DEV-TAP-20 | Time from tap to TallySeam open, and the action's run time | Measured and recorded | **Yes** |

### Remaining limitations and risks

- Swift not compiled; the 84 new tests have not run; nothing tried on a simulator or a device. Phase 10 builds on
  Phase 1–9 code and three schema migrations that haven't compiled either.
- Which Shortcut Input fields exist, whether the automation runs for every payment, with the device locked, or for
  declined payments, and how the authentication prompt behaves are unverified assumptions.
- Captures wait in memory only: closing TallySeam before unlocking loses them (the background proposal addresses this;
  Update: resolved by Phase 19's staging store).
- No currency or unique id from Apple: currency is always confirmed, and repeats are caught only as possible matches.
- `openAppWhenRun` is deprecated on iOS 26 (still works per the documentation); `supportedModes` is deferred to Phase 12.
- A backup restored into a Phase 9 or older build reads `shortcutsPayment` as Quick Capture, which skips the payment
  question there. Release notes should say to finish captured drafts before downgrading.
- A merchant category from Wallet is not used (not documented as Shortcut Input); categories come from the user's own
  history and list.

---

## Momentum checklist (cumulative)

| Phase | Code | Tests written | Tests run | Mockups | Patch |
|---|---|---|---|---|---|
| 1 Tally Confidence | Done | 42 | No | — | in `momentum-phase1-10.patch` |
| 2 Quick Capture | Done | 44 | No | — | in `momentum-phase1-10.patch` |
| 3 Tally Daily (schema 8.0.0) | Done | 66 | No | `phase3-mockups/` | in `momentum-phase1-10.patch` |
| 4 Tally Rings | Done | 62 | No | `phase4-mockups/` | in `momentum-phase1-10.patch` |
| 5 Tally Financial Inbox (schema 9.0.0) | Done | 61 | No | `phase5-mockups/` | in `momentum-phase1-10.patch` |
| 6 Tally Catch-Up (no schema change) | Done | 60 | No | `phase6-mockups/` | in `momentum-phase1-10.patch` |
| 7 Achievements and Flexible Streaks (schema 10.0.0) | Done | 88 | No | `phase7-mockups/` | in `momentum-phase1-10.patch` |
| 8 Screenshot Intelligence (no schema change) | Done | 111 | No | `phase8-mockups/` | in `momentum-phase1-10.patch` |
| 9 Tally Voice (no schema change) | Done | 71 | No | `phase9-mockups/` | in `momentum-phase1-10.patch` |
| 10 Tally Tap (no schema change) | Done | 84 | No | `phase10-mockups/` | `momentum-phase1-10.patch` |
| 11–20 | Done (Part 2, below) | See each phase | Yes, in CI | Compiled screenshots and mockups (project files) | — |
| Security audit remediation | Separate from Momentum, unverified | — | — | — | — |

## Validation status (updated 2026-12-12, end of Part 2)

The "Tests run" column above records the state when Phases 1–10 were written; they have since compiled and passed
in CI. Current state:

| Item | Status |
|---|---|
| Phases 1–10 | Merged (#20) after every required check passed (1,182 tests) |
| Phases 11–20 | Built on `feature/tallyseam-momentum-part2`; compiled and tested in CI (1,336 tests passed at Phase 19) |
| Background capture (Phase 10 proposal, Option A) | Built in Phase 19; protected staging file, read only inside the app lock |
| Swift compilation | Passes in GitHub Actions (Xcode 26.6), app, widget extension and watch app |
| Automated Swift test execution | Runs in CI on the iOS Simulator; see the table at the top for counts |
| Database migration verification | Unit tests migrate stores V7→V8→V9→V10→V11 in CI (for example `testVersion10StoreMigratesTo11AndKeepsEverything`); not yet tried on an upgraded device (DEV-UPG-01) |
| Backup compatibility | Round-trip tests for every Part 2 model; backups without the new sections still restore |
| Independent security remediation | Pending; separate from Momentum and unverified |
| Physical-device testing (including Tally Tap DEV-TAP-01..21) | Not done. Nothing has run on a physical iPhone or Apple Watch |

A Before & After UI showcase (2026-12-12) compares 1.6 (`cef0014`) with the Phase 1–10 working tree. It is a set of
conceptual mockups drawn from the SwiftUI source, kept in project files under `momentum/showcase/`, outside the
repository. The mockups are not app screenshots and do not show that anything compiles or works.

---

# Momentum Part 2 (Phases 11–20)

Started 2026-12-12 on `feature/tallyseam-momentum-part2`, from `main` after Phases 1–10 merged. The maintainer
approved autonomous work through Phase 20, with checkpoint commits and CI runs allowed, one consolidated signed-off
commit and pull request at the end, and a merge only once every required check passes. Part 2 uses **one** new
schema version, 11.0.0 (`TallySeamSchemaV11`), for every model it adds.

## Phase 11: Tally Daily Allowance

### Objective

Answer "how much can I spend today and still stay within this month's budget?" from the user's own records, and show
every step of the answer.

### How the allowance is worked out (`DailyAllowanceService`, pure)

| Step | Rule |
|---|---|
| Monthly budget | The active **overall** budget (no category) in that currency that applies to this month: the most recently started one, as Budgets shows it. Without one, the screen asks for one and nothing is divided |
| Carry-over (optional, off by default) | Last month's overall budget minus last month's spending. "Carry over what's left" adds a positive result only; "...and any overspending" also takes off a negative one. Worked out from records each time, never stored |
| Spent before today | Expenses minus refunds from the 1st up to local midnight today, by reporting date (counted-month moves included). Transfers, card repayments, adjustments and income never count. The same rule as every other total |
| Recorded for later this month | Expenses already entered with a later date this month. Money already committed isn't offered again |
| Bills paid today | While bills are set aside, payments recorded today for a bill or subscription. The bill's due date has moved on, so what was set aside for it is released, and what was really paid is taken off here, once. It is not part of "Spent today" (2.4.1) |
| Bills still due | Every occurrence of each active bill from its next due date to the end of the month (at most 31 per bill), including occurrences overdue this month. A bill overdue since before this month is listed but **not** included (most likely paid without being marked). Bills without an expected amount are listed, not included. On by default; can be turned off |
| Set aside | Amounts the user sets aside this month for something planned (`SpendingReserve`) |
| Available | Budget + carry-over − spent before today − recorded for later − bills paid today − bills still due − set aside |
| Today's allowance | Available ÷ days left (today included), **rounded down** to the currency's smallest unit so it never promises more than there is; 0 when nothing is available |
| Left today | Today's allowance − spent today (bills paid today left out while bills are set aside). Negative = over today's share |

Each currency is separate. Other-currency expenses and bills are counted and named, never converted. All arithmetic
is clamped `Int64` minor units; nothing traps on extreme values.

**Paying a bill (2.4.1).** The month's total is the same whichever day a bill is paid and whether it was set aside or not.

| Case | What happens |
|---|---|
| Paid with the expected amount | The allowance and what is left today don't change |
| Paid with more or less | The difference is spread over the days left, today included |
| Paid before or after its due date, or for another month's due date | The amount leaves the month it is paid in, not that day's share |
| A bill without an expected amount | Nothing could be set aside, so what is available drops by the payment, still not today's share |
| A smaller payment | TallySeam finishes the period after asking, so the rest is released. What is still owed isn't tracked |
| The payment is edited, deleted or taken off the bill | Worked out again from the records: a deleted payment makes the bill due, and set aside, again |
| Another currency | Belongs to that currency's own allowance |
| "Set aside bills" is off | A bill payment is ordinary spending of the day, as nothing was set aside for it |

**Projection.** After at least three finished days: spent before today + average per finished day (bill payments left out) × days left
+ recorded for later + bills paid today + bills still due. Labelled "Projection, not a record", never stored, never counted anywhere.

### Schema 11.0.0: `SpendingReserve`

`id` (unique), `title` (≤ 60 characters), `amountMinorUnits` (> 0, ≤ the app's money limit), `currencyCode`,
`monthKey` (yyyymm), `createdAt`, `updatedAt`. At most 1,000 rows. A reserve is never a transaction: nothing that
totals money reads it except the allowance. V10 → V11 is a lightweight stage that adds the empty table.

Backup: optional `reserves` section (payload version stays 1). A backup without it restores as before; an older
build ignores it and loses only reserves. A restore validates the whole section (unique ids, every field) and
refuses the backup if any row is invalid; rows already on the iPhone are skipped; rows past the 1,000 limit are
skipped and counted. Delete All Data deletes reserves and resets the allowance choices.

### Choices (UserDefaults, not backed up)

`dailyAllowance.rollover` (default off), `dailyAllowance.includeBills` (default on), `dailyAllowance.showOnHome`
(default on). They hold choices only, no amounts.

### Screens

- **Home card** (only with an overall budget in the preferred currency and "Show on Home" on): left to spend today,
  today's allowance, days left and a bar for today's share. Placed right after the month summary, before the actions.
- **Daily Allowance screen** (from the card, and from Budgets): hero figure; "How It's Worked Out" line by line;
  month chart (spent so far, an even pace to the budget, and the dashed projection); bills still due with overdue
  and older-overdue states; amounts set aside with add, edit and swipe to remove; the three choices; notes on other
  currencies. A currency picker appears when more than one currency has an overall budget.
- Accessibility: one combined VoiceOver element for the card and the hero; the chart has a spoken summary; the
  card switches to a vertical layout at accessibility text sizes; colour is never the only signal.

### Files

`Services/DailyAllowance.swift`, `Services/DailyAllowanceLoader.swift`, `Models/SpendingReserve.swift`,
`Services/SpendingReserveRepository.swift`, `Features/Allowance/DailyAllowanceViews.swift`; changes to
`Models/Schema.swift`, `Services/BackupService.swift`, `App/AppContainer.swift`, `Features/Dashboard/DashboardView.swift`,
`Features/Budgets/BudgetsView.swift`, `Features/Settings/DataManagementView.swift`.

### Tests

`TallyDailyAllowanceTests` (35): the calculation (rounding, refunds, other currencies, local midnight, later-dated
expenses, counted month, bills, overdue and older-overdue bills, daily bills, reserves, every carry-over mode, used-up
budget, over today, last day and leap day, projection, the steps adding up, extreme values), which budget applies,
reserve save/edit/remove/limits and validation, the loader against the store, choices and reset, backup round trip,
backups without reserves, hostile backup sections, the restore limit, Delete All, a V10 store updating to V11, and
1k/10k/50k transactions (exact totals and timing printed to the log). Existing schema tests were moved to 11.0.0.

### Limitations

- The allowance is about today in the user's current time zone; it doesn't plan around paydays or income.
- A bill paid but not marked paid this month stays in "still due" until it's marked.
- Carry-over uses only last month.

## Phase 12: Apple Ecosystem

### What ships in the app now (no new target, App ID or entitlement)

(Since 2.3 there is also "Add an Entry", which takes one sentence and opens it as a Tally Voice review:
[SIRI_SETUP.md](SIRI_SETUP.md).)

Five App Shortcuts in the app target (`App/TallySeamAppShortcuts.swift`), available to Siri, Spotlight, the
Shortcuts app, the Action button and (through the Shortcuts control) Control Center: Add Expense, Add Income,
Review Today, Open Financial Inbox and Open Daily Allowance. Each action only records, in memory, which screen to
open (`AppShortcutRouter`) and opens TallySeam. The root view opens that screen once TallySeam is active, unlocked
and nothing else is on screen; a request older than five minutes is dropped. No action reads, speaks, shows or
writes a figure, so nothing financial is exposed through Siri or on a locked iPhone, and Quick Capture saves
nothing until the user saves. The Daily Allowance can now also open as a sheet (`DailyAllowanceSheet`).

### Widgets (written and compiled, not shipped yet)

(In the app since 2.3, with more sizes, Control Center buttons and Settings > Widgets: [WIDGETS_SETUP.md](WIDGETS_SETUP.md).
What follows is how Phase 12 left it.)

`TallySeamWidgets/` holds a WidgetKit extension with a Daily Allowance widget (small, medium, Lock Screen
rectangular and inline) and a Tally Rings widget (small, Lock Screen circular and rectangular). They read only
`TallyGlance` (`Shared/TallyGlance.swift`), a small file the app writes to its App Group container when it goes to
the background (`TallyGlanceWriter`):

- with the app lock on, the glance holds nothing but that fact and widgets say "Locked";
- amounts appear only with "Show amounts in widgets" on (`WidgetPreferences`, off by default), and are marked
  privacy-sensitive;
- no merchant, title, note, account, category or transaction; at most 16 KB; the widget re-applies the rules to
  whatever it reads; Delete All removes it.

Shipping the extension needs a new App ID, an App Group and a provisioning profile, which only the maintainer can
create, and the TestFlight workflow currently signs one profile. So the extension is **built by CI in its own
scheme** (new step in `ios-build.yml`) but **not embedded**, and the App Group container doesn't exist yet, so the
app writes nothing. Steps to turn it on: `docs/WIDGETS_SETUP.md`. A native Control Center control also needs the
extension; until then the Shortcuts control works with the actions above.

### Tests

`AppShortcutTests` (9): one-time hand-out, newest request wins, stale and future requests dropped, every
destination opens its screen and records nothing, nothing opens over the getting-started guide, each action only
records where to go and opens the app, five shortcuts offered. `TallyGlanceTests` (11): app lock hides everything,
amounts need the choice, no budget means no allowance, nothing identifying is encoded, the widget re-applies the
rules, ring fractions, staleness, no writes without the App Group, round trip and erase, oversized or unknown
files ignored, the widget choice defaults off and resets.

### Limitations

- Widgets, Lock Screen widgets and a native Control Center control are blocked on the maintainer's Apple
  Developer setup (documented, not worked around).
- `openAppWhenRun` is used (deprecated in iOS 26 in favour of `supportedModes`, still supported); moving to
  `supportedModes` needs an iOS 26 device test.
- Siri phrases and the Action button are untested on a device.

## Phase 13: Tally Intelligence

`Services/TallyInsights.swift` (pure) and `Features/Insights/InsightsView.swift` (opened from a card at the top of
Reports; nothing is computed until it's opened).

| Insight | Rule |
|---|---|
| Last week | The last completed week (the first day of the week chosen in Settings): spent, change on the week before, the average of the four weeks before it (rounded down; only once they have spending), expenses recorded, days without spending, top three categories with their share, the largest expense, other-currency count |
| This month so far | Each category this month up to today against the same number of days at the start of last month, from the 7th day of the month on. Shown when it changed by at least 25% **and** at least 20 whole currency units, largest first, at most five |
| Worth a look | Expenses from the last 14 days at least 3 times the category's typical expense **and** more than 4 median absolute deviations above it. "Typical" is the median (the lower middle value, always a real amount) of the category's expenses in the 180 days before those 14 days, with at least six of them |
| Looks recurring | At least three expenses at the same merchant (case, spacing and trailing reference numbers ignored) in the last 400 days, every gap weekly (6–8 days), monthly (27–34) or yearly (358–372), every amount within 10% of the middle one, not linked to a bill and not named like an active bill. Listed with a link to Bills; nothing is created |
| Subscriptions | Active bills in the Subscriptions category: count, monthly and yearly cost from their expected amounts (`SubscriptionMath`), and bills without an amount counted separately |
| Price went up | Active bills whose latest linked payment is higher than the one before it |

All figures are totals, differences or ratios of the user's records in the preferred currency, with the usual
rules (refunds subtract; transfers, adjustments and income never count; other currencies counted, not converted).

**Optional plain-language summary** (`Services/InsightExplanation.swift`): on iOS 26 with Apple Intelligence, an
opt-in switch (off by default, reset by Delete All) lets Apple's **on-device** model turn short facts into two or
three sentences. The facts contain no amounts, percentages, dates or counts (names are stripped of digits), and the
reply is shown only if it contains no digit in any script and no currency symbol. It is labelled as written on the
iPhone and is never saved. On other devices the section doesn't appear.

Tests: `TallyInsightsTests` (20) including 1k/10k/50k timing.

## Phase 14: Savings Goals and Forecasting

Reached from Budgets ("Plan" section, shown even without budgets): Daily Allowance, Savings Goals and Cash-Flow
Forecast.

### Records, plans and projections are kept apart

| Kind | What | Where it's shown |
|---|---|---|
| Record | Money the user notes as put toward a goal, or taken out (`GoalContribution`) | "Recorded" list on the goal |
| Plan | What's still needed ÷ months left (this month included), **rounded up** so the plan reaches the target | "Plan" section |
| Projection | Recent pace (contributions in the last three months ÷ 3, rounded down) and the month the goal would be reached at that pace | "Projection, Not a Record" section |
| Projection | Cash-flow forecast | Its own screen, headed "Projection, not a record" |

Goals and contributions are **not transactions**: income, spending, budgets, reports and reconciliation never read
them. Money really moved to a savings account is still recorded as a transfer. A withdrawal can't take a goal
below zero.

**Emergency fund suggestion:** with no emergency fund yet, the goals screen shows the average monthly spending of
the last six complete months that had spending (at least three), and three and six times that, from records. The
user chooses the target.

**Cash-flow forecast** (`CashFlowForecastService`, 3, 6 or 12 months): average income and average "everyday"
spending (expenses not linked to a bill) over the last three complete months with activity, plus each active
bill's expected amount for every time it falls due in each month (from its schedule). What-if changes: spend up
to 50% less on everyday things (capped at 90% in the engine), extra income per month, a one-off expense in a chosen
month, and setting aside what active goals need. Net per month and a running total, which the screen says is not a
bank balance. Other-currency bills and bills without an amount are counted and left out.

Bills in the forecast (2.4.1): every due date counts once, in the month it belongs to. The current month holds the bills
already paid in it, the ones still to come, and every due date that passed without a payment, earlier months included,
because that money is still owed. Paying, on time or late, moves an amount from "owed" to "paid" and changes no total.
Paused, cancelled and finished bills owe nothing, and a skipped period is not owed. Overdue bills have a section of their own
with the date they are overdue since, and lead to the bill. Money set aside for Daily Allowance is not part of the forecast.
Daily Allowance itself still lists bills overdue since before this month without taking them off the day's share.

### Schema 11.0.0 additions

- `SavingsGoal`: `id`, `title` (≤ 60), `kindRaw` (goal or emergency fund), `targetMinorUnits` (> 0), `currencyCode`,
  `targetDate?`, `symbol` (from a fixed list), `createdAt`, `updatedAt`, `archivedAt?`. At most 200.
- `GoalContribution`: `id`, `goalId`, `amountMinorUnits` (non-zero, signed), `date`, `note` (≤ 120), `createdAt`.
  At most 20,000.

Deleting a goal deletes its contributions. Backup: optional `goals` section (goals and contributions); the whole
section is refused if any row is invalid, a contribution points at a goal not in the backup, or ids repeat; restore
skips what's already there and counts what's over the limits. Delete All Data deletes both tables.

### Tests

`SavingsGoalsTests` (19): progress, withdrawals, plan rounding and months, passed target dates, reached goals, pace
and projected month, never below zero, emergency-fund suggestion, forecast averages and bills, weekly bills per
month, what-if limits, no history, 1k/10k/50k timing, save/edit/validation, contributions and overdraw, archive and
cascade delete, backup round trip, hostile sections, no `goals` key when empty, Delete All. The V10 → V11 update test
checks the new tables start empty.

## Phase 15: Tally Global

Reached from Reports ("Tally Global" card under Tally Insights). TallySeam stays offline: **no rate is ever
downloaded, estimated or assumed.** Every rate is one the user typed in.

### What it shows

| Section | What | Rules |
|---|---|---|
| By Currency | Income, spending and net for each currency used this month or this year | Each currency totalled on its own; refunds subtract; transfers and adjustments left out, as in every other total |
| Converted With Your Rates | The same totals added into one chosen currency | Only shown with more than one currency. Lists every rate it used ("1 EUR = 1.1 USD, your rate from Mar 1"), marks a rate worked out from the opposite pair, and **names any currency without a rate and leaves it out** rather than guessing. Labelled an estimate |
| Money Sent | Transfers abroad (family support, remittances): who, country, date, sent, fee, what arrived | The rate actually received is worked out from the two amounts the user entered (received ÷ sent, fee not included). The fee as a percentage of the amount sent. With the user's own rate for that pair and day, how much less arrived than that rate would give |
| By Country, By Person | Totals of money sent per country and per recipient | Amounts are only added within the same currency. Names group regardless of case |
| Your Exchange Rates | Add, edit, delete rates | Plain decimal with a point (no commas, so a rate can't be misread between locales), > 0, at most 12 digits before and 10 after the point. The latest rate on or before a day is used; same date, the one entered last |

"International accounts" are covered by the per-currency view: payment methods keep no currency of their own, and
changing that would change an existing model, so it was not done.

### Record Money Sent

The user enters who it was for, the country, the date, the amount sent and its currency, an optional fee, and the
amount that arrived and its currency, from their own receipt. "Also Record as Expenses" (on by default) saves the
amount sent and the fee as ordinary expenses ("Money sent to …", "Transfer fee") with an optional category and
payment method, **in the same save as the transfer record**, so either everything is kept or nothing is. With it
off, only the transfer is noted and totals don't include it. Nothing is ever recorded without the user's Save.

Deleting a transfer asks whether to keep its expenses or delete them too. Expenses are deleted first, so a failure
leaves the transfer record (and its links) in place to retry. A link to an expense the user already deleted is
ignored.

### Schema 11.0.0 additions

- `ExchangeRate`: `id`, `fromCurrency`, `toCurrency`, `rateText` (the rate exactly as typed), `effectiveDate`,
  `createdAt`. At most 2,000.
- `Remittance`: `id`, `date`, `recipient` (≤ 40), `countryCode` (ISO 3166-1 alpha-2, checked against the system's
  region list), `sentMinorUnits`, `sentCurrency`, `feeMinorUnits` (≥ 0, in the sent currency), `receivedMinorUnits`,
  `receivedCurrency`, `transactionId?`, `feeTransactionId?`, `createdAt`. At most 10,000.

Backup: optional `global` section (rates and transfers). The linked expenses travel in the transactions section as
usual. The whole section is refused if any row is invalid or ids repeat; restore skips what's already there. Delete
All Data deletes both tables.

### Tests

`TallyGlobalTests` (19): rate parsing, latest rate by day and ties, no rate before the first, inverted pairs,
conversion rounding per currency (yen, rupees), negative and clamped amounts, per-currency totals (refunds,
transfers, other months), converted totals with a missing currency, rate received, fee percent and shortfall,
report grouping by country and person, validation, saving and editing rates, recording with and without expenses
and fee, nothing saved on an invalid entry or a wrong category kind, deleting with or without expenses, backup
round trip, hostile sections, no `global` key when empty, Delete All, and 1k/10k/50k timing. The V10 → V11 update
test checks the new tables start empty; the schema shape, every-field update and backup-section tests include them.

## Phase 16: Apple Watch

A watch app (`TallySeamWatch/`) and complications (`TallySeamWatchWidgets/`), embedded in the iPhone app. A signed build
needs App IDs, the App Group and provisioning profiles only the maintainer can create. How it works, what happens when
something goes wrong is in [WATCH_SETUP.md](WATCH_SETUP.md); the device checks are DEV-WCH-01 to 12 in
[DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md), section 28.

| Mandate item | Where | Notes |
|---|---|---|
| Rings, Inbox, allowance | Watch "Today" | From the iPhone's privacy-filtered `TallyGlance`; inbox as a count only |
| Quick Capture, voice | Watch "Expense" and "Income" | Keypad amount, "what for" by dictation, Scribble or keyboard (system input; no audio kept by TallySeam) |
| Complications | `SharedUI/` | The iPhone widgets in the shapes of watch faces |
| Secure iPhone communication | `Shared/WatchLink.swift`, `Shared/WatchOutbox.swift`, `Services/WatchBridge.swift`, `Services/WatchCaptureStaging.swift` | WatchConnectivity between the paired devices only; strict checks on both sides; size limits (capture ≤ 2 KB, glance ≤ 16 KB) |

**Captures never record anything by themselves.** They wait on the iPhone in protected files (at most 50, 30 days) and
become Financial Inbox drafts with the source `watch` only while TallySeam is open and unlocked (`TallyTapGate`), one for
each capture however often it arrives. The watch keeps each capture until the iPhone has answered for it. `watch` is a
value in an existing String column, so no schema change; an older build reads it as an ordinary draft.

### Tests

`WatchLinkTests` (13): valid and refused captures (version, currency, amount forms, note length, age and clock
skew), amount text rules, the keypad, coding and size limits, privacy rules on arrival (app lock, hidden amounts,
newer versions), the day string, capture to draft (exact amounts, never rounded, JPY and KWD, income), taken once and
remembered for as long as a watch can send it, a processed capture is an inbox draft and not a transaction, the inbox
wording, preferences, and no sending without a watch app.

`WatchDeliveryTests` (23): the whole way from the watch's outbox to one draft with repeats and restarts, discarded drafts
stay away, interruptions between each two steps, files that aren't whole or can't be used, the month on the iPhone, a full
inbox, a folder that can't be written, the bounded list of handled ids, Delete All Data on both devices, what the watch is
sent, receipts, the connection status, the outbox's states, limits and restart, and the watch's words with hidden amounts
and app lock. The watch app's own screens and WatchConnectivity itself can't run in iPhone tests.

## Phase 17: Money Wrapped

Reached from Reports ("Money Wrapped" card). Three stories: **last week** (the last full week, by the user's first
day of the week), **last month** (the last full month) and **this year so far** (January 1 to today). Each is a few
full-screen slides with TallySeam's own look: teal with stitched "seam" lines drifting slowly behind (original
artwork drawn in code; still with Reduce Motion), amounts that count up, a gentle symbol bounce, and a selection
haptic between slides. VoiceOver reads each slide as one element with the final amount.

Every figure is a count or a sum of recorded entries (`MoneyWrappedService`), in the preferred currency:

| Slide | Figures |
|---|---|
| Intro | Entries (income and expenses, every currency), days with an entry out of the days so far |
| You spent | Spending (refunds subtract); change from the period before in whole percent, only when that period had spending; income and cash flow (labelled "isn't a bank balance"); entries in other currencies counted, not added |
| Most went to | The category with the most spending, its amount and share (rounded down), categories used |
| Your biggest day | The day with the most spending and its amount; days with no spending |
| Your regular | The merchant recorded most often (at least twice). On screen only, never on a share card |
| Your habits | Days reviewed in Daily Tally and the longest run in a row; net amount put toward goals in this currency |
| Close | "That's a wrap", or "The year isn't over yet" |

A slide with nothing to say is skipped. A story with no entries and no reviews can't be played.

Since 2.3 last month's story is the Monthly Review, with more pages, and a finished month or week is offered by a check-in
([CHECK_INS.md](CHECK_INS.md)). Both follow the hidden amounts. The background is the forest green of Home's summary.

**Share cards are private by default.** "Share a Card" shows the exact image first. By default it holds habits only:
entries, days with an entry, days reviewed and no-spend days. The user can add amounts (spending and goal
contributions) and the top category. Merchants, notes, accounts and transactions are never on it. The image is made
on the device (`ImageRenderer`) and shared through the system share sheet only when the user chooses.

No schema change.

### Tests

`MoneyWrappedTests` (11): period ranges (week, month, year so far, the periods before), every story figure on a
synthetic month (refunds, transfers left out, other currencies, top category share, biggest day, regular merchant by
case, comparison), no comparison or regular without data, negative change, days so far in the year, reviewed days
and longest run, goal contributions by currency, the share card's default and opt-in lines (no merchant ever),
titles, skipped slides, and 1k/10k/50k timing.

## Phase 18: Secure Family Sharing

Settings > Data > Family Sharing. Optional, local-first, no account and no server.

**Sharing.** The sender picks a month and what goes in: income and spending totals, spending by category, budgets
(the one in effect that month for each category, with what was spent), bills due in the next 30 days, and savings
goals (saved and target). An optional name and message. **Never included:** transactions, merchants, notes,
accounts, receipts or statements. TallySeam makes a passphrase (5 groups of 4 characters from 31 that can't be
confused, about 99 bits, from the system's secure random generator) or the user types their own (at least 8
characters). The snapshot is sealed with **the same established cryptography as backups** (`BackupCrypto`:
PBKDF2-HMAC-SHA256, 600,000 iterations, random 16-byte salt, AES-256-GCM, header authenticated) under its own
format tag `TallySeam-Family`, so a snapshot can't be opened as a backup or a backup as a snapshot. The sealed
file (at most 256 KB) is written with complete file protection to a temporary folder, shared through the system
share sheet, and removed when the screen closes. The screen tells the user to pass the passphrase separately.
Copy Passphrase copies it only when tapped, to this iPhone's clipboard alone, for 60 seconds (`PassphraseClipboard`).
Changing the passphrase or the choices removes a file made before, and one still being made.

**Opening.** "Open a Snapshot" picks the file, reads it through a file coordinator (so one in iCloud Drive is downloaded),
checks what it is by its first line and then its size by what was read, asks for the passphrase, and opens it off the main
thread. A backup, a file of another kind, one that is too large, out of reach or unreadable each has its own message. The
contents are checked before anything is shown: version, currency codes, text lengths (no line breaks), at most 200
lines per section, amounts within the app's limits. A wrong passphrase or a changed byte fails authentication. The
snapshot is shown read-only ("It isn't added to your own records or totals") and kept on the iPhone in Application
Support with complete file protection (at most 50; opening the same one again replaces it). Swipe to delete.
Received snapshots are not in backups (the sender can share again); Delete All Data removes them.

`BackupCrypto.decrypt` gained a `formats` parameter (default: the backup formats, so backups behave exactly as
before). No schema change.

**Why not live sync or key pairs?** Live sync needs a server or a shared cloud container, which the mandate rules
out as mandatory. Public-key pairing (for example HPKE with keys exchanged by QR code) would avoid passphrases but
adds Keychain storage, camera pairing and key loss to handle; it's a possible later step. The passphrase design reuses
code that already protects every backup.

### Tests

`FamilySharingTests` (8, and 9 more in 2.3 for the file itself): exactly what was chosen (totals, categories, budgets in effect, bills in the window, active
goals), nothing chosen refused, private details never in the file, opens only with the passphrase, tampering
detected, weak passphrase refused, backups and snapshots can't be opened as each other, foreign and oversized files
refused, invalid contents refused (newer version, bad currency, long name, amounts over the limit, negative budget,
too many lines, line breaks), generated passphrases, the file name, and keeping, replacing and deleting received
snapshots (an altered file on disk is ignored).

## Phase 19: Integration, Security and UI Excellence

### Tally Tap background staging (the Phase 10 proposal, Option A)

The Phase 10 proposal asked whether captures could survive TallySeam closing before it is unlocked, without
bypassing authentication or exposing existing records. Option A meets both, so it is built; Option B (a schema
change) is not needed.

- The Shortcuts action still requires device authentication. After it accepts a capture it writes **one new file**
  (`Application Support/TallyTap/Staging/<id>.json`) with the raw fields it was given. It reads nothing: no records,
  no other staged file, no database. The folder and files use `completeUnlessOpen` protection (writable while the
  device is locked, unreadable until it is unlocked), are excluded from iCloud and computer backups, and are never
  overwritten (`.withoutOverwriting`). At most 20 wait.
- Files are read **only inside the app lock**, by the same gate that turns queued captures into drafts. Every file is
  untrusted: larger than 4 KB, another version, a name that doesn't match its id, older than 7 days or dated more
  than 5 minutes ahead means it is deleted unused. Its fields go through the same validation as a fresh capture.
- A staged capture becomes an unconfirmed `InboxDraft` (source `shortcutsPayment`) with the capture's id, so a file
  read twice can't make two drafts (`saveNewDraft` returns the existing draft). Its file is removed once the draft is
  saved or the capture is discarded.
- Turning Tally Tap off and Delete All Data remove every staged file. No schema change.

Tests: `TallyTapStagingTests` (7): one file per capture holding what was sent, the 20-file limit and clipped fields,
untrusted files deleted unused (size, version, name, age, future date), captures surviving a restart and becoming one
draft each, adoption skipping what is already queued, saved or invalid, removal and reset, and the repository never
making a second draft for one id. File protection classes can't be observed on the simulator; they need the device
check DEV-TAP-21 (lock the iPhone, run the automation, quit TallySeam, unlock, confirm one draft appears).

### Security review (own review; the external audit is still separate)

The independent pre-release audit was conducted outside GitHub, and its findings are not available in this
repository, so none of its items can be confirmed fixed here. That remediation stays a separate step before public
release. This phase reviewed the Momentum Part 2 code and the areas it touches:

| Area | Result |
|---|---|
| Logging | No `print`, `NSLog`, `os_log` or `Logger` in app, widget or watch code; test output prints timings only. |
| App switcher | The existing `PrivacyShield` covers every window (sheets included) when the app leaves the foreground. |
| App Intents and App Shortcuts | Phase 12 shortcuts only open screens (the app lock applies); none returns data. Tally Tap requires device authentication and answers fixed sentences without amounts. |
| Notifications | Bill reminders are private by default ("A bill is due tomorrow"); details are opt-in. |
| Files | Receipts, family snapshots and staged captures use complete (or complete-unless-open) protection. **Fixed:** a sealed family snapshot left in temporary storage when options changed is now removed with its folder. |
| Imports | Family snapshot and backup files are size-checked before and after reading; key-derivation iterations from a file are bounded; formats are separated so a backup can't open as a snapshot. |
| Watch and widgets | Their glance data re-applies the privacy rules on the receiving side; amounts are hidden unless the user opts in; watch captures become drafts only inside the app lock. |
| Delete All Data | Covers every Part 2 model (reserves, goals, contributions, rates, money sent), staged captures, family snapshots and every Part 2 preference. |
| Example copy | Real company names in example text were replaced with generic ones ("debit card, credit card, cash"; "the corner cafe"). |

Nothing here is a claim that TallySeam has completed security validation.

### Home: one compact Today card, money first

The Phase 1–10 UX review found Home 46% longer, money detail pushed down, three overlapping to-do counts and two
uneven action rows. Phase 19 acts on its recommendations:

- **Today card** (`HomeTodayCard`) replaces "Your Daily Tally" and "Tally Confidence": the rings beside one status line
  (with today's record count and totals in one line), at most **one** to-do row (catch-up if offered, else the
  inbox when something waits, else records missing details), the review button, one Tally Confidence line (percentage
  and "N next steps" for the month chosen on Home) and footer links (Review history, Achievements, Inbox).
- **Moved a tap away:** the ring legend and this week's days (Tally Rings screen, new "This week" card), Confidence's
  ring, indicators and next steps (Tally Confidence screen, new "Next steps" section and info button), the streak line
  (shown on Home only for 3 days after a medal is earned; otherwise in Achievements).
- **New users** see "Add Your First Transaction" as the card's main action, with the rings and Confidence appearing
  once there is something to review. "Add your cards and cash" moves above the Today card for them.
- **Money first:** Tracked Net Worth now sits above the Today card.
- **Actions:** one even 2 × 2 grid (Add, Receipt, Screenshot, Speak), Add filled; one column at accessibility text
  sizes. VoiceOver names are unchanged ("Import Receipt", "Import Payment Screenshot", "Speak or Type an Entry").
- Removed as redundant: `TallyConfidenceSection` and `TallyConfidenceCard` (their logic lives in the Today card and the
  detail screen). No model, service or test logic changed.

### Phase 19 results

Checkpoint `ee3fa24` compiled in CI and ran 1,336 unit tests: 1,336 passed, 0 failed, 0 skipped. That includes
`MomentumIntegrityTests` (2): goals, reserves, rates, money sent without expenses and family snapshots never change
recorded money, and money sent with expenses adds exactly what was typed and deleting it puts the totals back.

## Phase 20: Final QA and Delivery

### Checks

| Check | Result |
|---|---|
| Unit tests (iOS Simulator, Xcode 26.6) | 1,336 passed, 0 failed at Phase 19; the pull request run is the final word |
| Widget extension and watch app | Compile in CI in their own schemes; not embedded |
| Unsigned device archive | Built in CI for re-signing |
| Migration | Tests open version 7, 8, 9 and 10 stores and migrate them to 11.0.0 with every record kept |
| Backup compatibility | Every Part 2 model round-trips once; backups without the new sections still restore; a newer format fails clearly |
| Source, workflow and App Store checks | `tools/check_sources.py`, `tools/check_workflows.py`, `tools/check_app_store.py --release` and the tool tests (131) pass locally |
| CodeQL and dependency review | Run as required checks on the pull request |
| Simulator screenshots | App Store set (6.9" and 6.3") and 18 Momentum screens (6.3", light and dark) captured by `screenshots.yml` from the compiled Debug build with synthetic demo data; `MomentumShowcaseUITests` passed |
| Physical device | Not done |

### Performance (CI simulator, `ee3fa24`)

Each figure is one pass over synthetic records, measured inside the unit tests (`PERF` lines in the CI log). Times
vary between runs and machines; they are a guide, not a benchmark.

| Work | 1,000 records | 10,000 records | 50,000 records |
|---|---|---|---|
| Daily Allowance | 0.002 s | 0.033 s | 0.130 s |
| Cash-flow forecast | 0.004 s | 0.038 s | 0.161 s |
| Tally Insights | 0.024 s | 0.164 s | 0.812 s |
| Tally Global | 0.047 s | 0.499 s | 0.401 s |
| Money Wrapped | 0.009 s | 0.137 s | 0.650 s |

### Screenshot demo

`ScreenshotDemo` (Debug only) now adds Momentum data: five reviewed days, a reserve, two goals with contributions, one
exchange rate and one transfer abroad. Demo mode turns unlock celebrations off, so screenshots never show one on top
of the screen. `MomentumShowcaseUITests` walks Home, Tally Rings, Tally Confidence, Daily Allowance, Savings Goals,
the forecast, Family Sharing, Reports, Insights, Tally Global and Money Wrapped; it runs only from the manual
screenshots workflow and is not an App Store screenshot.

### Documentation

README, CHANGELOG, privacy policy (`site/privacy.html`), App Store metadata drafts
(`docs/APP_STORE_METADATA_DRAFT.md`), release readiness, architecture, threat model and the device acceptance tests
(section 21) were updated for Phases 11–20.

### Release readiness

Not released. Before a release the maintainer still needs to: run the device checks (section 21 of
`docs/DEVICE_ACCEPTANCE_TESTS.md`, Tally Tap DEV-TAP-01..21), finish the separate audit remediation, decide whether to
embed the widgets and watch app (App IDs, App Group, profiles), publish the privacy policy (manual Pages workflow) and
review the App Store drafts. No tag, signed build, TestFlight upload or App Review submission was made.
