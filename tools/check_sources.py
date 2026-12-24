#!/usr/bin/env python3
"""Windows-friendly static sanity checks for the Swift sources.

This is NOT a compiler. It catches structural mistakes that are easy to make
without Xcode: unbalanced brackets, duplicate top-level type names, and files
that would be added to the wrong target. It also fails if the app, its extensions or the
watch app use any network or iCloud API, since TallySeam must work fully offline, if an extension
uses an API that extensions may not use, and if a confirmation is not an alert with a Cancel button
(issue #18). Run: python tools/check_sources.py
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
APP = ROOT / "TallySeam"
# Everything compiled into the app's extensions or the watch app: code shared with the app, and the targets themselves.
EXTENSION_FOLDERS = ("Shared", "SharedUI", "SharedIntents", "SharedImport",
                     "TallySeamWidgets", "TallySeamShare", "TallySeamWatch", "TallySeamWatchWidgets")
PAIRS = {")": "(", "]": "[", "}": "{"}


def strip_strings_and_comments(src: str) -> str:
    """Remove comments and string literal contents (keeping interpolations' structure out)."""
    out, i, n = [], 0, len(src)
    while i < n:
        if src.startswith("//", i):
            j = src.find("\n", i)
            i = n if j == -1 else j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2)
            i = n if j == -1 else j + 2
        elif src.startswith('"""', i):
            j = src.find('"""', i + 3)
            i = n if j == -1 else j + 3
            out.append('""')
        elif src[i] == '"':
            j = i + 1
            depth = 0
            while j < n:
                if src[j] == "\\" and j + 1 < n and src[j + 1] == "(":
                    depth += 1; j += 2; continue
                if depth and src[j] == ")":
                    depth -= 1; j += 1; continue
                if src[j] == "\\":
                    j += 2; continue
                if src[j] == '"' and depth == 0:
                    break
                if src[j] == "\n":
                    break
                j += 1
            out.append('""')
            i = j + 1
        else:
            out.append(src[i]); i += 1
    return "".join(out)


def check_balance(path: pathlib.Path, errors: list) -> None:
    code = strip_strings_and_comments(path.read_text(encoding="utf-8"))
    stack = []
    line = 1
    for ch in code:
        if ch == "\n":
            line += 1
        elif ch in "([{":
            stack.append((ch, line))
        elif ch in PAIRS:
            if not stack or stack[-1][0] != PAIRS[ch]:
                errors.append(f"{path.relative_to(ROOT)}:{line}: unexpected '{ch}'")
                return
            stack.pop()
    for ch, ln in stack:
        errors.append(f"{path.relative_to(ROOT)}:{ln}: unclosed '{ch}'")


# APIs that would let the app reach the network or sync off the device. The app must work fully offline.
NETWORK_APIS = re.compile(
    r"\b(URLSession|URLRequest|NWConnection|NWPathMonitor|CFNetwork|WKWebView|SFSafariViewController|"
    r"CKContainer|CKDatabase|NSUbiquitousKeyValueStore|ubiquityIdentityToken|openURL)\b"
    r"|\bimport\s+(Network|CloudKit|WebKit)\b|https?://")


# The only web addresses allowed: the developer's own pages on the About screen, and the hosted
# privacy policy and support pages in Settings (exactly these two pages, no other path). A SwiftUI
# Link hands the address to Safari; the app itself makes no network request.
ALLOWED_LINKS = re.compile(
    r'^\s*Link\(destination: URL\(string: "https://(aravindmarri\.com|blogs\.aravindmarri\.com|github\.com/aravindmarri'
    r'|aravindmarri\.github\.io/TallySeam/privacy\.html|aravindmarri\.github\.io/TallySeam/support\.html)"\)!\) \{$'
    # The App Store page, once there is one, printed on what is shared. It is text; the app never opens it.
    r'|^\s*static let appStore: String\? = "https://apps\.apple\.com/app/[a-z0-9-]*/?id\d+"$')


def check_offline(path: pathlib.Path, errors: list) -> None:
    """Scans every line except pure comment lines (string literals are included on purpose)."""
    for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if line.lstrip().startswith("//"):
            continue
        if NETWORK_APIS.search(line) and not ALLOWED_LINKS.match(line):
            errors.append(f"{path.relative_to(ROOT)}:{n}: network or cloud API in app code: {line.strip()}")


# An app extension has no UIApplication.shared; App Review refuses extensions that reach for it another way.
NOT_IN_EXTENSIONS = re.compile(r"\bUIApplication\s*\.\s*shared\b|\bsharedApplication\b")


def check_extension_safe(path: pathlib.Path, errors: list) -> None:
    code = strip_strings_and_comments(path.read_text(encoding="utf-8"))
    raw = path.read_text(encoding="utf-8")
    if NOT_IN_EXTENSIONS.search(code) or '"sharedApplication"' in raw:
        errors.append(f"{path.relative_to(ROOT)}: uses UIApplication.shared, which app extensions may not use")


