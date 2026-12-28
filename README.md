# TallySeam

An offline, private iPhone app for tracking income, expenses, receipts and bills, with widgets and an Apple Watch app.
It is built with SwiftUI, SwiftData, Swift Charts and Apple Vision, targets iOS 17+, and uses no third-party packages, accounts or network access.

> **Build status:** GitHub Actions compiles the app and runs its unit tests on every pull request and every push to `main` (2,238 tests, all passing, for version 2.4.1 on 24 December 2026). An unsigned IPA is produced for re-signing. Nothing in this repository has been validated on a physical device by CI.
> See [docs/BUILD_STATUS.md](docs/BUILD_STATUS.md) for what has been verified and what hasn't.

## What it does

- Record income, expenses and transfers by hand, with Quick Add, from receipts and statements (read on the iPhone),
  from payment screenshots, by speaking, or with an optional Apple Pay automation (Tally Tap). Share a receipt, screenshot
  or statement to TallySeam from another app ([sharing](docs/SHARE_EXTENSION.md)), or say an entry to Siri
  ([Siri and Shortcuts](docs/SIRI_SETUP.md)). Nothing is recorded until you review it.
- Home and its cash flow by month or by year.
- Budgets, recurring bills, splits, subscriptions, investments and tracked net worth.
- Loans & Debts (Tally Liabilities): any number of loans with balances you report and payment breakdowns you confirm,
  money lent and borrowed, reimbursements, and a purpose for any transaction, so principal, transfers and money paid
  back are not counted as spending or income. Schedules, the extra payment simulator and the repayment planner are
  labelled estimates. Check Records looks for links and breakdowns that don't agree and changes nothing.
  See [docs/LIABILITIES.md](docs/LIABILITIES.md).
- Momentum, a set of daily habits: Your Daily Tally review, Tally Rings, Tally Confidence, the Financial Inbox,
  catch-up, achievements and streaks, a daily spending allowance, plain-language insights, savings goals with
  forecasts, money sent abroad with exchange rates you enter, Money Wrapped recaps, and encrypted family snapshots
  shared as a file. See [docs/MOMENTUM.md](docs/MOMENTUM.md).
- Smart Check-Ins: at most one short question a day, and a daily reminder at a time that suits you. See
  [docs/CHECK_INS.md](docs/CHECK_INS.md).
- Home Screen and Lock Screen [widgets](docs/WIDGETS_SETUP.md), Control Center buttons on iOS 18 and later, and an
  [Apple Watch app](docs/WATCH_SETUP.md) with complications. You choose how much they show, from quick
  actions only to a few amounts. They get a small summary, never your records.

Widgets, sharing and the watch app are separate signed parts of the app. A signed release needs the App IDs, App Groups and
profiles in [docs/APPLE_SETUP_REQUIRED.md](docs/APPLE_SETUP_REQUIRED.md). None of them has been tried on a physical device yet.

## Repository layout

```
TallySeam/                ← repository root
├── project.yml           ← XcodeGen spec (source of truth for the Xcode project)
├── TallySeam/            ← app sources (this is the source folder, not a nested project)
│   ├── App/  Models/  Features/  Services/  Components/  Utilities/  Resources/
│   └── Tests/            ← unit tests (Swift Testing + XCTest), synthetic data only
├── TallySeamUITests/     ← simulator journeys and pictures, started by hand in CI
├── Shared/  SharedUI/    ← shared by the app, widgets and watch (glance data, watch link, widget views)
├── SharedIntents/        ← the action behind the Control Center buttons (app and widget extension)
├── SharedImport/         ← how a shared file is handed over (app and share extension)
├── TallySeamWidgets/     ← widgets and Control Center buttons
├── TallySeamShare/       ← share extension
├── TallySeamWatch/  TallySeamWatchWidgets/ ← Apple Watch app and its complications
├── Entitlements/         ← App Groups of each part
├── tools/check_sources.py← static checks that run on Windows
└── docs/                 ← ARCHITECTURE, ROADMAP, BUILD_STATUS
```

The `.xcodeproj` is generated on the Mac and is not committed.

## INSTALL_ON_IPHONE

Install and test TallySeam on your own iPhone from a Windows PC, **free**: no paid Apple Developer membership, no TestFlight, no Mac.

