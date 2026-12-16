#!/usr/bin/env python3
"""Paints the themed wrap collections (football clubs, cities, originals).

Each theme is drawn procedurally at the vehicle's UV atlas size and clipped
with that vehicle's template alpha, so the result is a paint-ready wrap atlas
for every Tesla model in the catalogue. The same theme list lives in
lib/services/theme_catalog.dart; keep the ids and titles in sync.

Run:  python3 tool/generate_theme_wraps.py
"""
from __future__ import annotations

import math
import os
import random
import numpy as np
from PIL import Image, ImageChops, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
VEHICLES = [
    'cybertruck', 'model3', 'model3-2024-base', 'model3-2024-performance',
    'models-2021', 'models-2025-plaid', 'modelx-2021', 'modely',
    'modely-2025-base', 'modely-2025-performance', 'modely-2025-premium',
    'modely-l',
]


def hexrgb(value: str):
    value = value.lstrip('#')
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


def vgrad(w, h, top, bottom):
    top, bottom = np.array(hexrgb(top), dtype=np.float32), np.array(hexrgb(bottom), dtype=np.float32)
    t = np.linspace(0, 1, h, dtype=np.float32)[:, None, None]
    arr = (top[None, None, :] * (1 - t) + bottom[None, None, :] * t)
    arr = np.broadcast_to(arr, (h, w, 3)).astype(np.uint8)
    return Image.fromarray(arr, 'RGB')


def dgrad(w, h, c1, c2, c3=None):
    """Diagonal gradient, optionally three-stop."""
    c1, c2 = np.array(hexrgb(c1), dtype=np.float32), np.array(hexrgb(c2), dtype=np.float32)
    c3 = np.array(hexrgb(c3), dtype=np.float32) if c3 else c2
    xs = np.linspace(0, 1, w, dtype=np.float32)[None, :]
    ys = np.linspace(0, 1, h, dtype=np.float32)[:, None]
    t = (xs + ys) / 2
    lo = np.clip(t * 2, 0, 1)[..., None]
    hi = np.clip((t - 0.5) * 2, 0, 1)[..., None]
    arr = np.where((t < 0.5)[..., None], c1 + (c2 - c1) * lo, c2 + (c3 - c2) * hi)
    return Image.fromarray(arr.astype(np.uint8), 'RGB')


def glow(img, center, radius, color, strength=1.0):
    """Soft radial light wash blended with a fast numpy falloff."""
    w, h = img.size
    cx, cy = center
    xs = np.arange(w, dtype=np.float32)[None, :]
    ys = np.arange(h, dtype=np.float32)[:, None]
    d2 = np.sqrt((xs - cx) ** 2 + (ys - cy) ** 2) / max(1.0, radius)
    falloff = np.clip(1 - d2, 0, 1) ** 2 * strength
    base = np.asarray(img.convert('RGB'), dtype=np.float32)
    col = np.array(hexrgb(color), dtype=np.float32)
    out = base * (1 - falloff[..., None]) + col[None, None, :] * falloff[..., None]
    return Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), 'RGB')


# ---------------------------------------------------------------------------
# Shared pattern motifs
# ---------------------------------------------------------------------------

def vertical_stripes(img, colors, count=6, angle=0):
    w, h = img.size
    d = ImageDraw.Draw(img)
    band = w / count
    for i in range(count):
        d.rectangle((int(i * band), 0, int((i + 1) * band) + 1, h), fill=hexrgb(colors[i % len(colors)]))
    if angle:
        img = img.rotate(angle, resample=Image.BICUBIC, expand=False)
    return img


def diagonal_split(img, c1, c2, band=None, band_color='#FFFFFF', width_frac=0.035):
    w, h = img.size
    d = ImageDraw.Draw(img)
    d.rectangle((0, 0, w, h), fill=hexrgb(c1))
    d.polygon([(w * 0.55, 0), (w, 0), (w, h), (w * 0.28, h)], fill=hexrgb(c2))
    if band:
        # a crisp racing band along the split line
        x_top = w * 0.55
        x_bot = w * 0.28
        bw = w * width_frac
        d.polygon([(x_top - bw, 0), (x_top, 0), (x_bot, h), (x_bot - bw, h)], fill=hexrgb(band_color))
    return img


def pinstripes(draw, w, h, color, count=18, width=3, diagonal=False):
    col = hexrgb(color)
    for i in range(count):
        if diagonal:
            x = -h + i * (w + h) / count
            draw.line([(x, 0), (x + h, h)], fill=col, width=width)
        else:
            x = i * w / count
            draw.line([(x, 0), (x, h)], fill=col, width=width)


def chevrons(img, c1, c2, count=9, width_frac=0.07):
    w, h = img.size
    d = ImageDraw.Draw(img)
    d.rectangle((0, 0, w, h), fill=hexrgb(c1))
    bw = w * width_frac
    for i in range(-2, count + 2):
        x = i * bw * 2
        d.line([(x, h), (x + w * 0.35, 0), (x + w * 0.35 + bw, 0), (x + bw, h)],
               fill=hexrgb(c2), width=max(2, int(bw)))
    return img


def window_dots(draw, x0, y0, x1, y1, color, step=9, seed=7, size=2):
    rnd = random.Random(seed)
    col = hexrgb(color)
    for y in range(y0, y1, step):
        for x in range(x0, x1, step):
            if rnd.random() < 0.55:
                draw.rectangle((x, y, x + size, y + size + 1), fill=col)


