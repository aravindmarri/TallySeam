# App Store readiness

Checklist for submitting TallySeam 2.4.1, mapped to the
[App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) (last updated 16 October 2026) and
Apple's [upcoming requirements](https://developer.apple.com/news/upcoming-requirements/). First checked on 2026-12-06 for 1.6, and
again on 2026-12-22 for 2.2.2. On 2026-12-24 the rows that 2.4 changes were checked: [Version 2.4](#version-24). The result and what is open are in
[release/APP_STORE_FINAL_CHECKLIST.md](release/APP_STORE_FINAL_CHECKLIST.md) and
[release/RELEASE_DECISION.md](release/RELEASE_DECISION.md).

Status values:

- **Done**: in the repository on `main` and checked by CI or by reading the code.
- **Maintainer**: needs the maintainer, in Apple's or GitHub's web pages.
- **Device**: needs a test on a real iPhone ([DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md)).

How to submit: [APP_STORE_SUBMISSION.md](APP_STORE_SUBMISSION.md).

## Remaining blockers

The app cannot be submitted until all of these are resolved. Every one is an owner action; none can be done in the
repository. This list was written before the first TestFlight upload: 2.0 and 2.1 have been uploaded since, so items 1 to 3
look finished, but App Store Connect was not looked at again.

1. **Owner action, needs Apple enrollment:** Apple Developer Program enrollment (individual), two-factor authentication,
   and the pending agreements accepted in App Store Connect.
2. **Owner action, needs Apple enrollment:** the App ID `io.github.aravindmarri.tallyseam` is registered and the App Store
   Connect app record exists. The name "TallySeam" must be available.
3. **Owner action, needs Apple enrollment:** the distribution certificate, App Store profile, App Store Connect API key,
   GitHub `app-store` environment and its secrets exist, and a first approved `testflight.yml` run uploads a build. That
   run must confirm the open items in [RELEASE_SIGNING.md](RELEASE_SIGNING.md#not-verified-until-the-first-approved-run).
4. **Owner action, needs Apple enrollment:** a TestFlight internal group and testers are set up, and
   [DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md) passes on a real iPhone. No test has run on a device yet. This
   includes the 1.5 to 1.6 update test (keep the v1.5 IPA before its CI artifact expires), an iOS 17 run and the iPad
   compatibility check.
5. **Owner action:** decide the support contact method for guideline 1.5: a public support email, or GitHub only. The site
   checker rejects any email address today; see [APP_STORE_SUBMISSION.md](APP_STORE_SUBMISSION.md#2-publish-the-website-maintainer)
   step 4 for what the change must include.
6. **Owner action:** decide EU trader status (Digital Services Act): trader, non-trader, or leave out EU storefronts.
7. **Owner action:** decide whether to include France (see [EXPORT_COMPLIANCE.md](EXPORT_COMPLIANCE.md#france)).
8. **Owner action:** decide availability on Apple silicon Macs and Apple Vision Pro (recommended: untick both, see
   [APP_STORE_SUBMISSION.md](APP_STORE_SUBMISSION.md#6-pricing-and-availability)).
9. **Owner action:** GitHub Pages is enabled, and the home, privacy and support pages, plus the About links
   (aravindmarri.com, github.com/aravindmarri), load over HTTPS. The app no longer links to blogs.aravindmarri.com: that server sends its
   certificate without the intermediate one. To repair it, install the full chain (`fullchain.pem` instead of `cert.pem`) on the blog's host.
10. **Owner action, needs Apple enrollment:** review the committed screenshots in `appstore/screenshots/en-US/`, then enter
    the App Store Connect answers: age rating 4+, App Privacy "Data Not Collected", price Free, Manual release, App Review
    contact, copyright, category and content rights.
11. **Owner action:** fix, or knowingly accept, the Phase F findings that are not fixed (see
    [Phase F](#phase-f-production-validation)), including the bank names in the app (guideline 5.2.1).

## App Review Guidelines

| Guideline | Requirement | How TallySeam meets it | Status |
|---|---|---|---|
| [1.5](https://developer.apple.com/app-store/review/guidelines/#1.5) Developer information | App and Support URL give an easy way to contact the developer; the Support URL leads to real contact information | `site/support.html` links to GitHub Issues, Discussions and private vulnerability reporting, which need a GitHub account; Settings links to the support page | Done; **Maintainer** decides on a support email (blocker 5) |
| [1.6](https://developer.apple.com/app-store/review/guidelines/#1.6) Data security | Appropriate security for user data | iOS Data Protection, optional app lock, AES-256-GCM backups, no network code | Done |
| [2.1](https://developer.apple.com/app-store/review/guidelines/#2.1) App completeness | Final build, working URLs, no placeholder content, no crashes | Full app; reviewer notes explain each feature; URLs on GitHub Pages | Done; **Maintainer** (Pages live); **Device** |
| [2.3.1](https://developer.apple.com/app-store/review/guidelines/#2.3.1), [2.5.19](https://developer.apple.com/app-store/review/guidelines/#2.5.19) Accurate metadata, no hidden features | No hidden, dormant or undocumented features | Developer Diagnostics and Apple Intelligence suggestions are described in `appstore/review_notes.txt`; CI checks that debug-only diagnostic actions are absent from the release build | Done |
| [2.3.3](https://developer.apple.com/app-store/review/guidelines/#2.3.3), [2.3.9](https://developer.apple.com/app-store/review/guidelines/#2.3.9) Screenshots | Show the app in use; fictional data | Produced by `.github/workflows/screenshots.yml` with synthetic data | Done; **Maintainer** reviews |
| [2.3.5](https://developer.apple.com/app-store/review/guidelines/#2.3.5) Category | Most appropriate category | Finance | **Maintainer** |
| [2.3.7](https://developer.apple.com/app-store/review/guidelines/#2.3.7), [2.3.10](https://developer.apple.com/app-store/review/guidelines/#2.3.10) Name, keywords, other platforms | No trademarked terms or other apps' names; no other platforms | `appstore/metadata/en-US/`, checked by `tools/check_app_store.py` | Done |
| [2.3.14](https://developer.apple.com/app-store/review/guidelines/#2.3.14) Creative assets | Assets relate to the app and suit all audiences | Own icon and screenshots of the app | Done |
| [2.4.1](https://developer.apple.com/app-store/review/guidelines/#2.4.1) iPhone apps on iPad | iPhone apps should run on iPad where possible | iPhone-only build; App Review may run it on iPad in compatibility mode | **Device** ([DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md) section 20; do it before App Store submission) |
| [2.5.1](https://developer.apple.com/app-store/review/guidelines/#2.5.1), [2.5.2](https://developer.apple.com/app-store/review/guidelines/#2.5.2) Public APIs, self-contained | Public APIs only; no downloaded code | Apple frameworks only, no packages, no network code | Done |
| [2.5.4](https://developer.apple.com/app-store/review/guidelines/#2.5.4) Background services | Only intended background uses | Local bill and Daily Tally reminders only. The Tally Tap Shortcuts action runs when the user's own automation starts it, writes one protected file and opens the app; it does no other background work | Done; **Device** (Tally Tap) |
| [2.5.13](https://developer.apple.com/app-store/review/guidelines/#2.5.13) Face ID | Use LocalAuthentication; offer an alternative | `LAContext.evaluatePolicy(.deviceOwnerAuthentication)` falls back to the passcode; lock is off by default | Done; **Device** |
| [2.5.14](https://developer.apple.com/app-store/review/guidelines/#2.5.14) Recording | Clear consent for camera and microphone use | Camera only on Take Photo; microphone and speech recognition only after tapping the microphone in Tally Voice, with an in-app explanation first and usage strings. A visible timer and waveform while listening; on-device recognition only; the recording is never kept | Written; **Device** |
| [3.1.1](https://developer.apple.com/app-store/review/guidelines/#3.1.1) In-app purchase | IAP rules | Free, no purchases | Not applicable |
| [3.2.1(viii)](https://developer.apple.com/app-store/review/guidelines/#3.2.1) Financial services | Trading, investing or money management apps from the institution | Record-keeping only: no bank connection, money movement, trading, lending or advice. Stated in the description and reviewer notes | Done; residual review risk |
| [4.2](https://developer.apple.com/app-store/review/guidelines/#4.2) Minimum functionality | More than a repackaged website | Native app with full offline features | Done |
| [4.5.4](https://developer.apple.com/app-store/review/guidelines/#4.5.4) Notifications | Not required; no marketing | Local bill and Daily Tally reminders, opt-in, off by default, no marketing | Done |
| [5.1.1(i)](https://developer.apple.com/app-store/review/guidelines/#5.1.1) Privacy policy | Link in App Store Connect and inside the app | `site/privacy.html`; link on Settings > Privacy | Done; **Maintainer** (Pages live, URL field) |
| [5.1.1(ii)–(iii)](https://developer.apple.com/app-store/review/guidelines/#5.1.1) Permission, minimisation | Ask only when needed; prefer system pickers | Permissions asked on first use; PhotosPicker and Files picker; no full Photos access | Done |
| [5.1.1(v)](https://developer.apple.com/app-store/review/guidelines/#5.1.1) Account deletion | Apps with accounts must offer deletion | No accounts; Delete All Data erases everything on the device | Not applicable |
| [5.1.1(ix)](https://developer.apple.com/app-store/review/guidelines/#5.1.1) Regulated fields | Banking and financial services from a legal entity | Not a financial service; record-keeping only | Done; residual review risk |
| [5.1.2](https://developer.apple.com/app-store/review/guidelines/#5.1.2) Data use and sharing | No sharing without consent; third-party AI consent | No data leaves the device; Apple Intelligence runs on device only | Done |
| [5.2.1](https://developer.apple.com/app-store/review/guidelines/#5.2.1) Intellectual property | No third-party trademarks or logos | No third-party logos. Payment service names appear as plain text where the person says how money moved, and bank names are recognized in imported statements and screenshots. Account name suggestions are generic. No affiliation is claimed | Done; residual review risk |
| [Foundation Models acceptable use](https://developer.apple.com/apple-intelligence/acceptable-use-requirements-for-the-foundation-models-framework/) | No unsupervised high-impact decisions; no guardrail bypass | Suggestions only: validated, never change amounts, applied only on tap; labelled as suggestions | Done |

## Apple platform and SDK requirements

| Requirement | Status |
|---|---|
| Built with Xcode 26 and the iOS 26 SDK or later (since 28 April 2026) | CI is set to Xcode 27.2 on `xcode-27` from version 2.6. Builds and unit tests pass there |
| iPhone Duo: fills both displays (needs Xcode 27.1 or later) | In version 2.6. Screen tests pass on the simulator, closed, half open and open. **Not tested on a device yet** |
| Deployment target iOS 13 or later (since 9 September 2026) | Done: iOS 17.0 |
| App icon 1024 x 1024, opaque, no alpha ([HIG](https://developer.apple.com/design/human-interface-guidelines/app-icons)) | Done: RGB, no alpha channel |
| Privacy manifest with required-reason APIs ([docs](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api)) | Done: UserDefaults CA92.1, DiskSpace E174.1, FileTimestamp C617.1; no tracking, no collected data |
| Usage strings for camera, Face ID, microphone and speech recognition | Done: all four compiled and checked in CI (microphone and speech recognition since Momentum, #20); **Device** for the prompts |
| Launch screen and orientation | Done: generated launch screen, portrait, iPhone only |
| `ITSAppUsesNonExemptEncryption` | Done: `NO` (see [EXPORT_COMPLIANCE.md](EXPORT_COMPLIANCE.md)) |
| `UIRequiredDeviceCapabilities` | Done: `arm64` only, set in `project.yml` (Apple's key documentation asks for it) |
| Screenshots: 1 to 10 per size (10 for iPhone, 5 for Apple Watch), PNG or JPEG, no alpha ([specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications)) | Done: 1320 x 2868, 1206 x 2622 and, for Apple Watch, 410 x 502; no iPad screenshots needed |
| Metadata limits ([app information](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information), [version information](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information)) | Done: checked by `tools/check_app_store.py` |
| Version 2.4.1, build number `(10000 + run number).attempt`, for example `10042.1` | Done |
| Bundle ID registered as an explicit App ID | **Maintainer** |

## App Store Connect answers

| Item | Answer | Status |
|---|---|---|
| Age rating | All None or No, giving 4+ (includes the two new questions due 12 January 2027) | **Maintainer** |
| App Privacy | Data Not Collected ([details](https://developer.apple.com/app-store/app-privacy-details/)) | **Maintainer** |
| Content rights | No third-party content | **Maintainer** |
| Price | Free | **Maintainer** |
| Export compliance | Not asked when the key is `NO`; if asked, OS encryption only | **Maintainer** |
| Sign-in required | Off | **Maintainer** |
| Review contact | Typed in App Store Connect, never committed | **Maintainer** |
| Version release | Manual | **Maintainer** |
| DSA trader status ([Apple](https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements/)) | Maintainer decision | **Maintainer** |

## Data safety for the first App Store version

| Item | Status |
|---|---|
| No stored property of a shipped SwiftData model changed; 2.4.1 uses schema 14.0.0 | Done |
| Upgrade tests from schema V1 to V13 stores | Done (CI) |
| Installing 2.4.1 over an earlier version keeps all data | **Device** (DEV-UPD and DEV-UPG tests) |
| Bundle ID unchanged, so sideloaded data carries over to the App Store build | **Maintainer** (App ID) and **Device** |
| Restore asks before restoring amounts above the limit; Cancel imports nothing | Done; **Device** |
| Users are told that TallySeam 1.5 and earlier releases cannot open backups made by 1.6 or later | Done: on the support page (App Store Connect does not show What's New for a first version; `release_notes.txt` is kept for the next version) |

## Phase F: production validation

Phase F (branch `phase-f/production-validation`, from `main` at `6efa119`) checked the release candidate area by area,
fixed confirmed bugs and corrected the documents. It allowed fixes only: no new features or settings, no SwiftData model
change, and no weaker security control. CI for the Phase F changes is pending; see [BUILD_STATUS.md](BUILD_STATUS.md).

### What was validated

| Area | Verified OK (by reading the code and running the local checks) |
|---|---|
| Performance | Startup work is small (counts only). Backup encryption, backup import, receipt decoding, OCR, PDF reading and CSV planning run off the main thread. Statement matching fetches by date range. No timers or endless animations; the launch animation is under about a second. No retain cycles found |
| Memory | Image decoding is capped (thumbnails at display size, source pixel limits). Backup files are capped at 300 MB on read and export. A backup near 300 MB holds several copies in memory at once; this is measured on a device, not fixed (DEV-ROB-08) |
| Accessibility | Reduce Motion is honoured. The privacy cover and launch splash are handled for VoiceOver. Icon-only buttons have labels. Charts have per-mark labels and data tables. Income and expense are not shown by colour alone. All text uses Dynamic Type |
| Financial accuracy | Money is Int64 minor units, converted only through Decimal; ISO 4217 exponents; rounding half away from zero; amounts capped at 10^13 minor units and sums never trap. Report ranges, refunds, transfers, other currencies, counted months, DST and leap years are handled. Split shares always add up to the total |
| Data integrity | Statement review, restore, Delete All Data and CSV import roll back on failure. Restore is checked in full, then added in one save; images written by a failed restore are deleted |
| Backup compatibility | v1 files from 1.5 open in 1.6 (same envelope, key derivation and cipher). v2 header, iteration and salt checks hold. Every stored property of all 20 models is in the backup; app settings are left out by design. Restore never overwrites an existing row |
| Update safety | Schema V7 is unchanged since 1.5; the store location and CloudKit `.none` are the same since 1.0. Preference keys are pinned by a test. A launch failure never deletes the store |
| Website | No scripts, forms, cookies or outside resources. Each page has one h1, a skip link and AA contrast. Labels and limits on the support page match the code. Privacy claims match the code and the privacy manifest |
| Metadata and screenshots | Character limits met; keywords exactly 100 bytes with no brand names. 6 screenshots per size, RGB, synthetic data only. Description and review-note paths match the app. `check_app_store.py --release` passes |
| Signing workflow | Tag and manual triggers only; secrets only in the `app-store` environment with a required reviewer; actions pinned by SHA; temporary keychain removed in an always-run cleanup; only the dSYM is uploaded; nothing submits for review |
| Acceptance checklist | Every DEV test was compared with the code. Wrong steps were corrected and missing tests added (below) |

Other checks: only camera, Face ID, microphone and speech recognition usage strings are needed; no `fatalError` in production code; debug-only code is
behind `#if DEBUG`; the icon has no alpha channel; notification permission is asked only when Bill Reminders is turned
on. Local tools passed during the audit: `check_app_store.py`, `check_app_store.py --release`, `check_sources.py`,
`check_workflows.py` and the 131 `tools/tests`.

### Fixes made

- Amount reading: statements read Indian grouping (1,25,000.00) and no longer misread decimal-comma amounts; receipts
  read Indian-grouped totals; "0.125" is refused instead of read as 125.00; a share count of "1,000" is refused instead
  of saved as 1 share.
- Split expenses: an edit, or a statement confirm with the statement amount, that would leave the shares larger than the
  expense is refused, and so is undoing a statement confirm when the shares would no longer fit. Edits that leave the
  amount, type, refund flag and currency alone always save. Undoing a statement-created transaction also removes its
  split shares and subscription link.
  Transaction save and delete, split changes and Record Payment roll back on a failed save.
- Accessibility: AA contrast for the filled teal buttons and the hero in dark mode, warning text, and income and expense
  amounts in light mode; summary cards use one column at accessibility text sizes; 44 pt month chevrons and category
  picker targets; spoken names for category icons; selected state for split participants; portfolio chart series told
  apart by line style and symbol, with a data table; receipt image labels; launch tagline contrast.
- The category donut centre says "Spending by category" instead of "Total".
- Subscriptions shows each bill's exact yearly cost (a $100.00 yearly bill no longer shows $99.96 a year). Split
  balances leave out shares on refunds. A CSV cell ".125" is refused like "0.125", and ".50" reads as 0.50.
- Accessibility on the remaining screens: dark text on the filled teal buttons in Getting Started and empty states, AA
  warning colour instead of orange text on the statement, reconciliation, backup and bills screens, AA red for over-budget
  and overdue text, 44 pt targets for the Budgets and Reconciliation chevrons, the clear-date and remove-account buttons,
  Subscriptions hero captions at AA, and a label on the full-size receipt image in a transaction.
- The diagnostic report file name uses the local date, like backups and CSV exports.
- Performance: faster search on the Transactions and Choose Transaction screens, statement line review, receipt duplicate
  check, Home and the Import tab. Restore and CSV import keep a progress indicator up until the save is done. CSV files are
  read and exported off the main thread.
- The Delete All Data text now says which settings stay. Export file names use the local date.
- Documents: the device checklist was corrected and extended (see below); TestFlight internal testing steps; the profile
  file name in RELEASE_SIGNING.md; the ruleset bypass statement in MAINTAINER_GUIDE.md; the support page now says
  settings are not in a backup and what 1.5 shows for a 1.6 backup, and its internal maintainer note was removed; the
  privacy policy mentions Apple's opt-in crash and usage sharing; `release_notes.txt` no longer says "First App Store
  version"; the 5.2.1 row now matches the app.
- New device tests: Organize (categories, payment methods, investments, splits, subscriptions), receipt duplicate,
  interrupted backup and restore, backup memory near 300 MB, time-zone change, passcode removed, lock-on drafts,
  contrast and Increase Contrast, an over-limit amount stored by 1.5, the 1.6 paths in the iOS 17 run, the slow-start
  launch, and iPad compatibility mode. The recording template has every section and every device.

### Not fixed, with reasons

| Finding | Reason |
|---|---|
| Default subscription types (and categories) come back on the next launch after the user deletes all of them | Needs a seeding change (a one-time flag); deferred. Already in 1.5 |
| A backup near 300 MB holds several full copies in memory | Device test DEV-ROB-08 added instead; decide on a code change after measuring |
| Monthly bills due on the 29th or 30th drift to the 31st | Needs a stored anchor day, which is a schema change. Documented as a known limit |
| System red on the Set Up Accounts remove icon | Icon only, not text; left as it is |
| Rollback paths after a failed save are not unit-tested; other save sites are not wrapped | No way to make an in-memory SwiftData save fail in a test. Only the methods named in the finding were changed |
| No field-by-field backup round-trip test for payment methods, categories, accounts, sessions, aliases and subscription links | Test file was outside the Phase F fix groups. A manual comparison found every stored property covered today |
| Progress indicators for restore and CSV import | Checked on a device (DEV-BAK-08, DEV-ROB-02), not by unit tests |
| Bank and card issuer names in the app (5.2.1) | Owner decision (blocker 11). App text was not changed |
| Support contact needs a GitHub account (1.5) | Owner decision (blocker 5). The site checker was not changed |

## Momentum Part 2 (Phases 11–20)

| Item | Status |
|---|---|
| Schema 11.0.0 migration (V10 to V11, lightweight) and backups of the new data | Done: CI migration and backup tests |
| App Shortcuts (Siri, Spotlight, Action button) | Done in the app target; **Device** |
| Home Screen widgets | Embedded from 2.3: see [Version 2.3](#version-23) |
| Apple Watch app and complications | Embedded from 2.3: see [Version 2.3](#version-23) |
| Privacy policy updated for Tally Tap staging, Insights summary, Money Wrapped images and Family Sharing | Done in `site/privacy.html` (effective 12 December 2026); **Maintainer** publishes it with the release (manual Pages workflow) |
| App Privacy answers | Unchanged: Data Not Collected. Family snapshots and Wrapped images leave the device only when the user shares them |
| Metadata for the Momentum release | Drafts in [APP_STORE_METADATA_DRAFT.md](APP_STORE_METADATA_DRAFT.md); copy after device tests |
| Independent pre-release security audit remediation | Separate from Momentum and unverified; **Maintainer** before public release |

## Version 2.3

The app is now five signed parts. The tables above were checked for 2.2.2; this is what 2.3 adds.

| Item | Status |
|---|---|
| Widgets, Control Center buttons, share extension, Apple Watch app and complications are embedded in the app | Done in `project.yml`. The App Groups, App IDs, profiles and secrets were set up on 23 December 2026 ([APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md)) |
| All tests pass on the commit that is submitted | **Maintainer** checks **iOS Build** on `main` before submitting. The TestFlight upload of 2.3 does not wait for the tests ([RELEASE_SIGNING.md](RELEASE_SIGNING.md)) |
| One privacy manifest for each part | Done, checked by `tools/check_app_store.py`. The share extension declares DiskSpace E174.1 and FileTimestamp C617.1; the other three embedded parts declare nothing; no tracking, no collected data |
| App Privacy answers | Unchanged: Data Not Collected. The parts have no network code. The iPhone and its paired watch talk to each other directly |
| Privacy policy: widgets, Apple Watch, shared files, Siri | Done in `site/privacy.html` (effective 23 December 2026); **Maintainer** publishes it before the release (manual Pages workflow) |
| Description and review notes | Done: `appstore/` names the widgets, the Apple Watch app, sharing, and Siri and Shortcuts |
| Apple Watch screenshots | **Maintainer.** App Store Connect asks for them because the app contains a watch app. `tools/check_app_store.py` doesn't check them |
| iPhone screenshots | Taken before 2.3's new look; **Maintainer** runs `screenshots.yml` again and reviews them |
| [4.4](https://developer.apple.com/app-store/review/guidelines/#4.4) Extensions | Written: help and settings are in Settings > Widgets, Settings > Apple Watch and the inbox's "Share from Photos or Files". The share screen shows only what was shared. No advertising in any part |
| Everything only a device can show | **Device:** [DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md) sections 26 to 28 |

## Version 2.4

| Item | Status |
|---|---|
| Name and goals are typed by the person and stay on the iPhone. A name leaves it only inside something the person shares, after a preview | Done. App Privacy stays Data Not Collected |
| Description and review notes match 2.4.1 | Done |
| Privacy policy: name, statement reminders, achievement cards | Done in `site/privacy.html`; published with "Publish website (manual)" after the merge of 2.4.1 |
| iPhone and Apple Watch screenshots | Done: taken from 2.4.1 |
| Device archive with all five parts | Done for 2.4.1, unsigned: [BUILD_STATUS.md](BUILD_STATUS.md) |
| Everything only a device can show | **Device:** [DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md) sections 26 to 31 |