> **Status:** CI builds the device app and checks it automatically (see [docs/BUILD_STATUS.md](docs/BUILD_STATUS.md)). Installing on a physical iPhone has **not been verified yet**. Please report what happens.

### What you need (all free)

- Windows 10/11 PC and a USB cable for the iPhone
- iPhone on iOS 17 or later
- A free Apple Account. You may prefer a secondary free Apple Account just for sideloading (see the note on Sideloadly below).
- **iTunes** and **iCloud** for Windows, downloaded **from apple.com, not the Microsoft Store**. Sideloadly needs Apple's device drivers from these installers.
- **Sideloadly** from sideloadly.io (free)

### 1. Download the app (`TallySeam-unsigned-ipa`)

1. Sign in to GitHub and open the repository's **Actions** tab, then the **iOS Build** workflow.
2. Open the most recent run with a green tick on `main`.
3. Under **Artifacts**, download **`TallySeam-unsigned-ipa`**. GitHub delivers it as a ZIP, so unzip it to get **`TallySeam-unsigned.ipa`**.
4. Artifacts are kept for 14 days. The next change merged into `main` produces a fresh one; if you need one sooner, ask in a discussion and the maintainer can run the workflow again.
5. Optional: check the download. The artifact also holds `TallySeam-unsigned.ipa.sha256` and `BUILD_INFO.txt`, which record the checksum and the exact commit. IPAs built from `main` also carry a signed build provenance attestation, which you can check with `gh attestation verify TallySeam-unsigned.ipa -R aravindmarri/TallySeam`.

Only download IPAs from runs on `main` in this repository. Pull request runs build and check the app but do not publish an IPA.

The IPA is **unsigned and can't be installed as-is**. Sideloadly signs it with your Apple Account in the next step. CI checks that it is the real arm64 iPhone app (not the simulator build) with bundle ID `io.github.aravindmarri.tallyseam`.

From 2.3 the IPA also holds the widgets, the share extension and the Apple Watch app. They work only if the signing tool keeps them and gives them the App Groups in `Entitlements/`; whether a free account can do that hasn't been tried. TallySeam itself works without them: Settings > Widgets then says that widgets can't read TallySeam in this version.

### 2. Prepare the iPhone (first time only)

1. Connect the iPhone by USB, unlock it, and tap **Trust This Computer**.
2. Install with Sideloadly once (step 3). Then on the iPhone, turn on **Settings → Privacy & Security → Developer Mode**, restart, and confirm.

### 3. Sign and install with Sideloadly

1. Open Sideloadly. Your iPhone should appear under **iDevice**.
2. Drag `TallySeam-unsigned.ipa` into the window.
3. Enter your Apple Account email, then click **Start**. Enter the password and any two-factor code when Sideloadly asks; they go to Apple to create a free 7-day signing certificate.
4. **Keep the bundle ID as it is.** In *Advanced options*, leave "Change Bundle ID" off. A constant bundle ID is what lets later installs replace the app **and keep its data**.
5. When it finishes, on the iPhone go to **Settings → General → VPN & Device Management**, tap your Apple Account under *Developer App*, and tap **Trust**.
6. Open **TallySeam**.

### 4. Refresh every 7 days (without losing data)

With a free Apple Account, the signature lasts **7 days**. After that the app won't open, **but its data stays on the iPhone**.

- To refresh, run step 3 again with the **same Apple Account** and the **same (unchanged) bundle ID**, using the same IPA or a newer one. Sideloadly installs over the existing app and your data is kept.
- **Don't delete the app to refresh it.** Deleting an iPhone app erases its data, including TallySeam's database and receipt images.
- Updating to a newer build works the same way: download the newer artifact and install over the old one.
- Free-account limits: up to 3 sideloaded apps at a time, and 10 new app IDs per 7 days. Keeping the bundle IDs constant uses each only once: one for the app, and one for every extra part the tool keeps.
- Optional: Sideloadly can refresh automatically over Wi-Fi while the PC is on. Manual refresh is enough.

If the bundle ID ever changes, iOS treats the app as a different one. You'd get a second, empty copy, and the old copy keeps the old data until it is deleted.

### 5. Back up before you enter real data

