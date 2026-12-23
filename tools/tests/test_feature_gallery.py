"""Tests for tools/build_feature_gallery.py with tiny pictures made here. Run from the repository root:
python3 -m unittest discover -s tools/tests -v
"""

import contextlib
import io
import json
import re
import struct
import sys
import tempfile
import unittest
import zipfile
import zlib
from html.parser import HTMLParser
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import build_feature_gallery as gallery  # noqa: E402

UUID = "0F1E2D3C-0000-4000-8000-00000000000"


def png(shade=0, width=2, height=4):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = b"".join(b"\x00" + bytes([shade, 90, 80]) * width for _ in range(height))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


class Page(HTMLParser):
    def __init__(self, text):
        super().__init__()
        self.images, self.links, self.ids, self.tags = [], [], [], []
        self.feed(text)

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        self.tags.append(tag)
        if tag == "img":
            self.images.append(attrs)
        if tag == "a":
            self.links.append(attrs["href"])
        if "id" in attrs:
            self.ids.append(attrs["id"])


class GalleryTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.output = self.root / "artifacts/feature-completion"

    def export(self, folder, *names, device="iPhone 17 Pro", failed=False, shade=0, time=1.0):
        """What `xcresulttool export attachments` writes for one result bundle."""
        place = self.root / folder
        place.mkdir(parents=True, exist_ok=True)
        items = []
        for i, name in enumerate(names):
            (place / f"{i}.png").write_bytes(png(shade))
            items.append({"exportedFileName": f"{i}.png", "suggestedHumanReadableName": f"{name}_0_{UUID}{i}.png",
                          "deviceName": device, "timestamp": time + i, "isAssociatedWithFailure": failed})
        (place / "manifest.json").write_text(json.dumps([{"testIdentifier": "A/test()", "attachments": items}]))
        return place

    def build(self, *inputs, before=(), pairs=None, source=""):
        self.pictures = gallery.build(list(inputs), list(before), pairs or {}, source, self.output)
        self.text = (self.output / "index.html").read_text(encoding="utf-8")
        return Page(self.text)

    def files(self, folder):
        return sorted(p.name for p in (self.output / folder).iterdir())

    def test_pictures_go_to_their_folders(self):
        page = self.build(self.export("a", "fc-01-home", "fc-02-home-dark", "fc-06-small", "fc-20-loan-dark", "fc-36-copy",
                                      "sc-05-daily-with-transactions", "vr-quick-actions-largest", "vr-bottom-bar-standard",
                                      "fc-13-today"))
        self.assertEqual(sorted(p.name for p in self.output.iterdir() if p.is_dir()), sorted(gallery.FOLDERS))
        self.assertEqual(self.files("light"), ["fc-01-home--iphone-17-pro.png"])
        self.assertEqual(self.files("dark"), ["fc-02-home-dark--iphone-17-pro.png", "fc-20-loan-dark--iphone-17-pro.png"])
        self.assertEqual(self.files("widgets"), ["fc-06-small--iphone-17-pro.png"])
        self.assertEqual(self.files("apple-watch"), ["fc-13-today--iphone-17-pro.png"])
        self.assertEqual(self.files("family-sharing"), ["fc-36-copy--iphone-17-pro.png"])
        self.assertEqual(self.files("smart-check-ins"), ["sc-05-daily-with-transactions--iphone-17-pro.png"])
        self.assertEqual(self.files("accessibility"), ["vr-quick-actions-largest--iphone-17-pro.png"])
        self.assertEqual(self.files("other-features"), ["vr-bottom-bar-standard--iphone-17-pro.png"])
        self.assertEqual(len(page.images), 9)

    def test_page_is_accessible_and_self_contained(self):
        page = self.build(self.export("a", "fc-01-home", "fc-04-year"), source="Version 2.3 <commit>")
        self.assertTrue(self.text.startswith('<!DOCTYPE html>\n<html lang="en">'))
        for image in page.images:
            self.assertIn("on iPhone 17 Pro", image["alt"])
            self.assertEqual((image["width"], image["height"]), ("2", "4"))
        for link in page.links:
            if link.startswith("#"):
                self.assertIn(link[1:], page.ids)
            else:
                self.assertTrue((self.output / link).is_file(), link)
        self.assertEqual(page.tags.count("h1"), 1)
        self.assertNotIn("script", page.tags)
        self.assertNotRegex(self.text, r"https?://")
        self.assertIn("Version 2.3 &lt;commit&gt;", self.text)

    def test_nothing_is_called_done_without_a_picture(self):
        self.build(self.export("a", "fc-01-home", "fc-09-lock-screen-preview", "fc-39-share-preview"))
        rows = re.findall(r"<tr><td>(\d\d)</td><td>[^<]*</td><td>(.*?)</td></tr>", self.text)
        states = dict(rows)
        self.assertEqual(len(rows), 46)
        self.assertEqual(states["01"], "1 picture")
        self.assertIn("Preview", states["09"])
        self.assertIn("Pending", states["28"])
        self.assertIn("checks on a real iPhone", states["28"])
        self.assertEqual(sum("Pending" in s for s in states.values()), 43)
        self.assertEqual(states["39"], "1 picture", "the preview of a share card is a screen of the app")
        self.assertIn("Preview: drawn by TallySeam&#x27;s own code", self.text)

    def test_small_iphone_and_largest_text_count_wherever_they_are(self):
        self.build(self.export("a", "fc-04-year-largest", device="iPhone SE (3rd generation)"))
        states = dict(re.findall(r"<tr><td>(\d\d)</td><td>[^<]*</td><td>(.*?)</td></tr>", self.text))
        self.assertEqual([n for n, s in states.items() if "Pending" not in s], ["04", "43", "44"])

    def test_before_and_after_pairs(self):
        after = self.export("new", "fc-01-home", "fc-04-year", shade=9)
        before = self.export("old", "home top", "fc-04-year", shade=1)
        self.build(after, before=[before], pairs={"fc-01-home": "home top"})
        self.assertEqual(self.files("before"), self.files("after"))
        self.assertEqual(len(self.files("before")), 2)
        self.assertEqual((self.output / "before/fc-01-home--iphone-17-pro.png").read_bytes(), png(1))
        self.assertEqual((self.output / "after/fc-01-home--iphone-17-pro.png").read_bytes(), png(9))
        self.assertIn("Before: Updated Home, light", self.text)

    def test_earlier_picture_of_another_device_is_no_pair(self):
        self.build(self.export("new", "fc-01-home"), before=[self.export("old", "fc-01-home", device="iPhone SE")])
        self.assertEqual(self.files("before"), [])

    def test_last_picture_wins_and_a_failed_check_says_so(self):
        self.build(self.export("a", "fc-01-home", shade=1, time=5), self.export("b", "fc-01-home", shade=2, time=9, failed=True),
                   self.export("c", "fc-03-month", failed=True))
        self.assertEqual((self.output / "light/fc-01-home--iphone-17-pro.png").read_bytes(), png(1))
        self.assertEqual([p.labels for p in self.pictures], [[], ["Failed check"]])
        self.assertIn("Taken in a check that failed.", self.text)

    def test_plain_files_use_the_device_note(self):
        folder = self.root / "watch/small"
        folder.mkdir(parents=True)
        (folder / "device.txt").write_text("Apple Watch SE 3 (40mm)\n")
        (folder / "fc-16-keypad.png").write_bytes(png())
        (folder / "tour.mp4").write_bytes(b"video")
        self.build(self.root / "watch")
        self.assertEqual(self.files("apple-watch"), ["fc-16-keypad--apple-watch-se-3-40mm.png"])
        self.assertEqual(self.files("other-features"), ["tour-apple-watch-se-3-40mm.mp4"])
        self.assertIn("<video controls", self.text)

    def test_apple_watch_pictures(self):
        """The names tools/ci_watch_screens.sh gives them: a letter after the number and the size at the end."""
        folder = self.root / "features-watch"
        folder.mkdir()
        for name in ("fc-13-watch-home-40mm", "fc-13b-watch-home-amounts-hidden-49mm", "fc-18-watch-complications-49mm"):
            (folder / f"{name}.png").write_bytes(png())
        self.build(folder)
        self.assertEqual([(p.item, p.device, p.preview) for p in self.pictures], [
            (13, "Apple Watch, 40 mm", False), (13, "Apple Watch, 49 mm", False), (18, "Apple Watch, 49 mm", True)])
        self.assertIn("Watch home amounts hidden", self.text)

    def test_widget_pictures_are_previews_unless_they_show_the_system(self):
        self.build(self.export("a", "fc-06-small", "fc-07-medium-system", "fc-24-share-sheet", "fc-30-controls"))
        self.assertEqual([p.preview for p in self.pictures], [True, False, False, True])

    def test_zip_holds_the_whole_gallery(self):
        self.build(self.export("a", "fc-01-home"))
        with zipfile.ZipFile(self.root / "artifacts/feature-completion.zip") as z:
            self.assertIsNone(z.testzip())
            names = z.namelist()
        self.assertIn("feature-completion/index.html", names)
        self.assertIn("feature-completion/light/fc-01-home--iphone-17-pro.png", names)

    def test_a_folder_that_is_no_gallery_is_kept(self):
        self.output.mkdir(parents=True)
        (self.output / "notes.txt").write_text("mine")
        with self.assertRaises(SystemExit):
            self.build(self.export("a", "fc-01-home"))
        self.assertTrue((self.output / "notes.txt").is_file())

    def test_rebuilding_leaves_nothing_old(self):
        self.build(self.export("a", "fc-01-home"))
        self.build(self.export("b", "fc-04-year"))
        self.assertEqual(self.files("light"), ["fc-04-year--iphone-17-pro.png"])

    def test_a_broken_picture_stops_the_build(self):
        place = self.export("a", "fc-01-home")
        (place / "0.png").write_bytes(b"not an image")
        with self.assertRaises(ValueError):
            self.build(place)

    def test_command_line_names_what_is_missing(self):
        place = self.export("a", "fc-01-home")
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            self.assertEqual(gallery.main(["x", "--input", str(place), "--output", str(self.output)]), 0)
        self.assertIn("Pending: 02 Home, dark", out.getvalue())

    def test_the_gallery_is_never_committed_or_shipped(self):
        self.assertIn("artifacts/", (ROOT / ".gitignore").read_text(encoding="utf-8").splitlines())
        self.assertNotIn("artifacts", (ROOT / "project.yml").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
