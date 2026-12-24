#!/usr/bin/env python3
"""Checks that the repository is ready for an App Store submission.

Run from the repository root: python3 tools/check_app_store.py [--site-only | --release] [--root PATH]
Standard library only; works on Windows and macOS. Problems are printed as GitHub Actions
annotations and the script exits 1. It checks:

1. App Store metadata in appstore/metadata/en-US/*.txt (App Store Connect field limits) and
   appstore/review_notes.txt.
2. Screenshots in appstore/screenshots/en-US/iPhone-6.9 (1320x2868), iPhone-6.3 (1206x2622) and
   Apple-Watch (422x514):
   PNG, no alpha, 1 to 10 per size. Missing or empty folders are allowed, with a notice, except
   with --release (run before submitting), where they are errors.
3. The privacy manifests, one for each signed part (the app, the widgets, the Share extension, the
   Apple Watch app and its complications): no tracking, no collected data, and an approved reason
   for every required-reason API that the code compiled into that part uses. The embedded parts may
   declare nothing they do not use.
4. Export compliance: ITSAppUsesNonExemptEncryption stays NO, there are no Swift packages, and no
   part imports a crypto library other than Apple's. If this check fails, redo the export
   compliance analysis before changing it.
5. The public website in site/: required pages, no scripts, no outside resources, working
   relative links, and the privacy and support pages say what they must.

With --site-only it checks only the website (used by .github/workflows/pages.yml). With --release
it also requires the screenshots (see docs/APP_STORE_SUBMISSION.md).
"""

from __future__ import annotations

import argparse
import plistlib
import re
import struct
import sys
from pathlib import Path

TITLE = "App Store readiness"

SITE_URL = "https://aravindmarri.github.io/TallySeam/"
PRIVACY_URL = SITE_URL + "privacy.html"
SUPPORT_URL = SITE_URL + "support.html"

# ---------------------------------------------------------------------------
# 1. Metadata
# ---------------------------------------------------------------------------

REQUIRED_FIELDS = ("name", "subtitle", "keywords", "promotional_text", "description",
                   "support_url", "privacy_url", "copyright")
OPTIONAL_FIELDS = ("release_notes", "marketing_url")
# Character limits from App Store Connect (keywords and review notes are counted in bytes).
CHAR_LIMITS = {"name": 30, "subtitle": 30, "promotional_text": 170, "description": 4000,
               "release_notes": 4000}
