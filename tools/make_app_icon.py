#!/usr/bin/env python3
"""Draws the TallySeam app icon (1024x1024 PNG, opaque, full-bleed: iOS rounds the corners).

Design: a white T with stitched seams along its bar and stem, centred on teal. Rendered at 4x and
scaled down for smooth edges.

Usage: python tools/make_app_icon.py
Writes TallySeam/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png and branding/AppIcon-1024.png.
Needs Pillow.
"""
import math
import pathlib

from PIL import Image, ImageDraw

ROOT = pathlib.Path(__file__).resolve().parent.parent
S = 4  # supersampling factor
SIZE = 1024 * S
TEAL = (15, 118, 110)
WHITE = (255, 255, 255)

# The T is 524 wide and 530 tall; these put its centre at the centre of the icon.
LEFT, RIGHT = 250, 774
TOP, BOTTOM = 247, 777
BAR_HEIGHT = 130
STEM_WIDTH = 130


def p(v):
    return v * S


def round_line(d, a, b, width, color):
    d.line([a, b], fill=color, width=width)
    r = width / 2
    for (x, y) in (a, b):
        d.ellipse([x - r, y - r, x + r, y + r], fill=color)


def dashed_line(d, a, b, width, dash, gap, color):
    (x1, y1), (x2, y2) = a, b
    length = math.hypot(x2 - x1, y2 - y1)
    ux, uy = (x2 - x1) / length, (y2 - y1) / length
    t = 0.0
    while t < length:
        e = min(t + dash, length)
        round_line(d, (x1 + ux * t, y1 + uy * t), (x1 + ux * e, y1 + uy * e), width, color)
        t += dash + gap


def draw():
    img = Image.new("RGB", (SIZE, SIZE), TEAL)
    d = ImageDraw.Draw(img)

    # A white T (bar and stem) with stitched seams running along the middle of each.
    bar_bottom = TOP + BAR_HEIGHT
    stem_left = 512 - STEM_WIDTH / 2
    stem_right = 512 + STEM_WIDTH / 2
    d.rounded_rectangle([p(LEFT), p(TOP), p(RIGHT), p(bar_bottom)], radius=p(34), fill=WHITE)
    d.rounded_rectangle([p(stem_left), p(TOP), p(stem_right), p(BOTTOM)], radius=p(34), fill=WHITE)
    seam_y = TOP + BAR_HEIGHT / 2
    dashed_line(d, (p(LEFT + 35), p(seam_y)), (p(RIGHT - 35), p(seam_y)), p(18), p(46), p(34), TEAL)
    dashed_line(d, (p(512), p(bar_bottom + 30)), (p(512), p(BOTTOM - 30)), p(18), p(46), p(34), TEAL)

    return img.resize((1024, 1024), Image.LANCZOS)


def main():
    icon = draw()
    targets = [ROOT / "TallySeam/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png",
               ROOT / "branding/AppIcon-1024.png"]
    for t in targets:
        t.parent.mkdir(parents=True, exist_ok=True)
        icon.save(t, "PNG", optimize=True)
        print("wrote", t.relative_to(ROOT))


if __name__ == "__main__":
    main()
