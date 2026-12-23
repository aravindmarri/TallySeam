# Apple setup for the widgets, the Share extension and the Apple Watch app

From version 2.3 TallySeam is one app made of **five signed parts**. Apple wants each part to have its own App ID and its
own provisioning profile, and the parts share data through two **App Groups**. Only the maintainer can create these in the
Apple Developer account, so this is the list of what to do, in order. It needs a browser and Windows PowerShell, no Mac,
and takes about 45 minutes.

Until it is done, everything still builds and is tested on GitHub without signing. Only the TestFlight upload stops, at its
first step, and names what is missing.

The first-time setup (membership, certificate, API key, the `app-store` environment) is in
[RELEASE_SIGNING.md](RELEASE_SIGNING.md). This page adds to it. Apple's and GitHub's pages were read in December 2026; the
wording there may change a little.

## What is needed, at a glance

| Part | App ID (Bundle ID) | App Groups | Environment secret with its profile |
|---|---|---|---|
| TallySeam, the iPhone app | `io.github.aravindmarri.tallyseam` (exists) | both | `APPSTORE_PROFILE_BASE64` (exists, **must be renewed**) |
| Widgets and Control Center buttons | `io.github.aravindmarri.tallyseam.widgets` | shared data | `APPSTORE_PROFILE_WIDGETS_BASE64` |
| Share extension | `io.github.aravindmarri.tallyseam.share` | shared files | `APPSTORE_PROFILE_SHARE_BASE64` |
| Apple Watch app | `io.github.aravindmarri.tallyseam.watchkitapp` | shared data | `APPSTORE_PROFILE_WATCH_BASE64` |
| Apple Watch complications | `io.github.aravindmarri.tallyseam.watchkitapp.widgets` | shared data | `APPSTORE_PROFILE_WATCH_WIDGETS_BASE64` |

| App Group | Identifier | Used for |
|---|---|---|
| Shared data | `group.io.github.aravindmarri.tallyseam` | The small, privacy-filtered file the widgets and the watch show |
| Shared files | `group.io.github.aravindmarri.tallyseam.share` | What you share to TallySeam, until the app has taken it in |

There are two groups on purpose. A receipt or statement you share must never be readable by a widget, so the widgets and the
watch do not get the second group. Give each App ID exactly the groups in the table: the release check refuses a build with
one too few or one too many.

These names are also in `project.yml`, `Entitlements/` and `tools/ci_products.py`. If one can't be registered, stop and
change nothing: a different name needs a change in the project first.

## Do you need a release before this is finished?

- **Release first, then start here.** As soon as you add App Groups to the existing App ID in step 2, Apple marks the
  app's current profile as **Invalid**, and uploads fail until you finish step 4 for the app.
- Already past step 2? Do step 4 and step 5 for the **app only** (`APPSTORE_PROFILE_BASE64`). A tag on an older commit of
  `main`, from before the parts were embedded, then uploads again: a tag runs the workflow as it was in that commit.
- A tag on a commit that embeds the parts can't be uploaded with some of them missing. That is deliberate. So merge this
  change into `main` only when no release of the older version is waiting.

## 1. Create the two App Groups

You need the role Account Holder or Admin.

1. Open [Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list), select
   **Identifiers** in the sidebar and click **+** at the top left.
2. Select **App Groups**, click **Continue**.
3. Description: `TallySeam Shared Data`. Identifier: `group.io.github.aravindmarri.tallyseam`. Click **Continue**, check
   it, click **Register**.
4. Do the same again with the description `TallySeam Shared Files` and the identifier
   `group.io.github.aravindmarri.tallyseam.share`.

Apple's form puts `group.` in front by itself: type the identifier without it, starting with `io.github`. The review page must
show `group.` once, not `group.group.`. An identifier can't be changed later, so compare every letter before **Register**.

## 2. Add both App Groups to the existing App ID

1. **Identifiers** > select the App ID `io.github.aravindmarri.tallyseam`. (The filter at the top right must show **App IDs**.)
   If the page only shows it, click **Edit**.
2. Under **Capabilities**, tick **App Groups** and click **Configure** next to it.
3. Tick **both** groups and click **Continue**. The page then shows **Enabled App Groups (2)**.
4. Click **Save**, and **Confirm** the warning that existing profiles become invalid. You make a new one in step 4.

## 3. Create the four new App IDs

For each row:

| Description | Bundle ID (Explicit) | App Group to tick |
|---|---|---|
| `TallySeam Widgets` | `io.github.aravindmarri.tallyseam.widgets` | `group.io.github.aravindmarri.tallyseam` |
| `TallySeam Share` | `io.github.aravindmarri.tallyseam.share` | `group.io.github.aravindmarri.tallyseam.share` |
| `TallySeam Watch` | `io.github.aravindmarri.tallyseam.watchkitapp` | `group.io.github.aravindmarri.tallyseam` |
| `TallySeam Watch Complications` | `io.github.aravindmarri.tallyseam.watchkitapp.widgets` | `group.io.github.aravindmarri.tallyseam` |

1. **Identifiers** > **+** > **App IDs** > **Continue** > type **App** > **Continue**.
2. Enter the description, choose **Explicit** and enter the Bundle ID.
3. Under **Capabilities** tick only **App Groups**. Click **Continue**, then **Register**.
4. Open the new App ID again. Next to **App Groups** click **Configure**, tick the **one** group of the table, **Continue**,
   then **Save** and **Confirm**. The warning about profiles is harmless here: a new App ID has none yet.

Tick nothing else for any part. Siri and Shortcuts work through App Shortcuts, which need no Siri capability (Apple asks
for that one for SiriKit intents only), and Control Center buttons, WatchConnectivity and local reminders need none either.

## 4. Create the five provisioning profiles

All five must use **the same Apple Distribution certificate**: the one in the `APPLE_DIST_P12_BASE64` secret. If the list
shows more than one, compare the expiry date with the certificate you exported. The release stops with a clear message when a
profile was made for another one.

**The app (renew the existing profile):** **Profiles** > select the app's profile, now marked **Invalid** > **Edit** > check
the certificate > **Generate** (or **Save**) > **Download**. If you can't find it, create it like the others.

**The four new ones,** and the app's if needed:

1. **Profiles** > **+** at the top left.
2. Under **Distribution** select **App Store Connect** (it covers iOS and watchOS), **Continue**.
3. Choose the App ID, **Continue**. Choose the certificate, **Continue**.
4. Enter the name from this table, **Generate**, **Download**.

| App ID | Profile name | Downloaded file (check the real name) |
|---|---|---|
| `io.github.aravindmarri.tallyseam` | `TallySeam App Store` | `TallySeam_App_Store.mobileprovision` |
| `io.github.aravindmarri.tallyseam.widgets` | `TallySeam Widgets App Store` | `TallySeam_Widgets_App_Store.mobileprovision` |
| `io.github.aravindmarri.tallyseam.share` | `TallySeam Share App Store` | `TallySeam_Share_App_Store.mobileprovision` |
| `io.github.aravindmarri.tallyseam.watchkitapp` | `TallySeam Watch App Store` | `TallySeam_Watch_App_Store.mobileprovision` |
| `io.github.aravindmarri.tallyseam.watchkitapp.widgets` | `TallySeam Watch Complications App Store` | `TallySeam_Watch_Complications_App_Store.mobileprovision` |

Each profile needs its own name, with only letters, digits, spaces, dots, hyphens and underscores. If you change an App ID
later, its profile becomes invalid again: edit it, generate it, and store it again.

Not **Ad Hoc** and not **iOS App Development**: those list devices, and the release refuses them.

## 5. Store the profiles in GitHub

The secrets belong in the environment **`app-store`**, never in the repository's own secrets. Nobody but you should see the
files or their text; do not send them in a chat or an email.

**With the GitHub CLI (recommended: no copy on disk or on the clipboard).** In PowerShell, signed in with `gh auth login`:

```powershell
$folder = "$HOME\Downloads"
$files = [ordered]@{
  "APPSTORE_PROFILE_BASE64"               = "TallySeam_App_Store.mobileprovision"
  "APPSTORE_PROFILE_WIDGETS_BASE64"       = "TallySeam_Widgets_App_Store.mobileprovision"
  "APPSTORE_PROFILE_SHARE_BASE64"         = "TallySeam_Share_App_Store.mobileprovision"
  "APPSTORE_PROFILE_WATCH_BASE64"         = "TallySeam_Watch_App_Store.mobileprovision"
  "APPSTORE_PROFILE_WATCH_WIDGETS_BASE64" = "TallySeam_Watch_Complications_App_Store.mobileprovision"
}
foreach ($name in $files.Keys) {
  $path = Join-Path $folder $files[$name]
  if (-not (Test-Path $path)) { Write-Host "Not found, not stored: $path"; continue }
  [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) |
    gh secret set $name --env app-store --repo aravindmarri/TallySeam
}
gh secret list --env app-store --repo aravindmarri/TallySeam
```

