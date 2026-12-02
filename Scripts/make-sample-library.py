#!/usr/bin/env python3
"""Generate a synthetic manga library for manual testing.

Every page is drawn from scratch (page number, a few panel boxes), so the
output is free of copyrighted material and safe to use in screenshots.

Usage:
    python3 Scripts/make-sample-library.py SampleLibrary
    python3 Scripts/make-sample-library.py --scale 5000 ScaleLibrary

Requires Pillow 10.1 or later with WebP support (`pip install pillow`).

What the library exercises:
    Demo Manga Vol 1   WebP, zero-padded names, one wide double-spread page
    Demo Manga Vol 2   PNG, unpadded names (1.png ... 11.png) for natural ordering
    Demo Series        a shelf with two chapters (JPEG and WebP)
    Private Demo       a small book to try the lock on
    Fine Print         large pages of small text, fine lines and dot screens, for
                       judging zoom sharpness: one within the reader's zoomed-decode
                       limit, one well over it, and a wide page over it

With --scale N it instead writes N small book folders for timing the library with
many entries: tiny pages, a numbered cover each so a wrong cover is easy to spot,
English, Korean, Japanese and accented names (every other one in decomposed Unicode,
as older Mac disks store them), and modification dates spread over three years so
sorting by date has something to sort.
"""

import argparse
import os
import random
import time
import unicodedata
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

PAGE_WIDTH = 900
PAGE_HEIGHT = 1280
PAPER = (250, 248, 242)
INK = (28, 28, 30)
MARGIN = 48


def font(size):
    return ImageFont.load_default(size=size)


def draw_centered(draw, center, text, size, fill=INK):
    draw.text(center, text, font=font(size), fill=fill, anchor="mm")


def draw_panels(draw, box, rng):
    """Fill `box` with a few grey panel rectangles, like a page of comic panels."""
    left, top, right, bottom = box
    row_count = rng.choice([2, 3, 4])
    row_height = (bottom - top) / row_count
    for row in range(row_count):
        row_top = top + row * row_height + 8
        row_bottom = top + (row + 1) * row_height - 8
        split = rng.choice([None, 0.4, 0.5, 0.6])
        columns = [(left, right)] if split is None else [
            (left, left + (right - left) * split - 8),
            (left + (right - left) * split + 8, right),
        ]
        for column_left, column_right in columns:
            shade = rng.randint(205, 235)
            draw.rectangle(
                [column_left, row_top, column_right, row_bottom],
                fill=(shade, shade, shade),
                outline=INK,
                width=4,
            )


def make_page(title, number, total, seed):
    image = Image.new("RGB", (PAGE_WIDTH, PAGE_HEIGHT), PAPER)
    draw = ImageDraw.Draw(image)
    rng = random.Random(seed)
    draw_panels(draw, (MARGIN, 150, PAGE_WIDTH - MARGIN, PAGE_HEIGHT - 110), rng)
    draw_centered(draw, (PAGE_WIDTH / 2, 80), title, 44)
    # The page number sits on a paper-coloured disc so it stays readable over the panels.
    center = (PAGE_WIDTH / 2, PAGE_HEIGHT / 2)
    draw.ellipse(
        [center[0] - 190, center[1] - 190, center[0] + 190, center[1] + 190],
        fill=PAPER, outline=INK, width=6,
    )
    draw_centered(draw, center, str(number), 240)
    draw_centered(draw, (PAGE_WIDTH / 2, PAGE_HEIGHT - 60), f"page {number} of {total}", 36)
    return image


def make_cover(title, total):
    image = Image.new("RGB", (PAGE_WIDTH, PAGE_HEIGHT), (36, 52, 84))
    draw = ImageDraw.Draw(image)
    draw.rectangle(
        [MARGIN, MARGIN, PAGE_WIDTH - MARGIN, PAGE_HEIGHT - MARGIN],
        outline=PAPER, width=8,
    )
    draw_centered(draw, (PAGE_WIDTH / 2, PAGE_HEIGHT * 0.38), title, 72, fill=PAPER)
    draw_centered(draw, (PAGE_WIDTH / 2, PAGE_HEIGHT * 0.52), "COVER", 120, fill=PAPER)
    draw_centered(draw, (PAGE_WIDTH / 2, PAGE_HEIGHT - 140), f"page 1 of {total}", 36, fill=PAPER)
    return image


