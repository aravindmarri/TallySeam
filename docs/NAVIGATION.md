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

Home, from the top (2.3): Month or Year and the period; income, expenses, net cash flow, spent of income; Quick Actions; Today; daily allowance;
bills; recent transactions; budgets; spending breakdown; cash flow; Tracked Net Worth; Money Owed to Me. Someone new sees
Today and the account setup higher up, as before.

| From | Action | Opens |
|---|---|---|
| Home | Month, Year | Changes between a month and a year in place, and stays that way |
| Home | Arrows beside the period / This Month, This Year | The month or year before or after / back to the current one, in place |
| Home | Today: rings, confidence | The day's review; Tally Confidence |
| Home | Daily allowance | Allowance details |
| Home | Eye on Income, eye on Tracked Net Worth | Hides or shows those amounts in place |
| Home | Quick Actions: Add, Receipt, Screenshot, Speak | Quick Add; camera or photos; screenshot capture; Tally Voice |
| Home | Bills card, a bill | Recurring Bills; that bill |
| Home | Recent Transactions, a row / All | That transaction / Transactions tab |
| Home | Budget Progress | Budgets |
| Home | Tracked Net Worth: figures / Show breakdown / Monthly check-in | Net Worth / opens in place / the check-in |
| Home | Money Owed to Me | Splits; Lent & Borrowed |
| Net Worth | Cash, Bank accounts, Credit cards | Monthly check-in, where those balances come from |
| Net Worth | Investments | Investments |
| Net Worth | Loans | Loans & Debts |
| Net Worth | Owed to you, Borrowed from people | Lent & Borrowed |
| Net Worth | Monthly Check-Ins, a month | That check-in, to correct it or delete it |
| Investments | Update Price on a holding | The price form in a sheet, back to the list |
| Loans & Debts | More > Check Records | Check Records |
| Check Records | A finding, then its record | What was found; the loan, the debt or the transaction |
| A loan, one of its payments | Payment Breakdown | The breakdown and the kind of payment, in a sheet |
| Transaction Details | Bill or Subscription | That bill or subscription |
| Transaction Details | Convert to Bill, Convert to Subscription, Link | A form in a sheet, back to the same transaction |
| Subscriptions | A subscription | Its details, payments and management |
| Import | Saved Statements > Learned Names | Learned Names, once there is one |
| Financial Inbox | Add > Add with Siri or Shortcuts / Add from Apple Watch / Share from Photos or Files | Siri & Shortcuts / the Apple Watch settings / how to share, in a sheet |
| Financial Inbox | Sort and select > Suggest Set-Aside Duplicates Again | Asks, then lists the pairs again in place |
| Financial Inbox, a shared file | Review Shared Files | Shared with TallySeam |
| Shared with TallySeam | Review on a file | Receipt review, the screenshot list, the statement preview or the CSV import |
| Settings | Tally Tap; Siri & Shortcuts | Under Capture |
| Settings | Week Starts On | Chosen in place, under Preferences |
| Settings | Widgets; Smart Check-Ins; Apple Watch | Their own screens |

## From outside TallySeam (2.3)

Each of these waits for the app lock and for anything already open. A request older than five minutes is dropped.

| From | Action | Opens |
|---|---|---|
| Home or Lock Screen | Daily Allowance widget / Tally Rings widget | Daily Allowance / Tally Rings, in a sheet |
| Control Center, Lock Screen or Action button (iOS 18) | Add Expense, Add Income | Quick Add with that type |
| the same | Scan Receipt | The Import tab with the camera |
| the same | Review Today / Financial Inbox / Daily Allowance | The day's review / Financial Inbox / Daily Allowance |
| Siri, Spotlight, Shortcuts | The same six, and Tally Rings | The same screens |
| Siri or Shortcuts | Add an Entry, Prepare an Entry | The Tally Voice review, filled in |
| Another app's share sheet | TallySeam | The share screen there. TallySeam then shows Shared with TallySeam once when it is opened |
| Apple Watch | Expense, Income | Nothing on the iPhone by itself: the payment waits in the Financial Inbox |
| A watch face | A complication | The watch app |
| A bill reminder | Tap | That bill |
| The daily reminder | Tap | The day's review, or what it was about: a monthly or weekly review, the Financial Inbox, Catch-Up or a changed day |

## Kept on purpose

- **"Import a statement" in Today's suggestions switches to the Import tab.** The import continues there over several
  steps, so the tab is its home.
- **"All" on Recent Transactions switches to the Transactions tab** rather than pushing a second copy of the list.
- **A bill reminder opens its bill.** The notification carries the bill's id only, never a name or amount, and the bill
  opens once TallySeam is unlocked and nothing else is on screen.
- **A widget has a private address** (`tallyseam-widget://open/allowance` or `…/rings`). iOS hands it to TallySeam itself. The
  scheme isn't registered, so another app or a website can't use it, and TallySeam accepts only these two.
- There are no other deep links and no Home Screen quick actions.
