# Personalization

A name, goals, a guide that sets up only what someone wants, and reminders about the next statement. All of it is optional,
works offline and stays on the iPhone. Nothing here changes a record, a total or the way a figure is calculated.

## Getting Started

`SetupModel` runs the guide; `AppContainer` holds it, so the app lock can take the screen away without losing an answer.

1. Welcome, then a choice: Quick Setup (name and currency, goals, payment methods, budget), Customize Everything, or single
   parts. Only the chosen parts have a page.
2. Each page can be skipped, and Back keeps what was typed. A skipped page goes back to how it was before the guide.
3. The last page lists what was chosen. Each line leads back to its page. Its buttons are what saves.

Records (settings, payment methods, budgets) go into one save. The other choices follow only when it succeeded. Only what
differs is written, so a second tap, or running the guide again, adds nothing. Closing TallySeam before the last page saves
nothing, and the guide starts again. Someone who updates never sees it by itself.

Permission for notifications is asked at the first choice that needs one. The app lock changes only after Face ID or the
passcode succeeded.

| Choice | Where it is kept | Also changed in |
|---|---|---|
| Currency, first day of the week, appearance, app lock | `AppSettings` | Settings |
| Payment methods, budgets | Their own records | Settings |
| Name, Include My Name | `profile.*` | Settings > Personal Profile |
| Goals, setup list | `personalization.*` | Home > For You > Edit |
| Apple Intelligence | The two keys its features always had | Settings > Smart Suggestions |
| Reminders | `dailyTally.reminders.*`, `smartCheckIns.*`, bill reminder keys | Settings |
| Hidden amounts, widgets, watch | Their own keys | Settings |
| Statement dates and reminders | `statementFollowUps.v1` | Settings > Statement Reminders |

**Currency (2.4.1).** A new installation starts with the currency of the iPhone's region: USD, EUR, GBP, CAD, AUD, INR or JPY, and
USD where TallySeam doesn't have the region's own. That holds when the guide is skipped too. It can be changed in the guide and in
Settings. A currency that is there already is never changed, whatever the region, and no record is ever converted.

**Cash (2.4.1).** The Cash made by the guide or by quick account setup has one fixed id (`AutomaticCash`). When a backup brings
another cash account, the guide's Cash is removed if nothing uses it. If records use it, they move to the backup's Cash only when
that one is just as plain; each keeps an account. An account with its own name is never joined with another, and two accounts
made by people never are, whatever they are called. Before 2.4.1 the guide's Cash had a new id each time, so it can't be
recognised on an iPhone that was set up earlier.

There is no new schema version. What is in `UserDefaults` isn't in backups, and Delete All Data removes it.

## The budget preview

`SetupBudgetPreview` asks `DailyAllowanceService` for the first day of the current month with nothing recorded: $2,500 in a
month of 31 days is $80.64 a day. The page says that this is before spending, bills and money set aside. A budget that is
there already is changed, never doubled, and only when its amount was changed.

## Goals and Home

`HomeLayout` is a pure function of the goals. Month or year, the totals, the quick actions and Today never move. Below them
the cards of the chosen goals come first, and nothing is hidden. For You has at most three places without a card of their
own. Home never changes by itself.

Finish Setting Up appears only after the guide. A line that was turned down doesn't come back, and neither does the list
once it is hidden.

## Statement reminders

TallySeam isn't connected to a bank. It works out when a statement may be ready from the ones that were imported.

The dates of a statement stay apart: period start and end, the day it was issued, the day its file was shared, the import,
and the end of its review and reconciliation. A date is read from the statement, estimated, or entered by the person, and
the screens say which.

- **Prediction** (`StatementPredictor`): at least three statements of an account that agree within three days, by issue date or
  by closing date, never mixed. It follows months (also short ones and quarters), fixed intervals such as 28 days, and a
  bank that moved its date. Otherwise it says nothing.
- **Example:** issued on October 15, November 15 and December 15, imported on the 17th, 18th and 17th. The next is expected
  around January 15, with a reminder on January 17.
- **How long someone takes** comes only from imports made as the statements came. Several imported on one day, duplicates,
  restored backups and imports more than three weeks late don't count.
- **After an import** TallySeam asks once for each account: Remind Me, Choose a Date or Not Now. Before there are three
  statements the suggestion is a month later, and says that it is a guess.
- **States:** Upcoming, Expected, Waiting for Import, File Received, Imported, Review Pending, Reconciliation Pending,
  Completed, Snoozed, Skipped.
- **Reminders** use the daily reminder's one notification a day. The text is fixed: no bank, account or amount. After three
  statements that never came, an account goes quiet.

## Names on what is shared

Off until Include My Name When Sharing is turned on. Family snapshots, achievement cards, and the monthly and yearly cards
start with that choice, show exactly what will be sent, and can change or leave out the name for that one. In a family
snapshot it is inside the sealed part, never in the file's name or a log. A name is what the sender typed, not proof of who
they are. Two people's snapshots of one month are both kept.

Shared pictures have no link until `AppLinks.appStore` holds a public App Store page.

## Tests

`PersonalizationTests`, `SetupModelTests`, `StatementPredictionTests`, `StatementFollowUpCenterTests`, and new cases in
`FamilySharingTests` and `AchievementShareTests`. `TallySeamUITests/PersonalizationUITests` opens each page with made-up data
(`--tallyseam-setup=<state>`, debug builds only) and takes the pictures. The device rows are in section 30 of
[DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md).