KEYWORDS_MAX_BYTES = 100
REVIEW_NOTES_MAX_BYTES = 4000
SINGLE_LINE = ("name", "subtitle", "keywords", "support_url", "privacy_url", "marketing_url", "copyright")
EXPECTED_URLS = {"support_url": SUPPORT_URL, "privacy_url": PRIVACY_URL, "marketing_url": SITE_URL}
# Words App Review rejects in metadata (guideline 2.3.10) or that point at other platforms.
FORBIDDEN_WORDS = re.compile(r"android|google play|ios beta", re.I)
EMAIL = re.compile(r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+")
COPYRIGHT = re.compile(r"^(19|20)\d{2}(-(19|20)\d{2})? \S.*$")


def read_text_file(path: Path, problems: list[str]) -> str | None:
    """Reads a UTF-8 metadata file and drops its single final newline (which is not counted)."""
    data = path.read_bytes()
    if data.startswith(b"\xef\xbb\xbf"):
        problems.append(f"{path.as_posix()}: starts with a byte order mark; save as UTF-8 without BOM")
        return None
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as error:
        problems.append(f"{path.as_posix()}: not valid UTF-8 ({error})")
        return None
    text = text.replace("\r\n", "\n")
    if not text.endswith("\n"):
        problems.append(f"{path.as_posix()}: must end with a single newline")
        return text
    text = text[:-1]
    if text.endswith("\n"):
        problems.append(f"{path.as_posix()}: has blank lines at the end; end it with a single newline")
    return text


def check_field(field: str, value: str, label: str) -> list[str]:
    problems: list[str] = []
    if field in SINGLE_LINE and "\n" in value:
        problems.append(f"{label}: must be a single line")
    if value != value.strip():
        problems.append(f"{label}: has leading or trailing spaces")
    if field == "name" and not 2 <= len(value) <= 30:
        problems.append(f"{label}: is {len(value)} characters; the name must be 2-30")
    elif field in CHAR_LIMITS and len(value) > CHAR_LIMITS[field]:
        problems.append(f"{label}: is {len(value)} characters; the limit is {CHAR_LIMITS[field]}")
    if field in REQUIRED_FIELDS and not value.strip():
        problems.append(f"{label}: is empty")
    if field == "keywords":
        size = len(value.encode("utf-8"))
        if size > KEYWORDS_MAX_BYTES:
            problems.append(f"{label}: is {size} bytes; the limit is {KEYWORDS_MAX_BYTES}")
        seen: set[str] = set()
        for keyword in value.split(","):
            if keyword != keyword.strip():
                problems.append(f"{label}: no spaces around commas ('{keyword}')")
            if len(keyword.strip()) < 3:
                problems.append(f"{label}: keyword '{keyword}' is shorter than 3 characters")
            if "tallyseam" in keyword.lower():
                problems.append(f"{label}: do not repeat the app name in keywords")
            if keyword.strip().lower() in seen:
                problems.append(f"{label}: keyword '{keyword.strip()}' is repeated")
            seen.add(keyword.strip().lower())
    if field == "description" and ("<" in value or ">" in value):
        problems.append(f"{label}: must not contain '<' or '>'")
    if field in EXPECTED_URLS and value != EXPECTED_URLS[field]:
        problems.append(f"{label}: must be exactly {EXPECTED_URLS[field]}")
    if field == "copyright":
        if not COPYRIGHT.match(value):
            problems.append(f"{label}: must be the year and the owner, for example '2026 Example Owner'")
        if "http" in value.lower() or "©" in value:
            problems.append(f"{label}: no URL or copyright sign; App Store Connect adds the sign")
    match = FORBIDDEN_WORDS.search(value)
    if match:
        problems.append(f"{label}: mentions '{match.group(0)}', which App Review does not allow in metadata")
    if EMAIL.search(value):
        problems.append(f"{label}: contains an email address; contact details belong in App Store Connect only")
    return problems


def check_metadata(root: Path) -> tuple[list[str], list[str]]:
    problems: list[str] = []
    notices: list[str] = []
    folder = root / "appstore" / "metadata" / "en-US"
    if not folder.is_dir():
        return [f"{folder.relative_to(root).as_posix()}/ is missing"], notices
    known = set(REQUIRED_FIELDS) | set(OPTIONAL_FIELDS)
    for path in sorted(folder.glob("*.txt")):
        if path.stem not in known:
            notices.append(f"{path.relative_to(root).as_posix()}: not a known App Store field; it is not checked")
    for field in REQUIRED_FIELDS + OPTIONAL_FIELDS:
        path = folder / f"{field}.txt"
        label = path.relative_to(root).as_posix()
        if not path.is_file():
            if field in REQUIRED_FIELDS:
                problems.append(f"{label} is missing")
            continue
        value = read_text_file(path, problems)
        if value is not None:
            problems += check_field(field, value, label)
    notes = root / "appstore" / "review_notes.txt"
    label = notes.relative_to(root).as_posix()
    if not notes.is_file():
        problems.append(f"{label} is missing")
    else:
        value = read_text_file(notes, problems)
        if value is not None:
            size = len(value.encode("utf-8"))
            if size > REVIEW_NOTES_MAX_BYTES:
                problems.append(f"{label}: is {size} bytes; the limit is {REVIEW_NOTES_MAX_BYTES}")
            if not value.strip():
                problems.append(f"{label}: is empty")
            if EMAIL.search(value):
                problems.append(f"{label}: contains an email address; contact details belong in App Store Connect only")
    return problems, notices


# ---------------------------------------------------------------------------
# 2. Screenshots
# ---------------------------------------------------------------------------

# The Apple Watch size is that of Apple Watch Ultra 3. App Store Connect wants one size for all of them.
SCREENSHOT_SIZES = {"iPhone-6.9": (1320, 2868), "iPhone-6.3": (1206, 2622), "Apple-Watch": (422, 514)}
MIN_SCREENSHOTS = 1
MAX_SCREENSHOTS = 10
SCREENSHOT_NAME = re.compile(r"^\d{2}-[a-z0-9]+(?:-[a-z0-9]+)*\.png$")
PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"


def png_info(path: Path) -> tuple[int, int, int, bool]:
    """Returns (width, height, color type, has tRNS chunk). Raises ValueError for a bad PNG."""
    with path.open("rb") as f:
        if f.read(8) != PNG_SIGNATURE:
            raise ValueError("not a PNG file")
        header = f.read(8)
        if len(header) != 8:
            raise ValueError("truncated PNG")
        length, kind = struct.unpack(">I4s", header)
        if kind != b"IHDR" or length != 13:
            raise ValueError("first chunk is not IHDR")
        width, height, _depth, color_type = struct.unpack(">IIBB", f.read(10))
        f.seek(length - 10 + 4, 1)  # rest of IHDR and its CRC
        has_trns = False
        while True:
            header = f.read(8)
            if len(header) != 8:
                raise ValueError("truncated PNG (no IEND chunk)")
            length, kind = struct.unpack(">I4s", header)
            if kind == b"tRNS":
                has_trns = True
            if kind == b"IEND":
                break
            f.seek(length + 4, 1)
    return width, height, color_type, has_trns


def check_screenshots(root: Path, release: bool = False) -> tuple[list[str], list[str]]:
    """With release=True, a size with fewer than MIN_SCREENSHOTS screenshots is an error."""
    problems: list[str] = []
    notices: list[str] = []
    base = root / "appstore" / "screenshots" / "en-US"
    for folder_name, (width, height) in SCREENSHOT_SIZES.items():
        folder = base / folder_name
        rel = f"appstore/screenshots/en-US/{folder_name}"
        files = sorted(p for p in folder.iterdir() if p.is_file()) if folder.is_dir() else []
        files = [p for p in files if not p.name.startswith(".")]  # e.g. .gitkeep
        if len(files) < MIN_SCREENSHOTS:
            message = f"{rel}/ has no screenshots yet; App Store Connect needs at least {MIN_SCREENSHOTS} per size"
            (problems if release else notices).append(message)
            continue
        if len(files) > MAX_SCREENSHOTS:
            problems.append(f"{rel}/ has {len(files)} files; App Store Connect takes at most {MAX_SCREENSHOTS}")
        for path in files:
            label = f"{rel}/{path.name}"
            if not SCREENSHOT_NAME.match(path.name):
                problems.append(f"{label}: name it NN-short-name.png (two digits, lowercase words, hyphens)")
                if path.suffix.lower() != ".png":
                    continue
            try:
                w, h, color_type, has_trns = png_info(path)
            except (ValueError, OSError, struct.error) as error:
                problems.append(f"{label}: {error}")
                continue
            if (w, h) != (width, height):
                problems.append(f"{label}: is {w}x{h}; {folder_name} screenshots must be {width}x{height}")
            if color_type in (4, 6) or has_trns:
                problems.append(f"{label}: has an alpha channel or transparency; App Store screenshots must not")
    return problems, notices


# ---------------------------------------------------------------------------
# 3. Privacy manifest
# ---------------------------------------------------------------------------

MANIFEST = Path("TallySeam/Resources/PrivacyInfo.xcprivacy")
# Each signed part: its manifest and every folder compiled into it (the sources in project.yml;
# tools/tests/test_ci_products.py compares the two). The app comes first.
PARTS = {
    "TallySeam": (MANIFEST, ("TallySeam", "Shared", "SharedUI", "SharedIntents", "SharedImport")),
    "TallySeamWidgets": (Path("TallySeamWidgets/PrivacyInfo.xcprivacy"),
                         ("TallySeamWidgets", "Shared", "SharedUI", "SharedIntents")),
    "TallySeamShare": (Path("TallySeamShare/PrivacyInfo.xcprivacy"), ("TallySeamShare", "SharedImport")),
    "TallySeamWatch": (Path("TallySeamWatch/PrivacyInfo.xcprivacy"), ("TallySeamWatch", "Shared", "SharedUI")),
    "TallySeamWatchWidgets": (Path("TallySeamWatchWidgets/PrivacyInfo.xcprivacy"),
                              ("TallySeamWatchWidgets", "Shared", "SharedUI")),
}
CATEGORY_PREFIX = "NSPrivacyAccessedAPICategory"
# Every reason code Apple defines per category (to catch typos in the manifest).
ALL_REASONS = {
    "UserDefaults": {"CA92.1", "1C8F.1", "C56D.1", "AC6B.1"},
    "DiskSpace": {"85F4.1", "E174.1", "7D9E.1", "B728.1"},
    "FileTimestamp": {"DDA9.1", "C617.1", "3B52.1", "0A2A.1"},
    "SystemBootTime": {"35F9.1", "8FFB.1", "3D61.1"},
    "ActiveKeyboards": {"3EC4.1", "54BD.1"},
}
# Reasons that fit this app's own code (no MDM, not an SDK).
APP_REASONS = {
    "UserDefaults": {"CA92.1"},
    "DiskSpace": {"E174.1", "85F4.1", "7D9E.1", "B728.1"},
    "FileTimestamp": {"C617.1", "DDA9.1", "3B52.1"},
    "SystemBootTime": {"35F9.1", "8FFB.1", "3D61.1"},
    "ActiveKeyboards": {"3EC4.1", "54BD.1"},
}
# Source patterns that use a required-reason API, matched after comments and strings are removed.
API_PATTERNS = {
    "UserDefaults": re.compile(r"\bUserDefaults\b|@AppStorage\b"),
    "DiskSpace": re.compile(r"\b(?:volumeAvailableCapacity|volumeTotalCapacity|systemFreeSize|systemSize\b"
                            r"|NSFileSystemFreeSize|NSFileSystemSize\b|statfs|statvfs|fstatfs|fstatvfs)"),
    "FileTimestamp": re.compile(r"\b(?:creationDate|modificationDate|contentModificationDate|fileModificationDate"
                                r"|attributesOfItem|f?getattrlist)|\b(?:stat|fstat|fstatat|lstat)\s*\("),
    "SystemBootTime": re.compile(r"\b(?:systemUptime|mach_absolute_time)\b"),
    "ActiveKeyboards": re.compile(r"\bactiveInputModes\b"),
}


# Defaults shared through an App Group (a suite named by "group.…" or by a constant with "group" in its name) have a
# reason of their own.
GROUP_DEFAULTS = re.compile(r'\bUserDefaults\s*\(\s*suiteName\s*:\s*(?:"group\.|[\w.]*[gG]roup)')
GROUP_DEFAULTS_REASON = "1C8F.1"
OWN_DEFAULTS = re.compile(r"\bUserDefaults\s*(?:\.\s*standard\b|\(\s*\))|@AppStorage\b")


def strip_comments_and_strings(src: str) -> str:
    """Removes // and /* */ comments and the text of string literals (keeps line breaks).

    Code inside interpolations is kept, since it can call APIs too. Handles single-line strings,
    multi-line (triple-quote) strings and raw strings with any number of # signs, single- or
    multi-line. In a raw string a backslash is plain text unless the same number of # signs
    follows it, so it cannot hide the rest of the line.
    """
    return _scan_code(src, 0, in_interpolation=False)[0]


def _string_start(src: str, i: int) -> bool:
    """True if a string literal (optionally raw, with leading # signs) starts at i."""
    k = i
    while k < len(src) and src[k] == "#":
        k += 1
    return k < len(src) and src[k] == '"'


def _scan_code(src: str, i: int, in_interpolation: bool) -> tuple[str, int]:
    """Code from i, without comments and string text. Inside an interpolation it stops at the
    unmatched ")" and returns its index."""
    out: list[str] = []
    n, depth = len(src), 0
    while i < n:
        c = src[i]
        if src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j == -1 else j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2)
            end = n if j == -1 else j + 2
            out.append("\n" * src.count("\n", i, end))
            i = end
        elif (c == '"' or c == "#") and _string_start(src, i):
            text, i = _scan_string(src, i)
            out.append(text)
        elif in_interpolation and c == "(":
            depth += 1
            out.append(c)
            i += 1
        elif in_interpolation and c == ")":
            if depth == 0:
                return "".join(out), i
            depth -= 1
            out.append(c)
            i += 1
        else:
            out.append(c)
            i += 1
    return "".join(out), i


