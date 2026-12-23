# Release signing and TestFlight upload

This guide is for the maintainer. It explains the one-time setup on Windows and the steps for each release. Signing and
upload run in [`.github/workflows/testflight.yml`](../.github/workflows/testflight.yml). No Mac is needed.

Nothing in this guide submits the app for review or releases it. Uploading only makes a build available in TestFlight.
Submission and release stay manual in App Store Connect, and happen only with the maintainer's explicit approval (see
[APP_STORE_SUBMISSION.md](APP_STORE_SUBMISSION.md)).

From version 2.3 the app contains widgets, a Share extension and an Apple Watch app with complications. Each is signed with its
own App ID and profile. **[APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md)** has the exact steps for these; this guide covers
the rest.

## How it works

- `testflight.yml` runs only when a `v*` tag is pushed, or when the maintainer starts it by hand (`workflow_dispatch`) on a
  tag. It never runs for pull requests.
- Job 1 (`verify`) has no secrets. It checks that the tag points at a commit on `main` and matches `MARKETING_VERSION`,
  and runs the static checks.
- Job 2 (`tests`) has no secrets. It runs every test, and the upload needs it to pass. The one exception is version 2.3: the
  maintainer decided on 23 December 2026 to upload that build to TestFlight before its tests had finished. They run in
  **iOS Build**, and have to pass before 2.3 is submitted for review.
- Job 3 (`sign-and-upload`) uses the GitHub environment `app-store`. It waits until the maintainer approves the deployment.
  Only then can it read the secrets.
- Signing is manual: an Apple Distribution certificate (`.p12`), imported into a temporary keychain, and five App Store Connect
  distribution profiles, one for each signed part. `tools/ci_products.py` lists the parts; `tools/ci_signing_setup.sh` checks
  every profile before the build, and `tools/ci_verify_app.sh` and `tools/ci_verify_signature.sh` check every part of the
  finished app before the upload. The build number, the same in every part, is `(10000 + github.run_number).github.run_attempt`, for example
  `10042.1`, so every attempt (including a re-run of the same run) uploads a new build number.
- Export and upload: `xcodebuild -exportArchive` with `method` `app-store-connect` and `destination` `upload`, authenticated
  with an App Store Connect team API key.
- The signed IPA, the archive and the export folder are never uploaded as artifacts. A cleanup step always deletes the
  keychain, all five profiles and the signing files.

## Secrets and variables

All are stored only in the `app-store` environment. There are no repository-level secrets.

| Name | Kind | Content |
|---|---|---|
| `APPLE_DIST_P12_BASE64` | Secret | The Apple Distribution `.p12`, base64 on one line |
| `APPLE_DIST_P12_PASSWORD` | Secret | The `.p12` export password |
| `APPSTORE_PROFILE_BASE64` | Secret | The App Store Connect distribution profile (`.mobileprovision`) of the iPhone app, base64 |
| `APPSTORE_PROFILE_WIDGETS_BASE64` | Secret | The same for the widgets |
| `APPSTORE_PROFILE_SHARE_BASE64` | Secret | The same for the Share extension |
| `APPSTORE_PROFILE_WATCH_BASE64` | Secret | The same for the Apple Watch app |
| `APPSTORE_PROFILE_WATCH_WIDGETS_BASE64` | Secret | The same for the Apple Watch complications |
| `ASC_API_KEY_P8_BASE64` | Secret | The App Store Connect API private key (`.p8`), base64 |
| `ASC_API_KEY_ID` | Secret | The API key's Key ID |
| `ASC_API_ISSUER_ID` | Secret | The Issuer ID shown above the team keys |
| `APPLE_TEAM_ID` | Variable | The 10-character Team ID |
| `ASC_APP_APPLE_ID` | Variable | The app's Apple ID (a number) from App Store Connect |

## Before you start

- [ ] **Apple Developer Program enrollment is complete.** Do not assume it is. Until it is active you cannot create
  certificates, profiles, the app record or API keys. You enrol as an individual with your legal name, which App Store
  shows as the seller.
- [ ] Two-factor authentication is on for your Apple Account.
- [ ] Any pending agreement is accepted in App Store Connect (**Business > Agreements**). The Paid Apps Agreement and tax and
  banking are not needed: TallySeam is free with no in-app purchases.
