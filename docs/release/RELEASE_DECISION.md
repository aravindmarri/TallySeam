# Release decision

**CONDITIONAL GO for 2.2.2. NO-GO for 2.2.**

2.2 (tag `v2.2`, `39908e98f4a6f529a1bf492cfb79a5b242e9263e`) must not go to App Review. An ordinary edit to lent or borrowed
money makes every later backup impossible to restore, while the app says the backup was saved (PER-01).

2.2.2 corrects it, and every other P0 and P1 found in the app. The one P1 left is publishing the website's privacy policy,
which only the maintainer can do.

| Condition | State |
|---|---|
| No open P0 | Met |
| No open P1 in the app | Met |
| No unexplained money difference | Met: [FINANCIAL_RECONCILIATION.md](FINANCIAL_RECONCILIATION.md) |
| No known path to losing data | Met in tests: [PRODUCTION_AUDIT.md](PRODUCTION_AUDIT.md) |
| Updates and backups reconcile | Met in tests: [MIGRATION_VERIFICATION.md](MIGRATION_VERIFICATION.md) |
| Tests and device build pass on the exact commit | The TestFlight run of tag `v2.2.2`, which tests before it signs |
| Key journeys on a real iPhone | **Open:** [DEVICE_RELEASE_CHECKLIST.md](DEVICE_RELEASE_CHECKLIST.md) |
| Store listing ready | Text and images done; **App Store Connect and the website are open:** [APP_STORE_FINAL_CHECKLIST.md](APP_STORE_FINAL_CHECKLIST.md) |

## What turns this into a GO

1. Merge the corrections and tag 2.2.2. The build for App Review must come from that tag.
2. Rows 1 to 10 of the device checklist pass on that TestFlight build. Rows 1 and 2 decide: a failed update or restore is a
   NO-GO.
3. The privacy policy is live and the App Store Connect answers are entered.

Passing automated tests alone is not a GO: none of them ran on an iPhone.

Leaving known limits as they are is a choice: [KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md).
