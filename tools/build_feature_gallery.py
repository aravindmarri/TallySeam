#!/usr/bin/env python3
"""Builds the feature gallery: sorted screenshots, an HTML page and a ZIP, from UI test results.

Input: folders written by `xcrun xcresulttool export attachments` (pictures and a manifest.json that
gives their names and the device), or folders with plain NAME.png files and a device.txt, such as the
Apple Watch pictures. Every picture comes from a run of TallySeam with made-up sample data; this tool
only sorts, names and describes them. It never draws or changes one. What has no picture is listed as
"Pending", and a picture of the app's own widget preview, not of the system's screen, says "Preview".

Usage, from the repository root:
  python3 tools/build_feature_gallery.py --input DIR [--input DIR ...]
      [--before DIR ...] [--pairs FILE] [--source TEXT] [--output artifacts/feature-completion]

--before   the same kind of folders from an earlier version; a picture with the same name and device
           is shown next to the new one.
--pairs    a JSON object {"new name": "earlier name"} for pictures whose names differ.
--source   where the pictures come from, for example a version and a commit.

Picture names: fc-NN-words (NN is the number in ITEMS, a letter may follow it), sc-words (Smart
Check-Ins) and vr-words (visual checks). In a name, "dark" and "largest" sort the picture, and an
ending such as "-40mm" is the size of the Apple Watch. A widget, complication or Control Center picture
counts as a preview drawn by TallySeam, unless its name has the word "system": then it is a picture of
the Home Screen, the Lock Screen, the Control Center or a watch face itself. "preview" says so for the
Share Sheet and Siri.
Output (never committed, see .gitignore): the folders in FOLDERS, index.html, and OUTPUT.zip beside it.
Standard library only.
"""

from __future__ import annotations

import argparse
import html
import json
import re
import shutil
import sys
import zipfile
from dataclasses import dataclass, field
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_app_store import png_info  # noqa: E402

FOLDERS = {
    "before": "Before",
    "after": "After",
    "light": "Light appearance",
    "dark": "Dark appearance",
    "widgets": "Widgets and Control Center",
    "apple-watch": "Apple Watch",
    "accessibility": "Largest text",
    "smart-check-ins": "Smart Check-Ins",
    "family-sharing": "Family Sharing",
    "other-features": "Other features",
}
DEVICE_ONLY = "No picture from the simulator. See the checks on a real iPhone in docs/APPLE_SETUP_REQUIRED.md."
# The pictures the review asks for: number -> (caption, folder, why it may be missing).
ITEMS = {
    1: ("Updated Home, light", "light", ""),
    2: ("Home, dark", "dark", ""),
    3: ("Monthly dashboard", "light", ""),
    4: ("Yearly dashboard", "light", ""),
    5: ("Annual financial charts", "light", ""),
    6: ("Daily Allowance, small widget", "widgets", ""),
    7: ("Daily Allowance, medium widget", "widgets", ""),
    8: ("Tally Rings widget", "widgets", ""),
    9: ("Lock Screen widgets", "widgets", DEVICE_ONLY),
    10: ("Widgets with hidden amounts", "widgets", ""),
    11: ("Widgets with App Lock", "widgets", ""),
    12: ("Widget settings", "widgets", ""),
    13: ("Apple Watch Home", "apple-watch", ""),
    14: ("Watch expense capture", "apple-watch", ""),
    15: ("Watch income capture", "apple-watch", ""),
    16: ("Watch amount keypad", "apple-watch", ""),
    17: ("Watch draft delivery", "apple-watch", ""),
    18: ("Watch complications", "apple-watch", "No picture from the simulator. See the checks on a real Apple Watch in docs/APPLE_SETUP_REQUIRED.md."),
    19: ("Watch settings on iPhone", "apple-watch", ""),
    20: ("Loan integrity checker", "other-features", ""),
    21: ("Loan integrity checker with issues", "other-features", ""),
    22: ("Investment price update", "other-features", ""),
    23: ("Updated investment portfolio", "other-features", ""),
    24: ("Share Sheet with TallySeam", "other-features", DEVICE_ONLY),
    25: ("Shared receipt review", "other-features", ""),
    26: ("Shared banking screenshot review", "other-features", ""),
    27: ("Shared statement review", "other-features", ""),
    28: ("Siri transaction capture", "other-features", DEVICE_ONLY),
    29: ("Siri confirmation", "other-features", DEVICE_ONLY),
    30: ("Control Center buttons", "widgets", DEVICE_ONLY),
    31: ("Smart Check-In popup", "smart-check-ins", ""),
    32: ("Smart Timing preferences", "smart-check-ins", ""),
    33: ("Quiet hours and weekend preferences", "smart-check-ins", ""),
    34: ("Automatic monthly review", "smart-check-ins", ""),
    35: ("Getting Started with named cards", "other-features", ""),
    36: ("Family Sharing with Copy Passphrase", "family-sharing", ""),
    37: ("Opened family snapshot", "family-sharing", ""),
    38: ("Financial Inbox with new capture sources", "other-features", ""),
    39: ("Achievement sharing", "other-features", ""),
    40: ("Tracked Net Worth", "light", ""),
    41: ("Hidden income and net worth", "light", ""),
    42: ("Subscription form with all switches visible", "light", ""),
    43: ("Largest accessibility text size", "accessibility", ""),
    44: ("Small iPhone layout", "other-features", ""),
    45: ("Money Wrapped with hidden financial information", "other-features", ""),
    46: ("Additional features", "other-features", ""),
}
# Pictures of earlier test classes that show one of the numbered items.
ALIASES = (
    (r"sc-(0[3-9]|10|changed|balances|21|locked|20-hidden-check-in)", 31),
    (r"sc-(16|17)-", 32),
    (r"sc-18-", 33),
    (r"sc-(1[1-4]|monthly|22)", 34),
    (r"vr-guide-", 35),
    (r"vr-passphrase", 36),
    (r"vr-(share|locked-achievement|celebration)", 39),
    (r"vr-(income|net-worth)", 41),
    (r"vr-switches", 42),
)
# What the system shows outside TallySeam. The first group is a stand-in unless the name says "system".
WIDGET_ITEMS = {6, 7, 8, 9, 10, 11, 18, 30}
SYSTEM_ITEMS = WIDGET_ITEMS | {24, 28, 29}
PREVIEW_NOTE = "drawn by TallySeam's own code inside the app, not a picture of the system's screen"
FAILED_NOTE = "taken in a check that failed"


