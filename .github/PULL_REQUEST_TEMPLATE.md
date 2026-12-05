<!--
Thank you for contributing to TallySeam. Please read CONTRIBUTING.md first.
Use synthetic data only. Do not attach real statements, receipts, backups,
account numbers or screenshots that show real finances.
Report security problems privately (see SECURITY.md), not in a pull request.
-->

## Summary

<!-- What does this change do, and why? Keep it short. -->

## Linked issue

<!-- For example: Fixes #123. For larger changes, link the issue where the approach was agreed. -->

## Type of change

- [ ] Bug fix
- [ ] New feature
- [ ] Documentation
- [ ] Tests only
- [ ] Refactor (no change in behaviour)
- [ ] Build, CI or tooling

## How it was tested

<!-- Describe what you ran and what you checked. -->

- CI run link (your fork's Actions tab or this pull request):
- `python tools/check_sources.py` passes locally: yes / no
- Simulator or device used (model and iOS version), if any:
- Manual steps checked, if any:

## Checklist

- [ ] The change is small and focused on one thing, with no unrelated edits.
- [ ] Tests were added or updated for any change in behaviour, using synthetic data only.
- [ ] No real financial data or personal information is included anywhere (code, tests, screenshots, logs, description).
- [ ] No new dependencies (packages, frameworks or SDKs) were added.
- [ ] No networking, telemetry, analytics or cloud features were added.
- [ ] The app still works fully offline.
- [ ] If a SwiftData model changed, a new schema version and migration were added, with a migration test. No shipped model was edited in place.
- [ ] Money math uses `Int64` minor units (and `Decimal` for conversions), never `Double`.
- [ ] Documentation (README.md or docs/) was updated where needed.
- [ ] Every commit is signed off (`git commit -s`) under the [DCO](https://github.com/aravindmarri/TallySeam/blob/main/DCO).

## AI assistance

- [ ] No AI tools were used for this change.
- [ ] AI tools were used. I have reviewed and understood every line, I take responsibility for it, and no real financial data or secrets were shared with the tool.

<!-- If AI tools were used, say which ones and what for, for example "Copilot for test boilerplate". -->

## Security-sensitive areas

- [ ] This change does not touch a security-sensitive area.
- [ ] This change touches a security-sensitive area (for example app lock, encrypted backup and import, file storage, diagnostics and exports, permissions, or statement and document parsing). Details:

<!-- If you ticked the second box, explain what changed and how you checked it. -->