def _scan_string(src: str, i: int) -> tuple[str, int]:
    """A string literal starting at i, as '""' plus its line breaks and interpolated code."""
    n = len(src)
    k = i
    while k < n and src[k] == "#":
        k += 1
    hashes = src[i:k]
    multiline = src.startswith('"""', k)
    j = k + 3 if multiline else k + 1
    close = ('"""' if multiline else '"') + hashes
    escape = "\\" + hashes
    kept: list[str] = []
    while j < n:
        if src.startswith(escape + "(", j):
            code, j = _scan_code(src, j + len(escape) + 1, in_interpolation=True)
            kept.append(" (" + code + ")")
            if j < n:
                j += 1  # the interpolation's closing ")"
        elif src.startswith(escape, j):
            j += len(escape)  # an escape sequence: skip the escaped character
            if j < n:
                if src[j] == "\n":
                    kept.append("\n")  # a line continuation in a multi-line string
                j += 1
        elif src.startswith(close, j):
            return '""' + "".join(kept), j + len(close)
        elif src[j] == "\n":
            if not multiline:
                break  # an unterminated single-line string ends at the line break
            kept.append("\n")
            j += 1
        else:
            j += 1
    return '""' + "".join(kept), j


def swift_files(root: Path, folders: tuple[str, ...]) -> list[Path]:
    """The Swift files in these folders, without the unit tests."""
    tests = root / "TallySeam" / "Tests"
    return [p for folder in folders for p in sorted((root / folder).rglob("*.swift")) if tests not in p.parents]


