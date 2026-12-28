# Maintainer guide

This guide is for the maintainer. It lists the repository's security controls, how to switch on the ones that live in
GitHub's settings, and the routine tasks that keep them working. Contributors don't need it; see
[CONTRIBUTING.md](../CONTRIBUTING.md).

## Controls at a glance

| Control | Where it lives | How it is turned on |
|---|---|---|
| Private vulnerability reporting | Repository setting | Already on |
| Secret scanning and push protection | Repository setting | Already on |
| Dependabot alerts | Repository setting | Already on |
| Dependabot updates for GitHub Actions | [`.github/dependabot.yml`](../.github/dependabot.yml) | Active once merged |
| Actions pinned to full commit SHAs | Workflow files, checked by [`tools/check_workflows.py`](../tools/check_workflows.py) | Active once merged; also set the Actions policy below |
| Read-only workflow permissions, no `pull_request_target` | Workflow files, checked by `tools/check_workflows.py` | Active once merged |
| DCO sign-off check | [`pr-checks.yml`](../.github/workflows/pr-checks.yml), [`tools/check_dco.py`](../tools/check_dco.py) | Active once merged |
| Dependency review | `pr-checks.yml` | Active once merged |
| CodeQL (Swift and Actions) | [`codeql.yml`](../.github/workflows/codeql.yml) | Active once merged; keep "Default setup" off |
| OpenSSF Scorecard | [`scorecard.yml`](../.github/workflows/scorecard.yml) | Active once merged into `main` |
| IPA only from trusted runs, with checksum and provenance | [`ios-build.yml`](../.github/workflows/ios-build.yml) | Active once merged |
| Branch protection for `main` | [`.github/rulesets/main-branch.json`](../.github/rulesets/main-branch.json) | **You import it** (step 1) |
| Release tag protection | [`.github/rulesets/release-tags-*.json`](../.github/rulesets) | **You import them** (step 1) |
| Squash-only merges, sign-off on web commits | Repository setting | **You set it** (step 2) |
| Allowed actions, SHA pinning, fork approval | Repository setting | **You set it** (step 3) |
| Protected environment for future signing | Repository setting | **When signing starts** (step 6) |

## Setting it up

Do these steps after the pull request that adds the new workflows is merged, so every required check already exists.
None of these steps can lock you out. **Protect main** and **Release tags are immutable** have no bypass. **Only the
maintainer creates release tags** lets the repository Admin role bypass it, which is how only you can create `v*` tags. As
the repository admin you can always edit or disable a ruleset in **Settings > Rules > Rulesets**.

### 1. Import the rulesets

For each of the three files in [`.github/rulesets/`](../.github/rulesets):

1. Download the file from GitHub (open it, then **Download raw file**).
2. Open **Settings > Rules > Rulesets**.
3. Click **New ruleset > Import a ruleset** and choose the file.
4. Check the preview, then click **Create**.

What they do:

- **Protect main** (`main-branch.json`): pull requests only, squash merge only, review conversations must be resolved,
  these status checks must pass on an up-to-date branch: *Simulator build and tests*, *Unsigned device archive (IPA for
  re-signing)*, *DCO sign-off*, *Dependency review*, *Analyze (actions)* and *Analyze (swift)*. It blocks force pushes and
  deletion. CodeQL must report no errors and no high or critical security alerts. Required approvals are 0 because GitHub
  never lets an author approve their own pull request; you still review and merge every external pull request yourself,
  because only you have write access. There is no bypass list. "Up to date" means a branch must be updated (and CI run
  again) whenever `main` moves, which costs macOS minutes but means every merge was tested against the latest `main`.
- **Release tags are immutable** (`release-tags-immutable.json`): nobody can move or delete a `v*` tag. To remove a wrong
  tag that has no GitHub Release yet, temporarily disable this ruleset, fix the tag, and enable it again. Once an immutable
  GitHub Release exists for a tag, it cannot be changed: publish a new version tag instead.
- **Only the maintainer creates release tags** (`release-tags-creation.json`): only repository admins can create `v*` tags.

If you ever give someone write access, first raise **Required approvals** in "Protect main" to 1, so that their pull requests
need your approval before they can merge.

### 2. General settings

**Settings > General**:

- Under **Pull Requests**: untick **Allow merge commits** and **Allow rebase merging**, keep **Allow squash merging**.
  Tick **Automatically delete head branches**. Leave **Allow auto-merge** off.
- Under **Commits**: tick **Require contributors to sign off on web-based commits**.
- Under **Releases**: tick **Enable release immutability** before publishing the first GitHub Release.
- Optional: under **Features**, untick **Wikis**. The documentation lives in the repository.

### 3. Actions settings

**Settings > Actions > General**:

- **Actions permissions:** choose **Allow aravindmarri, and select non-aravindmarri, actions and reusable workflows**, then
  tick **Allow actions created by GitHub**, and under **Allow or block specified actions and reusable workflows** add `ossf/scorecard-action@*`.
- Tick **Require actions to be pinned to a full-length commit SHA**.
- **Approval for running fork pull request workflows from contributors:** choose **Require approval for all external
  contributors**. Look at a fork's changes before you approve its workflow run.
