"""Tests for tools/check_app_store.py and the link allowlist in tools/check_sources.py.
Every test builds its own small repository in a temporary folder. Run from the repository root:
python3 -m unittest discover -s tools/tests -v
"""

import contextlib
import io
import shutil
import struct
import sys
import tempfile
import unittest
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import check_app_store as cas  # noqa: E402
import check_sources  # noqa: E402

SITE = "https://aravindmarri.github.io/TallySeam/"

METADATA = {
    "name": "TallySeam",
    "subtitle": "Private, offline money tracker",
    "keywords": "budget,expense,receipt,spending",
    "promotional_text": "Track spending on your iPhone. No account, no ads, no tracking.",
    "description": "A private, offline money tracker.\n\nEverything stays on your iPhone.",
    "release_notes": "First App Store version.",
    "support_url": SITE + "support.html",
    "privacy_url": SITE + "privacy.html",
    "marketing_url": SITE,
    "copyright": "2026 Example Owner",
}

MANIFEST = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>NSPrivacyTracking</key><false/>
  <key>NSPrivacyTrackingDomains</key><array/>
  <key>NSPrivacyCollectedDataTypes</key><array/>
  <key>NSPrivacyAccessedAPITypes</key>
  <array>
    <dict>
      <key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryUserDefaults</string>
      <key>NSPrivacyAccessedAPITypeReasons</key><array><string>CA92.1</string></array>
    </dict>
  </array>
</dict>
</plist>
"""

PROJECT = """name: TallySeam
targets:
  TallySeam:
    settings:
      base:
        INFOPLIST_KEY_ITSAppUsesNonExemptEncryption: NO
