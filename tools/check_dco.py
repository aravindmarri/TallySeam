#!/usr/bin/env python3
"""Checks that every commit in a pull request carries a Developer Certificate of Origin sign-off.

Usage: python3 tools/check_dco.py <base-sha> <head-sha>

Every non-merge commit in base..head needs a "Signed-off-by: Name <email>" line whose email
matches the commit author's email (as `git commit -s` writes it). Merge commits, such as those
GitHub's "Update branch" button makes, are not checked. Commits in a pull request opened by
Dependabot (PR_AUTHOR environment variable, taken from the GitHub event) are exempt; the
maintainer adds the sign-off when merging them (see CONTRIBUTING.md).
Exit status: 0 when every commit passes, 1 when any commit fails, 2 on usage or git errors.
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
from dataclasses import dataclass

SIGN_OFF = re.compile(r"^Signed-off-by: (?P<name>[^\s<][^<\n]*?) <(?P<email>[^<>\s]+)>[ \t]*$", re.MULTILINE)
DEPENDABOT_LOGIN = "dependabot[bot]"
DEPENDABOT_EMAIL = "49699333+dependabot[bot]@users.noreply.github.com"
SEP = "\x1e"


@dataclass(frozen=True)
class Commit:
    sha: str
    author_name: str
    author_email: str
    message: str


def check(commit: Commit, pr_author: str = "") -> str | None:
    """Returns why the commit fails, or None when it passes.

    Git author names and emails can be set to anything, so the Dependabot exemption also needs
    the pull request itself to have been opened by Dependabot.
    """
    if (pr_author == DEPENDABOT_LOGIN and commit.author_name == DEPENDABOT_LOGIN
            and commit.author_email.lower() == DEPENDABOT_EMAIL):
        return None
    emails = [m.group("email").lower() for m in SIGN_OFF.finditer(commit.message)]
    if not emails:
        return "no Signed-off-by line"
    if commit.author_email.lower() not in emails:
        return f"no Signed-off-by line for the author's email <{commit.author_email}>"
    return None


def commits(base: str, head: str) -> list[Commit]:
    fmt = SEP.join(["%H", "%an", "%ae", "%B"]) + "\x1f"
    out = subprocess.run(
        ["git", "log", "--no-merges", f"--format={fmt}", f"{base}..{head}"],
        check=True, capture_output=True, text=True, encoding="utf-8",
    ).stdout
    result = []
    for record in out.split("\x1f"):
        record = record.strip("\n")
        if not record:
            continue
        sha, name, email, message = record.split(SEP, 3)
        result.append(Commit(sha, name, email, message))
    return result


def main(argv: list[str]) -> int:
    if len(argv) != 3 or not all(re.fullmatch(r"[0-9a-fA-F]{7,40}", a) for a in argv[1:]):
        print("usage: check_dco.py <base-sha> <head-sha>", file=sys.stderr)
        return 2
    try:
        found = commits(argv[1], argv[2])
    except subprocess.CalledProcessError as error:
        print(f"git log failed: {error.stderr.strip()}", file=sys.stderr)
        return 2
    pr_author = os.environ.get("PR_AUTHOR", "")
    failures = [(c, why) for c in found if (why := check(c, pr_author))]
    for c, why in failures:
        title = c.message.splitlines()[0] if c.message else ""
        print(f"::error title=Missing DCO sign-off::{c.sha[:12]} {title!r}: {why}")
    if failures:
        print("\nSign off with `git commit -s`. To fix earlier commits: "
              "`git rebase --signoff <base>` then push. See CONTRIBUTING.md.")
        return 1
    print(f"All {len(found)} commit(s) are signed off.")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
