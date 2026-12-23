# Add entries with Siri and Shortcuts

Say an entry in your own words and check it in TallySeam. Nothing is recorded by Siri or by a shortcut: the entry opens in
the Tally Voice review, and only Record, or Save to Inbox, saves anything. In the app: Settings > Siri & Shortcuts.

## With Siri

1. Say "Add an entry in TallySeam". "Add an entry to TallySeam", "Tell TallySeam what I spent" and "Tell TallySeam what I
   received" do the same.
2. Siri asks "What did you spend or receive?" Answer in one sentence. If it has no amount, Siri asks "How much was it?" once.
3. TallySeam opens, after the app lock if it is on, with what it understood filled in.

It takes two steps because a Siri phrase can't hold free text. Apple allows only a fixed list of choices in it, and "it's not possible to gather an arbitrary string from the user in the initial utterance"
([Implement App Shortcuts with App Intents](https://developer.apple.com/videos/play/wwdc2022/10170/),
[Apple Developer Forums](https://developer.apple.com/forums/thread/770037)). An app can have at most
[10 App Shortcuts](https://developer.apple.com/forums/thread/763195); `AppShortcutTests` checks the count.

## In the Shortcuts app and on the Action button

| Action | Takes | Use it for |
|---|---|---|
| Add an Entry | One sentence, and an amount if the sentence has none | Dictate Text, a note, the Action button |
| Prepare an Entry | Type (expense, income, refund, family support), amount with currency, name, date | A shortcut that already has the values |

For the Action button: iPhone Settings, Action Button, Shortcut, then Add an Entry. Tally Tap stays the way to capture card
payments by automation ([TALLY_TAP_SETUP.md](TALLY_TAP_SETUP.md)). It takes no income, refund or date; Prepare an Entry does.
The earlier actions (Add Expense, Add Income, Review Today, Open Financial Inbox, Open Daily Allowance) are unchanged.

## What is understood

The same fixed rules as Tally Voice (`VoiceTransactionParser`): amount, currency, merchant or person, category, day, expense or
income, refund, transfer, card payment, family support, payment method, and whether it sounds like a bill or a subscription.

- "Spent 25 dollars at Walmart" / "Paid 120 dollars for electricity" / "Received 2500 dollars salary"
- "Spent 15 dollars on lunch yesterday" / "Sent 500 dollars to my family" / "Paid 20 dollars for a monthly subscription"

Left for you to choose or confirm, never guessed:

- two amounts or a range ("20 or 30 dollars"), a rough one ("about 20"), or no amount;
- a currency that wasn't said (your own is suggested) or that isn't read here;
- money sent to a person, lent or borrowed; a transfer from savings or cash taken out;
- a day after today, and a payment that may be recorded already.

A bill or subscription is only pointed out. Record the payment, then use Convert or Link in Transactions.

## Privacy

- Siri never gets a balance, total or past entry. Its replies are fixed sentences, and a question about your money isn't answered.
- The sentence waits in memory only, for at most five minutes, and is then forgotten. It isn't logged, kept with the record or
  offered to iOS for suggestions.
- The iPhone has to be unlocked for both actions, and the app lock still applies.
- Apple turns speech to Siri into text before TallySeam gets it. Tally Voice recognizes speech only on the iPhone.

## Checked and not checked

`SiriSentenceTests` and `SiriEntryTests` read the sentences and follow them to the review. `SiriEntryUITests` starts after the
hand-over; Siri's own screen isn't in its pictures. Speaking to Siri needs an iPhone: DEV-SC-02 to DEV-SC-04 and DEV-SIR in
[DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md).
