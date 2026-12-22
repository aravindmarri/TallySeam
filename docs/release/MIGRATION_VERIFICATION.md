# Migration verification

2.2.1 uses schema 14.0.0, the same as 2.2. Updating from 2.2 changes nothing in the database. Every step before it only adds
tables or one optional field, and SwiftData does it when the app opens.

| Schema | Released in | Added | Test that writes it on disk and opens it in the current version |
|---|---|---|---|
| 1.0.0 | builds before 1.0 | first models | `SchemaV2MigrationTests` |
| 2.0.0 | builds before 1.0 | `countedMonth`, accounts | `SchemaV3MigrationTests` |
| 3.0.0 | builds before 1.0 | statements | `SchemaV4MigrationTests` |
| 4.0.0 | not released | running balance | `PhaseDBackupTests` |
| 5.0.0 | 1.0, 1.1 | | `PhaseDBackupTests`, `UpdateSafetyTests` |
| 6.0.0 | 1.2 | splits | `PhaseDBackupTests`, `UpdateSafetyTests` |
| 7.0.0 | 1.3 to 1.6 | subscriptions | `TallyDailyIntegrationTests`, `TallyCatchUpIntegrationTests` |
| 8.0.0 to 10.0.0 | not released | daily reviews, drafts, achievements | `FinancialInboxIntegrationTests`, `TallyAchievementHistoryTests`, `TallyDailyAllowanceTests` |
| 11.0.0 | 2.0 | goals, rates, money sent, reserves | `LiabilityIntegrationTests` |
| 12.0.0 | 2.1 | loans, debts, purposes | **new:** `ReleaseMigrationTests.testAVersion12StoreOpensWithLoansAndDebts` |
| 13.0.0 | not released | draft purposes | **new:** `ReleaseMigrationTests.testAVersion13StoreOpensWithLoansDebtsAndDrafts` |
| 14.0.0 | 2.2, 2.2.1 | bill terms | `UpdateSafetyTests` (reopen) |

The two new tests compare every transaction, the loan with its payment and balance, the debt with its repayment, the bill and
the drafts, then pay the old bill. Another shows that opening again changes nothing.

## Also checked

- No model that shipped was changed in place: compared across every release tag.
- A database that can't be opened is reported and left byte for byte as it was
  (`testADamagedStoreIsLeftExactlyAsItWas`). No code deletes or recreates it.
- 2.2.1 keeps a bill's day of the month in an existing field that monthly and yearly bills did not use. 2.2 ignores it, and
  backups carry it. An older bill without it behaves as before.

## Not proven here

- The stores are written by the tests from the app's own older models. No file from a released build was available.
- Updating on a real iPhone: DEV-UPG-01 to DEV-UPG-04 in [DEVICE_ACCEPTANCE_TESTS.md](../DEVICE_ACCEPTANCE_TESTS.md). **Export a
  backup before the first update test.**
