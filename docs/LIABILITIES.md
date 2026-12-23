# Tally Liabilities and transaction purposes

Loans & Debts, money lent and borrowed, reimbursements and the purpose of a transaction. This page is the financial
design: what is stored, how totals are worked out, and what the app refuses to guess.

Everything is on the device. Nothing here contacts a bank, a lender, a market or any server, and no amount is ever
produced by a language model.

## Principles

1. **One cash event is one transaction.** A $662.77 loan payment is one `MoneyTransaction` of $662.77. What it was for
   (its purpose) and how it divides (principal, interest, fees…) are rows linked to it. There is never one transaction
   per part, so a payment can't be counted twice by the bank account, the loan, a bill and a statement.
2. **Effects are derived, not stored.** How much of a transaction is spending, how much reduced a debt and what a loan's
   balance is are calculated from the linked rows each time. No running total is stored that could drift.
3. **Nothing is guessed.** A balance is what the person reported plus what they confirmed. A breakdown is what they
   typed from their statement. A rate is the one they entered. Estimates exist, are labelled as estimates, and never
   replace a confirmed figure.
4. **Nothing is reclassified without the person.** The update adds empty tables. No existing transaction gets a
   purpose, a loan or a link until the person opens it and saves one. The assistant only asks and suggests.
5. **A transaction is never edited by a link.** Linking keeps its id, amount, date, receipt, bill, split and statement
   match. Removing the link, the purpose, the loan or the personal debt puts its totals back exactly.

## What is stored (schema 12.0.0)

Seven new tables. `MoneyTransaction` and every other existing model are unchanged, so the step from 11.0.0 is a
lightweight migration that only adds tables.

| Model | What it is |
|---|---|
| `TransactionClassification` | The person's confirmed purpose for one transaction (at most one per transaction), with an optional counterparty, the channel named in the description, and a link to a loan, a personal debt or the expense a reimbursement pays back. |
| `LoanAccount` | A loan: type, lender, currency, optional original amount, interest type and rate, payment, frequency, next date, term, status, promotional rate, a label for the car or property, optional card and bill links. No balance is stored on it. |
| `LoanBalanceEvent` | A dated change to what is owed: a balance reported from a statement, a disbursement, capitalized interest, forgiveness the lender confirmed, a charge added, or another reduction. |
| `LoanRateChange` | A rate from a date, for variable loans. |
| `LoanPayment` | Links one transaction to one loan, with the optional breakdown: principal, interest, fees, escrow, insurance, other. |
| `PersonalDebt` | Money lent to a person (owed to you) or borrowed from a person (you owe), with a typed name. |
| `PersonalDebtEntry` | A repayment, interest, an increase or a forgiven part of a personal debt, optionally linked to the transaction that moved the money. |

Rates are whole thousandths of a percent (6.875% is 6,875). Money is `Int64` minor units as everywhere else.

Limits: 200 loans, 50,000 loan payments, 20,000 balance rows, 5,000 rate changes, 500 personal debts, 20,000 entries,
200,000 purposes.

Integrity is kept by `LiabilityRepository`, which is the only writer:

- Every write is one save. On any error the context is rolled back, so nothing half-written is left.
- A transaction has at most one purpose, at most one loan payment and at most one personal debt entry.
- A loan payment, its transaction and its loan are in one currency. A card's debt is tracked by at most one loan.
- A loan always has at least one reported balance.
- Deleting a transaction removes its purpose and links in the same save. Deleting a loan or a personal debt removes its
  rows and the purposes that pointed at it, and keeps the transactions. Deleting a bill releases the loan that used it.
- Editing a transaction keeps the links true: a changed amount clears a loan payment's breakdown (the parts no longer
  add up) and asks for it again; a transaction that now moves the other way or in another currency loses its link.
- `integrityIssues()` lists every broken link and is asserted empty in the tests after each flow.

## Purposes

A purpose says what the money was for. The channel (Zelle, Venmo, PayPal, a wire…) is recorded as a separate fact and
never decides the purpose. Notes are never read.

Each purpose has one of three treatments:

| Treatment | Purposes | Effect on totals |
|---|---|---|
| Counted | expense, income, payment for work, external payment, dividend, investment income, investment fee, loan interest, loan fees, interest received, expense to be reimbursed, gift received, gift given, family support, international transfer | Counts by the transaction's type, as before. |
| Not counted | transfer between own accounts, cash withdrawal, cash deposit, savings contribution, investment contribution, withdrawal, purchase and sale, credit card repayment, principal-only repayment, loan disbursement, paid from escrow, money lent, money borrowed, repayment received, borrowed money repaid, reimbursement, refund | Left out of spending and income. |
| By breakdown | loan payment | Only interest, fees, escrow, insurance and other charges count as spending. |

