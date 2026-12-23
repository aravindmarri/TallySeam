# Security policy

TallySeam is an offline personal finance recordkeeping app for iPhone, with widgets and an Apple Watch app. It is maintained by one person, in their own time.
This page explains how to report a security problem privately, and what to expect after you do.

## Supported versions

| Version | Supported |
|---|---|
| 2.2.x | Yes |
| Older than 2.2 | No |

Only the latest release line gets security fixes. Please check that a problem still happens in the latest release, or on
`main`, before you report it.

TallySeam is not on the App Store yet. Once it is, the latest App Store version will be the supported version.

## How to report a vulnerability

Report it privately through GitHub private vulnerability reporting:

1. Open the repository's **Security** tab.
2. Choose **Report a vulnerability**.

Direct link: <https://github.com/aravindmarri/TallySeam/security/advisories/new>

The report stays private between you and the maintainer until an advisory is published. You need a GitHub account to send
one.

## What not to do

- Don't open a public issue, pull request or discussion about a vulnerability before it is fixed.
- Don't post exploit details, proof-of-concept files or crash logs that reveal the problem in public.
- Don't include real personal or financial data in your report. No real bank statements, receipts, account numbers,
  backups, screenshots with real data or unreviewed diagnostic reports.
- Never test against other people's devices, backups or data. Only test on devices and data you own.

## What to include

A good report helps the maintainer reproduce the problem quickly. Please include:

- The TallySeam version (Settings > About > Version) and, if you know it, the build number or the CI run you installed from.
- The iOS version and the iPhone model.
- How you installed the app (for example, the unsigned IPA from CI re-signed with your own Apple Account, or your own build
  from source).
- Clear steps to reproduce the problem.
- What an attacker could do, and what they would need first (for example, a crafted file the user imports, or access to the
  device).
- Proof-of-concept files made with synthetic data only, such as a crafted CSV, PDF or backup file with made-up values.
- Any suggested fix, if you have one.

## What happens next

- The maintainer will acknowledge the report when possible. This is best effort. There are no guaranteed response or fix
  times.
- The maintainer will try to confirm the problem and may ask you questions in the private advisory.
- Fixes are developed privately, then released.
- Disclosure is coordinated. Please keep the details private until a fix is released and the advisory is published. The
  maintainer will agree a disclosure date with you where possible.
- You will be credited in the advisory if you want to be. Tell the maintainer how you would like to be named, or that you
  prefer to stay anonymous.
- Confirmed and fixed issues get a GitHub Security Advisory. A CVE is requested through GitHub where appropriate.

## Scope

In scope:

- The source code of the app and its parts in this repository: `TallySeam/`, `TallySeamWidgets/`, `TallySeamShare/`,
  `TallySeamWatch/`, `TallySeamWatchWidgets/`, and the shared folders `Shared/`, `SharedUI/`, `SharedIntents/` and
  `SharedImport/`.
- The CI workflows (`.github/workflows/`), the rulesets (`.github/rulesets/`) and the tools they run (`tools/`).
- The release process: tags, and the unsigned IPA and dSYM artifacts that CI builds from `main`.

Out of scope:

- Bugs in iOS, Apple frameworks or Apple hardware. Please report those to Apple.
- Issues that need a jailbroken device, or physical access to an unlocked iPhone. TallySeam's protections are limited in
  these situations, because it relies on iOS to protect its files. Reports of this kind are usually treated as hardening
  ideas, not vulnerabilities.
- Social engineering of the maintainer, contributors or users.
- Third-party forks, and IPAs that were rebuilt or modified outside this repository. Only builds produced by this repository's iOS Build
  workflow from `main` are covered.
- Third-party signing and sideloading tools, such as Sideloadly or AltStore.

## No bug bounty

There is no bug bounty. Reports are very welcome, but there is no payment or reward.

## Security model

This is a short, high-level summary. The full threat model is in [docs/THREAT_MODEL.md](docs/THREAT_MODEL.md). TallySeam aims
to keep your records private on your iPhone. It does not claim to be immune to every attack.

- **Local storage.** Data is kept in a local SwiftData store in the app's Application Support folder. CloudKit sync is
  turned off. The store folder uses iOS Data Protection with the "complete until first user authentication" class, so the
  files are encrypted at rest until the first unlock after the iPhone restarts. Receipt images use the stronger "complete"
  class, so they are encrypted whenever the iPhone is locked.
- **Device backups.** iCloud Backup and computer backups include TallySeam's data. If you back up
  to a computer, turn on Encrypt Local Backup.
