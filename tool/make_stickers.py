#!/usr/bin/env python3
"""Generates the bundled sticker pack in ``assets/stickers/``.

The stickers are drawn at 4x and downsampled for clean anti-aliased edges.
They are plain RGBA PNGs with a transparent background so the same files work
in the 2D canvas, the exported wrap and the live 3D texture.

    python3 tool/make_stickers.py
"""

import math
import os

from PIL import Image, ImageDraw, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, "assets", "stickers")
SIZE = 256
SCALE = 4
CANVAS = SIZE * SCALE
BOLD = "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf"


def _font(size):
    return ImageFont.truetype(BOLD, size)


def _canvas():
    image = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    return image, ImageDraw.Draw(image)


def _save(image, name):
    image = image.resize((SIZE, SIZE), Image.LANCZOS)
    image.save(os.path.join(OUT_DIR, f"{name}.png"), optimize=True)


def _star_points(cx, cy, outer, inner, points=5, rotation=-90):
    coords = []
    for index in range(points * 2):
        radius = outer if index % 2 == 0 else inner
        angle = math.radians(rotation + index * 180 / points)
        coords.append((cx + math.cos(angle) * radius, cy + math.sin(angle) * radius))
    return coords


def _text_centered(draw, text, cx, cy, font, fill, stroke=0, stroke_fill=None):
    box = draw.textbbox((0, 0), text, font=font, stroke_width=stroke)
    width = box[2] - box[0]
    height = box[3] - box[1]
    draw.text(
        (cx - width / 2 - box[0], cy - height / 2 - box[1]),
        text,
        font=font,
        fill=fill,
        stroke_width=stroke,
        stroke_fill=stroke_fill,
    )


def make_bolt():
    image, draw = _canvas()
    pts = [
        (0.56, 0.06), (0.22, 0.55), (0.45, 0.55), (0.38, 0.94),
        (0.78, 0.42), (0.54, 0.42), (0.66, 0.06),
    ]
    poly = [(x * CANVAS, y * CANVAS) for x, y in pts]
    draw.polygon(poly, fill=(255, 209, 26, 255))
    draw.line(poly + [poly[0]], fill=(18, 18, 22, 255), width=22, joint="curve")
    poly = [(0.55, 0.16), (0.30, 0.50), (0.49, 0.50), (0.44, 0.80), (0.70, 0.46), (0.51, 0.46), (0.60, 0.16)]
    draw.polygon([(x * CANVAS, y * CANVAS) for x, y in poly], fill=(255, 236, 130, 255))
    _save(image, "racing-bolt")


def make_chevrons():
    image, draw = _canvas()
    for offset in (0.0, 0.26):
        pts = [
            (0.18 + offset, 0.22), (0.40 + offset, 0.22), (0.68 + offset, 0.50),
            (0.40 + offset, 0.78), (0.18 + offset, 0.78), (0.44 + offset, 0.50),
        ]
        poly = [(x * CANVAS, y * CANVAS) for x, y in pts]
        draw.polygon(poly, fill=(227, 25, 55, 255))
        draw.line(poly + [poly[0]], fill=(18, 18, 22, 255), width=18, joint="curve")
    _save(image, "racing-chevrons")


def make_checker():
    image, draw = _canvas()
    margin = 0.10
    box = (margin * CANVAS, margin * CANVAS, (1 - margin) * CANVAS, (1 - margin) * CANVAS)
    radius = 44
    draw.rounded_rectangle(box, radius=radius, fill=(245, 245, 245, 255))
    cells = 4
    size = (box[2] - box[0]) / cells
    for row in range(cells):
        for col in range(cells):
            if (row + col) % 2 == 0:
                continue
            x0 = box[0] + col * size
            y0 = box[1] + row * size
            draw.rectangle((x0, y0, x0 + size, y0 + size), fill=(17, 17, 20, 255))
    # Mask the corners back so the rounded outline stays clean.
    mask = Image.new("L", (CANVAS, CANVAS), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=radius, fill=255)
    clipped = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    clipped.paste(image, (0, 0), mask)
    image = clipped
    draw = ImageDraw.Draw(image)
    draw.rounded_rectangle(box, radius=radius, outline=(17, 17, 20, 255), width=20)
    _save(image, "racing-checker")


