# Privacy audit: 2.4.1

By reading the code, searching it, and unit tests, 24 December 2026. No network traffic was recorded on a device. Threats and the reasons behind
the design are in [THREAT_MODEL.md](../THREAT_MODEL.md).

| Check | Status | Evidence |
|---|---|---|
| No network requests, analytics, tracking or third-party code | PASS | No networking code in any of the five parts and no package. `ci_verify_app.sh` refuses networking frameworks. Five links in Settings open in the browser, only when tapped |
| No outside AI | PASS | Only Apple's on-device model, behind a choice. It suggests a category and words; the person confirms |
| Privacy manifests: no tracking, no collected data | PASS | One in each part, `check_app_store.py` |
| Hidden income and net worth, also for VoiceOver | PASS | Unit tests; seen in light, dark and the largest text in 2.4 pictures |
| No hidden amount when leaving and returning quickly | PASS | `DesignSystemUITests.testLeavingAndReturningNeverShowsAHiddenAmount`, iPhone 17 Pro simulator, commit `79539ed`. Other sizes and a device: not tested |
| A lock or privacy setting that can't be read counts as on | PASS | Unit tests |
| Face ID, passcode, cancelling, the app switcher | NOT TESTED | Need an iPhone |
| Widgets, Apple Watch and notifications show no amounts unless asked | PASS | Unit tests of the data and the words. Not seen on a device |
| Encrypted backups and family snapshots | PASS | AES-256-GCM, 600,000 PBKDF2 rounds, wrong password and changed file refused. The sender's name is inside the encrypted part |
| Files are protected and kept out of device backups where promised | BLOCKED | Written in the code. Linux can't show it, and a simulator doesn't enforce file protection |
| Copied passphrase expires | PASS | Read in the code: this iPhone only, with an expiry. Not seen on a device |
| Delete All Data never claims too much | PASS | Corrected, RA-03; `ReleaseAuditTests` |
| Logs hold no amounts, names or notes | PASS | `DiagnosticsTests` in Xcode on `d5d4808`; the log's fields were read |
| The privacy policy matches the app | PASS | `site/privacy.html` covers widgets, Apple Watch, sharing, achievement cards, profiles and statement reminders. The page online is replaced right after the merge (RA-20) |

## Kept after Delete All Data, on purpose

App lock, hidden amounts, appearance and reminder settings, so deleting records doesn't unlock the app. Diagnostics logs, at most 7 days.
Files that were exported or shared are out of the app's reach.