1. **Settings → Backup & Data → Export Encrypted Backup**, then choose a password of at least 8 characters.
2. Save the file in **Files**, then copy it to your PC. A backup stored only on the iPhone is lost with the iPhone. If you save to iCloud Drive, the encrypted file leaves the device; that's your choice.
3. **Import Backup** only *adds* items that aren't already there; it never overwrites or deletes. The password can't be recovered.
4. Backups made with this version need this version or later to import. Older backups still import.

Make a backup before every refresh or update, at least until on-device testing is complete.

### 6. Personal test checklist

- [ ] App opens; the default categories are present and there is no sample data
- [ ] Add, edit and delete a transaction; force-close (swipe up in the app switcher), reopen: changes are kept
- [ ] Turn on **Airplane Mode**: scan a receipt (camera and Photos), view charts and reports, export a backup. Everything works offline
- [ ] Bills: add, record payment, skip; budgets show progress
- [ ] Settings → Backup & Data → Spreadsheet: export transactions as CSV and open it in Excel; import a bank statement CSV, check the preview, import, then import it again: nothing is added twice
- [ ] Face ID / passcode lock (Settings → Security): locks after leaving the app; the app switcher shows the privacy screen
- [ ] With a sheet open (for example, the transaction editor), open the app switcher: the privacy screen covers the sheet too
- [ ] Export a backup, re-sign and reinstall with Sideloadly (step 4): data is still there
- [ ] Import a backup made with an older build: it imports, and importing it again adds nothing
- [ ] Larger text sizes, VoiceOver and dark mode look right

### A note on Sideloadly and your Apple Account

Sideloadly is a free third-party tool, not made by Apple. It needs your Apple Account password to request the free signing certificate from Apple. If you'd rather not use your main account, create a separate free Apple Account for sideloading. TallySeam itself never sees your Apple Account and has no network access.

## Developing on Windows

Windows can't compile or run iOS apps. On Windows you can:

1. Edit Swift sources in any editor. VS Code with the Swift extension gives syntax highlighting.
2. Run the static checks with Python 3. They catch unbalanced brackets, duplicate type names and test files that are missing an import:
   ```bash
   python tools/check_sources.py
   ```
3. Commit and push with Git.

These checks are **not** compilation. Type errors, API misuse and test failures only show up on a Mac.

## Building on a Mac

Requirements: macOS with **Xcode 27.1 or later** (CI uses Xcode 27.2; iOS 17+ deployment target, Swift Testing) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).
XcodeGen is a build-time tool only; the app has no dependencies.

```bash
brew install xcodegen
```

```bash
git clone https://github.com/aravindmarri/TallySeam.git && cd TallySeam
```

```bash
xcodegen generate
```

```bash
xcodebuild -project TallySeam.xcodeproj -scheme TallySeam -destination 'platform=iOS Simulator,name=iPhone 16' build test
```

To run on an iPhone from a Mac, open `TallySeam.xcodeproj` in Xcode, set your Team under *Signing & Capabilities* for all five targets (see [APPLE_SETUP_REQUIRED.md](docs/APPLE_SETUP_REQUIRED.md), section 7), choose your device, and run. Without a Mac, see [INSTALL_ON_IPHONE](#install_on_iphone).

After the first Mac build, record the results in `docs/BUILD_STATUS.md`.

## Privacy

- Everything stays on the device and its backups. The app has no iCloud sync, analytics, ads or accounts, and never connects to your bank.
- iCloud Backup and computer backups of your iPhone include TallySeam's data. If you back up to a computer, turn on **Encrypt Local Backup**.
- Bill reminders are off by default. They are local notifications scheduled on the iPhone, and notification permission is asked only when you turn them on. Unless you choose otherwise, a reminder says only that a bill is due, with no name or amount.
- The daily reminder is off by default and never names an amount, a merchant or an account. Smart Check-Ins works out its
  times and questions on the device. Learning when you use the app is off by default and can be reset. See
  [docs/CHECK_INS.md](docs/CHECK_INS.md).
- Income and net worth can be hidden on screen, separately. This covers the amounts; it is not a lock. Achievement cards are
  shared only when you ask and never include amounts or anything you recorded.
- Optional features stay on the device too. Tally Tap is off by default; a payment it captures while TallySeam is
  locked waits in a protected file that is read only after you unlock. Family Sharing makes an encrypted file that
  you share yourself, with a passphrase you pass on separately; it never includes transactions, merchants or notes.
  The plain-language summary in Insights is off by default, uses Apple's on-device model and never states an amount.
- Widgets and the Apple Watch app get one small summary with only what your privacy level allows. Amounts are
  off by default. With the app lock on they get nothing about you until you choose more, and never an amount. The iPhone sends it to the watch directly, without a server.
- A file shared to TallySeam waits in a protected folder on the iPhone until you review or remove it, for at most 7 days.
- Siri never gets a balance, a total or a past entry. What you say to Siri is turned into text by Apple before TallySeam gets
  it; TallySeam only prepares an entry for you to check. Tally Voice recognizes speech on the iPhone only.
- Developer Diagnostics is off by default, stays on the device and is shared only by a manual export. It holds no personal or financial data: see [docs/DIAGNOSTICS.md](docs/DIAGNOSTICS.md).
- Never commit screenshots of real finances, real receipts, local databases, exports, signing keys or credentials. `.gitignore` blocks common cases, but always review `git status` before committing.

## Contributing

Contributions are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) before you open an issue or pull request, and follow the [Code of Conduct](CODE_OF_CONDUCT.md). Use synthetic data only: never attach real bank statements, receipts, backups or screenshots of real finances.

