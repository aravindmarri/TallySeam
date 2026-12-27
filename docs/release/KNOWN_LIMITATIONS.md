# Known limitations in 2.4.1

None loses data. Where the person could be surprised, the app says so.

## Bills and loans

- **Partial payments are not tracked.** Paying less than expected asks first, names the remainder and the next due date, and
  then finishes the period. To keep a period open, cancel and record a regular expense.
- **A loan without a payment reminder** still moves from the 29th, 30th or 31st to the 28th after February. With its reminder
  on, it keeps its day.
- **A bill saved by an earlier version on a month's last day** (for example February 28) stays on the last day. Edit its due
  date to choose another day.
- **Deleting a payment** puts the due date back only when that payment had moved it and nothing changed since.
- **A bill overdue since before this month** is owed in the forecast and listed in Daily Allowance, but not taken off the day's share
  until it is paid: most such bills were paid and not marked.
- A tapped reminder opens its bill only when no other screen is open over TallySeam; otherwise the app just opens.

## Budgets and money

- **A new budget limit also applies to earlier months**, so carry-over (off by default) can change. The editor says so.
- Net worth uses cash and bank balances from the latest check-in. Blank balances are saved as 0, after saying so.
- Daily Tally shows what was recorded, so money lent appears there as spent; reports don't count it.
- Finish Later does not keep "Counts in" another month. Set it again when finishing.
- What someone owes you in another currency is shown, but Settle Up records only your main currency.
- Subscriptions lists only your main currency, and says so. Bills lists them all.
- A CSV date without separators is read only as year, month, day (20240131). Other orders would be a guess, so they are shown as not read.
- There is no yearly budget. Home's year adds up the monthly limits.
- A holding's price is what was typed last, with its date. TallySeam never looks prices up.
- Check Records compares records with each other. It can't know whether a balance matches the lender's, and it corrects nothing
  itself.

## App

- **With the app lock on, leaving TallySeam clears an entry that isn't saved.** The setting says so. Finish Later keeps it.
- A new installation starts with the currency of the iPhone's region when it is one of the seven TallySeam offers for this, else with US dollars.
  Settings changes it. An update never changes it.
- Two cash accounts that a person made are never joined by a restore, even with the same name.
- Closing TallySeam in the middle of an entry loses that entry.
- After a flight, days follow the new time zone once TallySeam has been closed and opened again. Stored times are right.
- Currency, appearance, the first day of the week, Month or Year on Home, app lock, hidden amounts, reminder, Smart Check-Ins,
  widget and Apple Watch settings are not in a backup. Your name, goals and statement reminders aren't either.
- The daily reminder is planned for a week at a time. Without opening TallySeam for a week, it stops.
- A reminder can't know what happened after TallySeam was last open, so its words stay general.
- iPhone only, portrait. The Apple Watch app needs the iPhone app.

## Widgets, Apple Watch, sharing and Siri

- **Nothing here has been tried on a physical iPhone or Apple Watch.** What only a device can show is in section 28 of
  [DEVICE_ACCEPTANCE_TESTS.md](../DEVICE_ACCEPTANCE_TESTS.md).
- Widgets and the watch know what TallySeam last told them. They move on by themselves for two days after TallySeam was last
  open, then ask to open it. iOS decides when a widget is drawn again, so an old picture can stay for a moment after a stricter choice.
- Widgets and the watch hide amounts while Hide Income, Hide Net Worth or the background choice is on, even with Show
  Amounts chosen for them. With the app lock on they never show an amount. A watch that is out of reach learns of it when it is back.
- Control Center buttons need iOS 18. On iOS 17 the shortcuts do the same.
- A share extension can't open its app. After sharing, the person opens TallySeam.
- Shared files are images, PDF, CSV and text. Excel, OFX and ZIP files aren't offered. A file that isn't reviewed is deleted after
  7 days.
- Siri takes two steps, because a phrase can't hold free text. Siri's own speech recognition belongs to Apple and may use the
  internet.
- An entry said to Siri is forgotten when TallySeam isn't unlocked within five minutes.
- A payment noted on the watch reaches the inbox only when TallySeam is opened and unlocked on the iPhone. It waits up to 7 days on
  the watch and then up to 30 days on the iPhone.
- The watch notes an amount, expense or income, and a few words. Category and account are added on the iPhone.

## Size

- Tests time the work behind each screen up to 50,000 transactions: [PERFORMANCE_REPORT.md](PERFORMANCE_REPORT.md). Up to 1,000, everything is quick.
- **From about 10,000 transactions** Home needs nearly a second after a save, at 50,000 about 4 seconds. Matching a long statement runs
  in the background with progress; saving its lines at the end still holds the screen for a moment.
- A very large restore stops the screen for a few seconds too.

At the largest text sizes charts show fewer labels; the table under each chart has every value.
