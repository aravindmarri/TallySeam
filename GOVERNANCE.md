# Governance

This page explains who runs TallySeam, how decisions are made and how changes land. TallySeam is a small project with one
maintainer, so the process is simple on purpose.

## Roles

### Maintainer

TallySeam has one maintainer: Aravind Marri ([@aravindmarri](https://github.com/aravindmarri)).

The maintainer:

- sets the direction of the project and keeps the [roadmap](docs/ROADMAP.md);
- reviews and merges pull requests;
- triages issues and moderates discussions;
- handles security reports (see [SECURITY.md](SECURITY.md));
- tags releases and publishes official builds;
- enforces the [Code of Conduct](CODE_OF_CONDUCT.md).

### Contributors

Anyone who opens an issue, takes part in a discussion, reviews a pull request or submits a change is a contributor.
Contributions follow [CONTRIBUTING.md](CONTRIBUTING.md) and are signed off under the Developer Certificate of Origin.
Contributors don't have write access to the repository.

### Future maintainers

There are no other maintainers today. More may be added later, as described in
[Becoming a maintainer](#becoming-a-maintainer).

## Decision making

Most decisions happen in the open, in issues, discussions and pull requests. Anyone can propose a change or give an opinion.

After discussion, the maintainer makes the final decision and explains it where that is useful. When there is a trade-off,
these principles come first, in this order:

1. **Privacy.** Data stays on the user's iPhone. No accounts, telemetry, analytics or ads.
2. **Offline.** Every feature works without a network connection. No networking or cloud features.
3. **Financial correctness.** Amounts, totals and imports must be right. Money is stored as whole minor units
   (`Int64`), never as floating point.
4. **Security over speed.** A slower, safer change is preferred to a fast, risky one.

Changes that add a dependency, touch the data model or affect privacy should be discussed in an issue before any code is
written.

## How changes land

- **Pull requests only.** Every change goes through a pull request, including the maintainer's own changes. Nobody pushes
  directly to `main`.
- **Required checks must pass.** The simulator build and tests, the unsigned device archive, the DCO sign-off check,
  dependency review and both CodeQL analyses must pass, the branch must be up to date with `main`, and CodeQL must report
  no errors and no high or critical security alerts.
  See [What CI checks](CONTRIBUTING.md#what-ci-checks).
- **Code owners.** [`.github/CODEOWNERS`](.github/CODEOWNERS) assigns sensitive paths, such as the CI workflow, data
  model and security-related code, to the maintainer, so GitHub asks for the maintainer's review on any pull request that
  touches them.
- **Squash merge.** Pull requests are squash merged, so each change is one commit on `main`.
- **External pull requests** are merged only by the maintainer, after reviewing the whole diff. This rests on write
  access, which only the maintainer has, not on a required-approval rule (see below).
- **No bypass.** The rulesets have no bypass list, so they apply to the maintainer too. Changing a ruleset is an admin
  action that the maintainer does not take as a matter of routine.

### Repository protection

The protection rules are kept as files in [`.github/rulesets/`](.github/rulesets) and applied in the repository settings,
as described in the [maintainer guide](docs/MAINTAINER_GUIDE.md).

**Status:** the rulesets and the related repository settings are switched on after the pull request that adds the workflows is merged, because the required checks must exist first. Until then the maintainer follows these rules by hand.


- **`main`:** changes only through pull requests, required checks must pass on an up-to-date branch, review conversations
  must be resolved, squash merge only, no force pushes and no deletion. Nobody, including the maintainer, has a bypass.
- **Release tags (`v*`):** only the maintainer can create them, and nobody can move or delete one.
- **Workflows:** GitHub Actions are pinned to full commit SHAs, run with read-only permissions by default, and pull
  requests from forks run only with the `pull_request` trigger, without secrets. `tools/check_workflows.py` checks this
  in CI. A pull request runs its own copy of the workflows and tools, so these checks catch mistakes but cannot stop a
  pull request that changes them. That is why the maintainer reviews every change to `.github/` and `tools/` before
  merging.
- **Signing credentials:** Apple signing material, when it exists, will be stored only in a protected deployment
  environment that pull request workflows cannot use. See the maintainer guide.

Only the maintainer has write access. External contributors cannot merge pull requests, including their own.

### Maintainer-authored pull requests

GitHub does not let anyone approve their own pull request, and a code owner's own pull request does not count as code-owner
review. While there is one maintainer, the ruleset on `main` therefore requires passing CI but no approving review, and the
maintainer reviews every pull request from anyone else and is the only one who can merge it. To make up for the
missing second reviewer, the maintainer writes a self-review in the pull request before merging. The self-review checks at
least:

- CI passed, and the change was read through as a whole diff.
- The change is focused and has no unrelated edits.
- Behaviour changes have tests that use synthetic data only.
- No real financial data, secrets, signing material or diagnostic reports are included.
- No networking, telemetry, cloud features or new dependencies were added.
- Money stays in `Int64` minor units.
- Any change to a shipped SwiftData model is a new schema version with a migration, not an edit in place.
- Documentation is updated where the behaviour changed.

### AI-assisted contributions

AI tools may help write code, tests or documentation. A human reviews every change, and the person who submits it is
responsible for it. AI tools never approve or merge pull requests, and AI review comments are suggestions, not proof that a
change is correct or secure. See [CONTRIBUTING.md](CONTRIBUTING.md) for the full rules.

## Releases

- Only the maintainer tags releases (for example `v1.5`) and publishes official builds.
- Today the official build is the unsigned IPA that the iOS Build workflow produces from `main`. Users re-sign it themselves
  (see the [README](README.md)).
- If TallySeam is published on the App Store, every App Store release will need an explicit action by the maintainer. App
  Store releases will never happen automatically.
- Builds made by anyone else, including forks and rebuilt IPAs, are not official TallySeam builds.

## Becoming a maintainer

The project may add maintainers later if it grows. A possible maintainer would usually:

- have made several good contributions over a sustained period;
- have reviewed other people's pull requests helpfully;
- understand and follow the principles above, especially privacy and financial correctness;
- follow the Code of Conduct.

The current maintainer invites new maintainers. There is no fixed timeline or formal vote. When someone is added, this
file will be updated to list them and to explain how maintainers make decisions together.

## Name and branding

The source code is licensed under the [Apache License 2.0](LICENSE), and you are free to fork it under that license.

The TallySeam name, the app icon (`TallySeam/Resources/Assets.xcassets/AppIcon.appiconset/`, `branding/AppIcon-1024.png` and the design that `tools/make_app_icon.py` draws), the AM logo (`branding/am-logo.svg`), the official bundle ID `io.github.aravindmarri.tallyseam` and any official App Store listing are not licensed under Apache-2.0 and remain reserved. If you distribute a build other than by contributing back to this repository, including a fork, a modified version or a rebuilt IPA, use your own name, icon and bundle ID, remove or replace the maintainer's name, bio and links on the About the Developer screen, and don't present your build as the official TallySeam app. See [NOTICE](NOTICE).

## Code of Conduct

Everyone who takes part in the project is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md) (Contributor
Covenant 2.1). The maintainer enforces it.

## Changing this document

Changes to this governance document are made through a pull request, like any other change. Larger changes should be
discussed in an issue or discussion first. The maintainer makes the final decision.
