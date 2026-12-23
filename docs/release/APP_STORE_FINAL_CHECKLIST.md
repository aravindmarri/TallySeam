# App Store checklist for 2.2.2

> For 2.3, the additional items are in [APP_STORE_READINESS.md](../APP_STORE_READINESS.md#version-23): signing of five parts, Apple
> Watch screenshots, new iPhone screenshots and the new privacy policy.

Step by step instructions stay in [APP_STORE_SUBMISSION.md](../APP_STORE_SUBMISSION.md), and the guideline table in
[APP_STORE_READINESS.md](../APP_STORE_READINESS.md). **App Store Connect was not looked at during this audit**, so every row
marked Maintainer is unconfirmed.

| Item | State | Who |
|---|---|---|
| Version 2.2.2 in `project.yml`, bundle ID `io.github.aravindmarri.tallyseam` | Done | |
| Built with Xcode 26 and the iOS 26 SDK; iOS 17 or later | Done, checked in CI | |
| Description, keywords, subtitle, promotional text | Done, limits checked | Paste |
| Review notes for every feature | Done, limits checked | Paste |
| Screenshots 6.9 and 6.3 inch from the current app | Done | Upload |
| Privacy policy and support page text | Done in the repository | **Run "Publish website (manual)" and open both pages** |
| Privacy manifest, permission texts | Done, checked in the device build | |
| Export compliance: Apple's encryption only | Read again for 2.2.2, no change | Maintainer confirms |
| App Privacy: Data Not Collected | Matches the code | Maintainer |
| Age rating, content rights, category, price Free | | Maintainer |
| EU trader status; France; Mac and Vision Pro availability | Decisions | Maintainer |
| Support contact for guideline 1.5 | Decision | Maintainer |
| Release: Manual | | Maintainer |
| Device checklist passed on the submitted build | Not run | Maintainer |
| What's New | Not shown for a first version | |

Do not submit 2.2: it holds PER-01. Its TestFlight build is fine for testing.

After approval: release by hand, install from the App Store on one phone, open it, add and delete one entry. If something is
wrong, remove the app from sale in App Store Connect; an earlier version can't be put back, so a fix is a new version.
