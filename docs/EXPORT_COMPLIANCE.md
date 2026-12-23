# Export compliance record

This is the dated record of TallySeam's encryption and the export-compliance answers it relies on. It holds no credentials
and no personal details.

**This is not legal advice.** It records the developer's own reading of Apple's guidance and the US Export Administration
Regulations (EAR). The maintainer decides, and is responsible for the answers given to Apple. Ask counsel if unsure.

| | |
|---|---|
| Record date | 2026-12-06 |
| App version reviewed | 1.6, and 2.2.2 on 2026-12-22 (see the change log) |
| Source reviewed | `main` at `737c203` plus the Phase E branch `phase-e/app-store-readiness` |
| Reviewed by | The maintainer |
| Next review | Before every release (see [Review on every release](#review-on-every-release)) |

## Summary

- All encryption in TallySeam is provided by Apple's operating system (CryptoKit, CommonCrypto, LocalAuthentication and
  iOS Data Protection). There is no third-party code, no custom algorithm and no network code.
- `ITSAppUsesNonExemptEncryption` is `NO` ([`project.yml:39`](../project.yml)).
- No documents are uploaded to App Store Connect, and `ITSEncryptionExportComplianceCode` is not set.
- Optional EAR self-classification: ECCN **5D992.c** (mass market, Cryptography Note 3) under **740.17(b)(1)**, with no
  annual self-classification report under 740.17(e)(3). This is the developer's reading.
- France: decision pending (see [France](#france)).

## Crypto inventory

Line numbers are for the source reviewed above. Check them again on every review.

| Use | Algorithm and size | Provided by | Source |
|---|---|---|---|
| Backup encryption | AES-256-GCM: 256-bit key, random 12-byte nonce, 16-byte tag. The file header (format, version, iterations, salt) is authenticated as additional data | CryptoKit `AES.GCM` | `TallySeam/Services/BackupCrypto.swift:110` (seal), `:157` (sealed box), `:199` (open) |
| Backup key derivation | PBKDF2-HMAC-SHA256, 600,000 iterations by default (100,000 to 10,000,000 accepted on import), random 16-byte salt, 32-byte key. Password at least 8 characters, NFC-normalised | CommonCrypto `CCKeyDerivationPBKDF` | `BackupCrypto.swift:60-62` (constants), `:106` (salt), `:178-193` (`deriveKey`), `:184`, `:187` |
| Random salt | 16 random bytes | CryptoKit `SymmetricKey(size:)` | `BackupCrypto.swift:206-207` |
| File fingerprints and saved CSV mapping keys | SHA-256 (integrity and lookup only, not confidentiality) | CryptoKit `SHA256` | `TallySeam/Services/DocumentReading.swift:2`, `:77` |
| App lock | Face ID, Touch ID or device passcode (authentication only) | LocalAuthentication | `TallySeam/Services/AppLockService.swift:2`, `:23` |
| Data at rest | iOS Data Protection: store folder "complete until first user authentication", receipt images "complete" | iOS | `TallySeam/Services/PersistenceService.swift:40`, `TallySeam/Services/ReceiptStorageService.swift:39` |
| Diagnostics files at rest | iOS Data Protection "complete until first user authentication" | iOS | `TallySeam/Services/Diagnostics/LocalLogStore.swift:252`, `:260`; `TallySeam/Services/Diagnostics/DiagnosticExportService.swift:137` |

The only crypto-related imports in app code are `CryptoKit` (`BackupCrypto.swift:2`, `DocumentReading.swift:2`),
`CommonCrypto` (`BackupCrypto.swift:1`) and `LocalAuthentication` (`AppLockService.swift:2`).

What is not present:

- No network code. `tools/check_sources.py` rejects networking APIs and web addresses in Swift sources, and the CI IPA check
  fails if the app links the Network, CloudKit or WebKit frameworks.
- No Swift packages or other third-party code. The IPA check fails if third-party frameworks are bundled.
- No custom, proprietary or non-standard algorithm.
- No Keychain use.

## Apple's guidance relied on

Apple's [export compliance documentation table](https://developer.apple.com/help/app-store-connect/reference/export-compliance-documentation-for-encryption)
(read 2026-12-06) has three rows:

| Row | Documents in App Store Connect | TallySeam |
|---|---|---|
| Encryption limited to that within the Apple operating system | None required | **This row** |
| Standard algorithms not provided by the Apple operating system | French declaration, only if distributed in France | Not applicable |
| Proprietary or non-standard algorithms | CCATS and French declaration | Not applicable |

[`ITSAppUsesNonExemptEncryption`](https://developer.apple.com/documentation/bundleresources/information-property-list/itsappusesnonexemptencryption):
Apple says to set `NO` when the app uses no encryption, or only encryption that is exempt from the documentation
requirements. TallySeam uses only Apple OS encryption, so the value is `NO`.
[`ITSEncryptionExportComplianceCode`](https://developer.apple.com/documentation/bundleresources/information-property-list/itsencryptionexportcompliancecode)
is only for apps that set the key to `YES` and uploaded documents, so it is not added.

Other pages read: [Overview of export compliance](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance),
[Determine and upload app encryption documentation](https://developer.apple.com/help/app-store-connect/manage-app-information/determine-and-upload-app-encryption-documentation),
[Complying with encryption export regulations](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations).

## App Store Connect answers

With the key set to `NO`, App Store Connect should not ask the encryption questions for uploads or TestFlight builds.
This is unverified until the first upload.

If App Store Connect asks anyway:

- Choose the option that means the app uses only encryption within Apple's operating system: neither proprietary nor
  non-standard algorithms, and no standard algorithms other than, or in addition to, those in the OS. Reports describe this
  option as "None of the algorithms mentioned above"; that wording is from forum and vendor posts, not Apple, so check the
  live dialog.
- Do not answer that the app uses no encryption at all.
- Take a screenshot of the answers and keep it with this record (outside the repository if it shows account details).

## EAR self-classification (developer's reading)

- AES-256 used to keep backups confidential is "cryptography for data confidentiality" with a "described security
  algorithm" (5A002.a / 5D002). SHA-256 fingerprints (integrity) and the app lock (authentication) are excluded by
  Technical Note 1 to 5A002.a.
- A free app distributed through the App Store appears to meet the Cryptography Note (Note 3 to Category 5 Part 2): sold
  at retail, crypto not easily changed by the user, installed without substantial support. That makes it **5D992.c**.
- Self-classification is allowed under **740.17(b)(1)**. A CCATS is optional and is not requested.
- The annual self-classification report in **740.17(e)(3)** now covers only mass-market components and "executable
  software" and items that stay in 5A002/5B002/5D002. A mass-market end-user app does not appear to need it. Apple's page
  still says an app "might" need a year-end report, so treat this as the developer's reading unless counsel says otherwise.
- Do not rely on the old "Note 4" exclusion. The current Category 5 Part 2 has Notes 1 to 3 only.
- Part 762 recordkeeping applies. This file is the record. Keep it up to date.

Sources: [Supplement No. 1 to Part 774 (Category 5 Part 2)](https://www.ecfr.gov/current/title-15/subtitle-B/chapter-VII/subchapter-C/part-774/appendix-Supplement%20No.%201%20to%20Part%20774),
[15 CFR 740.17](https://www.ecfr.gov/current/title-15/subtitle-B/chapter-VII/subchapter-C/part-740/section-740.17).

## Public source code

The source is public on GitHub under Apache-2.0. Summaries of the March 2021 EAR rule say it removed the email notification
for publicly available encryption source code, except for non-standard cryptography. TallySeam uses only standard
algorithms through Apple APIs, so no notification is expected. The developer has not checked the 742.15(b) and
734.3(b)(3) text directly; confirm with counsel if needed.

## France

Apple's table asks for a French declaration only in the two rows that do not apply to TallySeam. Apple also says France's
controls focus on secure storage, secure communication and anti-virus apps. Password-encrypted backups could arguably count
as secure storage under French law. The ANSSI guidance and Decree 2007-663 were not checked.

**Decision: pending.** The maintainer chooses one before setting App Store availability:

1. Include France, relying on Apple's table (no declaration for OS-only encryption).
2. Check ANSSI guidance or ask counsel first, then decide.
3. Leave France out of availability until this is settled.

Record the decision and its date here.

| Date | Decision | By |
|---|---|---|
| | | |

## Review on every release

Before tagging a release, check:

- [ ] Crypto imports in `TallySeam/` are still only `CryptoKit`, `CommonCrypto` and `LocalAuthentication`.
- [ ] No Swift packages, third-party frameworks or network code were added.
- [ ] No new or custom algorithm was added. AES-256-GCM, PBKDF2-HMAC-SHA256 and SHA-256 are unchanged.
- [ ] `project.yml` still sets `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption: NO`.
- [ ] Line numbers in the inventory still point at the right code.
- [ ] App Store Connect did not ask new encryption questions. If it did, record the answers.
- [ ] The France decision is still correct for the chosen availability.

If any item fails, redo this analysis before upload. Adding a third-party crypto library, a custom algorithm or networking
with its own encryption changes the answer.

## Change log

| Date | Change |
|---|---|
| 2026-12-06 | First record, for version 1.6. |
| 2026-12-22 | Read again for 2.2.2: Family Sharing files use the same Apple encryption as backups. No other cryptography, third-party code or network code was added. The line numbers above are from the first record. |
| 2026-12-23 | Noted for 2.3, for the maintainer to confirm: SHA-256 (CryptoKit) is also used in `SharedImport/ShareHandover.swift` for the fingerprint of a shared file, and in `TallySeam/Services/TallyDaily.swift` and `CaptureDuplicates.swift` for lookups. The share extension uses nothing else from CryptoKit; the widgets and the watch app use no cryptography of their own. No encryption, third-party code or network code was added. |
