"""Tests for the CI policy tools. Run from the repository root:
python3 -m unittest discover -s tools/tests -v
"""

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import check_dco  # noqa: E402
import check_workflows  # noqa: E402

SHA = "0123456789abcdef0123456789abcdef01234567"


class DCOTests(unittest.TestCase):
    def commit(self, message, email="dev@example.com", name="Dev"):
        return check_dco.Commit("a" * 40, name, email, message)

    def test_signed_off_by_author_passes(self):
        self.assertIsNone(check_dco.check(self.commit("Fix\n\nSigned-off-by: Dev <dev@example.com>\n")))

    def test_email_match_ignores_case(self):
        self.assertIsNone(check_dco.check(self.commit("Fix\n\nSigned-off-by: Dev <Dev@Example.com>")))

    def test_missing_sign_off_fails(self):
        self.assertIn("no Signed-off-by", check_dco.check(self.commit("Fix things")))

    def test_sign_off_for_someone_else_fails(self):
        why = check_dco.check(self.commit("Fix\n\nSigned-off-by: Other <other@example.com>"))
        self.assertIn("author's email", why)

    def test_sign_off_must_be_its_own_line(self):
        self.assertIsNotNone(check_dco.check(self.commit("Fix. Signed-off-by: Dev <dev@example.com> later")))

    def test_dependabot_is_exempt(self):
        bot = self.commit("Bump actions/checkout", "49699333+dependabot[bot]@users.noreply.github.com", "dependabot[bot]")
        self.assertIsNone(check_dco.check(bot, "dependabot[bot]"))

    def test_dependabot_name_in_someone_elses_pull_request_is_not_exempt(self):
        fake = self.commit("Bump", "49699333+dependabot[bot]@users.noreply.github.com", "dependabot[bot]")
        self.assertIsNotNone(check_dco.check(fake, "someone"))

    def test_rejects_non_sha_arguments(self):
        self.assertEqual(check_dco.main(["check_dco.py", "main", "HEAD; rm -rf /"]), 2)

    def test_end_to_end_on_a_temporary_repository(self):
        with tempfile.TemporaryDirectory() as tmp:
            env = {**os.environ, "GIT_AUTHOR_NAME": "Dev", "GIT_AUTHOR_EMAIL": "dev@example.com",
                   "GIT_COMMITTER_NAME": "Dev", "GIT_COMMITTER_EMAIL": "dev@example.com"}

            def git(*args):
                return subprocess.run(["git", *args], cwd=tmp, env=env, check=True,
                                      capture_output=True, text=True).stdout.strip()

            git("init", "-q")
            git("commit", "-q", "--allow-empty", "-m", "base")
            base = git("rev-parse", "HEAD")
            git("commit", "-q", "--allow-empty", "-s", "-m", "signed")
            signed = git("rev-parse", "HEAD")
            git("commit", "-q", "--allow-empty", "-m", "unsigned")
            unsigned = git("rev-parse", "HEAD")
            cwd = os.getcwd()
            os.chdir(tmp)
            try:
                self.assertEqual(check_dco.main(["x", base, signed]), 0)
                self.assertEqual(check_dco.main(["x", base, unsigned]), 1)
            finally:
                os.chdir(cwd)


GOOD = f"""name: Good
on:
  push:
    branches: [main]
  pull_request:
permissions:
  contents: read
jobs:
  build:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@{SHA} # v5
        with:
          persist-credentials: false
      - uses: ./local-action
      - name: Safe
        env:
          TITLE: ${{{{ github.event.pull_request.title }}}}
        run: echo "$TITLE ${{{{ github.run_number }}}}"
"""


# A release-style workflow: tag push or manual run, a protected environment, secrets through env:.
PROTECTED = f"""name: Release
on:
  push:
    tags: ['v*']
  workflow_dispatch:
permissions:
  contents: read
jobs:
  release:
    runs-on: macos-26
    environment: app-store
    permissions:
      contents: read
    steps:
      - uses: actions/checkout@{SHA} # v5
        with:
          persist-credentials: false
      - name: Use a secret
        env:
          KEY_ID: ${{{{ secrets.KEY_ID }}}}
        run: echo "$KEY_ID"
      - name: Upload symbols
        uses: actions/upload-artifact@{SHA} # v7
        with:
          name: dsym
          path: build/dsym
"""


