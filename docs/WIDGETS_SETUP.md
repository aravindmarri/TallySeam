# TallySeam widgets and Control Center

TallySeam has Home Screen and Lock Screen widgets, and buttons for Control Center (iOS 18 and later). The widget
extension `TallySeamWidgets` is embedded in the app. What the maintainer has to create in the Apple Developer account
before it can be signed (App IDs, the App Group, profiles) is in [APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md).

## What there is

| Widget | Sizes | Shows, as far as the privacy level allows | Opens |
|---|---|---|---|
| Quick Actions | Small, Medium | One action, or four: Add Expense, Add Income, Scan Receipt, Review Today. The same at every level | The screen of the action |
| Today | Small, Medium | Today's review, a review that is ready, the streak, what waits | Daily Tally or the review |
| Daily Allowance | Small, Medium, Large, Lock Screen | How today and the month's budget are going, in words and bars. With amounts: what's left today, the daily limit and what's left of the month. The medium and large sizes have buttons | Daily Allowance |
| Tally Rings | Small, Medium, Lock Screen | The three rings with their counts | Tally Rings |
| Upcoming | Small, Medium | How many bills and renewals the next seven days bring, and whether TallySeam expects a statement to import. Never a name or an amount, and never that a bank has made a statement | Bills or Import |
| Financial Inbox | Small | How many items wait, or "All caught up" | The Financial Inbox |
| Quick Action | Lock Screen circular, rectangular and inline | One action | The screen of the action |

| Control Center button | Opens |
|---|---|
| Add Expense, Add Income | Quick Add. Nothing is saved until the person saves it |
| Scan Receipt | The Import tab with the camera |
| Review Today | Daily Tally for today |
| Financial Inbox | The Financial Inbox |
| Daily Allowance | The allowance |

The person finds all of it in **Settings > Widgets**: the four privacy levels with an example of each, what to leave out
within a level, previews drawn by the widgets' own code, the quick action, how to add them, and what they can see.

## The four privacy levels

| Level | What may be shown | With the app lock on |
|---|---|---|
| Maximum Privacy | Actions only. No amount, percentage, count or state, not even that there is a lock | The start for everyone who uses the app lock |
| Private Progress | Rings, finished reviews, streaks, how many items wait, days left in the month. Nothing about money. The start without the app lock | Only after it is chosen while the lock is on |
| Spending Status (recommended) | Also how today's allowance and the budget are going, and how many bills and renewals come up | Only after it is chosen while the lock is on |
| Show Amounts | Also three figures: what's left today, the daily limit, what's left of the month's budget | Never |

- **Two choices are kept**, one for the time the app lock is off and one for the time it is on. A choice made without the lock
  never carries over to it. Turning the lock on therefore always takes everything away until the person decides again.
- **Showing more is confirmed** with a sentence about who can see it. Showing less happens at once.
- **Amounts hidden in the app** (*Hide Income*, *Hide Net Worth*, or the choice for the background) make Show Amounts count as
  Spending Status. Today's allowance is neither income nor net worth, but more people see a Home Screen than an open app.
- **Income, balances, net worth, merchants, banks, accounts and transactions** are never shown at any level.
- **A single widget** can be made stricter with *Edit Widget*, never looser.
- **The Lock Screen** offers actions only until *Show Progress on the Lock Screen* is turned on. Then it may show what Private
  Progress allows, never more. A Home Screen widget in StandBy follows the same rule.
- **Apple Watch** has a level of its own: [WATCH_SETUP.md](WATCH_SETUP.md).
- Whoever turned on *Show Amounts in Widgets* in 2.4 or earlier keeps that without the app lock.

## How it is enforced

1. `GlancePrivacy.resolve` (`TallySeam/Services/GlancePrivacy.swift`) is the only place that decides. In goes: whether the app lock is
   on, off or can't be read, both saved choices, what is hidden in the app, and what was switched off. Out comes a level.
   Anything that can't be read or isn't known means actions only.
2. `GlanceFactsReader` reads only what that level needs. `TallyGlanceBuilder` puts in only what it allows. What may not be shown is
   not marked as hidden: it isn't there.
3. The app writes `TallyGlance.json` (at most 16 KB) into the App Group container. The extension reads only that file and has no
   code for the database. While amounts are off, how much of the allowance or the budget is used is written in whole tenths, rounded down,
   so it can't be turned back into an amount.
4. The rules are applied once more to what the widget reads (`applyingPrivacyRules`), then for that one widget and its place
   (`forWidget`). Both can only take away.