def app_swift_files(root: Path) -> list[Path]:
    """Every Swift file that is compiled into the app or one of its embedded parts."""
    folders = dict.fromkeys(folder for _, sources in PARTS.values() for folder in sources)
    return swift_files(root, tuple(folders))


def used_api_categories(root: Path, folders: tuple[str, ...]) -> dict[str, str]:
    """Category -> first place it is used, for non-test code in these folders."""
    used: dict[str, str] = {}
    for path in swift_files(root, folders):
        code = strip_comments_and_strings(path.read_text(encoding="utf-8"))
        for category, pattern in API_PATTERNS.items():
            if category in used:
                continue
            m = pattern.search(code)
            if m:
                line = code.count("\n", 0, m.start()) + 1
                used[category] = f"{path.relative_to(root).as_posix()}:{line} ({m.group(0).strip()})"
    return used


def fitting_reasons(root: Path, folders: tuple[str, ...], category: str) -> set[str]:
    """The reasons that fit how these folders use the category. Every use must be covered, so for
    UserDefaults each kind (the part's own defaults, and defaults shared through an App Group) counts."""
    if category != "UserDefaults":
        return APP_REASONS[category]
    texts = [p.read_text(encoding="utf-8") for p in swift_files(root, folders)]
    code = "\n".join(strip_comments_and_strings(text) for text in texts)
    if not any(GROUP_DEFAULTS.search(text) for text in texts):
        return APP_REASONS[category]
    return {GROUP_DEFAULTS_REASON} | (APP_REASONS[category] if OWN_DEFAULTS.search(code) else set())