"""

PAGE = """<!DOCTYPE html>
<html lang="en">
<head><meta charset="utf-8"><title>TallySeam</title><link rel="stylesheet" href="style.css"></head>
<body>
<nav><a href="./">Home</a> <a href="privacy.html">Privacy</a> <a href="support.html#help">Support</a></nav>
<main>{body}</main>
<footer><a href="https://github.com/aravindmarri/TallySeam">Source code</a>
<a href="https://developer.apple.com/app-store/review/guidelines/">Guidelines</a></footer>
</body>
</html>
"""


def png(width, height, color_type=2, trns=False):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    out = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0))
    if trns:
        out += chunk(b"tRNS", b"\x00\x00\x00\x00\x00\x00")
    return out + chunk(b"IDAT", zlib.compress(b"")) + chunk(b"IEND", b"")


class Repo:
    """A minimal repository that passes every check."""

    def __init__(self, root: Path):
        self.root = root
        for field, value in METADATA.items():
            self.write(f"appstore/metadata/en-US/{field}.txt", value + "\n")
        self.write("appstore/review_notes.txt", "The app is offline. No sign-in is needed.\n")
        for folder, (w, h) in cas.SCREENSHOT_SIZES.items():
            self.write_bytes(f"appstore/screenshots/en-US/{folder}/01-home.png", png(w, h))
        self.write("TallySeam/Resources/PrivacyInfo.xcprivacy", MANIFEST)
        self.write("TallySeam/App/Settings.swift",
                   'import SwiftUI\nimport CryptoKit\n@AppStorage("x") var x = 1\n')
        self.write("project.yml", PROJECT)
        self.write("site/index.html", PAGE.format(body="<h1>TallySeam</h1>"))
        self.write("site/privacy.html", PAGE.format(body="<h1>Privacy</h1><p>TallySeam does not collect data.</p>"))
        self.write("site/support.html", PAGE.format(body='<h1 id="help">Support</h1>'))
        self.write("site/style.css", "body { font-family: system-ui; }\n")

    def write(self, rel, text):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8", newline="\n")

    def write_bytes(self, rel, data):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)

    def problems(self, site_only=False, release=False):
        return cas.run(self.root, site_only, release)[0]


class AppStoreTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.repo = Repo(Path(self.tmp))

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def assertProblem(self, text, site_only=False):
        problems = self.repo.problems(site_only)
        self.assertTrue(any(text in p for p in problems), f"'{text}' not in {problems}")


class GoodRepositoryTests(AppStoreTestCase):
    def test_minimal_repository_passes(self):
        self.assertEqual(self.repo.problems(), [])

    def test_main_returns_zero_and_one(self):
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cas.main(["x", "--root", self.tmp]), 0)
            self.repo.write("appstore/metadata/en-US/name.txt", "T\n")
            self.assertEqual(cas.main(["x", "--root", self.tmp]), 1)

    def test_errors_use_github_annotations(self):
        self.repo.write("appstore/metadata/en-US/name.txt", "T\n")
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            cas.main(["x", "--root", self.tmp])
        self.assertIn("::error title=App Store readiness::", out.getvalue())

    def test_missing_appstore_and_site_fail(self):
        shutil.rmtree(Path(self.tmp) / "appstore")
        shutil.rmtree(Path(self.tmp) / "site")
        self.assertProblem("appstore/metadata/en-US/ is missing")
        self.assertProblem("site/ is missing")

    def test_site_only_ignores_everything_else(self):
        shutil.rmtree(Path(self.tmp) / "appstore")
        self.assertEqual(self.repo.problems(site_only=True), [])
        with contextlib.redirect_stdout(io.StringIO()):
            self.assertEqual(cas.main(["x", "--site-only", "--root", self.tmp]), 0)


class MetadataTests(AppStoreTestCase):
    def set(self, field, value):
        self.repo.write(f"appstore/metadata/en-US/{field}.txt", value + "\n")

    def test_missing_required_file_fails(self):
        (Path(self.tmp) / "appstore/metadata/en-US/subtitle.txt").unlink()
        self.assertProblem("subtitle.txt is missing")

    def test_optional_files_may_be_missing(self):
        (Path(self.tmp) / "appstore/metadata/en-US/release_notes.txt").unlink()
        (Path(self.tmp) / "appstore/metadata/en-US/marketing_url.txt").unlink()
        self.assertEqual(self.repo.problems(), [])

    def test_name_length(self):
        self.set("name", "T")
        self.assertProblem("name must be 2-30")
        self.set("name", "x" * 31)
        self.assertProblem("name must be 2-30")
        self.set("name", "x" * 30)
        self.assertEqual(self.repo.problems(), [])

    def test_final_newline_is_not_counted(self):
        self.set("subtitle", "x" * 30)
        self.assertEqual(self.repo.problems(), [])
        self.set("subtitle", "x" * 31)
        self.assertProblem("limit is 30")

    def test_missing_final_newline_fails(self):
        self.repo.write("appstore/metadata/en-US/subtitle.txt", "Offline money tracker")
        self.assertProblem("must end with a single newline")

    def test_extra_blank_line_fails(self):
        self.repo.write("appstore/metadata/en-US/subtitle.txt", "Offline money tracker\n\n")
        self.assertProblem("blank lines at the end")

    def test_byte_order_mark_fails(self):
        self.repo.write_bytes("appstore/metadata/en-US/subtitle.txt", b"\xef\xbb\xbfOffline\n")
        self.assertProblem("byte order mark")

    def test_keyword_rules(self):
        self.set("keywords", "budget, expense")
        self.assertProblem("no spaces around commas")
        self.set("keywords", "budget,ex")
        self.assertProblem("shorter than 3")
        self.set("keywords", "budget,tallyseam")
        self.assertProblem("app name")
        self.set("keywords", "budget,budget")
        self.assertProblem("repeated")

    def test_keywords_are_counted_in_bytes(self):
        self.set("keywords", ",".join(["\u00e9t\u00e9" + str(i) for i in range(17)]))
        self.assertProblem("bytes; the limit is 100")

    def test_promotional_text_limit(self):
        self.set("promotional_text", "x" * 171)
        self.assertProblem("limit is 170")

    def test_description_rules(self):
        self.set("description", "x" * 4001)
        self.assertProblem("limit is 4000")
        self.set("description", "Use <b>bold</b>")
        self.assertProblem("'<' or '>'")

    def test_release_notes_limit(self):
        self.set("release_notes", "x" * 4001)
        self.assertProblem("limit is 4000")

    def test_review_notes_are_counted_in_bytes(self):
        self.repo.write("appstore/review_notes.txt", "\u00e9" * 2001 + "\n")
        self.assertProblem("bytes; the limit is 4000")

    def test_review_notes_required(self):
        (Path(self.tmp) / "appstore/review_notes.txt").unlink()
        self.assertProblem("review_notes.txt is missing")

    def test_urls_must_match_the_site(self):
        self.set("support_url", "http://aravindmarri.github.io/TallySeam/support.html")
        self.assertProblem("must be exactly " + SITE + "support.html")
        self.set("support_url", SITE + "support.html")
        self.set("privacy_url", "https://example.com/privacy")
        self.assertProblem("must be exactly " + SITE + "privacy.html")
        self.set("privacy_url", SITE + "privacy.html")
        self.set("marketing_url", SITE + "index.html")
        self.assertProblem("must be exactly " + SITE)

    def test_copyright_format(self):
        self.set("copyright", "Example Owner")
        self.assertProblem("year and the owner")
        self.set("copyright", "\u00a9 2026 Example Owner")
        self.assertProblem("copyright sign")

    def test_other_platforms_are_not_mentioned(self):
        self.set("description", "Also on Android.")
        self.assertProblem("Android")
        self.set("description", "Get it on Google Play.")
        self.assertProblem("Google Play")
        self.set("promotional_text", "Join the iOS beta.")
        self.assertProblem("iOS beta")

    def test_email_address_fails(self):
        self.set("description", "Write to someone@example.com for help.")
        self.assertProblem("email address")

    def test_single_line_fields(self):
        self.set("subtitle", "Private\nmoney")
        self.assertProblem("single line")


class ScreenshotTests(AppStoreTestCase):
    folder = "appstore/screenshots/en-US/iPhone-6.9"

    def test_wrong_size_fails(self):
        self.repo.write_bytes(f"{self.folder}/02-budgets.png", png(1206, 2622))
        self.assertProblem("must be 1320x2868")

    def test_alpha_channel_fails(self):
        self.repo.write_bytes(f"{self.folder}/02-budgets.png", png(1320, 2868, color_type=6))
        self.assertProblem("alpha")
        self.repo.write_bytes(f"{self.folder}/02-budgets.png", png(1320, 2868, color_type=4))
        self.assertProblem("alpha")

    def test_transparency_chunk_fails(self):
        self.repo.write_bytes(f"{self.folder}/02-budgets.png", png(1320, 2868, trns=True))
        self.assertProblem("alpha")

    def test_more_than_ten_fails(self):
        for i in range(2, 12):
            self.repo.write_bytes(f"{self.folder}/{i:02d}-shot.png", png(1320, 2868))
        self.assertProblem("at most 10")

    def test_bad_name_fails(self):
        self.repo.write_bytes(f"{self.folder}/Home Screen.png", png(1320, 2868))
        self.assertProblem("NN-short-name.png")

    def test_not_a_png_fails(self):
        self.repo.write_bytes(f"{self.folder}/02-budgets.png", b"not an image")
        self.assertProblem("not a PNG")

    def test_empty_and_missing_folders_are_notices_only(self):
        shutil.rmtree(Path(self.tmp) / "appstore/screenshots")
        problems, notices = cas.run(Path(self.tmp))
        self.assertEqual(problems, [])
        self.assertTrue(any("no screenshots yet" in n for n in notices))

    def test_release_requires_screenshots_for_every_size(self):
        self.assertEqual(cas.MIN_SCREENSHOTS, 1)
        self.assertEqual(self.repo.problems(release=True), [])
        # An empty folder (a hidden file such as .gitkeep does not count) and a missing folder.
        (Path(self.tmp) / f"{self.folder}/01-home.png").unlink()
        self.repo.write(f"{self.folder}/.gitkeep", "")
        shutil.rmtree(Path(self.tmp) / "appstore/screenshots/en-US/iPhone-6.3")
        problems = self.repo.problems(release=True)
        self.assertTrue(any("iPhone-6.9/ has no screenshots yet" in p for p in problems), problems)
        self.assertTrue(any("iPhone-6.3/ has no screenshots yet" in p for p in problems), problems)
        shutil.rmtree(Path(self.tmp) / "appstore/screenshots/en-US/Apple-Watch")
        self.assertTrue(any("Apple-Watch/ has no screenshots yet" in p for p in self.repo.problems(release=True)))
        self.assertEqual(self.repo.problems(), [], "without --release they are notices")

    def test_release_flag_on_the_command_line(self):
        shutil.rmtree(Path(self.tmp) / "appstore/screenshots")
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(cas.main(["x", "--root", self.tmp]), 0)
            self.assertEqual(cas.main(["x", "--release", "--root", self.tmp]), 1)
        self.assertIn("::error title=App Store readiness::appstore/screenshots/en-US/iPhone-6.9/ has no screenshots",
                      out.getvalue())

    def test_real_compressed_png_is_read(self):
        # A real 4x4 RGB image, to make sure the reader copes with actual image data.
        raw = b"".join(b"\x00" + b"\x10\x20\x30" * 4 for _ in range(4))
        def chunk(kind, data):
            return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
        data = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 4, 4, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
        path = Path(self.tmp) / "x.png"
        path.write_bytes(data)
        self.assertEqual(cas.png_info(path), (4, 4, 2, False))


class PrivacyManifestTests(AppStoreTestCase):
    def manifest(self, text):
        self.repo.write("TallySeam/Resources/PrivacyInfo.xcprivacy", text)

    def code(self, text, rel="TallySeam/Services/Thing.swift"):
        self.repo.write(rel, text)

    def test_tracking_must_be_false(self):
        self.manifest(MANIFEST.replace("<key>NSPrivacyTracking</key><false/>", "<key>NSPrivacyTracking</key><true/>"))
        self.assertProblem("NSPrivacyTracking must be false")

    def test_collected_data_must_be_empty(self):
        self.manifest(MANIFEST.replace("<key>NSPrivacyCollectedDataTypes</key><array/>",
                                       "<key>NSPrivacyCollectedDataTypes</key><array><dict/></array>"))
        self.assertProblem("NSPrivacyCollectedDataTypes must be empty")

    def test_invalid_plist_fails(self):
        self.manifest("<plist><dict>")
        self.assertProblem("not a valid property list")

    def test_undeclared_category_fails(self):
        self.code("import Foundation\nlet up = ProcessInfo.processInfo.systemUptime\n")
        self.assertProblem("uses a SystemBootTime API at TallySeam/Services/Thing.swift:2")

    def test_disk_space_needs_a_reason(self):
        self.code("let k = URLResourceKey.volumeAvailableCapacityKey\n")
        self.assertProblem("DiskSpace")

    def test_file_timestamp_needs_a_reason(self):
        self.code("let a = try FileManager.default.attributesOfItem(atPath: p)\n")
        self.assertProblem("FileTimestamp")

    def test_user_defaults_without_declaration_fails(self):
        self.manifest(MANIFEST.replace("NSPrivacyAccessedAPICategoryUserDefaults", "NSPrivacyAccessedAPICategoryDiskSpace")
                      .replace("CA92.1", "E174.1"))
        self.assertProblem("uses a UserDefaults API")

    def test_reason_that_does_not_fit_the_app_fails(self):
        self.manifest(MANIFEST.replace("CA92.1", "1C8F.1"))
        self.assertProblem("declare one of CA92.1")

    def test_unknown_reason_code_fails(self):
        self.manifest(MANIFEST.replace("CA92.1", "CA92.9"))
        self.assertProblem("not a reason Apple defines")

    def test_comments_strings_and_tests_are_ignored(self):
        self.code('// systemUptime\n/* mach_absolute_time() */\nlet s = "activeInputModes \\(x)"\n')
        self.code("let t = ProcessInfo.processInfo.systemUptime\n", rel="TallySeam/Tests/UptimeTests.swift")
        self.assertEqual(self.repo.problems(), [])

    def test_code_inside_string_interpolation_is_checked(self):
        self.code('let s = "uptime \\(ProcessInfo.processInfo.systemUptime)"\n')
        self.assertProblem("SystemBootTime")

    def test_code_inside_multiline_string_interpolation_is_checked(self):
        self.code('let s = """\n  uptime \\(ProcessInfo.processInfo.systemUptime)\n  """\n')
        self.assertProblem("uses a SystemBootTime API at TallySeam/Services/Thing.swift:2")
        self.code('let s = """\n  systemUptime \\(f("mach_absolute_time"))\n  """\n')
        self.assertEqual(self.repo.problems(), [], "text in the string and in a nested string is ignored")

    def test_raw_strings(self):
        # A backslash in a raw string is plain text, so the code after the string is still checked.
        self.code('let p = #"C:\\temp\\"#; let up = ProcessInfo.processInfo.systemUptime\n')
        self.assertProblem("uses a SystemBootTime API at TallySeam/Services/Thing.swift:1")
        self.code('let p = ##"a "# b \\"##; let up = ProcessInfo.processInfo.systemUptime\n')
        self.assertProblem("Thing.swift:1")
        self.code('let p = #"""\n  a \\ """ b\n  """#\nlet up = ProcessInfo.processInfo.systemUptime\n')
        self.assertProblem("Thing.swift:4")
        # Raw interpolation needs the same number of # signs; a plain \( ) is text.
        self.code('let s = #"\\#(ProcessInfo.processInfo.systemUptime)"#\n')
        self.assertProblem("SystemBootTime")
        self.code('let s = #"systemUptime \\(mach_absolute_time())"#\n')
        self.assertEqual(self.repo.problems(), [])

    def test_strip_comments_and_strings(self):
        strip = cas.strip_comments_and_strings
        self.assertEqual(strip('a = "x \\(f("y")) z" + b'), 'a = "" (f("")) + b')
        self.assertEqual(strip('a = """\nx \\(g)\n"""\nb'), 'a = ""\n (g)\n\nb')
        self.assertEqual(strip('a = #"\\"# + b'), 'a = "" + b')
        self.assertEqual(strip('a = ##"x"#y"## + b'), 'a = "" + b')
        self.assertEqual(strip('a = #"\\#(c) \\(d)"# + b'), 'a = "" (c) + b')
        self.assertEqual(strip('#if DEBUG\na = "\\"q" // c\n#endif'), '#if DEBUG\na = "" \n#endif')

    def test_declared_but_unused_is_a_notice(self):
        self.manifest(MANIFEST.replace("</array>\n</dict>\n</plist>", """  <dict>
      <key>NSPrivacyAccessedAPIType</key><string>NSPrivacyAccessedAPICategoryFileTimestamp</string>
      <key>NSPrivacyAccessedAPITypeReasons</key><array><string>C617.1</string></array>
    </dict>
  </array>
</dict>
</plist>"""))
        problems, notices = cas.run(Path(self.tmp))
        self.assertEqual(problems, [])
        self.assertTrue(any("FileTimestamp is declared" in n for n in notices))


