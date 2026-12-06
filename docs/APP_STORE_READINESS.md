# App Store readiness

Checklist for submitting TallySeam 1.6, mapped to the
[App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) (last updated 16 October 2026) and
Apple's [upcoming requirements](https://developer.apple.com/news/upcoming-requirements/). Checked on 2026-12-06.

Status values:

- **Done**: in the repository on `main` and checked by CI or by reading the code.
- **Phase E**: added on the `phase-e/app-store-readiness` branch. Done once that branch is merged with green CI.
- **Maintainer**: needs the maintainer, in Apple's or GitHub's web pages.
- **Device**: needs a test on a real iPhone ([DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md)).

How to submit: [APP_STORE_SUBMISSION.md](APP_STORE_SUBMISSION.md).

## Remaining blockers

The app cannot be submitted until all of these are resolved:

1. **Maintainer:** Apple Developer Program enrollment is complete and pending agreements are accepted.
2. **Maintainer:** the App ID `io.github.aravindmarri.tallyseam` is registered and the app record exists. The name
   "TallySeam" must be available.
3. **Maintainer:** signing is set up and a first approved `testflight.yml` run uploads a build
   ([RELEASE_SIGNING.md](RELEASE_SIGNING.md#not-verified-until-the-first-approved-run) lists what that run must confirm).
4. **Maintainer:** GitHub Pages is enabled and the home, privacy and support pages are live.
5. **Maintainer:** decide the support contact method for guideline 1.5 (whether to add a public support email).
6. **Maintainer:** decide EU trader status (Digital Services Act).
7. **Maintainer:** decide whether to include France (see [EXPORT_COMPLIANCE.md](EXPORT_COMPLIANCE.md#france)).
8. **Maintainer:** screenshots are produced, reviewed and committed.
9. **Device:** the acceptance tests pass on the TestFlight build. No test has been run on a real iPhone yet.
10. **Maintainer:** App Store Connect answers are entered: age rating, App Privacy, pricing, availability, review contact.
11. **Phase E:** this branch is merged with green CI.

## App Review Guidelines

| Guideline | Requirement | How TallySeam meets it | Status |
|---|---|---|---|
| [1.5](https://developer.apple.com/app-store/review/guidelines/#1.5) Developer information | App and Support URL give an easy way to contact the developer; the Support URL leads to real contact information | `site/support.html` links to GitHub Issues and private vulnerability reporting; Settings links to the support page | Phase E; **Maintainer** decides on a support email |
| [1.6](https://developer.apple.com/app-store/review/guidelines/#1.6) Data security | Appropriate security for user data | iOS Data Protection, optional app lock, AES-256-GCM backups, no network code | Done |
| [2.1](https://developer.apple.com/app-store/review/guidelines/#2.1) App completeness | Final build, working URLs, no placeholder content, no crashes | Full app; reviewer notes explain each feature; URLs on GitHub Pages | Phase E; **Maintainer** (Pages live); **Device** |
| [2.3.1](https://developer.apple.com/app-store/review/guidelines/#2.3.1), [2.5.19](https://developer.apple.com/app-store/review/guidelines/#2.5.19) Accurate metadata, no hidden features | No hidden, dormant or undocumented features | Developer Diagnostics and Apple Intelligence suggestions are described in `appstore/review_notes.txt`; CI checks that debug-only diagnostic actions are absent from the release build | Phase E |
| [2.3.3](https://developer.apple.com/app-store/review/guidelines/#2.3.3), [2.3.9](https://developer.apple.com/app-store/review/guidelines/#2.3.9) Screenshots | Show the app in use; fictional data | Produced by `.github/workflows/screenshots.yml` with synthetic data | Phase E; **Maintainer** reviews |
| [2.3.5](https://developer.apple.com/app-store/review/guidelines/#2.3.5) Category | Most appropriate category | Finance | **Maintainer** |
| [2.3.7](https://developer.apple.com/app-store/review/guidelines/#2.3.7), [2.3.10](https://developer.apple.com/app-store/review/guidelines/#2.3.10) Name, keywords, other platforms | No trademarked terms or other apps' names; no other platforms | `appstore/metadata/en-US/`, checked by `tools/check_app_store.py` | Phase E |
| [2.3.14](https://developer.apple.com/app-store/review/guidelines/#2.3.14) Creative assets | Assets relate to the app and suit all audiences | Own icon and screenshots of the app | Done (icon); Phase E (screenshots) |
| [2.4.1](https://developer.apple.com/app-store/review/guidelines/#2.4.1) iPhone apps on iPad | iPhone apps should run on iPad where possible | iPhone-only build; App Review may run it on iPad in compatibility mode | **Device** (optional iPad check) |
| [2.5.1](https://developer.apple.com/app-store/review/guidelines/#2.5.1), [2.5.2](https://developer.apple.com/app-store/review/guidelines/#2.5.2) Public APIs, self-contained | Public APIs only; no downloaded code | Apple frameworks only, no packages, no network code | Done |
| [2.5.4](https://developer.apple.com/app-store/review/guidelines/#2.5.4) Background services | Only intended background uses | Local bill reminders only | Done |
| [2.5.13](https://developer.apple.com/app-store/review/guidelines/#2.5.13) Face ID | Use LocalAuthentication; offer an alternative | `LAContext.evaluatePolicy(.deviceOwnerAuthentication)` falls back to the passcode; lock is off by default | Done; **Device** |
| [2.5.14](https://developer.apple.com/app-store/review/guidelines/#2.5.14) Recording | Clear consent for camera use | Camera only on Take Photo, with a usage string | Done |
| [3.1.1](https://developer.apple.com/app-store/review/guidelines/#3.1.1) In-app purchase | IAP rules | Free, no purchases | Not applicable |
| [3.2.1(viii)](https://developer.apple.com/app-store/review/guidelines/#3.2.1) Financial services | Trading, investing or money management apps from the institution | Record-keeping only: no bank connection, money movement, trading, lending or advice. Stated in the description and reviewer notes | Phase E; residual review risk |
| [4.2](https://developer.apple.com/app-store/review/guidelines/#4.2) Minimum functionality | More than a repackaged website | Native app with full offline features | Done |
| [4.5.4](https://developer.apple.com/app-store/review/guidelines/#4.5.4) Notifications | Not required; no marketing | Local, opt-in, off by default, no marketing | Done |
| [5.1.1(i)](https://developer.apple.com/app-store/review/guidelines/#5.1.1) Privacy policy | Link in App Store Connect and inside the app | `site/privacy.html`; link on Settings > Privacy | Phase E; **Maintainer** (Pages live, URL field) |
| [5.1.1(ii)–(iii)](https://developer.apple.com/app-store/review/guidelines/#5.1.1) Permission, minimisation | Ask only when needed; prefer system pickers | Permissions asked on first use; PhotosPicker and Files picker; no full Photos access | Done |
| [5.1.1(v)](https://developer.apple.com/app-store/review/guidelines/#5.1.1) Account deletion | Apps with accounts must offer deletion | No accounts; Delete All Data erases everything on the device | Not applicable |
| [5.1.1(ix)](https://developer.apple.com/app-store/review/guidelines/#5.1.1) Regulated fields | Banking and financial services from a legal entity | Not a financial service; record-keeping only | Phase E; residual review risk |
| [5.1.2](https://developer.apple.com/app-store/review/guidelines/#5.1.2) Data use and sharing | No sharing without consent; third-party AI consent | No data leaves the device; Apple Intelligence runs on device only | Done |
| [5.2.1](https://developer.apple.com/app-store/review/guidelines/#5.2.1) Intellectual property | No third-party trademarks or logos | No bank names or logos; Apple trademarks named only as references | Phase E |
| [Foundation Models acceptable use](https://developer.apple.com/apple-intelligence/acceptable-use-requirements-for-the-foundation-models-framework/) | No unsupervised high-impact decisions; no guardrail bypass | Suggestions only: validated, never change amounts, applied only on tap; labelled as suggestions | Done |

## Apple platform and SDK requirements

| Requirement | Status |
|---|---|
| Built with Xcode 26 and the iOS 26 SDK (since 28 April 2026) | Done: CI uses Xcode 26.6 on `macos-26` |
| Deployment target iOS 13 or later (since 9 September 2026) | Done: iOS 17.0 |
| App icon 1024 x 1024, opaque, no alpha ([HIG](https://developer.apple.com/design/human-interface-guidelines/app-icons)) | Done: RGB, no alpha channel |
| Privacy manifest with required-reason APIs ([docs](https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api)) | Done: UserDefaults CA92.1, DiskSpace E174.1, FileTimestamp C617.1; no tracking, no collected data |
| Usage strings for camera and Face ID | Done |
| Launch screen and orientation | Done: generated launch screen, portrait, iPhone only |
| `ITSAppUsesNonExemptEncryption` | Done: `NO` (see [EXPORT_COMPLIANCE.md](EXPORT_COMPLIANCE.md)) |
| `UIRequiredDeviceCapabilities` | Phase E: `arm64` only, set in `project.yml` (Apple's key documentation asks for it) |
| Screenshots: 1 to 10 per size (we provide 6), PNG or JPEG, no alpha ([specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications)) | Phase E: 1320 x 2868 and 1206 x 2622; no iPad screenshots needed |
| Metadata limits ([app information](https://developer.apple.com/help/app-store-connect/reference/app-information/app-information), [version information](https://developer.apple.com/help/app-store-connect/reference/app-information/platform-version-information)) | Phase E: checked by `tools/check_app_store.py` |
| Version 1.6, build number `(10000 + run number).attempt`, for example `10042.1` | Phase E |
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
| No stored property of a shipped SwiftData model changed; v1.5 and 1.6 use schema 7.0.0 | Done |
| Upgrade tests from schema V1 to V6 stores | Done (CI) |
| Installing 1.6 over 1.5 keeps all data | **Device** (DEV-UPD tests) |
| Bundle ID unchanged, so sideloaded data carries over to the App Store build | **Maintainer** (App ID) and **Device** |
| Restore asks before restoring amounts above the limit; Cancel imports nothing | Phase E; **Device** |
| Users are told that TallySeam 1.5 and earlier releases cannot open backups made by 1.6 or later | Phase E: on the support page (App Store Connect does not show What's New for a first version; `release_notes.txt` is kept for the next version) |
