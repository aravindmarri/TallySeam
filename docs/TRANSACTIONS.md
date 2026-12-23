# Recording transactions, bills and subscriptions

How an entry is composed, what each choice saves, and what is checked first. Loans, debts and purposes are in
[LIABILITIES.md](LIABILITIES.md); Quick Add's destinations are in [QUICK_ADD.md](QUICK_ADD.md); where each screen leads
is in [NAVIGATION.md](NAVIGATION.md).

## One entry, two forms

`TransactionComposition` is an entry that isn't saved yet: the transaction, any loan, person or purpose beside it, the
bill or subscription it creates or pays, the Financial Inbox entry it finishes, and a fixed id. Quick Add and the full
editor edit the same value in the same sheet, so moving between them loses nothing and nothing is saved on the way.

Six things stay separate, because one never implies another:

| Question | Where it lives |
|---|---|
| Direction | Expense, Income, Transfer |
| What it was for | The purpose |
| Category | The category |
| Does it repeat? | The bill's schedule |
| Has it been paid? | Whether a transaction exists |
| Which bill does it pay? | The link to the bill |

An expense starts as **Regular**. The other choices are Bill, Subscription, Loan Payment, Card Payment and Money Lent.
Loan and card payments become transfers and money lent becomes a purpose, so each keeps its own accounting.

## What each choice saves

| Choice | Button | Transaction | Bill or subscription | Spending |
|---|---|---|---|---|
| Regular expense | Save Expense | One | None | The amount |
| Bill, paid | Save Bill & Payment | One, linked | One; next due date after this payment | The amount |
| Bill, not paid yet | Schedule Bill | None | One | Nothing until paid |
| One-time bill, paid | Save Bill & Payment | One, linked | One, finished | The amount |
| Subscription, paid | Save Subscription & Payment | One, linked | One; next renewal | The amount |
| Subscription, not paid yet | Save Subscription | None | One | Nothing until paid |
| Payment of an existing one | Record Payment | One, linked | Moves to its next due date | The amount |
| Loan payment | Save Loan Payment | One, with its breakdown | The loan's reminder moves on, if it has one | Interest and charges only |
| Credit card payment | Save Transfer | One transfer | None | Nothing: the purchases were already counted |
| Money lent | Save Expense | One, with a debt | None | Nothing: it is owed to you |

Before saving, the form says what will happen, for example "$17.99 will be recorded today. The next renewal is
January 22."

An entry without a description or merchant is named for what it was: the purpose and the person or loan ("Lent to Sam", "Car loan
payment"), then "Card payment", then the category, then the type. The rule (`MovementTitle`) is the same for every way of
recording, and also when an entry is finished later.

## Where an entry can come from

| Way in | What it is before the person confirms |
|---|---|
| Quick Add, the full editor | Nothing is stored until Save, or Finish Later |
| Receipt | A receipt waiting in the Financial Inbox; scanned on the Import tab, nothing until it is saved. Paid With may suggest a card, from the last four digits printed on it or the one usually used there; nothing is chosen until it is tapped |
| Screenshot, Tally Voice, Siri and Shortcuts | A review in memory. Only Record or Save to Inbox stores it ([SIRI_SETUP.md](SIRI_SETUP.md)) |
| Statement or CSV | Lines to confirm, match or add ([STATEMENT_IMPORT.md](STATEMENT_IMPORT.md)) |
| Shared from another app | A protected copy that opens in one of the reviews above ([SHARE_EXTENSION.md](SHARE_EXTENSION.md)) |
| Tally Tap | An unconfirmed draft ([TALLY_TAP_SETUP.md](TALLY_TAP_SETUP.md)) |
| Apple Watch | An unfinished entry in the Financial Inbox ([WATCH_SETUP.md](WATCH_SETUP.md)) |

None of them records a transaction by itself.

## Accounting decisions

- **A bill is an obligation, never spending.** Only a recorded payment counts. "Pays automatically" is a note:
  TallySeam still records a payment only when the person does.
- **A subscription is a bill in the Subscriptions category**, as before. There is no second schedule engine.
- **Converting or linking changes no total.** The recorded transaction keeps its id, amount, account, date, receipt,
  notes, split and statement match. A payment made into a subscription moves to the Subscriptions category.
- **Linking an older payment adds it to the history** and leaves the due date where it is.
- **Unlinking or deleting a bill's payment makes its period owed again**, when that payment had moved the due date and
  nothing changed the schedule since. Unlinking keeps the transaction as an ordinary expense. A one-time bill is owed again.
- **A monthly or yearly bill keeps its day.** Due on the 30th, it falls on February 28 and then on March 30. A bill on a
  month's last day can be set to the last day of every month.
- **Pausing and cancelling keep every payment.** Cancelling also stores the date. Resuming skips due dates that passed
  while it was stopped.
- **Editing the amount changes what is expected next**, never a payment that was made.
- **What is expected and what was paid are shown apart.** Monthly and yearly equivalents are estimates from the
  expected amount.

## Suggestions and duplicates

Suggestions come from the person's own bills and the merchant's name, on the iPhone. They are an offer above the form;
nothing is set up, linked or made repeating until it is tapped.

Four questions are asked before a save, and the person can answer "record anyway":

| Question | Asked when |
|---|---|
| Already Paid? | The period this payment is for already has one |
| Already Set Up? | An active bill or subscription in the same currency has this name |
| Less Than Expected? | The payment is below the bill's expected amount and would finish its period |
| Already Recorded? | The same amount at the same place is recorded within a day, whether typed, read from a receipt or imported |

A repeated tap or a retry is refused outright: an entry's payment (or its bill, when nothing was paid) is stored under
the entry's own id, which can exist only once.

## Data safety

`ObligationRepository` saves a bill, its payment, its terms, its type and the finished inbox entry together. If any part
is refused, nothing is kept. Undo puts back the due date the bill had and removes a bill the same save created; it
leaves a due date alone if something newer moved it.

Schema 14.0.0 adds one table, `BillTerms` (pays automatically, reminders off, start date, trial end, cancelled date).
No existing table changes, and a bill without a row behaves as before. The one-time rule is a new value in an existing
text column. Backups carry an optional `billTerms` section, which an earlier version of the app skips while restoring
every bill. Only a backup that holds a one-time bill is marked payload version 2, because an earlier version can't read
that rule: it says the backup is too new instead of changing the bill. Older backups open as before.

## Known limits

- Partial payments aren't tracked: a smaller payment is asked about and then finishes its period.
- Changing how often a bill repeats applies from its next due date on.

## Code and tests

- `Services/TransactionComposition.swift`: the entry, the choices, validation, wording, suggestions (pure).
- `Services/ObligationRepository.swift`: record, pay, convert, link, unlink, pause, cancel, resume, undo.
- `Services/TransactionComposer.swift`: the full editor's route to the repositories Quick Add uses.
- `Services/NetWorthOverview.swift`: the figures Home and Net Worth share.
- `Features/Obligations/`: the fields both forms use, and the section in Transaction Details.
- Tests: `ObligationRulesTests`, `ObligationIntegrationTests`, `QuickAddObligationTests`, `NetWorthOverviewTests`,
  and `NavigationExperienceUITests` on the simulator.