def make_stripes():
    image, draw = _canvas()
    for x0, colour in ((0.10, (17, 17, 20, 255)), (0.36, (227, 25, 55, 255)), (0.62, (17, 17, 20, 255))):
        pts = [
            (x0 + 0.16, 0.08), (x0 + 0.32, 0.08), (x0 + 0.16, 0.92), (x0, 0.92),
        ]
        draw.polygon([(x * CANVAS, y * CANVAS) for x, y in pts], fill=colour)
    _save(image, "racing-stripes")


def make_flame():
    image, draw = _canvas()
    outer = [
        (0.50, 0.05), (0.64, 0.26), (0.74, 0.20), (0.82, 0.46), (0.80, 0.72),
        (0.68, 0.88), (0.50, 0.94), (0.32, 0.88), (0.20, 0.72), (0.18, 0.50),
        (0.28, 0.34), (0.34, 0.50), (0.40, 0.26),
    ]
    draw.polygon([(x * CANVAS, y * CANVAS) for x, y in outer], fill=(232, 78, 20, 255))
    middle = [
        (0.50, 0.28), (0.62, 0.46), (0.68, 0.44), (0.72, 0.64), (0.64, 0.82),
        (0.50, 0.90), (0.36, 0.82), (0.28, 0.64), (0.34, 0.50), (0.40, 0.58),
    ]
    draw.polygon([(x * CANVAS, y * CANVAS) for x, y in middle], fill=(255, 147, 24, 255))
    inner = [
        (0.50, 0.50), (0.60, 0.66), (0.58, 0.80), (0.50, 0.88), (0.42, 0.80),
        (0.40, 0.66),
    ]
    draw.polygon([(x * CANVAS, y * CANVAS) for x, y in inner], fill=(255, 222, 80, 255))
    _save(image, "racing-flame")


def make_turbo():
    image, draw = _canvas()
    font = _font(int(0.30 * CANVAS))
    _text_centered(draw, "TURBO", CANVAS / 2, CANVAS / 2, font, (245, 245, 245, 255), 26, (227, 25, 55, 255))
    _text_centered(draw, "TURBO", CANVAS / 2, CANVAS / 2, font, (245, 245, 245, 255), 10, (17, 17, 20, 255))
    _save(image, "racing-turbo")


def make_number(number, accent):
    image, draw = _canvas()
    back = (accent[0], accent[1], accent[2], 255)
    draw.ellipse((0.06 * CANVAS, 0.06 * CANVAS, 0.94 * CANVAS, 0.94 * CANVAS), fill=back)
    draw.ellipse(
        (0.15 * CANVAS, 0.15 * CANVAS, 0.85 * CANVAS, 0.85 * CANVAS),
        fill=(248, 248, 246, 255),
        outline=(17, 17, 20, 255),
        width=16,
    )
    draw.ellipse(
        (0.06 * CANVAS, 0.06 * CANVAS, 0.94 * CANVAS, 0.94 * CANVAS),
        outline=(17, 17, 20, 255),
        width=18,
    )
    font = _font(int(0.44 * CANVAS if len(str(number)) == 1 else 0.34 * CANVAS))
    _text_centered(draw, str(number), CANVAS / 2, CANVAS / 2, font, (17, 17, 20, 255))
    _save(image, f"racing-num-{number}")


def make_star():
    image, draw = _canvas()
    pts = _star_points(CANVAS / 2, CANVAS * 0.52, CANVAS * 0.42, CANVAS * 0.17)
    draw.polygon(pts, fill=(255, 201, 40, 255))
    draw.line(pts + [pts[0]], fill=(17, 17, 20, 255), width=20, joint="curve")
    _save(image, "icon-star")


def make_hazard():
    image, draw = _canvas()
    box = (0.05 * CANVAS, 0.26 * CANVAS, 0.95 * CANVAS, 0.74 * CANVAS)
    band = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    band_draw = ImageDraw.Draw(band)
    band_draw.rectangle(box, fill=(255, 209, 26, 255))
    step = int(0.11 * CANVAS)
    for x in range(-CANVAS, CANVAS * 2, step * 2):
        band_draw.polygon(
            [(x, box[3]), (x + step, box[3]), (x + step + (box[3] - box[1]) * 0.6, box[1]), (x + (box[3] - box[1]) * 0.6, box[1])],
            fill=(17, 17, 20, 255),
        )
    mask = Image.new("L", (CANVAS, CANVAS), 0)
    ImageDraw.Draw(mask).rounded_rectangle(box, radius=30, fill=255)
    image.paste(band, (0, 0), mask)
    draw.rounded_rectangle(box, radius=30, outline=(17, 17, 20, 255), width=16)
    _save(image, "icon-hazard")


