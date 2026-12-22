# Navigation inventory

What every entry point opens. Audited for 2.2 across Home, Transactions, Import, Reports, Settings and every screen
reached from them. One rule decides each destination: **an arrow opens the thing its row names, and back returns to
where the person was.**

Coverage names: *UI* is `TallySeamUITests/NavigationExperienceUITests` (simulator, started by hand), *Tour* is
`AuditTourUITests` and `AuditJourneyUITests`, *Unit* names the test class, *Review* means read in the code, with no
automated check of the tap itself.

## Defects found and corrected

| Source screen | User action | Destination before | Expected destination | Problem | Correction | Status | Test coverage |
|---|---|---|---|---|---|---|---|
| Home, Net Worth card | Tap the card or its arrow | Investments | Net Worth | Misleading arrow; no Net Worth screen existed | New `NetWorthDetailView`; the arrow opens it | Fixed | UI; Unit `NetWorthOverviewTests` |
| Home, Net Worth card | Look for Investments | Only through the total | Investments, by name | Investments and Net Worth were one path | Investments is a row in Net Worth and its own place in Settings | Fixed | UI |
| Home, order | Scroll to Today | Below several cards | Directly after the summary | Today was hard to find | New card order | Fixed | UI |
| Home, recent transaction | Tap a row | Nothing | That transaction | Dead row | Opens Transaction Details | Fixed | UI |
| Home, Recent Transactions | See everything | No way there | Transactions tab | Missing destination | "All" button | Fixed | Review |
| Home, budget row | Tap a row | Nothing | Budgets | Dead row | Opens Budgets | Fixed | Review |
| Home, "Upcoming Bills" | Read the title with a late bill | Said upcoming | Says overdue | Wrong label | Title follows the due dates | Fixed | Unit `ObligationRulesTests` |
| Home, "Splits" card | Read what is owed | One label for two things | Splits; Lent & Borrowed | Inconsistent label, one missing destination | "Money Owed to Me" with one row for each | Fixed | Review |
| Home, Quick Action Receipt | Tap | Import tab | Camera or photos, here | Unexpected tab switch | Captured in place | Fixed | Review |
| Quick Add, scan a receipt instead | Tap | Import tab, entry lost | Camera or photos, here | Tab switch and lost draft | Captured in place | Fixed | Review |
| Transactions, add menu, Receipt | Tap | Import tab | Camera or photos, here | Unexpected tab switch | Captured in place | Fixed | Review |
| Quick Add | Open Full Editor | Sheet closed, another opened | Same sheet | Dismiss and reopen animation; loan, person and purpose could be lost | Editor swapped in place on the same entry | Fixed | UI; Unit `QuickAddObligationTests` |
| Full Editor from Quick Add | Go back to the short form | Not possible | Quick Add with everything kept | Missing destination | "Back to Quick Add" | Fixed | UI; Unit `QuickAddObligationTests` |
| Financial Inbox entry | Open Full Editor | Nothing opened | Full Editor | Dead button | Same sheet | Fixed | Unit `QuickAddObligationTests` |
| Financial Inbox entry in the Full Editor | Save | Entry stayed in the inbox | Entry finished | Could be recorded twice | The inbox entry goes in the same save | Fixed | Unit `ObligationIntegrationTests` |
| Quick Add, transfer to a person, Full Editor | Open | Plain transfer | Payment to a person | Purpose lost | The purpose travels with the entry | Fixed | Unit `QuickAddObligationTests` |
| Quick Add and Full Editor | Swipe down with something typed | Closed, typing lost | Stays open | Lost draft | Swipe is off while there is something to lose; Cancel still works | Fixed | Review |
| Daily Tally, Scan Receipt | Tap | Import tab | Camera or photos, here | Tab switch out of the review | Captured in place | Fixed | Review |
| Tally Voice, Catch-Up | Continue in the editor | Sheet closed and reopened | Same sheet | Dismiss and reopen animation | Same sheet | Fixed | Review |
| Bill, payment history | Tap a payment | Nothing | That transaction | Dead row | Opens Transaction Details | Fixed | UI |
| Transaction Details, bill payment | Find its bill | Not shown | That bill or subscription | Missing destination | "Bill" or "Subscription" row | Fixed | UI |
| Subscriptions | Find a paused one | Gone from the list | Paused and cancelled section | Missing destination | Listed, with Resume in its details | Fixed | Review |
| Subscriptions | Add one | No button | New subscription | Missing action | Add row and toolbar button | Fixed | Review |
| Bills, delete | A delete that fails | Looked as if it worked | Says it failed | Swallowed error | The error is shown | Fixed | Review |

## Current map

| From | Action | Opens |
|---|---|---|
| Home | Month selector | Changes the month in place |
| Home | Today: rings, confidence | The day's review; Tally Confidence |
| Home | Daily allowance | Allowance details |
| Home | Quick Actions: Add, Receipt, Screenshot, Speak | Quick Add; camera or photos; screenshot capture; Tally Voice |
| Home | Bills card, a bill | Recurring Bills; that bill |
| Home | Recent Transactions, a row / All | That transaction / Transactions tab |
| Home | Budget Progress | Budgets |
| Home | Tracked Net Worth | Net Worth |
| Home | Money Owed to Me | Splits; Lent & Borrowed |
| Net Worth | Cash, Bank accounts, Credit cards | Monthly check-in, where those balances come from |
| Net Worth | Investments | Investments |
| Net Worth | Loans | Loans & Debts |
| Net Worth | Owed to you, Borrowed from people | Lent & Borrowed |
| Transaction Details | Bill or Subscription | That bill or subscription |
| Transaction Details | Convert to Bill, Convert to Subscription, Link | A form in a sheet, back to the same transaction |
| Subscriptions | A subscription | Its details, payments and management |

## Kept on purpose

- **"Import a statement" in Today's suggestions switches to the Import tab.** The import continues there over several
  steps, so the tab is its home.
- **"All" on Recent Transactions switches to the Transactions tab** rather than pushing a second copy of the list.
- **A bill reminder opens its bill.** The notification carries the bill's id only, never a name or amount, and the bill
  opens once TallySeam is unlocked and nothing else is on screen.
- There are no URL-scheme deep links and no Home Screen quick actions.
