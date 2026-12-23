# Quick Add 3.0: unified money movement

Quick Add records any money movement from one screen while keeping its surface to three choices: **Expense**,
**Income** and **Transfer**. Everything else (a loan payment, an investment contribution, money lent to a friend) is a
destination or a purpose of one of those three, and is saved by the service that already owns it. There is no second
transaction, loan, investment or debt engine.

Tracking issue: #30.

## Principles

- **One real-world cash event is one transaction.** A loan payment is one transaction with a loan payment row; money
  lent is one transaction with a personal debt; a stock purchase made with brokerage cash is no transaction at all.
- **Amount is the only required field for an ordinary entry.** Merchant, description and notes are optional
  everywhere. A blank description and merchant are titled from the category, the purpose or the type ("Groceries",
  "Loan payment", "Transfer", "Expense"). A merchant is never made up.
- **Nothing is reclassified silently.** Suggestions are shown and editable; existing records are never changed.
- **Money is never converted.** Amounts are integer minor units; a change of currency clears the amount and says so.
- Offline only, no new data stored outside schema 14.0.0 (13.0.0 adds the purpose of a Finish Later draft, 14.0.0 the terms of a bill), no network, no prices fetched.

## 2.2: bills, subscriptions and one sheet

An expense can also be a bill or a subscription, paid now or not yet, and the full editor opens inside Quick Add's own
sheet with the same entry. [TRANSACTIONS.md](TRANSACTIONS.md) has the rules.

## Screen order

1. Expense / Income / Transfer.
2. Amount, with the currency symbol (native decimal keypad). A small read-only code appears when the symbol alone is
   ambiguous or the entry isn't in the preferred currency.
3. For an expense: Regular, Bill, Subscription, Loan Payment, Card Payment or Money Lent. Regular is already chosen.
4. Merchant or the context's counterparty ("Received from", "Person"), with the suggestion and the bill it belongs to
   under it. After the accounts for transfers, and hidden between the person's own accounts.
5. Category (expense, income) or destination (transfer), and the source account ("Paid with", "Received into", "From",
   "Pay from").
6. `+ Description` and `+ Note`. Description is the transaction's title; Note is its notes. No new columns.
7. "What was it for?" (collapsed), the loan breakdown or person's record when needed, inline guidance and a short
   impact preview.
8. Save. When Save is disabled its label says what is missing ("Enter an Amount", "Choose Where It Went",
   "Check the Breakdown").

## Labels

| Activity | Counterparty | Category | Source | Destination | Detail |
|---|---|---|---|---|---|
| Expense | Merchant | Category | Paid with | | |
| Income | Received from | Income category | Received into | | |
| Transfer | | | From | To | Purpose |
| Loan payment | | | Pay from | Loan | Payment breakdown |
| Investment contribution | | | From account | Investment account | Purpose |
| Personal repayment | Person | | Paid from / Received into | | Related debt or receivable |

## Currency

- New entries use the preferred currency from Settings. Quick Add has no currency picker; the full editor keeps one.
- Repeated transactions, Financial Inbox drafts and imported drafts keep their own currency.
- Choosing a loan or personal debt in another currency moves the entry to that currency, clears the amount and says
  so. Choosing something else puts the previous currency back, again clearing the amount.
- International transfers continue in the Tally Global transfer form, which keeps the amount sent and the amount
  received, each in its own currency, with any fee.
- Changing the preferred currency changes no stored record.

## Transfer destinations

Built from the person's own records only. Inactive accounts, closed loans, settled debts and the source account are
never offered. Apple Pay is a payment channel, not a destination.

| Group | Destinations | Suggested purpose | Saved as |
|---|---|---|---|
| My accounts | checking, savings, cash, other | Transfer between my accounts (cash withdrawal or deposit for cash; investment withdrawal from an investment account) | transfer |
| Credit cards | each active card | Credit card repayment | transfer + purpose |
| Loans & Debts | open loans; money borrowed from a person | Loan payment; repayment of money borrowed | loan payment (`LiabilityRepository.recordPayment`); expense + debt entry |
| Investments | investment accounts; "Buy or sell an investment" | Investment contribution | transfer + purpose; holding update |
| Other | money lent, international transfer, payment to someone else | Money lent; International transfer; Payment to someone else | expense + new or existing debt; Tally Global form; expense + chosen purpose |

A card that is tracked as a credit-card loan appears once, as the card. A payment to someone else is recorded as money
out with the purpose the person picks (gift, family support, split settlement, expense to be reimbursed); it is never
saved as an internal transfer.

