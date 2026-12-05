#!/usr/bin/env python3
"""Checks the GitHub Actions workflows against the project's CI security policy.

Run from the repository root: python3 tools/check_workflows.py [workflow files...]
With no arguments it checks every file in .github/workflows. It is line-based on purpose, so it
needs no third-party YAML library. It catches common mistakes; it is not a full YAML parser, and
the maintainer still reviews every change to .github/ and tools/. Rules (see
docs/MAINTAINER_GUIDE.md):

1. Every external action is pinned to a full 40-character commit SHA, and every docker:// image
   to a sha256 digest.
2. No workflow uses the pull_request_target, workflow_run or *_comment triggers, which run with
   write access and secrets next to text or code from other people.
3. Every workflow sets top-level `permissions:`, and not `write-all` or any write scope there.
4. Scripts (`run:` blocks and `with:` inputs such as github-script's `script:`) never expand
   event text (`github.event`, `github.head_ref`, `inputs`) directly; pass it through `env:`.
5. Every actions/checkout step sets `persist-credentials: false`.
6. Workflows triggered by pull requests use no secrets other than GITHUB_TOKEN and no deployment
   environment, so code from a fork can never reach signing credentials.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

USES = re.compile(r"(?:^\s*(?:-\s+)?|[{,]\s*)uses:\s*['\"]?(?P<ref>[^'\"\s#,}]+)")
PINNED = re.compile(r"^[\w.-]+/[\w.-]+(?:/[\w./-]+)?@[0-9a-f]{40}$")
DOCKER_PINNED = re.compile(r"^docker://[^@\s]+@sha256:[0-9a-f]{64}$")
RUN = re.compile(r"^(?P<indent>\s*)(?:-\s+)?run:\s*(?P<rest>.*)$")
WITH = re.compile(r"^(?P<indent>\s*)with:\s*$")
UNTRUSTED = re.compile(r"\$\{\{[^}]*(\bgithub\.event\b|\bgithub\[['\"]event|\bgithub\.head_ref\b|\binputs\b)[^}]*\}\}")
SECRET = re.compile(r"\bsecrets\.(?!GITHUB_TOKEN\b)\w+|\bsecrets\s*\[|toJSON\(\s*secrets\s*\)|^\s*secrets:\s*inherit\b")
BANNED_TRIGGERS = {"pull_request_target", "workflow_run", "issue_comment", "pull_request_review_comment",
                   "discussion_comment"}
PR_TRIGGERS = {"pull_request", "pull_request_review", "merge_group"}


def strip_comment(line: str) -> str:
    """Drops a trailing YAML comment (enough for workflow files: no '#' inside our strings)."""
    out, quote = [], None
    for i, ch in enumerate(line):
        if ch in "'\"" and quote in (None, ch):
            quote = None if quote else ch
        if ch == "#" and quote is None and (i == 0 or line[i - 1].isspace()):
            break
        out.append(ch)
    return "".join(out).rstrip()


def indent_of(line: str) -> int:
    return len(line) - len(line.lstrip(" "))


def block_after(lines: list[str], n: int, base: int) -> list[int]:
    """Line numbers after n that are indented deeper than `base` (blank lines included)."""
    k, out = n + 1, []
    while k < len(lines) and (not lines[k].strip() or indent_of(lines[k]) > base):
        out.append(k)
        k += 1
    return out


def trigger_names(lines: list[str]) -> set[str]:
    """Names of the events under the top-level `on:` key, in map, list or flow form."""
    def tokens(text: str) -> set[str]:
        out = set()
        for token in re.split(r"[\[\],{}]", text):
            token = token.strip()
            token = token[1:].strip() if token.startswith("-") else token
            token = token.split(":")[0].strip().strip("'\"")
            if re.fullmatch(r"[a-z_]+", token):
                out.add(token)
        return out

    names: set[str] = set()
    for n, line in enumerate(lines):
        m = re.match(r"""^['"]?on['"]?:\s*(?P<rest>.*)$""", line)
        if not m:
            continue
        if m.group("rest").strip():
            names |= tokens(m.group("rest"))
            continue
        body = [lines[k] for k in block_after(lines, n, 0) if lines[k].strip()]
        if not body:
            continue
        top = min(indent_of(b) for b in body)
        for b in body:
            if indent_of(b) == top:
                names |= tokens(b)
    return names


def check_text(name: str, text: str) -> list[str]:
    raw = text.splitlines()
    lines = [strip_comment(l) for l in raw]
    problems: list[str] = []

    def bad(n: int, message: str) -> None:
        problems.append(f"{name}:{n + 1}: {message}")

    top_perm = [n for n, l in enumerate(lines) if re.match(r"^['\"]?permissions['\"]?:", l)]
    if not top_perm:
        problems.append(f"{name}: no top-level 'permissions:'")
    for n in top_perm:
        scope = [lines[n]] + [lines[k] for k in block_after(lines, n, 0)]
        if any(re.search(r"\bwrite(-all)?\b", s) for s in scope):
            bad(n, "top-level permissions must be read-only; grant write scopes per job")

    triggers = trigger_names(lines)
    for t in sorted(triggers & BANNED_TRIGGERS):
        problems.append(f"{name}: the '{t}' trigger is not allowed")
    pr_triggered = bool(triggers & PR_TRIGGERS)

    script_lines: set[int] = set()
    for n, line in enumerate(lines):
        r = RUN.match(line)
        if r:
            script_lines.add(n)
            script_lines.update(block_after(lines, n, indent_of(line)))
        w = WITH.match(line)
        if w:
            script_lines.update(block_after(lines, n, indent_of(line)))

    for n, line in enumerate(lines):
        for m in USES.finditer(line):
            ref = m.group("ref")
            if ref.startswith("./"):
                continue
            if ref.startswith("docker://"):
                if not DOCKER_PINNED.match(ref):
                    bad(n, f"docker image '{ref}' is not pinned to a sha256 digest")
            elif not PINNED.match(ref):
                bad(n, f"action '{ref}' is not pinned to a full commit SHA")
            if ref.startswith("actions/checkout@"):
                # The step starts at its "- " line, which may be a "- name:" line above "uses:".
                start = n
                while start > 0 and not re.match(r"^\s*-\s", lines[start]):
                    start -= 1
                step = [lines[k] for k in block_after(lines, start, indent_of(lines[start]))]
                if not any(re.match(r"^\s*persist-credentials:\s*false\s*$", s) for s in step):
                    bad(n, "actions/checkout must set 'persist-credentials: false'")
        # Comments are not comments inside a script block, so check the raw line there.
        if n in script_lines and UNTRUSTED.search(raw[n]):
            bad(n, "a script expands event text directly; pass it through env: instead")
        if pr_triggered:
            if SECRET.search(raw[n] if n in script_lines else line):
                bad(n, "a workflow triggered by pull requests must not use secrets")
            if re.match(r"^\s*environment:", line):
                bad(n, "a workflow triggered by pull requests must not use a deployment environment")
    return problems


def main(argv: list[str]) -> int:
    files = [Path(a) for a in argv[1:]] or sorted(Path(".github/workflows").glob("*.y*ml"))
    if not files:
        print("No workflow files found.", file=sys.stderr)
        return 2
    problems = []
    for f in files:
        problems += check_text(str(f), f.read_text(encoding="utf-8"))
    for p in problems:
        print(f"::error title=Workflow policy::{p}")
    if problems:
        return 1
    print(f"Checked {len(files)} workflow file(s).")
    print("OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
