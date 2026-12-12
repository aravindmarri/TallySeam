# Tally Tap: capture Apple Pay payments with Shortcuts

**Tap. Capture. Review.** When you pay by tapping a card in Wallet, a personal automation that you set up in Apple's
Shortcuts app can pass the payment's details to TallySeam. TallySeam prepares an unconfirmed draft. You check it,
confirm that the payment went through, and only then is it recorded.

> Status: written for the Momentum Phase 10 code, which has not been compiled or tried on an iPhone yet. Apple's
> trigger and field names below come from Apple's documentation and public guides and can differ between iOS
> versions. Check them on your iPhone.

## What Tally Tap does and doesn't do

- It **does** receive what your own automation passes to the action "Capture Payment to TallySeam": an amount, a
  merchant, a card or pass name and, if you type one, a currency code.
- It **doesn't** read Apple Wallet, Apple Pay, your card history or your bank. It has no network access, no server and
  no account.
- It **never** records a payment by itself. Every capture is a draft until you confirm it went through.
- It **never** asks for or keeps card numbers, security codes, passwords, one-time codes or payment tokens.
- Not every payment can be captured. Apple's automation runs only for payments made by tapping a card in Wallet on
  your iPhone, only for the cards you choose, and it may not run every time. It can also run for a payment that is
  later declined.

## What you need

- An iPhone with iOS 17 or later, with Apple Pay set up in Wallet. Payment automations run only on a real iPhone.
- Apple's Shortcuts app.
- TallySeam, with **Settings > Tally Tap > Capture Payments from Shortcuts** turned on. It is off until you turn it on.

## Set up the automation

1. Open the **Shortcuts** app and go to the **Automation** tab. Start a new personal automation.
2. Choose the trigger for tapping a card in Wallet. Apple calls it **Transaction**; newer versions of iOS may call it
   **Wallet**.
3. Choose the cards to watch. You can also limit it to some merchants or categories.
4. Choose how it runs: right away, or after asking you. Either way TallySeam opens to save the draft.
5. Add the action **Capture Payment to TallySeam**.
6. Fill in the action from the trigger's **Shortcut Input**:
   - **Amount**: the input's amount.
   - **Merchant**: the input's merchant.
   - **Card or Pass**: the card's name, if it is offered.
   - **Currency Code**: leave it empty unless all these payments use one currency (for example `USD`).
7. Keep the automation to this one action. Other actions in the same automation, such as a notification or a message,
   are run by iOS, not TallySeam, and can show or send the payment details.
8. Save the automation. Then open **Settings > Tally Tap > Test Capture** in TallySeam.

TallySeam can't open, create or change automations for you, and it doesn't open the Shortcuts app by a link.

## Try it without paying

**Settings > Tally Tap > Test Capture** runs a made-up payment (Synthetic Coffee, 5.49 USD, today, and a payment
method you pick) through the same checks as a real capture. It shows what your automation would be told and how the
draft would look. Nothing is saved, recorded or counted, and nothing reaches your inbox.

## After you pay

1. The automation runs and TallySeam opens. The action answers with one short sentence (see below).
2. Unlock TallySeam if its lock is on. The capture becomes an unconfirmed draft only now, and the Tally Tap list shows
   **Payment draft captured.**
3. Open the draft. The status starts as **Unknown**, because the automation runs before the payment is final.
4. Check the amount (tips, holds and currency conversion can change it), the currency, the day, the payment method and
   the category. Every field can be changed.
5. Choose an action:
   - **Confirm and Record**: TallySeam asks "Did this payment go through?" and records it only after **It Went
     Through: Record**.
   - **Keep in Inbox**: it stays an unconfirmed draft in the Financial Inbox and isn't counted anywhere.
   - **Open Full Editor**: asks the same question first, then opens the full editor.
   - **Review Possible Match**: if it may already be recorded, compare and decide.
   - **Discard Draft**: removes the draft; nothing was ever recorded.
6. If the payment was declined or cancelled, choose that status and discard the draft.

If TallySeam closes before you unlock it, captures that were waiting are kept in a small protected file on this
iPhone (never read until you unlock, never in iCloud or computer backups) and become drafts the next time you unlock
TallySeam. Files older than 7 days are deleted unused; at most 20 wait at a time. Turning Tally Tap off or using
Delete All Data removes them.

## What your automation is told

The action answers with one of these sentences, which never name the merchant, amount or card:

| Answer | Meaning |
|---|---|
| Open TallySeam to review. | Received; it becomes a draft when TallySeam is unlocked. A repeat of a payment already received gets the same answer. |
| Payment capture needs more information. | No usable amount or merchant, an unsupported currency, or a currency code that disagrees with the amount's symbol. |
| Tally Tap is disabled. | Tally Tap is off in TallySeam's settings. Nothing was captured. |
| Payment capture couldn't be saved. Open TallySeam. | Too many captures were waiting. Unlock TallySeam so they are saved. |

"Payment draft captured." is shown only inside TallySeam, after the draft was saved and read back.

## Card names

Your automation may send the card's name, not which TallySeam payment method it is. Under **Settings > Tally Tap >
Card Names**, link a name (as your automation shows it) to one of your payment methods. Up to 20 names are kept, only on
this iPhone, never a number. Without a link, a name that matches exactly one active payment method is suggested. A
paused or deleted payment method is never used, and nothing is chosen when the match is unclear.

## Default currency

Apple's automation doesn't say the currency for certain. If the amount comes with a symbol that only one currency uses,
that currency is suggested; "$" suggests your default if it is a dollar, otherwise US dollars. With no symbol TallySeam suggests **Settings >
Tally Tap > Default Currency** (or the app's currency). You always confirm the currency before recording. Changing it
reads the same number again with that currency's decimals; nothing is converted or rounded.

## Turning it off

Turn off **Capture Payments from Shortcuts**. The action then captures nothing and answers "Tally Tap is disabled."
Drafts already captured stay in the Financial Inbox. To stop the automation running at all, turn it off or delete it in
the Shortcuts app. **Delete All Data** also removes Tally Tap's settings, card names and any waiting captures.

## Privacy

- Everything stays on this iPhone. No network, server, bank connection or account.
- Only the cleaned amount, currency, merchant, day and any matched payment method and category are kept, as a draft.
  What the automation sent is not kept in full, and nothing about captures is written to diagnostics.
- Drafts are part of your encrypted backups like other unfinished entries and stay unconfirmed when restored. Tally Tap
  settings and card names are not backed up.

## Troubleshooting

| Problem | What to do |
|---|---|
| TallySeam didn't open after I paid | Check the automation in Shortcuts: the trigger, the cards, and how it runs. It may not run for every payment, and only on a real iPhone. |
| The automation ran for a declined payment | Choose Declined in the review and discard the draft. |
| A capture never appeared | Unlock TallySeam: waiting captures become drafts then. One older than 7 days, or beyond the 20 waiting, is not kept. Record the payment by hand. |
| The same payment appears twice | An automation can run more than once. The review shows the other entry as a possible match: discard the extra draft. Two real payments with the same amount are fine. |
| The amount differs from my statement | Tips, holds and currency conversion can change the final amount. Correct it before you confirm. |
| The wrong payment method is suggested | Change it in the review, or fix the name under Card Names. |
| The inbox is full | The Financial Inbox keeps up to 1,000 unfinished entries. Finish or discard some. |