class EmbeddedPartManifestTests(AppStoreTestCase):
    """The widgets, the Share extension, the watch app and its complications each have a manifest of their own."""

    NOTHING_USED = MANIFEST[:MANIFEST.index("  <array>")] + "  <array/>\n</dict>\n</plist>\n"

    def add(self, part, code="import WidgetKit\n", manifest=None):
        self.repo.write(f"{part}/{part}.swift", code)
        if manifest != "":
            self.repo.write(f"{part}/PrivacyInfo.xcprivacy", manifest or self.NOTHING_USED)

    def test_every_part_with_a_manifest_passes(self):
        for part in cas.PARTS:
            if part != "TallySeam":
                self.add(part)
        self.assertEqual(self.repo.problems(), [])

    def test_a_part_without_a_manifest_fails(self):
        for part in cas.PARTS:
            if part != "TallySeam":
                self.add(part, manifest="")
                self.assertProblem(f"{part}/PrivacyInfo.xcprivacy is missing")

    def test_tracking_in_a_part_fails(self):
        self.add("TallySeamShare", manifest=self.NOTHING_USED.replace("<false/>", "<true/>"))
        self.assertProblem("TallySeamShare/PrivacyInfo.xcprivacy: NSPrivacyTracking must be false")

    def test_code_shared_with_a_part_counts_for_it_and_for_the_app(self):
        self.add("TallySeamShare")
        self.repo.write("SharedImport/Store.swift", "let d = try url.resourceValues(forKeys: [.contentModificationDateKey])\n")
        self.assertProblem("TallySeamShare/PrivacyInfo.xcprivacy: TallySeamShare uses a FileTimestamp API at SharedImport/Store.swift:1")
        self.assertProblem("TallySeam/Resources/PrivacyInfo.xcprivacy: the app uses a FileTimestamp API at SharedImport/Store.swift:1")

    def test_code_a_part_does_not_contain_is_not_its_business(self):
        self.add("TallySeamShare")
        self.add("TallySeamWatch")
        self.repo.write("SharedIntents/Capture.swift", "let up = ProcessInfo.processInfo.systemUptime\n")
        problems = self.repo.problems()
        self.assertEqual([p.split("/")[0] for p in problems], ["TallySeam"], problems)

    def test_a_part_declares_only_what_it_uses(self):
        self.add("TallySeamWidgets", manifest=MANIFEST)
        self.assertProblem("UserDefaults is declared but TallySeamWidgets does not use it; remove it")

    def test_defaults_shared_through_the_app_group_have_their_own_reason(self):
        code = 'let a = UserDefaults(suiteName: TallyGlanceStore.appGroupIdentifier)\n'
        self.add("TallySeamWidgets", code, manifest=MANIFEST)
        self.assertProblem("declare one of 1C8F.1")
        self.add("TallySeamWidgets", code, manifest=MANIFEST.replace("CA92.1", "1C8F.1"))
        self.assertEqual(self.repo.problems(), [])
        self.add("TallySeamWidgets", code + "let b = UserDefaults.standard\n", manifest=MANIFEST.replace("CA92.1", "1C8F.1"))
        self.assertProblem("declare all of 1C8F.1, CA92.1")
        self.add("TallySeamWidgets", 'let a = UserDefaults(suiteName: "group.example")\n', manifest=MANIFEST)
        self.assertProblem("declare one of 1C8F.1")

    def test_crypto_in_a_part_needs_a_new_analysis(self):
        self.add("TallySeamShare", "import OpenSSL\n")
        self.assertProblem("TallySeamShare/TallySeamShare.swift:1: imports 'OpenSSL'")


