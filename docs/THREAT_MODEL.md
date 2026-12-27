# Threat model

This page describes what TallySeam protects, from whom, and how. It covers the app and the parts embedded in it: widgets and
Control Center buttons, the share extension, and the Apple Watch app with its complications. The repository and
the build pipeline are covered in [SECURITY.md](../SECURITY.md#repository-and-build-security).

TallySeam is an offline recordkeeping app. It has no network code, no accounts, no servers and no third-party packages. Its
main protection is that your data stays inside the app on your iPhone, and iOS protects the app.

## Scope and assets

| Asset | Where it lives |
|---|---|
| Transactions, categories, payment methods (last four digits only), bills, budgets | SwiftData store in Application Support |
| Imported statements, statement lines and matches | SwiftData store |
| Receipts: images and the text read from them | JPEG files in Application Support; text in the store |
| Investments and monthly check-ins | SwiftData store |
| Split people, shares and settle-up records | SwiftData store |
| Encrypted backups | Files you export and keep where you choose |
| Files shared from other apps, until you review or remove them (at most 7 days) | `SharedFiles/` in an App Group that only the app and its share extension have |
| The glance: only what your privacy level allows, from nothing but quick actions up to ring and review counts, the allowance's and the budget's state, and three amounts | `TallyGlance.json` in the App Group of the widgets, and a copy on the paired watch |
| Payments noted on Apple Watch, until they are in the Financial Inbox | One file on the watch (at most 7 days); one file each in `Application Support/Watch/Captures` on the iPhone (at most 30 days) |
| Diagnostics: logs, crash reports and performance times | `Application Support/Diagnostics/`, apart from financial data |

## Trust boundaries

- **The app sandbox.** iOS keeps other apps out of TallySeam's files. Everything inside the sandbox is trusted.
- **Files you import.** PDF, CSV, text and image files picked in Files or Photos are untrusted. They are read into memory, and
  the original file is not kept. Every reader has size and work limits (see [Input limits](#input-limits)).
- **Files from the share sheet.** Shared files are untrusted like picked ones, and so is everything in the folder they wait in.
  The share extension only checks type, size and count and makes a copy; TallySeam checks each note and fingerprint again and
  reads a file only inside the app lock. See [SHARE_EXTENSION.md](SHARE_EXTENSION.md).
- **Backup files.** A backup you import is untrusted until it is decrypted and checked. Anyone may have made or changed it.
- **The on-device Apple Intelligence model.** Optional and off by default (iOS 26). Its input contains untrusted statement
  text, and its answers are treated as untrusted suggestions.
- **Shortcuts actions (Tally Tap).** Input from the user's own automation is untrusted. The action needs device
  authentication, writes one protected staging file and reads nothing; staged files are validated again and used only
  inside the app lock.
- **Entries from Siri and Shortcuts (Add an Entry).** Untrusted text or values. Cleaned, bounded, read by the same fixed rules
  as Tally Voice and opened only as a review. They wait in memory for at most five minutes and are never logged. The
  action needs device authentication, reads no record and answers with fixed sentences.
- **Family snapshot files.** Untrusted until decrypted and checked, like backups, under their own format tag.
- **Widgets and complications.** They run outside the app and outside its lock, and what they draw can be seen without unlocking
  TallySeam. They get one small file and have no code for the database. One resolver decides which of four privacy levels
  counts, the file holds only what that level allows, and the rules are applied again when it is read and for each widget's place.
- **Requests to open a screen.** Widget taps, Control Center buttons, App Shortcuts and reminders name a screen and carry nothing
  else, except a bill's id in a bill reminder. The widgets' addresses aren't a registered URL scheme, so other apps and
  websites can't send them. Every request waits for the app lock.
- **Siri.** Speech to Siri is handled by Apple before TallySeam gets the text, and may leave the device. TallySeam gives Siri fixed sentences and no
  figures.
- **Apple Watch link.** Messages from the paired watch are untrusted: size-limited and validated on arrival, kept in
  protected files, validated again and turned into unfinished drafts only inside the app lock, once for each id.
- **Notifications and the app switcher.** Bill reminders and the app switcher snapshot can be seen without opening the app.
- **Device backups.** iCloud Backup and computer backups include TallySeam's data. Their protection is set up by you in iOS.
- **CI and release artifacts.** The unsigned IPA and dSYM files are built by GitHub Actions. See
  [SECURITY.md](../SECURITY.md#repository-and-build-security).
- **Release signing.** The signed TestFlight upload runs only on a `v*` tag or by hand, after the maintainer approves the
  `app-store` environment. Signing credentials exist only as secrets of that environment. See
  [RELEASE_SIGNING.md](RELEASE_SIGNING.md).

## Adversaries

In scope:

- Someone who gives you a crafted file to import: a PDF, CSV, text file, image or backup.
- Someone who sees your phone while TallySeam is open or in the app switcher, or picks up the unlocked phone.
- Someone who has a copy of one of your backup files, but not its password.
- Text inside an imported statement that tries to instruct the Apple Intelligence model.

Out of scope:

- A jailbroken or otherwise compromised device.
- A physical attacker who knows your device passcode.
- Bugs in iOS, Apple frameworks or Apple hardware.

## Threats and mitigations

Mapped to [OWASP MASVS v2](https://mas.owasp.org/MASVS/). MASVS-NETWORK does not apply: the app has no network code, and
CI rejects networking APIs and frameworks.

| Threat | MASVS control | Mitigation |
|---|---|---|
| Records read from the device's storage | MASVS-STORAGE-1 | Local SwiftData store with CloudKit off. The store folder uses Data Protection "complete until first user authentication". Receipt images use "complete". |
| Personal data leaks into logs or diagnostics | MASVS-STORAGE-2 | Diagnostics are off by default and record only events from a fixed catalog, never free text or financial data. They are excluded from device backups and TallySeam backups, and kept for at most 7 days. |
| A copied backup file is opened or changed | MASVS-CRYPTO-1, MASVS-CRYPTO-2 | PBKDF2-HMAC-SHA256 with 600,000 iterations and a random 16-byte salt. AES-256-GCM with a random nonce. The header is authenticated. Passwords have at least 8 characters. |
| Someone opens the app on an unlocked phone | MASVS-AUTH-2 | Optional app lock with Face ID, Touch ID or the device passcode (LocalAuthentication). It locks each time the app goes to the background. Turning it on or off needs authentication, and Delete All Data keeps the setting. If the setting can't be read, the app stays closed and tries again; it is never taken as off. |
| The app switcher snapshot shows amounts or receipts | MASVS-PLATFORM-3 | A cover window above alerts hides the whole app, including sheets, full-screen covers and alerts, whenever the app is not active. It comes down only after the screen below is drawn again, with the amounts hidden that should be. |
| Bill reminders show private details on the Lock Screen | MASVS-PLATFORM-3, MASVS-PRIVACY-1 | Reminders are off by default. By default a reminder has no bill name or amount. Delivered reminders that no longer apply are removed. |
| A check-in or a learned routine reveals habits or money | MASVS-PRIVACY-1, MASVS-PLATFORM-3 | Reminder texts are fixed sentences without amounts, counts or names. Check-ins are shown only after the app lock opens, and hide the number of records while amounts are hidden. Opening times are kept only with Learn My Routine on, as quarter hours, for 28 days, on the device, outside backups. Turning it off, Reset Personalization and Delete All Data remove them. |
| A widget, a complication or the watch shows money to someone else | MASVS-PLATFORM-3, MASVS-PRIVACY-1 | Four privacy levels, chosen separately for widgets and for the watch; both start without anything about money. With the app lock on, widgets and the watch offer actions only and the glance holds only that fact (the watch also gets the currency for its keypad) until you choose more for that time, and never an amount then. An unreadable setting means actions only. Amounts also stay out while an amount is hidden in the app. The Lock Screen and StandBy get actions only unless you allow progress there. Without amounts, bars are in whole tenths. Amounts are marked privacy-sensitive, and the watch covers them when the wrist is down. No merchant, name, note, account, category, balance or income is ever in the file. Delete All Data removes it and tells the watch to forget its copy. |
| Another app or a website opens a screen or starts an entry | MASVS-PLATFORM-1 | No URL scheme is registered. Only the fixed widget addresses are accepted, letter for letter. A request opens a screen behind the app lock, saves nothing and expires after five minutes. |
| A payment from the watch is lost, doubled, forged or read | MASVS-STORAGE-1, MASVS-CODE-4 | It is written to a protected file before it is confirmed. That file can be created while the iPhone is locked but not read until it is unlocked, and is excluded from device backups. Its id prevents a second entry. Version, currency, amount, note length and age are checked on arrival and again inside the app lock. It only ever becomes an unfinished draft. Payments noted before a Delete All Data are refused. |
| A crafted import file crashes the app, exhausts memory or hangs it | MASVS-CODE-4 | Size, count, text, pixel and work limits on every reader. Amounts are capped, and totals stop at the largest value instead of crashing. |
| A shared file is read by widgets, the watch or another app, or stays behind | MASVS-STORAGE-1, MASVS-PRIVACY-1 | A separate App Group that only the app and the share extension have. Complete Data Protection, random file names, excluded from device backups. Deleted when the import holds it, on Remove, after 7 days and by Delete All Data; copies of an interrupted or cancelled share are deleted too. |
| A shared file is crafted, swapped, or records something by itself | MASVS-CODE-4, MASVS-PLATFORM-1 | The first bytes decide the format. Copies are made in small pieces with a size limit and a storage check. Notes are at most 4 KB and validated, links are never followed, and a copy whose SHA-256 no longer matches isn't used. The extension parses no content and opens no store. Each file goes through the same readers, limits, duplicate checks and confirmation as a picked one. |
| A name in a snapshot pretends to be someone else | MASVS-PLATFORM-3 | The snapshot says that the name is what the sender typed. Only someone with the passphrase could have made or read the file. |
| A crafted backup file damages existing data | MASVS-CODE-4 | Restore checks the whole backup first, then adds everything in one save. If anything fails, nothing is added. |
| Statement text tries to instruct the on-device model | MASVS-CODE-4 | The text is cleaned, shortened and delimited as data. Answers are checked, and nothing is applied without a tap. |
| Tally Voice records or leaks what was said | MASVS-PRIVACY-1, MASVS-STORAGE-2 | Listening starts only on a tap, lasts at most 30 seconds and stops on Cancel, the time limit, leaving the app, locking, a call or a lost microphone. Recognition is on-device only, with no server fallback. Audio is never written to a file; the words stay in memory until the screen closes or the app locks, and are never logged or backed up. |
| A spoken or typed sentence tries to give the app instructions | MASVS-CODE-4 | Fixed parsing rules read only amounts, dates, names and payment words; commands are ignored and never run. An optional on-device model can only tidy a name, and only with words that were said. Nothing is saved without a tap on Record or Save to Inbox. |
| A Shortcuts automation sends crafted or excessive payment input (Tally Tap) | MASVS-CODE-4 | Four optional text fields only, with no field for card numbers, codes, notes or a status. Lengths, characters, amounts, currencies and dates are validated; hidden characters and long digit runs are removed; amounts are read exactly or not at all. At most 20 captures wait, in memory. Nothing in the text is a command or a status, and a capture is only an unconfirmed draft until the user confirms it went through. |
| Tally Tap exposes or records a payment without the user | MASVS-AUTH-2, MASVS-PRIVACY-1 | Off by default. The action requires device authentication (not the default "always allowed"), reads no store, lists no accounts and answers only with fixed sentences that name no merchant, amount or card. Nothing is saved, read or shown until TallySeam's own app lock opens, and nothing is recorded without the user's confirmation. No background work, notifications or network. Other actions in the user's own automation are outside TallySeam's control; the setup guide and privacy screen say so. |
| A CSV export runs formulas in a spreadsheet | MASVS-CODE-4 | Text cells, including the currency, are neutralised. Amounts stay plain numbers. |
| A vulnerable dependency | MASVS-CODE-3 | No third-party packages. CI actions are pinned to commit SHAs. |
| Signing credentials leak from CI, or an unreviewed build is uploaded | MASVS-CODE-3 | Credentials are secrets of the `app-store` environment only, readable after the maintainer approves each run, on a `v*` tag of a commit already on `main`. Pull request workflows can use no secrets or environments, secrets are passed through `env:` only, the keychain and key files are temporary and deleted in an always-run step, and the signed IPA is never uploaded as an artifact (`tools/check_workflows.py` rules 6 to 9). Uploading makes a build available for TestFlight only; App Store submission and release are manual. |
| A tampered or rebuilt IPA | MASVS-RESILIENCE-2 | No runtime tamper or jailbreak detection, by design. Builds from `main` come with a SHA-256 checksum and a signed build provenance attestation. |
| The app collects more than it needs | MASVS-PRIVACY-1, MASVS-PRIVACY-3 | Only the last four digits of account numbers are kept. Receipt images are re-encoded without metadata. The privacy manifest declares no tracking and no collected data. |
| You can't see or remove your data | MASVS-PRIVACY-4 | Encrypted export, CSV export, deleting saved statements, and Delete All Data. |

## Input limits

| Input | Limit |
|---|---|
| One amount | At most 10^13 minor units (100 billion in a two-decimal currency), when typed, imported, parsed or restored |
| Totals | Stop at the largest 64-bit value instead of overflowing |
| Files per import | At most 20 files in one pick |
| Any imported file other than a backup | At most 50 MB |
| Files from the share sheet | At most 10 in one share and 20 waiting. Images 25 MB, PDF 50 MB, CSV and text 10 MB. Kept for at most 7 days |
| Glance for widgets and the watch | At most 16 KB |
| A payment from Apple Watch | At most 2 KB, a note of at most 60 characters, at most 7 days old. At most 20 wait on the watch and 50 on the iPhone |
| An entry from Siri or Shortcuts | One at a time, in memory, for at most five minutes |
| PDF | At most 300 pages and 5,000,000 characters of text. A scanned page is read with OCR only if the rendered page is at most 40 megapixels |
| CSV and text files | At most 10 MB. CSV: at most 50,000 rows, 200 columns per row and 100,000 characters per value |
| Images | At most 50 MB. The header may claim at most 120 megapixels for JPEG, HEIC and HEIF, and 50 megapixels for other formats. Images are scaled down while decoding where the format allows, and stored as JPEG of at most 2400 px on the longest side |
| Statement text | Descriptions are cut to 1,000 characters. Text saved from a statement is cut to 10,000 characters per field, and the file name to 1,000 |
| Dates | CSV and statement dates must have a year from 1900 to 2200. Two-digit years are read as 20xx |
| Statement amounts | An amount too large to store is shown as an issue ("The amount is too large") |
| Running-balance check | At most 2^20 in/out combinations per document. Groups of more than 16 lines are not solved |
| Loans and debts | At most 200 loans, 50,000 loan payments, 20,000 balance rows, 5,000 rate changes, 500 personal debts with 20,000 entries, and 200,000 transaction purposes. A rate is 0% to 100% with up to three decimals; a term is at most 600 months |
| Backup file | At most 300 MB, on export and on import |

## Backups

Format:

- New backups are version 2: a binary file that starts with the bytes `TSBK` and a newline, then a one-line JSON header
  (format, version, key derivation, iterations, salt, cipher), a newline, and the sealed data.
- Version 1 backups (a JSON envelope) made by earlier builds still open.
- The format, version, iteration count and salt are bound to the sealed data as authenticated data, so changing them makes
  the file fail to open. The key derivation and cipher names must match exactly.
- The password is Unicode-normalised (NFC) before the key is derived. A version 1 backup is also tried with the password
  exactly as typed.
- A file version or payload version newer than this build is refused with a message to update the app. Earlier builds,
  which write version 1, can't open version 2 backups.

Restore:

- Titles, names, notes and descriptions over 10,000 characters (statement file names over 1,000) are shortened. The
  summary says how many.
- If any amount is over the cap, restore stops before writing anything and asks first. Only after you choose Restore at
  Limit are those amounts restored at the cap; Cancel imports nothing. A negative amount where the app never stores one,
  a duplicate id, or other data the app could never have produced, rejects the whole backup.
- A receipt image is restored only if it is a JPEG of at most 25 MB and at most 4096 px on each side. Only the image header
  is read for this check. Other images are left out, and the receipt is kept without its image.
- Every check runs before anything is written. Then all items are added in one save. If any step fails, the save is rolled
  back and images written during the restore are deleted.
- Restore only adds. An item whose id is already on the device is skipped. Some items that match one already there,
  such as a category with the same kind and name, are merged into it. Nothing on the device is changed or deleted.

Loans, debts and purposes (the optional `liabilities` section):

- The section is validated with the rest of the backup before anything is written. A duplicate id, a count over a limit,
  an amount, rate or date out of range, a link to a row that isn't in the backup, a payment breakdown that doesn't add up
  to its transaction, mixed currencies, or two rows that claim one transaction rejects the whole backup.
- A restored purpose, loan payment or reimbursement link is applied only to a transaction added by the same restore. A
  backup can't change how a transaction already on the device is counted, lower a loan balance already on the device, or
  delete anything. What is left out is counted in the restore summary.
- A purpose the build doesn't recognise is treated as not classified and skipped.

## Privacy controls

- **Hidden amounts.** The eye beside income and net worth, and Settings > Privacy Options, replace those amounts on Home and in
  Net Worth with a mask that never depends on the amount, for VoiceOver too. It is for someone looking over your shoulder. It is
  not authentication: anyone holding the unlocked phone can show them again, and other screens, reports and backups still
  have them. Use the app lock for that.
- **Shared files.** The share screen shows file names and sizes, never content. After a share, the copy waits outside every
  backup. The Financial Inbox and the sheet that list it are behind the app lock and the privacy cover.
- **Achievement cards.** Made only from the achievement catalog's own words and, when the user includes it, their name, so no
  record can reach one. They leave the app through the system share sheet, when the user asks.
- **Name and goals.** Optional, in `UserDefaults`, outside TallySeam's backups. The name is shared only where Include My Name is
  on, after a preview. In a family snapshot it is encrypted with the rest and never in the file's name. It is a label the
  sender typed and proves nothing. Characters that change the direction of text are removed.
- **Statement reminders.** Dates, identifiers and choices for each account are kept in `UserDefaults`, never a bank's name, an
  amount or a file. A reminder says only that a statement may be ready.
- **Privacy cover.** A separate window above the alert level covers the app whenever it isn't active. It never takes focus,
  so drafts and sheets underneath are kept while the app is only inactive. When the app lock locks the app (on going to
  the background), open sheets close and unsaved drafts are discarded.
- **Launch animation.** It is only a cover above the app and shows no financial data. The app underneath, including the
  lock and onboarding, is created and shown at the same time, so it is never skipped, and the privacy cover window stays
  above the animation. It plays once per process, never over the startup error screen. With the lock on, the lock screen
  is underneath it and the first automatic Face ID prompt waits until it has gone (under a second); the lock state itself
  is not changed. The covered app is hidden from VoiceOver while it shows.
- **Notifications.** Bill reminders are off by default and are local notifications. Unless you turn on Show Bill Names and
  Amounts, a reminder says only that a bill is due. All delivered reminders are removed when reminders are turned off. A
  delivered reminder with a bill name and amount is removed when details are turned off, or when its bill is deleted,
  paused or paid. Other apps' notifications are never touched. The daily reminder is off by default too. It can say that a
  review is ready or that something is waiting, never what: no amount, count, name or time of use.
- **Smart Check-Ins.** The times and questions are worked out on the device by fixed rules
  ([CHECK_INS.md](CHECK_INS.md)). What is kept, in `UserDefaults`: the choices, which kind of check-in was shown on which
  day and how it was answered (60 days), and with Learn My Routine on the quarter hours TallySeam was used in (28 days).
  An inbox item is remembered by a short one-way code. Anyone who can read the app's container could learn on which days
  and at what times it was used, as they could from the records' own dates. When TallySeam locks, an unanswered check-in
  leaves the screen.
- **Diagnostics retention.** At every launch, even with diagnostics off, records older than 7 days are deleted, and the
  oldest logs are deleted until the total is at most 5 MB. A leftover diagnostic export is deleted at launch too. Turning
  diagnostics off also deletes records older than 7 days. See [DIAGNOSTICS.md](DIAGNOSTICS.md).
- **Loans and debts.** Loan names, lenders, balances and the names of people you lent to or borrowed from are shown only
  inside the app, behind the app lock and the privacy cover. They are not given to widgets, the Apple Watch app, App
  Shortcuts or Siri. A loan's reminder is a bill reminder and follows the same rule: no name or amount on the Lock Screen
  unless Show Bill Names and Amounts is on. Names are typed; Contacts is never read. Purpose suggestions are worked out on
  the device from stored records, never from notes, and are never applied without your confirmation.
- **Pasteboard.** The app's code never reads the pasteboard. It writes to it only when you tap Copy Event in Developer
  Diagnostics or Copy Passphrase in Family Sharing. A copied passphrase is local to the iPhone and expires after 60 seconds;
  until then other apps can ask to paste it. Text you select and copy yourself goes through the iOS menu.
- **Saved CSV mappings.** The remembered column mapping is stored under a SHA-256 hash of the header names, not the header
  text.
- **Privacy manifest.** `TallySeam/Resources/PrivacyInfo.xcprivacy` declares no tracking, no tracking domains and no
  collected data. It lists the required-reason APIs the app uses: UserDefaults (CA92.1), disk space (E174.1) and file
  timestamps (C617.1). The share extension has its own, `TallySeamShare/PrivacyInfo.xcprivacy`, with disk space (E174.1)
  and file timestamps (C617.1) only. The widgets, the watch app and its complications each have one that declares nothing.

## Residual risks

These limits come from the design and are not expected to change:

- The app lock controls access to the app's screens. It does not add encryption. Anyone who knows the device passcode can
  open the app.
- The database is encrypted at rest until the first unlock after a restart. After that, it relies on iOS app isolation to
  keep it private.
- iCloud Backup and computer backups include TallySeam's data. Turn on Encrypt Local Backup for computer backups.
- A backup is only as strong as its password, and the password can't be recovered. CSV exports are not encrypted.
- If you turn on Show Bill Names and Amounts, reminders show them on the Lock Screen.
- Statement parsing and suggestions can be wrong. Review every preview and suggestion before you save it.
- A loan balance, breakdown or rate is only as right as what you typed from your lender's statement. Repayment
  schedules, the simulator and the planner are estimates and are labelled as estimates.
- A Tally Tap capture staged while TallySeam is locked sits in a file until the next unlock (at most 7 days). Data
  protection keeps it unreadable while the device is locked, but it is readable to the app's own process after unlock.
- A shared file waits as an ordinary protected file, not encrypted by TallySeam, for up to 7 days: unreadable while the
  iPhone is locked, readable to TallySeam's own processes after that. The app lock doesn't cover the share screen itself,
  so anyone holding the unlocked iPhone can add a file, but not see what is waiting.
- The glance is readable to the widget extension after the first unlock since a restart. Anyone who can see the Home Screen or the
  watch can see what the chosen level shows, also with the app lock on if you chose to show progress or status then. iOS keeps pictures of widgets
  it has drawn; after a stricter choice TallySeam asks for new ones at once, but can't remove the old ones itself. The iPhone's own backup leaves the file out;
  TallySeam makes it again when it is opened.
- Hiding amounts in the app also hides them in widgets and on the watch. A watch that is out of reach shows its last copy until
  it is back.
- The watch relies on its own passcode and wrist detection. TallySeam has no lock on the watch.
- A family snapshot is only as private as its passphrase and the people it is shared with.
- Jailbroken or compromised devices are out of scope.
- These protections have not yet been checked on a physical iPhone. See [BUILD_STATUS.md](BUILD_STATUS.md).

## Reporting a problem

Report security problems privately, as described in [SECURITY.md](../SECURITY.md#how-to-report-a-vulnerability). Don't open
a public issue.