A purpose is refused when it doesn't fit the way the money moved (an expense can't be "money borrowed"). A purpose that
stops fitting after the transaction is edited is ignored and then removed.

### The assistant

`ClassificationAdvisor` builds one question for a transaction ("What was this money for?") with options. It is pure
and deterministic. An option is put first only when a stored fact supports it: the name or regular payment of a loan,
a person the user lent to or borrowed from and the amount still owed, an expense waiting to be paid back, or the type
of the account a transfer went to. Money through a person-to-person service is flagged as ambiguous and asked about.
Nothing is applied until the person picks an option and saves. The Financial Inbox lists recent transactions with a
fact-backed suggestion under "Check the Purpose"; this covers imported, scanned, spoken and tapped transactions,
because they are ordinary transactions once saved.

## Two ways of counting

`LedgerReporting.reportingRecords(records, ledger:, mode:)` returns the records as they should be totalled. It runs
after `SplitMath.personalRecords` and returns at most one record per transaction.

- **Spending (reports, insights, Wrapped, Tally Global, family snapshots).** Not-counted purposes are left out. A loan
  payment with a confirmed breakdown counts only its interest, fees, escrow, insurance and other charges. A loan payment
  without a breakdown counts as it was recorded, because nothing may be invented. An expense with linked reimbursements
  counts what is left.
- **Cash plan (budgets, Daily Allowance, savings forecasts, widgets).** The same, except that a loan payment and money
  paid back to a person count in full. The money has left the plan even though part of it reduced a debt, so paying a
  loan never makes the allowance or a budget grow, and it is never deducted twice.

Reports show the difference in "Where the Money Went": total cash out, spending, debt principal repaid, money invested,
saved or lent, and the rest.

## Loan balance

The principal owed on a day is:

> the latest balance reported on or before that day, minus the confirmed principal of payments dated after that
> report's day, plus later disbursements, capitalized interest and charges, minus later forgiveness and reductions.

- A payment dated on or before the report's day is already inside the reported balance and is not taken off again.
- A payment without a breakdown never lowers the balance. It is shown as waiting for one.
- A payment's kind (regular, extra and so on) can be changed where its breakdown is entered. It is a label: it never moves
  the loan's next due date or the balance.
- The balance stops at zero; confirmed principal beyond it is shown as an overpayment to check.
- Adding a loan that already exists writes the loan and its first reported balance only. No income, deposit or
  transaction is created.
- A loan disbursement received as a transaction can be marked so it isn't income. That mark does not change the
  balance; the balance comes from balance rows.

## Payments

- **Record Loan Payment** writes the transaction, the payment row and the purpose in one save, moves the loan's next
  payment date and its bill on once for a regular payment, and can be undone exactly. Undo also releases anything
  linked to the transaction since (a split or a subscription), the same way deleting it does.
- **Payment dates.** A regular payment moves the next payment date on one period by the calendar. A bill that was
  due on the loan's payment day moves to the loan's next payment date, so a quarterly loan (whose reminder repeats
  every 91 days) and its reminder never drift apart. A bill on another day keeps its own schedule.
- The parts must add up to the payment exactly, with checked integer arithmetic. $662.77 = $562.77 principal +
  $100.00 interest + $0.00 fees is accepted; one cent off is refused.
- **Associate with Loan** links a transaction that is already recorded. It shows the reporting change before saving
  and creates no second transaction. Refunds, income, another currency, a split expense and a transaction that is
  already linked are refused.
- **Escrow.** Escrow and insurance paid with a mortgage payment count as spending when paid. When the lender later pays
  a tax or insurance bill from escrow, that bill is marked "Paid from escrow" and is not counted again. A property or
  vehicle value is never invented; the loan only carries a label.

## Estimates

`LoanAmortization`, `ExtraPaymentSimulator` and `RepaymentPlanner` are pure and never read or write a record.

- Interest for one period is balance × yearly rate ÷ periods per year, rounded half away from zero to the smallest
  unit. A payment pays interest first, then principal. The longest schedule is 60 years.
- Schedule dates are counted from the first payment date, so the day of the month is kept where the month has it
  (Jan 30, Feb 28, Mar 30), never drifting step by step.