def make_wide_page(title, number, total):
    """A pre-joined double spread. Shapes cross the centre so the seam is easy to check."""
    width = PAGE_WIDTH * 2
    image = Image.new("RGB", (width, PAGE_HEIGHT), PAPER)
    draw = ImageDraw.Draw(image)
    draw.rectangle(
        [MARGIN, MARGIN, width - MARGIN, PAGE_HEIGHT - MARGIN], outline=INK, width=6,
    )
    draw.line([MARGIN, PAGE_HEIGHT - MARGIN, width - MARGIN, MARGIN], fill=INK, width=10)
    radius = 330
    center = (width / 2, PAGE_HEIGHT / 2)
    draw.ellipse(
        [center[0] - radius, center[1] - radius, center[0] + radius, center[1] + radius],
        fill=(225, 225, 225), outline=INK, width=10,
    )
    draw_centered(draw, center, f"WIDE {number}", 150)
    draw_centered(draw, (width * 0.25, 140), "LEFT HALF", 64)
    draw_centered(draw, (width * 0.75, 140), "RIGHT HALF", 64)
    draw_centered(draw, (width / 2, PAGE_HEIGHT - 100), f"{title}: page {number} of {total}", 36)
    return image


FINE_TEXT = (
    "The quick brown fox jumps over the lazy dog. Pack my box with five dozen liquor jugs. "
    "Sphinx of black quartz, judge my vow. How vexingly quick daft zebras jump! "
)


def wrap(draw, text, text_font, width):
    """`text` broken into lines no wider than `width` pixels."""
    lines, line = [], ""
    for word in text.split():
        candidate = f"{line} {word}".strip()
        if line and draw.textlength(candidate, font=text_font) > width:
            lines.append(line)
            line = word
        else:
            line = candidate
    return lines + [line] if line else lines


def make_fine_print_page(title, number, total, size):
    """A large page of text from 10 to 40 pixels tall, hairlines and a dot screen.

    At fit on a phone the smallest lines are a few pixels tall, so they can only be read
    zoomed in, and only if the zoomed image was decoded from more of the file's pixels.
    """
    width, height = size
    unit = height / 1280  # Lays the page out as a 1280-tall page, scaled up.
    image = Image.new("RGB", size, PAPER)
    draw = ImageDraw.Draw(image)
    margin = round(MARGIN * unit)
    draw_centered(draw, (width / 2, 70 * unit), f"{title}: {width} x {height}", round(36 * unit))

    # Paragraphs of text at falling sizes, measured in file pixels.
    y = 130 * unit
    for text_size in (40, 28, 20, 14, 10):
        text_font = font(text_size)
        lines = wrap(draw, f"{text_size}px. {FINE_TEXT * 3}", text_font, width - 2 * margin)
        for line in lines[:4]:
            draw.text((margin, y), line, font=text_font, fill=INK)
            y += text_size * 1.4
        y += 20 * unit

    # Hairlines one, two and three pixels wide, which blur first when upscaled.
    box_top = y + 10 * unit
    box_bottom = box_top + 260 * unit
    for column, line_width in enumerate((1, 2, 3)):
        left = margin + column * (width - 2 * margin) / 3
        for step in range(0, round(250 * unit), line_width * 4):
            draw.line(
                [left + step, box_top, left + step, box_bottom], fill=INK, width=line_width
            )
        draw.text((left, box_bottom + 8), f"{line_width}px lines", font=font(14), fill=INK)

    # A dot screen like the tone in printed manga, which moirés when resampled badly.
    tone_top = box_bottom + 60 * unit
    pitch = 6
    for dot_y in range(round(tone_top), round(tone_top + 300 * unit), pitch):
        for dot_x in range(margin, width - margin, pitch):
            draw.ellipse([dot_x, dot_y, dot_x + 3, dot_y + 3], fill=INK)

    draw_centered(draw, (width / 2, height - 60 * unit), f"page {number} of {total}", round(36 * unit))
    return image


