# Performance report: 2.4

Measured by the app's own tests in Xcode 26.6 on a GitHub Mac, iPhone 17 Pro simulator with iOS 26.5, commit `d5d4808` (same files as
`v2.4`), [run 51501668105](https://github.com/aravindmarri/tallyseam/actions/runs/51501668105). Made-up data. These are times of the
work behind the screens, one run each. **A simulator is not an iPhone: an older one will be slower.** These are the times of 2.4. 2.4.1 is below.

Seconds:

| Work | 100 | 1,000 | 10,000 | 50,000 transactions |
|---|---:|---:|---:|---:|
| Home, first time | 0.009 | 0.078 | 0.774 | 4.24 |
| Home, again after a save | 0.005 | 0.077 | 0.932 | 4.42 |
| Reports, one month | | 0.005 | 0.078 | 0.345 |
| Reports, ten years | | 0.020 | 0.115 | 0.557 |
| Search, many results | | 0.019 | 0.133 | 0.767 |
| Forecast | | 0.008 | 0.053 | 0.286 |
| Daily Allowance | | 0.002 | 0.025 | 0.129 |
| Insights | | 0.019 | 0.228 | 0.960 |
| Money Wrapped | | 0.018 | 0.165 | 0.741 |
| Tally Global | | 0.053 | 0.600 | 0.525 |
| Loans and debts, load | | 0.050 | 0.423 | 2.06 |
| Backup: collect / encrypt | 0.015 / 0.162 | 0.094 / 0.188 | 0.778 / 0.370 | |
| Restore: decrypt / save | 0.167 / 0.046 | 0.175 / 0.358 | 0.294 / 3.29 | |
| Backup file | 0.045 MB | 0.41 MB | 4.1 MB | |

| Statement, in 2.4 | Read | Save | Show the result |
|---|---:|---:|---:|
| 100 lines, 1,000 transactions | 0.08 | 0.19 | 0.25 |
| 100 lines, 10,000 transactions | 0.08 | 1.22 | 1.20 |
| 300 lines, 10,000 transactions | 0.13 | 3.44 | 3.53 |
| 300 lines, 50,000 transactions | 0.11 | 13.8 | 17.4 |

Memory during a backup stayed between 170 and 184 MB. Quick Add opened in 0.13 seconds with 5,000 transactions and 30 loans.

## Shorter in 2.4.1

Saving and matching a statement does less: merchant names are prepared once, reasons are written only for the matches that are offered, and confirmed
lines no longer make TallySeam read every transaction. A comparison of the old and new matcher over 36 made-up statements in three time zones gave the
same matches, scores and words. On Linux with stand-ins, save and show together:

| Statement | Before | After |
|---|---:|---:|
| 100 lines, 10,000 transactions | 1.3 | 0.8 to 1.1 |
| 300 lines, 10,000 transactions | 3.4 | 2.2 to 3.2 |
| 300 lines, 50,000 transactions | 23.2 | 12.6 to 13.1 |

In Xcode on the simulator ([run 51518549959](https://github.com/aravindmarri/tallyseam/actions/runs/51518549959)):

| Statement, in 2.4.1 | Read | Save | Show the result |
|---|---:|---:|---:|
| 100 lines, 1,000 transactions | 0.06 | 0.09 | 0.09 |
| 100 lines, 10,000 transactions | 0.05 | 0.45 | 0.47 |
| 300 lines, 10,000 transactions | 0.08 | 1.19 | 1.35 |
| 300 lines, 50,000 transactions | 0.09 | 5.90 | 5.95 |

That Mac was also faster: Money Wrapped, which didn't change, took 0.43 seconds with 50,000 transactions instead of 0.74. So the correction
explains only a part of the difference. An iPhone was not measured.

## What it means (2.4)

- **Up to about 1,000 transactions** everything measured takes a quarter of a second or less, except restoring a backup.
- **At 10,000** (about ten years at three a day) Home needs nearly a second after a save. Saving and matching a 300-line statement stopped
  the screen for about 7 seconds (2.5 in 2.4.1, on the faster Mac). That is too long without a sign of progress (RA-25).
- **At 50,000** Home needs over 4 seconds and that statement took about 31 (12 in 2.4.1, on the faster Mac). iOS may close an app that doesn't answer for that long.
- Each step of an import is saved whole or not at all, so closing the app in between leaves no half statement.

## Not measured

Cold and warm launch, scrolling, animation, charts being drawn, processor use, battery, hundreds of receipt pictures, and any iPhone or
Apple Watch. Instruments was not available.
