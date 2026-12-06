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

# The T, in icon pixels. It is 524 wide and 530 tall, centred in the icon.
# TallySeam/App/LaunchAnimation.swift draws the same T for the launch animation; keep the two in step
# (tools/tests/test_launch_logo.py checks this).
LEFT = 250
RIGHT = 774
TOP = 247
BOTTOM = 777
BAR_HEIGHT = 130
STEM_WIDTH = 130
CORNER_RADIUS = 34
# The stitched seams: round-capped dashes, cut through the T in the background colour.
SEAM_WIDTH = 18
SEAM_DASH = 46
SEAM_GAP = 34
BAR_SEAM_INSET = 35  # from each end of the bar
STEM_SEAM_INSET = 30  # from the bottom of the bar and the bottom of the stem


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
    d.rounded_rectangle([p(LEFT), p(TOP), p(RIGHT), p(bar_bottom)], radius=p(CORNER_RADIUS), fill=WHITE)
    d.rounded_rectangle([p(stem_left), p(TOP), p(stem_right), p(BOTTOM)], radius=p(CORNER_RADIUS), fill=WHITE)
    seam_y = TOP + BAR_HEIGHT / 2
    dashed_line(d, (p(LEFT + BAR_SEAM_INSET), p(seam_y)), (p(RIGHT - BAR_SEAM_INSET), p(seam_y)),
                p(SEAM_WIDTH), p(SEAM_DASH), p(SEAM_GAP), TEAL)
    dashed_line(d, (p(512), p(bar_bottom + STEM_SEAM_INSET)), (p(512), p(BOTTOM - STEM_SEAM_INSET)),
                p(SEAM_WIDTH), p(SEAM_DASH), p(SEAM_GAP), TEAL)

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
