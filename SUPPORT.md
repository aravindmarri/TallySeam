# Getting help

TallySeam is maintained by one person, in their own time. This page explains where to ask for help and how to share
information safely.

## Where to go

| You want to | Go to |
|---|---|
| Ask a question, get help installing, or share an idea | [GitHub Discussions](https://github.com/aravindmarri/TallySeam/discussions) |
| Report a bug or request a feature | [GitHub Issues](https://github.com/aravindmarri/TallySeam/issues/new/choose), using one of the templates |
| Report a security vulnerability | Privately, as described in [SECURITY.md](SECURITY.md). Never in a public issue or discussion. |

Before you post, please:

- read the [README](README.md), especially the install steps, and the documents in [docs/](docs/);
- search existing issues and discussions, in case someone has already asked;
- check that you are on the latest release.

A good bug report says which TallySeam version you use (Settings > About > Version), your iOS version and iPhone model, how
you installed the app, the steps that cause the problem, what you expected, and what happened instead.

## What not to post

Issues and discussions are public. Anyone on the internet can read them, and they are hard to remove completely. Never post:

- bank or card statements, or files exported from your bank;
- receipts or photos of receipts;
- account numbers, card numbers or other account details;
- TallySeam backup files, even though they are encrypted, or their passwords;
- CSV exports or other files that contain your transactions;
- diagnostic reports that you haven't reviewed;
- screenshots that show real names, amounts, merchants or balances.

If you need to show data, make up synthetic values (for example, "Coffee Shop, 4.50") and use those instead. Crop or blur
screenshots before you post them.

## Sharing diagnostics safely

TallySeam has an optional Developer Diagnostics feature. It is off by default. It keeps logs, crash reports and
performance times on your iPhone and uploads nothing. A report leaves the iPhone only if you export it and share it
yourself. It is designed not to record personal or financial data, but you should still review a report before you share
it. See [docs/DIAGNOSTICS.md](docs/DIAGNOSTICS.md) for the details.

Share diagnostics only if the maintainer asks for them, or if they are clearly needed to understand a bug. To create a
report:

1. Go to Settings > Developer Diagnostics and turn on **Enable Diagnostics**.
2. Choose a logging level. Turn on performance monitoring or crash reports if they are relevant.
3. Use the app until the problem happens again.
4. Tap **Export Diagnostic Report**. The app shows a preview and asks you to confirm, then creates
   `TallySeam-Diagnostics-YYYY-MM-DD.zip`.
5. Review the files before you share them. On a computer, unzip the report and open the `.json` and `.jsonl` files in any
   text editor.
6. Turn diagnostics off again when you are done, if you like. Collection stops at once.

If the app can't open its database, the error screen offers the same export when reports exist.

Attach only reports you have reviewed. If you think a report reveals a security problem, don't post it publicly. Send it
through a private vulnerability report instead (see [SECURITY.md](SECURITY.md)).

## What to expect

- Support is free and best effort. There is no paid support.
- There are no guaranteed response times. Some questions may take a while to answer, and some feature requests may be
  declined because they don't fit the project's principles, such as staying offline.
- Please be patient and respectful. Everyone taking part follows the [Code of Conduct](CODE_OF_CONDUCT.md).

## Not financial advice

TallySeam is a recordkeeping app. It is not a bank, broker, financial institution or advisory service. Nothing in the app,
in this repository, or in answers given in issues and discussions is financial, tax, legal or investment advice. For advice
about your own situation, talk to a qualified professional.