@dataclass
class Picture:
    name: str
    device: str
    path: Path
    order: float = 0.0
    failed: bool = False
    item: int | None = None
    folder: str = ""
    file: str = ""
    size: tuple[int, int] = (0, 0)
    before: "Picture | None" = None
    labels: list[str] = field(default_factory=list)

    @property
    def words(self) -> list[str]:
        return self.name.lower().split("-")

    @property
    def dark(self) -> bool:
        return "dark" in self.words or self.item == 2

    @property
    def largest(self) -> bool:
        return "largest" in self.words or self.item == 43

    @property
    def preview(self) -> bool:
        if self.item in WIDGET_ITEMS:
            return "system" not in self.words
        return self.item in SYSTEM_ITEMS and bool({"preview", "previews"} & set(self.words))

    @property
    def title(self) -> str:
        return ITEMS[self.item][0] if self.item else self.detail

    @property
    def detail(self) -> str:
        """The words of the name, without its prefix and number."""
        words = [w for w in self.words if w]
        if words and words[0] in ("fc", "sc", "vr"):
            words = words[1:]
        if len(words) > 1 and re.fullmatch(r"\d+[a-z]?", words[0]):
            words = words[1:]
        text = " ".join(words)
        return text[:1].upper() + text[1:]


def slug(text: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-") or "device"


def attachment_name(human: str) -> str:
    """The attachment's own name: xcresulttool adds "_<index>_<UUID>.png" to it."""
    return re.sub(r"(?:_\d+_[0-9A-Fa-f-]{8,})?(?:\.png)?$", "", human)


def device_of(folder: Path, root: Path) -> str:
    """The first line of the nearest device.txt, else the folder's name."""
    for place in (folder, *folder.parents):
        note = place / "device.txt"
        if note.is_file():
            lines = note.read_text(encoding="utf-8").splitlines()
            if lines and lines[0].strip():
                return lines[0].strip()
        if place == root:
            break
    return folder.name


def read_pictures(root: Path) -> list[Picture]:
    if not root.is_dir():
        raise SystemExit(f"{root} is not a folder")
    found: list[Picture] = []
    exported: set[Path] = set()
    for manifest in sorted(root.rglob("manifest.json")):
        folder = manifest.parent
        for test in json.loads(manifest.read_text(encoding="utf-8")):
            for item in test.get("attachments", []):
                path = folder / item.get("exportedFileName", "")
                exported.add(path)
                if path.suffix.lower() == ".png" and path.is_file():
                    found.append(Picture(attachment_name(item.get("suggestedHumanReadableName", "") or path.stem),
                                         item.get("deviceName") or device_of(folder, root), path,
                                         float(item.get("timestamp") or 0), bool(item.get("isAssociatedWithFailure"))))
    for path in sorted(root.rglob("*.png")):
        if path not in exported:
            watch = re.fullmatch(r"(.+)-(\d\d)mm", path.stem)
            name, device = (watch[1], f"Apple Watch, {watch[2]} mm") if watch else (path.stem, device_of(path.parent, root))
            found.append(Picture(name, device, path, path.stat().st_mtime))
    return found


def newest(pictures: list[Picture]) -> dict[tuple[str, str], Picture]:
    """One picture for each name and device: the last one taken, and one from a passed check first."""
    chosen: dict[tuple[str, str], Picture] = {}
    for p in sorted(pictures, key=lambda p: (not p.failed, p.order)):
        chosen[(p.name, p.device)] = p
    return chosen


def place(p: Picture) -> None:
    """Finds the item, the folder and the honest labels of one picture."""
    m = re.match(r"fc-(\d\d)[a-z]?(?:-|$)", p.name)
    if m and int(m.group(1)) in ITEMS:
        p.item = int(m.group(1))
    else:
        p.item = next((number for pattern, number in ALIASES if re.match(pattern, p.name)), None)
    if p.item:
        p.folder = ITEMS[p.item][1]
    else:
        p.folder = "smart-check-ins" if p.name.startswith("sc-") else "other-features"
    if p.folder in ("light", "other-features"):
        if p.largest:
            p.folder = "accessibility"
        elif p.dark:
            p.folder = "dark"
    p.labels = [text for wanted, text in ((p.preview, "Preview"), (p.failed, "Failed check"),
                                          (p.dark, "Dark"), (p.largest, "Largest text")) if wanted]
    p.file = f"{slug(p.name)}--{slug(p.device)}.png"


# ---------------------------------------------------------------------------
# The page
# ---------------------------------------------------------------------------

STYLE = """
:root{color-scheme:light dark;--bg:#f3f7f5;--card:#fff;--text:#14211d;--muted:#475a53;--line:#cfdcd6;--accent:#174e43;
--soft:#dcebe5;--warn:#7a4300;--warn-soft:#fdeed8}
@media (prefers-color-scheme:dark){:root{--bg:#0d1513;--card:#16211e;--text:#e9f2ee;--muted:#abc0b8;--line:#2c3d37;
--accent:#87ddc2;--soft:#1d322b;--warn:#ffcf8f;--warn-soft:#3a2a12}}
*{box-sizing:border-box}html{scroll-behavior:smooth}
@media (prefers-reduced-motion:reduce){html{scroll-behavior:auto}}
body{margin:0;background:var(--bg);color:var(--text);font:1rem/1.55 -apple-system,BlinkMacSystemFont,"Segoe UI",system-ui,sans-serif}
.skip{position:absolute;left:-999px}.skip:focus{left:1rem;top:1rem;background:var(--accent);color:var(--bg);padding:.6rem 1rem;border-radius:.6rem}
header,main,footer{max-width:82rem;margin:auto;padding:0 1.25rem}
header{padding-top:2.75rem}h1{font-size:clamp(1.9rem,4vw,2.75rem);line-height:1.15;letter-spacing:-.02em;margin:0 0 .5rem}
h2{font-size:1.5rem;letter-spacing:-.01em;margin:3rem 0 .25rem;scroll-margin-top:1rem}h3{font-size:1rem;margin:0}
p{margin:.35rem 0;max-width:68ch}.muted,figcaption p{color:var(--muted)}
a{color:var(--accent)}a:focus-visible{outline:3px solid var(--accent);outline-offset:3px;border-radius:.4rem}
nav ul{display:flex;flex-wrap:wrap;gap:.5rem;list-style:none;padding:0;margin:1.5rem 0 0}
nav a{display:block;padding:.45rem .9rem;border:1px solid var(--line);border-radius:99px;background:var(--card);text-decoration:none;font-weight:600}
.grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(14.5rem,1fr));gap:1.25rem;margin-top:1.25rem;align-items:start}
.pairs{display:grid;grid-template-columns:repeat(auto-fill,minmax(min(30rem,100%),1fr));gap:1.25rem;margin-top:1.25rem}
figure{margin:0;padding:.9rem;background:var(--card);border:1px solid var(--line);border-radius:1.25rem}
.two{display:grid;grid-template-columns:1fr 1fr;gap:.9rem}.two p{margin:0 0 .4rem;font-weight:700}
img{display:block;width:100%;height:auto;border-radius:.8rem;border:1px solid var(--line)}
video{display:block;width:100%;max-height:36rem;border-radius:.8rem;background:#000}
figcaption{padding-top:.75rem}figcaption p{font-size:.9rem;margin:.15rem 0 0;overflow-wrap:anywhere}
.tag{display:inline-block;margin:.5rem .35rem 0 0;padding:.1rem .6rem;border-radius:99px;background:var(--soft);font-size:.8rem;font-weight:700}
.tag.warn{background:var(--warn-soft);color:var(--warn)}
.table{overflow-x:auto;margin-top:1rem}table{border-collapse:collapse;width:100%;background:var(--card);border-radius:1rem}
th,td{text-align:left;padding:.5rem .8rem;border-bottom:1px solid var(--line);vertical-align:top}
footer{padding-top:2rem;padding-bottom:3rem}
"""


def tag(text: str) -> str:
    kind = " warn" if text in ("Preview", "Pending", "Failed check") else ""
    return f'<span class="tag{kind}">{html.escape(text)}</span>'


def image(p: Picture, folder: str, prefix: str = "") -> str:
    alt = f"{prefix}{p.title}" + (f", {p.detail.lower()}" if p.item else "") + f", on {p.device}"
    if p.preview:
        alt += ", a preview"
    source = html.escape(f"{folder}/{p.file}", quote=True)
    return (f'<a href="{source}"><img src="{source}" width="{p.size[0]}" height="{p.size[1]}" loading="lazy" '
            f'alt="{html.escape(alt, quote=True)}"></a>')


def caption(p: Picture) -> str:
    number = f"{p.item:02d} " if p.item else ""
    lines = [f"<h3>{number}{html.escape(p.title)}</h3>"]
    if p.item:
        lines.append(f"<p>{html.escape(p.detail)}</p>")
    lines.append(f"<p>{html.escape(p.device)}</p>")
    if p.preview:
        lines.append(f"<p>Preview: {html.escape(PREVIEW_NOTE)}.</p>")
    if p.failed:
        lines.append(f"<p>{html.escape(FAILED_NOTE.capitalize())}.</p>")
    lines += [tag(t) for t in p.labels]
    return "<figcaption>" + "".join(lines) + "</figcaption>"


def showing(number: int, pictures: list[Picture]) -> list[Picture]:
    """The pictures of one item. Any picture at the largest text size or on the small iPhone counts for those two."""
    return [p for p in pictures if p.item == number or (number == 43 and p.largest)
            or (number == 44 and p.device.startswith("iPhone SE"))]


def status(number: int, pictures: list[Picture]) -> str:
    """What the checklist says about one item: nothing is called done without a real picture."""
    shown = showing(number, pictures)
    if not shown:
        return tag("Pending") + f"<p>{html.escape(ITEMS[number][2] or 'No picture yet.')}</p>"
    if all(p.preview for p in shown):
        return tag("Preview") + f"<p>{len(shown)}, {html.escape(PREVIEW_NOTE)}.</p>"
    return f"{len(shown)} picture{'s' if len(shown) != 1 else ''}"


def page(pictures: list[Picture], videos: list[Path], source: str) -> str:
    pairs = [p for p in pictures if p.before]
    sections: list[tuple[str, str, str]] = []
    if pairs:
        body = "".join(
            f'<figure><div class="two"><div><p>Before</p>{image(p.before, "before", "Before: ")}</div>'
            f'<div><p>After</p>{image(p, "after", "After: ")}</div></div>{caption(p)}</figure>' for p in pairs)
        sections.append(("before-after", "Before and after", f'<div class="pairs">{body}</div>'))
    for folder, title in FOLDERS.items():
        shown = [p for p in pictures if p.folder == folder]
        if shown:
            body = "".join(f"<figure>{image(p, folder)}{caption(p)}</figure>" for p in shown)
            sections.append((folder, title, f'<div class="grid">{body}</div>'))
    if videos:
        body = "".join(
            f'<figure><video controls preload="none" src="other-features/{html.escape(v.name, quote=True)}" '
            f'aria-label="Screen recording: {html.escape(v.stem.replace("-", " "), quote=True)}"></video>'
            f"<figcaption><h3>{html.escape(v.stem.replace('-', ' ').capitalize())}</h3><p>Simulator recording without sound.</p>"
            "</figcaption></figure>" for v in videos)
        sections.append(("recordings", "Screen recordings", f'<div class="grid">{body}</div>'))
    rows = "".join(f"<tr><td>{n:02d}</td><td>{html.escape(ITEMS[n][0])}</td><td>{status(n, pictures)}</td></tr>" for n in ITEMS)
    sections.append(("checklist", "Everything the review asked for",
                     '<div class="table"><table><caption class="muted">Pending: there is no picture. Preview: '
                     f"{html.escape(PREVIEW_NOTE)}.</caption><thead><tr><th scope=\"col\">No.</th><th scope=\"col\">Picture</th>"
                     f'<th scope="col">State</th></tr></thead><tbody>{rows}</tbody></table></div>'))
    links = "".join(f'<li><a href="#{key}">{html.escape(title)}</a></li>' for key, title, _ in sections)
    body = "".join(f'<section aria-labelledby="{key}"><h2 id="{key}">{html.escape(title)}</h2>{content}</section>'
                   for key, title, content in sections)
    devices = ", ".join(sorted({p.device for p in pictures})) or "none yet"
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>TallySeam feature gallery</title>
<style>{STYLE}</style>
</head>
<body>
<a class="skip" href="#pictures">Skip to the pictures</a>
<header>
<h1>TallySeam feature gallery</h1>
<p>Real screens of TallySeam in Apple's simulators, with made-up sample data. Nothing here is drawn or changed by hand.</p>
<p class="muted">{html.escape(source + ". " if source else "")}Devices: {html.escape(devices)}. Select a picture to open it in full size.</p>
<nav aria-label="Sections"><ul>{links}</ul></nav>
</header>
<main id="pictures">{body}</main>
<footer><p class="muted">This gallery is for review only. It is not part of the app.</p></footer>
</body>
</html>
"""


# ---------------------------------------------------------------------------
# Building
# ---------------------------------------------------------------------------

def build(inputs: list[Path], before: list[Path], pairs: dict[str, str], source: str, output: Path) -> list[Picture]:
    pictures = list(newest([p for folder in inputs for p in read_pictures(folder)]).values())
    earlier = newest([p for folder in before for p in read_pictures(folder)])
    for p in pictures:
        place(p)
        p.before = earlier.get((pairs.get(p.name, p.name), p.device))
        if p.before:
            p.before.item = p.item
            p.before.file = p.file  # the same file name in before/ and after/
    pictures.sort(key=lambda p: (p.item or 99, p.name, p.device))

    # Only a folder this tool made may be replaced.
    if output.exists():
        if any(output.iterdir()) and not (output / "index.html").is_file():
            raise SystemExit(f"{output} is not a gallery; choose another --output")
        shutil.rmtree(output)
    for folder in FOLDERS:
        (output / folder).mkdir(parents=True)
    for p in pictures:
        copies = [(p, p.folder)] + ([(p.before, "before"), (p, "after")] if p.before else [])
        for picture, folder in copies:
            width, height, _, _ = png_info(picture.path)  # refuses anything that is not a whole PNG
            picture.size = (width, height)
            shutil.copyfile(picture.path, output / folder / picture.file)
    videos = []
    for folder in inputs:
        for path in sorted(folder.rglob("*.mp4")):
            target = output / "other-features" / f"{slug(path.stem)}-{slug(device_of(path.parent, folder))}.mp4"
            shutil.copyfile(path, target)
            videos.append(target)
    (output / "index.html").write_text(page(pictures, videos, source), encoding="utf-8", newline="\n")

    archive = output.with_name(output.name + ".zip")
    with zipfile.ZipFile(archive, "w") as z:
        for path in sorted(output.rglob("*")):
            packed = zipfile.ZIP_DEFLATED if path.suffix == ".html" else zipfile.ZIP_STORED
            z.write(path, Path(output.name) / path.relative_to(output), packed)
    return pictures


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Builds the feature gallery from exported screenshots.")
    parser.add_argument("--input", type=Path, action="append", required=True)
    parser.add_argument("--before", type=Path, action="append", default=[])
    parser.add_argument("--pairs", type=Path)
    parser.add_argument("--source", default="")
    parser.add_argument("--output", type=Path, default=Path("artifacts/feature-completion"))
    args = parser.parse_args(argv[1:])
    pairs = json.loads(args.pairs.read_text(encoding="utf-8")) if args.pairs else {}
    pictures = build(args.input, args.before, pairs, args.source, args.output)
    pending = [n for n in ITEMS if not showing(n, pictures)]
    previews = [n for n in ITEMS if n not in pending and all(p.preview for p in showing(n, pictures))]
    print(f"{len(pictures)} pictures, {sum(1 for p in pictures if p.before)} with an earlier one beside them: {args.output}/index.html")
    print("Preview only: " + (", ".join(f"{n:02d} {ITEMS[n][0]}" for n in previews) or "none"))
    print("Pending: " + (", ".join(f"{n:02d} {ITEMS[n][0]}" for n in pending) or "none"))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