class ExportComplianceTests(AppStoreTestCase):
    def test_encryption_key_must_stay_no(self):
        self.repo.write("project.yml", PROJECT.replace(": NO", ": YES"))
        self.assertProblem("expected NO")

    def test_encryption_key_must_be_present(self):
        self.repo.write("project.yml", "name: TallySeam\n")
        self.assertProblem("is missing")

    def test_packages_are_not_allowed(self):
        self.repo.write("project.yml", PROJECT + "packages:\n  Thing:\n    url: x\n")
        self.assertProblem("Swift packages are not allowed")

    def test_package_files_are_not_allowed(self):
        self.repo.write("Vendor/Package.swift", "// swift-tools-version:5.9\n")
        self.assertProblem("Vendor/Package.swift")
        self.repo.write("Package.resolved", "{}\n")
        self.assertProblem("Package.resolved")

    def test_third_party_crypto_import_fails(self):
        for module in ("OpenSSL", "Sodium", "CryptoSwift", "Crypto"):
            self.repo.write("TallySeam/Services/Cipher.swift", f"@preconcurrency import {module}\n")
            self.assertProblem(f"imports '{module}'")

    def test_apple_crypto_imports_pass(self):
        self.repo.write("TallySeam/Services/Cipher.swift",
                        "import CryptoKit\nimport CommonCrypto\nimport LocalAuthentication\n")
        self.assertEqual(self.repo.problems(), [])

    def test_security_import_needs_a_new_analysis(self):
        # The export compliance analysis did not cover the Security framework.
        self.repo.write("TallySeam/Services/Keys.swift", "import Foundation\nimport Security\n")
        self.assertProblem("TallySeam/Services/Keys.swift:2: imports 'Security'")
        self.assertProblem("redo the analysis before changing it")

    def test_crypto_import_in_tests_is_ignored(self):
        self.repo.write("TallySeam/Tests/CipherTests.swift", "import CryptoSwift\n")
        self.assertEqual(self.repo.problems(), [])