class WorkflowPolicyTests(unittest.TestCase):
    def problems(self, text):
        return check_workflows.check_text("wf.yml", text)

    def test_good_workflow_passes(self):
        self.assertEqual(self.problems(GOOD), [])

    def test_tag_reference_fails(self):
        text = GOOD.replace(f"actions/checkout@{SHA}", "actions/checkout@v5")
        self.assertTrue(any("not pinned" in p for p in self.problems(text)))

    def test_short_sha_fails(self):
        text = GOOD.replace(f"actions/checkout@{SHA}", "actions/checkout@0123456")
        self.assertTrue(any("not pinned" in p for p in self.problems(text)))

    def test_pull_request_target_fails(self):
        text = GOOD.replace("  pull_request:\n", "  pull_request_target:\n")
        self.assertTrue(any("not allowed" in p for p in self.problems(text)))

    def test_workflow_run_fails(self):
        text = GOOD.replace("  pull_request:\n", "  workflow_run:\n")
        self.assertTrue(any("not allowed" in p for p in self.problems(text)))

    def test_missing_permissions_fails(self):
        text = GOOD.replace("permissions:\n  contents: read\n", "")
        self.assertTrue(any("permissions" in p for p in self.problems(text)))

    def test_untrusted_text_in_run_fails(self):
        text = GOOD.replace('run: echo "$TITLE', 'run: echo "${{ github.event.pull_request.title }}')
        self.assertTrue(any("event text" in p for p in self.problems(text)))

    def test_untrusted_text_in_multiline_run_fails(self):
        text = GOOD.replace('run: echo "$TITLE ${{ github.run_number }}"',
                            'run: |\n          echo start\n          echo "${{ github.head_ref }}"')
        self.assertTrue(any("event text" in p for p in self.problems(text)))

    def test_checkout_without_persist_credentials_false_fails(self):
        text = GOOD.replace("        with:\n          persist-credentials: false\n", "")
        self.assertTrue(any("persist-credentials" in p for p in self.problems(text)))

    def test_secret_in_pull_request_workflow_fails(self):
        text = GOOD.replace("TITLE: ${{ github.event.pull_request.title }}", "KEY: ${{ secrets.SIGNING_KEY }}")
        self.assertTrue(any("secrets" in p for p in self.problems(text)))

    def test_environment_in_pull_request_workflow_fails(self):
        text = GOOD.replace("    runs-on: ubuntu-latest\n", "    runs-on: ubuntu-latest\n    environment: production\n")
        self.assertTrue(any("environment" in p for p in self.problems(text)))

    def test_secret_allowed_for_tag_push_and_manual_runs(self):
        text = GOOD.replace("on:\n  push:\n    branches: [main]\n  pull_request:\n",
                            "on:\n  push:\n    tags: ['v*']\n  workflow_dispatch:\n").replace(
            "TITLE: ${{ github.event.pull_request.title }}", "KEY: ${{ secrets.SIGNING_KEY }}")
        self.assertEqual(self.problems(text), [])

    def test_secret_in_branch_push_workflow_fails(self):
        text = GOOD.replace("  pull_request:\n", "").replace(
            "TITLE: ${{ github.event.pull_request.title }}", "KEY: ${{ secrets.SIGNING_KEY }}")
        self.assertTrue(any("tags only" in p for p in self.problems(text)))

    def test_secret_with_schedule_trigger_fails(self):
        text = GOOD.replace("on:\n  push:\n    branches: [main]\n  pull_request:\n",
                            "on:\n  schedule:\n    - cron: '0 0 * * 0'\n").replace(
            "TITLE: ${{ github.event.pull_request.title }}", "KEY: ${{ secrets.SIGNING_KEY }}")
        self.assertTrue(any("'schedule'" in p for p in self.problems(text)))

    def test_github_token_secret_does_not_restrict_triggers(self):
        text = GOOD.replace("  pull_request:\n", "").replace(
            "TITLE: ${{ github.event.pull_request.title }}", "TOKEN: ${{ secrets.GITHUB_TOKEN }}")
        self.assertEqual(self.problems(text), [])

    def test_list_form_trigger_is_parsed(self):
        text = GOOD.replace("on:\n  push:\n    branches: [main]\n  pull_request:\n", "on: [push, pull_request_target]\n")
        self.assertTrue(any("pull_request_target" in p for p in self.problems(text)))

    def test_block_list_trigger_is_parsed(self):
        text = GOOD.replace("on:\n  push:\n    branches: [main]\n  pull_request:\n",
                            "on:\n  - push\n  - issue_comment\n")
        self.assertTrue(any("issue_comment" in p for p in self.problems(text)))

    def test_tojson_of_event_in_run_fails(self):
        text = GOOD.replace('run: echo "$TITLE', 'run: echo "${{ toJSON(github.event) }}')
        self.assertTrue(any("event text" in p for p in self.problems(text)))

    def test_inputs_in_script_input_fails(self):
        text = GOOD.replace("      - uses: ./local-action\n",
                            f"      - uses: actions/github-script@{SHA}\n        with:\n"
                            "          script: console.log('${{ inputs.name }}')\n")
        self.assertTrue(any("event text" in p for p in self.problems(text)))

    def test_secrets_inherit_in_pull_request_workflow_fails(self):
        text = GOOD + "  reuse:\n    uses: ./.github/workflows/other.yml\n    secrets: inherit\n"
        self.assertTrue(any("secrets" in p for p in self.problems(text)))

    def test_unpinned_docker_image_fails(self):
        text = GOOD.replace("      - uses: ./local-action\n", "      - uses: docker://alpine:3.20\n")
        self.assertTrue(any("sha256" in p for p in self.problems(text)))

    def test_pinned_docker_image_passes(self):
        text = GOOD.replace("      - uses: ./local-action\n", "      - uses: docker://alpine@sha256:" + "a" * 64 + "\n")
        self.assertEqual(self.problems(text), [])

    def test_write_all_top_level_permissions_fail(self):
        text = GOOD.replace("permissions:\n  contents: read\n", "permissions: write-all\n")
        self.assertTrue(any("read-only" in p for p in self.problems(text)))

    def test_checkout_step_with_name_first_is_recognised(self):
        text = GOOD.replace(f"      - uses: actions/checkout@{SHA} # v5\n",
                            f"      - name: Check out\n        uses: actions/checkout@{SHA} # v5\n")
        self.assertEqual(self.problems(text), [])

    def test_inline_secret_in_run_fails(self):
        text = PROTECTED.replace('run: echo "$KEY_ID"', 'run: echo "${{ secrets.KEY_ID }}"')
        self.assertTrue(any("inline" in p for p in self.problems(text)))

    def test_inline_github_token_in_multiline_run_fails(self):
        text = PROTECTED.replace('run: echo "$KEY_ID"',
                                 'run: |\n          echo start\n          gh api x -H "${{ secrets.GITHUB_TOKEN }}"')
        self.assertTrue(any("inline" in p for p in self.problems(text)))

    def test_secret_in_env_is_not_inline(self):
        self.assertFalse(any("inline" in p for p in self.problems(PROTECTED)))

    def test_protected_workflow_passes(self):
        self.assertEqual(self.problems(PROTECTED), [])

    def test_environment_with_branch_push_fails(self):
        text = PROTECTED.replace("    tags: ['v*']\n", "    branches: [main]\n")
        self.assertTrue(any("tags only" in p for p in self.problems(text)))

    def test_environment_with_branches_and_tags_fails(self):
        text = PROTECTED.replace("    tags: ['v*']\n", "    tags: ['v*']\n    branches: [main]\n")
        self.assertTrue(any("tags only" in p for p in self.problems(text)))

    def test_environment_with_unfiltered_push_fails(self):
        text = PROTECTED.replace("  push:\n    tags: ['v*']\n", "  push:\n")
        self.assertTrue(any("tags only" in p for p in self.problems(text)))

    def test_environment_with_flow_form_push_tags_passes(self):
        text = PROTECTED.replace("on:\n  push:\n    tags: ['v*']\n  workflow_dispatch:\n",
                                 "on: {push: {tags: ['v*']}, workflow_dispatch: {}}\n")
        self.assertEqual(self.problems(text), [])

    def test_environment_with_list_form_push_fails(self):
        text = PROTECTED.replace("on:\n  push:\n    tags: ['v*']\n  workflow_dispatch:\n",
                                 "on: [push, workflow_dispatch]\n")
        self.assertTrue(any("tags only" in p for p in self.problems(text)))

    def test_manual_only_environment_workflow_passes(self):
        text = PROTECTED.replace("  push:\n    tags: ['v*']\n", "")
        self.assertEqual(self.problems(text), [])

    def test_environment_with_schedule_fails(self):
        text = PROTECTED.replace("  workflow_dispatch:\n", "  schedule:\n    - cron: '0 0 * * 0'\n")
        self.assertTrue(any("'schedule'" in p for p in self.problems(text)))

    def test_environment_as_a_map_is_recognised(self):
        text = PROTECTED.replace("    environment: app-store\n",
                                 "    environment:\n      name: app-store\n").replace("    tags: ['v*']\n",
                                                                                  "    branches: [main]\n")
        self.assertTrue(any("tags only" in p for p in self.problems(text)))

    def test_uploading_signed_or_signing_files_from_an_environment_workflow_fails(self):
        for path in ("build/TallySeam.ipa", "build/TallySeam.xcarchive", "${{ runner.temp }}/export",
                     "keys/dist.p12", "AuthKey.p8", "profile.mobileprovision", "$RUNNER_TEMP/signing"):
            text = PROTECTED.replace("path: build/dsym", f"path: {path}")
            self.assertTrue(any("signed or signing" in p for p in self.problems(text)), path)

    def test_uploading_an_ipa_in_a_multiline_path_fails(self):
        text = PROTECTED.replace("path: build/dsym", "path: |\n            build/dsym\n            build/out.ipa")
        self.assertTrue(any("signed or signing" in p for p in self.problems(text)))

    def test_uploading_an_unsigned_ipa_without_an_environment_is_allowed(self):
        text = GOOD + (f"      - uses: actions/upload-artifact@{SHA} # v7\n"
                       "        with:\n          path: build/TallySeam-unsigned.ipa\n")
        self.assertEqual(self.problems(text), [])

    def test_pages_style_workflow_passes(self):
        text = f"""name: Pages
on:
  workflow_dispatch:
permissions:
  contents: read
jobs:
  deploy:
    runs-on: ubuntu-latest
    permissions:
      pages: write
      id-token: write
    environment:
      name: github-pages
      url: ${{{{ steps.deployment.outputs.page_url }}}}
    steps:
      - id: deployment
        uses: actions/deploy-pages@{SHA} # v5
"""
        self.assertEqual(self.problems(text), [])

    def test_repository_workflows_pass(self):
        files = sorted((ROOT / ".github" / "workflows").glob("*.y*ml"))
        self.assertTrue(files)
        for f in files:
            self.assertEqual(check_workflows.check_text(f.name, f.read_text(encoding="utf-8")), [], f.name)