5. What is said (`GlanceFaces.swift`, `ActionFaces.swift`) is made from the result, and VoiceOver reads the same values. An amount
   that isn't shown can't be in either.

**When a choice becomes stricter** the file is rewritten at once, iOS is asked for new pictures, and the watch is sent its new copy. If the
file can't be replaced, the old one is removed; if that fails too, it is emptied or marked as withdrawn, and TallySeam tries again.

**What iOS keeps.** iOS draws widgets ahead of time and stores the pictures. TallySeam can ask for new ones and can't remove the
old ones itself, so a picture can stay for a moment after a stricter choice. A watch that is out of reach keeps its last copy
until it is back.

**On a locked iPhone** amounts are marked privacy-sensitive. If the person doesn't allow Lock Screen widgets while locked, a widget says
"Hidden while locked", without the state.

**Delete All Data** removes the file and starts all these choices over.

## The words

The Today widget greets in the morning, asks at noon and offers the review from six in the evening. At the weekend and in the last
three days of a month the words differ. All of it comes from fixed rules in `ActionFaces.swift`, from what is recorded, the clock and
the calendar. No model writes it. What is known (a day that changed since its review, a monthly review that is ready) comes before a
greeting. *Friendly Messages* turns the greetings off.

## When widgets change

- The app works the glance out again when it comes to the front or leaves it, two seconds after the last of a run of
  saves, and at once when the lock, a choice about what may be shown, the inbox, the currency, the first day of the week, the weekly goal, the
  day or the time zone changes (`TallySeam/App/GlanceRefresh.swift`). It writes the file and asks iOS to redraw only when the
  file would say something new.
- The glance also holds the next two days, worked out by the same services as if TallySeam were opened on those mornings
  with nothing new recorded. So a widget moves on at midnight and into a new month by itself. After that it says "Open
  TallySeam to update" and shows no figures.
- The widget asks for its timeline again every midnight and compares days in the time zone the iPhone is in, so a trip
  can't leave yesterday's or tomorrow's figures standing.

## How a tap reaches its screen

- A widget or a button on it has one address (such as `tallyseam-widget://open/allowance`, `Shared/WidgetLink.swift`). iOS hands it
  straight to TallySeam. The scheme isn't registered in the Info.plist on purpose, so other apps and websites can't use
  it, and TallySeam accepts exactly the addresses in that file. An address names a screen and carries nothing else.
- A Control Center button runs `OpenScreenIntent` (`SharedIntents/`), an `OpenIntent` that belongs to both the app and the
  extension. That is what Apple requires for a control that opens its app.
- Both ask `AppShortcutRouter`, like Siri and reminders do: the screen waits for the app lock and for anything already
  open, including a form or an alert that a screen opened itself (`PresentationProbe.uncovered()`), and a request older than
  five minutes is dropped. A second tap while that screen is open changes nothing, so closing it really closes it.

## Code

| Where | What |
|---|---|
| `Shared/TallyGlance.swift` | The file and its privacy rules |
| `Shared/WidgetPrivacyLevel.swift` | The four levels |
| `Shared/GlanceFaces.swift`, `Shared/ActionFaces.swift` | What each widget says in each state, and the timeline |
| `SharedUI/` | How it looks. Also used by the Apple Watch complications and the previews |
| `TallySeamWidgets/` | The extension: the widgets, what Edit Widget offers, and the controls |
| `TallySeam/Services/GlancePrivacy.swift` | Which level counts |
| `TallySeam/Services/GlanceFactsReader.swift` | Reads what the glance is made of, once for the widgets and the watch |
| `TallySeam/Services/TallyGlanceBuilder.swift` | Builds and writes the glance |
| `TallySeam/Features/Widgets/` | Settings > Widgets |

## Signing

Without the App Group entitlement there is no shared container. The app then writes nothing, Settings > Widgets says
"Widgets can't read TallySeam in this version", and the widgets say "Not available in this version". Builds with
`CODE_SIGNING_ALLOWED=NO` are like that; a simulator build signed ad hoc (`CODE_SIGN_IDENTITY=-`) has the group.

## To check on an iPhone

The rows to fill in are DEV-WID and DEV-CC in section 28 and DEV-WPL in section 32 of
[DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md). In short:

1. Add each widget to the Home Screen and the Lock Screen. Tap each: its own screen opens, also from a locked TallySeam.
2. Go through the four levels, turn on Hide Net Worth, and turn the app lock on: the widgets follow within a moment.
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
