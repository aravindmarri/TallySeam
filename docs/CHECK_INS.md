# Smart Check-Ins

How TallySeam decides whether to check in, about what, and when. Added in 2.3. Two places follow the same rules: the
check-in inside the app, and the Daily Tally reminder notification. There is one engine for both, and at most one
check-in a day.

Everything is worked out on the iPhone. Nothing is sent, and no language model is involved. A check-in never records,
changes or reviews anything by itself: its buttons open the screens that already exist.

## What can be asked, in order

The first kind in this order that has something useful to say is shown. If none has, nothing is shown.

| Order | Kind | When | Switch in Settings |
|---|---|---|---|
| 1 | The day is ending with records to review | From 6 PM, and no reminder covers today | Daily Check-In |
| 2 | Monthly review | Last month has at least 5 entries on 3 days, and its review hasn't been opened | Monthly Review |
| 3 | An expected statement | Its day and the usual delay have passed, for an account whose reminders are on | Statement Reminders |
| 4 | Financial Inbox | Something has waited since before today | Financial Inbox Reminders |
| 5 | Records changed after a review | A day in the last week needs another look | Daily Check-In |
| 6 | Catch-up | Home would offer it, and yesterday is open too | Catch-Up Suggestions |
| 7 | Weekly review | The first 3 days of the week; last week has at least 3 entries on 2 days | Weekly Review |
| 8 | Monthly balance check-in | The balance check-in Home uses is due | Monthly Balance Check-In |
| 9 | The day itself | From 11 AM, today isn't reviewed, and no reminder covers today | Daily Check-In |
| 10 | A convenient reminder time | A time is clear and Smart Timing is off | None: No Thanks turns it off for good |

After an ordinary daily check-in in the last three days, 10 comes before 9. Otherwise it would never get a turn.

"Today isn't reviewed" uses `DailyReviewRepository`, the inbox uses `FinancialInboxService`, catch-up uses
`TallyCatchUpService.homeSuggestion`, balances use `TallyCatchUpLoader.checkInDue`, and the reviews use
`MoneyWrappedService`. `EngagementLoader` only reads them.

## When nothing is shown

- While reminders are paused, in quiet hours, or on a day that isn't chosen.
- Once a check-in was shown that day. "Later" on a question about today brings it back once, three hours later.
- After a smart reminder came that day: that was the day's check-in. The monthly review may still be offered, because it
  comes once a month. A fixed reminder is the person's own, so it only takes the place of the question about the day.
- With more room after several were closed unused: 2 in a row leave 2 days, 3 leave 4, 4 or 5 leave a week, more leave
  two weeks. Using a check-in, tapping a reminder or reviewing a day starts it again from zero. The monthly review isn't
  held back by this.
- About the same thing twice. Using it or Dismiss settles it. After "Later", or a reminder that was about it, it may
  come back once, two days later or more.
- Before the app lock opens, while TallySeam isn't in front, during the launch animation or anywhere but Home.
- While anything else is on screen (the list is below), or once something has been tapped. The one look happens 1.3 seconds
  after Home is still, in the first 20 seconds. Coming back within ten minutes is the same session and brings nothing new.
- While something else is waiting for its turn: an achievement's celebration, a screen asked for by a reminder, a widget, a
  Control Center button, Siri or a shortcut, new Tally Tap captures, or shared files that haven't been shown yet.
- During a backup, a restore, Delete All Data or another import, and while files are being read.
- For someone who has no records from before today.

What counts as on screen (`isShowingSheet` in `App/RootTabView.swift`, and `PresentationProbe`):

| Kind | Which |
|---|---|
| Recording | Quick Add and the full editor, the receipt camera opened from a widget, control or shortcut, the review of an entry from Siri or Shortcuts, the review of Tally Tap captures, Shared with TallySeam |
| Reviewing | Daily Review, Financial Inbox, Catch-Up, the monthly or weekly review, the monthly balance check-in |
| Looking something up | Daily Allowance, Tally Rings and a bill, when opened as a sheet from outside Home |
| Setting up | Getting Started, the reminder time |
| Anything else | A page opened inside Home, any other sheet or alert, and the keyboard |

A screen asked for by a reminder, a widget, a control, Siri or a shortcut also closes a check-in that is open. It doesn't count
as dismissed.

## Reminder notifications

`DailyReminderPlanner` keeps what it had: one-off local notifications for the next seven days, identifiers
`daily-tally.YYYY-MM-DD`, replaced and never added to, none for a reviewed day. The identifier may end in what the
reminder is about (`.monthlyReview`, `.inbox`), so a tap opens that screen, after the app lock. "Remind Me Later" adds
one for today, ending in `.later`. Reminders about an expected
statement ([PERSONALIZATION.md](PERSONALIZATION.md)) take the place of that day's reminder, or come alone when the daily one is
off. At most 10 are pending, and bill reminders at most 54, within the 64 iOS allows. Bill
reminders are separate: they are never moved, merged or cancelled here.

- **Fixed Time** is the time the person picked. It is kept exactly, also in quiet hours, and also when a check-in was
  shown in the app that day.
- **Smart Timing** uses the time worked out below. It stays out of quiet hours, and it isn't sent on a day that already
  had a check-in.
- **In-App Only** sends none.
- The text is fixed. It never holds an amount, a count, a merchant, an account or a bill.
- Permission is asked only when a reminder is turned on or asked for, never at launch. A "no" is respected.