def check_privacy_manifests(root: Path) -> tuple[list[str], list[str]]:
    problems: list[str] = []
    notices: list[str] = []
    for part in PARTS:
        # An embedded part that is not in the repository yet has nothing to declare.
        if part != "TallySeam" and not any((root / part).glob("*.swift")):
            continue
        p, n = check_privacy_manifest(root, part)
        problems += p
        notices += n
    return problems, notices


def check_privacy_manifest(root: Path, part: str = "TallySeam") -> tuple[list[str], list[str]]:
    problems: list[str] = []
    notices: list[str] = []
    manifest_path, folders = PARTS[part]
    who = "the app" if part == "TallySeam" else part
    path = root / manifest_path
    label = manifest_path.as_posix()
    if not path.is_file():
        return [f"{label} is missing"], notices
    try:
        with path.open("rb") as f:
            manifest = plistlib.load(f)
    except Exception as error:  # plistlib raises several types for bad input
        return [f"{label}: not a valid property list ({error})"], notices
    if not isinstance(manifest, dict):
        return [f"{label}: the top level must be a dictionary"], notices
    if manifest.get("NSPrivacyTracking") is not False:
        problems.append(f"{label}: NSPrivacyTracking must be false")
    for key in ("NSPrivacyTrackingDomains", "NSPrivacyCollectedDataTypes"):
        if manifest.get(key, []) != []:
            problems.append(f"{label}: {key} must be empty (the app collects no data and does no tracking)")
    declared: dict[str, set[str]] = {}
    entries = manifest.get("NSPrivacyAccessedAPITypes", [])
    if not isinstance(entries, list):
        problems.append(f"{label}: NSPrivacyAccessedAPITypes must be an array")
        entries = []
    for entry in entries:
        if not isinstance(entry, dict):
            problems.append(f"{label}: each NSPrivacyAccessedAPITypes entry must be a dictionary")
            continue
        full = str(entry.get("NSPrivacyAccessedAPIType", ""))
        category = full[len(CATEGORY_PREFIX):] if full.startswith(CATEGORY_PREFIX) else ""
        reasons = entry.get("NSPrivacyAccessedAPITypeReasons", [])
        if category not in ALL_REASONS:
            problems.append(f"{label}: unknown API category '{full}'")
            continue
        if category in declared:
            problems.append(f"{label}: {category} is declared twice")
        if not isinstance(reasons, list) or not reasons:
            problems.append(f"{label}: {category} has no reasons")
            reasons = []
        for reason in reasons:
            if reason not in ALL_REASONS[category]:
                problems.append(f"{label}: '{reason}' is not a reason Apple defines for {category}")
        declared.setdefault(category, set()).update(str(r) for r in reasons)
    used = used_api_categories(root, folders)
    for category, where in sorted(used.items()):
        reasons = fitting_reasons(root, folders, category)
        every = category == "UserDefaults" and len(reasons) > 1
        wanted = ("all of " if every else "one of ") + ", ".join(sorted(reasons))
        if category not in declared:
            problems.append(f"{label}: {who} uses a {category} API at {where} but the manifest does not declare "
                            f"it; add {wanted}")
        elif not (reasons <= declared[category] if every else declared[category] & reasons):
            problems.append(f"{label}: {category} is used at {where}; declare {wanted}")
    for category in sorted(set(declared) - set(used)):
        if part == "TallySeam":
            notices.append(f"{label}: {category} is declared but no use was found in app code (harmless)")
        else:
            problems.append(f"{label}: {category} is declared but {part} does not use it; remove it")
    return problems, notices


