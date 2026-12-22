# Known limitations in 2.2.2

None loses data. Where the person could be surprised, the app says so.

## Bills and loans

- **Partial payments are not tracked.** Paying less than expected asks first, names the remainder and the next due date, and
  then finishes the period. To keep a period open, cancel and record a regular expense.
- **A loan without a payment reminder** still moves from the 29th, 30th or 31st to the 28th after February. With its reminder
  on, it keeps its day.
- **A bill saved by an earlier version on a month's last day** (for example February 28) stays on the last day. Edit its due
  date to choose another day.
- **Deleting a payment** puts the due date back only when that payment had moved it and nothing changed since.
- A tapped reminder opens its bill only when no other screen is open over TallySeam; otherwise the app just opens.

## Budgets and money

- **A new budget limit also applies to earlier months**, so carry-over (off by default) can change. The editor says so.
- Net worth uses cash and bank balances from the latest check-in. Blank balances are saved as 0, after saying so.
- Daily Tally shows what was recorded, so money lent appears there as spent; reports don't count it.
- Finish Later does not keep "Counts in" another month. Set it again when finishing.

## App

- **With the app lock on, leaving TallySeam clears an entry that isn't saved.** The setting says so. Finish Later keeps it.
- Closing TallySeam in the middle of an entry loses that entry.
- After a flight, days follow the new time zone once TallySeam has been closed and opened again. Stored times are right.
- Currency, appearance, app lock and reminder settings are not in a backup.
- iPhone only, portrait. Widgets and the Apple Watch app are written but not included.

## Size

- Tests time the work behind each screen up to 50,000 transactions. At that size Home and Catch-Up need two to three seconds
  of work after a save, and search recalculates on each key. At 1,000 transactions both are well under a second.
- Matching a statement with hundreds of lines pauses the screen for about a second. A very large restore does too.

At the largest text sizes, charts keep their height, so their labels are crowded; the table under each chart has the values.
