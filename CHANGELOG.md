# Changelog

All notable changes to TallySeam are documented in this file.

The format is based on [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/),
and this project follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Releases up to 1.5 were tagged with two-part numbers, so 1.5 means 1.5.0.

Each version below is built from the git history between release tags. Only changes that users
of the app, or contributors, would notice are listed.

## [Unreleased]

Open-source project files and repository security. No change to the app.

### Added

- Apache License 2.0 for the source code. The TallySeam name, the app icon, the AM logo, the
  official bundle ID and any official App Store listing are not licensed under Apache-2.0.
  Builds distributed other than by contributing back must use their own name, icon and bundle ID.
  The NOTICE file lists the reserved files.
- Contribution guide. Contributions are accepted under the Developer Certificate of Origin 1.1,
  using a sign-off on each commit (`git commit -s`). The DCO text is in the DCO file. There is no
  CLA.
- Code of conduct (Contributor Covenant 2.1).
- Security policy. Vulnerabilities are reported privately through GitHub private vulnerability
  reporting on the repository's Security tab.
- Governance and support documents that describe how the project is run and where to ask for help.
- Issue templates and a pull request template.
- CODEOWNERS file.
- Dependabot configuration that keeps the GitHub Actions used by CI up to date.
- This changelog.

### Security

- CI hardening: every GitHub Action is pinned to a full commit SHA, workflows run with read-only
  permissions by default, checkouts don't keep credentials, and XcodeGen is installed from a
  pinned, checksum-verified release. Builds use a fixed macOS runner version (`macos-26`) and a
  pinned Xcode version.
- The unsigned IPA is archived only after the tests pass, and is published only for runs on the
  repository's branches, never for pull requests. It comes with a SHA-256 checksum, the source
  commit, and (for builds from `main`) a signed build provenance attestation.
- New checks on pull requests: DCO sign-off, dependency review, and a workflow policy check
  (`tools/check_workflows.py`) that blocks unpinned actions, `pull_request_target`, untrusted
  text in scripts, and secrets in pull request workflows.
- CodeQL analysis of the Swift code and the workflows, and OpenSSF Scorecard.
- Rulesets for `main` and release tags, kept in `.github/rulesets`, and a maintainer guide.

## [1.5] - 2026-12-01

### Added

- Bill reminders: optional local notifications before recurring bills are due, set up in
  Settings > Reminders.
  - Off by default. Notification permission is asked only when you turn reminders on.
  - Choose when to be reminded (on the due date, 1, 2 or 3 days before, or a week before) and at
    what time of day.
  - By default a reminder says only that a bill is due, with no bill name or amount, so nothing
    private shows on the Lock Screen. Bills due on the same day share one reminder.
  - Reminders are scheduled on the iPhone and are updated when a bill is paid, edited, paused or
    deleted. Nothing is sent anywhere.
  - If notifications are turned off for TallySeam in iOS Settings, the app explains how to turn
    them on.

## [1.4] - 2026-11-28

### Added

- Getting started guide on first launch, in two steps: a welcome screen and "How do you usually
  pay?", where you can pick Cash, Debit Card, Credit Card or Apple Pay as payment methods. No bank
  names, card numbers or balances are asked for. Picking a payment method is optional. You can
  skip the guide or go straight to adding your first expense.
- Settings > Getting Started opens the guide again. Repeating it does not create duplicate payment
  methods.
- People who already have data in the app do not see the guide after updating.

## [1.3] - 2026-11-26

The v1.3 tag also includes the local diagnostics work that was committed after the version
number was raised to 1.3.

### Added

- Subscription types: Gym & Fitness, Streaming, Car, Phone & Internet, Software & Apps, and
  News & Memberships, as groups inside the Subscriptions category. You can add your own types.
- Subscriptions page (Settings > Subscriptions) grouped by type, with monthly and yearly totals.
- Subscription type picker on transactions and recurring bills, with type suggestions based on
  the merchant or bill name.
- Encrypted backups include subscription types and their links.
- Developer Diagnostics (Settings > Developer Diagnostics): optional, local-only logs, crash
  reports from iOS (MetricKit) and performance times.
  - Off by default, also after an update. Turning it off stops collection at once.
  - Logging levels: Errors only, Standard and Verbose. Standard records only things worth
    investigating, such as failures, slow operations and memory warnings.
  - Events come from a fixed catalog and never include financial data, free text or record ids.
    Records are kept for 7 days, stored apart from financial data, and left out of device backups
    and TallySeam backups.
  - A diagnostic report leaves the iPhone only when you export it. The export shows a preview and
    asks for confirmation first.
  - If the database cannot be opened, the error screen offers the same export when reports exist.

### Changed

- Existing data is upgraded automatically to the new database schema (version 7).

## [1.2] - 2026-11-21

### Added

- Splits: record the people you share costs with, and each person's share of an expense.
- Split editor on transactions, and screens for people and settling up (Settings > Splits).
- Settle-up records: "They paid me", "I paid them" and "I owe them". A payment can be linked to
  the transaction that moved the money.
- A Splits card on Home that shows what you are owed and what you owe.
- Encrypted backups include people, split shares and settle-up records.

