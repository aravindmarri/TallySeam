# Release decision

Decided on 24 December 2026 for 2.4 (`v2.4`, `72acd944813e70b56560bc9b419a7dceb4be94f0`) and for 2.4.1, which replaces it. Findings are in
[PRODUCTION_AUDIT.md](PRODUCTION_AUDIT.md).

| | 2.4 (10008.3) | 2.4.1 |
|---|---|---|
| Internal TestFlight | **NO-GO:** replaced | **GO** once its TestFlight run has passed and the maintainer has approved it |
| External TestFlight | **NO-GO** | **NO-GO** until the device rows below pass |
| App Review | **NO-GO** | **NO-GO** until everything below is met and the maintainer decides |
| Public release | **NO-GO** | **NO-GO** until Apple has approved it and the maintainer decides |

- **2.4 must not be released.** A return on a card statement is read as a purchase (RA-05).
- **2.4.1:** Xcode compiled the final code, every unit test passed and the device archive was made ([run 51645976857](https://github.com/aravindmarri/tallyseam/actions/runs/51645976857)). No critical or high
  finding in the app's code is open.

## What turns 2.4.1 into a GO

1. **Mac:** the merge checks and the TestFlight run pass on the exact commit, with the signatures of all five parts.
2. **Device:** the rows of [DEVICE_RELEASE_CHECKLIST.md](DEVICE_RELEASE_CHECKLIST.md) that decide pass on that TestFlight build. A failed
   update or restore is a NO-GO.
3. **Store:** the website is published and the App Store Connect answers are entered: [APP_STORE_FINAL_CHECKLIST.md](APP_STORE_FINAL_CHECKLIST.md).

External TestFlight needs 1 and 2, and the published privacy policy. App Review needs all three.

## Each area

Statuses are for 2.4.1. PASS says only what its evidence shows. Nothing here ran on a device.

| Area | Status | Evidence | Remaining action |
|---|---|---|---|
| Financial accuracy | PASS | The twelve rules, the 31-transaction ledger and one month with all the corrections, in Xcode on the final code ([run 51645976857](https://github.com/aravindmarri/tallyseam/actions/runs/51645976857)): [FINANCIAL_RECONCILIATION.md](FINANCIAL_RECONCILIATION.md) | |
| Data integrity | PASS | Edit, delete, restore and import tests, in the same run | |
| Backup and restore | PASS | Round trip, wrong password, damaged file, second restore, in the same run | Row 3 on a device |
| Migration | PASS | Older databases open with their records, in the same run: [MIGRATION_VERIFICATION.md](MIGRATION_VERIFICATION.md) | Row 1 on a device |
| Privacy | PASS | No networking code; the policy in `site/` covers every part of the app: [PRIVACY_AUDIT.md](PRIVACY_AUDIT.md) | Publish the website |
| Authentication | NOT TESTED | Face ID and the passcode need an iPhone. The lock's rules are covered by unit tests | Row 4 |
| User experience | PASS | Screen tests and pictures on the simulator, listed with their failures in [PRODUCTION_AUDIT.md](PRODUCTION_AUDIT.md) | The device checklist |
| Accessibility | BLOCKED | Largest text was seen on the simulator. Nobody used VoiceOver: [ACCESSIBILITY_AUDIT.md](ACCESSIBILITY_AUDIT.md) | Row 12 |
| Performance | PASS | A statement of 1,000 lines against 50,000 transactions no longer stops the screen; it takes about 10 seconds with progress and Cancel: [PERFORMANCE_REPORT.md](PERFORMANCE_REPORT.md) | Speed on an iPhone isn't measured |
| Apple Intelligence | NOT TESTED | The fallback and the choices are tested. The model itself has never answered in a test | Row 9 |
| Statement importing | PASS | PDF text, CSV, duplicate, return and balance tests, in the same run | Row 7, then your own bank's layout |
| Notifications | NOT TESTED | Planning is unit tested. Delivery was never confirmed | Row 5 |
| Family Sharing | NOT TESTED | Sealing, opening and wrong passphrase pass in Xcode. Opening one's own file from Files was never confirmed | Row 8 |
| Widgets | PASS | 8 of 8 widget screen tests on the simulator: real widgets on the Home Screen, hidden amounts, app lock, links, Control Center ([run 51521637732](https://github.com/aravindmarri/tallyseam/actions/runs/51521637732)) | Row 10 on a device |
| Apple Watch | NOT TESTED | Every screen was seen on 40 and 49 mm simulators ([run 51643607051](https://github.com/aravindmarri/tallyseam/actions/runs/51643607051)), and delivery is unit tested. No real watch | Row 11 |
| App Store compliance | BLOCKED | Screenshots, texts and declarations in the repository are ready. App Store Connect was not looked at | [APP_STORE_FINAL_CHECKLIST.md](APP_STORE_FINAL_CHECKLIST.md) |
| TestFlight | BLOCKED | 2.4 (10008.3) was uploaded and is replaced. 2.4.1 needs the run of its tag | The maintainer's approval |
| Physical device testing | NOT TESTED | No row has been reported | The device checklist |

Leaving known limits as they are is a choice: [KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md).
