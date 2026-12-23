# Device checklist for the release

Run on a real iPhone with the exact TestFlight build that will be submitted. **No row has been run yet.** The full list is
[DEVICE_ACCEPTANCE_TESTS.md](../DEVICE_ACCEPTANCE_TESTS.md); these are the ones the release depends on. Use made-up data.

Before starting: export an encrypted backup from the version on the phone and keep it off the phone.

| # | Test | What must happen | Result |
|---|---|---|---|
| 1 | Update the phone from the version it has now (DEV-UPG-03, DEV-UPG-04) | Every transaction, bill, loan and balance is as before | |
| 2 | Export a backup, delete the app, install, restore (DEV-BAK tests, DEV-REL-01) | The same totals. Home, Net Worth and Loans match what you wrote down | |
| 3 | Airplane Mode for the whole session (DEV-OFF-01) | Everything works | |
| 4 | Quick Add: expense, income, transfer; close and open the app | Each is there once | |
| 5 | A bill on the 30th or 31st, a bill paid in part, a deleted payment (DEV-REL-02 to 04) | See the rows in section 25 | |
| 6 | A bill reminder arrives; tap it (DEV-REL-05) | The bill opens, after Face ID when the lock is on | |
| 7 | App lock: Face ID, a failed Face ID, passcode; the app switcher (section 9) | Nothing is visible while locked | |
| 8 | Camera receipt; then refuse the camera in iPhone Settings and try again (DEV-REL-06) | A receipt to review; then a message with Open Settings | |
| 9 | Tally Voice in Airplane Mode | The words become an entry to review | |
| 10 | Largest text size and VoiceOver on Home, Transactions, Quick Add, Net Worth (DEV-ACC-23, DEV-REL-07) | Amounts are whole and read correctly | |
| 11 | Dark Mode, Reduce Motion | Readable; no large movement | |
| 12 | Start the app from closed ten times | Opens each time; note the slowest | |
| 13 | A PDF statement and a CSV export of made-up data | Lines are read, matches are suggested, a result is shown | |
| 14 | The oldest supported iOS 17 iPhone you can borrow, and the smallest screen (section 17) | Rows 2 to 5 again | |
| 15 | From 2.3: each widget, a Control Center button, sharing a receipt, "Add an entry" with Siri, and an expense from Apple Watch (section 28) | Each opens or prepares what it says, after the app lock. Nothing is recorded without you, and nothing is there twice | |

## What was covered on the simulator

An iPhone 6.9-inch and a 6.3-inch screen for the store screens and journeys, and a 6.3-inch and a small screen for the full
walk through the app in light, dark and the largest text size. A simulator proves nothing about Face ID, the camera, real
notifications, speech, speed or battery.
