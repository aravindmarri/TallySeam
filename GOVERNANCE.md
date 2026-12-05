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
  directly to `main`. A ruleset on `main` is being set up to enforce this (see "Repository protection" below).
- **CI must pass.** The [iOS Build workflow](.github/workflows/ios-build.yml) must pass: the simulator build and tests,
  the static source checks (`tools/check_sources.py`) and the unsigned device archive.
- **Code owners.** [`.github/CODEOWNERS`](.github/CODEOWNERS) assigns sensitive paths, such as the CI workflow, data
  model and security-related code, to the maintainer, so GitHub asks for the maintainer's review on any pull request that
  touches them.
- **Squash merge.** Pull requests are squash merged, so each change is one commit on `main`.
- **External pull requests** always need approval from the maintainer before they are merged.
- **No routine bypass.** Branch protection is not bypassed as a matter of routine, and bypass is not given to contributors
  or bots.

### Repository protection

The intended settings for `main` are: changes only through pull requests, the iOS Build checks must pass, no force pushes,
no deletion, conversations resolved before merging, and no bypass for contributors or bots. Release tags (`v*`) can only be
created by the maintainer. Until these rules are switched on in the repository settings, the maintainer follows them by hand.

### Maintainer-authored pull requests

GitHub does not let anyone approve their own pull request, and a code owner's own pull request does not count as code-owner
review. While there is one maintainer, the ruleset on `main` therefore requires passing CI but no approving review, and the
maintainer approves every pull request from anyone else before merging it. To make up for the missing second reviewer, the maintainer writes a self-review in the pull request before merging. The self-review
checks at least:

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

The source code is licensed under the [Apache License 2.0](LICENSE). The license does not cover the TallySeam name, the app
icon, the AM logo or the official distribution identity (the bundle ID `io.github.aravindmarri.tallyseam` and any App Store
listing). These are reserved by the maintainer. The TallySeam name and logos are not licensed under Apache-2.0.

You are free to fork the code under the license. A fork that is distributed must use its own name, its own icon and its own
bundle ID, so that users don't confuse it with official TallySeam builds.

## Code of Conduct

Everyone who takes part in the project is expected to follow the [Code of Conduct](CODE_OF_CONDUCT.md) (Contributor
Covenant 2.1). The maintainer enforces it.

## Changing this document

Changes to this governance document are made through a pull request, like any other change. Larger changes should be
discussed in an issue or discussion first. The maintainer makes the final decision.