def make_ev():
    image, draw = _canvas()
    draw.ellipse((0.06 * CANVAS, 0.06 * CANVAS, 0.94 * CANVAS, 0.94 * CANVAS), fill=(16, 185, 160, 255))
    draw.ellipse((0.12 * CANVAS, 0.12 * CANVAS, 0.88 * CANVAS, 0.88 * CANVAS), outline=(245, 245, 245, 255), width=14)
    pts = [
        (0.56, 0.18), (0.30, 0.55), (0.48, 0.55), (0.43, 0.84),
        (0.70, 0.45), (0.52, 0.45), (0.62, 0.18),
    ]
    draw.polygon([(x * CANVAS, y * CANVAS) for x, y in pts], fill=(245, 245, 245, 255))
    _save(image, "icon-ev")


def make_offroad():
    image, draw = _canvas()
    draw.ellipse((0.06 * CANVAS, 0.06 * CANVAS, 0.94 * CANVAS, 0.94 * CANVAS), fill=(31, 74, 62, 255))
    draw.ellipse((0.11 * CANVAS, 0.11 * CANVAS, 0.89 * CANVAS, 0.89 * CANVAS), outline=(245, 245, 245, 255), width=12)
    mask = Image.new("L", (CANVAS, CANVAS), 0)
    ImageDraw.Draw(mask).ellipse((0.12 * CANVAS, 0.12 * CANVAS, 0.88 * CANVAS, 0.88 * CANVAS), fill=255)
    scene = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    sd = ImageDraw.Draw(scene)
    sd.ellipse((0.58 * CANVAS, 0.24 * CANVAS, 0.76 * CANVAS, 0.42 * CANVAS), fill=(255, 209, 26, 255))
    sd.polygon([(0.12 * CANVAS, 0.78 * CANVAS), (0.34 * CANVAS, 0.40 * CANVAS), (0.52 * CANVAS, 0.64 * CANVAS), (0.62 * CANVAS, 0.52 * CANVAS), (0.88 * CANVAS, 0.78 * CANVAS)], fill=(210, 224, 220, 255))
    sd.polygon([(0.12 * CANVAS, 0.88 * CANVAS), (0.30 * CANVAS, 0.64 * CANVAS), (0.44 * CANVAS, 0.80 * CANVAS), (0.58 * CANVAS, 0.66 * CANVAS), (0.88 * CANVAS, 0.88 * CANVAS)], fill=(46, 125, 88, 255))
    image.paste(scene, (0, 0), mask)
    draw.ellipse((0.06 * CANVAS, 0.06 * CANVAS, 0.94 * CANVAS, 0.94 * CANVAS), outline=(245, 245, 245, 255), width=14)
    _save(image, "icon-offroad")


def make_flag_tr():
    image, draw = _canvas()
    draw.ellipse((0.06 * CANVAS, 0.06 * CANVAS, 0.94 * CANVAS, 0.94 * CANVAS), fill=(227, 25, 55, 255))
    draw.ellipse((0.10 * CANVAS, 0.10 * CANVAS, 0.90 * CANVAS, 0.90 * CANVAS), outline=(245, 245, 245, 255), width=10)
    draw.ellipse((0.28 * CANVAS, 0.33 * CANVAS, 0.62 * CANVAS, 0.67 * CANVAS), fill=(245, 245, 245, 255))
    draw.ellipse((0.34 * CANVAS, 0.35 * CANVAS, 0.66 * CANVAS, 0.65 * CANVAS), fill=(227, 25, 55, 255))
    star = _star_points(0.66 * CANVAS, 0.50 * CANVAS, 0.09 * CANVAS, 0.036 * CANVAS)
    draw.polygon(star, fill=(245, 245, 245, 255))
    _save(image, "icon-flag-tr")


def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    make_bolt()
    make_chevrons()
    make_checker()
    make_stripes()
    make_flame()
    make_turbo()
    make_number(1, (227, 25, 55))
    make_number(7, (17, 17, 20))
    make_number(21, (61, 123, 255))
    make_star()
    make_hazard()
    make_ev()
    make_offroad()
    make_flag_tr()
    print(f"wrote {len(os.listdir(OUT_DIR))} files to {OUT_DIR}")


if __name__ == "__main__":
    main()
