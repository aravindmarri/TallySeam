"""Checks that the launch animation draws exactly the T that tools/make_app_icon.py puts in the app icon.
Both describe the T in the same 1024-pixel icon space; the numbers must match one for one.
Run from the repository root: python3 -m unittest discover -s tools/tests -v
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
ICON_SCRIPT = ROOT / "tools" / "make_app_icon.py"
LAUNCH_SWIFT = ROOT / "TallySeam" / "App" / "LaunchAnimation.swift"

# make_app_icon.py constant -> LaunchLogo.Icon property in LaunchAnimation.swift
PAIRS = {
    "LEFT": "left",
    "RIGHT": "right",
    "TOP": "top",
    "BOTTOM": "bottom",
    "BAR_HEIGHT": "barHeight",
    "STEM_WIDTH": "stemWidth",
    "CORNER_RADIUS": "cornerRadius",
    "SEAM_WIDTH": "seamWidth",
    "SEAM_DASH": "seamDash",
    "SEAM_GAP": "seamGap",
    "BAR_SEAM_INSET": "barSeamInset",
    "STEM_SEAM_INSET": "stemSeamInset",
}


def python_constants(text):
    return {m.group(1): float(m.group(2))
            for m in re.finditer(r"^([A-Z_]+) = (\d+(?:\.\d+)?)\b", text, re.MULTILINE)}


def swift_constants(text):
    icon = re.search(r"enum Icon \{(?P<body>.*?)\n    \}", text, re.DOTALL)
    if not icon:
        return {}
    return {m.group(1): float(m.group(2))
            for m in re.finditer(r"static let (\w+): CGFloat = (\d+(?:\.\d+)?)", icon.group("body"))}


class LaunchLogoMatchesIconTest(unittest.TestCase):
    def test_every_measurement_matches(self):
        py = python_constants(ICON_SCRIPT.read_text(encoding="utf-8"))
        swift = swift_constants(LAUNCH_SWIFT.read_text(encoding="utf-8"))
        for py_name, swift_name in PAIRS.items():
            with self.subTest(py_name):
                self.assertIn(py_name, py, f"{py_name} is not a constant in make_app_icon.py")
                self.assertIn(swift_name, swift, f"LaunchLogo.Icon.{swift_name} is missing")
                self.assertEqual(py[py_name], swift[swift_name],
                                 f"make_app_icon.py {py_name} and LaunchLogo.Icon.{swift_name} differ")

    def test_t_is_centred_in_the_icon(self):
        py = python_constants(ICON_SCRIPT.read_text(encoding="utf-8"))
        self.assertEqual((py["LEFT"] + py["RIGHT"]) / 2, 512)
        self.assertEqual((py["TOP"] + py["BOTTOM"]) / 2, 512)

    def test_parsers_find_values(self):
        self.assertEqual(python_constants("LEFT = 250\nS = 4  # x\n"), {"LEFT": 250.0, "S": 4.0})
        swift = "enum Icon {\n        static let left: CGFloat = 250\n    }\n"
        self.assertEqual(swift_constants(swift), {"left": 250.0})


if __name__ == "__main__":
    unittest.main()
