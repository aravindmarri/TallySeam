# Turning on TallySeam widgets

TallySeam's Home Screen and Lock Screen widgets (Momentum Phase 12) are written and compiled by CI, but they are
**not part of the app yet**. Shipping them needs three things in the Apple Developer account that only the
maintainer can create. Until then the app, its archive and the TestFlight workflow are unchanged.

## What the widgets show

| Widget | Sizes | Shows |
|---|---|---|
| Daily Allowance | Small, Medium, Lock Screen rectangular and inline | Whether today is on track, over, or the budget is used up, and days left. The amount left today only if the user turns on "Show amounts in widgets" |
| Tally Rings | Small, Lock Screen circular and rectangular | This week's rings as progress and counts |

Privacy rules (enforced by the app when it writes, and again by the widget when it reads):

- With TallySeam's app lock on, the widgets show only "Locked".
- Amounts are off by default and marked privacy-sensitive, so iOS can hide them on a locked iPhone.
- The widgets never open the database. They read one small file (`TallyGlance.json`, at most 16 KB) with no
  merchant, title, note, account, category or transaction in it.
- Delete All Data removes the file and resets the choice.

## Steps for the maintainer

1. In Certificates, Identifiers & Profiles, create the App Group `group.io.github.aravindmarri.tallyseam`.
2. Add the App Groups capability with that group to the App ID `io.github.aravindmarri.tallyseam`, and create a
   new App ID `io.github.aravindmarri.tallyseam.widgets` with the same group.
3. Create an App Store provisioning profile for the widget App ID and regenerate the app's profile (it now
   includes the App Group). Store both the way the existing release secrets are stored. TallySeam's automation
   never reads or handles them.
4. In `project.yml`: add an entitlements file with the App Group to both targets, add
   `- target: TallySeamWidgets` (embedded) to the app's dependencies, and remove `SKIP_INSTALL: YES` from the
   widget target.
5. Update `testflight.yml` so the export options map the widget bundle identifier to its profile (the
   `provisioningProfiles` dictionary) and the archive step no longer forces one profile on every target.
6. Add the "Show amounts in widgets" switch to Settings (`WidgetPreferences.showAmounts`, already in the app).
7. Test on a device: add each widget, lock the iPhone, turn the app lock on and off, and run Delete All Data.

Until step 1 exists, `FileManager.containerURL(forSecurityApplicationGroupIdentifier:)` returns nil inside the
app, so `TallyGlanceWriter` writes nothing at all.

## Siri, Spotlight, Shortcuts, Action button and Control Center (available now)

These need no extension and are part of the app:

| Action | Phrases (examples) |
|---|---|
| Add Expense | "Add an expense in TallySeam", "Log spending in TallySeam" |
| Add Income | "Add income in TallySeam" |
| Review Today | "Review my day in TallySeam" |
| Open Financial Inbox | "Open my TallySeam inbox" |
| Open Daily Allowance | "Open my daily allowance in TallySeam" |

Each one only opens TallySeam at that screen, once the app lock (if on) is passed; none of them speaks or shows an
amount, and Quick Capture saves nothing until the user saves. To use one from the Action button (iPhone 15 Pro and
later): Settings > Action Button > Shortcut > TallySeam > choose the action. For Control Center (iOS 18 and later):
add the Shortcuts control and pick the TallySeam action. A native TallySeam control needs the widget extension above.
