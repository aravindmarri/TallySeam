# Financial reconciliation

A made-up ledger of 31 transactions, February to April 2028, New York time, in USD, JPY and KWD. It covers income, refunds,
card purchases and repayments, transfers, a split, a reimbursement, a loan payment with and without a breakdown, money lent
and borrowed, bills, subscriptions, holdings and goals.

The expected values come from a separate program that uses exact fractions and shares no code with the app. The rows and the
values are in `TallySeam/Tests/LedgerReconciliationTests.swift`, so every build checks them again. "Today" is March 15, 2028.

| Figure | Expected | Actual |
|---|---:|---:|
| February income / spending | 5,016.67 / 1,756.79 | same |
| March income / spending | 5,000.00 / 982.82 | same |
| April spending | 7.00 | same |
| March food / dining / medical / no category | 215.05 / -25.00 / 80.00 / 712.77 | same |
| Year to date income / spending | 10,016.67 / 2,704.61 | same |
| March JPY income / spending | 300,000 / 1,234 | same |
| March KWD spending (refund above spend) | -0.745 | same |
| Cash out / cash in | 2,952.82 / 6,320.00 | same |
| Debt principal / interest | 650.00 / 50.00 | same |
| Moved or lent / other not spending | 1,200.00 / 120.00 | same |
| Loan payment without a breakdown | 662.77 | same |
| Budget basis, February / March | 2,319.56 / 1,632.82 | same |
| Allowance: carry-over / before today / today / later | 180.44 / 935.05 / 662.77 / 35.00 | same |
| Allowance: available / daily / left today | 660.39 / 38.84 / -623.93 | same |
| Projected month | 3,605.31 | same |
| Holdings | 3,089.74 | same |
| Loans / owed to you / borrowed | 24,187.23 / 300.00 / 600.00 | same |
| Assets / liabilities / net worth | 13,589.74 / 25,237.23 / -11,647.49 | same |
| Converted to USD, income / spending | 7,010.00 / 988.67 | same |
| Level payment, 10,000.00 at 6.875% over 24 months | 447.16 | same |
| Its interest / with 50.00 extra (22 payments) | 731.83 / 655.42 | same |
| Avalanche / snowball interest (18 months) | 848.22 / 1,043.87 | same |
| Subscriptions, month / year | 53.69 / 644.35 | same |
| Average cost after a purchase with fees | 112.21 | same |
| Goal saved / needed a month / pace | 250.01 / 187.50 / 83.33 | same |
| Round 0.125 USD / 1.2345 KWD / -0.5 JPY | 0.13 / 1.235 / -1 | same |

**Unexplained differences: none.**

## Rules these figures depend on

- Money is stored as whole minor units (cents, yen, fils). Nothing is stored as a fraction.
- Transfers, card repayments and loan principal are not spending. Budgets and Daily Allowance count a loan payment in full,
  because the money left the account; reports count only its interest and charges.
- A split counts your share. A reimbursement reduces the expense it pays back. One expense is reduced for one reason only.
- Currencies are never added together. Tally Global converts with the rate you entered, and shows the rest separately.
- Net worth uses balances from the latest check-in, plus live holdings, loans and debts. When money moved since the
  check-in, the screen says so.

## Differences found and corrected in 2.2.1

FIN-01 to FIN-05, FIN-07, FIN-09 to FIN-11 and UX-01 in [PRODUCTION_AUDIT.md](PRODUCTION_AUDIT.md). Each has a test. FIN-06
(a new budget limit also applies to earlier months) is shown to the person and stays: see
[KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md).

## Not proven here

What each screen shows is checked by reading and by simulator screenshots, not by comparing every number on every screen.
