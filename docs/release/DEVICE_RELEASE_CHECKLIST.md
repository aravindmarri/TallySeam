# Device checklist for the release

Run on a real iPhone with the exact TestFlight build that will be submitted. **No row has been reported yet**, for any version. The full list is
[DEVICE_ACCEPTANCE_TESTS.md](../DEVICE_ACCEPTANCE_TESTS.md); these are the ones the release depends on. Use made-up data.

Rows 1, 2, 4, 6, 7, 13, 16 and 17 decide: if one fails, don't release.

Before starting: export an encrypted backup from the version on the phone and keep it off the phone.

| # | Test | What must happen | Result |
|---|---|---|---|
| 1 | Update the phone from the version it has now (DEV-UPG-04, DEV-UPG-06) | Every transaction, bill, loan and balance is as before | |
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
| 16 | Share a photo to TallySeam. Then make a family snapshot, save it in Files and open it from there (DEV-FAM-20) | The photo waits in the inbox. The snapshot opens with its passphrase, with your month and dates | |
| 17 | Hide income, then leave and return ten times quickly; lock and unlock (DEV-PRV-10 to DEV-PRV-14) | No amount can be seen for a moment | |
| 18 | Getting Started: skip it, then go through it from Settings (DEV-SET-01 to DEV-SET-07) | Skipping saves nothing. Records and the budget aren't doubled | |
| 19 | A statement reminder, and the next statement for the same account (DEV-STM-10 to DEV-STM-13) | It arrives once, names no bank and no amount, and stops after the import | |
| 20 | Delete All Data, on an iPhone with made-up data only (DEV-DEL-10) | Nothing is left in the app, widgets or watch | |

## What was covered on the simulator

For 2.4.1 (commit `c38e32f`): first launch, Home, Quick Add, the full editor, every area reached from Settings, Reports and Import, backup export and
Delete All Data, in light and at the largest text on one iPhone 17 Pro, and the Apple Watch app on 40 and 49 mm. For 2.4 (commit `79539ed`): Home, Net Worth, Quick
Add and achievements in dark. Not the smallest and the largest iPhone, and not a filled statement review. A simulator proves nothing about Face ID, the camera, real
notifications, speech, speed or battery.