class SiteTests(AppStoreTestCase):
    def page(self, name, body):
        self.repo.write(f"site/{name}", PAGE.format(body=body))

    def test_missing_page_fails(self):
        (Path(self.tmp) / "site/support.html").unlink()
        self.assertProblem("site/support.html is missing", site_only=True)

    def test_script_tag_fails(self):
        self.page("index.html", "<script>alert(1)</script>")
        self.assertProblem("<script>", site_only=True)

    def test_inline_event_handler_fails(self):
        self.page("index.html", '<p onclick="go()">Hi</p>')
        self.assertProblem("event handlers", site_only=True)

    def test_outside_stylesheet_fails(self):
        self.page("index.html", '<link rel="stylesheet" href="https://fonts.example.com/a.css">')
        self.assertProblem("outside resource", site_only=True)

    def test_outside_image_fails(self):
        self.page("index.html", '<img src="https://example.com/a.png" alt="">')
        self.assertProblem("outside resource", site_only=True)

    def test_outside_css_url_fails(self):
        self.repo.write("site/style.css", "body { background: url(https://example.com/bg.png); }\n")
        self.assertProblem("outside resource", site_only=True)

    def test_link_to_another_site_fails(self):
        self.page("index.html", '<a href="https://example.com/">Elsewhere</a>')
        self.assertProblem("is not allowed", site_only=True)

    def test_link_to_someone_elses_github_fails(self):
        self.page("index.html", '<a href="https://github.com/someone/repo">Repo</a>')
        self.assertProblem("is not allowed", site_only=True)

    def test_allowed_links_pass(self):
        self.page("index.html", '<a href="https://www.apple.com/privacy/">Apple</a>'
                                '<a href="https://docs.github.com/en/site-policy/privacy-policies/x">GitHub</a>'
                                f'<a href="{SITE}support.html">Support</a>')
        self.assertEqual(self.repo.problems(site_only=True), [])

    def test_broken_relative_link_fails(self):
        self.page("index.html", '<a href="faq.html">FAQ</a>')
        self.assertProblem("does not exist", site_only=True)

    def test_broken_absolute_site_link_fails(self):
        self.page("index.html", f'<a href="{SITE}faq.html">FAQ</a>')
        self.assertProblem("does not exist", site_only=True)

    def test_root_relative_link_fails(self):
        self.page("index.html", '<a href="/privacy.html">Privacy</a>')
        self.assertProblem("relative link", site_only=True)

    def test_mailto_link_fails(self):
        self.page("support.html", '<a href="privacy.html">Privacy</a><a href="mailto:a@b.example">Mail</a>')
        self.assertProblem("personal contact details", site_only=True)

    def test_privacy_page_must_say_no_data_is_collected(self):
        self.page("privacy.html", "<h1>Privacy</h1><p>We care about privacy.</p>")
        self.assertProblem("Data Not Collected", site_only=True)

    def test_data_not_collected_wording_passes(self):
        self.page("privacy.html", "<h1>Privacy</h1><p>App Store label: Data Not Collected.</p>")
        self.assertEqual(self.repo.problems(site_only=True), [])

    def test_support_page_must_link_to_privacy(self):
        self.repo.write("site/support.html", "<!DOCTYPE html><html><body><h1>Support</h1></body></html>\n")
        self.assertProblem("must link to privacy.html", site_only=True)


class OfflineLinkAllowlistTests(unittest.TestCase):
    def line(self, url):
        return f'                Link(destination: URL(string: "{url}")!) {{'

    def test_privacy_and_support_pages_are_allowed(self):
        for url in (SITE + "privacy.html", SITE + "support.html", "https://aravindmarri.com",
                    "https://blogs.aravindmarri.com", "https://github.com/aravindmarri"):
            self.assertTrue(check_sources.ALLOWED_LINKS.match(self.line(url)), url)

    def test_other_addresses_are_not_allowed(self):
        for url in (SITE, SITE + "index.html", SITE + "privacy.html?x=1", SITE + "other/privacy.html",
                    "https://aravindmarri.github.io/Other/privacy.html", "http://aravindmarri.github.io/TallySeam/privacy.html",
                    "https://example.com/privacy.html"):
            self.assertIsNone(check_sources.ALLOWED_LINKS.match(self.line(url)), url)

    def test_only_a_link_line_is_allowed(self):
        line = f'let url = URL(string: "{SITE}privacy.html")!'
        self.assertTrue(check_sources.NETWORK_APIS.search(line))
        self.assertIsNone(check_sources.ALLOWED_LINKS.match(line))


if __name__ == "__main__":
    unittest.main()
