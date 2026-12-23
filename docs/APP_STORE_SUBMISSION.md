# App Store submission

Step by step, from enrollment to a manual release. The answers below were written for TallySeam 2.2.2, planned as the first App
Store version. For 2.3 use its version number and tag instead, and do these as well: the App IDs, App Groups and profiles of all
five parts ([APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md)), Apple Watch screenshots, and the website with the new privacy
policy (section 2). The other answers stay the same.
Apple's pages were read on 2026-12-06; check them again if App Store Connect looks different.

> **Nothing is submitted or released without the maintainer's explicit approval.** Every step marked **Maintainer** is done
> by the maintainer in Apple's or GitHub's web pages. No workflow or script submits the app. Uploading a build only makes it
> available in TestFlight. The version is set to **Manual release**, so even an approved version goes live only when the
> maintainer clicks **Release This Version**.

Related documents: [APP_STORE_READINESS.md](APP_STORE_READINESS.md) (checklist and blockers),
[RELEASE_SIGNING.md](RELEASE_SIGNING.md) (signing and upload), [EXPORT_COMPLIANCE.md](EXPORT_COMPLIANCE.md),
[DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md) and the listing text in [`appstore/`](../appstore/README.md).

## 1. Enrol and accept agreements (Maintainer)

1. Enrol in the [Apple Developer Program](https://developer.apple.com/programs/enroll/) as an individual. You need an
   Apple Account with two-factor authentication, your legal name (shown publicly as the seller), and a verified email,
   phone and address. These details stay in Apple's systems; never put them in the repository.
2. In App Store Connect, accept any pending agreement under **Business > Agreements**. You cannot create an app while a new
   agreement version is waiting.
3. Skip the Paid Apps Agreement, tax and banking. TallySeam is free with no in-app purchases.

## 2. Publish the website (Maintainer)

1. Repository **Settings > Pages** > Source: **GitHub Actions**.
2. **Actions > Publish website (manual)** (`.github/workflows/pages.yml`) > **Run workflow** on `main`, then approve the deployment if asked.
3. Check that these load over HTTPS, with no errors:
   - <https://aravindmarri.github.io/TallySeam/>
   - <https://aravindmarri.github.io/TallySeam/privacy.html>
   - <https://aravindmarri.github.io/TallySeam/support.html>
4. **Decide the support contact.** Apple requires the Support URL to lead to real contact information (guideline 1.5).
   The support page links to GitHub Issues and private vulnerability reporting, which need a GitHub account. Decide whether
   to add a dedicated public support email address before submitting. If you add one, use an address made for TallySeam,
   not a personal one.

   `tools/check_app_store.py` rejects any email address in `site/` and any `mailto:` link (`check_site` and `check_url`),
   and `pages.yml`, `ios-build.yml` and `testflight.yml` run that check. So the same pull request that adds the address
   must also add an exact-match allow-list in `check_app_store.py` for that one TallySeam support address (every other
   address and every other `mailto:` target stays rejected), and a test that accepts it and still rejects any other
   address. Do not change the checker until an address has been chosen. If you keep GitHub-only contact, record that
   decision and its guideline 1.5 risk in [APP_STORE_READINESS.md](APP_STORE_READINESS.md).

## 3. Signing and the first TestFlight build (Maintainer)

Follow [RELEASE_SIGNING.md](RELEASE_SIGNING.md): register the App ID, create the app record, the certificate, profile and
API key, set up the `app-store` environment, then push the `v2.2.2` tag and approve the deployment. Before the first install,
create a TestFlight internal testing group, add yourself (and the owner of any second test device) and accept the
invitation: [RELEASE_SIGNING.md, Each release, step 7](RELEASE_SIGNING.md#each-release). Then test the TestFlight build
with [DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md).

## 4. App Information

**App Store Connect > TallySeam > App Information.**

| Field | Answer |
|---|---|
| Name | `TallySeam` (`appstore/metadata/en-US/name.txt`) |
| Subtitle | `appstore/metadata/en-US/subtitle.txt` |
| Primary category | **Finance** |
| Secondary category | Optional. **Productivity** fits; leaving it empty is fine |
| Content Rights | **No**, the app does not contain, show or access third-party content |
| Age Rating | See [section 5](#5-age-rating). Expected result: **4+** |
| License Agreement | Apple's standard license agreement (the default) |

## 5. Age rating

**App Information > Age Rating > Edit.** Answer every question as below. Shared Location and Dating and Relationships are
new questions; every app must answer them by **12 January 2027**.

| Section | Question | Answer |
|---|---|---|
| In-App Controls | Parental Controls | No |
| In-App Controls | Age Assurance | No |
| Capabilities | Unrestricted Web Access | No (links in Settings open fixed pages in Safari; there is no in-app browser) |
| Capabilities | User-Generated Content | No |
| Capabilities | Social Media | No |
| Capabilities | Social Media Disabled for Users Under 13 | No |
| Capabilities | Messaging and Chat | No |
| Capabilities | Advertising | No |
| Capabilities | Shared Location (new) | No |
| Mature Themes | Profanity or Crude Humor | None |
| Mature Themes | Horror/Fear Themes | None |
| Mature Themes | Alcohol, Tobacco, or Drug Use or References | None |
| Mature Themes | Mature or Suggestive Themes | None |
| Mature Themes | Dating and Relationships (new) | No |
| Medical or Wellness | Medical or Treatment Information | None |
| Medical or Wellness | Health or Wellness Topics | No |
| Sexuality or Nudity | Sexual Content or Nudity | None |
| Sexuality or Nudity | Graphic Sexual Content and Nudity | None |
| Violence | Cartoon or Fantasy Violence | None |
| Violence | Realistic Violence | None |
| Violence | Prolonged Graphic or Sadistic Realistic Violence | None |
| Violence | Guns or Other Weapons | None |
| Chance-Based Activities | Gambling | No |
| Chance-Based Activities | Simulated Gambling | None |
| Chance-Based Activities | Contests | None |
| Chance-Based Activities | Loot Boxes | No |
| Age Categories and Override | Age category / override | Not Applicable. Do not choose Made for Kids |
| | Age Suitability URL | Leave blank |

Check that the result is **4+** before saving. Sources:
[age ratings values and definitions](https://developer.apple.com/help/app-store-connect/reference/app-information/age-ratings-values-and-definitions/),
[set an app age rating](https://developer.apple.com/help/app-store-connect/manage-app-information/set-an-app-age-rating/).

## 6. Pricing and Availability

| Field | Answer |
|---|---|
| Price | **Free** |
| In-app purchases | None |
| Availability | All countries or regions, except where a decision below says otherwise |
| France | Decide first: see [EXPORT_COMPLIANCE.md, France](EXPORT_COMPLIANCE.md#france). Until decided, leave France out |
| EU storefronts | Depend on the trader status decision in [section 9](#9-eu-digital-services-act-trader-status) |
| China mainland | Recommended: leave out. China needs an ICP filing number, and from 2026 an AI-generated content (AIGC) declaration and Security Assessment for apps with generated content. The optional on-device suggestions are not region-limited. Maintainer decides |
| Apple silicon Macs and Apple Vision Pro | Recommended: untick, because the app has not been tested there. Maintainer decides |
| Pre-order | No |

## 7. App Privacy

**App Privacy** (Account Holder, Admin or App Manager):

1. **Privacy Policy URL:** `https://aravindmarri.github.io/TallySeam/privacy.html`.
2. **User Privacy Choices URL:** leave blank.
3. **Data collection > Get Started:** choose **No, we do not collect data from this app**, then **Save**.
4. **Publish.** The product page then shows **Data Not Collected**.

Why this is correct: Apple counts data as collected only when it leaves the device in a way the developer or partners can
access. TallySeam has no network code, and exported files go only where the user sends them. The privacy manifest declares
no tracking and no collected data. See [App privacy details](https://developer.apple.com/app-store/app-privacy-details/).

If you ever ask users to send diagnostic reports to you directly (for example by email), review this answer first.

## 8. Export compliance

`project.yml` sets `ITSAppUsesNonExemptEncryption` to `NO`, so App Store Connect should not ask. If it asks, choose the
option meaning the app uses only encryption within Apple's operating system (no proprietary or non-standard algorithms, and
no standard algorithms in addition to the OS ones). Do not say the app uses no encryption. Upload no documents. Details and
the record to keep: [EXPORT_COMPLIANCE.md](EXPORT_COMPLIANCE.md).

## 9. EU Digital Services Act trader status

Every developer must declare trader or non-trader status, even without EU distribution (Account Holder or Admin). Apps
without a status are not shown on EU storefronts. See Apple's
[DSA trader requirements](https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements/).

**Maintainer decision, after legal advice if needed:**

| Option | Effect |
|---|---|
| A. Non-trader | Possible for a free app with no intent to make money; Apple leaves the decision to you. No contact details shown. EU users are told consumer-protection rights do not apply |
| B. Trader | Your address, phone and email are verified and shown publicly on EU product pages |
| C. Leave out EU storefronts | EU users cannot get the app. Apple still asks for a status; check Apple's page for what it needs when you do not distribute in the EU |

Never put the contact details from this step in the repository.

## 10. Version 2.2.2 page

**App Store tab > iOS App > 2.2.2.**

| Field | Source |
|---|---|
| iPhone screenshots, 6.9-inch (1320 x 2868) | `appstore/screenshots/en-US/iPhone-6.9/` |
| iPhone screenshots, 6.3-inch (1206 x 2622) | `appstore/screenshots/en-US/iPhone-6.3/` |
| iPad screenshots | None: the app is iPhone only |
| Apple Watch screenshots | From 2.3 on: **Maintainer** adds them on the **Apple Watch** tab, all in one of Apple's sizes ([APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md#6-the-first-release-with-all-five-parts)) |
| Promotional Text | `appstore/metadata/en-US/promotional_text.txt` |
| Description | `appstore/metadata/en-US/description.txt` |
| Keywords | `appstore/metadata/en-US/keywords.txt` |
| Support URL | `appstore/metadata/en-US/support_url.txt` |
| Marketing URL | `appstore/metadata/en-US/marketing_url.txt` |
| Version | `2.2.2` |
| Copyright | `appstore/metadata/en-US/copyright.txt` |
| What's New | Not shown for the first version. Later versions use `release_notes.txt` |
| Build | The TestFlight build that passed the device acceptance tests |

Run `python tools/check_app_store.py` before copying the text.

**App Review Information:**

| Field | Answer |
|---|---|
| Sign-in required | **Off**. The app has no accounts |
| Contact first and last name, phone, email | **Maintainer** types them in App Store Connect. Phone in international format (`+` and country code). Never committed |
| Notes | Paste `appstore/review_notes.txt` (at most 4000 bytes) |
| Attachment | None |

**Version Release:** choose **Manually release this version**.

## 11. Final check before submitting (Maintainer)

- [ ] Every item in [APP_STORE_READINESS.md](APP_STORE_READINESS.md) is done, or accepted by you as a known risk.
- [ ] The device acceptance tests passed on the selected build and are recorded in [BUILD_STATUS.md](BUILD_STATUS.md).
- [ ] The three website pages load, and the support page has the contact method you decided on.
- [ ] `python tools/check_app_store.py --release` passes (it also fails when a screenshot size has none), and the text
  in App Store Connect matches `appstore/`.
- [ ] Age rating shows 4+, App Privacy shows Data Not Collected, price is Free, release is Manual.
- [ ] France and EU decisions are made and recorded.

## 12. Submit for review (Maintainer, explicit approval only)

Only when you have decided to submit: **Add for Review** > **Submit for Review**.

- If App Review asks a question or rejects the build, read the message in App Store Connect and reply there. Fix the code
  or listing in a pull request; a code fix needs a new tag and build.
- When the status is **Pending Developer Release**, the version is approved but not live.

## 13. Release (Maintainer, explicit approval only)

When you decide to publish: **Release This Version**. Then record the release date, version and build number in
[BUILD_STATUS.md](BUILD_STATUS.md), and update the supported version in [SECURITY.md](../SECURITY.md).

Once the app is live on the App Store, replace the "not available on the App Store yet" note in `site/index.html` with
the App Store link (in a pull request), then re-run the **Publish website (manual)** workflow (Actions > **Publish website
(manual)** > **Run workflow**) so the public website shows it.