# ---------------------------------------------------------------------------
# 4. Export compliance
# ---------------------------------------------------------------------------

ENCRYPTION_KEY = re.compile(r"^\s*INFOPLIST_KEY_ITSAppUsesNonExemptEncryption:\s*(?P<value>.*?)\s*(?:#.*)?$")
IMPORT = re.compile(r"^\s*(?:@\w+(?:\([^)]*\))?\s+)*import\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)"
                    r"\s+)?(?P<module>[A-Za-z_]\w*)", re.M)
# Security is not allowed: the app does not use it, and the export compliance analysis did not
# cover it. Redo the analysis before adding it.
ALLOWED_CRYPTO = {"CryptoKit", "CommonCrypto", "LocalAuthentication"}
# Module names that suggest a crypto library; any match outside ALLOWED_CRYPTO fails.
CRYPTO_MODULE = re.compile(r"crypt|ssl|sodium|nacl|cipher|boring|tls|security|keychain", re.I)
SKIP_DIRS = {".git", "build", "DerivedData", "__pycache__", "node_modules", ".build", ".swiftpm"}


def walk_files(root: Path):
    stack = [root]
    while stack:
        folder = stack.pop()
        for child in folder.iterdir():
            if child.is_dir():
                if child.name not in SKIP_DIRS:
                    stack.append(child)
            else:
                yield child


def check_export_compliance(root: Path) -> list[str]:
    problems: list[str] = []
    redo = " (export compliance depends on this; redo the analysis before changing it)"
    project = root / "project.yml"
    if not project.is_file():
        return ["project.yml is missing"]
    values = []
    for line in project.read_text(encoding="utf-8").splitlines():
        m = ENCRYPTION_KEY.match(line)
        if m:
            values.append(m.group("value").strip("'\""))
        if re.match(r"^\s*packages:", line) or re.match(r"^\s*-?\s*package:", line):
            problems.append(f"project.yml: Swift packages are not allowed ('{line.strip()}'){redo}")
    if not values:
        problems.append(f"project.yml: INFOPLIST_KEY_ITSAppUsesNonExemptEncryption: NO is missing{redo}")
    for value in values:
        if value != "NO":
            problems.append(f"project.yml: INFOPLIST_KEY_ITSAppUsesNonExemptEncryption is '{value}', expected NO{redo}")
    for path in walk_files(root):
        if path.name in ("Package.swift", "Package.resolved"):
            problems.append(f"{path.relative_to(root).as_posix()}: Swift packages are not allowed{redo}")
    for path in app_swift_files(root):
        code = strip_comments_and_strings(path.read_text(encoding="utf-8"))
        for m in IMPORT.finditer(code):
            module = m.group("module")
            if CRYPTO_MODULE.search(module) and module not in ALLOWED_CRYPTO:
                line = code.count("\n", 0, m.start()) + 1
                problems.append(f"{path.relative_to(root).as_posix()}:{line}: imports '{module}'; only "
                                f"{', '.join(sorted(ALLOWED_CRYPTO))} may provide crypto{redo}")
    return problems


