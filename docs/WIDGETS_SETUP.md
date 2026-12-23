# TallySeam widgets and Control Center

TallySeam has Home Screen and Lock Screen widgets, and buttons for Control Center (iOS 18 and later). The widget
extension `TallySeamWidgets` is embedded in the app. What the maintainer has to create in the Apple Developer account
before it can be signed (App IDs, the App Group, profiles) is in [APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md).

## What there is

| Widget | Sizes | Shows | Opens |
|---|---|---|---|
| Daily Allowance | Small, Medium, Lock Screen rectangular, circular and inline | Whether today is on track, over, or the budget is used up, and the days left. With amounts on: what's left today, the daily allowance and how much of it is spent | Daily Allowance |
| Tally Rings | Small, Lock Screen circular, rectangular and inline | The three rings with their counts | Tally Rings |

| Control Center button | Opens |
|---|---|
| Add Expense, Add Income | Quick Add. Nothing is saved until the person saves it |
| Scan Receipt | The Import tab with the camera |
| Review Today | Daily Tally for today |
| Open Financial Inbox | The Financial Inbox |
| Daily Allowance | The allowance |

The person finds all of it in **Settings > Widgets**: the switch for amounts, previews drawn by the widgets' own code,
how to add them, and what they can see.

## Privacy

- **One small file.** The app writes `TallyGlance.json` (at most 16 KB) into the App Group container. The extension reads
  only that file. It has no code for the database and can't open it. The file never holds a merchant, title, note,
  account, category, transaction, balance or income.
- **App lock.** While it is on, the file says only that TallySeam is locked. Turning the lock on or off rewrites it at once.
- **Amounts are off** until the person turns on *Show Amounts in Widgets*.
- **Hidden in the app means hidden in the widgets.** While *Hide Income*, *Hide Net Worth* or *Hide Sensitive Amounts When
  App Enters Background* is on, widgets show no amounts, whatever the switch says. Today's allowance is neither income nor
  net worth, but more people see a Home Screen than an open app, so the stricter choice wins. The settings screen says so
  when it applies. The same goes for Apple Watch and its own switch.
- **On a locked iPhone** amounts are marked privacy-sensitive. If the person doesn't allow Lock Screen widgets while
  locked, the allowance widget says "Hidden while locked", without the state.
- **VoiceOver** reads one sentence per widget, made from the same values as the picture. An amount that isn't shown is
  never in it.
- **Delete All Data** removes the file and turns amounts off. The next file is an empty start.
- **If the file can't be replaced** (for example no space), the old one is removed, so a widget never keeps an amount that
  may no longer be shown.

## When widgets change

- The app works the glance out again when it comes to the front or leaves it, two seconds after the last of a run of
  saves, and at once when the lock, a choice about amounts, the currency, the first day of the week, the weekly goal, the
  day or the time zone changes (`TallySeam/App/GlanceRefresh.swift`). It writes the file and asks iOS to redraw only when the
  file would say something new.
- The glance also holds the next two days, worked out by the same services as if TallySeam were opened on those mornings
  with nothing new recorded. So a widget moves on at midnight and into a new month by itself. After that it says "Open
  TallySeam to update" and shows no figures.
- The widget asks for its timeline again every midnight and compares days in the time zone the iPhone is in, so a trip
  can't leave yesterday's or tomorrow's figures standing.

## How a tap reaches its screen

- A widget has one address (`tallyseam-widget://open/allowance` or `…/rings`, `Shared/WidgetLink.swift`). iOS hands it
  straight to TallySeam. The scheme isn't registered in the Info.plist on purpose, so other apps and websites can't use
  it, and TallySeam accepts exactly those two addresses.
- A Control Center button runs `OpenScreenIntent` (`SharedIntents/`), an `OpenIntent` that belongs to both the app and the
  extension. That is what Apple requires for a control that opens its app.
- Both ask `AppShortcutRouter`, like Siri and reminders do: the screen waits for the app lock and for anything already
  open, including a form or an alert that a screen opened itself (`PresentationProbe.uncovered()`), and a request older than
  five minutes is dropped. A second tap while that screen is open changes nothing, so closing it really closes it.

## Code

| Where | What |
|---|---|
| `Shared/TallyGlance.swift` | The file and its privacy rules |
| `Shared/GlanceFaces.swift` | What each widget says in each state, and the timeline |
| `SharedUI/` | How it looks. Also used by the Apple Watch complications and the previews |
| `TallySeamWidgets/` | The extension: the bundle and the controls |
| `TallySeam/Services/TallyGlanceBuilder.swift` | Builds and writes the glance |
| `TallySeam/Features/Widgets/` | Settings > Widgets |

## Signing

Without the App Group entitlement there is no shared container. The app then writes nothing, Settings > Widgets says
"Widgets can't read TallySeam in this version", and the widgets say "Not available in this version". Builds with
`CODE_SIGNING_ALLOWED=NO` are like that; a simulator build signed ad hoc (`CODE_SIGN_IDENTITY=-`) has the group.

## To check on an iPhone

The rows to fill in are DEV-WID and DEV-CC in section 28 of [DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md). In short:

1. Add each widget to the Home Screen and the Lock Screen. Tap each: its own screen opens, also from a locked TallySeam.
2. Turn amounts on and off, turn on Hide Net Worth, and turn the app lock on: the widgets follow within a moment.
3. Lock the iPhone with Lock Screen widgets not allowed while locked: no amount is readable.
4. Leave TallySeam closed over midnight: the widgets show the new day. After three days they ask to open TallySeam.
5. Change the time zone in Settings: the widgets show the day that it is there.
6. Try light, dark, tinted and clear Home Screens, and the largest text.
7. On iOS 18 or later, add all six buttons to Control Center, one to the Lock Screen and one to the Action button.
8. Delete All Data: the widgets say to open TallySeam, then to set a budget.

## Siri, Spotlight, Shortcuts and the Action button

These need no extension. Each only opens TallySeam at that screen; none speaks or shows an amount.

| Action | Phrases (examples) |
|---|---|
| Add an Entry | "Add an entry in TallySeam", "Tell TallySeam what I spent" |
| Add Expense | "Add an expense in TallySeam", "Log spending in TallySeam" |
| Add Income | "Add income in TallySeam" |
| Review Today | "Review my day in TallySeam" |
| Open Financial Inbox | "Open my TallySeam inbox" |
| Open Daily Allowance | "Open my daily allowance in TallySeam" |
| Scan Receipt | "Scan a receipt in TallySeam" |
| Open Tally Rings | "Open my Tally Rings in TallySeam" |

Add an Entry also takes one sentence, or an amount when it has none, and opens it as a review:
[SIRI_SETUP.md](SIRI_SETUP.md).

*Open Screen* in the Shortcuts app opens any of them from one action. On iOS 17 these take the place of the Control
Center buttons: Settings > Action Button > Shortcut > TallySeam, or a shortcut on the Home Screen.
