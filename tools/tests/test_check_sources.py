"""Tests for the confirmation rule in tools/check_sources.py (issue #18). Run from the repository root:
python3 -m unittest discover -s tools/tests -v
"""

import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import check_sources  # noqa: E402


def problems(src: str) -> list:
    return [p for _, p in check_sources.dialog_problems(check_sources.strip_strings_and_comments(src))]


class DialogRuleTests(unittest.TestCase):
    def test_confirmation_dialog_is_refused(self):
        src = '.confirmationDialog("Delete?", isPresented: $x, titleVisibility: .visible) {\n  Button("Delete", role: .destructive) {}\n}'
        self.assertEqual(problems(src), ["use .alert with a Cancel button, not .confirmationDialog"])

    def test_destructive_alert_needs_cancel(self):
        src = '.alert("Delete?", isPresented: $x) {\n  Button("Delete", role: .destructive) { delete() }\n} message: { Text("Gone") }'
        self.assertEqual(problems(src), ["destructive alert without a Cancel button"])

    def test_destructive_alert_with_cancel_passes(self):
        src = ('.alert("Delete?", isPresented: Binding(get: { a != nil }, set: { _ in }), presenting: a) { r in\n'
               '  Button("Delete \\(r.name)", role: .destructive) { delete(r) }\n  Button("Cancel", role: .cancel) {}\n'
               '} message: { r in Text("\\(r.name)") }')
        self.assertEqual(problems(src), [])

    def test_plain_alert_and_comments_pass(self):
        src = ('// .confirmationDialog( is described here only\n'
               'let s = ".confirmationDialog(" \n'
               '.alert("Couldn\'t Save", isPresented: $e) { Button("OK", role: .cancel) {} }')
        self.assertEqual(problems(src), [])

    def test_app_sources_follow_the_rule(self):
        for f in sorted((ROOT / "TallySeam").rglob("*.swift")):
            if "Tests" in f.parts:
                continue
            self.assertEqual(problems(f.read_text(encoding="utf-8")), [], str(f))


if __name__ == "__main__":
    unittest.main()
