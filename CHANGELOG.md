# Changelog

All notable changes to TallySeam are documented in this file.

The format is based on [Keep a Changelog 1.1.0](https://keepachangelog.com/en/1.1.0/),
and this project follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Releases up to 1.5 were tagged with two-part numbers, so 1.5 means 1.5.0.

Each version below is built from the git history between release tags. Only changes that users
of the app, or contributors, would notice are listed.

## [Unreleased]

Open-source project files, repository security, security hardening of the app, App Store
readiness, the fixes from the production validation (version 1.6),
Momentum (Phases 1–20, version 2.0), the fixes from the 2.0 simulator UI audit, loans and debts,
Quick Add 3.0 (version 2.1), the fixes from the 2.1 review, and navigation with bills and
subscriptions in one place (version 2.2), the corrections from the 2.2 release audit (version 2.2.2), version 2.3:
a calmer look with hidden amounts and achievement cards, Smart Check-Ins, Home by month or year, widgets and
Control Center buttons, an Apple Watch app, sharing files to TallySeam, and entries prepared with Siri and Shortcuts, and version 2.4: a personal
Getting Started, reminders for the next statement, your name on what you share, and one design for every screen. Version 2.4.1 has the corrections
from the 2.4 release audit. Version 2.5 has the new widgets with privacy levels, and records every row of a list screenshot together.
Version 2.6 is made for iPhone Duo.

### Added

- Version 2.6: TallySeam fills both displays of iPhone Duo. On the open phone, Home and Reports show their cards in two columns, a
  transaction opens beside the list, and lists and forms keep a width that is easy to read. Cards stay clear of the fold while the
  phone is half open.
- Version 2.5, widgets: four privacy levels in Settings > Widgets, each with an example. Maximum Privacy only offers quick actions, Private
  Progress shows rings and reviews, Spending Status says how you're doing without an amount, and Show Amounts shows what is left. With the app
  lock on, widgets no longer say "Locked": they offer quick actions, and you can choose progress or status for that time. Amounts are never
  shown with the lock on.
- Version 2.5: new widgets: Quick Actions, Today, Upcoming and Financial Inbox, a large Daily Allowance with your budget, a medium Tally Rings, and a
  Quick Action for the Lock Screen. A single widget can be made more private with Edit Widget.
- Version 2.5: Apple Watch has its own privacy level, and new complications: Quick Expense, Quick Income and Today.
- Version 2.5: a screenshot of a list of transactions, as card and bank apps show it: check all rows on one screen, add descriptions and
  categories, and record the ones you choose together. Each row gets its own date, names on two lines are read in full, and
  rows that may already be recorded stay off.
- Version 2.4: Getting Started sets up only what you choose, from a one-minute setup to everything: your name, goals, cards and
  cash, a monthly budget with its daily allowance, Apple Intelligence, reminders, privacy and appearance. Every question can
  be skipped, nothing is saved before the last page, and it can be opened again in Settings.
- Version 2.4: Personal Profile, with an optional name or nickname. TallySeam greets you with it, and can put it on family
  snapshots, achievements and monthly or yearly cards. You see each one before it goes and can leave the name out.
- Version 2.4: Statement Reminders. After an import, TallySeam offers a reminder for when that account's next statement may be
  ready, and gets better at the date after a few statements. It isn't connected to your bank.
- Version 2.4: Home puts first what you want help with, and lists what isn't set up yet until you hide it.
- Version 2.4, Family Sharing: Preview shows everything the other person will see.
- Version 2.4: DESIGN_SYSTEM.md, the rules for the app's look, with one set of distances, corners, text styles, buttons and
  messages that all screens use. Debug builds show every component in Developer Diagnostics > Components, and
  `tools/check_sources.py` refuses buttons, corners and distances of a screen's own.
- Version 2.3:
  - Hide income or net worth with the eye beside them, or in Settings > Privacy Options. The two are separate and
    remembered on this iPhone. Hiding income also hides the net cash flow, the percentage spent and the income in the
    chart, because the income could be worked out from them. VoiceOver says "hidden". It covers amounts on screen; it
    is not a lock, and records, reports and backups are unchanged. A third option hides both whenever you leave the app.
  - Share Achievement: a picture of an earned achievement or a streak milestone in three sizes, with a preview, sent
    with the iPhone's own share sheet and only when you ask. It never includes amounts or anything you recorded.
  - Getting Started: give your debit and credit cards their own names and add as many as you use. A name is optional,
    and opening the guide again never adds a card twice.
  - Family Sharing: Copy Passphrase, which can be pasted on this iPhone for one minute.
  - Smart Check-Ins: when you open TallySeam and something is waiting, one short question with the right screen behind it.
    At most one a day, none in quiet hours, and none about something you've dismissed. Settings > Smart Check-Ins has
    the choices, and each kind can be turned off.
  - Smart Timing for the daily reminder: TallySeam can suggest a time that suits you, and follow it as your routine
    changes. It is a choice, never on by itself. A time you pick is never moved. The times stay on this iPhone and can
    be reset.
  - The daily reminder can have another time on weekends, quiet hours, and a frequency: Adaptive, Daily, Selected Days or
    In-App Only. It says when a monthly or weekly review is ready, and a tap opens it.
  - Monthly Review: when a month is over, an invitation to look back on it. It shows income, expenses, categories, changes,
    bills, goals, net worth and your progress, each only when it was recorded. Hidden amounts stay hidden. It is in
    Reports too.
  - Home by month or year: Month and Year at the top, and the choice is remembered. A year shows its totals, cash flow from
    January to December, spending by category and the monthly budgets added up. This Month or This Year goes back to the
    current one. Today, bills, the daily allowance and net worth stay about today.
  - Check Records, in Settings > Loans & Debts > More: looks for missing links, breakdowns that don't add up, mixed
    currencies and debts tracked twice, and opens the record. It changes nothing by itself.
  - Update Price for a holding, in Investments: type the price and see the new value before saving. Only the price and its
    date change. TallySeam never looks prices up.
  - Week Starts On, in Settings > Preferences, for every weekly figure, the rings, the recap and the check-ins.
  - Learned Names, in Import > Saved Statements: the merchant names TallySeam remembered from statement lines you confirmed.
    Forget one or all of them; confirmed matches stay.
  - A past monthly check-in can be corrected or deleted, in Net Worth > Monthly Check-Ins.
  - The kind of a loan payment can be changed where its breakdown is entered.
  - A receipt suggests the card it was paid with: the one whose last four digits are printed, or the one you usually use
    there. Nothing is chosen until you tap it.
  - Possible duplicates you marked Not a Duplicate can be suggested again, from the Financial Inbox's menu.
  - Home Screen and Lock Screen widgets for the Daily Allowance and Tally Rings. Settings > Widgets has previews and the
    steps. Amounts are off until you turn them on, and with the app lock on widgets say only that TallySeam is locked.
  - Six buttons for Control Center, the Lock Screen and the Action button on iOS 18 and later: Add Expense, Add Income, Scan
    Receipt, Review Today, Financial Inbox and Daily Allowance. New shortcuts: Scan Receipt and Tally Rings.
  - An Apple Watch app: today's allowance status, rings and inbox count, a keypad to note an expense or income, and
    complications. A payment noted there waits in the Financial Inbox until you finish it, and the watch says what became of
    it. Settings > Apple Watch has the choices; amounts are off until you turn them on.
  - Share receipts, screenshots, and PDF, CSV and text statements to TallySeam from Photos, Files and other apps. The copy
    stays protected on the iPhone until you review it, for at most 7 days. Nothing is recorded without you.
  - Add an Entry, with Siri or in Shortcuts: say what you spent or received, and it opens for review. Prepare an Entry, in
    Shortcuts, does the same with values a shortcut already has. Siri never gets a balance, a total or a past entry.
  - Tally Voice understands more ways to say an entry, treats "about 20" as an amount to confirm, and points out what sounds
    like a bill or subscription.
- Apache License 2.0 for the source code. The TallySeam name, the app icon, the AM logo, the
  official bundle ID and any official App Store listing are not licensed under Apache-2.0.
  Builds distributed other than by contributing back must use their own name, icon and bundle ID.
  The NOTICE file lists the reserved files.
- Contribution guide. Contributions are accepted under the Developer Certificate of Origin 1.1,
  using a sign-off on each commit (`git commit -s`). The DCO text is in the DCO file. There is no
  CLA.
- Code of conduct (Contributor Covenant 2.1).
- Security policy. Vulnerabilities are reported privately through GitHub private vulnerability
  reporting on the repository's Security tab.
- Governance and support documents that describe how the project is run and where to ask for help.
- Issue templates and a pull request template.
- CODEOWNERS file.
- Dependabot configuration that keeps the GitHub Actions used by CI up to date.
- This changelog.
- Momentum, a set of daily money habits (Phases 1–10, merged in #20): Tally Confidence (how much of what you
  recorded is reviewed and reconciled), Quick Add, Your Daily Tally review with optional reminders, Tally Rings, the
  Financial Inbox, Tally Catch-Up, achievements and flexible streaks, payment screenshot import, Tally Voice, and Tally
  Tap (an optional Apple Pay automation through Shortcuts). Nothing is recorded without your review.
- Momentum Part 2 (Phases 11–20, #21):
  - Daily Allowance: what is left to spend today from your overall budget, with optional carry-over, upcoming bills
    and money set aside.
  - App Shortcuts for Siri, Spotlight and the Action button that open Quick Add, Daily Tally, the inbox or the
    allowance.
  - Tally Intelligence: plain-language insights worked out from your records, with an optional on-device summary
    that never states an amount (off by default).
  - Savings goals with contributions, and forecasts that are clearly marked as projections.
  - Tally Global: totals per currency, exchange rates you enter, and money sent abroad with its fee and effective
    rate.
  - Money Wrapped: a weekly, monthly or yearly recap, with a share image that shows habits only unless you choose
    more.
  - Family Sharing: encrypted, read-only snapshots of chosen totals, budgets, bills and goals, shared as a file with
    a separate passphrase. No account or server.
  - Home Screen widgets and an Apple Watch app with quick capture, written and compiled in CI. They are part of the app from
    version 2.3 on (above).
  - Database schema 11.0.0 (money set aside, savings goals and contributions, exchange rates, money sent), migrated
    automatically and included in backups.
- Quick Add 3.0, unified money movement (#30). See docs/QUICK_ADD.md.
  - Quick Add keeps Expense, Income and Transfer, and shows the fields and purposes each activity needs.
  - Transfer has a grouped destination list built from your own records: your accounts, credit cards, loans and
    money borrowed, investment accounts, money lent, international transfers and payments to someone else. A
    suggested purpose is shown and can be changed. An account can't transfer to itself.
  - Loan payments from Quick Add use the loan payment workflow: regular or extra, with a breakdown or "I'll add the
    breakdown later". Investment contributions and withdrawals, dividends and fees are recorded with their purposes;
    a purchase or sale made with brokerage cash updates the holding without counting the cash twice.
  - Money lent or borrowed, repayments, gifts, family support, split settlements and reimbursements can be recorded
    with their purpose and linked to existing records, in one save.
  - A short preview says what a transfer, loan payment or investment movement does before you save.
- Tally Liabilities and transaction purposes (#27). See docs/LIABILITIES.md.
  - Loans & Debts: any number of loans (student, auto, mortgage, personal, education, business, home equity, medical,
    credit card debt, line of credit, Buy Now Pay Later, installment, friends or family, interest-free, custom), with
    a quick or detailed setup. The balance is the one you report from your lender plus the principal you confirm.
    Adding a loan you already have creates no transaction.
  - Record Loan Payment: one transaction with a breakdown into principal, interest, fees, escrow, insurance and other
    charges that must add up exactly. If you don't know the breakdown, the payment is recorded without one and the
    balance waits. Extra payments, capitalized interest, disbursements, forgiveness your lender confirmed, deferment,
    forbearance and rate changes can be recorded.
  - Associate with Loan: link a transaction you already recorded to a loan, with a preview of what changes. The
    transaction keeps its receipt, bill and statement match, and no second transaction is made.
  - A purpose for any transaction (reimbursement, money lent or borrowed, repayment, gift, payment for work, transfer
    between your accounts, investment contribution, credit card repayment and more). TallySeam asks when a
    transaction is ambiguous, such as money received through a payment service, and never changes a purpose itself.
  - Lent & Borrowed: money you lent is owed to you and money you borrowed is owed by you; repayments are not income
    or spending. Reimbursements can be linked to the expense they pay back.
  - Estimates, labelled as estimates: repayment schedule, extra payment simulator and a repayment planner (snowball,
    avalanche, your order, your amounts). They never change a record or start a payment.
  - Loan payment reminders through the existing bill reminders, and loan facts in Tally Insights.
  - Database schema 12.0.0 (seven new tables; existing data is unchanged), migrated automatically and included in
    backups. Delete All Data removes it.
- Net Worth has its own screen: what you have, what you owe, what is missing from the total, monthly changes and how it
  is worked out. Each part opens its own screen.
- Bills and subscriptions can be recorded while entering an expense, in Quick Add and in the full editor: paid now or not
  yet, once or repeating, new or already set up. The form says what will be saved before you save it.
- A recorded expense can be made a bill or subscription, linked to one or unlinked. No second payment is created.
- Subscriptions and bills keep a start date, trial end, "pays automatically" note and their own reminder switch, and can
  be paused, resumed or cancelled with every payment kept.
- TallySeam asks before recording a period that is already paid, a bill that is already set up, or a payment that is
  already recorded, including one read from a receipt or imported.
- Database schema 14.0.0 (one new table; existing data is unchanged), migrated automatically and included in backups.
  Earlier versions of the app can open a backup from this one unless it holds a one-time bill.

### Changed

- Version 2.5: without the app lock, widgets and the watch now start with Private Progress, so they no longer say "On track today" until
  you choose Spending Status. If you had turned amounts on, that stays as it is.
- Version 2.5: Lock Screen widgets only offer actions until you turn on Show Progress on the Lock Screen.
- Version 2.4: buttons have one shape and height, and buttons in a group are equally wide. The stitch runs parallel to its
  panel's edge around the corners, and every corner has the same stitches. The welcome in Getting Started has a new layout.
- Version 2.4: below Today, Home shows the daily allowance, budgets and net worth before bills and recent transactions. Your
  goals can change that order; nothing else does.
- Version 2.4: shared achievement cards say "Tracked with TallySeam" and have no web address until TallySeam is on the App
  Store.
- Version 2.4: Settings > Smart Suggestions has one switch for Apple Intelligence and one for each thing it helps with.
- Home's order: summary, Today, Daily Allowance, quick actions, bills, recent transactions, budgets, spending, cash flow,
  net worth, money owed to you. Recent transactions and budgets can be tapped.
- The full editor opens inside Quick Add's sheet and back, with everything you typed.
- Receipts are captured where you are instead of on the Import tab.
- Quick Add's amount uses the currency from Settings, shown as a symbol, with no currency picker (the full editor
  keeps one). A loan or debt in another currency moves the entry to that currency and clears the amount.
- Quick Add's "Merchant or description" field is now Merchant, with optional + Description and + Note.
- Merchant and description are optional everywhere: a blank one is titled from the category, purpose or type, and no
  merchant is made up. The full editor shows its validation before Save.

- Reports, insights and recaps leave out what a confirmed purpose says is not spending or income: loan principal,
  money lent or borrowed, reimbursements and moves between your own accounts. Budgets and Daily Allowance count a
  loan payment in full. Nothing changes for a transaction until you give it a purpose.
- Reports show "Where the Money Went" when purposes make cash out differ from spending.
- Tracked Net Worth includes loans, money you borrowed and money owed to you. Credit card debt from the monthly
  check-in is never added twice.
- A transaction's screen has a "What This Was" section.
- Quick Add takes the amount with the iPhone number pad instead of its own keypad. The same rules
  apply as you type: no third decimal, one decimal point, nothing over the limit.
- The full editor lists the types in the same order as Quick Add: Expense, Income, Transfer, then
  Adjustment.
- Account name suggestions are generic (Everyday Debit, Rewards Card) instead of bank and card brands.
- A new person's Home shows how to add the first transaction above the money tiles.
- Home is shorter and puts money first: one compact Today card replaces the separate Daily Tally and Tally Confidence
  cards (one to-do row, one button, details a tap away), Tracked Net Worth comes before it, new users are asked for a
  first transaction before any review, and the four ways to record sit in an even grid.
- Tally Tap keeps a payment captured while TallySeam is locked in a protected file until you unlock, instead of losing
  it if the app closes.
- New app icon: the stitched T alone, centred on teal. The white band with the AM logo is gone.
- A short launch animation on a cold start: on the brand teal, the T is drawn and stitched, then the
  name and "Your money. Your device. Your control." appear, and it dissolves into the app in about a
  second. It never plays on return from the background, follows Reduce Motion, can be skipped with a
  tap, and never delays the app, which loads underneath at the same time. With Require Face ID on,
  the app stays locked underneath and the Face ID prompt comes as soon as the animation has gone.
  The launch screen is now the same teal (darker in Dark Mode) instead of plain white or black.
- Restoring a backup that contains amounts above the largest amount TallySeam accepts now asks
  first. The alert says how many amounts would be restored at the limit; Cancel imports nothing.
  The summary after a restore no longer suggests that skipped rows were restored, and it reports
  saved statements that were skipped.
- Settings > Privacy links to the privacy policy, and About links to the support website. Both
  open in Safari; the app itself still makes no network requests.
- Version 2.3, a calmer look: forest green, cream and a little coral, in light, dark and Increase Contrast, with fewer
  borders. The app icon and the launch screen are unchanged.
- Version 2.3: the kinds of expense in Quick Add are one row that slides sideways.
- Version 2.3: Getting Started no longer offers Apple Pay as a separate way to pay; it asks for the card you use with it.
- Version 2.3: Quick Add opens faster, and statement lines are matched faster, with tens of thousands of transactions. What
  they suggest is the same.
- Version 2.3: VoiceOver moves to the result after an entry from a screenshot, your voice or Tally Tap is recorded, kept or
  discarded.
  Apple Pay methods you already have, and their transactions, are unchanged.
- Home: the four ways to record are smaller, in one row when their names fit, and come right after the month's figures.
- Net Worth on Home shows the total, assets, liabilities and the change between the last two check-ins, with the parts
  one tap away. A part you haven't added says so instead of showing zero.
- Movement is short, the same everywhere, and off with Reduce Motion.
- Version 2.2, with the new navigation, bills and subscriptions while recording, and the fixes
  from the 2.1 review.
- Version 2.1, with loans and debts, Quick Add 3.0 and the fixes from the 2.0 simulator UI audit.
- Version 2.0, the first version with Momentum.
- Version 1.6. Backups made by 1.6 use the new file format; releases 1.5 and earlier cannot open
  them. Update every device before restoring a backup on it.
- Version 2.3, for contributors: the app now has five signed parts (app, widgets, share extension, watch app and its
  complications). The release workflow signs each with its own profile and checks every part before the upload
  (`tools/ci_products.py`). It uploads 2.3, and only 2.3, to TestFlight without waiting for its tests. What the maintainer has to set up at Apple first is in
  [docs/APPLE_SETUP_REQUIRED.md](docs/APPLE_SETUP_REQUIRED.md). The "UI audit" workflow has a `features` suite that tests the
  new features on three iPhone sizes, takes pictures on iPhone and Apple Watch, and puts them into one gallery page.
- For contributors: an App Store listing folder (`appstore/`), a public website (`site/`, deployed
  to GitHub Pages by hand), synthetic App Store screenshots made on CI, a manually approved
  TestFlight upload workflow, an export compliance record, a real-device acceptance test plan, and
  new checks in CI for the App Store listing, the privacy manifest and the release build's
  Info.plist. See [docs/APP_STORE_SUBMISSION.md](docs/APP_STORE_SUBMISSION.md).

- Settings > Privacy now says your data stays on the iPhone and its backups, and notes that
  iCloud Backup and computer backups include TallySeam's data. Turn on Encrypt Local Backup for
  computer backups.
- Delete All Data keeps the app lock setting. Currency and appearance reset; reminder and
  suggestion settings stay. It is all-or-nothing: if saving fails, nothing is deleted.
- Backups include subscription types even when nothing is linked to them, so a custom or renamed
  type is restored.
- The import summary also reports investments, monthly snapshots, split people, shares,
  settle-up entries and subscription types. The export message notes receipt images that could
  not be found.
- Backup files are saved as plain data instead of JSON. Import accepts both.
- CSV duplicate check: a transaction you entered by hand or from a receipt also matches a bank row
  up to 3 days apart. A refund never matches a purchase. Pending rows that are already in the app
  are flagged as duplicates. Flagged rows can still be imported.
- The CSV import preview is built in the background, with a "Checking rows…" row. Import is
  turned off until it is ready.
- Reading a backup file to import, loading receipt images for export, decoding a new receipt image
  and drawing receipt thumbnails now happen off the main thread.
- For contributors: amount helpers that never trap (`Utilities/MoneyLimits.swift`), a threat model
  ([docs/THREAT_MODEL.md](docs/THREAT_MODEL.md)), and new fuzz and regression tests that use a
  seeded generator and synthetic data only.

### Fixed

- Version 2.4.1:
  - A return listed among a card's purchases is read as money back when a statement is imported, not as a purchase.
  - A family snapshot says the sender's month and due dates, also in another time zone.
  - Delete All Data says so when a waiting file could not be removed, and offers to try again.
  - A payment waiting from Apple Watch or Tally Tap is kept when it can't be read yet.
  - Widgets and the watch show figures, and printed dates are read, with any calendar chosen on the iPhone.
  - An exchange rate can be typed with a comma where that is the decimal separator, and very small rates aren't shown as 0.
  - Splits lists what is owed in every currency instead of saying "settled", and asks for a missing amount.
  - Repeating an entry in Quick Add after a bill in another currency keeps its currency and amount.
  - A corrected statement balance is kept when you save with the keyboard open.
  - Lists and totals say when records can't be read, instead of showing none or zero. A split or an import isn't saved over them.
  - A page of a scanned statement that can't be read is named, instead of being left out.
  - Paying a bill that Daily Allowance had set aside no longer makes today look overspent. The payment counts once, in the month.
  - The forecast includes bills still unpaid from earlier months, apart from the ones to come, and leads to each.
  - A long statement is compared with your transactions in the background, with progress and Cancel, and confirming many matches
    at once takes a moment instead of minutes.
  - A new installation starts with the currency of the iPhone's region instead of US dollars. Existing records never change.
  - Restoring a backup after Getting Started no longer leaves two "Cash" accounts.
  - CSV dates such as 20240131 are read, and amounts can be typed with Arabic, Hindi and other digits.
  - On a small Apple Watch, Send to iPhone and Done scroll with the page instead of covering the text.
  - About the Developer no longer links to a page that some iPhones could refuse to open.
  - Loan estimates name amounts as money, "no change" in Reports has no arrow down, and titles, charts, choices and
    the amount in Quick Add fit the largest text.
- Version 2.4: when records or settings can't be read, TallySeam says so and tries again by itself. Home, reports, budgets
  and the Daily Allowance show no amounts instead of $0.00, and widgets and the watch show none either.
- Version 2.4, Apple Watch: Send to iPhone and Done are always fully on the screen, on every watch size. Before, they could be cut
  off at the bottom until you scrolled.
- Version 2.4, Apple Watch: the Next button on the amount keypad has a visible arrow, and "Waiting for your iPhone" is no longer
  cut off in the list of sent entries.
- Version 2.4: Update Price says why a price is refused right below the field, not behind the number pad. A finding in Check
  Records that is already corrected no longer shows what to do about it.
- Version 2.4, Family Sharing: a snapshot that can't be deleted stays in the list with a message, instead of disappearing while
  its file is still there. Delete All Data says when such files are left.
- Version 2.3: switches in Quick Add and the bill and subscription forms were cut off at the card's edge; at large text
  sizes they now go under their label. The Save and Later bar stacks when its labels need the room, amounts move under
  their label instead of shrinking, and the date in Today on Home is no longer broken into single letters.
- Version 2.3, Family Sharing: choosing a backup, a photo or another large file said "This file is too large to be a family
  snapshot". Each problem now has its own message with what to do about it. The size is judged by what is in the file, not
  by what the file system says about it, and a file in iCloud Drive is downloaded first. A file that was still being made
  when the passphrase or the choices changed is no longer offered with the old passphrase.
- Version 2.3, Money Wrapped: white text near the top was hard to read on a pale green. The pages scroll at large text
  sizes, and weeks start on the day chosen in Settings.
- Version 2.3: with the app lock on, the daily reminder wasn't planned again when TallySeam was opened, so it could stop after
  a week.
- Version 2.3: a screen asked for by Siri, a shortcut or a reminder while another form was open didn't appear, and later ones
  didn't either until TallySeam was reopened. It now opens once the form is closed. The same goes for Tally Tap payments, and
  for both while a backup or an import is running, so its own next step isn't lost.
- Version 2.3: an entry saved without a description is named for what it was, such as "Lent to Sam" or "Card payment", also when
  it is finished later or in the full editor. It could be saved as just "Expense" or "Income".
- Version 2.3: Delete All Data also erases the remembered column layouts of statement files.
- Version 2.3, Family Sharing: a passphrase pasted with spaces around it, or typed in small letters, opens the snapshot. When
  you cancel while a snapshot is being opened, nothing is kept.
- Version 2.3: the figures in Investments stay whole at the largest text sizes.
- Version 2.3, in the widgets and the watch app before anyone had them: amounts in a currency that iOS shows with other decimals
  than TallySeam keeps, such as the Iraqi dinar, were too large; the watch keypad follows the currency's own decimals; and a
  payment sent from the watch was lost when TallySeam closed before it was unlocked.
- From the 2.2 release audit (docs/release/PRODUCTION_AUDIT.md), version 2.2.2:
  - Some edits to money lent or borrowed made later backups impossible to restore. They are now refused with a reason, and
    backups that already hold such a debt open.
  - Restoring no longer puts an old split back, loses a loan whose card was deleted, or refuses a check-in recorded with
    the Japanese calendar. It says when a restored loan's payments are missing.
  - Monthly and yearly bills keep their day after February, or stay on the last day if you choose.
  - Paying less than a bill expects asks first and names what is left.
  - Deleting or unlinking a bill's payment makes that period owed again. Deleting used to skip it.
  - Tapping a bill reminder opens the bill.
  - Choosing another bill in Quick Add replaces the first bill's amount and name.
  - A late payment recorded twice is asked about. A free trial is due when it ends.
  - The forecast no longer rises when a bill is paid or counts loan payments twice.
  - A loan payment or a reimbursed expense can't be split as well, which gave wrong spending.
  - CSV files keep each row's currency and write Gregorian dates.
  - At the largest text sizes amounts stay whole and rows are readable.
  - Long statements open without freezing. A failed save is never written later.
  - Forms with something typed in them stay open when swiped down. A refused camera is explained.
- The Net Worth card's arrow opened Investments. It opens Net Worth.
- Opening the full editor from a Financial Inbox entry did nothing, and an entry finished there could stay in the inbox.
- Swiping Quick Add or the full editor down no longer loses what you typed.
- Home called overdue bills upcoming. Paused subscriptions disappeared from Subscriptions.

- Delete and other confirmations are alerts centred on the screen with a Cancel button. On iOS 26 they
  floated at the top of the screen, away from the row, without Cancel (#18).
- An amount pasted with a typographic minus sign ("−5.00", or a dash) is refused instead of being
  saved as 5.00. Bank files read every kind of minus sign as negative.
- Correcting an amount or a balance on a statement preview follows the typed-amount rules, so
  "12.345" is no longer read as 12,345.00.
- Payoff schedules and projections keep the payment day: a loan paid on the 31st shows Feb 28, then
  Mar 31, instead of the 28th for every later month.
- A loan's payment reminder stays on the loan's next payment date. A quarterly reminder moved a day
  later every quarter, and a month-end reminder could say the 31st while the loan said the 28th.
- Undoing a loan payment also removes a split or subscription that was added to it.
- Swiping a transaction and tapping Delete no longer makes the list close up and jump back while the question is
  showing. The swipe button only asks now (red, and a full swipe no longer acts on its own); the row leaves once,
  after Delete in the alert is saved. The question names the merchant shown in the list. The same applies to
  remittances, payment methods and categories.
- Nine more lists ask before a swipe deletes: a loan's balance history and rate changes, personal debt entries,
  split entries, savings goal records, money set aside, exchange rates, subscription types and imported files.
  A full swipe no longer deletes in these lists.
- When a confirmed delete fails, the reason now shows above the list (and VoiceOver reads it). It was an alert
  that could be dropped while the question was still closing, so nothing said the delete hadn't happened.
- The transaction editor asks "Record Another Payment?" for a second loan payment of the same amount on the same
  day, like Quick Add and the loan screen, instead of only refusing it.
- Restoring a backup on a new iPhone keeps a Finish Later draft's loan or personal debt (drafts are now restored
  after loans and debts). A backup leaves out a purpose whose draft is gone, so it can't fail its own check.
- Undoing a Quick Add that finished an inbox entry puts the same draft back, with what it was for, in the same save
  that removes the transaction.
- After Add Another in Quick Add, switching type no longer brings back the merchant and notes of the entry just
  saved.
- VoiceOver and Voice Control read Quick Add's disabled Save by the words it shows, such as "Enter an Amount".
- A second tap on Save in the transaction editor no longer saves the transaction twice.
- Confirming a statement line with the statement's amount, and undoing it, now follow the same rules as editing the
  transaction: a loan payment's breakdown that no longer adds up is cleared and asked for again, and a change that
  would pay back more than a personal debt owes is refused.
- Editing a transaction linked to a personal debt or a reimbursement keeps the link true: a repayment can't be edited
  above what is owed, money lent can't be edited below what was repaid, an expense can't shrink below what was paid
  back for it, a reimbursement can't grow past its expense, and an expense that becomes income releases its
  reimbursements.
- Marking a loan's bill paid now records a loan payment, exactly like the loan's own screen and Quick Add: the loan
  and its bill move on together, and an expense already recorded is linked to the loan instead.
- A second loan payment of the same amount on the same day is no longer recorded by a repeated tap; you're asked
  first, on the loan, its bill and Quick Add.
- An older loan payment entered late no longer pushes the next due date past a payment that is still owed.
- Opening the full editor from Quick Add keeps the chosen loan, its breakdown and the purpose. A breakdown that no
  longer adds up after the amount is changed is left out and the payment is recorded unallocated.
- Repeat keeps the loan and the purpose (the breakdown is asked for again, as interest changes every month).
  Duplicate keeps the purpose but never the link to one particular expense. Finish Later keeps the purpose and
  the loan, and finishing the draft records it once, in the same save (finishing an inbox entry now offers loan
  payments and purposes too). Schema 13.0.0 adds one model for this
  (InboxDraftPurpose); older backups restore unchanged and new backups carry the drafts' purposes.
- Switching between Expense, Income and Transfer in Quick Add no longer carries the merchant, description, notes
  or purpose typed for one type into another. Switching back brings back what was typed for that type.
- The transaction list names the purpose (for example "Loan payment" or "Money lent") instead of a plain
  "Expense" or "Income".
- Reports' "Where the Money Went" now shows money moved into investment and savings accounts (recorded as transfers
  with that purpose) under "Invested, saved or lent", and money taken out of an investment account as cash in that
  is not income. Spending and income totals don't change.
- A trade entered late, dated before a price you typed since, no longer replaces that newer price. Its shares and
  average cost still change.
- Choosing a holding in another currency in Record a Purchase or Sale clears the price and fees typed so far, and
  says why, so a price is never read in the wrong currency.
- Quick Add: the Done button that hides the keyboard sits in the bottom bar next to Save. On iOS 26 it
  floated over the Save button, and category tiles showed through between the bar and the keyboard.
- Quick Add: the Save button before an amount ("Enter an Amount") is teal text on a pale teal tint,
  readable at above 4.5:1. The white text on half-transparent teal was about 2:1.
- Quick Add: category names are in the label colour, with the category's colour on the symbol. Yellow,
  orange, green, mint and cyan names on white were far below 4.5:1.
- Leaving Merchant and Description blank in Quick Add and continuing in the full editor no longer stops Save with
  "Enter a title or merchant." (#30)
- An amount typed as "12.345" in a currency with two decimals is refused instead of being saved as
  12,345.00, and typed amounts with letters (such as "1e5") are refused instead of losing the letters.
  Imported statements keep their own rules.
- Quick Add saves an income or expense with no category or merchant, titled "Income" or "Expense",
  instead of asking for a title it has no field for.
- Quick Add's Save button stays visible, saying "Enter an Amount", before an amount is typed.
- Two categories of the same kind can no longer have the same name.
- The getting-started title wraps instead of being cut off; month headers stay on one line at the
  largest text sizes; no credit card debt is no longer shown in red.
- Larger tap areas for "All", "Add Investment", "Add a Goal", "Review today" and "Show data", and the
  Tally Rings symbols are hidden from VoiceOver.
- A tap while the launch animation fades out reaches the screen underneath.
- Statement lines with Indian digit grouping, such as 1,25,000.00, are read correctly, and the
  amount and the running balance on a line are no longer mixed up. Amounts written with a decimal
  comma, such as 1.234,56, are no longer misread on statements.
- Receipt totals with Indian digit grouping are read correctly instead of as a tiny amount.
- An amount such as 0.125 in a two-decimal currency is refused instead of being read as 125.00.
- A share count such as 1,000 is refused instead of being saved as 1 share. Type 1000 instead.
- Editing a split expense, or confirming it with a statement amount, is refused when the shares
  would no longer fit in the expense, and so is undoing such a statement confirm. A split expense
  can't be changed to a refund, income or another currency until the split is edited or removed.
  Edits to other details, such as the title or category, always save.
- Undoing a transaction added from a statement also removes its split shares and subscription
  link.
- Saving or deleting a transaction, changing a split and recording a bill payment are undone in
  full if the save fails.
- Better contrast: labels on filled teal buttons and the header cards in Dark Mode, warning text
  (instead of orange), over-budget and overdue text, income and expense amounts in Light Mode, and
  the launch tagline.
- Subscriptions shows each bill's exact yearly cost: a $100.00 yearly bill no longer shows $99.96
  a year.
- Split balances no longer count shares on a refund.
- In CSV import, an amount such as .125 in a two-decimal currency is refused, and .50 reads as 0.50
  instead of 50.00.
- Home summary cards show one per row at the largest text sizes, so amounts are not cut off.
- Larger touch targets for the month arrows on Home, Budgets and Reconciliation, the category icon
  and colour choices, and the clear-date and remove-account buttons.
- VoiceOver reads category icon names, whether a split participant is selected, and labels for
  receipt images. The portfolio history chart tells its two lines apart by style and symbol, and
  has a data table.
- The category chart centre says "Spending by category" instead of "Total", because it can differ
  from the Expenses figure when a category has more refunds than spending.
- Searching and filtering on the Transactions and Choose Transaction screens, statement line
  review, the receipt duplicate check, Home and the Import tab are faster with many transactions.
- Restoring a backup and importing a CSV file keep the progress indicator up until the save is
  done, instead of freezing with no feedback. CSV files are read and exported in the background.
- Backup, CSV and diagnostic report file names use your local date instead of the UTC date.
- The Delete All Data screen says which settings stay, instead of saying it resets your other
  settings.

### Security

- Version 2.4: an app lock setting that can't be read counts as on, not off. The app stays closed until it can be read.
- Version 2.4: the watch hides amounts at once when they are turned off or hidden on the iPhone, and an older message can't bring
  them back.
- Version 2.4: on return from the background the privacy cover comes down only after the screen below it is drawn with its
  amounts hidden.
- CI hardening: every GitHub Action is pinned to a full commit SHA, workflows run with read-only
  permissions by default, checkouts don't keep credentials, and XcodeGen is installed from a
  pinned, checksum-verified release. Builds use a fixed macOS runner version (`macos-26`) and a
  pinned Xcode version.
- The unsigned IPA is archived only after the tests pass, and is published only for runs on the
  repository's branches, never for pull requests. It comes with a SHA-256 checksum, the source
  commit, and (for builds from `main`) a signed build provenance attestation.
- New checks on pull requests: DCO sign-off, dependency review, and a workflow policy check
  (`tools/check_workflows.py`) that blocks unpinned actions, `pull_request_target`, untrusted
  text in scripts, and secrets in pull request workflows.
- CodeQL analysis of the Swift code and the workflows, and OpenSSF Scorecard.
- Rulesets for `main` and release tags, kept in `.github/rulesets`, and a maintainer guide.
- A privacy cover now hides the whole app, including open sheets, full-screen covers and alerts,
  whenever TallySeam is not active, for example in the app switcher.
- New backup file format (version 2): a binary file with an authenticated header. Files are
  smaller, because the encrypted data is no longer stored as base64 text. Backups made with
  earlier builds still import. Backups made with this version can't be imported by earlier builds.
- The backup password is Unicode-normalised (NFC) before the key is derived, so the same password
  typed or pasted in a different form opens the backup. Older backups still open with the
  password as typed.
- Export no longer saves a backup larger than 300 MB, the most an import accepts. It explains how
  to make the backup smaller instead.
- Restore checks the whole backup before anything is added, and adds everything in one save. A
  backup made by a newer version is refused with a message to update the app. Data the app could
  never have produced, such as a negative amount or a duplicate id, refuses the whole backup.
  Nothing is imported if a check fails.
- Restore shortens titles, names, notes and descriptions longer than 10,000 characters, restores amounts above the app's
  limit at the limit, and leaves out receipt images that are not JPEGs, are over 25 MB or are over
  4096 pixels on a side. The receipt is kept without its image. The import summary says what was
  shortened, limited or left out.
- Amounts are limited to 10^13 minor units (100 billion in a two-decimal currency) when typed,
  imported or read from a statement or receipt. Totals stop at the largest value instead of
  crashing the app.
- Import limits: one pick reads at most 20 files. A PDF with more than 5,000,000 characters of
  text is refused. A CSV file with a row of more than 200 columns, or a value over 100,000
  characters, is refused. Receipt images over 50 MB, or claiming over 120 megapixels (50 megapixels for formats
  other than JPEG, HEIC and HEIF), are refused. The work spent checking running balances is
  limited. A Cancel button stops an import that is still reading.
- Statement lines with an amount too large to store, or a date with a year outside 1900 to 2200,
  are shown as issues. Statement descriptions are cut to 1,000 characters, and text saved from a
  statement to 10,000 characters per field.
- Apple Intelligence suggestions: the statement text goes into the prompt as one cleaned,
  delimited line of at most 200 characters, and the model is told it is data. Answers with web or
  email addresses, phone numbers, currency symbols or hidden formatting characters are not shown.
  Numbers and dates in an explanation must appear in the statement line.
- Delivered bill reminders are removed from the Lock Screen and Notification Center when they no
  longer apply. All are removed when reminders are turned off. One that shows a bill name and
  amount is removed when details are turned off, or when its bill is deleted, paused or paid.
- Diagnostic records older than 7 days, and a report left over from an earlier export, are deleted
  at every launch, even when diagnostics are off. Turning diagnostics off also deletes records
  older than 7 days.
- Privacy manifest (`PrivacyInfo.xcprivacy`): no tracking and no collected data. It lists the
  required-reason APIs the app uses (UserDefaults, disk space and file timestamps).
- The remembered CSV column mapping is stored under a hash of the header names, not the header
  text. The Currency column in CSV export is protected against spreadsheet formulas, like the
  other text columns.
- Diagnostic event text can be copied only with the Copy Event button.

## [1.5] - 2026-12-01

### Added

- Bill reminders: optional local notifications before recurring bills are due, set up in
  Settings > Reminders.
  - Off by default. Notification permission is asked only when you turn reminders on.
  - Choose when to be reminded (on the due date, 1, 2 or 3 days before, or a week before) and at
    what time of day.
  - By default a reminder says only that a bill is due, with no bill name or amount, so nothing
    private shows on the Lock Screen. Bills due on the same day share one reminder.
  - Reminders are scheduled on the iPhone and are updated when a bill is paid, edited, paused or
    deleted. Nothing is sent anywhere.
  - If notifications are turned off for TallySeam in iOS Settings, the app explains how to turn
    them on.

## [1.4] - 2026-11-28

### Added

- Getting started guide on first launch, in two steps: a welcome screen and "How do you usually
  pay?", where you can pick Cash, Debit Card, Credit Card or Apple Pay as payment methods. No bank
  names, card numbers or balances are asked for. Picking a payment method is optional. You can
  skip the guide or go straight to adding your first expense.
- Settings > Getting Started opens the guide again. Repeating it does not create duplicate payment
  methods.
- People who already have data in the app do not see the guide after updating.

## [1.3] - 2026-11-26

The v1.3 tag also includes the local diagnostics work that was committed after the version
number was raised to 1.3.

### Added

- Subscription types: Gym & Fitness, Streaming, Car, Phone & Internet, Software & Apps, and
  News & Memberships, as groups inside the Subscriptions category. You can add your own types.
- Subscriptions page (Settings > Subscriptions) grouped by type, with monthly and yearly totals.
- Subscription type picker on transactions and recurring bills, with type suggestions based on
  the merchant or bill name.
- Encrypted backups include subscription types and their links.
- Developer Diagnostics (Settings > Developer Diagnostics): optional, local-only logs, crash
  reports from iOS (MetricKit) and performance times.
  - Off by default, also after an update. Turning it off stops collection at once.
  - Logging levels: Errors only, Standard and Verbose. Standard records only things worth
    investigating, such as failures, slow operations and memory warnings.
  - Events come from a fixed catalog and never include financial data, free text or record ids.
    Records are kept for 7 days, stored apart from financial data, and left out of device backups
    and TallySeam backups.
  - A diagnostic report leaves the iPhone only when you export it. The export shows a preview and
    asks for confirmation first.
  - If the database cannot be opened, the error screen offers the same export when reports exist.

### Changed

- Existing data is upgraded automatically to the new database schema (version 7).

## [1.2] - 2026-11-21

### Added

- Splits: record the people you share costs with, and each person's share of an expense.
- Split editor on transactions, and screens for people and settling up (Settings > Splits).
- Settle-up records: "They paid me", "I paid them" and "I owe them". A payment can be linked to
  the transaction that moved the money.
- A Splits card on Home that shows what you are owed and what you owe.
- Encrypted backups include people, split shares and settle-up records.

### Changed

- Home, reports and budgets count only your own share of a split expense. A repayment you receive
  for a split is not counted as income.
- Existing data is upgraded automatically to the new database schema (version 6).

## [1.1] - 2026-11-21

### Fixed

- Statement import reads amounts written as `- $12.34` as negative.
- Statement import finds amounts printed on the line below a wrapped description.
- Statement import uses running balances to tell money in from money out on bank statements.
- Statement import skips section headings and page headers instead of reading them as
  transactions.

## [1.0] - 2026-11-21

First tagged release. TallySeam works fully offline on iOS 17 and later, with no accounts, no
servers and no third-party packages.

### Added

- Five tabs: Home, Transactions, Import, Reports and Settings.
- Transactions: add, edit, delete (with confirmation) and duplicate income, expenses and
  transfers. Search and filter by type, category, payment method and date range.
- Categories and payment methods you can manage. A category in use must be reassigned before it
  is deleted. A payment method with history can be deactivated but not deleted.
- Double-counting protection: transfers record the destination account, and the app warns when a
  credit card repayment is entered as an expense.
- "Counts in" month: a transaction can count in the previous or next month (for example, a salary
  paid a few days early). Totals, budgets and reports use that month. The transaction list keeps
  the real date.
- Set Up Accounts: add cash, debit cards and credit cards in one step, with optional last four
  digits. You can also add a payment method from the transaction editor. New transactions start
  with the payment method you used last.
- Home dashboard and Reports with Swift Charts: totals by category, payment method and merchant,
  daily and monthly totals, and month-over-month comparison. Chart marks have VoiceOver labels.
- Receipt scanning from Photos or the camera, read on the device with Apple Vision. Every field is
  shown for review and nothing is saved until you confirm. Images are stored on the device without
  photo metadata. The app warns about possible duplicate receipts and suggests categories.
- Recurring bills with due status (overdue, due soon, upcoming, paused). Recording a payment
  creates or links one expense and moves the bill to its next due date.
- Monthly budgets, overall and per category, with progress on Home.
- App lock with Face ID or passcode, and a privacy cover when the app leaves the foreground.
- Encrypted backup export and import (PBKDF2-HMAC-SHA256 and AES-256-GCM). Importing a backup only
  adds data. It never overwrites what is already on the device.
- Delete All Data, which you confirm by typing DELETE.
- CSV export of all transactions, with protection against spreadsheet formulas.
- CSV import of bank statements, with column mapping, date format detection, a row-by-row preview
  and skipping of duplicates.
- Statement import (Import tab): pick PDF, CSV, TXT and image files from Files. Scanned pages are
  read with on-device OCR. Password-protected PDFs ask for the password, which is used in memory
  only. The app suggests the document type and reads the statement summary and transaction lines.
  Lines it cannot read are kept so you can enter them by hand. XLSX, OFX and QFX files are
  recognised but not supported yet.
- Statement matching and review: each statement line is matched to your transactions with a score
  and the reasons for it. You can confirm, reject, choose another transaction, add a new
  transaction, skip, or review later. Every action can be undone, including a whole import.
- Card payments and transfers between your accounts are linked so they are counted once and never
  as spending. Lines repeated from overlapping statements are flagged as duplicates.
- Balance checks for each statement, with a plain-language verdict: verified, differences, or not
  proven. On bank statements the app points to the line where the running balance stops adding up.
- Reconciliation overview with verified and unverified spending for the month. Home shows the
  share of this month's spending that is verified against statements.
- Description assistant that explains statement descriptions and suggests merchant names and
  categories using built-in rules. On supported devices running iOS 26, you can optionally turn
  on Apple Intelligence for these suggestions (Settings > Smart Suggestions, off by default).
  Suggestions never change totals or records on their own.
- Investments (Settings > Investments): enter stock and ETF holdings by hand, including fractional
  shares. Prices are typed in by you and never fetched. Includes a portfolio chart.
- Monthly check-in of cash, bank, investment and credit card balances, with net worth on Home.
- Encrypted backups include statements, matches, learned merchant spellings, investments and
  check-ins.
- Option to delete saved statements while keeping all transactions.
- TallySeam app icon and a matching teal visual style.
- About the Developer page in Settings. Its links open in Safari. The app itself never goes
  online.
- Unsigned IPA built by GitHub Actions, which you re-sign to install on your own iPhone. See the
  README for the steps.

[Unreleased]: https://github.com/aravindmarri/TallySeam/compare/v1.5...HEAD
[1.5]: https://github.com/aravindmarri/TallySeam/compare/v1.4...v1.5
[1.4]: https://github.com/aravindmarri/TallySeam/compare/v1.3...v1.4
[1.3]: https://github.com/aravindmarri/TallySeam/compare/v1.2...v1.3
[1.2]: https://github.com/aravindmarri/TallySeam/compare/v1.1...v1.2
[1.1]: https://github.com/aravindmarri/TallySeam/compare/v1.0...v1.1
[1.0]: https://github.com/aravindmarri/TallySeam/releases/tag/v1.0