- A schedule is refused, with the reason shown, when the payment doesn't cover one period's interest, when the rate is
  unknown, for revolving debt (cards, lines of credit), while payments are paused, and when no balance is reported.
  The loan is then tracked by hand.
- A variable rate is assumed to stay at its latest value; a promotional rate applies until its end date. Daily-accrual
  loans are estimated with the same periodic rule and say so.
- The simulator compares a one-time extra, an extra with every payment, a different payment, date or rate with the
  current estimate. It states that a lender may apply extra money differently.
- The planner compares snowball, avalanche, a custom order and manual amounts per currency. It is a projection, never
  starts a payment, and leaves out loans it can't estimate.
- Forgiveness is recorded only as an amount the lender confirmed. Eligibility is never calculated.

## Net worth

`NetWorthStatement` adds to the existing figure: loans and money borrowed as liabilities, money lent as an asset.

- Credit card debt reported in the monthly check-in is the card debt. A loan of type "credit card debt" is added only
  when the check-in reports none, so cards are never counted twice.
- Loans and debts in another currency are not added; the card says so.
- The card warns when a balance is over 60 days old, when payments have no breakdown and when a loan has no balance.
- The monthly check-in history keeps showing what was reported at each check-in.

## Reminders and privacy

- A loan's reminder is a recurring bill (`LoanAccount.billId`), so it uses the existing bill reminders, their limits
  and their Lock Screen rule: no name or amount unless the person turned that on.
- Balance check-ins, a promotional rate ending and a variable-rate review are shown inside the app under Tally
  Insights, not as notifications.
- A payment date passing is described as a date that passed. It is never called a missed payment.
- Widgets, the Apple Watch app, App Shortcuts and Siri expose no loan, lender or debt data.
- Counterparty names are typed. Contacts is never read.
- No new dependency, permission, network call or required-reason API.

## Backups

The backup payload gains one optional section, `liabilities`. The payload version stays 1: a build without the section
skips it and loses only these rows.

- **Validation runs before anything is written**, with the rest of the backup. The section is refused whole (and the
  restore imports nothing) for a duplicate id, a count over a limit, an amount, rate or date out of range, a link to a
  row that isn't in the backup, a breakdown that doesn't add up to its transaction, mixed currencies, two rows claiming
  one transaction, a purpose that doesn't fit its transaction's direction, a loan without a reported balance, or more
  repaid than was lent.
- **Restore only adds.** A loan or personal debt is added when its id is new. Balance rows, rate changes, payments and
  entries are added only for loans and debts added by the same restore. A purpose or a link to a transaction is added
  only for a transaction added by the same restore, so a backup can never change how a transaction already on the
  device is counted. Everything left out is counted and shown in the restore summary.
- A purpose this build doesn't know (from a newer build) is read as "not classified" and skipped.
- Backups from every earlier version restore as before. Delete All Data removes all seven tables.

## Check Records

Settings > Loans & Debts > More > Check Records compares the loan and debt records with each other and with the transactions
they name (`Services/LoanRecordCheck.swift`). Nine areas: missing loans, missing transactions, payments linked twice, payment
breakdowns, purposes, currencies, reported balances, money lent and borrowed, and debts tracked twice.

- It only reads. What to do about a finding is the person's choice, on that record's own screen.
- A finding is either something to correct (records that contradict each other) or something worth a look (such as two loans
  that may be the same one). It names records and never states an amount.
- It runs off the main thread, and once more when the person comes back from a record.
- It can't know what the lender says. A balance is compared only with other records in TallySeam.

## Known limits

- Statement lines and inbox drafts are not matched to loans before they are saved. Suggestions start once the
  transaction exists.
- Investment purposes change how a transaction is counted; they do not create or change holdings. A purchase or sale
  recorded from Quick Add changes the holding only (see [QUICK_ADD.md](QUICK_ADD.md)).
- Loan payments, money lent or borrowed, repayments and other purposes can also be recorded directly from Quick Add,
  through the same repository functions, in one save (see [QUICK_ADD.md](QUICK_ADD.md)).
- Money lent and investment or savings contributions are not counted in the cash plan, like other transfers between
  things the person owns.
- A daily-accrual schedule is an approximation and says so.
- Only payment reminders are notifications.
- With its payment reminder on, a loan keeps its day (the 29th, 30th or 31st) after February, because the reminder's bill
  stores it. Without a reminder only the next payment date is stored, so it moves to the 28th and stays there. Schedules and
  projections count from that date. Keeping the day there too needs a stored payment day, which is a schema change.
- Not yet checked on a physical iPhone. See [DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md), section 22.
