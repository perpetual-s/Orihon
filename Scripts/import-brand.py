#!/usr/bin/env python3
"""Bring the brand files the app uses into its asset catalog.

Writes, under App/Assets.xcassets:

- AppIcon.appiconset: the home-screen icon. The approved dimensional O (orihon-symbol.png)
  on a square, full-bleed Paper field, opaque, 1024 x 1024, with no outline or rounded
  corners of its own, since iOS masks the icon. The symbol keeps the place and scale it has
  in the brand's preview tile (orihon-app-icon-tile.svg); both are read from the brand SVGs.
- Wordmark.imageset: orihon-wordmark.svg, copied byte for byte, as a template image so the
  app draws it in ink or paper by appearance.

Brand shapes are never redrawn here: the symbol PNG is only resampled and composited, and
the wordmark SVG is copied. See docs/brand/GUIDELINES.md.

Usage:
    python3 Scripts/import-brand.py [--brand-dir docs/brand] [--assets App/Assets.xcassets]

Requires Pillow (`pip install pillow`).
"""

import argparse
import json
import re
import shutil
from pathlib import Path

from PIL import Image

ICON_SIZE = 1024
PAPER = (0xFD, 0xF7, 0xED)  # docs/brand/GUIDELINES.md, Paper
CATALOG_INFO = {"author": "xcode", "version": 1}


def view_box_size(svg_text):
    match = re.search(r'viewBox="0 0 ([\d.]+) ([\d.]+)"', svg_text)
    if not match:
        raise SystemExit("an SVG has no viewBox starting at 0 0")
    return float(match.group(1)), float(match.group(2))


def first_translation(svg_text):
    match = re.search(r'<g transform="translate\(([-\d.]+),([-\d.]+)\)">', svg_text)
    if not match:
        raise SystemExit("an SVG has no translated group around its artwork")
    return float(match.group(1)), float(match.group(2))


def paths(svg_text):
    return re.findall(r'<path d="([^"]+)"', svg_text)


def symbol_frame_in_tile(brand):
    """The symbol's rectangle in the tile's coordinates: (left, top, width, height).

    Both SVGs carry the same artwork paths, each moved by one translation. The symbol's view
    box starts where its translation puts the artwork's origin; the tile shows that artwork
    through its own translation.
    """
    symbol = (brand / "orihon-symbol.svg").read_text()
    tile = (brand / "orihon-app-icon-tile.svg").read_text()
    if paths(symbol) != paths(tile):
        raise SystemExit("the tile does not hold the same artwork as the symbol")
    symbol_dx, symbol_dy = first_translation(symbol)
    tile_dx, tile_dy = first_translation(tile)
    width, height = view_box_size(symbol)
    return tile_dx - symbol_dx, tile_dy - symbol_dy, width, height


def compose_icon(brand):
    tile_width, tile_height = view_box_size((brand / "orihon-app-icon-tile.svg").read_text())
    if tile_width != tile_height:
        raise SystemExit("the tile is not square")
    left, top, width, height = symbol_frame_in_tile(brand)
    scale = ICON_SIZE / tile_width
    symbol = Image.open(brand / "orihon-symbol.png").convert("RGBA")
    # Resampled straight onto the icon's pixel grid, so the symbol lands at its exact,
    # fractional place rather than a rounded one. The symbol is padded with transparency
    # first, so the source region may reach past its edges.
    pad = symbol.width
    padded = Image.new("RGBA", (symbol.width + 2 * pad, symbol.height + 2 * pad), (0, 0, 0, 0))
    padded.paste(symbol, (pad, pad))
    source_per_icon_x = symbol.width / (width * scale)
    source_per_icon_y = symbol.height / (height * scale)
    region = (
        pad - left * scale * source_per_icon_x,
        pad - top * scale * source_per_icon_y,
        pad + (ICON_SIZE - left * scale) * source_per_icon_x,
        pad + (ICON_SIZE - top * scale) * source_per_icon_y,
    )
    placed = padded.resize((ICON_SIZE, ICON_SIZE), Image.LANCZOS, box=region)
    icon = Image.new("RGBA", (ICON_SIZE, ICON_SIZE), PAPER + (255,))
    icon.alpha_composite(placed)
    return icon.convert("RGB")


def write_json(path, contents):
    path.write_text(json.dumps(contents, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description="Bring the brand files the app uses into its asset catalog.")
    repo = Path(__file__).resolve().parent.parent
    parser.add_argument("--brand-dir", type=Path, default=repo / "docs" / "brand")
    parser.add_argument("--assets", type=Path, default=repo / "App" / "Assets.xcassets")
    arguments = parser.parse_args()

    icon_set = arguments.assets / "AppIcon.appiconset"
    icon_set.mkdir(parents=True, exist_ok=True)
    compose_icon(arguments.brand_dir).save(icon_set / "AppIcon.png", "PNG", optimize=True)
    write_json(icon_set / "Contents.json", {
        "images": [{"filename": "AppIcon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}],
        "info": CATALOG_INFO,
    })

    wordmark_set = arguments.assets / "Wordmark.imageset"
    wordmark_set.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(arguments.brand_dir / "orihon-wordmark.svg", wordmark_set / "orihon-wordmark.svg")
    write_json(wordmark_set / "Contents.json", {
        "images": [{"filename": "orihon-wordmark.svg", "idiom": "universal"}],
        "info": CATALOG_INFO,
        "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"},
    })
    print(f"Wrote {icon_set} and {wordmark_set}")


if __name__ == "__main__":
    main()
