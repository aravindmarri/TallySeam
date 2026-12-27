# TallySeam for Apple Watch

The watch app (`TallySeamWatch/`) and its complications (`TallySeamWatchWidgets/`) are part of the iPhone app: Xcode
embeds them, and the App Store or TestFlight installs them together. They need watchOS 10 or later.

What still depends on the maintainer is signing: two App IDs, the App Group and two provisioning profiles. A build for
the simulator needs none of them. Nothing here has been tried on a physical Apple Watch yet.

## What the watch does

| Screen | Shows or does |
|---|---|
| Today | As much as the watch's own privacy level allows: today's review, Tally Rings, how many entries wait in the Financial Inbox, how the Daily Allowance is going, and the amount left today. With actions only, the two buttons to note a payment. It says so when nothing was sent yet or the figures are from an earlier day |
| Expense, Income | A keypad with the currency's own decimals, then what it was for (dictation, Scribble or keyboard), then Send to iPhone |
| After sending | What really became of it: waiting for the iPhone, sent, on the iPhone, in the Financial Inbox, or couldn't be sent. Try Again when it helps |
| Sent | Every payment that isn't confirmed yet, and for a while the ones that are. Send Again, Remove |
| Complications | Quick Expense and Quick Income (they open the keypad and show nothing about the person), Today, Daily Allowance and Tally Rings, on watch faces and in the Smart Stack (`SharedUI/`) |

On the iPhone: **Settings > Apple Watch**, always there. It shows whether a watch is paired, whether TallySeam is
installed on it and when it was last updated, how to install it, "Share with Apple Watch", the
privacy level for the watch and what stays private. The Financial Inbox's Add menu leads to the same screen ("Add from Apple Watch").

## Rules

- **Nothing on the watch records a transaction.** A payment becomes one unfinished entry in the Financial Inbox, saved
  only while TallySeam is open and unlocked (the same gate as Tally Tap). The user finishes it on the iPhone.
- The watch holds the latest privacy-filtered glance (the one widgets get): no merchant, title, note, account, category,
  transaction or database. It has a privacy level of its own, with the same
  four steps and rules as the widgets ([WIDGETS_SETUP.md](WIDGETS_SETUP.md)), and starts without anything about money. With TallySeam's
  app lock on it holds only that fact and the keypad's currency until the person chooses more for that time, and never an amount.
  The iPhone leaves out what isn't allowed before it sends. Amounts are privacy-sensitive, and gone from the screen when the wrist is down. While amounts are hidden in
  Settings > Privacy Options, the watch and its complications get none either, whatever was chosen for it.
- WatchConnectivity carries everything directly between the paired devices. No server.

## How a payment travels

1. **Watch.** Send writes the payment to a file (`Shared/WatchOutbox.swift`), then hands it to the system's queue
   (`transferUserInfo`). The queue delivers it even when neither app is running. With the iPhone in reach it is also sent
   directly for a quick answer.
2. **iPhone, on arrival.** iOS may start TallySeam in the background with the iPhone locked. The payment is checked
   (version, currency code, a plain amount, a note of at most 60 characters, at most 7 days old) and written to its own
   protected file (`TallySeam/Services/WatchCaptureStaging.swift`) before iOS is told that it was taken. The watch is
   answered: *received*.
3. **iPhone, open and unlocked.** Each file becomes one unfinished draft whose id is the payment's id, then the id goes
   into a list of handled ids, then the file is removed. The watch is answered: *in the inbox*. As TallySeam starts, that
   answer waits for iOS to have the connection ready.
4. **Watch.** The answer settles the payment, and the watch forgets its amount and note.

| If this happens | Then |
|---|---|
| The same payment arrives again (retry, both ways of sending, a restart) | Its id finds the file, the draft or the list. It is answered, never added. A draft that was finished or discarded doesn't come back (ids are kept 14 days; a watch can send for 7) |
| TallySeam or the watch app is closed at any point | The file on that device is still there. The next start goes on from it |
| The answer is lost | After 10 minutes the watch sends the payment again, which is how it asks |
| The iPhone is out of reach for days | It waits on the watch for up to 7 days, then says that it couldn't be sent. At most 20 wait |
| TallySeam isn't opened on the iPhone | It waits there for up to 30 days. At most 50 wait; the watch keeps any more |
| The inbox is full | It waits on the iPhone, and Settings > Apple Watch says so |
| An amount has more decimals than its currency | Never rounded: it goes into the draft's notes |

**Delete All Data** removes the waiting files, the list and the choices for the watch, and tells the watch to forget everything it has
from before that moment. The word (a date, nothing else) goes along with everything the watch is sent later, so a watch
that was out of reach still learns of it, and anything noted before it is refused.

## Before the first signed build

Signing never goes through the repository. [APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md) has every step for all five parts
of the app, in order; [RELEASE_SIGNING.md](RELEASE_SIGNING.md) says how the release workflow uses them. For the watch it comes to
this:

1. In Certificates, Identifiers & Profiles, create the App IDs `io.github.aravindmarri.tallyseam.watchkitapp` and
   `io.github.aravindmarri.tallyseam.watchkitapp.widgets`, both with the App Group
   `group.io.github.aravindmarri.tallyseam`. The entitlements are in `Entitlements/`.
2. Create an App Store provisioning profile for each. `project.yml` takes their names from `TALLYSEAM_PROFILE_WATCH` and
   `TALLYSEAM_PROFILE_WATCH_WIDGETS`.
3. App Store Connect needs Apple Watch screenshots for an app that contains a watch app.

## Pictures without a watch

A Debug build opens in one state with made-up figures: `--tallyseam-watch-demo=home`, `home-dark-hidden`, `home-over`,
`home-progress`, `locked` (actions only), `empty`, `stale`, `keypad`, `capture-expense`, `capture-income`, `sent`, `waiting`, `failed`, `pending`,
`complications` or `complications-private` (`TallySeamWatch/WatchDemo.swift`; not in a Release build). `tools/ci_watch_screens.sh` takes a picture of
each on a small and a large simulator. The complications' picture shows their views on one screen, not on a watch face.
`TallySeamUITests/WatchSettingsUITests.swift` takes the pictures of the iPhone's screen.

## Checks on real devices

DEV-WCH-01 to DEV-WCH-12 in section 28 of [DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md): installing, amounts and the
lowered wrist, the app lock, the keypad and dictation, sending while the iPhone is away or locked, repeats, complications,
midnight, sharing turned off, Delete All Data, and VoiceOver.
