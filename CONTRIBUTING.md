# Contributing to TallySeam

Thank you for your interest in TallySeam. It is an offline, privacy-first iPhone app for personal finance records. This guide explains how to help, how to send a change, and what to expect afterwards.

TallySeam has one maintainer, [@aravindmarri](https://github.com/aravindmarri). Reviews happen on a best-effort basis, so please be patient.

Everyone who takes part must follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Contents

- [Ground rules](#ground-rules)
- [Ways to help](#ways-to-help)
- [Before you start](#before-you-start)
- [Workflow: fork, branch, commit, pull request](#workflow-fork-branch-commit-pull-request)
- [Building and testing](#building-and-testing)
- [Coding standards](#coding-standards)
- [Contribution standards](#contribution-standards)
- [Data rules](#data-rules)
- [Developer Certificate of Origin (sign-off)](#developer-certificate-of-origin-sign-off)
- [AI-assisted contributions](#ai-assisted-contributions)
- [Review process and what to expect](#review-process-and-what-to-expect)
- [License, name and branding](#license-name-and-branding)

## Ground rules

These rules decide whether a change can be accepted.

1. **Financial correctness and privacy come first.** A feature that risks wrong totals or leaks data will not be merged.
2. **The app stays offline.** No networking, telemetry, analytics, ads, accounts, cloud sync or bank connections. Every feature must work in Airplane Mode.
3. **No third-party dependencies.** The app uses only Apple system frameworks. Do not add a package, framework or SDK without discussing it in an issue first.
4. **Synthetic data only.** Never share real financial or personal data anywhere in this project. See [Data rules](#data-rules).
5. **Every commit is signed off** under the [Developer Certificate of Origin](DCO). See [the DCO section](#developer-certificate-of-origin-sign-off).

TallySeam is a recordkeeping app. It is not a bank, broker, financial institution or advisory service, and contributions should not make it look like one.

## Ways to help

- **Report bugs.** Open an issue with clear steps to reproduce, what you expected, what happened, your iOS version and iPhone model, and the app version (or commit). Use made-up amounts and names in examples.
- **Suggest features.** Open an issue that describes the problem you want solved, not only the solution. Ideas that need a network connection, an account or a server are out of scope.
- **Improve documentation.** Fix unclear steps, typos or outdated details in [README.md](README.md) and [docs/](docs/).
- **Add or improve tests.** Tests live in [TallySeam/Tests/](TallySeam/Tests/). Good tests cover edge cases such as month boundaries, refunds, transfers, currencies and migrations.
- **Improve accessibility.** Check VoiceOver labels, Dynamic Type at large sizes, dark mode, contrast, and text alternatives for charts.
- **Check financial accuracy.** If a total, budget, report, statement match or balance check looks wrong, report it with a small synthetic example that shows the problem.
- **Test on a real iPhone.** Several features have only been checked in CI and the simulator. [docs/BUILD_STATUS.md](docs/BUILD_STATUS.md) lists what has not been verified on a device yet. Reports from real devices help, as long as they contain no real data.
- **Report security problems privately.** Do not open a public issue. Follow [SECURITY.md](SECURITY.md) and use GitHub's private vulnerability reporting (**Security** tab, then **Report a vulnerability**).

## Before you start

- For anything larger than a small fix, open an issue first and describe your plan. This avoids work on something that cannot be merged.
- Check open issues and pull requests to see whether someone is already working on the same thing.
- Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). It explains the data model and the financial rules the code must follow.

## Workflow: fork, branch, commit, pull request

All changes go through pull requests against `main`. This includes the maintainer's own changes.

### 1. Fork and clone

Fork the repository on GitHub with the **Fork** button on https://github.com/aravindmarri/TallySeam. Then clone your fork and add the original repository as `upstream`:

```bash
git clone https://github.com/<your-username>/TallySeam.git
cd TallySeam
git remote add upstream https://github.com/aravindmarri/TallySeam.git
git remote -v
```

Set the name and email that will appear in your commits and sign-offs:

```bash
git config user.name "Your Name"
git config user.email "<the email you use on GitHub>"
```

If you want to keep your email private, you can use the noreply address that GitHub provides in your GitHub email settings.

### 2. Create a branch

Start from an up-to-date `main`:

```bash
git checkout main
git pull upstream main
git checkout -b fix/short-description
```

Name the branch after the kind of change:

| Prefix | Use for |
|---|---|
| `fix/` | Bug fixes, for example `fix/refund-month-boundary` |
| `feat/` | New features, for example `feat/budget-rollover` |
| `docs/` | Documentation only |
| `test/` | Tests only |
| `refactor/` | Code changes that do not change behaviour |
| `chore/` | Build, CI or tooling changes |

Do not work directly on `main` in your fork.

### 3. Make your change and commit with sign-off

Keep the change small and focused on one thing. Review what you are about to commit:

```bash
git status
git diff
```

Check that no private files, exports, databases or screenshots are included. Then commit with the `-s` flag:

```bash
git add <the files you changed>
git commit -s -m "Fix refund total at month boundary"
```

Write a short commit summary in the imperative mood, such as "Add", "Fix" or "Remove". Add a longer description in the body if the reason for the change is not obvious.

### 4. Keep your branch up to date

If `main` has moved on while you worked, rebase your branch on it:

```bash
git fetch upstream
git rebase upstream/main
```

Fix any conflicts, then continue with `git rebase --continue`.

### 5. Push to your fork

```bash
git push -u origin fix/short-description
```

After a rebase or an amended commit, push with:

```bash
git push --force-with-lease
```

### 6. Open a pull request

1. Open your fork on GitHub. It usually offers a **Compare & pull request** button for the branch you just pushed.
2. Set the base repository to `aravindmarri/TallySeam` and the base branch to `main`.
3. Fill in the pull request template. Link the issue the change addresses, for example `Fixes #123`.
4. Wait for CI. The **iOS Build** workflow runs on every pull request. For first-time contributors, GitHub may hold the run until the maintainer approves it.

Mark the pull request as a draft if it is not ready for review yet.

## Building and testing

The project file is generated. [project.yml](project.yml) is the source of truth, and `TallySeam.xcodeproj` is created by [XcodeGen](https://github.com/yonaskolb/XcodeGen) and is not committed. The app targets iOS 17 and later. It builds in the Swift 5 language mode with strict concurrency checking set to `complete`.

### On Windows (or without a Mac)

Windows cannot build or run iOS apps. You can still contribute fully by letting GitHub Actions build and test your change.

1. Run the static checks locally with Python 3:

   ```bash
   python tools/check_sources.py
   ```

   This is not a compiler. It catches unbalanced brackets, duplicate type names, test files without `@testable import TallySeam`, and network or cloud APIs or web addresses in app code.

2. Enable GitHub Actions in your fork. Open the **Actions** tab of your fork and confirm that you want to enable workflows. GitHub disables them in new forks.
3. Run the build on your branch. In your fork, open **Actions**, then **iOS Build**, then **Run workflow**, and choose your branch. The workflow also runs on pushes to your fork's `main` and on pull requests.
4. Read the results. A failed run shows compiler errors and failed tests as annotations and in the run summary. The `build-and-test-results` artifact holds the full logs and test results.

Type errors, API misuse and test failures only show up in CI or on a Mac.

### On a Mac

Requirements: macOS with Xcode 27.1 or later (CI uses Xcode 27.2), and XcodeGen.

```bash
brew install xcodegen
xcodegen generate
open TallySeam.xcodeproj
```

In Xcode, choose the **TallySeam** scheme and an iPhone simulator, then run the tests with **Product > Test** (Command-U).

From the command line:

```bash
xcodebuild -project TallySeam.xcodeproj -scheme TallySeam -destination 'platform=iOS Simulator,name=iPhone 16' build test
```

Use a simulator name that exists on your Mac. `xcrun simctl list devices available` lists them.

Run `xcodegen generate` again after you add, move or delete files. Do not commit the generated `.xcodeproj`.

Run `python3 tools/check_sources.py` before you push. CI runs it too.

### What CI checks

These checks run on every pull request, on GitHub-hosted runners, with no secrets and only the permissions each job needs (read-only, except that CodeQL may write its results to code scanning). Pull requests from forks wait until the maintainer approves the workflow run, so CI may not start straight away:

- **iOS Build** ([ios-build.yml](.github/workflows/ios-build.yml)):
  - runs `tools/check_sources.py`, `tools/check_workflows.py` and the tests for the CI tools in `tools/tests`;
  - builds the app for an iPhone simulator and runs the full test suite;
  - after the tests pass, archives an unsigned device build and checks that it is an arm64 iPhone app with the expected bundle ID, links no networking or cloud framework (Network, CloudKit, WebKit), bundles no third-party frameworks, and leaves debug-only diagnostic actions out of the release binary. For pull requests the IPA is built and checked but not published.
- **Pull request checks** ([pr-checks.yml](.github/workflows/pr-checks.yml)): the DCO sign-off check (`tools/check_dco.py`) and GitHub's dependency review.
- **CodeQL** ([codeql.yml](.github/workflows/codeql.yml)): static security analysis of the Swift code and of the workflow files.

The maintainer merges a pull request only when the required checks pass. If you change a workflow, run `python3 tools/check_workflows.py` first: actions must be pinned to a full commit SHA, and pull request workflows must not use secrets.

## Coding standards

These are the conventions the code already follows. Please match them.

### Structure

- **SwiftUI with an MVVM-style split.** Views read data with `@Query` and call repositories (for example `TransactionRepository`) to change it. Form state and filtering live in plain value types such as `TransactionDraft` and `TransactionFilter`, not in views.
- **Pure calculation services.** `FinanceCalculationService` and similar services work on `Codable` snapshot types such as `TransactionRecord`, not on live models. Keep new calculations pure so they are easy to test.
- **Dependency injection.** `AppContainer` holds the persistence service, the repositories and the calculation service, and is passed with `.environment(...)`. Tests build their own in-memory store with `PersistenceService(inMemory: true)`.
- **Folders.** App code lives in `TallySeam/App`, `Models`, `Features`, `Services`, `Components` and `Utilities`. Tests live in `TallySeam/Tests`. The widgets, the share extension and the Apple Watch app have their own folders, and what they share with the app is in `Shared`, `SharedUI`, `SharedIntents` and `SharedImport` (see [Architecture](docs/ARCHITECTURE.md#one-app-five-parts-23)). Never import the database or a model there.
- **Unique type names.** Type names must be unique across the app target (the checker enforces this). Some models have longer names to avoid clashes, for example `MoneyTransaction` (not `Transaction`) and `SpendingCategory` (not `Category`).
- **Enums in models** are stored as raw `String` values with typed computed accessors.

### Money and financial rules

The full list is in the "Financial rules" and "Statement import" sections of [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). The most important ones:

- **Money is `Int64` minor units, never `Double`.** Amounts use ISO 4217 exponents (for example JPY 0, USD 2, KWD 3). Convert through `Decimal`. A `Double` is allowed only for chart plotting, through `CurrencyMath.plotValue`.
- **Amounts are non-negative.** The transaction type gives the direction, and `isRefund` reverses an amount within its bucket.
- **Only income and expenses count toward cash flow.** Transfers and adjustments never do. Paying a credit card bill is a transfer, so the purchase is not counted twice.
- **Date ranges include the start and exclude the end**, are built with the user's `Calendar`, and use `transactionDate`, never `createdAt`.
- **Currencies are never converted.** Summaries cover one currency and report the others as excluded.
- **Bills, receipts and statement lines are never summed as spending.** Only transactions are.
- **The app proposes, the user decides.** Matching and suggestions never create or change records without an explicit user action.

### Data model changes and migrations

**Never edit a shipped SwiftData model in place.** Users have stores written by older versions, and an in-place change can break them or lose data.

All schema versions live in [TallySeam/Models/Schema.swift](TallySeam/Models/Schema.swift). To change a model:

1. Copy the model's current definition into the latest schema version's enum as a frozen nested type.
2. Add a new `VersionedSchema` version that references the live model, with a short comment describing the change.
3. Point `TallySeamCurrentSchema` at the new version.
4. Add the new version to `TallySeamMigrationPlan.schemas` and append a `MigrationStage` (lightweight where possible).
5. Add a test that writes a real on-disk store with the old schema and opens it with the new one. See `SchemaV2MigrationTests` in [TallySeam/Tests/CountedMonthAndAccountsTests.swift](TallySeam/Tests/CountedMonthAndAccountsTests.swift) for an example.

Never edit a frozen copy. New fields should be optional or have a default value, so existing rows keep their meaning. Open an issue before you change a model.

### Privacy in code

- **No network APIs or web addresses in app code.** `tools/check_sources.py` fails on APIs such as `URLSession`, `URLRequest`, `WKWebView` and `openURL`, on `import Network`, `CloudKit` or `WebKit`, and on any `http://` or `https://` text. The only exceptions are the maintainer's links on the About screen.
- **Store only what is needed.** For example, payment methods and statements keep only the last four digits of an account number. PDF passwords are never stored.
- **Diagnostics use the event catalog.** Log events come from `DiagnosticCode`, never from free text. Never log amounts, names, merchants, notes or other personal data. See [docs/DIAGNOSTICS.md](docs/DIAGNOSTICS.md).
- **Debug-only tools** stay inside `#if DEBUG` so they are left out of release builds.

### Tests

- Every test file starts with `@testable import TallySeam`. The checker enforces this.
- Both Swift Testing (`import Testing`, `@Suite`, `@Test`, `#expect`) and XCTest are used. Either is fine. Follow the style of the file you are editing.
- Use in-memory stores (`PersistenceService(inMemory: true)`) unless the test needs a file on disk, such as a migration test.
- Use a fixed `Calendar` and time zone for date tests, so results do not depend on the machine running them.
- Use synthetic data only, for example `"Synthetic Market"` as a merchant and round, made-up amounts.
- Assert specific values. A test that only checks that code does not crash is rarely enough.

### Accessibility

- Give icons and image-only buttons a VoiceOver label.
- Support Dynamic Type. Avoid fixed heights that cut off large text.
- Charts need a text alternative.
- Check that your change looks right in dark mode.

## Contribution standards

- **Small, focused pull requests.** One fix or feature per pull request. Large changes are hard to review and may be asked to be split.
- **Clear descriptions.** Say what changed, why, and how you tested it.
- **Reproducible bug reports.** Include steps that the maintainer can follow with synthetic data.
- **Tests for behaviour changes.** A bug fix should include a test that fails without the fix. A new feature should include tests for its logic.
- **No unrelated changes.** Do not reformat files, rename things or fix other issues in the same pull request.
- **Documentation.** Update [README.md](README.md) or [docs/](docs/) when behaviour, setup or the data model changes.
- **No new dependencies** without an agreed issue first.
- **No networking, telemetry or cloud features**, and nothing that breaks offline use.
- **No copied code** from sources whose license is not compatible with Apache-2.0. If you include third-party code, say where it came from in the pull request.

## Data rules

TallySeam handles personal financial information. Protect your own data and other people's.

Never include any of the following in issues, pull requests, commits, comments, test fixtures or screenshots:

- real bank or card statements, receipts or invoices;
- account numbers, card numbers, routing numbers or full names linked to financial data;
- backup files (`TallySeam-Backup-*.json`), exported CSV files, or app databases (`.store`, `.sqlite`);
- screenshots that show real amounts, merchants, names or balances;
- diagnostic reports (`TallySeam-Diagnostics-*.zip`) that you have not reviewed. Diagnostic reports are designed to hold no personal or financial data, but review one before you share it, and never commit one;
- passwords, signing certificates, provisioning profiles, API keys or any other secret.

Use synthetic data instead. Make up merchants, amounts and dates. If you need a sample statement or receipt to show a parsing problem, create a fake one with invented values.

`.gitignore` blocks many of these files, but it is not complete. Always check `git status` and `git diff` before you commit.

If you accidentally share real data, delete the comment or attachment if you can, and ask the maintainer for help. Removing data from Git history needs extra steps, so tell the maintainer quickly.

## Developer Certificate of Origin (sign-off)

TallySeam uses the [Developer Certificate of Origin 1.1](DCO) (DCO) instead of a Contributor License Agreement. There is nothing to sign separately.

### What sign-off means

When you add a `Signed-off-by` line to a commit, you certify the statements in the DCO. In short, you confirm that:

- you wrote the contribution, or otherwise have the right to submit it under the project's open source license; and
- you understand that the contribution and your sign-off, including your name and email, are public and kept permanently.

The full text is in the [DCO](DCO) file. Read it before your first contribution.

### How to sign off

Add `-s` (or `--signoff`) when you commit:

```bash
git commit -s -m "Describe the change"
```

Git adds a line like this at the end of the commit message, using the name and email from your git configuration:

```text
Signed-off-by: Your Name <the email in your git config>
```

Every commit in a pull request must be signed off. The name and email must be your own, and the sign-off email must match the commit's author email. The **DCO sign-off** check verifies this on every pull request. Dependabot pull requests are the one exception: the maintainer reviews them and adds the sign-off when merging. Merge commits, such as the ones GitHub's **Update branch** button makes, are not checked.

### Fixing a missing sign-off

For the most recent commit:

```bash
git commit --amend --no-edit -s
git push --force-with-lease
```

For several commits on your branch:

```bash
git fetch upstream
git rebase --signoff upstream/main
git push --force-with-lease
```

The second command adds a sign-off to every commit on your branch that is not already on `upstream/main`.

## AI-assisted contributions

You may use AI tools such as Claude, ChatGPT, GitHub Copilot or Cursor to help write code, tests or documentation. These rules apply:

- **You are responsible for what you submit.** Read and understand every line before you open a pull request. Your sign-off covers AI-assisted work too. Only submit content you have the right to contribute.
- **Say so in the pull request.** Tick the AI-assisted box in the template and describe briefly how you used the tool. This helps the reviewer and is not a reason to reject your work.
- **Humans review everything.** Every pull request is reviewed by the maintainer. An AI tool never approves or merges a pull request.
- **Never give an AI tool real financial data or secrets.** Do not paste real statements, receipts, backups, account numbers, diagnostic reports, passwords or keys into a prompt. Use the same synthetic data you would use in a test.
- **AI-written tests must test something.** Check that each test has meaningful assertions on specific values and would fail if the code were wrong.
- **AI review comments are suggestions.** Comments from AI review tools are not proof that a change is correct or secure. They do not replace human review.
- **Check what the tool claims.** AI tools can invent APIs, misread the financial rules or add network calls. Run the static checks and CI, and compare the change with [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Review process and what to expect

- **Best effort, no fixed response times.** TallySeam has one maintainer who reviews in their spare time. A first response may take a while. If there has been no reply after a couple of weeks, a polite comment on the pull request is welcome.
- **CI must pass.** Fix CI failures before asking for review. If you are stuck on a failure, ask in the pull request.
- **Expect questions and change requests.** The maintainer checks financial correctness, privacy, offline behaviour, migrations, tests and accessibility. Push new commits to the same branch to respond. You do not need to open a new pull request.
- **Some pull requests will be declined.** A change may not fit the project's scope or direction, even if it is well made. The maintainer will explain why.
- **Squash merge.** Accepted pull requests are squash merged into `main`, so the whole pull request becomes one commit. The pull request title usually becomes the commit title, so make it clear.
- **The maintainer's own changes follow the same process.** They also go through pull requests with passing CI. GitHub does not let an author approve their own pull request, so for the maintainer's pull requests the review is a written self-review against the same checklist. Only the maintainer can merge, so pull requests from anyone else are merged only after the maintainer's review. Nobody, including the maintainer, contributors and bots, has a bypass for the branch rules.

## License, name and branding

TallySeam's source code is licensed under the [Apache License, Version 2.0](LICENSE). Unless you state otherwise, any contribution you intentionally submit is licensed under the same terms, as described in section 5 of the license.

The TallySeam name, the app icon (`TallySeam/Resources/Assets.xcassets/AppIcon.appiconset/`, `branding/AppIcon-1024.png` and the design that `tools/make_app_icon.py` draws), the AM logo (`branding/am-logo.svg`), the official bundle ID `io.github.aravindmarri.tallyseam` and any official App Store listing are not licensed under Apache-2.0 and remain reserved. If you distribute a build other than by contributing back to this repository, including a fork, a modified version or a rebuilt IPA, use your own name, icon and bundle ID, remove or replace the maintainer's name, bio and links on the About the Developer screen, and don't present your build as the official TallySeam app. See [NOTICE](NOTICE). Please do not submit changes to the app icon or logos unless the maintainer has asked for them.