- [ ] Git for Windows (Git Bash includes OpenSSL) and the GitHub CLI (`gh auth status` shows you signed in).
- [ ] A password manager or another encrypted store for the key, certificate, API key and passwords.
- [ ] A working folder **outside the repository**, on an encrypted drive (for example BitLocker), such as
  `C:\Signing\TallySeam`. Never create or copy signing files inside the repository folder.

## One-time setup

### 1. Register the App IDs

[Certificates, Identifiers & Profiles](https://developer.apple.com/account/resources/identifiers/list) > **Identifiers** >
**+** > **App IDs** > **App**:

- Description: `TallySeam`
- Bundle ID: **Explicit**, `io.github.aravindmarri.tallyseam`
- Capabilities: **App Groups** only.

Then create the two App Groups and the four other App IDs, and assign the groups, as in steps 1 to 3 of
[APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md).

If this bundle ID cannot be registered, stop. A different bundle ID makes a new, empty app, and existing users would have
to move their data with an encrypted backup.

### 2. Create the app record

[App Store Connect](https://appstoreconnect.apple.com) > **Apps** > **+** > **New App**:

- Platform: iOS. Name: `TallySeam`. Primary language: English (U.S.).
- Bundle ID: `io.github.aravindmarri.tallyseam`.
- SKU: for example `tallyseam-ios` (cannot be changed later).
- User access: Full Access.

Then open **App Information** and note the **Apple ID** (a number). That is `ASC_APP_APPLE_ID`. Your Team ID is under
**Membership details** in your developer account. That is `APPLE_TEAM_ID`.

### 3. Create the key, certificate request and certificate

In Git Bash:

```bash
cd /c/Signing/TallySeam
openssl genrsa -out tallyseam_dist.key 2048
MSYS_NO_PATHCONV=1 openssl req -new -key tallyseam_dist.key -out tallyseam_dist.certSigningRequest \
  -subj "/emailAddress=YOUR_APPLE_ACCOUNT_EMAIL/CN=TallySeam Apple Distribution/C=YOUR_TWO_LETTER_COUNTRY_CODE"
```

`MSYS_NO_PATHCONV=1` stops Git Bash from turning `-subj` into a Windows path. If your shell ignores it, start the subject
with `//` instead of `/`. The email and country stay in this file only; never put them in the repository.

Upload the request: **Certificates** > **+** > **Apple Distribution** > choose `tallyseam_dist.certSigningRequest` >
download `distribution.cer`.

Download the **Worldwide Developer Relations - G3** intermediate certificate (`AppleWWDRCAG3.cer`) from
<https://www.apple.com/certificateauthority/>. Then build the `.p12`:

```bash
openssl x509 -inform DER -in distribution.cer -out distribution.pem
openssl x509 -inform DER -in AppleWWDRCAG3.cer -out AppleWWDRCAG3.pem
openssl pkcs12 -export -inkey tallyseam_dist.key -in distribution.pem -certfile AppleWWDRCAG3.pem \
  -name "TallySeam Apple Distribution" -out tallyseam_dist.p12
```

Enter a strong export password when asked (generate it in your password manager). That is `APPLE_DIST_P12_PASSWORD`.

The macOS runner imports the modern OpenSSL 3 format. Only if the workflow's import step reports `MAC verification failed`,
make the `.p12` again with `-legacy` right after `-export`. Some Windows OpenSSL builds lack the legacy provider; if so, use
a different OpenSSL build for this one command.

### 4. Create the distribution profiles

Five, one for each App ID, all with the new Apple Distribution certificate: step 4 of
[APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md). The workflow reads each profile's name and UUID from the file.

### 5. Create the App Store Connect API key

App Store Connect > **Users and Access** > **Integrations** > **App Store Connect API** > **Team Keys**. The first time, the
Account Holder must request API access.

- **Generate API Key**. Name: `TallySeam CI upload`. Access: **Developer**.
- Use **App Manager** only if the first approved run fails with a permission error. **Never use Admin.**
- Download the `.p8` file. Apple lets you download it **only once** and keeps no copy.
- Note the **Key ID** (`ASC_API_KEY_ID`) and the **Issuer ID** shown above the list (`ASC_API_ISSUER_ID`).

### 6. Create the `app-store` environment

GitHub > repository **Settings** > **Environments** > **New environment** > `app-store`:

- **Required reviewers:** tick it and add yourself.
- **Prevent self-review:** leave it **off**. You are the only maintainer, so with it on nobody could approve.
- **Allow administrators to bypass configured protection rules:** **off**.
- **Deployment branches and tags:** **Selected branches and tags**, add a **tag** rule `v*`. Add no branch rules.
- Add no repository-level secrets anywhere (**Settings > Secrets and variables > Actions** stays empty for these).

### 7. Store the secrets

Make one-line base64 files in Git Bash:

```bash
base64 -w0 tallyseam_dist.p12 > p12.b64
base64 -w0 AuthKey_KEYID.p8 > p8.b64
test -s p12.b64 && test -s p8.b64 && echo "base64 files OK"
```

If the last line does not print `base64 files OK`, a file name was wrong and a `.b64` file is empty. Fix it before setting
the secrets.

Set the file secrets in Git Bash, reading from the file so nothing is printed or saved in shell history:

```bash
gh secret set APPLE_DIST_P12_BASE64 --env app-store --repo aravindmarri/TallySeam < p12.b64
gh secret set ASC_API_KEY_P8_BASE64 --env app-store --repo aravindmarri/TallySeam < p8.b64
```

Store the five profiles with the PowerShell commands in step 5 of [APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md).

Set the short secrets with `gh`'s hidden prompt (paste the value when asked; it is not shown). If the prompt does not appear
in Git Bash, run the same commands in PowerShell. Do not use `--body` for secrets, because the value would be saved in shell
history.

```powershell
gh secret set APPLE_DIST_P12_PASSWORD --env app-store --repo aravindmarri/TallySeam
gh secret set ASC_API_KEY_ID --env app-store --repo aravindmarri/TallySeam
gh secret set ASC_API_ISSUER_ID --env app-store --repo aravindmarri/TallySeam
```

Set the two variables (they are not secret):

```powershell
gh variable set APPLE_TEAM_ID --env app-store --repo aravindmarri/TallySeam --body "YOUR_TEAM_ID"
gh variable set ASC_APP_APPLE_ID --env app-store --repo aravindmarri/TallySeam --body "YOUR_APP_APPLE_ID"
```

Check with `gh secret list --env app-store --repo aravindmarri/TallySeam` and
`gh variable list --env app-store --repo aravindmarri/TallySeam`. They show names and dates, never values.

### 8. Back up, then delete loose copies

1. Save `tallyseam_dist.key`, `tallyseam_dist.p12`, the `.p8` and both passwords in your password manager (as attachments)
   or in an encrypted offline archive. The profiles can be downloaded from Apple again at any time.
2. Delete the loose files from the working folder: `.key`, `.p12`, `.p8`, `.b64`, `.pem`, `.cer`, `.certSigningRequest`
   and `.mobileprovision`. `rm` in Git Bash does not use the Recycle Bin; if you deleted them in Explorer, empty the Recycle
   Bin.
3. Never email, chat or paste these files or their base64 text anywhere.

## Each release

1. **Merge** the release changes into `main` through a pull request. Wait for the **iOS Build** run on `main` to pass.
2. **Version:** `MARKETING_VERSION` in `project.yml` must equal the tag without the `v` (for example `2.2.2` for `v2.2.2`).
   Raise it in a pull request if needed, and wait for green CI again.
3. **Tag** the tested commit with an annotated tag. Sign it if you have a Git signing key set up (`-s`); otherwise use `-a`:

   ```bash
   git fetch origin
   git tag -s v2.2.2 <commit-on-main> -m "TallySeam 2.2.2"
   git push origin v2.2.2
   ```

   Tags cannot be moved or deleted once pushed, so check the commit first.
4. **Wait for `verify` and `tests`.** Actions > **TestFlight upload (manual approval)** > the run for the tag. If it fails, fix the problem in a new commit and
   a new version tag.
5. **Approve.** On the run page, **Review deployments** > tick `app-store` > **Approve and deploy**. First check that the run
   is for the tag and commit you expect.
6. **Check the upload.** The run summary shows the version, build number and commit. In App Store Connect > **TestFlight**,
   the build appears after processing. It should not ask export compliance questions (see
   [EXPORT_COMPLIANCE.md](EXPORT_COMPLIANCE.md)).
7. **TestFlight internal testing (first release only).** In App Store Connect > TallySeam > **TestFlight** >
   **Internal Testing**, click **+** to create a group (for example `Maintainer`) and turn on automatic distribution. Add
   yourself, and the owner of any second test device (for example the iOS 17 iPhone), as testers. Internal testers must be
   App Store Connect users on the team. When the build shows **Ready to Test**, check that it is in the group, then accept
   the invitation in the TestFlight app on the iPhone. Check that the build number matches the run summary (10000 + run
   number, plus `.attempt` for a re-run). External testing and Beta App Review are not needed.
8. **Test.** Install the build with the TestFlight app on your iPhone, go through steps 8 and 9 of
   [APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md) (widgets, Share extension, Apple Watch) and run
   [DEVICE_ACCEPTANCE_TESTS.md](DEVICE_ACCEPTANCE_TESTS.md). Record results in [BUILD_STATUS.md](BUILD_STATUS.md).
9. **Submit and release** only when you decide to, following [APP_STORE_SUBMISSION.md](APP_STORE_SUBMISSION.md), with
   **Manual release**.

To retry after a failure, re-run the failed jobs or start a new run (Actions > **TestFlight upload (manual approval)** >
**Run workflow**, choose the tag under **Use workflow from**). A re-run keeps the run number but increases the attempt
number, so its build number (for example `10042.2` after `10042.1`) is still new to App Store Connect.

## Rotation, expiry and revocation

- **Certificate and profiles:** check the expiry dates in Certificates, Identifiers & Profiles and set calendar reminders 30
  days before. To renew, repeat steps 3, 4, 7 and 8 with a new key, then revoke the old certificate after a successful
  upload. The profiles are tied to the certificate, so make all five again whenever the certificate changes.
- Revoking or expiry of a certificate does not affect the app already on the App Store, but it blocks new uploads signed
  with it, and builds uploaded but not yet submitted may become invalid. Apple limits the number of distribution
  certificates per team, so revoke ones you no longer use.
- **API key:** Apple shows no expiry. Replace it at least once a year: generate a new key, update `ASC_API_KEY_P8_BASE64`,
  `ASC_API_KEY_ID` (and `ASC_API_ISSUER_ID` if it changed), run a release, then revoke the old key.
- **Passwords:** changing the `.p12` password means exporting the `.p12` again and updating both `.p12` secrets.

## If a secret leaks

Act at once. Rotation matters more than finding out how it happened.

1. **API key (`.p8`):** App Store Connect > Users and Access > Integrations > revoke the key. Create a new one and update the
   secrets.
2. **Certificate or key (`.p12`, `.key`):** Certificates, Identifiers & Profiles > revoke the certificate. Create a new key,
   certificate and five profiles, and update the secrets.
3. **Check for misuse:** in App Store Connect, look for builds you did not upload and expire them in TestFlight. Check the
   repository's Actions runs and the `app-store` deployment history.
4. **If it appeared in a workflow log,** delete that run's logs after rotating. If it was committed, rotate first; removing
   it from history does not make it safe again.
5. If users could be affected, publish a security advisory (see [SECURITY.md](../SECURITY.md)).

## Not verified until the first approved run

These need a real team, certificate, profile, API key and app record. Record the results in
[BUILD_STATUS.md](BUILD_STATUS.md):

- [ ] A Developer-role API key can upload through `xcodebuild` `destination=upload`, or App Manager is needed.
- [ ] Manual-signing export and upload work on Xcode 26.6 on `macos-26` without `-allowProvisioningUpdates`.
- [ ] Which profile folder Xcode 26.6 reads (`~/Library/Developer/Xcode/UserData/Provisioning Profiles/` or
  `~/Library/MobileDevice/Provisioning Profiles/`).
- [ ] The OpenSSL 3 `.p12` imports on the runner without `-legacy`.
- [ ] The `xcodebuild` upload reports a failed upload as a failed step. The workflow has no `altool` fallback; if the
  upload step fails, keep the error message for the next attempt.
- [ ] The name "TallySeam" is available in App Store Connect.
- [ ] The certificate and profile expiry dates.
- [ ] The items for the embedded parts in [APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md).
- [ ] App Store Connect accepts `ITSAppUsesNonExemptEncryption = NO` without asking export compliance questions.
- [ ] The first run's logs show no secret values.
