# App Store checklist for 2.4.1

Checked on 24 December 2026. The steps are in [APP_STORE_SUBMISSION.md](../APP_STORE_SUBMISSION.md), the guideline table in
[APP_STORE_READINESS.md](../APP_STORE_READINESS.md).

**App Store Connect was not looked at.** Rows marked "Repository" were checked in the files here. Rows marked "Maintainer" are unconfirmed.

| Item | Status | Where checked | Who and what |
|---|---|---|---|
| Version 2.4.1 in `project.yml`, bundle ID `io.github.aravindmarri.tallyseam` | PASS | Repository | |
| Xcode 26 and the iOS 26 SDK, required since 28 April 2026 ([Apple](https://developer.apple.com/support/upcoming-requirements/)) | PASS | Xcode 26.6 in CI | |
| Oldest system: iOS 17, watchOS 10 | PASS | Repository | |
| Device archive with all five parts, checked by `ci_verify_app.sh` | PASS | [run 51645976857](https://github.com/aravindmarri/tallyseam/actions/runs/51645976857), unsigned | |
| Signatures, profiles, App Groups, checked by `ci_verify_signature.sh` | BLOCKED | Passed for 2.3 and 2.4 | The TestFlight run of `v2.4.1` |
| Privacy manifests, permission texts, no networking code | PASS | Repository, `check_app_store.py` | |
| Export compliance: Apple's encryption only | PASS | Repository, [EXPORT_COMPLIANCE.md](../EXPORT_COMPLIANCE.md) | Maintainer confirms |
| Description, subtitle, keywords, promotional text, review notes | PASS | Repository: limits, and compared with the app | Paste |
| iPhone screenshots, 6.9 and 6.3 inch | PASS | Ten real screens of 2.4.1 in each size, 1320 × 2868 and 1206 × 2622, made-up data | Upload |
| Apple Watch screenshots | PASS | Five real screens of 2.4.1, 410 × 502 | Upload |
| Privacy policy, support page, marketing page | BLOCKED | All three load over HTTPS. The corrected text is in `site/` | Published right after the merge |
| App Privacy: Data Not Collected | NOT TESTED | Matches the code | Maintainer enters it |
| Age rating, with the newer questions | NOT TESTED | | Maintainer |
| Content rights, category, price Free, availability | NOT TESTED | | Maintainer |
| Agreements, EU trader status | NOT TESTED | | Maintainer. A legal declaration |
| Support contact for guideline 1.5 (GitHub only today) | NOT TESTED | A risk, not a certain rejection | Maintainer decides |
| A personal developer account for a finance app (5.1.1(ix)) | NOT TESTED | The review notes say that no money is moved and no account is connected | Maintainer accepts the risk |
| Release: Manual | NOT TESTED | | Maintainer |
| Device checklist on the submitted build | NOT TESTED | No row reported | Maintainer |
| What's New | NOT APPLICABLE | Not shown for a first version | |

Do not submit 2.2 (it holds PER-01) or 2.4, build 10008.3 (it holds RA-05).

After approval: release by hand, install from the App Store on one phone, open it, add and delete one entry. If something is
wrong, remove the app from sale in App Store Connect; an earlier version can't be put back, so a fix is a new version.
