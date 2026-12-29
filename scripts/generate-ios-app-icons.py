#!/usr/bin/env python3
"""Draw the TypeX mark, a sound wave that ends in a text cursor, and write every
iPhone asset made from it: the app icon (light, dark, tinted), the two layers
the app and the keyboard show, and the README image.

The shapes below are the master; edit them here, not in the generated files.

Requires Pillow:  python3 -m venv /tmp/icons && /tmp/icons/bin/pip install pillow
Run:              /tmp/icons/bin/python scripts/generate-ios-app-icons.py
"""

import json
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "iOS/App/Assets.xcassets"
KEYBOARD = ROOT / "iOS/Keyboard/Assets.xcassets"
README_ICON = ROOT / "docs/images/typex-icon.svg"

# Rounded rectangles (x, y, width, height, radius) in a 256 x 256 box.
BOX = 256
WAVE = [(6, 80, 34, 96, 17), (56, 36, 34, 184, 17), (106, 66, 34, 124, 17)]
CURSOR = [(189, 12, 28, 232, 0), (156, 12, 94, 28, 14), (156, 216, 94, 28, 14)]

PAPER, TEAL, TEAL_BRIGHT = "#FAF7F0", "#0B4F4C", "#0B857C"
NIGHT, MINT = "#0A2928", "#4FD1C0"

N = 1024
SS = 4
ICON_SCALE = 0.64


def rects(shapes, fill):
    return "".join(
        f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}"/>' for x, y, w, h, r in shapes
    )


def mark_svg(shapes, fill):
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="{BOX}" height="{BOX}" viewBox="0 0 {BOX} {BOX}">{rects(shapes, fill)}</svg>\n'


def icon_svg(background, wave, cursor):
    k = N * ICON_SCALE / BOX
    offset = N * (1 - ICON_SCALE) / 2
    return (
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{N}" height="{N}" viewBox="0 0 {N} {N}">'
        f'<rect width="{N}" height="{N}" rx="230" fill="{background}"/>'
        f'<g transform="translate({offset:g} {offset:g}) scale({k:g})">{rects(WAVE, wave)}{rects(CURSOR, cursor)}</g></svg>\n'
    )


def icon_png(background, wave, cursor):
    size = N * SS
    image = Image.new("RGBA", (size, size), background or (0, 0, 0, 0))
    draw = ImageDraw.Draw(image)
    k = size * ICON_SCALE / BOX
    offset = size * (1 - ICON_SCALE) / 2
    for shapes, fill in ((WAVE, wave), (CURSOR, cursor)):
        for x, y, w, h, r in shapes:
            box = [round(offset + v * k) for v in (x, y, x + w, y + h)]
            draw.rounded_rectangle([box[0], box[1], box[2] - 1, box[3] - 1], round(r * k), fill=fill)
    image = image.resize((N, N), Image.LANCZOS)
    # The store rejects icons with an alpha channel; only the tinted one needs it.
    return image.convert("RGB") if background else image


def write_json(path, value):
    path.write_text(json.dumps(value, indent=2, ensure_ascii=False) + "\n")


def entry(filename, appearance=None, **rest):
    value = {"filename": filename, "idiom": "universal", **rest}
    if appearance:
        value["appearances"] = [{"appearance": "luminosity", "value": appearance}]
    return value


def write_app_icon():
    folder = APP / "AppIcon.appiconset"
    files = [
        ("AppIcon.png", icon_png(PAPER, TEAL, TEAL_BRIGHT), None),
        ("AppIcon-DarkAppearance.png", icon_png(NIGHT, PAPER, MINT), "dark"),
        # iOS keeps only the luminance here and adds its own background.
        ("AppIcon-Tinted.png", icon_png(None, "#FFFFFF", "#B4B4B4"), "tinted"),
    ]
    for filename, image, _ in files:
        image.save(folder / filename, optimize=True)
    images = [entry(filename, appearance, platform="ios", size="1024x1024") for filename, _, appearance in files]
    write_json(folder / "Contents.json", {"images": images, "info": {"author": "xcode", "version": 1}})


def write_layer(catalog, name, files, rendering):
    """The set names are upstream's, so the views that show them merge cleanly."""
    folder = catalog / f"{name}.imageset"
    for filename, svg, _ in files:
        (folder / filename).write_text(svg)
    write_json(folder / "Contents.json", {
        "images": [entry(filename, appearance) for filename, _, appearance in files],
        "info": {"author": "xcode", "version": 1},
        "properties": {"preserves-vector-representation": True, "template-rendering-intent": rendering},
    })


def main():
    write_app_icon()
    for catalog in (APP, KEYBOARD):
        write_layer(catalog, "MarkGlyph", [("mark-glyph.svg", mark_svg(WAVE, "#000000"), None)], "template")
        write_layer(catalog, "MarkDot", [
            ("mark-dot.svg", mark_svg(CURSOR, TEAL_BRIGHT), None),
            ("mark-dot-dark.svg", mark_svg(CURSOR, MINT), "dark"),
        ], "original")
    README_ICON.write_text(icon_svg(PAPER, TEAL, TEAL_BRIGHT))


if __name__ == "__main__":
    main()