def seigaiha(img, color, y_start, radius=None, line=3):
    """Japanese overlapping wave arcs."""
    w, h = img.size
    d = ImageDraw.Draw(img)
    r = radius or w // 18
    col = hexrgb(color)
    for row, y in enumerate(range(y_start, h + r * 2, r // 2)):
        offset = (row % 2) * r
        for x in range(-r + offset, w + r, r * 2):
            for k in range(3):
                rr = r - k * (r // 3)
                d.arc((x - rr, y - rr, x + rr, y + rr), 180, 360, fill=col, width=line)
    return img


def tile_motif(draw, cx, cy, r, color, fill_color=None):
    """Eight point star of two squares (Ottoman tile geometry)."""
    col = hexrgb(color)
    for angle in (0, 45):
        pts = []
        for k in range(4):
            a = math.radians(angle + k * 90 + 45)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
        if fill_color:
            draw.polygon(pts, fill=hexrgb(fill_color), outline=col)
        else:
            draw.polygon(pts, outline=col, width=max(2, r // 12))
    draw.ellipse((cx - r * 0.22, cy - r * 0.22, cx + r * 0.22, cy + r * 0.22), fill=col)


def star(draw, cx, cy, r, color, points=5, rot=-90):
    col = hexrgb(color)
    pts = []
    for i in range(points * 2):
        rr = r if i % 2 == 0 else r * 0.4
        a = math.radians(rot + i * 180 / points)
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    draw.polygon(pts, fill=col)


def balloon(draw, cx, cy, r, c1, c2, c3):
    draw.ellipse((cx - r, cy - r * 1.15, cx + r, cy + r * 1.05), fill=hexrgb(c1))
    for i, col in enumerate((c2, c3)):
        wdt = r * (0.42 - i * 0.2)
        draw.pieslice((cx - r, cy - r * 1.15, cx + r, cy + r * 1.05), 90, 270, fill=hexrgb(col))
        draw.pieslice((cx - wdt, cy - r * 1.15, cx + wdt, cy + r * 1.05), 0, 360, fill=hexrgb(col))
    draw.polygon([(cx - r * 0.5, cy + r * 0.9), (cx + r * 0.5, cy + r * 0.9),
                  (cx + r * 0.12, cy + r * 1.35), (cx - r * 0.12, cy + r * 1.35)], fill=hexrgb(c1))
    draw.rectangle((cx - r * 0.28, cy + r * 1.75, cx + r * 0.28, cy + r * 2.1), fill=hexrgb('#3B2A1A'))
    draw.line([(cx - r * 0.16, cy + r * 1.38), (cx - r * 0.24, cy + r * 1.75)], fill=hexrgb('#2B1B10'), width=2)
    draw.line([(cx + r * 0.16, cy + r * 1.38), (cx + r * 0.24, cy + r * 1.75)], fill=hexrgb('#2B1B10'), width=2)


def skyline(draw, base_y, x0, x1, color, seed=3, height=360, dome=False):
    rnd = random.Random(seed)
    col = hexrgb(color)
    x = x0
    while x < x1:
        bw = rnd.randint(60, 120)
        bh = rnd.randint(height // 3, height)
        draw.rectangle((x, base_y - bh, x + bw, base_y), fill=col)
        if dome and rnd.random() < 0.45:
            r = bw * 0.42
            draw.ellipse((x + bw / 2 - r, base_y - bh - r, x + bw / 2 + r, base_y - bh + r), fill=col)
            draw.rectangle((x + bw / 2 - 4, base_y - bh - r - 70, x + bw / 2 + 4, base_y - bh - r), fill=col)
        x += bw


# ---------------------------------------------------------------------------
# Football clubs
# ---------------------------------------------------------------------------

def football_theme(kind, colors, label_colors=None):
    def draw_art(img, rnd):
        w, h = img.size
        d = ImageDraw.Draw(img)
        a, b = colors[0], colors[1]
        if kind == 'split-stripes':
            img.paste(diagonal_split(img.copy(), a, b, band=True, band_color=colors[2], width_frac=0.03))
            d = ImageDraw.Draw(img)
            # subtle tone on tone pinstripes on both halves
            pinstripes(d, w, h, colors[2], count=26, width=1)
            d.polygon([(w * 0.55 - w * 0.03, 0), (w * 0.55, 0), (w * 0.28, h), (w * 0.28 - w * 0.03, h)], fill=hexrgb(colors[2]))
        elif kind == 'vertical':
            img.paste(vertical_stripes(img, [a, b], count=8))
            d = ImageDraw.Draw(img)
            for i in range(9):
                x = i * w / 8
                d.line([(x, 0), (x, h)], fill=hexrgb(colors[2]), width=3)
        elif kind == 'chevron':
            img.paste(chevrons(img, a, b, count=18, width_frac=0.032))
        elif kind == 'sash':
            img.paste(diagonal_split(img, a, b, band=True, band_color=colors[2], width_frac=0.055))
            d = ImageDraw.Draw(img)
            # diagonal sash running the other way
            d.polygon([(w * 0.08, 0), (w * 0.2, 0), (w * 0.62, h), (w * 0.5, h)], fill=hexrgb(colors[2]))
        elif kind == 'pinstripe':
            img.paste(vgrad(w, h, a, colors[2]))
            d = ImageDraw.Draw(img)
            pinstripes(d, w, h, b, count=16, width=6, diagonal=True)
            # bold band across the lower panels
            d.rectangle((0, h * 0.78, w, h * 0.9), fill=hexrgb(b))
            d.rectangle((0, h * 0.92, w, h), fill=hexrgb(colors[2]))
        elif kind == 'ribbons':
            img.paste(vgrad(w, h, colors[2], a))
            d = ImageDraw.Draw(img)
            for i in range(5):
                x = w * (0.03 + i * 0.2)
                d.polygon([(x, 0), (x + w * 0.07, 0), (x + w * 0.19, h), (x + w * 0.12, h)], fill=hexrgb(b))
                d.line([(x + w * 0.085, 0), (x + w * 0.205, h)], fill=hexrgb('#6E0817'), width=4)
        elif kind == 'diamonds':
            img.paste(vgrad(w, h, a, colors[2]))
            d = ImageDraw.Draw(img)
            step = w // 8
            for row in range(-1, h // step + 2):
                for col in range(-1, w // step + 2):
                    cx = col * step + (row % 2) * step / 2
                    cy = row * step
                    pts = [(cx, cy - step * 0.55), (cx + step * 0.42, cy), (cx, cy + step * 0.55), (cx - step * 0.42, cy)]
                    d.polygon(pts, fill=hexrgb(b if (row + col) % 2 == 0 else colors[2]))
        return img
    return draw_art


FOOTBALL = {
    'galatasaray': ('Galatasaray', 'Galatasaray Red & Gold', 'football_theme', ('#C8102E', '#FFB81C', '#FFFFFF'), 'split-stripes',
                    ['football', 'galatasaray', 'red', 'yellow']),
    'fenerbahce': ('Fenerbahce', 'Fenerbahce Navy & Gold', 'football_theme', ('#0A1F44', '#FFED00', '#FFFFFF'), 'vertical',
                   ['football', 'fenerbahce', 'navy', 'yellow']),
    'besiktas': ('Besiktas', 'Besiktas Black & White', 'football_theme', ('#111111', '#F4F4F4', '#8A8A8A'), 'vertical',
                 ['football', 'besiktas', 'black', 'white']),
    'trabzonspor': ('Trabzonspor', 'Trabzon Claret Split', 'football_theme', ('#7A1531', '#6CACE4', '#FFFFFF'), 'split-stripes',
                    ['football', 'trabzonspor', 'claret', 'blue']),
    'basaksehir': ('Basaksehir', 'Basaksehir Orange Chevron', 'football_theme', ('#12284C', '#F58220', '#FFFFFF'), 'chevron',
                   ['football', 'basaksehir', 'orange', 'navy']),
    'realmadrid': ('Real Madrid', 'Madrid White & Gold', 'football_theme', ('#F5F5F2', '#C9A227', '#DADADA'), 'pinstripe',
                   ['football', 'realmadrid', 'white', 'gold']),
    'barcelona': ('Barcelona', 'Blaugrana Stripes', 'football_theme', ('#004D98', '#A50044', '#EDBB00'), 'vertical',
                  ['football', 'barcelona', 'blue', 'claret']),
    'liverpool': ('Liverpool', 'Merseyside Red Ribbons', 'football_theme', ('#C8102E', '#FFFFFF', '#8E0B1F'), 'ribbons',
                  ['football', 'liverpool', 'red', 'white']),
    'bayern': ('Bayern', 'Bavaria Red Diamonds', 'football_theme', ('#DC052D', '#F5F5F5', '#7A0A1A'), 'diamonds',
               ['football', 'bayern', 'red', 'diamonds']),
    'juventus': ('Juventus', 'Turin Black Pinstripe', 'football_theme', ('#111111', '#FFFFFF', '#2A2A2A'), 'vertical',
                 ['football', 'juventus', 'black', 'white']),
}


def art_galatasaray(img, rnd):
    return FOOTBALL['galatasaray'][3] and football_theme('split-stripes', ('#C8102E', '#FFB81C', '#FFFFFF'))(img, rnd)


# ---------------------------------------------------------------------------
# Cities
# ---------------------------------------------------------------------------

def art_istanbul(img, rnd):
    w, h = img.size
    img.paste(vgrad(w, h, '#1A0B3D', '#5B2368'))
    img = glow(img, (w * 0.5, h * 0.86), w * 0.55, '#FF6B3D', 0.85)
    img = glow(img, (w * 0.5, h * 0.08), w * 0.32, '#FF9E6B', 0.6)
    d = ImageDraw.Draw(img)
    col = hexrgb('#120826')
    base = h * 0.89
    # big moon and stars sit in the top band (the roof/hood panels)
    d.ellipse((w * 0.4, h * 0.005, w * 0.56, h * 0.07), fill=hexrgb('#FFE9B0'))
    d.ellipse((w * 0.435, h * 0.01, w * 0.585, h * 0.075), fill=hexrgb('#221050'))
    for sx, sy in ((w * 0.22, h * 0.05), (w * 0.3, h * 0.09), (w * 0.72, h * 0.06), (w * 0.82, h * 0.1)):
        star(d, sx, sy, 16, '#FFE9B0')
    # mosque silhouette in the top band: a big dome flanked by two minarets
    top_base = h * 0.2
    d.rectangle((w * 0.32, top_base - 26, w * 0.68, top_base), fill=col)
    for mx in (w * 0.29, w * 0.71):
        d.rectangle((mx - 5, top_base - 110, mx + 5, top_base), fill=col)
        d.polygon([(mx - 11, top_base - 108), (mx + 11, top_base - 108), (mx, top_base - 134)], fill=col)
    for dome_x, dome_r in ((w * 0.5, 70), (w * 0.39, 46), (w * 0.61, 46)):
        d.pieslice((dome_x - dome_r, top_base - dome_r * 1.2, dome_x + dome_r, top_base + dome_r * 0.8), 180, 360, fill=col)
        d.rectangle((dome_x - dome_r, top_base - 14, dome_x + dome_r, top_base), fill=col)
        d.line([(dome_x, top_base - dome_r * 1.2), (dome_x, top_base - dome_r * 1.2 - 18)], fill=col, width=4)
    # minarets on the side panels, running tall so they show on the doors
    mosques = (
        (w * 0.105, 0.3, 0.72, 0.19), (w * 0.175, 0.52, 0.62, 0.14),
        (w * 0.895, 0.3, 0.72, 0.19), (w * 0.825, 0.52, 0.62, 0.14),
    )
    for mx, dome_y, base_y, dome_w in mosques:
        d.rectangle((mx - 8, h * (dome_y + 0.06), mx + 8, h * (base_y + 0.12)), fill=col)
        d.polygon([(mx - 14, h * (dome_y + 0.07)), (mx + 14, h * (dome_y + 0.07)), (mx, h * (dome_y - 0.03))], fill=col)
        r = w * dome_w * 0.5
        d.pieslice((mx - r, h * dome_y - r, mx + r, h * dome_y + r), 180, 360, fill=col)
        d.rectangle((mx - r, h * dome_y, mx + r, h * (dome_y + 0.08)), fill=col)
        d.rectangle((mx - r - 8, h * (dome_y + 0.08), mx + r + 8, h * (dome_y + 0.11)), fill=col)
    # Bosphorus bridge across the bottom band
    by = h * 0.82
    d.line([(0, by), (w, by)], fill=col, width=7)
    for x in (w * 0.33, w * 0.67):
        d.line([(x, by), (x, base)], fill=col, width=8)
        for k in range(5):
            d.line([(x, by + 4), (x + (50 + k * 20) * (1 if x < w * 0.5 else -1), by)], fill=col, width=2)
    # water with neon reflections across bottom band
    water = h * 0.9
    d.rectangle((0, water, w, h), fill=hexrgb('#0D0824'))
    for i in range(5):
        y = water + 6 + i * (h * 0.018)
        pts = [(x, y + math.sin(x / 40.0 + i) * 5) for x in range(0, w + 8, 8)]
        d.line(pts, fill=hexrgb('#3AB8D8' if i % 2 else '#F0709A'), width=3)
    return img


def art_ankara(img, rnd):
    w, h = img.size
    img.paste(vgrad(w, h, '#07142B', '#14315E'))
    img = glow(img, (w * 0.5, h * 0.86), w * 0.5, '#D9B27C', 0.35)
    d = ImageDraw.Draw(img)
    # subtle radial lines from the centre
    cx, cy = w * 0.5, h * 0.5
    for i in range(36):
        a = i * math.pi / 18
        d.line([(cx, cy), (cx + math.cos(a) * w, cy + math.sin(a) * w)], fill=hexrgb('#16335B'), width=2)
    gold = '#D9B27C'
    # colonnade repeated along the top band and the side panels
    def colonnade(x0, x1, ytop, ybase, cols=8):
        d.rectangle((x0, ybase, x1, ybase + 26), fill=hexrgb(gold))
        d.rectangle((x0, ytop, x1, ytop + 28), fill=hexrgb(gold))
        d.rectangle((x0 - 10, ytop - 16, x1 + 10, ytop), fill=hexrgb('#EAC99A'))
        step = (x1 - x0) / (cols - 1)
        for i in range(cols):
            x = x0 + i * step
            d.rectangle((x - 12, ytop + 28, x + 12, ybase), fill=hexrgb(gold))
            d.line([(x, ytop + 34), (x, ybase - 4)], fill=hexrgb('#F0D5A8'), width=4)
    colonnade(w * 0.28, w * 0.72, h * 0.16, h * 0.5, cols=7)
    colonnade(w * 0.22, w * 0.78, h * 0.82, h * 0.98, cols=9)
    # tall side pylons
    for x in (w * 0.08, w * 0.92):
        d.rectangle((x - 26, h * 0.2, x + 26, h * 0.9), fill=hexrgb('#0C2242'))
        d.rectangle((x - 12, h * 0.22, x + 12, h * 0.88), fill=hexrgb(gold))
        star(d, x, h * 0.38, 34, '#EAC99A')
        star(d, x, h * 0.62, 34, '#EAC99A')
    # big star in the top band
    star(d, w * 0.5, h * 0.085, 46, '#EAC99A')
    star(d, w * 0.5, h * 0.085, 22, '#07142B')
    # fine star field
    rnd2 = random.Random(4)
    for _ in range(70):
        x, y = rnd2.randint(0, w), rnd2.randint(0, h)
        d.rectangle((x, y, x + 2, y + 2), fill=hexrgb('#B9D2F2'))
    return img


def art_izmir(img, rnd):
    w, h = img.size
    img.paste(vgrad(w, h, '#0B3B4A', '#1FA2A8'))
    img = glow(img, (w * 0.5, h * 0.07), w * 0.35, '#FFE08A', 0.9)
    d = ImageDraw.Draw(img)
    # sun in the top band
    d.ellipse((w * 0.34, h * 0.005, w * 0.66, h * 0.13), fill=hexrgb('#FFE08A'))
    # sea from the bottom band upwards
    sea = h * 0.78
    d.rectangle((0, sea, w, h), fill=hexrgb('#0F5B6B'))
    for i in range(12):
        y = h * 0.14 + i * (h * 0.072)
        pts = [(x, y + math.sin(x / 38.0 + i * 0.8) * 9) for x in range(0, w + 6, 6)]
        d.line(pts, fill=hexrgb('#8FE1E6' if i % 3 == 0 else '#2BB3B1'), width=3)
    # clock towers repeated on the left and right panels (tall and unmistakable)
    col = hexrgb('#F3E7C9')
    for cx, base in ((w * 0.105, h * 0.9), (w * 0.895, h * 0.9)):
        d.rectangle((cx - 38, base - h * 0.6, cx + 38, base), fill=col)
        d.rectangle((cx - 52, base - h * 0.62, cx + 52, base - h * 0.56), fill=col)
        d.rectangle((cx - 28, base - h * 0.78, cx + 28, base - h * 0.62), fill=col)
        d.polygon([(cx - 42, base - h * 0.78), (cx + 42, base - h * 0.78), (cx, base - h * 0.93)], fill=col)
        # white clock face with dark ring, ticks and hands
        d.ellipse((cx - 26, base - h * 0.735, cx + 26, base - h * 0.675), fill=hexrgb('#FFF8E2'), outline=hexrgb('#2B2013'), width=4)
        d.line([(cx, base - h * 0.705), (cx, base - h * 0.725)], fill=hexrgb('#111111'), width=5)
        d.line([(cx, base - h * 0.705), (cx + 16, base - h * 0.7)], fill=hexrgb('#111111'), width=5)
        d.ellipse((cx - 4, base - h * 0.709, cx + 4, base - h * 0.701), fill=hexrgb('#C8102E'))
        # small arched windows
        for k in range(4):
            d.rectangle((cx - 10, base - h * (0.5 - k * 0.1), cx + 10, base - h * (0.46 - k * 0.1)), fill=hexrgb('#0E3E4A'))
    # palm silhouettes on the bottom corners
    for px in (w * 0.34, w * 0.66):
        pb = h * 0.98
        d.line([(px, pb), (px - 16, pb - h * 0.22)], fill=hexrgb('#06343E'), width=14)
        for k in range(7):
            a = math.radians(-160 + k * 24)
            d.line([(px - 16, pb - h * 0.22), (px - 16 + math.cos(a) * 130, pb - h * 0.22 + math.sin(a) * 95)],
                   fill=hexrgb('#0A4B57'), width=14)
    # seagulls on the top band
    for gx, gy in ((w * 0.14, h * 0.06), (w * 0.24, h * 0.1), (w * 0.84, h * 0.08)):
        d.arc((gx - 24, gy - 16, gx, gy + 8), 200, 340, fill=hexrgb('#F2F6F2'), width=4)
        d.arc((gx, gy - 16, gx + 24, gy + 8), 200, 340, fill=hexrgb('#F2F6F2'), width=4)
    return img


def art_antalya(img, rnd):
    w, h = img.size
    img.paste(vgrad(w, h, '#F2695C', '#FFB25C'))
    img = glow(img, (w * 0.5, h * 0.08), w * 0.38, '#FFF3B0', 0.95)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.32, h * 0.005, w * 0.68, h * 0.15), fill=hexrgb('#FFF1C1'))
    # sea across the bottom band
    d.rectangle((0, h * 0.8, w, h), fill=hexrgb('#0E5F76'))
    for i in range(9):
        y = h * 0.83 + i * (h * 0.02)
        pts = [(x, y + math.sin(x / 42.0 + i * 1.1) * 8) for x in range(0, w + 6, 6)]
        d.line(pts, fill=hexrgb('#7FD8D3' if i % 2 else '#1D7A92'), width=3)
    # sun reflections
    for i in range(7):
        y = h * 0.84 + i * h * 0.023
        ww = w * (0.24 - i * 0.025)
        d.line([(w * 0.5 - ww / 2, y), (w * 0.5 + ww / 2, y)], fill=hexrgb('#FFE7A8'), width=5)
    # palm trees along the side panels
    for cx, flip in ((w * 0.105, 1), (w * 0.895, -1)):
        top = h * 0.34
        d.line([(cx, h * 0.92), (cx + 26 * flip, top)], fill=hexrgb('#083B32'), width=20)
        for k in range(8):
            a = math.radians(-170 + k * 22)
            lx, ly = cx + 26 * flip + math.cos(a) * 200, top + math.sin(a) * 120
            d.line([(cx + 26 * flip, top), (lx, ly)], fill=hexrgb('#0F5A4A'), width=22)
            d.line([(cx + 26 * flip, top), (lx, ly)], fill=hexrgb('#16705C'), width=10)
        d.ellipse((cx - 28, top - 34, cx + 28, top + 20), fill=hexrgb('#0B4A3D'))
    # birds in the sky
    for gx, gy in ((w * 0.2, h * 0.24), (w * 0.82, h * 0.28), (w * 0.78, h * 0.16)):
        d.arc((gx - 18, gy - 12, gx, gy + 6), 200, 340, fill=hexrgb('#5C2A22'), width=4)
        d.arc((gx, gy - 12, gx + 18, gy + 6), 200, 340, fill=hexrgb('#5C2A22'), width=4)
    return img


def art_bursa(img, rnd):
    w, h = img.size
    img.paste(vgrad(w, h, '#08261C', '#1B6B4C'))
    d = ImageDraw.Draw(img)
    # silk ribbons flowing across the top and bottom panels
    for i in range(6):
        y = h * (0.03 + i * 0.028)
        pts = [(x, y + math.sin(x / 70.0 + i * 0.9) * 14) for x in range(0, w + 8, 8)]
        d.line(pts, fill=hexrgb('#D9B25C'), width=4)
    # big snow-capped peaks across the bottom band and the top band
    img = glow(img, (w * 0.5, h * 0.86), w * 0.45, '#8FD4B0', 0.25)
    d = ImageDraw.Draw(img)
    for band, base_frac, hscale in ((0, 0.97, 0.34), (1, 0.19, 0.15)):
        peaks = [((w * 0.08, h * base_frac), (w * 0.27, h * (base_frac - hscale)), (w * 0.46, h * base_frac)),
                 ((w * 0.34, h * base_frac), (w * 0.55, h * (base_frac - hscale * 1.15)), (w * 0.78, h * base_frac)),
                 ((w * 0.66, h * base_frac), (w * 0.85, h * (base_frac - hscale * 0.9)), (w * 1.04, h * base_frac))]
        for idx, (p1, p2, p3) in enumerate(peaks):
            col = '#0E4D36' if idx % 2 == 0 else '#1F8A5E'
            d.polygon([p1, p2, p3], fill=hexrgb(col))
            sx, sy = p2
            cap = hscale * h * 0.28
            d.polygon([(sx - cap * 1.1, sy + cap * 1.5), (sx, sy), (sx + cap * 1.1, sy + cap * 1.5),
                       (sx + cap * 0.5, sy + cap), (sx, sy + cap * 1.55), (sx - cap * 0.5, sy + cap)], fill=hexrgb('#F2FAF5'))
    # golden silk swirls on the side panels
    for cx in (w * 0.08, w * 0.92):
        for i in range(5):
            y = h * (0.3 + i * 0.07)
            pts = [(cx + math.sin(t / 20.0 + i) * 26, y + t * 1.2) for t in range(0, 60, 4)]
            d.line(pts, fill=hexrgb('#D9B25C'), width=5)
    for sx, sy in ((w * 0.14, h * 0.07), (w * 0.86, h * 0.07)):
        star(d, sx, sy, 17, '#F1D48A')
    return img


def art_cappadocia(img, rnd):
    w, h = img.size
    img.paste(vgrad(w, h, '#2B1B4E', '#D06C7A'))
    img = glow(img, (w * 0.5, h * 0.5), w * 0.55, '#FFB07A', 0.6)
    img = glow(img, (w * 0.5, h * 0.09), w * 0.36, '#FFE0B2', 0.8)
    d = ImageDraw.Draw(img)
    # fairy chimneys along the bottom band
    for x, hh in ((w * 0.08, 0.3), (w * 0.2, 0.24), (w * 0.33, 0.3), (w * 0.47, 0.22),
                  (w * 0.6, 0.3), (w * 0.73, 0.24), (w * 0.86, 0.3), (w * 0.96, 0.22)):
        base = h * 0.99
        d.polygon([(x - 52, base), (x - 24, base - h * hh), (x + 24, base - h * hh), (x + 52, base)], fill=hexrgb('#3A2038'))
        d.polygon([(x - 28, base - h * hh), (x + 28, base - h * hh), (x, base - h * hh - 62)], fill=hexrgb('#4A2A44'))
        for k in range(3):
            d.rectangle((x - 12 + k * 12, base - h * (hh * 0.55), x - 6 + k * 12, base - h * (hh * 0.55) + 20),
                        fill=hexrgb('#22121F'))
    # balloons: top band pair + one on each side panel + one bottom corner
    for cx, cy, r, c1, c2, c3 in (
        (w * 0.5, h * 0.085, 88, '#E63946', '#FFD166', '#F1FAEE'),
        (w * 0.22, h * 0.085, 58, '#2A9D8F', '#E9C46A', '#FFFFFF'),
        (w * 0.78, h * 0.09, 58, '#6A4C93', '#FFCA3A', '#F7FFF7'),
        (w * 0.1, h * 0.52, 86, '#F4A261', '#2A9D8F', '#FFF3E0'),
        (w * 0.9, h * 0.58, 86, '#E63946', '#FFD166', '#F1FAEE'),
        (w * 0.72, h * 0.86, 72, '#6A4C93', '#FFCA3A', '#F7FFF7'),
    ):
        balloon(d, cx, cy, r, c1, c2, c3)
    return img


def art_newyork(img, rnd):
    w, h = img.size
    img.paste(vgrad(w, h, '#101B4A', '#3B2A6B'))
    # big moon in the top band
    img = glow(img, (w * 0.5, h * 0.085), w * 0.3, '#FFE8B0', 0.7)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.44, h * 0.02, w * 0.56, h * 0.12), fill=hexrgb('#FFF2C8'))
    rnd2 = random.Random(5)
    for _ in range(140):
        x, y = rnd2.randint(0, w), rnd2.randint(0, int(h * 0.7))
        s = rnd2.choice((1, 1, 2))
        d.rectangle((x, y, x + s, y + s), fill=hexrgb('#E8F0FF'))
    # skyline: a full row on the bottom band, plus tall towers on the side panels
    def towers(specs, base, seed):
        for tx, th, tw in specs:
            top = base - h * th
            d.rectangle((tx, top, tx + tw, base), fill=hexrgb('#05070E'))
            d.line([(tx, top), (tx + tw, top)], fill=hexrgb('#F4D35E'), width=4)
            if th > 0.3:
                d.polygon([(tx + tw * 0.35, top), (tx + tw * 0.65, top), (tx + tw * 0.5, top - h * 0.07)], fill=hexrgb('#05070E'))
                d.line([(tx + tw * 0.5, top - h * 0.07), (tx + tw * 0.5, top - h * 0.12)], fill=hexrgb('#F4D35E'), width=4)
            window_dots(d, int(tx + 6), int(top + 10), int(tx + tw - 4), int(base - 6), '#FFD75E', step=12, seed=seed + int(tx), size=5)
    towers([(w * 0.02, 0.17, 90), (w * 0.14, 0.22, 76), (w * 0.27, 0.16, 96), (w * 0.4, 0.24, 80),
            (w * 0.52, 0.18, 92), (w * 0.64, 0.23, 84), (w * 0.76, 0.16, 90), (w * 0.88, 0.22, 88)], h * 0.2, 2)
    towers([(w * 0.03, 0.32, 96), (w * 0.16, 0.24, 86), (w * 0.29, 0.38, 92), (w * 0.43, 0.28, 88),
            (w * 0.56, 0.42, 80), (w * 0.68, 0.26, 94), (w * 0.81, 0.34, 86), (w * 0.92, 0.28, 80)], h * 0.89, 3)
    # Empire-State style landmark on each side panel
    for cx in (w * 0.085, w * 0.915):
        top = h * 0.28
        d.rectangle((cx - 22, top, cx + 22, h * 0.86), fill=hexrgb('#05070E'))
        d.rectangle((cx - 12, top - h * 0.08, cx + 12, top), fill=hexrgb('#05070E'))
        d.polygon([(cx - 10, top - h * 0.08), (cx + 10, top - h * 0.08), (cx, top - h * 0.16)], fill=hexrgb('#05070E'))
        window_dots(d, int(cx - 16), int(top + 10), int(cx + 16), int(h * 0.84), '#FFD75E', step=12, seed=int(cx), size=5)
    # street grid across the bottom band
    d.rectangle((0, h * 0.9, w, h), fill=hexrgb('#0A1020'))
    for i in range(5):
        y = h * 0.9 + i * (h * 0.026)
        d.line([(0, y), (w, y)], fill=hexrgb('#1B2A4A'), width=3)
    # taxi-yellow diagonal accent in the top corner
    d.polygon([(0, h * 0.1), (w * 0.14, 0), (w * 0.19, 0), (0, h * 0.16)], fill=hexrgb('#F4D35E'))
    return img


def art_tokyo(img, rnd):
    w, h = img.size
    img.paste(vgrad(w, h, '#F4F1EA', '#DCD6CC'))
    d = ImageDraw.Draw(img)
    # rising sun in the top band
    for cx, cy, r in ((w * 0.5, h * 0.085, w * 0.13), (w * 0.085, h * 0.5, w * 0.075), (w * 0.915, h * 0.5, w * 0.075)):
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=hexrgb('#D7263D'))
    # seigaiha waves over the bottom band and side panels
    img2 = seigaiha(img.copy(), '#1B3A6B', int(h * 0.78), radius=w // 13, line=5)
    img.paste(img2, (0, 0))
    d = ImageDraw.Draw(img)
    # torii gates on the side panels
    for cx in (w * 0.085, w * 0.915):
        top = h * 0.62
        red = '#C1121F'
        d.rectangle((cx - 56, top, cx + 56, top + 18), fill=hexrgb(red))
        d.rectangle((cx - 44, top + 44, cx + 44, top + 58), fill=hexrgb(red))
        d.rectangle((cx - 38, top + 18, cx - 24, h * 0.92), fill=hexrgb(red))
        d.rectangle((cx + 24, top + 18, cx + 38, h * 0.92), fill=hexrgb(red))
        d.rectangle((cx - 8, top - 16, cx + 8, top), fill=hexrgb('#111111'))
    # black ink lines and neon pink accents
    for x in (w * 0.25, w * 0.75):
        d.line([(x, 0), (x, h)], fill=hexrgb('#111111'), width=6)
    d.line([(0, h * 0.24), (w, h * 0.24)], fill=hexrgb('#111111'), width=5)
    d.polygon([(w * 0.62, 0), (w * 0.7, 0), (w * 0.92, h * 0.22), (w * 0.84, h * 0.22)], fill=hexrgb('#F06AA8'))
    # blossom dots
    for cx, cy in ((w * 0.2, h * 0.09), (w * 0.8, h * 0.07), (w * 0.84, h * 0.13), (w * 0.16, h * 0.15)):
        for k in range(5):
            a = k * 2 * math.pi / 5
            d.ellipse((cx + math.cos(a) * 20 - 12, cy + math.sin(a) * 20 - 12,
                       cx + math.cos(a) * 20 + 12, cy + math.sin(a) * 20 + 12), fill=hexrgb('#F28FA8'))
    return img


# ---------------------------------------------------------------------------
# Originals
# ---------------------------------------------------------------------------

def art_kilim(img, rnd):
    w, h = img.size
    d = ImageDraw.Draw(img)
    d.rectangle((0, 0, w, h), fill=hexrgb('#3A0D14'))
    bands = [
        ('#E9D8A6', '#1B3A5C'), ('#C1121F', '#E9D8A6'), ('#1B3A5C', '#E9C46A'),
        ('#2A9D8F', '#E9D8A6'), ('#C1121F', '#1B3A5C'),
    ]
    band_h = h / 11
    for row in range(11):
        y0, y1 = row * band_h, (row + 1) * band_h
        col, accent = bands[row % len(bands)]
        d.rectangle((0, y0, w, y1), fill=hexrgb('#4A0F18' if row % 2 else '#2C0810'))
        cy = (y0 + y1) / 2
        step = w / 12
        for i in range(13):
            cx = i * step
            if row % 2 == 0:
                pts = [(cx, cy - band_h * 0.42), (cx + step * 0.42, cy), (cx, cy + band_h * 0.42), (cx - step * 0.42, cy)]
                d.polygon(pts, outline=hexrgb(col), width=5)
                d.polygon([(cx, cy - band_h * 0.2), (cx + step * 0.2, cy), (cx, cy + band_h * 0.2), (cx - step * 0.2, cy)],
                          fill=hexrgb(accent))
            else:
                d.line([(cx - step * 0.5, y0 + 4), (cx, y1 - 4), (cx + step * 0.5, y0 + 4)], fill=hexrgb(col), width=4)
                d.rectangle((cx - 6, cy - 6, cx + 6, cy + 6), fill=hexrgb(accent))
        d.line([(0, y0), (w, y0)], fill=hexrgb('#E9C46A'), width=2)
    return img


def art_ottoman_tiles(img, rnd):
    w, h = img.size
    d = ImageDraw.Draw(img)
    d.rectangle((0, 0, w, h), fill=hexrgb('#F3F6F4'))
    step = w // 7
    cols = ['#1E6F8E', '#6B1E4E', '#D4A373', '#2A9D8F']
    for row in range(-1, h // step + 2):
        for col in range(-1, w // step + 2):
            cx = col * step + (row % 2) * step / 2
            cy = row * step
            # diamond lattice
            r = step * 0.44
            pts = [(cx, cy - r), (cx + r, cy), (cx, cy + r), (cx - r, cy)]
            d.polygon(pts, outline=hexrgb('#1B4965'), width=3)
            tile_motif(d, cx, cy, step * 0.24, '#1B4965', '#1CA9C9' if (row + col) % 2 else '#2874A6')
            # corner leaves
            for dx, dy in ((-r, -r), (r, -r), (-r, r), (r, r)):
                d.ellipse((cx + dx - 9, cy + dy - 9, cx + dx + 9, cy + dy + 9), fill=hexrgb(cols[(row * 3 + col) % len(cols)]))
    return img


def art_aurora(img, rnd):
    w, h = img.size
    img.paste(vgrad(w, h, '#040A1C', '#0C1B3A'))
    d = ImageDraw.Draw(img)
    rnd2 = random.Random(9)
    for _ in range(90):
        x, y = rnd2.randint(0, w), rnd2.randint(0, int(h * 0.45))
        d.point((x, y), fill=hexrgb('#CFE3FF'))
    ribbons = [('#22FF9E', 0.2), ('#38E8C8', 0.34), ('#7B5CFF', 0.48), ('#E45CFF', 0.6)]
    for color, base in ribbons:
        pts_top, pts_bot = [], []
        for x in range(0, w + 16, 16):
            y = h * base + math.sin(x / 130.0 + base * 9) * 62 + math.sin(x / 47.0 + base) * 22
            pts_top.append((x, y))
            pts_bot.append((x, y + 96 + math.sin(x / 90.0) * 24))
        layer = Image.new('RGB', (w, h), hexrgb(color))
        mask = Image.new('L', (w, h), 0)
        md = ImageDraw.Draw(mask)
        md.polygon(pts_top + list(reversed(pts_bot)), fill=150)
        mask = mask.filter(ImageFilter.GaussianBlur(22))
        img.paste(layer, (0, 0), mask)
    # star field of dots + pine silhouette line
    d = ImageDraw.Draw(img)
    for _ in range(140):
        x, y = rnd2.randint(0, w), rnd2.randint(0, int(h * 0.7))
        r = rnd2.choice((1, 1, 2))
        d.ellipse((x, y, x + r, y + r), fill=hexrgb('#DCEBFF'))
    ground = h * 0.86
    d.rectangle((0, ground, w, h), fill=hexrgb('#020611'))
    for x in range(0, w + 30, 38):
        hh = 90 + (x * 37) % 110
        d.polygon([(x - 30, ground), (x, ground - hh), (x + 30, ground)], fill=hexrgb('#030814'))
    return img


def art_sakura(img, rnd):
    w, h = img.size
    d = ImageDraw.Draw(img)
    d.rectangle((0, 0, w, h), fill=hexrgb('#120E15'))
    rnd2 = random.Random(21)
    # dark branches
    def branch(x0, y0, x1, y1, width):
        d.line([(x0, y0), (x1, y1)], fill=hexrgb('#2A1B20'), width=width)
        if width > 6:
            mx, my = (x0 + x1) / 2, (y0 + y1) / 2
            branch(mx, my, mx + (y1 - y0) * 0.35, my + (x0 - x1) * 0.35, width // 2)
            branch(mx, my, mx - (y1 - y0) * 0.3, my - (x0 - x1) * 0.3, width // 2)
    branch(-30, h * 0.2, w * 0.55, h * 0.72, 26)
    branch(w * 1.05, h * 0.1, w * 0.42, h * 0.52, 22)
    # blossoms
    for _ in range(120):
        cx, cy = rnd2.randint(0, w), rnd2.randint(0, h)
        r = rnd2.randint(8, 26)
        col = rnd2.choice(('#F7A8C4', '#F28BAE', '#FFD1E0', '#E86A9A'))
        for k in range(5):
            a = k * 2 * math.pi / 5 + rnd2.random() * 0.4
            px, py = cx + math.cos(a) * r * 0.62, cy + math.sin(a) * r * 0.62
            d.ellipse((px - r * 0.55, py - r * 0.55, px + r * 0.55, py + r * 0.55), fill=hexrgb(col))
        d.ellipse((cx - r * 0.25, cy - r * 0.25, cx + r * 0.25, cy + r * 0.25), fill=hexrgb('#FFEAF2'))
    # falling petals
    for _ in range(40):
        cx, cy = rnd2.randint(0, w), rnd2.randint(0, h)
        d.ellipse((cx - 6, cy - 3, cx + 6, cy + 3), fill=hexrgb('#F9B6CE'))
    return img


def art_desert(img, rnd):
    w, h = img.size
    img.paste(vgrad(w, h, '#E76F51', '#F4A261'))
    img = glow(img, (w * 0.5, h * 0.085), w * 0.36, '#FFE8B0', 0.9)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.36, h * 0.005, w * 0.64, h * 0.15), fill=hexrgb('#FFF1C9'))
    # dunes: the top band holds a second ridge so the roof panel reads as desert too
    for base, col, crest in ((0.2, '#C2814B', '#F1C58E'), (0.78, '#B06A3A', '#F1C58E'), (0.86, '#8B4A24', '#E7B27A'), (0.94, '#5E3018', '#C98B4A')):
        pts = [(0, h)]
        line = []
        for x in range(0, w + 20, 20):
            y = h * base + math.sin(x / 140.0 + base * 7) * h * 0.06 + math.cos(x / 60.0) * h * 0.015
            pts.append((x, y))
            line.append((x, y))
        pts.append((w, h))
        d.polygon(pts, fill=hexrgb(col))
        d.line(line, fill=hexrgb(crest), width=4)
    # camel caravan silhouette on the bottom ridge
    col = hexrgb('#2E1508')
    for cx in (w * 0.3, w * 0.42, w * 0.54):
        cy = h * 0.9
        d.ellipse((cx - 34, cy - 30, cx + 34, cy + 10), fill=col)
        d.rectangle((cx - 22, cy, cx - 14, cy + 40), fill=col)
        d.rectangle((cx + 14, cy, cx + 22, cy + 40), fill=col)
        d.line([(cx + 30, cy - 6), (cx + 52, cy - 60)], fill=col, width=10)
        d.ellipse((cx + 44, cy - 78, cx + 68, cy - 52), fill=col)
    return img


def art_cyber(img, rnd):
    w, h = img.size
    d = ImageDraw.Draw(img)
    d.rectangle((0, 0, w, h), fill=hexrgb('#0A1120'))
    rnd2 = random.Random(33)
    cyan, pink = '#22D3EE', '#F472B6'
    # circuit traces
    for _ in range(38):
        x, y = rnd2.randint(0, w), rnd2.randint(0, h)
        col = hexrgb(cyan if rnd2.random() < 0.75 else pink)
        pts = [(x, y)]
        for _ in range(rnd2.randint(2, 5)):
            if rnd2.random() < 0.5:
                x += rnd2.choice((-1, 1)) * rnd2.randint(40, 180)
            else:
                y += rnd2.choice((-1, 1)) * rnd2.randint(40, 180)
            pts.append((x, y))
        d.line(pts, fill=col, width=rnd2.choice((3, 4, 6)))
        ex, ey = pts[-1]
        r = rnd2.choice((8, 12, 16))
        d.ellipse((ex - r, ey - r, ex + r, ey + r), outline=col, width=4)
        d.ellipse((ex - r * 0.35, ey - r * 0.35, ex + r * 0.35, ey + r * 0.35), fill=col)
    # hex grid accents
    for row in range(6):
        for col in range(9):
            cx = col * 130 + (row % 2) * 65
            cy = row * 120 + 40
            pts = [(cx + 34 * math.cos(math.radians(60 * k + 30)), cy + 34 * math.sin(math.radians(60 * k + 30))) for k in range(6)]
            d.polygon(pts, outline=hexrgb('#163A55'), width=2)
    return img


def art_carbon(img, rnd):
    w, h = img.size
    img.paste(vgrad(w, h, '#191C21', '#0C0E12'))
    d = ImageDraw.Draw(img)
    step = 26
    for y in range(0, h + step, step):
        for x in range(-step, w + step, step):
            if ((x // step) + (y // step)) % 2 == 0:
                d.polygon([(x, y), (x + step, y + step * 0.5), (x, y + step), (x - step, y + step * 0.5)],
                          fill=hexrgb('#20242B'))
            else:
                d.polygon([(x, y), (x + step, y - step * 0.5), (x, y - step), (x - step, y - step * 0.5)],
                          fill=hexrgb('#14171C'))
    # glossy diagonal sheen
    img = glow(img, (w * 0.36, h * 0.3), w * 0.5, '#3A4250', 0.45)
    d = ImageDraw.Draw(img)
    d.polygon([(w * 0.1, 0), (w * 0.2, 0), (0, h * 0.4), (0, h * 0.25)], fill=hexrgb('#2B3038'))
    return img


def art_tulip(img, rnd):
    w, h = img.size
    d = ImageDraw.Draw(img)
    d.rectangle((0, 0, w, h), fill=hexrgb('#06372C'))
    # all-over tile arcs
    for i in range(8):
        d.arc((-w * 0.2 + i * w * 0.22, -h * 0.4, w * 0.3 + i * w * 0.22, h * 0.7), 0, 360,
              fill=hexrgb('#0B4A3B'), width=8)
    step_x, step_y = w / 4, h / 4
    for row in range(-1, 5):
        for col in range(-1, 5):
            cx = col * step_x + (row % 2) * (step_x / 2)
            base_y = row * step_y + h * 0.08
            stem_col = '#1E7A5A'
            d.line([(cx, base_y + 150), (cx, base_y + 320)], fill=hexrgb(stem_col), width=12)
            d.polygon([(cx, base_y + 250), (cx - 70, base_y + 180), (cx - 14, base_y + 215)], fill=hexrgb(stem_col))
            d.polygon([(cx, base_y + 220), (cx + 72, base_y + 150), (cx + 16, base_y + 190)], fill=hexrgb(stem_col))
            colr = ('#E63946', '#FFD166', '#F77F00', '#F4A6C1')[(row * 3 + col) % 4]
            d.pieslice((cx - 86, base_y - 20, cx + 86, base_y + 166), 180, 360, fill=hexrgb(colr))
            d.polygon([(cx - 86, base_y + 73), (cx - 52, base_y - 56), (cx - 10, base_y + 60)], fill=hexrgb(colr))
            d.polygon([(cx + 86, base_y + 73), (cx + 52, base_y - 56), (cx + 10, base_y + 60)], fill=hexrgb(colr))
            d.polygon([(cx - 32, base_y + 50), (cx, base_y - 78), (cx + 32, base_y + 50)], fill=hexrgb(colr))
    return img


THEMES = {
    # id: (kind, title, tags, art function)
    'galatasaray': ('football', 'Galatasaray Red & Gold', ['football', 'galatasaray', 'red', 'yellow'],
                    football_theme('split-stripes', ('#C8102E', '#FFB81C', '#FFFFFF'))),
    'fenerbahce': ('football', 'Fenerbahce Navy & Gold', ['football', 'fenerbahce', 'navy', 'yellow'],
                   football_theme('vertical', ('#0A1F44', '#FFED00', '#FFFFFF'))),
    'besiktas': ('football', 'Besiktas Black & White', ['football', 'besiktas', 'black', 'white'],
                 football_theme('vertical', ('#111111', '#F4F4F4', '#9A9A9A'))),
    'trabzonspor': ('football', 'Trabzon Claret Split', ['football', 'trabzonspor', 'claret', 'blue'],
                    football_theme('split-stripes', ('#7A1531', '#6CACE4', '#FFFFFF'))),
    'basaksehir': ('football', 'Basaksehir Orange Chevron', ['football', 'basaksehir', 'orange', 'navy'],
                   football_theme('chevron', ('#12284C', '#F58220', '#FFFFFF'))),
    'realmadrid': ('football', 'Madrid White & Gold', ['football', 'realmadrid', 'white', 'gold'],
                   football_theme('pinstripe', ('#E7E4D8', '#C9A227', '#D6D2C4'))),
    'barcelona': ('football', 'Blaugrana Stripes', ['football', 'barcelona', 'blue', 'claret'],
                  football_theme('vertical', ('#004D98', '#A50044', '#EDBB00'))),
    'liverpool': ('football', 'Merseyside Red Ribbons', ['football', 'liverpool', 'red', 'white'],
                  football_theme('ribbons', ('#C8102E', '#FFFFFF', '#8E0B1F'))),
    'bayern': ('football', 'Bavaria Red Diamonds', ['football', 'bayern', 'red', 'diamonds'],
               football_theme('diamonds', ('#DC052D', '#F5F5F5', '#7A0A1A'))),
    'juventus': ('football', 'Turin Black Pinstripe', ['football', 'juventus', 'black', 'white'],
                 football_theme('pinstripe', ('#111111', '#FFFFFF', '#2A2A2A'))),
    'istanbul': ('city', 'Istanbul Neon Skyline', ['city', 'istanbul', 'skyline', 'sunset'], art_istanbul),
    'ankara': ('city', 'Ankara Monument Gold', ['city', 'ankara', 'monument', 'navy'], art_ankara),
    'izmir': ('city', 'Izmir Coast Turquoise', ['city', 'izmir', 'coast', 'clocktower'], art_izmir),
    'antalya': ('city', 'Antalya Sunset Palms', ['city', 'antalya', 'sunset', 'palms'], art_antalya),
    'bursa': ('city', 'Bursa Green Peaks', ['city', 'bursa', 'mountains', 'silk'], art_bursa),
    'cappadocia': ('city', 'Cappadocia Balloons', ['city', 'cappadocia', 'balloons', 'dawn'], art_cappadocia),
    'newyork': ('city', 'New York Night Grid', ['city', 'newyork', 'skyline', 'night'], art_newyork),
    'tokyo': ('city', 'Tokyo Rising Sun', ['city', 'tokyo', 'sun', 'waves'], art_tokyo),
    'kilim': ('custom', 'Anatolian Kilim', ['custom', 'kilim', 'geometric', 'turkish'], art_kilim),
    'ottoman-tiles': ('custom', 'Ottoman Tiles', ['custom', 'tiles', 'geometric', 'turkish'], art_ottoman_tiles),
    'aurora': ('custom', 'Aurora Drift', ['custom', 'aurora', 'gradient', 'night'], art_aurora),
    'sakura': ('custom', 'Sakura Storm', ['custom', 'sakura', 'floral', 'pink'], art_sakura),
    'desert': ('custom', 'Desert Mirage', ['custom', 'desert', 'sand', 'gradient'], art_desert),
    'cyber': ('custom', 'Cyber Circuit', ['custom', 'cyber', 'neon', 'circuit'], art_cyber),
    'carbon': ('custom', 'Carbon Stealth', ['custom', 'carbon', 'stealth', 'dark'], art_carbon),
    'tulip': ('custom', 'Tulip Bloom', ['custom', 'tulip', 'floral', 'turkish'], art_tulip),
}


def render(theme_id: str, vehicle: str) -> Image.Image:
    folder = os.path.join(ROOT, vehicle)
    template = Image.open(os.path.join(folder, 'template.png')).convert('RGBA')
    w, h = template.size
    base = Image.new('RGB', (w, h), (10, 10, 10))
    art = THEMES[theme_id][3]
    painted = art(base, random.Random(theme_id))
    if painted is None:
        painted = base
    result = painted.convert('RGBA')
    result.putalpha(template.getchannel('A'))
    return result


def main():
    total = 0
    for vehicle in VEHICLES:
        out_dir = os.path.join(ROOT, vehicle, 'theme')
        os.makedirs(out_dir, exist_ok=True)
        for theme_id in THEMES:
            img = render(theme_id, vehicle)
            path = os.path.join(out_dir, theme_id + '.png')
            img.save(path, optimize=True)
            total += os.path.getsize(path)
        print(vehicle, 'ok')
    print(f'{len(THEMES) * len(VEHICLES)} theme wraps, {total / 1e6:.1f} MB')


if __name__ == '__main__':
    main()
