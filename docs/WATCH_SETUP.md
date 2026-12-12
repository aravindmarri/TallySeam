# Turning on TallySeam for Apple Watch

TallySeam's Apple Watch app and complications (Momentum Phase 16) are written and compiled by CI, but they are
**not part of the app yet**. Shipping them needs identifiers and provisioning profiles in the Apple Developer account
that only the maintainer can create. Until then the iPhone app, its archive and the TestFlight workflow are unchanged,
and the iPhone side does nothing (no watch app is installed, so nothing is sent).

## What the watch does

| Screen | Shows or does |
|---|---|
| Today | Daily Allowance status and days left, Tally Rings, how many entries wait in the Financial Inbox. The amount left today only if the user turns on "Show Amounts on Apple Watch" |
| Quick Capture | Expense or income, an amount on a keypad, and what it was for by dictation (voice) or Scribble. "Send to iPhone" |
| Complications | Daily Allowance (rectangular, inline, corner) and Tally Rings (circular, rectangular, corner) on watch faces and in the Smart Stack |

Rules:

- **Nothing on the watch records a transaction.** A capture travels to the iPhone, which keeps it in memory and saves
  it as an unfinished Financial Inbox draft only while TallySeam is open and unlocked (the same gate as Tally Tap).
  The user finishes it on the iPhone like any other draft.
- The watch holds only the latest privacy-filtered glance (the same one widgets get): no merchant, title, note,
  account, category, transaction or database. With TallySeam's app lock on, the watch shows only "TallySeam is
  locked". Amounts are off by default and marked privacy-sensitive.
- The iPhone checks every capture: version, currency code, a plain amount (digits and one point), a note of at most
  60 characters, created no more than 7 days ago and no more than 5 minutes ahead. An amount with more decimals
  than its currency is never rounded; it goes into the draft's notes for the user to enter.
- WatchConnectivity carries everything directly between the paired devices, encrypted by the system. No server.
- Settings > Apple Watch (shown only once the watch app is installed): "Share with Apple Watch" (turning it off makes
  the watch forget what it was sent) and "Show Amounts on Apple Watch".
- Delete All Data resets both choices, drops captures waiting in memory and tells the watch to forget its glance.

## Steps for the maintainer

1. In Certificates, Identifiers & Profiles, create App IDs `io.github.aravindmarri.tallyseam.watchkitapp` and
   `io.github.aravindmarri.tallyseam.watchkitapp.widgets`, both with the App Group
   `group.io.github.aravindmarri.tallyseam` (the same group as the iPhone widgets; each device has its own container).
2. Create App Store provisioning profiles for both and store them the way the existing release secrets are stored.
   TallySeam's automation never reads or handles them.
3. In `project.yml`: add an entitlements file with the App Group to both watch targets, add
   `- target: TallySeamWatch` (embedded as a watch app) to the iPhone app's dependencies, and remove
   `SKIP_INSTALL: YES` from both watch targets.
4. Update `testflight.yml` so the export options map both watch bundle identifiers to their profiles.
5. Add a watch app icon to an asset catalog in `TallySeamWatch/`.
6. Test on a paired iPhone and Apple Watch (see the device checklist in `docs/MOMENTUM.md`, DEV-WATCH-01 to 12).
