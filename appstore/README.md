# App Store listing

This folder holds the text for TallySeam's App Store listing and the notes for App Review. It is the source of truth: copy
each file into the matching App Store Connect field by hand. Nothing here is uploaded automatically.

## Files

| File | App Store Connect field | Limit |
|---|---|---|
| `metadata/en-US/name.txt` | App Information > Name | 2 to 30 characters |
| `metadata/en-US/subtitle.txt` | App Information > Subtitle | 30 characters |
| `metadata/en-US/keywords.txt` | Version > Keywords | 100 bytes (UTF-8), comma separated, no spaces after commas, each keyword at least 3 characters, never "TallySeam" or other apps' or companies' names |
| `metadata/en-US/promotional_text.txt` | Version > Promotional Text | 170 characters; can be changed without a new review |
| `metadata/en-US/description.txt` | Version > Description | 4000 characters, plain text, no `<` or `>` |
| `metadata/en-US/release_notes.txt` | Version > What's New | 4000 characters; App Store Connect does not show this field for the first version, so this text is for the next version's What's New (the backup note is on the support page). It is written for 2.4; rewrite it for a later version before pasting it |
| `metadata/en-US/support_url.txt` | Version > Support URL | `https://aravindmarri.github.io/TallySeam/support.html` |
| `metadata/en-US/privacy_url.txt` | App Privacy > Privacy Policy URL | `https://aravindmarri.github.io/TallySeam/privacy.html` |
| `metadata/en-US/marketing_url.txt` | Version > Marketing URL | `https://aravindmarri.github.io/TallySeam/` |
| `metadata/en-US/copyright.txt` | Version > Copyright | `YEAR OWNER`; App Store Connect adds the © sign |
| `review_notes.txt` | Version > App Review Information > Notes | 4000 bytes (UTF-8) |
| `screenshots/` | Version > iPhone screenshots | see below |

Text files are UTF-8 and end with one newline, which is not counted.

## Rules for the text

- Describe only what the app does today. No hidden or unlisted features (guideline 2.5.19), no placeholder text (2.1).
- Say that TallySeam is a personal record-keeping app that does not connect to banks, move money, trade, lend or give
  advice (guidelines 3.2.1(viii) and 5.1.1(ix)).
- Mention Apple Intelligence suggestions only as optional, on supported iPhones with iOS 26.
- No other platforms (no "Android", "Google Play" or "iOS beta"), no bank names or logos, no competitor names (2.3.7,
  2.3.10, 5.2.1).
- No personal contact details. The App Review contact name, phone and email are typed into App Store Connect by the
  maintainer and are never committed.

## Screenshots

| Folder | Size (portrait) | Device class |
|---|---|---|
| `screenshots/en-US/iPhone-6.9/` | 1320 x 2868 | iPhone with Dynamic Island, large display |
| `screenshots/en-US/iPhone-6.3/` | 1206 x 2622 | iPhone with Dynamic Island, medium display |

- PNG without alpha, 1 to 10 per size (we provide 6), named `NN-short-name.png` (for example `01-home.png`).
- Synthetic data only: made-up merchants and amounts, no real banks, no real people.
- Produced on the simulator by `.github/workflows/screenshots.yml`. Download the workflow's artifact, review every image,
  then commit them here in a pull request.
- No iPad screenshots: the app is iPhone only.
- **Apple Watch screenshots** are needed from 2.3 on, because the app contains a watch app. They are not in this folder yet and
  the check below doesn't ask for them. `tools/ci_watch_screens.sh` takes pictures of the watch app with made-up figures in the
  "UI audit" workflow (suite `features`); Apple's sizes are in
  [docs/APPLE_SETUP_REQUIRED.md](../docs/APPLE_SETUP_REQUIRED.md#6-the-first-release-with-all-five-parts).
- The committed iPhone screenshots were taken for 2.2.2. Take them again for 2.3's look before submitting.

## Checks

`python tools/check_app_store.py` checks the limits above, the URLs, the copyright format and the screenshot sizes. Run it
locally after any change in this folder; CI runs it with the other static checks.

See [docs/APP_STORE_SUBMISSION.md](../docs/APP_STORE_SUBMISSION.md) for how these files are used during submission.
