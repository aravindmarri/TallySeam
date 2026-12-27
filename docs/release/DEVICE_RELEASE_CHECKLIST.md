# Device checklist for 2.4.1

For your own iPhone and Apple Watch, with the TestFlight build of 2.4.1. About an hour, plus one statement reminder that comes later. **Nothing here
has been reported yet.** The full list is [DEVICE_ACCEPTANCE_TESTS.md](../DEVICE_ACCEPTANCE_TESTS.md).

**Before you start**

1. In the TallySeam you have now: Settings > Backup & Data > Export Encrypted Backup. Save the file to iCloud Drive or your computer, and keep the password.
2. Write down four figures: Income, Expenses and Net Worth on Home, and the number of transactions this month.
3. "Another iPhone" below means one without your records, or a spare one. **Never delete TallySeam or its data on the iPhone that holds your real records.**

Tick PASS or FAIL. "Blocks release" means: don't publish until it is corrected.

| # | Test | Where | What to do | What must happen | PASS | FAIL | Blocks release |
|---|---|---|---|---|:-:|:-:|---|
| 1 | Update over the version you have | TestFlight > TallySeam > Update | Update, then open TallySeam. Don't delete it first | It opens without Getting Started and asks for nothing twice | ☐ | ☐ | Yes |
| 2 | Your records are the same | Home; Transactions; Settings > Recurring Bills; Settings > Loans & Debts | Compare with the figures you wrote down | All four are the same. Bills and loans are all there | ☐ | ☐ | Yes |
| 3 | Restore a backup | Another iPhone: Settings > Backup & Data > Import Backup | Choose the file, type the password, Import. Then import the same file again | The same figures as in 2. The second time adds nothing. One Cash in Payment Methods | ☐ | ☐ | Yes |
| 4 | Face ID and the background | Settings > Security > turn on the app lock | Leave TallySeam and return ten times quickly. Look at it in the app switcher. Fail Face ID once, then use the passcode | No amount can be seen in the switcher or before Face ID. The passcode opens it | ☐ | ☐ | Yes |
| 5 | A real notification | Settings > Smart Check-Ins | Turn on the daily reminder, allow notifications, pick a time three minutes from now, lock the iPhone. Tap the notification | It arrives once, without an amount. The tap opens your daily review, after Face ID | ☐ | ☐ | Yes |
| 6 | Share from Photos | Photos > a made-up receipt picture > Share > TallySeam | If TallySeam is missing: More > turn it on. Then open TallySeam | The picture waits under "Shared with TallySeam" and opens as a receipt to review. Nothing is recorded by itself | ☐ | ☐ | Yes |
| 7 | A statement with a return | Import > Choose Files | Import a made-up card statement (or CSV) with a purchase of 60.00 and a return of -20.00. Save & Find Matches, add both lines | The return says money back. Expenses go up by 40.00, income doesn't change | ☐ | ☐ | Yes |
| 8 | Your own family snapshot | Settings > Family Sharing > Share a Family Snapshot | Copy the passphrase, Create the Sealed File, Share the File > Save to Files. Then Open a Snapshot, choose the file, paste the passphrase | Your month opens, read-only, with the same totals as Home | ☐ | ☐ | Yes |
| 9 | Apple Intelligence | iPhone Settings > Apple Intelligence on; TallySeam > Settings > Smart Suggestions | Turn it on, open a statement line. Then turn it off, or try an iPhone without it | On: a suggestion you can accept or ignore, and no amount changes. Off: the usual suggestions, and Settings says why it isn't available | ☐ | ☐ | Only if an amount changes |
| 10 | Widgets | Home Screen: hold > Edit > Add Widget > TallySeam | Add a small and a medium Daily Allowance and the Lock Screen one. Then Settings > Widgets > Show Amounts | No amounts before that choice; the same figure as on Home after it. A tap opens Daily Allowance | ☐ | ☐ | Only if a hidden amount shows |
| 11 | Apple Watch | Watch app on the iPhone > install TallySeam; TallySeam > Settings > Apple Watch | On the watch note 12.50 "Lunch" and Send to iPhone. Then once more with the iPhone in Airplane Mode, and turn that off again | Each waits in the Financial Inbox once. The watch says "In your Financial Inbox" after you open TallySeam on the iPhone. Every word on the watch can be scrolled into view | ☐ | ☐ | Yes, if one is lost or doubled |
| 12 | VoiceOver | iPhone Settings > Accessibility > VoiceOver | Swipe through Home, Quick Add and a transaction. Hide income with the eye and listen again | Every button has a name, amounts are read whole, and a hidden one is read as "hidden" | ☐ | ☐ | Yes, if a hidden amount is read or an entry can't be saved |
| 13 | Offline | Airplane Mode on, Wi-Fi off | Quick Add an expense of 5.00, scan a receipt with the camera, close TallySeam and open it | Both are there, once each. Nothing asks for a connection | ☐ | ☐ | Yes |
| 14 | Daily Allowance after a reserved bill | Settings > Budgets > Daily Allowance; Settings > Recurring Bills | With a budget: add a made-up bill due this week, note "Left today", then pay it with the same amount | "Left today" stays the same, there is no overspent warning, and the month's spending goes up by the bill once | ☐ | ☐ | Yes |
| 15 | Getting Started and your profile | Another iPhone, first launch; then Settings > Personal Profile | Skip once and look at Settings. Then Settings > Getting Started: name, goals, budget. Include My Name When Sharing on | Skipping leaves nothing behind and shows your region's currency. The name is greeted on Home, and is on a shared card only while the switch is on | ☐ | ☐ | Only if records change |

Afterwards delete the made-up entries. Send the numbers that failed, with what you saw; no screenshots with real amounts.

## If you have more time

- An iPhone with iOS 17: rows 1, 3 and 13. The app supports iOS 17, but no Mac here had a simulator older than 26.2.
- Largest text: iPhone Settings > Accessibility > Display & Text Size > Larger Text, then Home, Quick Add and Net Worth.
- Delete All Data, on an iPhone with made-up data only.
- A statement reminder and the next statement for the same account (DEV-STM-10 to DEV-STM-13).

## What a simulator showed

See [FEATURE_TEST_MATRIX.md](FEATURE_TEST_MATRIX.md). A simulator proves nothing about Face ID, the camera, real notifications, speech, a real watch, speed or battery.