class RulesetTests(unittest.TestCase):
    def test_required_checks_are_jobs_that_run_on_pull_requests(self):
        """Every required status check must be the name of a job in a pull request workflow,
        or the merge button would wait forever for a check that never reports."""
        import json
        import re
        ruleset = json.loads((ROOT / ".github" / "rulesets" / "main-branch.json").read_text(encoding="utf-8"))
        required = {c["context"] for r in ruleset["rules"] if r["type"] == "required_status_checks"
                    for c in r["parameters"]["required_status_checks"]}
        self.assertTrue(required)
        names = set()
        for f in (ROOT / ".github" / "workflows").glob("*.y*ml"):
            lines = [check_workflows.strip_comment(l) for l in f.read_text(encoding="utf-8").splitlines()]
            if not check_workflows.trigger_names(lines) & {"pull_request"}:
                continue
            for line in lines:
                m = re.match(r"^    name:\s*(.+)$", line)
                if m:
                    names.add(m.group(1).strip().strip("'\""))
        self.assertEqual(required - names, set())

    def test_rulesets_have_no_bypass_except_release_tag_creation(self):
        import json
        for f in (ROOT / ".github" / "rulesets").glob("*.json"):
            data = json.loads(f.read_text(encoding="utf-8"))
            if f.name == "release-tags-creation.json":
                self.assertEqual([a["actor_type"] for a in data["bypass_actors"]], ["RepositoryRole"])
            else:
                self.assertEqual(data.get("bypass_actors", []), [], f.name)


if __name__ == "__main__":
    unittest.main()