# ---------------------------------------------------------------------------
# 5. Website
# ---------------------------------------------------------------------------

SITE_FILES = ("index.html", "privacy.html", "support.html", "style.css")
ATTRIBUTE = re.compile(r"""\b(?P<attr>href|src|srcset|action|poster|data|formaction|background)\s*=\s*"""
                       r"""(?:"(?P<dq>[^"]*)"|'(?P<sq>[^']*)'|(?P<bare>[^\s>]+))""", re.I)
CSS_URL = re.compile(r"""url\(\s*['"]?(?P<url>[^'")]*)['"]?\s*\)|@import\s+['"](?P<imp>[^'"]+)['"]""", re.I)
ANCHOR_TAG = re.compile(r"<a\b[^>]*>", re.I)
EVENT_HANDLER = re.compile(r"<[^>]*\son[a-z]+\s*=", re.I)
BANNED_TAGS = re.compile(r"<\s*(script|iframe|object|embed|form|base)\b", re.I)
SCHEME = re.compile(r"^[a-z][a-z0-9+.-]*:", re.I)


def allowed_link(url: str) -> bool:
    """Outside links a page may have (plain links only, never loaded resources): the repository,
    GitHub's site policy pages (the site is hosted on GitHub Pages), Apple and the site itself."""
    m = re.match(r"^https://(?P<host>[^/?#]+)(?P<path>[^?#]*)", url, re.I)
    if not m:
        return False
    host, path = m.group("host").lower(), m.group("path")
    if host == "github.com":
        return path == "/aravindmarri" or path.startswith("/aravindmarri/")
    if host == "docs.github.com":
        # GitHub's privacy statement and terms: GitHub Pages hosts the site and keeps its own logs.
        return bool(re.match(r"^/(?:[a-z]{2}(?:-[a-z]{2})?/)?site-policy/", path, re.I))
    if host in ("apple.com", "www.apple.com", "developer.apple.com"):
        return True
    if host == "aravindmarri.github.io":
        return path == "/TallySeam" or path.startswith("/TallySeam/")
    return False


def check_relative(site: Path, page: Path, url: str, label: str) -> list[str]:
    target = re.split(r"[?#]", url, maxsplit=1)[0]
    if not target:
        return []  # same-page fragment such as "#contact"
    if target.startswith("/"):
        return [f"{label}: use a relative link instead of '{url}' (the site lives under /TallySeam/)"]
    resolved = (page.parent / target).resolve()
    if target.endswith("/"):
        resolved = resolved / "index.html"
    try:
        resolved.relative_to(site.resolve())
    except ValueError:
        return [f"{label}: link '{url}' points outside site/"]
    if not resolved.is_file():
        return [f"{label}: link '{url}' points to a file that does not exist"]
    return []


def check_url(site: Path, page: Path, url: str, label: str, plain_link: bool) -> list[str]:
    """Checks one href/src value. plain_link is True for <a href>, which loads nothing by itself."""
    lower = url.lower()
    if not url or lower.startswith("data:"):
        return []
    if lower.startswith(("mailto:", "tel:", "sms:")):
        return [f"{label}: '{lower.split(':')[0]}:' links are not allowed; do not publish personal contact details"]
    if lower.startswith("javascript:"):
        return [f"{label}: javascript: links are not allowed"]
    if url.startswith(SITE_URL):
        # The site itself, written as a full address: the page must exist.
        return check_relative(site, site / "index.html", url[len(SITE_URL):] or "./", label)
    if SCHEME.match(url) or url.startswith("//"):
        if plain_link and allowed_link(url):
            return []
        if plain_link:
            return [f"{label}: link to '{url}' is not allowed; link only to the site, github.com/aravindmarri, "
                    "GitHub's site policy pages, apple.com and developer.apple.com"]
        return [f"{label}: loads an outside resource '{url}'"]
    return check_relative(site, page, url, label)