### Changed

- Home, reports and budgets count only your own share of a split expense. A repayment you receive
  for a split is not counted as income.
- Existing data is upgraded automatically to the new database schema (version 6).

## [1.1] - 2026-11-21

### Fixed

- Statement import reads amounts written as `- $12.34` as negative.
- Statement import finds amounts printed on the line below a wrapped description.
- Statement import uses running balances to tell money in from money out on bank statements.
- Statement import skips section headings and page headers instead of reading them as
  transactions.

## [1.0] - 2026-11-21

First tagged release. TallySeam works fully offline on iOS 17 and later, with no accounts, no
servers and no third-party packages.

### Added

- Five tabs: Home, Transactions, Import, Reports and Settings.
- Transactions: add, edit, delete (with confirmation) and duplicate income, expenses and
  transfers. Search and filter by type, category, payment method and date range.
- Categories and payment methods you can manage. A category in use must be reassigned before it
  is deleted. A payment method with history can be deactivated but not deleted.
- Double-counting protection: transfers record the destination account, and the app warns when a
  credit card repayment is entered as an expense.
- "Counts in" month: a transaction can count in the previous or next month (for example, a salary
  paid a few days early). Totals, budgets and reports use that month. The transaction list keeps
  the real date.
- Set Up Accounts: add cash, debit cards and credit cards in one step, with optional last four
  digits. You can also add a payment method from the transaction editor. New transactions start
  with the payment method you used last.
- Home dashboard and Reports with Swift Charts: totals by category, payment method and merchant,
  daily and monthly totals, and month-over-month comparison. Chart marks have VoiceOver labels.
- Receipt scanning from Photos or the camera, read on the device with Apple Vision. Every field is
  shown for review and nothing is saved until you confirm. Images are stored on the device without
  photo metadata. The app warns about possible duplicate receipts and suggests categories.
- Recurring bills with due status (overdue, due soon, upcoming, paused). Recording a payment
  creates or links one expense and moves the bill to its next due date.
- Monthly budgets, overall and per category, with progress on Home.
- App lock with Face ID or passcode, and a privacy cover when the app leaves the foreground.
- Encrypted backup export and import (PBKDF2-HMAC-SHA256 and AES-256-GCM). Importing a backup only
  adds data. It never overwrites what is already on the device.
- Delete All Data, which you confirm by typing DELETE.
- CSV export of all transactions, with protection against spreadsheet formulas.
- CSV import of bank statements, with column mapping, date format detection, a row-by-row preview
  and skipping of duplicates.
- Statement import (Import tab): pick PDF, CSV, TXT and image files from Files. Scanned pages are
  read with on-device OCR. Password-protected PDFs ask for the password, which is used in memory
  only. The app suggests the document type and reads the statement summary and transaction lines.
  Lines it cannot read are kept so you can enter them by hand. XLSX, OFX and QFX files are
  recognised but not supported yet.
- Statement matching and review: each statement line is matched to your transactions with a score
  and the reasons for it. You can confirm, reject, choose another transaction, add a new
  transaction, skip, or review later. Every action can be undone, including a whole import.
- Card payments and transfers between your accounts are linked so they are counted once and never
  as spending. Lines repeated from overlapping statements are flagged as duplicates.
- Balance checks for each statement, with a plain-language verdict: verified, differences, or not
  proven. On bank statements the app points to the line where the running balance stops adding up.
- Reconciliation overview with verified and unverified spending for the month. Home shows the
  share of this month's spending that is verified against statements.
- Description assistant that explains statement descriptions and suggests merchant names and
  categories using built-in rules. On supported devices running iOS 26, you can optionally turn
  on Apple Intelligence for these suggestions (Settings > Smart Suggestions, off by default).
  Suggestions never change totals or records on their own.
- Investments (Settings > Investments): enter stock and ETF holdings by hand, including fractional
  shares. Prices are typed in by you and never fetched. Includes a portfolio chart.
- Monthly check-in of cash, bank, investment and credit card balances, with net worth on Home.
- Encrypted backups include statements, matches, learned merchant spellings, investments and
  check-ins.
- Option to delete saved statements while keeping all transactions.
- TallySeam app icon and a matching teal visual style.
- About the Developer page in Settings. Its links open in Safari. The app itself never goes
  online.
- Unsigned IPA built by GitHub Actions, which you re-sign to install on your own iPhone. See the
  README for the steps.

[Unreleased]: https://github.com/aravindmarri/TallySeam/compare/v1.5...HEAD
[1.5]: https://github.com/aravindmarri/TallySeam/compare/v1.4...v1.5
[1.4]: https://github.com/aravindmarri/TallySeam/compare/v1.3...v1.4
[1.3]: https://github.com/aravindmarri/TallySeam/compare/v1.2...v1.3
[1.2]: https://github.com/aravindmarri/TallySeam/compare/v1.1...v1.2
[1.1]: https://github.com/aravindmarri/TallySeam/compare/v1.0...v1.1
[1.0]: https://github.com/aravindmarri/TallySeam/releases/tag/v1.0
