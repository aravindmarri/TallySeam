# Sharing into TallySeam

Photos, Files and other apps can hand a file to TallySeam through the iOS share sheet: **Share > TallySeam**. The share screen
only makes a protected copy. Reading, checking for duplicates and recording happen in TallySeam, with the imports that were
there before, after the app lock.

## What can be shared

| File | Up to | What it can be | Opens in |
|---|---|---|---|
| Image (JPEG, PNG, HEIC, AVIF, TIFF, GIF, WebP) | 25 MB | Receipt, screenshot, or "Decide in TallySeam" | Receipt review or the screenshot list |
| PDF, also with a password | 50 MB | Statement | Statement review, after the password if it has one |
| CSV or TSV | 10 MB | Statement or export | CSV import |
| Text | 10 MB | Statement | Statement review |

At most 10 files in one share and 20 waiting in all. An image starts as what its name says ("screenshot", "receipt"). Otherwise a
PNG starts as a screenshot and any other image as a receipt; the person can change it in the share screen and again in TallySeam.
A PDF or an image is recognized by its first bytes, not by its name. CSV and text go by the name or by what the other app says,
and are checked for being text.

## From the share sheet to a record

1. The extension copies each file in pieces of 256 KB, so a large file never fills its memory, and works out its SHA-256
   fingerprint on the way. It opens no financial data, reads no store and has no network code.
2. **Save** writes one small note per file, last. A copy without a note doesn't exist for TallySeam. The screen then says for
   each file whether it was saved, and asks the person to open TallySeam: iOS gives a share extension no supported way to do it.
3. TallySeam looks for notes once it is active and unlocked. New files open the sheet **Shared with TallySeam** one time, only
   when nothing else is on screen. Left for later, they stay in the Financial Inbox.
4. **Review** opens the existing import. The file leaves the hand-over when that import has it for good, or when the person
   removes it:

| Import | The copy is deleted when |
|---|---|
| Receipt | Its review opens. The receipt is then already stored in TallySeam, waiting in the Financial Inbox, under the shared file's own id |
| Screenshot | It is recorded, saved to the inbox or removed from the list |
| Statement | The statement is saved |
| CSV | The rows were added |

Closing TallySeam in between loses nothing: the file waits again. It also doubles nothing: a receipt is stored under one id, a
statement is known by its fingerprint, and the existing duplicate checks run as for any other import. Nothing is ever recorded
without the person's confirmation.

## The hand-over folder

`SharedFiles/` in the App Group `group.io.github.aravindmarri.tallyseam.share`. Only the app and this extension have that
group. Widgets and the Apple Watch use another one and can't reach it.

- Random names. The file's own name is only inside the note.
- Complete Data Protection, and excluded from device backups. TallySeam's own backups never include it.
- Everything read back is checked again: version, id, size, format, kind, dates and fingerprint. What doesn't pass is deleted.
- Deleted 7 days after sharing, at launch or when TallySeam opens. Leftovers of an interrupted share go after an hour.
- **Delete All Data** removes the folder. A share that is open at that moment can't bring it back.

## What the person is told

| Situation | Answer |
|---|---|
| Not an image, PDF, CSV or text file | TallySeam isn't offered, or the row says it can't be added |
| Too large, empty, or not what its name says | The row says which |
| Shared twice, or already waiting | Kept once; the row says so |
| Too little storage | Nothing is copied; the row says so |
| Cancel | The copies are deleted |
| Can't be read in TallySeam | The reason, with Review (to try again) and Remove |

## Code

- `SharedImport/`: rules, hand-over and the share screen's state. Foundation and CryptoKit only; in the app and the extension.
- `TallySeamShare/`: the extension: `Info.plist` with the activation rule, view controller, file loading and screen.
- `TallySeam/Services/SharedItemsCenter.swift` and `TallySeam/Features/SharedItems/`: taking over, routing and the sheet.
- `TallySeam/App/ScreenshotDemoShare.swift`: synthetic files for UI tests (`--tallyseam-share=<state>`, Debug only).
- Tests: `ShareHandoverTests`, `SharedItemsTests`, and `ShareUITests` on the simulator.

A signed build needs the App ID `io.github.aravindmarri.tallyseam.share` and the App Group above, on the app's App ID too.
Without the group the share screen says that nothing could be saved, and the rest of TallySeam is unchanged. The steps are in
[APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md); the checks on an iPhone are DEV-SHI in section 28 of
[DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md).
