"""Tests for the rules in tools/check_sources.py. Run from the repository root:
python3 -m unittest discover -s tools/tests -v
"""

import contextlib
import io
import re
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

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


class EmbeddedPartRuleTests(unittest.TestCase):
    """The extensions and the watch app follow the app's rules, and use nothing extensions may not use."""

    def check(self, rel, text):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "TallySeam").mkdir()
            path = root / rel
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding="utf-8")
            out = io.StringIO()
            with mock.patch.object(check_sources, "ROOT", root), mock.patch.object(check_sources, "APP", root / "TallySeam"), \
                    contextlib.redirect_stdout(out):
                code = check_sources.main()
            return code, out.getvalue()

    def test_network_code_is_refused_in_every_folder(self):
        for folder in check_sources.EXTENSION_FOLDERS + ("TallySeam",):
            code, out = self.check(f"{folder}/A.swift", "let s = URLSession.shared\n")
            self.assertEqual(code, 1, folder)
            self.assertIn("network or cloud API", out)
            self.assertEqual(self.check(f"{folder}/A.swift", "let s = 1\n")[0], 0, folder)

    def test_ui_application_is_refused_outside_the_app(self):
        for folder in check_sources.EXTENSION_FOLDERS:
            self.assertEqual(self.check(f"{folder}/A.swift", "UIApplication.shared.endEditing()\n")[0], 1, folder)
        self.assertEqual(self.check("SharedUI/A.swift", 'let a = NSSelectorFromString("sharedApplication")\n')[0], 1)
        self.assertEqual(self.check("SharedUI/A.swift", "// not UIApplication.shared\n")[0], 0)
        self.assertEqual(self.check("TallySeam/A.swift", "UIApplication.shared.endEditing()\n")[0], 0)

    def test_every_source_folder_of_the_project_is_covered(self):
        project = (ROOT / "project.yml").read_text(encoding="utf-8")
        folders = set(re.findall(r"^      - path: (\w+)$", project, re.M)) - {"TallySeam", "TallySeamUITests"}
        self.assertEqual(folders, set(check_sources.EXTENSION_FOLDERS))


class DesignRuleTests(unittest.TestCase):
    """The screens keep to DESIGN_SYSTEM.md."""

    def problems(self, code):
        return check_sources.design_problems(code)

    def test_the_design_system_is_accepted(self):
        for code in ("VStack(spacing: 12) { }", "a.padding(.horizontal, 16)", "a.padding(24).padding()", "VStack(alignment: .leading, spacing: 2) { }",
                     "a.buttonStyle(.tally(.primary))", "a.background(b, in: .tally(Radius.card))", "HStack(spacing: Space.s) { }"):
            self.assertEqual(self.problems(code), [], code)

    def test_other_buttons_corners_and_distances_are_refused(self):
        for code in ("a.buttonStyle(.borderedProminent)", "a.buttonStyle(.bordered)", "RoundedRectangle(cornerRadius: 14, style: .continuous)",
                     "VStack(spacing: 10) { }", "a.padding(14)", "a.padding(.top, 18)", "a.padding([.top, .leading], 6)"):
            self.assertEqual(len(self.problems(code)), 1, code)
        self.assertEqual(self.problems("a\nb.padding(14)")[0][0], 2)


class AddressRuleTests(unittest.TestCase):
    """Only the exact, reviewed addresses may appear in app code."""

    CARD = '    static let appStore: String? = "https://apps.apple.com/app/tallyseam/id1234567890"'

    def test_the_card_address_is_allowed(self):
        self.assertTrue(check_sources.ALLOWED_LINKS.match(self.CARD))

    def test_other_addresses_in_its_place_are_refused(self):
        for line in (self.CARD.replace("apple.com", "example.com"), self.CARD.replace("1234567890", "123/other"),
                     self.CARD + " + path", self.CARD.replace("appStore", "upload")):
            self.assertTrue(check_sources.NETWORK_APIS.search(line), line)
            self.assertFalse(check_sources.ALLOWED_LINKS.match(line), line)


if __name__ == "__main__":
    unittest.main()
