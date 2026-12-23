# App Store metadata drafts (Momentum)

> **Note, 23 December 2026.** `appstore/metadata/en-US/` and `appstore/review_notes.txt` now describe version 2.3, with Momentum,
> the widgets, the Apple Watch app, sharing, and Siri and Shortcuts. Use those files. This page keeps the earlier drafts, for
> their longer wording.

Drafts for the first release that includes Momentum (Phases 1–20). **Not in `appstore/metadata/`** on purpose: the
shipped files describe the build that was last checked, and `tools/check_app_store.py` validates them. Copy a draft
into `appstore/metadata/en-US/` only after the release build passes the device tests in
[DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md) and [MOMENTUM.md](MOMENTUM.md). Lengths were counted with
Python; App Store Connect's own count is the one that matters.

Rules followed: no real company names, no claims about features that aren't in the app (the widgets and the Apple Watch app
became part of it in 2.3, so these drafts don't mention them), no financial-advice language, and amounts are always described
as calculated from the user's own records.

## Promotional text (136 of 170 characters)

```
Review your day in seconds, see what is left to spend today and save toward goals. Offline and private: no account, no ads, no tracking.
```

## Keywords (100 of 100 characters)

```
budget,expense,receipt,spending,bills,allowance,savings,goals,statement,income,habit,offline,privacy
```

## What's New (463 of 4,000 characters)

```
- Your Daily Tally: review today's records in a few taps, with optional reminders.
- A compact Today card on Home with Tally Rings and Tally Confidence.
- Financial Inbox and catch-up for anything waiting.
- Quick Add, payment screenshots and speaking an entry, all reviewed before saving.
- Daily Allowance, savings goals with forecasts, and money sent abroad.
- Insights, Money Wrapped recaps and encrypted family snapshots.
- Achievements and flexible streaks.
```

## Description: new section after "TRACK INCOME AND EXPENSES"

```
DAILY HABITS
- Your Daily Tally: review today's records in a few taps, or note a day without spending. Optional local reminders.
- Tally Rings and Tally Confidence show how much of what you recorded is reviewed and reconciled. They are not a
  credit score and never judge your spending.
- The Financial Inbox gathers receipts, drafts and possible duplicates waiting for you; catch-up helps after a break.
- Achievements and flexible streaks, with no points and nothing to share unless you choose to.

PLAN AHEAD
- Daily Allowance: what is left to spend today from your own budget, with optional carry-over and money set aside.
- Savings goals with contributions, and forecasts clearly marked as projections from your own records.
- Insights in plain language, worked out from your records on your iPhone.

MORE WAYS TO RECORD
- Quick Add, payment screenshots read on your iPhone, or say an entry with on-device speech recognition.
- Optional Apple Pay automation through the Shortcuts app. Every capture waits for your review.

ACROSS CURRENCIES AND FAMILIES
- Totals per currency, exchange rates you enter, and money sent abroad with its fee and effective rate.
- Money Wrapped: a weekly, monthly or yearly recap.
- Family Sharing: an encrypted, read-only snapshot of the totals you choose, shared as a file with a separate
  passphrase. No account or server.
```

Check the whole description against the 4,000-character limit with `tools/check_app_store.py` once it is copied.

## Review notes additions (`appstore/review_notes.txt` is near its 4,000-byte limit)

Shorten existing text first, then add, in this order:

1. Tally Tap needs the reviewer's own Shortcuts automation and a Wallet card; it is off by default. Steps are in
   `docs/TALLY_TAP_SETUP.md`. Every capture is an unconfirmed draft until reviewed.
2. Speech recognition runs on the device; the microphone is used only after the user taps Start Speaking, for one
   short recording that is not kept.
3. Family Sharing: after adding a transaction, Settings > Data > Family Sharing > Share a Snapshot makes a file;
   open it with "Open a Snapshot" and the passphrase shown.