The last line shows names and dates, never values. The text goes straight from PowerShell to GitHub, and the PowerShell
history holds only the file names.

**In the browser, without the GitHub CLI.** For each file, first turn off **Clipboard history across your devices** in
Windows (**Settings** > **System** > **Clipboard**), then:

1. In PowerShell, with the right file name:

   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("$HOME\Downloads\TallySeam_Widgets_App_Store.mobileprovision")) | Set-Clipboard
   ```

2. GitHub > the repository > **Settings** > **Environments** > **app-store** > **Environment secrets** > **Add environment
   secret**. Enter the name from the table at the top, paste the value, **Add secret**. For `APPSTORE_PROFILE_BASE64`, which
   exists already, use its edit button and replace the value.
3. When all are stored: press **Windows + V** and select **Clear all**.

**Then delete the five files** from Downloads and empty the Recycle Bin. You can download a profile from Apple again at any
time, so no copy is needed. Never put one in the repository folder.

All secrets the release reads: the five above, and `APPLE_DIST_P12_BASE64`, `APPLE_DIST_P12_PASSWORD`,
`ASC_API_KEY_P8_BASE64`, `ASC_API_KEY_ID` and `ASC_API_ISSUER_ID`, with the variables `APPLE_TEAM_ID` and `ASC_APP_APPLE_ID`.
These did not change.

## 6. The first release with all five parts

Follow **Each release** in [RELEASE_SIGNING.md](RELEASE_SIGNING.md). The workflow checks everything before it uploads:

- each profile: right App ID, team, certificate, App Store type, App Groups, not expired. One run names every problem;
- each part of the finished app: bundle ID, the same version and build number, device build, one privacy manifest, no network
  framework, no demo code;
- each signature: Apple Distribution, your team, its own profile, exactly the App Groups of its row, no debugging.

| Message | What to do |
|---|---|
| Missing in the app-store environment: … | Store the secrets it names (step 5) |
| … the profile does not contain the App Group … | Steps 2 or 3 for that App ID, then edit and generate the profile, and store it again |
| … the profile is for '…', expected '…' | Two files were swapped. Store the right file under that name |
| … the profile was made for another certificate … | Edit the profile, choose the certificate that is in `APPLE_DIST_P12_BASE64`, generate, store again |
| … the profile lists devices … | It is an Ad Hoc or development profile. Make an **App Store Connect** one |
| Two provisioning profiles have the same name | Edit one, give it the name from step 4, generate, store again |
| … App Groups are […], expected exactly […] | The App ID has the wrong groups. Compare it with the table at the top |

**App Store Connect needs one more thing before you submit:** Apple requires screenshots for Apple Watch apps. Add them on the
app's version page, **Apple Watch** tab, all in one of Apple's sizes (for example 416 x 496 pixels for a 46 mm Series 10 to
12). TestFlight does not need them. Paste the new description too: the one in `appstore/metadata/en-US/description.txt` says
what the widgets and the watch app do. The privacy answers stay **Data Not Collected**: nothing goes to the developer or to a
server; only the iPhone and its own paired watch talk to each other.

## 7. Xcode (only for someone with a Mac)

The release needs no Xcode on your side. For work on a Mac:

- **Simulator:** nothing to set up. Xcode signs to run locally, and the App Groups work. On the command line use
  `CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=-`. With `CODE_SIGNING_ALLOWED=NO` the build has no entitlements, so the
  widgets and the Share extension can't exchange anything with the app.
- **Your own iPhone:** in **Signing & Capabilities**, choose the same team for all five targets and keep **Automatically manage
  signing**. `xcodegen generate` makes the project again and forgets this choice; do not put a Team ID in `project.yml`.
- The Bundle IDs and App Groups belong to the maintainer's team. A contributor with another team changes them locally and
  never commits that.

## 8. Check in TestFlight

- [ ] App Store Connect > TallySeam > **TestFlight**: the build is processed, without a warning or an email about entitlements,
  icons or a missing privacy manifest.
- [ ] The build's details show the app, and the build number is the one in the run's summary.
- [ ] In the TestFlight app on the iPhone, install it **over** the version you have. Records, settings and the app lock are as
  before.
- [ ] TallySeam also appears on the paired Apple Watch. If not: **Watch** app on the iPhone > **My Watch** > **Available Apps**
  > **Install** next to TallySeam.

## 9. Check on a real iPhone and Apple Watch

The simulator can't show all of this, so these are the last checks before a release. Use sample records or your own, but
never publish a picture with real data. The full list, with what should happen, is section 28 of
[DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md).

**Widgets**

- [ ] Touch and hold the Home Screen > **Edit** > **Add Widget** > TallySeam: every widget and size is there and shows today's
  state after TallySeam was open once.
- [ ] Lock Screen: touch and hold > **Customize** > **Lock Screen** > add the TallySeam widgets.
- [ ] Add an expense. The widgets follow when you leave the app.
- [ ] Amounts are hidden until you turn them on in **Settings** > **Widgets** in TallySeam. With the app lock on, the widgets
  say only that TallySeam is locked.
- [ ] Turn off **Lock Screen Widgets** under **Allow Access When Locked** in the iPhone's Face ID & Passcode settings and lock the
  iPhone: no amount is readable on the Lock Screen. With it on, amounts you turned on in TallySeam can be read there.
- [ ] **Delete All Data** empties the widgets too.

**Control Center (iOS 18 and later), Siri and the Action button**

- [ ] Control Center > **+** at the top left > **Add a Control** > TallySeam: each button opens its screen, after the app lock if it is on.
- [ ] Say one of the phrases in TallySeam's **Settings** > **Siri & Shortcuts**. Siri asks for what is missing and says that
  nothing is recorded yet; TallySeam then opens the entry for you to check. With the iPhone locked, iOS asks to unlock first,
  and nothing private is spoken or shown.

**Share extension**

- [ ] Photos: share a receipt > TallySeam. Files: share a PDF or CSV statement > TallySeam. A banking screenshot as well. If
  TallySeam is not in the row, choose **More**.
- [ ] Each one waits in TallySeam for your review; nothing is recorded by itself. With App Lock on, it appears only after
  unlocking.
- [ ] Cancel one: the screen closes and nothing is left behind. Share an image over 25 MB: its row says that it is too large.
  For a video or an Excel file, TallySeam isn't offered.

**Apple Watch**

- [ ] The watch shows today's state after TallySeam was open on the iPhone.
- [ ] Send an expense and an income from the watch. They are in the Financial Inbox once TallySeam is open and unlocked on the
  iPhone, once each.
- [ ] Turn on Airplane Mode on the iPhone, send another one, turn it off: the draft arrives later, once.
- [ ] Add each complication to a face and to the Smart Stack.
- [ ] Turn off **Share with Apple Watch** in **Settings** > **Apple Watch** in TallySeam: the watch forgets what it had.

**Everything else**

- [ ] A backup made with the previous version can be restored.
- [ ] VoiceOver reads a widget, a complication and the share screen in a sensible order. The largest text size cuts nothing off.
- [ ] An iPhone with iOS 17, if you have one: the app works, and there are simply no Control Center buttons.

Write the results into [BUILD_STATUS.md](BUILD_STATUS.md).

## 10. Later

- A profile lasts one year at most, and no longer than its certificate. The release warns 30 days before one expires. **Edit**,
  **Generate**, and step 5 again renews it.
- A new certificate means **five** new profiles: edit each, choose the new certificate, generate, and store all five together
  with the new `.p12`.
- A new capability or App Group is a change in `Entitlements/` and here, at the same time.

## Not verified until the first approved run

- [ ] Xcode 26.6 on the runner finds all five profiles by name and signs the watch parts with them.
- [ ] App Store Connect accepts the build with the watch app and both App Groups without a warning.
- [ ] The downloaded file names in step 4.

## Sources

Apple: [register an App Group](https://developer.apple.com/help/account/manage-identifiers/register-an-app-group),
[register an App ID](https://developer.apple.com/help/account/identifiers/register-an-app-id),
[enable app capabilities](https://developer.apple.com/help/account/identifiers/enable-app-capabilities/),
[create an App Store provisioning profile](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile/),
[edit, download or delete profiles](https://developer.apple.com/help/account/provisioning-profiles/edit-download-or-delete-profiles/),
[Siri capability](https://developer.apple.com/documentation/xcode/configuring-siri-support),
[screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/),
[64-bit watch apps](https://developer.apple.com/news/?id=zt8rydnt),
[how Xcode's build system signs simulator builds](https://github.com/swiftlang/swift-build/blob/main/Sources/SWBCore/Settings/Settings.swift).
GitHub: [environments](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments),
[`gh secret set`](https://cli.github.com/manual/gh_secret_set). Microsoft:
[using the clipboard](https://support.microsoft.com/en-us/windows/apps/using-the-clipboard).