- **Optional app lock.** Settings > Security can require Face ID, Touch ID or the device passcode to open the app. It uses
  Apple's LocalAuthentication framework. When the lock is on, the app locks each time it goes to the background. Turning the
  lock on or off needs authentication, and Delete All Data keeps the setting. The app lock controls access to the app's
  screens. It does not add a separate layer of encryption, and it relies on the passcode, Face ID or Touch ID set up in iOS.
- **Privacy cover.** Whenever the app isn't active, for example in the app switcher, a cover hides the whole app, including
  open sheets and alerts.
- **Widgets and Apple Watch.** They get one small summary (allowance status, ring counts, how many entries wait) and can't reach
  the database. Amounts are off by default, and with the app lock on they get only that fact. The iPhone and its paired watch talk
  to each other directly. A payment noted on the watch only becomes an unfinished entry.
- **Shared files.** A file shared to TallySeam waits in a folder with "complete" Data Protection that only the app and its share
  extension can open, outside device backups, for at most 7 days. It is read only while TallySeam is unlocked.
- **Siri and Shortcuts.** Actions open a screen or prepare an entry for review, behind the app lock. They never speak, show or
  return a figure. No URL scheme is registered.
- **Encrypted backups.** Exported backups are encrypted with a password of at least 8 characters. The password is
  Unicode-normalised (NFC), then the key is derived with PBKDF2-HMAC-SHA256 (600,000 iterations by default) and a random
  salt. The data is sealed with AES-256-GCM, and the file header is authenticated. New backups use a binary version 2 file;
  version 1 backups from earlier builds still open. A backup is only as strong as its password, and the password can't be
  recovered. Where you save a backup file is your choice. Other exports, such as CSV files, are not encrypted.
- **Restore checks.** A backup is checked in full before anything is added, and then added in one save, so a failed import
  adds nothing. Backups from a newer version are refused. Over-long titles, names and notes are shortened, amounts above the app's limit are
  restored at the limit, and receipt images that aren't normal-sized JPEGs are left out. Restore only adds; it never changes
  or deletes what is already on the device.
- **Input limits.** Imported files, amounts, text and the work spent parsing them are limited, to keep a crafted file from
  crashing or stalling the app. See [Input limits](docs/THREAT_MODEL.md#input-limits).
- **No network code.** The app has no networking code, no third-party packages, no accounts and no analytics. CI enforces
  this: `tools/check_sources.py` rejects networking APIs and web addresses in Swift sources (except a few links on the About
  screen, which open in Safari), and the IPA check fails if the app links the Network, CloudKit or WebKit frameworks or
  bundles third-party frameworks.
- **On-device processing.** Receipt text recognition uses Apple Vision on the device. Optional Apple Intelligence features use
  the on-device model only. Statement text goes into the prompt as one cleaned, delimited line of at most 200 characters,
  marked as data. Answers are checked before they are shown, and they are only suggestions: nothing is applied without a tap.
- **Diagnostics.** Developer Diagnostics is off by default and stays on the device unless you export a report. Records older
  than 7 days are deleted at every launch, even when diagnostics are off. See [docs/DIAGNOSTICS.md](docs/DIAGNOSTICS.md).
- **Privacy manifests.** The app and each embedded part include a privacy manifest (`PrivacyInfo.xcprivacy`) that declares no
  tracking and no collected data.

TallySeam is a recordkeeping app. It is not a bank, broker, financial institution or advisory service, and it does not
connect to any of them.

## Repository and build security

- **Private vulnerability reporting**, **secret scanning** and **push protection** are enabled for this repository.
- **Code scanning:** CodeQL analyses the Swift code and the GitHub Actions workflows, and OpenSSF Scorecard checks the
  repository's supply-chain practices. Results appear under the Security tab.
- **Protected branches and tags:** changes reach `main` only through pull requests with passing checks, and release tags
  cannot be moved or deleted. The rules are kept in [`.github/rulesets/`](.github/rulesets) and described in
  [GOVERNANCE.md](GOVERNANCE.md#repository-protection).
- **CI isolation:** workflows use actions pinned to full commit SHAs and read-only permissions by default. Pull requests,
  including those from forks, run with the `pull_request` trigger and no secrets. `tools/check_workflows.py` checks these
  rules, and the maintainer reviews every change to workflows and tools, because a pull request runs its own copy of them.
  Dependabot keeps the pinned actions up to date.
- **Traceable builds:** the unsigned IPA is published only for runs on this repository's branches, never for pull requests.
  It comes with a SHA-256 checksum and the source commit, and builds from `main` carry a signed build provenance
  attestation.
- **Signing credentials:** the certificate, the provisioning profiles and the App Store Connect key live only as secrets of a
  protected deployment environment that requires the maintainer's approval and that pull request workflows cannot use. The
  repository holds none. See [docs/RELEASE_SIGNING.md](docs/RELEASE_SIGNING.md).