- **Workflow permissions:** keep **Read repository contents and packages permissions**, and keep **Allow GitHub Actions to
  create and approve pull requests** unticked.

### 4. Advanced Security

**Settings > Advanced Security**: confirm that **Private vulnerability reporting**, **Dependency graph**,
**Dependabot alerts**, **Secret Protection** and **Push protection** are on. Leave **CodeQL analysis** on "Set up" (not
enabled): the repository uses its own CodeQL workflow, and turning on Default setup would conflict with it. Optionally turn on
**Dependabot security updates**.

### 5. Check that it works

- Open a test pull request that changes only a comment. All required checks should run, and the merge button should offer
  only **Squash and merge**.
- Look at **Security > Code scanning** after the first runs on `main`: CodeQL and Scorecard results should appear.

### 6. Later: signing credentials for TestFlight and the App Store

Not needed until the Apple Developer Program enrollment is done. The signed upload workflow is
`.github/workflows/testflight.yml`; the complete Windows-only setup (certificate, profile, API key and
the `app-store` environment with its secrets) is in [RELEASE_SIGNING.md](RELEASE_SIGNING.md). In short:

1. **Settings > Environments > New environment**, name it `app-store`.
2. Tick **Required reviewers** and add yourself. Leave **Prevent self-review** unticked, or nobody could approve your own
   release runs. Untick **Allow administrators to bypass configured protection rules**.
3. Under **Deployment branches and tags**, choose **Selected branches and tags** and add only the tag pattern `v*`.
4. Store the certificate, the five provisioning profiles (one for each signed part, see
   [APPLE_SETUP_REQUIRED.md](APPLE_SETUP_REQUIRED.md)) and the App Store Connect API key **only as secrets of this environment**,
   never as repository secrets.
5. `tools/check_workflows.py` enforces the rest: a workflow that uses an environment or secrets may only run on a tag push
   or by hand (rule 7), secrets go through `env:` and never inline in `run:` (rule 8), and a workflow with an environment
   may not upload signed builds or signing files as artifacts (rule 9). Pull request workflows can use neither.

Pull requests from forks never receive secrets, and a workflow can only read environment secrets after you approve the
deployment, so contributors cannot reach signing material.

### 7. Later: the public website

The privacy policy and support pages in `site/` are published with GitHub Pages:

1. **Settings > Pages > Build and deployment > Source: GitHub Actions.**
2. Run **Actions > Publish website (manual) > Run workflow** on `main`, then approve the `github-pages` deployment if asked.
3. Check https://aravindmarri.github.io/TallySeam/privacy.html and `support.html` load before entering them in App Store
   Connect.

## Routine tasks

### Reviewing and merging

- Every change, including yours, goes through a pull request. For your own pull requests, write the self-review described
  in [GOVERNANCE.md](../GOVERNANCE.md#maintainer-authored-pull-requests) before merging.
- For a pull request from someone else, read the whole diff, check that tests use synthetic data only, and look closely at
  anything under the CODEOWNERS sensitive paths, workflows, `project.yml` and `tools/`.
- Merge with **Squash and merge**. Keep the `Signed-off-by` lines in the squashed commit message.

### Dependabot pull requests

Dependabot opens pull requests that move a pinned action to a newer commit. Check the action's release notes, let the checks
run, then squash merge and add your own `Signed-off-by` line to the commit message. Dependabot commits are exempt from the
DCO check.

### Updating Xcode or XcodeGen

These are pinned by hand, not by Dependabot:

- **Xcode:** `XCODE_VERSION` in `ios-build.yml`, `testflight.yml`, `screenshots.yml` and `ui-audit.yml`, all the same. Use an
  Xcode that the `xcode-27` runner image has installed and that meets Apple's App Store upload requirement. It must be 27.1 or
  later, or the app no longer fills iPhone Duo. `codeql.yml` has its own, on `macos-26`: CodeQL supports Swift only up to
  Xcode 26. Code that needs the iOS 27 SDK goes inside `#if compiler(>=6.4)`, so that both can build it.
- **iPhone Duo's hinge:** `tools/ci_duo_hinge.m` folds the simulator for `ui-audit.yml`, suite `duo`. It uses private parts of
  Xcode, so check that suite after each Xcode update.
- **XcodeGen:** `VERSION` and `SHA256` in [`tools/ci_install_xcodegen.sh`](../tools/ci_install_xcodegen.sh). Take the
  digest GitHub shows for `xcodegen.zip` on the XcodeGen releases page.

### Checking a published IPA

The `TallySeam-unsigned-ipa` artifact contains the IPA, its SHA-256 checksum and `BUILD_INFO.txt` with the source commit.
For builds from `main`, verify the provenance with:

```bash
gh attestation verify TallySeam-unsigned.ipa -R aravindmarri/TallySeam
```

### Release tags

Tag only a commit on `main` whose iOS Build run passed, and whose IPA shows the expected version. Use an annotated tag:

```bash
git tag -a v2.2.2 <commit> -m "TallySeam 2.2.2"
git push origin v2.2.2
```

Tags cannot be moved or deleted once pushed, so check the commit first.