def make_fine_print_book(directory, title):
    """Three pages for zoom: within the 12-megapixel zoomed-decode limit, over it, and a
    wide page over it, which the open phone shows as two halves, each decoded from the
    whole page."""
    sizes = [(2400, 3410), (4000, 5680), (6000, 4260)]
    for number, size in enumerate(sizes, start=1):
        image = make_fine_print_page(title, number, len(sizes), size)
        save(image, directory / f"{number:03d}.webp")


def save(image, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    suffix = path.suffix.lower()
    if suffix == ".webp":
        image.save(path, "WEBP", quality=82, method=4)
    elif suffix in (".jpg", ".jpeg"):
        image.save(path, "JPEG", quality=85)
    else:
        image.save(path, "PNG", optimize=True)


def make_book(directory, title, page_count, extension, padded=True, wide_pages=(), cover=True):
    for number in range(1, page_count + 1):
        if cover and number == 1:
            image = make_cover(title, page_count)
        elif number in wide_pages:
            image = make_wide_page(title, number, page_count)
        else:
            image = make_page(title, number, page_count, seed=f"{title}-{number}")
        name = f"{number:03d}" if padded else str(number)
        save(image, directory / f"{name}.{extension}")


# Synthetic series names for --scale; none is a real title.
SCALE_SERIES = [
    "Paper Lanterns", "Harbor Lights", "Café Étoile", "Night Train", "Garden Notes",
    "바다의 노래", "작은 서점", "별빛 일기", "겨울 정원",
    "紙の町", "夜明けの列車", "ねこの手帖", "カフェ物語",
]
SCALE_PAGE_SIZE = (70, 100)


def make_scale_cover(number):
    """A tiny cover in one of a few shades, with the folder's number on it."""
    shade = 60 + (number * 37) % 150
    image = Image.new("RGB", SCALE_PAGE_SIZE, (shade, 52, 255 - shade))
    draw = ImageDraw.Draw(image)
    draw.rectangle([3, 3, SCALE_PAGE_SIZE[0] - 4, SCALE_PAGE_SIZE[1] - 4], outline=PAPER, width=2)
    draw_centered(draw, (SCALE_PAGE_SIZE[0] / 2, SCALE_PAGE_SIZE[1] / 2), str(number), 18, fill=PAPER)
    return image


def make_scale_library(root, count, pages_per_book=3):
    """`count` book folders directly in `root`, each with `pages_per_book` tiny pages."""
    rng = random.Random(count)
    plain_page = Image.new("RGB", SCALE_PAGE_SIZE, PAPER)
    now = time.time()
    three_years = 3 * 365 * 24 * 3600
    folders = []
    for number in range(1, count + 1):
        series = SCALE_SERIES[number % len(SCALE_SERIES)]
        name = f"{series} {number:04d}"
        # Every other name decomposed, as older Mac disks store Hangul and kana with marks.
        if number % 2 == 0:
            name = unicodedata.normalize("NFD", name)
        folder = root / name
        folder.mkdir(parents=True, exist_ok=True)
        save(make_scale_cover(number), folder / "001.png")
        for page in range(2, pages_per_book + 1):
            save(plain_page, folder / f"{page:03d}.png")
        folders.append(folder)
    # Writing the pages set each folder's date; spread them out afterwards.
    for folder in folders:
        stamp = now - rng.uniform(0, three_years)
        os.utime(folder, (stamp, stamp))


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("output", type=Path, help="directory to create the library in")
    parser.add_argument("--scale", type=int, metavar="N", help="write N small books for timing instead")
    arguments = parser.parse_args()
    root = arguments.output

    if arguments.scale:
        make_scale_library(root, arguments.scale)
        print(f"Wrote {arguments.scale} small books to {root}")
        return

    make_book(root / "Demo Manga Vol 1", "Demo Manga Vol 1", 12, "webp", wide_pages={7})
    make_book(root / "Demo Manga Vol 2", "Demo Manga Vol 2", 11, "png", padded=False)
    make_book(root / "Demo Series" / "Chapter 01", "Demo Series Ch 1", 6, "jpg", cover=False)
    make_book(root / "Demo Series" / "Chapter 02", "Demo Series Ch 2", 5, "webp", cover=False, wide_pages={3})
    make_book(root / "Private Demo", "Private Demo", 6, "webp")
    make_fine_print_book(root / "Fine Print", "Fine Print")

    print(f"Wrote sample library to {root}")


if __name__ == "__main__":
    main()