## Security

Please don't report security problems in public issues. Use GitHub's private vulnerability reporting instead (**Security** tab → **Report a vulnerability**). See [SECURITY.md](SECURITY.md) for details.

## Documentation

- [Architecture](docs/ARCHITECTURE.md)
- [Design system](DESIGN_SYSTEM.md)
- [Navigation inventory](docs/NAVIGATION.md)
- [Recording transactions, bills and subscriptions](docs/TRANSACTIONS.md)
- [Loans, debts and transaction purposes](docs/LIABILITIES.md)
- [Momentum features](docs/MOMENTUM.md) and [Smart Check-Ins](docs/CHECK_INS.md)
- [Getting Started, profile, goals and statement reminders](docs/PERSONALIZATION.md)
- [Tally Tap setup](docs/TALLY_TAP_SETUP.md), [Siri and Shortcuts](docs/SIRI_SETUP.md),
  [sharing into TallySeam](docs/SHARE_EXTENSION.md), [widgets and Control Center](docs/WIDGETS_SETUP.md) and
  [Apple Watch](docs/WATCH_SETUP.md)
- [Roadmap](docs/ROADMAP.md)
- [Build status](docs/BUILD_STATUS.md)
- [Developer diagnostics](docs/DIAGNOSTICS.md)
- [Threat model](docs/THREAT_MODEL.md)
- [Contributing](CONTRIBUTING.md)
- [Code of Conduct](CODE_OF_CONDUCT.md)
- [Security policy](SECURITY.md)
- [Governance](GOVERNANCE.md)
- [Support](SUPPORT.md)
- [Changelog](CHANGELOG.md)
- [Maintainer guide](docs/MAINTAINER_GUIDE.md)
- [App Store submission](docs/APP_STORE_SUBMISSION.md) and [readiness checklist](docs/APP_STORE_READINESS.md)
- [Release signing (TestFlight)](docs/RELEASE_SIGNING.md) and
  [Apple setup for the widgets, the share extension and the watch app](docs/APPLE_SETUP_REQUIRED.md)
- [Export compliance record](docs/EXPORT_COMPLIANCE.md)
- [Real-device acceptance tests](docs/DEVICE_ACCEPTANCE_TESTS.md)
- Website: privacy policy and support, published from [`site/`](site/) to https://aravindmarri.github.io/TallySeam/
- [License](LICENSE) and [Notice](NOTICE)

## License

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

## Name and branding

The TallySeam name, the app icon (`TallySeam/Resources/Assets.xcassets/AppIcon.appiconset/`, `branding/AppIcon-1024.png` and the design that `tools/make_app_icon.py` draws), the AM logo (`branding/am-logo.svg`), the official bundle ID `io.github.aravindmarri.tallyseam` and any official App Store listing are not licensed under Apache-2.0 and remain reserved. If you distribute a build other than by contributing back to this repository, including a fork, a modified version or a rebuilt IPA, use your own name, icon and bundle ID, remove or replace the maintainer's name, bio and links on the About the Developer screen, and don't present your build as the official TallySeam app. See [NOTICE](NOTICE).