def _closing(code: str, start: int, open_ch: str, close_ch: str) -> int:
    depth = 0
    for j in range(start, len(code)):
        if code[j] == open_ch:
            depth += 1
        elif code[j] == close_ch:
            depth -= 1
            if depth == 0:
                return j
    return -1


def dialog_problems(code: str) -> list:
    """Issue #18: on iOS 26 a confirmation dialog is a pop-up anchored to the view it is attached to, so one
    on a list or a whole screen floats away from the row and has no Cancel button. Confirmations are alerts,
    and an alert with a destructive button also has a Cancel button. `code` has strings and comments removed."""
    problems = []
    for m in re.finditer(r"\.confirmationDialog\(", code):
        problems.append((code.count("\n", 0, m.start()) + 1, "use .alert with a Cancel button, not .confirmationDialog"))
    for m in re.finditer(r"\.alert\(", code):
        args_end = _closing(code, m.end() - 1, "(", ")")
        if args_end < 0:
            continue
        rest = code[args_end + 1:]
        brace = len(rest) - len(rest.lstrip())
        if not rest[brace:].startswith("{"):
            continue
        body_start = args_end + 1 + brace
        body_end = _closing(code, body_start, "{", "}")
        body = code[body_start:body_end]
        if "role: .destructive" in body and "role: .cancel" not in body:
            problems.append((code.count("\n", 0, m.start()) + 1, "destructive alert without a Cancel button"))
    return problems


def check_dialogs(path: pathlib.Path, errors: list) -> None:
    for line, problem in dialog_problems(strip_strings_and_comments(path.read_text(encoding="utf-8"))):
        errors.append(f"{path.relative_to(ROOT)}:{line}: {problem}")


# Pictures drawn at a fixed size, the launch animation and the tokens themselves have numbers of their own.
DESIGN_EXEMPT = {"DesignTokens.swift", "LaunchAnimation.swift", "TallyMedalView.swift", "AchievementShareViews.swift",
                 "MoneyWrappedViews.swift", "WidgetPreviews.swift", "TallyRingsGraphic.swift", "DailyTallyModel.swift"}
# The spacing scale (DESIGN_SYSTEM.md), with 0, and 1 and 2 for the lines of one text.
SPACING = {"0", "1", "2", "4", "8", "12", "16", "20", "24", "32", "40", "64"}
SPACING_USE = re.compile(r"(?:\bspacing: |\.padding\((?:\.\w+, |\[[^\]]*\], )?)(\d+(?:\.\d+)?)(?=[,)])")


def design_problems(code: str) -> list:
    """The design system (DESIGN_SYSTEM.md): the app's screens use its buttons, corners and distances. `code` has strings and
    comments removed."""
    problems = []
    for pattern, problem in ((r"\.borderedProminent\b|\.buttonStyle\(\.bordered\)", "use .buttonStyle(.tally(...)), not the system's bordered buttons"),
                             (r"\bRoundedRectangle\(cornerRadius: ", "use RoundedRectangle.tally(Radius...), or SeamShape for a stitched panel")):
        for m in re.finditer(pattern, code):
            problems.append((code.count("\n", 0, m.start()) + 1, problem))
    for m in SPACING_USE.finditer(code):
        if m.group(1) not in SPACING:
            problems.append((code.count("\n", 0, m.start()) + 1, f"{m.group(1)} is not on the spacing scale"))
    return sorted(problems)


def check_design(path: pathlib.Path, errors: list) -> None:
    if path.name in DESIGN_EXEMPT or path.name.startswith("ScreenshotDemo"):
        return
    for line, problem in design_problems(strip_strings_and_comments(path.read_text(encoding="utf-8"))):
        errors.append(f"{path.relative_to(ROOT)}:{line}: {problem}")


def main() -> int:
    errors: list = []
    files = sorted(APP.rglob("*.swift"))
    for folder in EXTENSION_FOLDERS:
        found = sorted((ROOT / folder).rglob("*.swift"))
        for f in found:
            check_extension_safe(f, errors)
        files += found
    decl = re.compile(r"^(?:@\w+\s+)*(?:public |private |fileprivate |internal )?(?:final )?(struct|class|enum|protocol|actor)\s+(\w+)", re.M)
    seen: dict = {}
    for f in files:
        check_balance(f, errors)
        text = strip_strings_and_comments(f.read_text(encoding="utf-8"))
        is_test = "Tests" in f.parts
        for _, name in decl.findall(text):
            key = (name, is_test)
            if key in seen:
                errors.append(f"duplicate type '{name}' in {f.relative_to(ROOT)} and {seen[key]}")
            seen[key] = f.relative_to(ROOT)
        if not is_test:
            check_offline(f, errors)
            check_dialogs(f, errors)
            if APP in f.parents:
                check_design(f, errors)
        if is_test and "@testable import TallySeam" not in text:
            errors.append(f"{f.relative_to(ROOT)}: test file missing '@testable import TallySeam'")
    print(f"Checked {len(files)} Swift files.")
    for e in errors:
        print("ERROR", e)
    print("OK" if not errors else f"{len(errors)} problem(s)")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
