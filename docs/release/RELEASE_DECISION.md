# Release decision

Decided on 24 December 2026 for 2.4 (`v2.4`, `72acd944813e70b56560bc9b419a7dceb4be94f0`) and its corrections, 2.4.1. Findings are in
[PRODUCTION_AUDIT.md](PRODUCTION_AUDIT.md).

| | 2.4 as tagged | 2.4.1 with the corrections |
|---|---|---|
| Internal TestFlight | **CONDITIONAL GO** | **CONDITIONAL GO** |
| External TestFlight | **NO-GO** | **NO-GO** until the conditions below are met |
| App Store submission | **NO-GO** | **NO-GO** until the conditions below are met |
| Public release | **NO-GO** | **NO-GO** until the conditions below are met |

- **Internal, 2.4:** its TestFlight run passed every test and both verification scripts, and build 10008.3 is uploaded. Export an encrypted backup before updating. A
  return on a card statement can be read as a purchase (RA-05), so look at each line before adding it.
- **Internal, 2.4.1:** Xcode compiled it, every unit test passed and the device archive was made. It still needs a merge, a tag and the maintainer's approval.
- **2.4 should not go to App Review.** It has RA-05, and the corrections change the app, so a build of 2.4 no longer stands for the
  corrected version.

## What turns 2.4.1 into a GO

1. **Mac:** iOS Build passes on the exact commit, with the device archive. The screen tests and new pictures have been looked at.
2. **Device:** the deciding rows of [DEVICE_RELEASE_CHECKLIST.md](DEVICE_RELEASE_CHECKLIST.md) pass on that TestFlight build. A failed
   update or restore is a NO-GO.
3. **Store:** the website is published, the screenshots are from 2.4.1 with a set for Apple Watch, and the App Store Connect answers are
   entered: [APP_STORE_FINAL_CHECKLIST.md](APP_STORE_FINAL_CHECKLIST.md).
4. **Repository:** the merge checks of `main` are required again. Done on 24 December.

External TestFlight needs 1 and 2, and the published privacy policy. App Review and the public release need all four.

## Each area

Statuses are for the corrected code, 2.4.1. PASS says only what its evidence shows. Nothing here ran on a device.

| Area | Status | Evidence | Remaining action |
|---|---|---|---|
| Financial accuracy | PASS | The twelve rules and the 31-transaction ledger, in Xcode with the corrections ([run 51518549959](https://github.com/aravindmarri/tallyseam/actions/runs/51518549959)): [FINANCIAL_RECONCILIATION.md](FINANCIAL_RECONCILIATION.md) | |
| Data integrity | PASS | Edit, delete, restore and import tests, in the same run | |
| Backup and restore | PASS | Round trip, wrong password, damaged file, second restore, in the same run | Rows 1 and 2 on a device |
| Migration | PASS | Older databases open with their records, in the same run: [MIGRATION_VERIFICATION.md](MIGRATION_VERIFICATION.md) | Row 1 on a device |
| Privacy | FAIL | The app holds: [PRIVACY_AUDIT.md](PRIVACY_AUDIT.md). The published privacy policy is older than the app | Publish the website |
| Authentication | NOT TESTED | Face ID and the passcode need an iPhone. The lock's rules are covered by unit tests | Row 7 |
| User experience | BLOCKED | Eight of nine journeys passed on 2.4.1; the ninth failed in the test. Six of the seven tests of the new setup passed; the seventh typed into the wrong place. 32 screens were seen in two text sizes. Restore and the last layout corrections were not | A last `ui-audit.yml` run; the device checklist |
| Accessibility | BLOCKED | The largest-text corrections for amounts were seen on two iPhone sizes, a few others were not. Nobody used VoiceOver: [ACCESSIBILITY_AUDIT.md](ACCESSIBILITY_AUDIT.md) | Row 10 |
| Performance | FAIL | Good up to 1,000 transactions. A large statement stops the screen for seconds from 10,000 on: [PERFORMANCE_REPORT.md](PERFORMANCE_REPORT.md) | Accept as a known limit, or a later version |
| Apple Intelligence | NOT TESTED | The fallback and the choices are unit tested. The model itself has never answered in a test | DEV-SET-09 |
| Statement importing | PASS | PDF text, CSV, duplicate and balance tests, in the same run. A shared statement, a CSV file, a protected and a damaged PDF on the simulator ([run 51521637732](https://github.com/aravindmarri/tallyseam/actions/runs/51521637732)) | Row 13 with real layouts |
| Notifications | NOT TESTED | Planning is unit tested. In the one simulator test a reminder did not arrive: its time had passed before permission was given, so it proves nothing either way | Row 6 |
| Family Sharing | NOT TESTED | Sealing, opening and wrong passphrase pass in Xcode. Opening one's own file from Files was never confirmed | Row 16 |
| Widgets | PASS | 8 of 8 widget screen tests on the simulator: real widgets on the Home Screen, hidden amounts, app lock, links, Control Center ([run 51521637732](https://github.com/aravindmarri/tallyseam/actions/runs/51521637732)) | Row 15 on a device |
| Apple Watch | NOT TESTED | Its screens were seen on 40 and 49 mm simulators, and delivery is unit tested. No real watch | Row 15 |
| App Store compliance | FAIL | Old screenshots, none for Apple Watch, website not published. App Store Connect was not looked at | [APP_STORE_FINAL_CHECKLIST.md](APP_STORE_FINAL_CHECKLIST.md) |
| TestFlight | PASS | 2.4 (10008.3) was signed, checked and uploaded on 24 December ([run 51505348863](https://github.com/aravindmarri/tallyseam/actions/runs/51505348863)). It does **not** have the corrections; 2.4.1 was not uploaded | Merge and tag 2.4.1 |
| Physical device testing | NOT TESTED | No row has been reported | The device checklist |

Leaving known limits as they are is a choice: [KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md).
