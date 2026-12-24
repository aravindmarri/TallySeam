# Financial reconciliation

Checked for 2.4.1 on 24 December 2026. Everything below passed in Xcode on the final code ([run 51645976857](https://github.com/aravindmarri/tallyseam/actions/runs/51645976857)). **Unexplained differences: none.**

## 1. The rules, one by one

`TallySeam/Tests/FinancialAcceptanceTests.swift` records one made-up month, March 2027, in the real store and reads it back from eight places: Home,
categories, daily totals, the trend, Tally Global, the family snapshot, cash flow and Money Wrapped. All give the same figures. Widgets and Apple Watch are
compared for the allowance. The expected values were worked out by hand.

| # | Rule | Expected | Actual |
|---|---|---:|---:|
| 1 | A card purchase of 100.00 and its repayment | 100.00 spent once | same |
| 2 | 500.00 moved to savings | 0 spent, 0 received | same |
| 3 | A dinner of 60.00 with 40.00 paid back | 20.00 spent, income unchanged | same |
| 4 | 90.00 split between three, 30.00 paid back by one | 30.00 spent, income unchanged | same |
| 5 | 300.00 put into investments | 0 spent | same |
| 6 | A loan payment of 662.77, of which 562.77 is principal | 100.00 spent; 662.77 in the budget; 19,437.23 still owed | same |
| 7 | A bill of 120.00 not paid yet | Not spent; taken off the allowance | same |
| 8 | No balances recorded | "Not added", never 0 | same |
| 9 | 50.00 EUR, 1,234 JPY and 1.255 KWD | Each on its own | same |
| 10 | Decimals of USD, JPY, KWD | 2, 0, 3 | same |
| 11 | 2,500.00 over 31 days | 80.64 a day, never rounded up | same |
| 12 | Edit, delete, restore, restore twice, import the app's own CSV | Each total moves once; nothing is added twice | same |
| | **The month: spent / received** | **250.00 / 4,000.00** | same |
| | Budget used / allowance on the 15th | 812.77 / 92.19 | same |

### The corrections of 2.4.1 together

`testBillsStatementsAndForeignDigitsInOneMonth`, March 2027, budget 3,000.00, seen on March 15 with 17 days left. Worked out by hand:

| Step | Calculation | Expected | Actual |
|---|---|---:|---:|
| A CSV row of 20270305 with ٢٤٫٥٠, and one of 20270230 | February 30 is refused | 24.50 spent | same |
| A card statement: 60.00 bought, 20.00 returned | 24.50 + 60.00 - 20.00 | 64.50 spent, 0 received | same |
| Rent of 1,000.00 due on the 20th; 90.00 overdue since February 25 | (3,000.00 - 64.50 - 1,000.00) / 17 | 113.85 a day | same |
| The rent is paid with 1,034.00 | (3,000.00 - 64.50 - 1,034.00) / 17 | 111.85 left today, not overspent | same |
| The overdue bill is paid; March 25 is now set aside | (1,901.50 - 90.00 - 90.00) / 17 | 101.26 left today | same |
| The month, on Home, Reports, Global, family, cash flow and Wrapped | 64.50 + 1,034.00 + 90.00 | 1,188.50 | same |
| Widgets and Apple Watch | | 101.26 | same |
| Restored twice where "Cash" already exists | | The same figures, one Cash | same |

## 2. The reference ledger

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

## Rules these figures depend on

- Money is stored as whole minor units (cents, yen, fils). Nothing is stored as a fraction.
- Transfers, card repayments and loan principal are not spending. Budgets and Daily Allowance count a loan payment in full,
  because the money left the account; reports count only its interest and charges.
- A split counts your share. A reimbursement reduces the expense it pays back. One expense is reduced for one reason only.
- Currencies are never added together. Tally Global converts with the rate you entered, and shows the rest separately.
- Net worth uses balances from the latest check-in, plus live holdings, loans and debts. When money moved since the
  check-in, the screen says so.

## Differences found and corrected in 2.4.1

- Paying a bill that was set aside counted against the day as well (RA-24).
- Bills unpaid from earlier months were missing from the forecast (RA-29).
- A return on a card statement was read as a purchase (RA-05).
- A balance in another currency was called settled in Splits (RA-09).
- Repeating an entry after a bill in another currency changed the currency (RA-08).

The rest is in [PRODUCTION_AUDIT.md](PRODUCTION_AUDIT.md).

## Differences found and corrected in 2.2.2

FIN-01 to FIN-05, FIN-07, FIN-09 to FIN-11 and UX-01 in [PRODUCTION_AUDIT_2.2.md](PRODUCTION_AUDIT_2.2.md). Each has a test. FIN-06
(a new budget limit also applies to earlier months) is shown to the person and stays: see
[KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md).

## Not proven here

What each screen shows is checked by reading and by simulator screenshots, not by comparing every number on every screen.