## Loan payments

Choosing a loan records the payment with `LiabilityRepository.recordPayment`: one transaction, one loan payment row and
one purpose row, in one save. Regular or extra payment; principal, interest, fees, escrow, insurance and other charges
that must add up to the payment exactly; or "I'll add the breakdown later", which records the cash without touching
principal. The description and note typed in Quick Add are kept. Undo uses `LiabilityRepository.undo`, which also puts
the loan's next payment date and bill back.

## Investments

- **Contribution** (account to investment account) and **withdrawal** (investment account to account) are transfers
  with an investment purpose: never spending or income, and holdings don't change.
- **Buy or sell** opens a short form: holding (existing or new for a purchase), ticker, shares, price per share as
  typed, fees, currency and date. `InvestmentRepository.recordTrade` updates shares and the average cost (a purchase's
  fees are part of its cost; a sale leaves the average cost unchanged; selling every share removes the holding). No
  transaction is created, so a purchase made with money already moved into the brokerage is never a second outflow.
- **Dividends, investment income and investment fees** are income or expenses with that purpose.

### Investment limits (documented, not changed)

- Brokerage cash is not modelled: TallySeam doesn't know how much uninvested cash an investment account holds, so a
  trade can't be checked against it.
- Holdings are not linked to an investment account, and individual trades are not kept as history: a holding stores
  its current shares, average cost and the last price typed. Realised gains are not calculated.
- A purchase paid directly from a bank account should be recorded as a contribution first, then the purchase.

## People

"What was it for?" offers gift, family support, expense reimbursement, split settlement, money borrowed, money lent,
repayment received and repayment of money borrowed. Money lent or borrowed creates a personal debt linked to the
transaction (or adds to an existing one for that person); a repayment must name the existing record and can't be more
than is still owed; a reimbursement can link the expense it pays back. Nothing is created twice. A payment channel
(Zelle, Venmo, PayPal) never decides the purpose. The person's name is saved as the purpose's counterparty, never as a
merchant.

## Saving, undo and failures

- Ordinary entries save through `TransactionRepository` exactly as before.
- Anything with a purpose, loan or debt saves through `MoneyMovementRepository` → `LiabilityRepository.recordMovement`:
  the transaction and its rows are written in one save; if any part is refused, nothing is kept and the form stays.
- Undo removes exactly what the save created (including a personal debt that same save started) and is refused once
  a statement line is matched to the transaction.
- While finishing a Financial Inbox entry, Quick Add offers the same destinations and purposes as a new entry. A loan
  payment or purpose kept with Finish Later is recorded with the transaction, and the draft is removed in that same
  save. A draft with nothing beside it is finished by the inbox as before. A captured payment that still needs
  confirming is never finished this way.

## Consistency across capture paths

`TransactionDraft.makeRecord` no longer refuses a blank description and merchant; `TransactionRepository.fallbackTitle`
supplies the title through `MovementTitle`: what the entry was for ("Lent to Sam", "Car loan payment", "Card payment"), then
the category's name, then the type. Clearing the title of an entry that has a purpose names it the same way. Every path that saves a draft (Quick Add, the full editor, Financial Inbox, receipts,
Screenshot Intelligence, Tally Voice, Tally Tap, Daily Tally, Catch-Up, Tally Global) uses the same rule. The full
editor shows the same validation inline before Save.

One deliberate difference: a screenshot or voice capture review still asks for a name before it records,
because there a blank name means the reading found none, not that the person chose to leave it out.

## Code

- `Services/MoneyMovement.swift`: pure rules (destinations, purposes, labels, titles, inline guidance, impact preview,
  breakdown text, investment trade maths).
- `Services/MoneyMovementRepository.swift`: plans, receipts and the saver Quick Add uses.
- `Services/LiabilityRepository.swift`: `recordMovement` / `undoMovement`; nested saves join the outer save.
- `Services/InvestmentRepository.swift`: `recordTrade`.
- `Features/QuickCapture/`: model and screen. `Features/Investments/InvestmentTradeView.swift`: the trade form.
- Tests: `MoneyMovementTests` (pure) and `QuickAddMovementIntegrationTests` (in-memory store).

## Simulator screenshots

`TallySeamUITests/QuickAddShowcaseUITests.swift` opens Quick Add on the synthetic demo data and captures the expense,
income and transfer screens in light and dark mode. It runs only when `screenshots.yml` is started by hand and saves
nothing. The demo data has no loans or investment accounts, so those destinations are not captured.