No app code runs when a local notification appears. TallySeam therefore remembers what it planned, and counts a reminder
as sent once its time has passed and notifications are allowed. It never counts as ignored. For the same reason a
reminder about the inbox, a changed day or catch-up is only planned for today, and planned again each time TallySeam
opens. Without opening TallySeam for a week, reminders stop.

## Smart Timing

`AdaptiveReminderPlanner` is a small set of fixed rules. The same records give the same time.

1. It starts from the times that are saved anyway: when days were reviewed and when something was recorded. With Learn
   My Routine on, the times TallySeam was opened for 20 seconds or more are added. A day on which a reminder was tapped
   is left out, because it says when the reminder came, not what suits.
2. Times are rounded to a quarter hour. Until 4 AM they belong to the evening before.
3. Only the last 28 days count. A day 10 days ago counts half as much as today. Each day has one vote, however often
   TallySeam was used.
4. A time is offered when at least 5 different days have a time within an hour of it, and those are at least 60% of the
   votes. Otherwise nothing is offered. A single unusual day changes nothing.
5. Saturday and Sunday get their own time only when it is clear and at least an hour from the weekday time.
6. Three snoozes to about the same time within two weeks count as a clear time too.
7. The suggestion is a question. Enable Smart Reminders turns on the reminder, Smart Timing and Learn My Routine. No
   Thanks is final. After reminders are turned off, nothing is suggested for 60 days.
8. Once on, the time moves only when the routine is at least 30 minutes away from it, by at most an hour, and at most
   every 3 days. It is never between midnight and 4 AM. Picking a time by hand makes it a fixed one.

Times are wall-clock times, so noon stays noon after a flight or a clock change.

## The monthly review

"View My Monthly Review" opens Money Wrapped for last month, with more pages: income and spending, net cash flow, up to
five categories, what changed since the month before, bills and subscriptions, savings goals, net worth, days reviewed,
achievements, and a few next steps. `MonthlyReviewBuilder` puts it together from the totals every other screen uses.

- A page without recorded data is left out. Missing is never shown as zero.
- The comparison needs a full month before it. A new user doesn't see "you spent twice as much".
- Net worth compares the balance check-ins of two months in a row, and says which months.
- Income and net worth stay hidden while they are hidden on Home, and so does what they could be worked out from.
- The share card is the existing private one: habits only, unless the person adds amounts.
- Opened from Reports, it counts as seen and isn't offered again. Reports always has it.

## What is kept, and where

In `UserDefaults` on this iPhone, never in a backup:

| Key | What |
|---|---|
| `dailyTally.reminders.*` | On or off, time, days, pause. As before 2.3 |
| `smartCheckIns.*` | Smart Timing, Learn My Routine, frequency, weekend time, quiet hours, topics that are off |
| `smartCheckIns.history` | Which kind of check-in was shown on which day and how it was answered, at most 160 entries, 60 days. And the coming week's reminder times |
| `smartCheckIns.routine` | Only with Learn My Routine on: the quarter hours TallySeam was used in, at most 4 a day, 28 days, and the smart time |

There are no amounts, names, merchants or record identifiers in any of them. An inbox item is remembered by a short
one-way code. Turning Learn My Routine off deletes its times. Reset Personalization removes all but the reminder's own
switch, time and days. Delete All Data removes everything under `smartCheckIns.*`; a reminder that is on is then planned
again. There is no schema change and no change to backups.

Someone who had reminders before 2.3 keeps the same time and the same days. An all-week reminder becomes Daily, chosen
days become Selected Days.

## Code

| Part | File |
|---|---|
| Choices | `Services/Engagement/EngagementSettings.swift` |
| Which time suits | `AdaptiveReminderPlanner.swift`, `RoutineEvidence.swift` |
| What was asked | `EngagementHistory.swift` |
| Whether, what and when | `EngagementDecisionEngine.swift` |
| One use of TallySeam | `EngagementSession.swift` |
| Doing it | `EngagementCoordinator.swift`, `EngagementLoader.swift` |
| Words | `CheckInWording.swift` |
| Notifications | `Services/DailyReminders.swift` |
| Monthly review | `MonthlyReview.swift`, `Services/WrappedLoader.swift`, `Features/Wrapped/WrappedSlides.swift` |
| Screens | `Features/CheckIns/` |

The coordinator lives in `AppContainer`, because the app lock takes the views away. When TallySeam locks, an unanswered
check-in goes away without counting as dismissed.

## Tests

`AdaptiveReminderTests`, `EngagementDecisionTests`, `EngagementReminderPlanTests`, `EngagementSessionTests`,
`EngagementCoordinatorTests`, `MonthlyReviewTests` and `SmartCheckInsIntegrationTests` (the real store and the real
loader). `TallySeamUITests/SmartCheckInsUITests` opens every check-in with made-up data
(`--tallyseam-engagement=<state>`, debug builds only), and takes the pictures. It runs in the "UI audit" workflow with the
suites `visual` and `features`, which are started by hand. The device rows are in section 27 of
[DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md).

## Limits

- A reminder can't know what happened after TallySeam was last open. The text is chosen so that it stays true.
- Someone who uses TallySeam only by tapping its reminder gives Smart Timing nothing to learn from. The time stays as it
  is.
- Settings aren't in backups, so a new iPhone starts again.
- Finding out what is waiting reads the same records as Home. It is done once, when TallySeam opens. With tens of
  thousands of records that can be felt as a short pause; it hasn't been measured on an iPhone.