def check_site(root: Path) -> list[str]:
    problems: list[str] = []
    site = root / "site"
    if not site.is_dir():
        return ["site/ is missing"]
    for name in SITE_FILES:
        if not (site / name).is_file():
            problems.append(f"site/{name} is missing")
    for page in sorted(p for p in site.rglob("*") if p.is_file() and p.suffix.lower() in (".html", ".htm", ".css")):
        label = page.relative_to(root).as_posix()
        text = page.read_text(encoding="utf-8")
        if EMAIL.search(text):
            problems.append(f"{label}: contains an email address; do not publish personal contact details")
        if page.suffix.lower() == ".css":
            for m in CSS_URL.finditer(text):
                url = (m.group("url") or m.group("imp") or "").strip()
                if not url or url.startswith("data:"):
                    continue
                if SCHEME.match(url) or url.startswith("//"):
                    problems.append(f"{label}: loads an outside resource '{url}'")
                else:
                    problems += check_relative(site, page, url, label)
            continue
        m = BANNED_TAGS.search(text)
        if m:
            problems.append(f"{label}: <{m.group(1).lower()}> is not allowed; the site has no scripts, frames or forms")
        if EVENT_HANDLER.search(text):
            problems.append(f"{label}: inline event handlers (on...=) are scripts and are not allowed")
        for m in CSS_URL.finditer(text):
            url = (m.group("url") or m.group("imp") or "").strip()
            if url and (SCHEME.match(url) or url.startswith("//")) and not url.startswith("data:"):
                problems.append(f"{label}: loads an outside resource '{url}'")
        anchor_spans = [t.span() for t in ANCHOR_TAG.finditer(text)]
        for m in ATTRIBUTE.finditer(text):
            attr = m.group("attr").lower()
            value = next(g for g in (m.group("dq"), m.group("sq"), m.group("bare"), "") if g is not None)
            in_anchor = any(a <= m.start() < b for a, b in anchor_spans)
            urls = [value.strip()]
            if attr == "srcset":
                urls = [part.split()[0] for part in value.split(",") if part.strip()]
            for url in urls:
                problems += check_url(site, page, url, label, plain_link=(attr == "href" and in_anchor))
    privacy = site / "privacy.html"
    if privacy.is_file():
        text = privacy.read_text(encoding="utf-8")
        if not re.search(r"data not collected|does not collect", text, re.I):
            problems.append("site/privacy.html: must say 'Data Not Collected' or that the app 'does not collect' data")
    support = site / "support.html"
    if support.is_file():
        text = support.read_text(encoding="utf-8")
        hrefs = [(m.group("dq") or m.group("sq") or m.group("bare") or "") for m in ATTRIBUTE.finditer(text)
                 if m.group("attr").lower() == "href"]
        if not any(h.split("#")[0] in ("privacy.html", "./privacy.html", PRIVACY_URL) for h in hrefs):
            problems.append("site/support.html: must link to privacy.html")
    return problems


# ---------------------------------------------------------------------------


def run(root: Path, site_only: bool = False, release: bool = False) -> tuple[list[str], list[str]]:
    problems: list[str] = []
    notices: list[str] = []
    if not site_only:
        for p, n in (check_metadata(root), check_screenshots(root, release), check_privacy_manifests(root)):
            problems += p
            notices += n
        problems += check_export_compliance(root)
    problems += check_site(root)
    return problems, notices


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Checks App Store readiness.")
    parser.add_argument("--site-only", action="store_true", help="check only the website in site/")
    parser.add_argument("--release", action="store_true",
                        help="before submitting: missing or empty screenshot folders are errors")
    parser.add_argument("--root", default=".", help="repository root (default: current folder)")
    args = parser.parse_args(argv[1:])
    if args.site_only and args.release:
        parser.error("--site-only and --release cannot be combined")
    root = Path(args.root)
    problems, notices = run(root, args.site_only, args.release)
    for n in notices:
        print(f"::notice title={TITLE}::{n}")
    for p in problems:
        print(f"::error title={TITLE}::{p}")
    if problems:
        print(f"{len(problems)} problem(s)")
        return 1
    print("Checked the website." if args.site_only else "Checked metadata, screenshots, privacy manifests, "
          "export compliance and the website.")
    print("OK")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
