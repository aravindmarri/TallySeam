# App Store screenshots

The screenshots are made on GitHub Actions by `.github/workflows/screenshots.yml`. Nobody takes them by hand, and no
real data is ever on screen.

## How they are made

1. The workflow builds the app in Debug and runs the UI test in `TallySeamUITests/` (scheme `TallySeamScreenshots`) on
   two simulators: iPhone 17 Pro Max and iPhone 17 Pro. If one is missing, it uses the newest Pro Max or Pro.
2. The test starts the app with `--tallyseam-screenshots`. In a Debug build this opens an in-memory store filled with
   synthetic data (`TallySeam/App/ScreenshotDemo.swift`): made-up merchants such as "Fresh Mart" and "Corner Cafe",
   about three months of US dollar amounts, budgets and upcoming bills. Dates are counted from the day of the run. The
   real database is never opened, and Release builds don't contain demo mode at all.
3. The simulator uses light appearance and a clean status bar (9:41, full Wi-Fi, cellular and battery).
4. The test captures ten screens: Home, Quick Add, Daily Allowance, a statement being reviewed, Recurring Bills, Reports,
   Net Worth, a check-in, Family Sharing and Privacy. For each screen it saves the plain screenshot and a captioned image: a
   short headline on the app's forest green, with the screenshot below it.
5. The workflow checks that every PNG has the exact App Store size and no alpha channel.

## Apple Watch

`tools/ci_watch_screens.sh` opens the watch app with made-up figures on a simulator of Apple Watch Ultra 3 and saves five plain
screens of 422 x 514: today, the keypad, an expense, a delivered payment and the waiting payments. Run the **UI audit** workflow with
suite `features` and group `watch`; the artifact `features-watch` has them in `app-store/`. Copy them into `en-US/Apple-Watch/`.

## Getting the images

Run the workflow from the Actions tab (Run workflow), or open a pull request that changes the UI test or demo data. Each
run uploads two artifacts, kept for 14 days:

| Artifact | Contents |
|---|---|
| `app-store-screenshots-iPhone-6.9` | 1320 x 2868 images |
| `app-store-screenshots-iPhone-6.3` | 1206 x 2622 images |

Inside each artifact:

- `en-US/<size>/NN-name.png`: the captioned images, ready for App Store Connect.
- `raw/<size>/NN-name.png`: the plain screenshots, if you prefer them without captions.

Review every image. Then copy the ones you want into `en-US/iPhone-6.9/` and `en-US/iPhone-6.3/` here and commit them in
a pull request. `python tools/check_app_store.py` checks their names, sizes and alpha channel.

## Rules

- Synthetic data only. No real banks, merchants, brands or people.
- Headlines describe only what the app does today. No "AI", no "bank sync".
- Portrait PNG without alpha, 1 to 10 per size (we provide 10 for iPhone and 5 for Apple Watch), named `NN-short-name.png`.
