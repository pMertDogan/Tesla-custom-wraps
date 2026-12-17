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

import expand_theme_wraps as wrap_x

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
        elif kind == 'hoops':
            d.rectangle((0, 0, w, h), fill=hexrgb(a))
            rows = 8
            band = h / rows
            for i in range(rows):
                if i % 2 == 0:
                    d.rectangle((0, int(i * band), w, int((i + 1) * band) + 1), fill=hexrgb(b))
            for i in range(rows + 1):
                d.line([(0, i * band), (w, i * band)], fill=hexrgb(colors[2]), width=3)
            # diagonal sash to stop the hoops looking like a rugby shirt
            d.polygon([(w * 0.08, 0), (w * 0.2, 0), (w * 0.6, h), (w * 0.48, h)], fill=hexrgb(colors[2]))
        elif kind == 'halves':
            d.rectangle((0, 0, w, h), fill=hexrgb(a))
            d.rectangle((w / 2, 0, w, h), fill=hexrgb(b))
            d.line([(w / 2, 0), (w / 2, h)], fill=hexrgb(colors[2]), width=8)
            for i in range(1, 10):
                x = w * 0.05 * i
                d.line([(x, 0), (x, h)], fill=hexrgb(colors[2]), width=2)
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


def P(**kw):
    base = dict(
        sky1='#0B1F3A', sky2='#14315E', dark='#05070E', a1='#D9B27C',
        a2='#EAC99A', light='#F4F1EA', water='#0E5F76', sun='#FFF1C1', mid='#7A8699',
    )
    base.update(kw)
    return base


# ---------------------------------------------------------------------------
# Top-up: football clubs 11-50
# ---------------------------------------------------------------------------

EXTRA_TEAMS = {
    # Turkish clubs
    'samsunspor': ('Samsunspor Red & White', 'hoops', ('#D71920', '#FFFFFF', '#111111'), ['football', 'samsunspor', 'red', 'white']),
    'konyaspor': ('Konyaspor Green & White', 'vertical', ('#0B6B3A', '#FFFFFF', '#111111'), ['football', 'konyaspor', 'green', 'white']),
    'kayserispor': ('Kayserispor Yellow & Red', 'split-stripes', ('#FFD100', '#C8102E', '#FFFFFF'), ['football', 'kayserispor', 'yellow', 'red']),
    'antalyaspor': ('Antalyaspor Red & White', 'ribbons', ('#C8102E', '#FFFFFF', '#6E0817'), ['football', 'antalyaspor', 'red', 'white']),
    'alanyaspor': ('Alanyaspor Orange & Green', 'chevron', ('#1E7A3C', '#F58220', '#FFFFFF'), ['football', 'alanyaspor', 'orange', 'green']),
    'gaziantepfk': ('Gaziantep Red & Black', 'halves', ('#C8102E', '#111111', '#FFFFFF'), ['football', 'gaziantep', 'red', 'black']),
    'goztepe': ('Goztepe Yellow & Red', 'sash', ('#FFD100', '#C8102E', '#111111'), ['football', 'goztepe', 'yellow', 'red']),
    'kasimpasa': ('Kasimpasa Navy & Red', 'hoops', ('#0A1F44', '#C8102E', '#FFFFFF'), ['football', 'kasimpasa', 'navy', 'red']),
    'rizespor': ('Rizespor Blue & Green', 'split-stripes', ('#1B5FA8', '#1E7A3C', '#FFFFFF'), ['football', 'rizespor', 'blue', 'green']),
    'bursaspor': ('Bursaspor Green & White', 'vertical', ('#0E7A3C', '#FFFFFF', '#111111'), ['football', 'bursaspor', 'green', 'white']),
    # Europe
    'mancity': ('Manchester City Sky Blue', 'vertical', ('#6CABDD', '#FFFFFF', '#0A1F44'), ['football', 'mancity', 'blue', 'white']),
    'manutd': ('Manchester United Red Devil', 'split-stripes', ('#DA291C', '#FFFFFF', '#111111'), ['football', 'manutd', 'red', 'white']),
    'arsenal': ('Arsenal Gunners Red', 'sash', ('#EF0107', '#FFFFFF', '#023474'), ['football', 'arsenal', 'red', 'white']),
    'chelsea': ('Chelsea Royal Blue', 'vertical', ('#034694', '#FFFFFF', '#DBA111'), ['football', 'chelsea', 'blue', 'white']),
    'tottenham': ('Tottenham Lilywhite', 'pinstripe', ('#E8E6DF', '#132257', '#CFCCC2'), ['football', 'tottenham', 'white', 'navy']),
    'newcastle': ('Newcastle Magpies', 'hoops', ('#111111', '#FFFFFF', '#8A8A8A'), ['football', 'newcastle', 'black', 'white']),
    'psg': ('Paris Saint-Germain', 'sash', ('#004170', '#DA291C', '#FFFFFF'), ['football', 'psg', 'blue', 'red']),
    'marseille': ('Olympique Marseille', 'chevron', ('#1B6FA8', '#FFFFFF', '#2FAEE0'), ['football', 'marseille', 'blue', 'white']),
    'monaco': ('AS Monaco Rouge & Blanc', 'split-stripes', ('#CE1126', '#FFFFFF', '#111111'), ['football', 'monaco', 'red', 'white']),
    'inter': ('Inter Milan Nerazzurri', 'pinstripe', ('#0B1F4B', '#2FAEE0', '#111111'), ['football', 'inter', 'navy', 'black']),
    'acmilan': ('AC Milan Rossoneri', 'vertical', ('#FB090B', '#111111', '#FFFFFF'), ['football', 'acmilan', 'red', 'black']),
    'napoli': ('Napoli Sky Blue', 'halves', ('#12A0D7', '#FFFFFF', '#0B6E98'), ['football', 'napoli', 'blue', 'white']),
    'roma': ('AS Roma Giallorossi', 'split-stripes', ('#8E1F2F', '#F0BC42', '#3A0A12'), ['football', 'roma', 'maroon', 'gold']),
    'lazio': ('Lazio Biancocelesti', 'ribbons', ('#0B3C5D', '#87D8F7', '#062A42'), ['football', 'lazio', 'blue', 'white']),
    'dortmund': ('Borussia Dortmund Yellow Wall', 'sash', ('#FDE100', '#111111', '#FFFFFF'), ['football', 'dortmund', 'yellow', 'black']),
    'leverkusen': ('Bayer Leverkusen Werkself', 'halves', ('#E32221', '#111111', '#FFFFFF'), ['football', 'leverkusen', 'red', 'black']),
    'atletico': ('Atletico Madrid Rojiblanco', 'vertical', ('#CB3524', '#FFFFFF', '#23306D'), ['football', 'atletico', 'red', 'white']),
    'sevilla': ('Sevilla FC Rojiblanco', 'ribbons', ('#D71920', '#FFFFFF', '#7A0A12'), ['football', 'sevilla', 'red', 'white']),
    'valencia': ('Valencia Che Orange', 'chevron', ('#111111', '#F58220', '#FFFFFF'), ['football', 'valencia', 'orange', 'black']),
    'ajax': ('Ajax Amsterdam', 'halves', ('#D2122E', '#FFFFFF', '#111111'), ['football', 'ajax', 'red', 'white']),
    'psv': ('PSV Eindhoven', 'split-stripes', ('#EE2B2B', '#FFFFFF', '#111111'), ['football', 'psv', 'red', 'white']),
    'feyenoord': ('Feyenoord Rotterdam', 'hoops', ('#D71920', '#FFFFFF', '#111111'), ['football', 'feyenoord', 'red', 'white']),
    'benfica': ('Benfica Lisbon Eagles', 'sash', ('#D71920', '#FFFFFF', '#C8102E'), ['football', 'benfica', 'red', 'white']),
    'porto': ('FC Porto Dragoes', 'vertical', ('#0B3C8C', '#FFFFFF', '#5C9CE6'), ['football', 'porto', 'blue', 'white']),
    'sporting': ('Sporting Lisbon Lions', 'hoops', ('#008248', '#FFFFFF', '#111111'), ['football', 'sporting', 'green', 'white']),
    'celtic': ('Celtic Glasgow Hoops', 'hoops', ('#018749', '#FFFFFF', '#D4AF37'), ['football', 'celtic', 'green', 'white']),
    'rangers': ('Rangers Ibrox Blue', 'vertical', ('#0B2265', '#FFFFFF', '#D71920'), ['football', 'rangers', 'blue', 'white']),
    # South America
    'boca': ('Boca Juniors Azul & Oro', 'sash', ('#0A1F5C', '#F4C430', '#FFFFFF'), ['football', 'boca', 'blue', 'gold']),
    'river': ('River Plate Millonarios', 'sash', ('#FFFFFF', '#D71920', '#111111'), ['football', 'river', 'white', 'red']),
    'flamengo': ('Flamengo Rubro-Negro', 'hoops', ('#C8102E', '#111111', '#FFFFFF'), ['football', 'flamengo', 'red', 'black']),
}


# ---------------------------------------------------------------------------
# City painter building blocks
# ---------------------------------------------------------------------------

def _eiffel(d, cx, top, base, w, col, lw=10):
    for fit in (-1, 1):
        pts = [(cx + fit * w * 0.6, base), (cx + fit * w * 0.34, top + (base - top) * 0.62),
               (cx + fit * w * 0.16, top + (base - top) * 0.3), (cx, top)]
        d.line(pts, fill=col, width=lw)
    d.arc((cx - w * 0.56, base - w * 0.62, cx + w * 0.56, base + w * 0.18), 180, 360, fill=col, width=lw)
    for frac, half in ((0.42, 0.46), (0.68, 0.32), (0.86, 0.62)):
        y = top + (base - top) * frac
        d.line([(cx - w * half, y), (cx + w * half, y)], fill=col, width=lw)
    for i in range(4):
        y = top + (base - top) * (0.5 + i * 0.09)
        d.line([(cx - w * 0.2, y), (cx + w * 0.2, y)], fill=col, width=max(2, lw // 3))
    d.line([(cx, top - w * 0.34), (cx, top)], fill=col, width=lw)


def _clock_tower(d, cx, top, base, w, col, face='#FFF6DC', accent='#2B1B10'):
    span = base - top
    d.rectangle((cx - w / 2, top + span * 0.2, cx + w / 2, base), fill=col)
    d.rectangle((cx - w * 0.62, top + span * 0.17, cx + w * 0.62, top + span * 0.21), fill=col)
    d.polygon([(cx - w * 0.58, top + span * 0.2), (cx + w * 0.58, top + span * 0.2), (cx, top)], fill=col)
    r = w * 0.34
    fy = top + span * 0.3
    d.ellipse((cx - r, fy - r, cx + r, fy + r), fill=hexrgb(face), outline=hexrgb(accent), width=max(3, int(w * 0.06)))
    d.line([(cx, fy), (cx, fy - r * 0.55)], fill=hexrgb(accent), width=4)
    d.line([(cx, fy), (cx + r * 0.45, fy)], fill=hexrgb(accent), width=4)
    for i in range(4):
        y = top + span * (0.55 + i * 0.1)
        d.rectangle((cx - w * 0.16, y, cx + w * 0.16, y + span * 0.045), fill=hexrgb(accent))


def _onion_dome(d, cx, base_y, r, col, trim):
    d.rectangle((cx - r * 0.36, base_y - r * 0.25, cx + r * 0.36, base_y), fill=hexrgb(col))
    d.ellipse((cx - r, base_y - r * 1.85, cx + r, base_y - r * 0.2), fill=hexrgb(col))
    d.polygon([(cx - r * 0.3, base_y - r * 1.82), (cx + r * 0.3, base_y - r * 1.82), (cx, base_y - r * 2.5)], fill=hexrgb(col))
    d.line([(cx, base_y - r * 2.5), (cx, base_y - r * 2.95)], fill=hexrgb(trim), width=max(3, int(r * 0.09)))
    d.line([(cx - r * 0.22, base_y - r * 2.68), (cx + r * 0.22, base_y - r * 2.68)], fill=hexrgb(trim), width=max(3, int(r * 0.09)))
    d.line([(cx, base_y - r * 1.75), (cx, base_y - r * 0.25)], fill=hexrgb(trim), width=max(3, int(r * 0.07)))


def _arcade(d, x0, x1, top, bottom, col, hole, arches):
    d.rectangle((x0, top, x1, bottom), fill=hexrgb(col))
    step = (x1 - x0) / arches
    h = bottom - top
    for i in range(arches):
        cx = x0 + (i + 0.5) * step
        aw = min(step * 0.64, max(4.0, h * 1.1))
        ax0, ax1 = cx - aw / 2, cx + aw / 2
        rad = min(aw / 2, h * 0.3)
        arch_top = top + h * 0.3
        d.pieslice((cx - rad, arch_top - rad, cx + rad, arch_top + rad), 180, 360, fill=hexrgb(hole))
        d.rectangle((ax0, arch_top, ax1, bottom - h * 0.1), fill=hexrgb(hole))


def _gable_house(d, x, base, w, h, col, trim, window_col):
    d.rectangle((x, base - h, x + w, base), fill=hexrgb(col))
    # stepped Amsterdam gable
    d.rectangle((x - w * 0.05, base - h - h * 0.1, x + w * 0.05, base - h), fill=hexrgb(trim))
    d.rectangle((x + w * 0.2, base - h - h * 0.1, x + w * 0.8, base - h), fill=hexrgb(col))
    d.rectangle((x + w * 0.17, base - h - h * 0.2, x + w * 0.3, base - h - h * 0.1), fill=hexrgb(trim))
    d.rectangle((x + w * 0.38, base - h - h * 0.26, x + w * 0.62, base - h - h * 0.1), fill=hexrgb(col))
    d.rectangle((x + w * 0.35, base - h - h * 0.32, x + w * 0.65, base - h - h * 0.26), fill=hexrgb(trim))
    # windows
    cols = max(1, int(w // (w * 0.42)))
    for r in range(3):
        for c in range(cols):
            wy = base - h + h * (0.14 + r * 0.28)
            wx = x + w * (0.18 + c * 0.36)
            d.rectangle((wx, wy, wx + w * 0.2, wy + h * 0.18), fill=hexrgb(window_col))
            d.rectangle((wx, wy, wx + w * 0.2, wy + h * 0.18), outline=hexrgb(trim), width=2)


def _palm(d, cx, base, h, col, col2=None, lean=0, scale=1.0):
    col2 = col2 or col
    d.line([(cx, base), (cx + lean, base - h)], fill=hexrgb(col), width=int(18 * scale))
    for k in range(8):
        a = math.radians(-170 + k * 22)
        d.line([(cx + lean, base - h), (cx + lean + math.cos(a) * h * 0.72, base - h + math.sin(a) * h * 0.5)],
               fill=hexrgb(col if k % 2 else col2), width=int(18 * scale))


def _tower_block(d, x, base, w, h, col, window_col, seed=1, step=12, size=4, roof=True):
    top = base - h
    d.rectangle((x, top, x + w, base), fill=hexrgb(col))
    if roof:
        d.line([(x, top), (x + w, top)], fill=hexrgb(window_col), width=4)
    window_dots(d, int(x + 6), int(top + 10), int(x + w - 4), int(base - 6), window_col, step=step, seed=seed + int(x), size=size)
    return top


def _sail(d, cx, base, w, h, col, trim=None):
    # one Sydney-opera style shell
    d.pieslice((cx - w, base - h * 1.6, cx + w, base + h * 0.6), 180, 360, fill=hexrgb(col))
    d.polygon([(cx - w, base), (cx, base), (cx - w * 0.15, base - h * 1.35)], fill=hexrgb(col))
    if trim:
        d.line([(cx - w * 0.95, base), (cx - w * 0.25, base - h * 1.15)], fill=hexrgb(trim), width=4)


def _ship(d, cx, base, w, col, accent):
    d.polygon([(cx - w * 0.5, base - w * 0.1), (cx + w * 0.5, base - w * 0.1), (cx + w * 0.38, base), (cx - w * 0.38, base)], fill=hexrgb(col))
    d.rectangle((cx - w * 0.3, base - w * 0.2, cx + w * 0.3, base - w * 0.1), fill=hexrgb(col))
    for fx in (-0.18, 0.0, 0.18):
        d.rectangle((cx + fx * w - w * 0.035, base - w * 0.34, cx + fx * w + w * 0.035, base - w * 0.2), fill=hexrgb(accent))
    d.line([(cx, base - w * 0.34), (cx, base - w * 0.5)], fill=hexrgb(col), width=5)
    d.line([(cx - w * 0.16, base - w * 0.62), (cx + w * 0.16, base - w * 0.62)], fill=hexrgb(accent), width=4)
    for i in range(4):
        y = base + w * 0.04 + i * w * 0.05
        d.arc((cx - w * (0.4 - i * 0.05), y, cx + w * (0.4 - i * 0.05), y + w * 0.16), 200, 340, fill=hexrgb('#FFFFFF'), width=3)


# ---------------------------------------------------------------------------
# Generic city painters (palette + variant driven, all clipped to the frame)
# ---------------------------------------------------------------------------

def cp_eiffel(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.085), w * 0.34, p['sun'], 0.75)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.42, h * 0.01, w * 0.58, h * 0.13), fill=hexrgb(p['sun']))
    for sx, sy in ((w * 0.24, h * 0.05), (w * 0.76, h * 0.06), (w * 0.31, h * 0.1), (w * 0.68, h * 0.11)):
        star(d, sx, sy, 14, p['a2'])
    _eiffel(d, w * 0.5, h * 0.02, h * 0.2, w * 0.1, hexrgb(p['dark']), lw=7)
    _eiffel(d, w * 0.095, h * 0.22, h * 0.9, w * 0.11, hexrgb(p['dark']), lw=12)
    _eiffel(d, w * 0.905, h * 0.22, h * 0.9, w * 0.11, hexrgb(p['dark']), lw=12)
    # Seine and bridge along the bottom band
    d.rectangle((0, h * 0.86, w, h), fill=hexrgb(p['water']))
    for i in range(5):
        y = h * 0.88 + i * h * 0.024
        d.line([(0, y), (w, y + 4)], fill=hexrgb(p['a1']), width=3)
    d.line([(w * 0.2, h * 0.855), (w * 0.8, h * 0.855)], fill=hexrgb(p['dark']), width=8)
    for x in (w * 0.3, w * 0.42, w * 0.54, w * 0.66):
        d.arc((x - 40, h * 0.815, x + 40, h * 0.9), 180, 360, fill=hexrgb(p['dark']), width=6)
    return img


def cp_bigben(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.085), w * 0.32, p['sun'], 0.65)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.42, h * 0.015, w * 0.58, h * 0.125), fill=hexrgb(p['sun']))
    for sx, sy in ((w * 0.24, h * 0.06), (w * 0.74, h * 0.07), (w * 0.8, h * 0.04)):
        star(d, sx, sy, 13, p['a2'])
    _clock_tower(d, w * 0.095, h * 0.2, h * 0.9, w * 0.13, hexrgb(p['dark']), face=p['a2'], accent='#1B1208')
    _clock_tower(d, w * 0.905, h * 0.28, h * 0.86, w * 0.08, hexrgb(p['dark']), face=p['a2'], accent='#1B1208')
    # London Eye on the bottom right / side
    cy, cx, r = h * 0.55, w * 0.5, w * 0.1
    d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=hexrgb(p['a1']), width=6)
    for k in range(12):
        a = k * math.pi / 6
        d.line([(cx, cy), (cx + math.cos(a) * r, cy + math.sin(a) * r)], fill=hexrgb(p['a1']), width=2)
    # Westminster bridge arches + Thames
    d.rectangle((0, h * 0.9, w, h), fill=hexrgb(p['water']))
    _arcade(d, 0, w, h * 0.81, h * 0.9, p['dark'], p['sky2'], 8)
    for i in range(3):
        d.line([(0, h * 0.92 + i * h * 0.02), (w, h * 0.92 + i * h * 0.02)], fill=hexrgb(p['a1']), width=3)
    return img


def cp_colosseum(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.08), w * 0.34, p['sun'], 0.7)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.42, h * 0.01, w * 0.58, h * 0.125), fill=hexrgb(p['sun']))
    _arcade(d, w * 0.28, w * 0.72, h * 0.06, h * 0.19, p['a1'], p['sky2'], 7)
    _arcade(d, w * 0.02, w * 0.98, h * 0.8, h * 0.87, p['a1'], p['sky2'], 14)
    _arcade(d, w * 0.02, w * 0.98, h * 0.87, h * 0.94, p['dark'], p['sky2'], 14)
    for cx in (w * 0.095, w * 0.905):
        for yy in (h * 0.24, h * 0.46, h * 0.68):
            d.rectangle((cx - 26, yy, cx + 26, yy + h * 0.16), fill=hexrgb(p['a1']))
            d.rectangle((cx - 34, yy - 16, cx + 34, yy + 4), fill=hexrgb(p['a2']))
            d.line([(cx - 14, yy + 10), (cx - 14, yy + h * 0.15)], fill=hexrgb(p['dark']), width=6)
            d.line([(cx + 14, yy + 10), (cx + 14, yy + h * 0.15)], fill=hexrgb(p['dark']), width=6)
            for k in range(3):
                d.polygon([(cx - 20 + k * 16, yy + 4), (cx - 12 + k * 16, yy - 16), (cx - 4 + k * 16, yy + 4)], fill=hexrgb(p['a2']))
    for cx in (w * 0.3, w * 0.7):
        _pine(d, cx, h * 0.98, h * 0.22, p['dark'])
    return img


def _pine(d, cx, base, h, col):
    d.rectangle((cx - 6, base - h * 0.25, cx + 6, base), fill=hexrgb(col))
    for k in range(3):
        y0 = base - h * (0.22 + k * 0.24)
        d.polygon([(cx - h * (0.26 - k * 0.05), y0), (cx, y0 - h * 0.36), (cx + h * (0.26 - k * 0.05), y0)], fill=hexrgb(col))


def cp_tvtower(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.08), w * 0.3, p['sun'], 0.5)
    d = ImageDraw.Draw(img)
    # flag colours across the top band
    for i, col in enumerate((p['dark'], p['a1'], p['a2'])):
        d.polygon([(w * (0.32 + i * 0.12), h * 0.03), (w * (0.44 + i * 0.12), h * 0.03),
                   (w * (0.4 + i * 0.12), h * 0.18), (w * (0.28 + i * 0.12), h * 0.18)], fill=hexrgb(col))
    # TV tower on the left, Brandenburg-style columns on the right and bottom
    cx = w * 0.095
    d.line([(cx, h * 0.92), (cx, h * 0.3)], fill=hexrgb(p['dark']), width=16)
    d.ellipse((cx - 46, h * 0.3, cx + 46, h * 0.42), fill=hexrgb(p['a1']))
    d.ellipse((cx - 30, h * 0.31, cx + 30, h * 0.4), fill=hexrgb(p['a2']))
    d.line([(cx, h * 0.3), (cx, h * 0.2)], fill=hexrgb(p['dark']), width=6)
    d.rectangle((cx - 60, h * 0.88, cx + 60, h * 0.94), fill=hexrgb(p['dark']))
    cx2 = w * 0.905
    d.rectangle((cx2 - 70, h * 0.42, cx2 + 70, h * 0.47), fill=hexrgb(p['dark']))
    for i in range(5):
        x = cx2 - 56 + i * 28
        d.rectangle((x - 7, h * 0.47, x + 7, h * 0.9), fill=hexrgb(p['a2']))
    d.rectangle((cx2 - 78, h * 0.38, cx2 + 78, h * 0.42), fill=hexrgb(p['dark']))
    d.polygon([(cx2 - 26, h * 0.38), (cx2 + 26, h * 0.38), (cx2 + 12, h * 0.33), (cx2 - 12, h * 0.33)], fill=hexrgb(p['dark']))
    for i in range(7):
        x = w * 0.2 + i * w * 0.1
        d.rectangle((x - 16, h * 0.84, x + 16, h * 0.92), fill=hexrgb(p['a2']))
        d.rectangle((x - 20, h * 0.8, x + 20, h * 0.84), fill=hexrgb(p['dark']))
    # street of colourful lights
    for i in range(10):
        d.ellipse((w * (0.08 + i * 0.09), h * 0.95, w * (0.11 + i * 0.09), h * 0.98), fill=hexrgb(p['a1'] if i % 2 else p['sun']))
    return img


def cp_canal(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.08), w * 0.3, p['sun'], 0.45)
    d = ImageDraw.Draw(img)
    for band, base, hh in ((0, h * 0.19, 0.16), (1, h * 0.88, 0.2)):
        x = w * 0.02
        i = 0
        while x < w * 0.98:
            bw = w * (0.07 + (i % 3) * 0.018)
            col = (p['a1'], p['a2'], p['mid'], p['a1'])[i % 4]
            _gable_house(d, x, base, bw, h * (hh + (i % 2) * 0.03), col, p['light'], p['dark'])
            x += bw + w * 0.012
            i += 1
    for cx, col in ((w * 0.095, p['a1']), (w * 0.905, p['mid'])):
        _gable_house(d, cx - w * 0.075, h * 0.86, w * 0.15, h * 0.5, col, p['light'], p['dark'])
    # canal water
    d.rectangle((0, h * 0.88, w, h), fill=hexrgb(p['water']))
    for i in range(4):
        y = h * 0.9 + i * h * 0.024
        d.line([(0, y), (w, y)], fill=hexrgb(p['a2']), width=3)
    # bikes / tulip dots
    for cx in (w * 0.32, w * 0.5, w * 0.68):
        d.ellipse((cx - 26, h * 0.03, cx + 26, h * 0.09), fill=hexrgb(p['a1']))
        d.ellipse((cx - 8, h * 0.04, cx + 8, h * 0.08), fill=hexrgb(p['dark']))
    return img


def cp_spires(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.85), w * 0.45, p['a1'], 0.35)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.42, h * 0.02, w * 0.58, h * 0.12), fill=hexrgb(p['sun']))
    # gothic skyline in the top and bottom bands
    for base, scale in ((h * 0.2, 0.3), (h * 0.9, 0.4)):
        x = w * 0.05
        i = 0
        while x < w * 0.95:
            bw = w * (0.05 + (i % 3) * 0.025)
            bh = h * scale * (0.55 + (i % 4) * 0.15)
            col = p['dark']
            d.rectangle((x, base - bh, x + bw, base), fill=hexrgb(col))
            d.polygon([(x - 4, base - bh), (x + bw / 2, base - bh - h * 0.07), (x + bw + 4, base - bh)], fill=hexrgb(col))
            for k in range(2):
                d.rectangle((x + bw * (0.2 + k * 0.4), base - bh * 0.7, x + bw * (0.34 + k * 0.4), base - bh * 0.45), fill=hexrgb(p['a1']))
            if i % 3 == 0:
                d.line([(x + bw / 2, base - bh - h * 0.07), (x + bw / 2, base - bh - h * 0.12)], fill=hexrgb(p['dark']), width=4)
            x += bw + w * 0.012
            i += 1
    _clock_tower(d, w * 0.095, h * 0.24, h * 0.9, w * 0.12, hexrgb(p['dark']), face=p['sun'], accent=p['sky1'])
    _clock_tower(d, w * 0.905, h * 0.3, h * 0.9, w * 0.1, hexrgb(p['dark']), face=p['sun'], accent=p['sky1'])
    d.rectangle((0, h * 0.93, w, h), fill=hexrgb(p['water']))
    for i in range(3):
        d.line([(0, h * 0.94 + i * h * 0.018), (w, h * 0.94 + i * h * 0.018)], fill=hexrgb(p['a1']), width=3)
    return img


def cp_onion(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    d = ImageDraw.Draw(img)
    rnd = random.Random(7)
    for _ in range(90):
        x, y = rnd.randint(0, w), rnd.randint(0, h)
        d.rectangle((x, y, x + 2, y + 2), fill=hexrgb('#DCEBFF'))
    cols = [p['a1'], p['a2'], p['mid'], p['sun'], p['a1']]
    # big domes on the side panels
    for cx, base, r in ((w * 0.095, h * 0.86, 66), (w * 0.905, h * 0.86, 66)):
        _onion_dome(d, cx, base, r, cols[int(cx) % 3], p['a2'])
        d.rectangle((cx - 60, h * 0.86, cx + 60, h * 0.92), fill=hexrgb(p['dark']))
    # row of rainbow domes along the bottom band and small ones on top
    for i in range(6):
        cx = w * (0.2 + i * 0.12)
        _onion_dome(d, cx, h * 0.96, w * 0.042, cols[i % len(cols)], p['a2'])
    for i in range(7):
        _onion_dome(d, w * (0.16 + i * 0.113), h * 0.19, w * 0.03, cols[(i + 2) % len(cols)], p['a2'])
    # Kremlin-style wall with arches
    _arcade(d, 0, w, h * 0.9, h * 0.94, p['dark'], p['sky2'], 16)
    return img


def cp_parthenon(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.08), w * 0.34, p['sun'], 0.65)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.42, h * 0.01, w * 0.58, h * 0.12), fill=hexrgb(p['sun']))

    def temple(x0, x1, base, height, cols_n):
        mid = (x0 + x1) / 2
        d.polygon([(x0 - 10, base - height * 0.72), (x1 + 10, base - height * 0.72), (mid, base - height)], fill=hexrgb(p['a1']))
        d.rectangle((x0 - 8, base - height * 0.72, x1 + 8, base - height * 0.62), fill=hexrgb(p['a2']))
        for i in range(cols_n):
            x = x0 + i * (x1 - x0) / (cols_n - 1)
            d.rectangle((x - 14, base - height * 0.62, x + 14, base - height * 0.1), fill=hexrgb(p['a1']))
            d.line([(x - 8, base - height * 0.58), (x - 8, base - height * 0.14)], fill=hexrgb(p['a2']), width=5)
        d.rectangle((x0 - 14, base - height * 0.1, x1 + 14, base), fill=hexrgb(p['a1']))
    temple(w * 0.3, w * 0.7, h * 0.18, h * 0.16, 6)
    temple(w * 0.16, w * 0.84, h * 0.92, h * 0.3, 9)
    # olive branches on the side panels
    for cx in (w * 0.09, w * 0.91):
        for i in range(7):
            y = h * (0.3 + i * 0.08)
            d.ellipse((cx - 26, y, cx + 26, y + h * 0.035), fill=hexrgb(p['dark']))
            d.ellipse((cx - 10, y - 14, cx + 12, y + 10), fill=hexrgb(p['a2']))
    # sea strip
    d.rectangle((0, h * 0.95, w, h), fill=hexrgb(p['water']))
    return img


def cp_palace(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.08), w * 0.3, p['sun'], 0.5)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.42, h * 0.02, w * 0.58, h * 0.12), fill=hexrgb(p['sun']))
    _arcade(d, w * 0.24, w * 0.76, h * 0.05, h * 0.18, p['a1'], p['sky2'], 7)
    _arcade(d, w * 0.02, w * 0.98, h * 0.78, h * 0.9, p['a1'], p['sky2'], 13)
    d.rectangle((0, h * 0.9, w, h * 0.94), fill=hexrgb(p['a2']))
    for cx in (w * 0.09, w * 0.91):
        d.rectangle((cx - 40, h * 0.24, cx + 40, h * 0.86), fill=hexrgb(p['a1']))
        d.polygon([(cx - 52, h * 0.24), (cx + 52, h * 0.24), (cx, h * 0.13)], fill=hexrgb(p['dark']))
        for k in range(4):
            y = h * (0.32 + k * 0.12)
            d.rectangle((cx - 18, y, cx + 18, y + h * 0.06), fill=hexrgb(p['sky2']))
            d.rectangle((cx - 22, y - 8, cx + 22, y), fill=hexrgb(p['a2']))
        d.line([(cx, h * 0.13), (cx, h * 0.06)], fill=hexrgb(p['a2']), width=5)
        d.polygon([(cx, h * 0.065), (cx + 34, h * 0.085), (cx, h * 0.105)], fill=hexrgb(p['a2']))
    # fountain plaza
    d.ellipse((w * 0.38, h * 0.94, w * 0.62, h * 1.0), fill=hexrgb(p['water']))
    return img


def cp_bridge(img, p, kind='cable'):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.08), w * 0.36, p['sun'], 0.7)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.42, h * 0.01, w * 0.58, h * 0.12), fill=hexrgb(p['sun']))
    if kind == 'cable':
        # cable-stayed bridge in the top band + reflection
        for base, scale in ((h * 0.18, 1.0), (h * 0.86, 0.75)):
            py = base - h * 0.1 * scale
            for px in (w * 0.32, w * 0.68):
                d.polygon([(px - 16 * scale, base), (px - 8 * scale, py - h * 0.21 * scale), (px + 8 * scale, py - h * 0.21 * scale), (px + 16 * scale, base)], fill=hexrgb(p['dark']))
                for k in range(5):
                    d.line([(px, py - h * 0.2 * scale), (px + (90 + k * 55) * scale * (1 if px < w * 0.5 else -1), base)], fill=hexrgb(p['a1']), width=4)
                    d.line([(px, py - h * 0.2 * scale), (px - (90 + k * 55) * scale * (1 if px < w * 0.5 else -1), base)], fill=hexrgb(p['a1']), width=4)
            d.line([(w * 0.03, base), (w * 0.97, base)], fill=hexrgb(p['dark']), width=12)
            d.line([(w * 0.03, base - 8 * scale), (w * 0.97, base - 8 * scale)], fill=hexrgb(p['a2']), width=4)
        d.rectangle((0, h * 0.9, w, h), fill=hexrgb(p['water']))
        for i in range(4):
            y = h * 0.92 + i * h * 0.018
            d.line([(0, y), (w, y)], fill=hexrgb(p['a2']), width=3)
    else:
        # stone arch bridge + river, optional city walls crenellation
        base = h * 0.82
        _arcade(d, 0, w, base, base + h * 0.1, p['a1'], p['sky2'] if kind == 'walls' else p['water'], 10)
        d.rectangle((0, base - h * 0.02, w, base), fill=hexrgb(p['a1']))
        if kind == 'walls':
            for x in range(0, w + 20, 44):
                d.rectangle((x, base - h * 0.045, x + 24, base - h * 0.02), fill=hexrgb(p['a1']))
            _arcade(d, w * 0.25, w * 0.75, h * 0.04, h * 0.18, p['a1'], p['sky2'], 6)
            d.rectangle((0, h * 0.93, w, h), fill=hexrgb(p['dark']))
        else:
            d.rectangle((0, h * 0.93, w, h), fill=hexrgb(p['water']))
            for i in range(4):
                y = h * 0.94 + i * h * 0.015
                d.line([(0, y), (w, y)], fill=hexrgb(p['a2']), width=3)
        # side towers / trees
        for cx in (w * 0.09, w * 0.91):
            d.rectangle((cx - 30, h * 0.34, cx + 30, h * 0.8), fill=hexrgb(p['dark'] if kind != 'walls' else p['a1']))
            d.polygon([(cx - 40, h * 0.34), (cx + 40, h * 0.34), (cx, h * 0.25)], fill=hexrgb(p['dark']))
            for k in range(3):
                d.rectangle((cx - 12, h * (0.44 + k * 0.1), cx + 12, h * (0.48 + k * 0.1)), fill=hexrgb(p['a2']))
    return img


def cp_dome(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.08), w * 0.34, p['sun'], 0.55)
    d = ImageDraw.Draw(img)
    col = hexrgb(p['a1'])
    col2 = hexrgb(p['a2'])
    dark = hexrgb(p['dark'])
    for sx, sy in ((w * 0.2, h * 0.06), (w * 0.8, h * 0.07), (w * 0.3, h * 0.1), (w * 0.7, h * 0.1)):
        star(d, sx, sy, 16, p['sun'])

    def mosque(cx, base, scale, big=True):
        dome_r = w * 0.09 * scale
        d.rectangle((cx - dome_r * 0.9, base - dome_r * 0.3, cx + dome_r * 0.9, base), fill=col)
        d.pieslice((cx - dome_r, base - dome_r * 1.3, cx + dome_r, base + dome_r * 0.7), 180, 360, fill=col)
        d.rectangle((cx - dome_r, base - dome_r * 0.3, cx + dome_r, base), fill=col)
        d.line([(cx, base - dome_r * 1.3), (cx, base - dome_r * 1.55)], fill=col2, width=max(4, int(6 * scale)))
        # half domes
        for s in (-1, 1):
            hr = dome_r * 0.5
            d.pieslice((cx + s * dome_r * 1.1 - hr, base - hr * 0.9, cx + s * dome_r * 1.1 + hr, base + hr * 1.1), 180, 360, fill=col)
        # minarets
        for s in (-1, 1):
            mx = cx + s * dome_r * 1.9
            d.rectangle((mx - 5 * scale, base - dome_r * 3.6, mx + 5 * scale, base), fill=col)
            d.polygon([(mx - 11 * scale, base - dome_r * 3.6), (mx + 11 * scale, base - dome_r * 3.6), (mx, base - dome_r * 4.2)], fill=col)
            for k in range(2):
                by = base - dome_r * (2.3 + k * 0.8)
                d.rectangle((mx - 12 * scale, by, mx + 12 * scale, by + 10 * scale), fill=col2)
        # arched windows
        for k in range(3):
            wx = cx - dome_r * 0.5 + k * dome_r * 0.5
            d.pieslice((wx - 12 * scale, base - dome_r * 0.85, wx + 12 * scale, base - dome_r * 0.6), 180, 360, fill=col2)
    mosque(w * 0.5, h * 0.19, 0.55)
    mosque(w * 0.5, h * 0.93, 1.0)
    mosque(w * 0.095, h * 0.9, 0.9)
    mosque(w * 0.905, h * 0.9, 0.9)
    d.rectangle((0, h * 0.96, w, h), fill=dark)
    return img


def cp_mountain(img, p, variant='alps'):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.08), w * 0.34, p['sun'], 0.7)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.42, h * 0.01, w * 0.58, h * 0.12), fill=hexrgb(p['sun']))
    if variant == 'tea':
        for i in range(9):
            y = h * (0.04 + i * 0.035)
            pts = [(x, y + math.sin(x / 90.0 + i) * 24) for x in range(0, w + 16, 16)]
            d.line(pts, fill=hexrgb(p['a1'] if i % 2 else p['a2']), width=8)
        for band_y in (0.86, 0.93):
            for k in range(5):
                y = h * band_y + k * h * 0.02
                d.arc((-w * 0.3 + k * w * 0.1, y, w * 1.3, y + h * 0.6), 180, 360, fill=hexrgb(p['a1'] if k % 2 == 0 else p['a2']), width=10)
        for cx in (w * 0.095, w * 0.905):
            _pine(d, cx, h * 0.9, h * 0.36, p['dark'])
        # misty sky bands
        for i in range(3):
            y = h * (0.24 + i * 0.05)
            d.line([(0, y), (w, y + 12)], fill=hexrgb(p['light']), width=3)
        return img
    if variant == 'table':
        # flat-topped mountain, sea and sun
        pts = [(0, h * 0.88), (w * 0.12, h * 0.72), (w * 0.22, h * 0.66), (w * 0.7, h * 0.64),
               (w * 0.82, h * 0.72), (w * 0.9, h * 0.88)]
        d.polygon(pts, fill=hexrgb(p['dark']))
        d.polygon([(w * 0.22, h * 0.66), (w * 0.7, h * 0.64), (w * 0.68, h * 0.58), (w * 0.26, h * 0.6)], fill=hexrgb(p['mid']))
        d.rectangle((0, h * 0.88, w, h), fill=hexrgb(p['water']))
        for i in range(4):
            y = h * 0.91 + i * h * 0.02
            d.line([(0, y), (w, y)], fill=hexrgb(p['a2']), width=3)
        for cx in (w * 0.095, w * 0.905):
            _tower_block(d, cx - 22, h * 0.68, 44, h * 0.3, p['dark'], p['a1'], step=14, size=4)
        d.line([(0, h * 0.64), (w, h * 0.64)], fill=hexrgb(p['a1']), width=3)
        return img
    if variant == 'lake':
        # big lake in the bottom band with reflection
        d.rectangle((0, h * 0.82, w, h), fill=hexrgb(p['water']))
        for i in range(5):
            y = h * 0.85 + i * h * 0.025
            d.line([(0, y), (w, y + 6)], fill=hexrgb(p['a2']), width=3)
        peaks = [((w * 0.08, h * 0.83), (w * 0.26, h * 0.5), (w * 0.44, h * 0.83)),
                 ((w * 0.38, h * 0.83), (w * 0.6, h * 0.42), (w * 0.82, h * 0.83))]
        for idx, (p1, p2, p3) in enumerate(peaks):
            d.polygon([p1, p2, p3], fill=hexrgb(p['a1'] if idx % 2 else p['mid']))
            sx, sy = p2
            d.polygon([(sx - 46, sy + 56), (sx, sy), (sx + 46, sy + 56), (sx, sy + 70)], fill=hexrgb(p['light']))
        _arcade(d, 0, w, h * 0.15, h * 0.3, p['a1'], p['sky2'], 6)
        d.rectangle((w * 0.42, h * 0.02, w * 0.58, h * 0.025), fill=hexrgb(p['dark']))
        return img
    # generic peaks (alps / winter / sea variants)
    top_base = h * 0.19
    for band_base, scale in ((top_base, 0.42), (h * 0.97, 1.0)):
        peaks = [((w * 0.06, band_base), (w * 0.27, band_base - h * 0.19 * scale), (w * 0.48, band_base)),
                 ((w * 0.34, band_base), (w * 0.55, band_base - h * 0.24 * scale), (w * 0.78, band_base)),
                 ((w * 0.64, band_base), (w * 0.85, band_base - h * 0.17 * scale), (w * 1.04, band_base))]
        for idx, (p1, p2, p3) in enumerate(peaks):
            d.polygon([p1, p2, p3], fill=hexrgb(p['a1'] if idx % 2 == 0 else p['mid']))
            sx, sy = p2
            d.polygon([(sx - 34 * scale, sy + 50 * scale), (sx, sy), (sx + 34 * scale, sy + 50 * scale),
                       (sx + 12 * scale, sy + 30 * scale), (sx, sy + 50 * scale), (sx - 12 * scale, sy + 30 * scale)], fill=hexrgb(p['light']))
        if variant == 'sea':
            d.rectangle((0, band_base, w, h), fill=hexrgb(p['water']))
            for i in range(4):
                y = band_base + 8 + i * h * 0.02
                d.line([(0, y), (w, y + 4)], fill=hexrgb(p['a2']), width=3)
    for cx in (w * 0.095, w * 0.905):
        _pine(d, cx, h * 0.9, h * 0.38, p['dark'])
    if variant == 'winter':
        rnd = random.Random(12)
        for _ in range(70):
            x, y = rnd.randint(0, w), rnd.randint(0, h)
            d.ellipse((x, y, x + 5, y + 5), fill=hexrgb('#FFFFFF'))
    return img


def cp_coast(img, p, variant='palms'):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.09), w * 0.36, p['sun'], 0.8)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.36, h * 0.01, w * 0.64, h * 0.14), fill=hexrgb(p['sun']))
    d.rectangle((0, h * 0.82 if variant != 'sails' else h * 0.8, w, h), fill=hexrgb(p['water']))
    for i in range(6):
        y = h * 0.85 + i * h * 0.024
        pts = [(x, y + math.sin(x / 40.0 + i) * 8) for x in range(0, w + 8, 8)]
        d.line(pts, fill=hexrgb(p['a2'] if i % 2 else p['light']), width=3)
    if variant == 'ship':
        _ship(d, w * 0.5, h * 0.9, w * 0.3, p['dark'], p['a1'])
        for cx in (w * 0.085, w * 0.915):
            d.polygon([(cx - 46, h * 0.84), (cx + 46, h * 0.84), (cx + 30, h * 0.7), (cx - 30, h * 0.7)], fill=hexrgb(p['a1']))
            for k in range(3):
                d.rectangle((cx - 30 + k * 24, h * 0.7, cx - 20 + k * 24, h * 0.84), fill=hexrgb(p['light']))
            d.line([(cx, h * 0.7), (cx, h * 0.34)], fill=hexrgb(p['dark']), width=6)
    elif variant == 'sails':
        _sail(d, w * 0.15, h * 0.84, w * 0.12, h * 0.36, p['light'], p['mid'])
        _sail(d, w * 0.36, h * 0.84, w * 0.15, h * 0.48, p['light'], p['mid'])
        _sail(d, w * 0.6, h * 0.84, w * 0.13, h * 0.4, p['light'], p['mid'])
        d.rectangle((w * 0.1, h * 0.4, w * 0.18, h * 0.84), fill=hexrgb(p['dark']))
        d.rectangle((w * 0.82, h * 0.4, w * 0.9, h * 0.84), fill=hexrgb(p['dark']))
    elif variant == 'whitehouses':
        for bx, by in ((0.03, 0.6), (0.08, 0.46), (0.86, 0.58), (0.91, 0.42), (0.3, 0.78), (0.58, 0.78)):
            bw = w * 0.11
            d.rectangle((w * bx, h * by, w * bx + bw, h * (by + 0.18)), fill=hexrgb(p['light']))
            d.rectangle((w * bx + bw * 0.3, h * (by + 0.04), w * bx + bw * 0.7, h * (by + 0.12)), fill=hexrgb(p['a1']))
            d.rectangle((w * bx, h * (by + 0.16), w * bx + bw, h * (by + 0.2)), fill=hexrgb(p['a2']))
        for cx in (w * 0.3, w * 0.7):
            d.polygon([(cx, h * 0.78), (cx + 44, h * 0.78), (cx + 44, h * 0.84), (cx, h * 0.84)], fill=hexrgb(p['dark']))
            d.polygon([(cx + 30, h * 0.78), (cx + 30, h * 0.5), (cx + 50, h * 0.78)], fill=hexrgb(p['light']))
        for cx, cy in ((w * 0.2, h * 0.52), (w * 0.8, h * 0.46)):
            for k in range(9):
                d.ellipse((cx + (k % 3) * 16, cy + (k // 3) * 14, cx + (k % 3) * 16 + 20, cy + (k // 3) * 14 + 20), fill=hexrgb(p['a2']))
    elif variant == 'rio':
        # morros + christ statue silhouette + beach
        d.polygon([(w * 0.1, h * 0.84), (w * 0.26, h * 0.44), (w * 0.44, h * 0.84)], fill=hexrgb(p['dark']))
        d.polygon([(w * 0.56, h * 0.84), (w * 0.74, h * 0.5), (w * 0.95, h * 0.84)], fill=hexrgb(p['dark']))
        cx = w * 0.74
        d.line([(cx, h * 0.5), (cx, h * 0.36)], fill=hexrgb(p['light']), width=8)
        d.line([(cx - 28, h * 0.38), (cx + 28, h * 0.38)], fill=hexrgb(p['light']), width=8)
        d.ellipse((cx - 10, h * 0.34, cx + 10, h * 0.37), fill=hexrgb(p['light']))
        for cx in (w * 0.085, w * 0.915):
            _palm(d, cx, h * 0.8, h * 0.44, p['dark'], p['a1'], lean=0, scale=0.9)
    elif variant == 'columns':
        for cx in (w * 0.075, w * 0.925):
            for off in (-26, 26):
                d.rectangle((cx + off - 14, h * 0.32, cx + off + 14, h * 0.82), fill=hexrgb(p['light']))
                d.rectangle((cx + off - 20, h * 0.3, cx + off + 20, h * 0.34), fill=hexrgb(p['light']))
                d.rectangle((cx + off - 20, h * 0.8, cx + off + 20, h * 0.84), fill=hexrgb(p['light']))
            d.rectangle((cx - 64, h * 0.24, cx + 64, h * 0.3), fill=hexrgb(p['light']))
            d.polygon([(cx - 70, h * 0.24), (cx + 70, h * 0.24), (cx, h * 0.16)], fill=hexrgb(p['light']))
        for cx in (w * 0.3, w * 0.7):
            _palm(d, cx, h * 0.82, h * 0.24, p['dark'], p['a1'], scale=0.8)
    else:
        for cx, lean in ((w * 0.085, 20), (w * 0.915, -20)):
            _palm(d, cx, h * 0.9, h * 0.52, p['dark'], p['a1'], lean=lean, scale=0.95)
        for cx in (w * 0.3, w * 0.7):
            _palm(d, cx, h * 0.82, h * 0.22, p['dark'], p['a1'], scale=0.7)
    return img


def cp_gateway(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.09), w * 0.34, p['sun'], 0.75)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.38, h * 0.01, w * 0.62, h * 0.13), fill=hexrgb(p['sun']))

    def gateway(cx, base, scale):
        bw, bh = w * 0.16 * scale, h * 0.3 * scale
        d.rectangle((cx - bw / 2, base - bh, cx + bw / 2, base), fill=hexrgb(p['a1']))
        d.rectangle((cx - bw * 0.68, base - bh * 0.72, cx + bw * 0.68, base - bh * 0.66), fill=hexrgb(p['a2']))
        d.rectangle((cx - bw * 0.6, base - bh * 1.04, cx + bw * 0.6, base - bh * 0.99), fill=hexrgb(p['a2']))
        for s in (-1, 1):
            tx = cx + s * bw * 0.52
            d.rectangle((tx - bw * 0.1, base - bh * 1.1, tx + bw * 0.1, base), fill=hexrgb(p['a1']))
            d.pieslice((tx - bw * 0.1, base - bh * 1.22, tx + bw * 0.1, base - bh * 1.0), 180, 360, fill=hexrgb(p['a1']))
        d.pieslice((cx - bw * 0.24, base - bh * 0.8, cx + bw * 0.24, base - bh * 0.2), 180, 360, fill=hexrgb(p['sky2']))
        d.rectangle((cx - bw * 0.24, base - bh * 0.5, cx + bw * 0.24, base), fill=hexrgb(p['sky2']))
    gateway(w * 0.5, h * 0.84, 1.1)
    gateway(w * 0.09, h * 0.7, 1.3)
    gateway(w * 0.91, h * 0.7, 1.3)
    d.rectangle((0, h * 0.84, w, h), fill=hexrgb(p['water']))
    for i in range(6):
        y = h * 0.87 + i * h * 0.022
        pts = [(x, y + math.sin(x / 40.0 + i) * 7) for x in range(0, w + 8, 8)]
        d.line(pts, fill=hexrgb(p['a2'] if i % 2 else p['light']), width=3)
    return img


def cp_pyramids(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.09), w * 0.36, p['sun'], 0.8)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.38, h * 0.01, w * 0.62, h * 0.13), fill=hexrgb(p['sun']))

    def pyramid(cx, base, half, height, light, shade):
        d.polygon([(cx - half, base), (cx, base - height), (cx + 9, base)], fill=hexrgb(shade))
        d.polygon([(cx, base - height), (cx + half, base), (cx + 9, base)], fill=hexrgb(light))
    # Giza-style cluster in the top band and the big trio on the bottom band
    pyramid(w * 0.22, h * 0.2, w * 0.1, h * 0.12, p['a2'], p['a1'])
    pyramid(w * 0.4, h * 0.2, w * 0.12, h * 0.15, p['a2'], p['a1'])
    pyramid(w * 0.6, h * 0.2, w * 0.09, h * 0.11, p['a2'], p['a1'])
    pyramid(w * 0.24, h * 0.9, w * 0.22, h * 0.27, p['a2'], p['a1'])
    pyramid(w * 0.5, h * 0.9, w * 0.26, h * 0.32, p['a2'], p['a1'])
    pyramid(w * 0.76, h * 0.9, w * 0.18, h * 0.22, p['a2'], p['a1'])
    # dunes and Nile strips
    for i, y0 in enumerate((0.9, 0.95)):
        pts = [(0, h)]
        for x in range(0, w + 20, 20):
            pts.append((x, h * y0 + math.sin(x / 130.0 + i) * h * 0.02))
        pts.append((w, h))
        d.polygon(pts, fill=hexrgb(p['mid'] if i == 0 else p['dark']))
    for cx in (w * 0.1, w * 0.9):
        _palm(d, cx, h * 0.9, h * 0.4, p['dark'], p['a1'], scale=0.85)
    for cx in (w * 0.36, w * 0.62):
        cy = h * 0.86
        d.ellipse((cx - 22, cy - 18, cx + 22, cy + 6), fill=hexrgb(p['dark']))
        d.rectangle((cx - 12, cy, cx - 6, cy + 26), fill=hexrgb(p['dark']))
        d.rectangle((cx + 8, cy, cx + 14, cy + 26), fill=hexrgb(p['dark']))
        d.line([(cx + 20, cy - 4), (cx + 34, cy - 38)], fill=hexrgb(p['dark']), width=7)
    return img


def cp_mosaic(img, p, variant='diamond'):
    w, h = img.size
    d = ImageDraw.Draw(img)
    if variant == 'azulejo':
        d.rectangle((0, 0, w, h), fill=hexrgb(p['light']))
        step = w // 9
        for row in range(-1, h // step + 2):
            for col in range(-1, w // step + 2):
                cx = col * step + (row % 2) * step / 2
                cy = row * step
                r = step * 0.42
                pts = [(cx, cy - r), (cx + r, cy), (cx, cy + r), (cx - r, cy)]
                d.polygon(pts, outline=hexrgb(p['a1']), width=5)
                tile_motif(d, cx, cy, step * 0.24, p['a1'], p['a2'] if (row + col) % 2 else p['mid'])
        # yellow tram in the bottom band
        base = h * 0.82
        d.rectangle((w * 0.2, base - h * 0.1, w * 0.62, base), fill=hexrgb('#F4C430'))
        d.rectangle((w * 0.24, base - h * 0.13, w * 0.58, base - h * 0.1), fill=hexrgb(p['dark']))
        for k in range(5):
            d.rectangle((w * (0.24 + k * 0.07), base - h * 0.085, w * (0.29 + k * 0.07), base - h * 0.04), fill=hexrgb(p['mid']))
        d.line([(w * 0.3, base), (w * 0.3, base + h * 0.04)], fill=hexrgb(p['dark']), width=8)
        d.line([(w * 0.52, base), (w * 0.52, base + h * 0.04)], fill=hexrgb(p['dark']), width=8)
        for i in range(3):
            y = h * 0.9 + i * h * 0.024
            d.line([(0, y), (w, y)], fill=hexrgb(p['a1']), width=4)
    elif variant == 'sunburst':
        d.rectangle((0, 0, w, h), fill=hexrgb(p['sky2']))
        cx, cy = w * 0.5, h * 0.5
        for i in range(36):
            a1 = math.radians(i * 10)
            a2 = math.radians(i * 10 + 5)
            col = (p['a1'], p['a2'], p['mid'], p['sun'])[i % 4]
            pts = [(cx, cy), (cx + math.cos(a1) * w, cy + math.sin(a1) * w), (cx + math.cos(a2) * w, cy + math.sin(a2) * w)]
            d.polygon(pts, fill=hexrgb(col))
        for r in (w * 0.14, w * 0.22):
            d.ellipse((cx - r, cy - r, cx + r, cy + r), outline=hexrgb(p['sky2']), width=10)
        tile_motif(d, cx, cy, w * 0.09, p['sky2'], p['sun'])
    elif variant == 'apricot':
        d.rectangle((0, 0, w, h), fill=hexrgb(p['sky1']))
        step = w // 6
        for row in range(-1, h // step + 2):
            for col in range(-1, w // step + 2):
                cx = col * step + (row % 2) * step / 2
                cy = row * step + step * 0.3
                d.ellipse((cx - step * 0.26, cy - step * 0.24, cx + step * 0.26, cy + step * 0.26), fill=hexrgb(p['a1']))
                d.ellipse((cx - step * 0.1, cy - step * 0.08, cx + step * 0.06, cy + step * 0.08), fill=hexrgb(p['a2']))
                d.polygon([(cx, cy - step * 0.26), (cx + step * 0.2, cy - step * 0.4), (cx + step * 0.12, cy - step * 0.22)], fill=hexrgb(p['dark']))
                d.line([(cx, cy - step * 0.24), (cx, cy - step * 0.36)], fill=hexrgb(p['dark']), width=5)
    else:
        # diamond bands (mosaic / kilim relatives)
        d.rectangle((0, 0, w, h), fill=hexrgb(p['sky1']))
        band_h = h / 9
        for row in range(9):
            y0, y1 = row * band_h, (row + 1) * band_h
            col = p['a1'] if row % 2 == 0 else p['a2']
            d.rectangle((0, y0, w, y1), fill=hexrgb(p['sky1'] if row % 2 else p['dark']))
            cy = (y0 + y1) / 2
            step = w / 11
            for i in range(12):
                cx = i * step
                pts = [(cx, cy - band_h * 0.42), (cx + step * 0.42, cy), (cx, cy + band_h * 0.42), (cx - step * 0.42, cy)]
                d.polygon(pts, outline=hexrgb(col), width=5)
                d.polygon([(cx, cy - band_h * 0.2), (cx + step * 0.2, cy), (cx, cy + band_h * 0.2), (cx - step * 0.2, cy)], fill=hexrgb(p['mid']))
            d.line([(0, y0), (w, y0)], fill=hexrgb(p['sun']), width=2)
    return img


def cp_hilltown(img, p, variant=None):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.9), w * 0.45, p['a1'], 0.4)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.4, h * 0.02, w * 0.56, h * 0.11), fill=hexrgb(p['sun']))
    for sx, sy in ((w * 0.24, h * 0.05), (w * 0.76, h * 0.07)):
        star(d, sx, sy, 14, p['a2'])
    # terraced stone houses climbing the hill (bottom band) and skyline (top band)
    rnd = random.Random(21)
    for base, rows, scale in ((h * 0.93, 3, 1.0), (h * 0.19, 2, 0.5)):
        for r in range(rows):
            y = base - r * h * 0.075 * scale
            x = -w * 0.02
            while x < w * 1.02:
                bw = w * (0.07 + rnd.random() * 0.04) * scale
                bh = h * (0.12 + rnd.random() * 0.05) * scale
                col = (p['a1'], p['a2'], p['mid'])[r % 3]
                d.rectangle((x, y - bh, x + bw, y), fill=hexrgb(col))
                d.rectangle((x + bw * 0.2, y - bh * 0.72, x + bw * 0.42, y - bh * 0.4), fill=hexrgb(p['sky1']))
                d.pieslice((x + bw * 0.62, y - bh * 0.72, x + bw * 0.84, y - bh * 0.4), 180, 360, fill=hexrgb(p['sky1']))
                if r == 0 and int(x) % 5 == 0:
                    d.rectangle((x + bw * 0.5, y - bh * 0.88, x + bw * 0.54, y - bh * 0.4), fill=hexrgb(p['sky1']))
                x += bw + w * 0.008
    # tall minaret on the side + stone arch
    for cx in (w * 0.085, w * 0.915):
        d.rectangle((cx - 10, h * 0.22, cx + 10, h * 0.9), fill=hexrgb(p['a2']))
        d.polygon([(cx - 16, h * 0.22), (cx + 16, h * 0.22), (cx, h * 0.14)], fill=hexrgb(p['a2']))
        d.rectangle((cx - 18, h * 0.45, cx + 18, h * 0.47), fill=hexrgb(p['dark']))
        _arcade(d, cx - 60, cx + 60, h * 0.62, h * 0.74, p['a1'], p['sky2'], 2)
    return img


def cp_skyline(img, p, variant='generic'):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.085), w * 0.34, p['sun'], 0.6)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.42, h * 0.02, w * 0.58, h * 0.12), fill=hexrgb(p['sun']))
    rnd = random.Random(11)
    for _ in range(80):
        x, y = rnd.randint(0, w), rnd.randint(0, h)
        d.rectangle((x, y, x + 2, y + 2), fill=hexrgb('#DCEBFF'))

    def row(base, heights, scale=1.0):
        n = len(heights)
        x = w * 0.02
        for i, hf in enumerate(heights):
            bw = w * (0.1 - i % 2 * 0.012) * scale
            _tower_block(d, x, base, bw, h * hf, p['dark'], p['a2'], seed=i * 3, step=11, size=4)
            x += bw + w * 0.012
    row(h * 0.2, [0.14, 0.19, 0.12, 0.21, 0.15, 0.18, 0.13, 0.2], 0.9)
    row(h * 0.9, [0.26, 0.32, 0.22, 0.38, 0.26, 0.3, 0.24, 0.34])
    # side panel landmarks
    for cx in (w * 0.085, w * 0.915):
        if variant == 'burj':
            # tapering stepped tower (one side) and sail hotel (other)
            if cx < w * 0.5:
                for k in range(9):
                    bw = 54 - k * 5
                    d.rectangle((cx - bw, h * (0.86 - k * 0.055), cx + bw, h * (0.86 - (k - 1) * 0.055)), fill=hexrgb(p['dark'] if k % 2 else p['mid']))
                d.line([(cx, h * 0.36), (cx, h * 0.22)], fill=hexrgb(p['a2']), width=6)
                for k in range(9):
                    bw = 30 - k * 2
                    d.rectangle((cx - bw, h * (0.48 - k * 0.02), cx + bw, h * (0.48 - (k - 1) * 0.02)), fill=hexrgb(p['mid']))
            else:
                d.polygon([(cx - 56, h * 0.86), (cx - 30, h * 0.34), (cx + 34, h * 0.48), (cx + 56, h * 0.86)], fill=hexrgb(p['light']))
                d.rectangle((cx - 20, h * 0.52, cx + 12, h * 0.86), fill=hexrgb(p['mid']))
                d.line([(cx - 30, h * 0.34), (cx - 30, h * 0.2)], fill=hexrgb(p['a2']), width=5)
        elif variant == 'pearl':
            if cx < w * 0.5:
                d.line([(cx, h * 0.9), (cx, h * 0.2)], fill=hexrgb(p['mid']), width=16)
                for yy, r in ((0.3, 48), (0.5, 38), (0.68, 56)):
                    d.ellipse((cx - r, h * yy - r, cx + r, h * yy + r), fill=hexrgb(p['a1']))
                    d.ellipse((cx - r * 0.45, h * yy - r * 0.45, cx + r * 0.45, h * yy + r * 0.45), fill=hexrgb(p['a2']))
                d.line([(cx, h * 0.2), (cx, h * 0.1)], fill=hexrgb(p['a1']), width=6)
            else:
                pts = []
                for k in range(9):
                    pts.append((cx - 44 + (k % 2) * 88, h * (0.24 + k * 0.07)))
                pts += [(cx + 50, h * 0.9), (cx - 50, h * 0.9)]
                d.polygon(pts, fill=hexrgb(p['dark']), outline=hexrgb(p['a1']))
                d.line([(cx, h * 0.24), (cx, h * 0.12)], fill=hexrgb(p['a2']), width=6)
        elif variant == 'marina':
            for k in range(3):
                tx = cx - 64 + k * 54
                _tower_block(d, tx, h * 0.86, 46, h * 0.5, p['dark'], p['a2'], seed=k + int(cx), step=12, size=4)
            d.polygon([(cx - 96, h * 0.36), (cx + 78, h * 0.32), (cx + 96, h * 0.38), (cx + 74, h * 0.41), (cx - 90, h * 0.39)], fill=hexrgb(p['a1']))
            d.ellipse((cx - 40, h * 0.68, cx + 40, h * 0.82), outline=hexrgb(p['a2']), width=6)
        elif variant == 'hk':
            for k in range(4):
                yy = h * (0.28 + k * 0.13)
                d.rectangle((cx - 52, yy, cx + 52, yy + 30), fill=hexrgb((p['a1'], p['a2'], p['sun'], p['mid'])[k]))
                d.rectangle((cx - 40, yy + 34, cx - 20, yy + 100), fill=hexrgb(p['dark']))
            d.rectangle((cx - 34, h * 0.84, cx + 34, h * 0.9), fill=hexrgb(p['dark']))
            d.polygon([(cx - 30, h * 0.84), (cx - 30, h * 0.6), (cx + 30, h * 0.84)], fill=hexrgb(p['a2']))
        elif variant == 'la':
            _palm(d, cx, h * 0.88, h * 0.5, p['dark'], p['a1'], lean=14 if cx < w * 0.5 else -14, scale=0.95)
        else:
            _tower_block(d, cx - 24, h * 0.86, 48, h * 0.52, p['dark'], p['a2'], step=12, size=4)
    if variant == 'la':
        for cx in (w * 0.2, w * 0.3, w * 0.7, w * 0.8):
            _palm(d, cx, h * 0.2, h * 0.12, p['dark'], p['a1'], scale=0.5)
        d.rectangle((0, h * 0.9, w, h), fill=hexrgb(p['dark']))
        for i in range(5):
            d.line([(0, h * (0.905 + i * 0.018)), (w, h * (0.905 + i * 0.018))], fill=hexrgb(p['a1']), width=3)
    return img


def cp_asia(img, p, variant='seoul'):
    w, h = img.size
    img.paste(vgrad(w, h, p['sky1'], p['sky2']))
    img = glow(img, (w * 0.5, h * 0.085), w * 0.34, p['sun'], 0.6)
    d = ImageDraw.Draw(img)
    d.ellipse((w * 0.42, h * 0.02, w * 0.58, h * 0.12), fill=hexrgb(p['sun']))
    if variant == 'bangkok':
        # golden chedi spires (bottom band + sides + top)
        def chedi(cx, base, hh, ww):
            d.polygon([(cx - ww, base), (cx - ww * 0.6, base - hh * 0.35), (cx - ww * 0.22, base - hh * 0.75),
                       (cx, base - hh), (cx + ww * 0.22, base - hh * 0.75), (cx + ww * 0.6, base - hh * 0.35), (cx + ww, base)],
                      fill=hexrgb(p['a1']))
            for k in range(3):
                d.line([(cx - ww * 0.6, base - hh * (0.18 + k * 0.18)), (cx + ww * 0.6, base - hh * (0.18 + k * 0.18))], fill=hexrgb(p['a2']), width=5)
        chedi(w * 0.5, h * 0.2, h * 0.16, w * 0.11)
        chedi(w * 0.5, h * 0.94, h * 0.26, w * 0.16)
        chedi(w * 0.095, h * 0.9, h * 0.58, w * 0.07)
        chedi(w * 0.905, h * 0.9, h * 0.58, w * 0.07)
        # river + boat
        d.rectangle((0, h * 0.94, w, h), fill=hexrgb(p['water']))
        d.polygon([(w * 0.26, h * 0.95), (w * 0.46, h * 0.95), (w * 0.42, h * 0.985), (w * 0.3, h * 0.985)], fill=hexrgb(p['dark']))
        # temple roofs with pink/green accents
        for cx in (w * 0.24, w * 0.76):
            d.polygon([(cx - 70, h * 0.8), (cx + 70, h * 0.8), (cx + 30, h * 0.7), (cx - 30, h * 0.7)], fill=hexrgb(p['a2']))
            d.line([(cx - 70, h * 0.8), (cx + 70, h * 0.8)], fill=hexrgb(p['a1']), width=8)
    else:
        # Seoul: mountains, N Seoul Tower needle and hanok roofs
        d.polygon([(w * 0.1, h * 0.84), (w * 0.3, h * 0.56), (w * 0.5, h * 0.84)], fill=hexrgb(p['dark']))
        d.polygon([(w * 0.45, h * 0.84), (w * 0.68, h * 0.52), (w * 0.9, h * 0.84)], fill=hexrgb(p['mid']))
        for cx in (w * 0.095, w * 0.905):
            d.line([(cx, h * 0.86), (cx, h * 0.4)], fill=hexrgb(p['light']), width=16)
            d.rectangle((cx - 34, h * 0.38, cx + 34, h * 0.46), fill=hexrgb(p['a1']))
            d.polygon([(cx - 36, h * 0.38), (cx + 36, h * 0.38), (cx, h * 0.32)], fill=hexrgb(p['a2']))
            d.line([(cx, h * 0.32), (cx, h * 0.18)], fill=hexrgb(p['light']), width=6)
        for base in (h * 0.2, h * 0.93):
            for i in range(5):
                cx = w * (0.2 + i * 0.15)
                bw = w * 0.13
                d.rectangle((cx - bw * 0.5, base - h * 0.06, cx + bw * 0.5, base), fill=hexrgb(p['dark']))
                d.polygon([(cx - bw * 0.72, base - h * 0.05), (cx + bw * 0.72, base - h * 0.05), (cx + bw * 0.42, base - h * 0.1), (cx - bw * 0.42, base - h * 0.1)], fill=hexrgb(p['a1']))
                d.polygon([(cx - bw * 0.5, base - h * 0.1), (cx + bw * 0.5, base - h * 0.1), (cx, base - h * 0.15)], fill=hexrgb(p['dark']))
        for cx in (w * 0.36, w * 0.64):
            for k in range(3):
                d.arc((cx - 40 - k * 8, h * 0.05, cx + 40 + k * 8, h * 0.12), 180, 360, fill=hexrgb(p['a2']), width=5)
    return img


# ---------------------------------------------------------------------------
# Theme registry extension: 50 clubs + 50 cities + 8 originals = 108 themes
# ---------------------------------------------------------------------------

def _team(painter):
    return painter


CITY_SPECS = [
    # (id, title, painter, palette kwargs, variant, tags(extra), blurb)
    ('trabzon', 'Trabzon Black Sea', cp_mountain, P(sky1='#0E3B4E', sky2='#1E7A6A', dark='#06302A', a1='#0F5B4A', a2='#3FA796', light='#E8F6EF', water='#0C4A57', sun='#FFE7A8'), 'sea', ['mountain', 'sea', 'green'], 'Black Sea peaks meeting teal waves.'),
    ('konya', 'Konya Green Dome', cp_dome, P(sky1='#0A3B3A', sky2='#1F7A74', dark='#052322', a1='#0E8A6E', a2='#F2E8C9', light='#F4F1EA', sun='#FFE9A8'), 'dome', ['mosque', 'green', 'dome'], 'Seljuk green dome and turquoise minarets.'),
    ('kayseri', 'Kayseri Mount Erciyes', cp_mountain, P(sky1='#2A1B4E', sky2='#7A4AA8', dark='#1B1236', a1='#8A6ABF', a2='#C9B2F2', light='#F6F2FF', sun='#FFE2A8'), 'alps', ['mountain', 'snow', 'purple'], 'Snow-capped Erciyes under a violet sky.'),
    ('samsun', 'Samsun Bandirma Coast', cp_coast, P(sky1='#0E4B7A', sky2='#3E9AC9', dark='#062B4A', a1='#F2C14E', a2='#DCEBF7', light='#F7FBFF', water='#0E5F76', sun='#FFE9A8'), 'ship', ['coast', 'ship', 'blue'], 'A steamship on the Black Sea with golden funnels.'),
    ('gaziantep', 'Gaziantep Copper Mosaic', cp_mosaic, P(sky1='#2A1408', sky2='#4A2410', dark='#3A1A0A', a1='#C97B3D', a2='#E8D8B8', light='#F1E6D4', mid='#1E7A7A', sun='#F2C14E'), 'diamond', ['mosaic', 'copper', 'turkish'], 'Warm copper and teal mosaic diamonds.'),
    ('adana', 'Adana Tas Kopru', cp_bridge, P(sky1='#F2A65A', sky2='#F7D9A0', dark='#4A2A14', a1='#C98A55', a2='#FFE9C2', light='#FFF6E8', water='#1E6E7A', sun='#FFF1C1'), 'stone', ['bridge', 'sunset', 'stone'], 'Stone arches over the Seyhan at sunset.'),
    ('mardin', 'Mardin Stone Hillside', cp_hilltown, P(sky1='#1B1436', sky2='#6A4A7A', dark='#2A1A1A', a1='#D9B27C', a2='#EAC99A', light='#F4EAD8', mid='#B8865A', sun='#FFE2A8'), 'hilltown', ['hilltown', 'stone', 'gold'], 'Sandstone houses climbing a twilight hill.'),
    ('diyarbakir', 'Diyarbakir Basalt Walls', cp_bridge, P(sky1='#1B2A3A', sky2='#3A5A6A', dark='#0B1016', a1='#3A3F4A', a2='#C97B3D', light='#E8E2D6', water='#1A4A54', sun='#F2C14E'), 'walls', ['walls', 'stone', 'dark'], 'Black basalt city walls with warm amber light.'),
    ('erzurum', 'Erzurum Winter Peaks', cp_mountain, P(sky1='#0B2A4A', sky2='#4A9AD0', dark='#0A1E33', a1='#6AA6D8', a2='#BFE3FF', light='#FFFFFF', sun='#FFE9A8'), 'winter', ['mountain', 'snow', 'blue'], 'Icy peaks and falling snow over deep blue.'),
    ('van', 'Van Lake Mirror', cp_mountain, P(sky1='#0B3B6A', sky2='#3AA0C9', dark='#08243D', a1='#1E7A9A', a2='#9ADCE8', light='#F4FBFF', water='#1E6E9A', sun='#FFE9A8'), 'lake', ['mountain', 'lake', 'turquoise'], 'Mountains mirrored in turquoise Lake Van.'),
    ('rize', 'Rize Tea Terraces', cp_mountain, P(sky1='#0E3B2A', sky2='#2A8A5A', dark='#05261A', a1='#2E9A5A', a2='#8FD96A', light='#EAF7E2', sun='#FFE9A8'), 'tea', ['mountain', 'tea', 'green'], 'Emerald tea gardens in the mist.'),
    ('eskisehir', 'Eskisehir Porsuk Pastel', cp_bridge, P(sky1='#7A5AB8', sky2='#E8A2C8', dark='#2A1E4A', a1='#F2E8FF', a2='#FFE9A8', light='#FFFFFF', water='#5A9AC9', sun='#FFF1C1'), 'stone', ['bridge', 'pastel', 'purple'], 'Pastel bridges over the Porsuk river.'),
    ('mugla', 'Mugla Bodrum Azure', cp_coast, P(sky1='#1B6EC9', sky2='#6AC9F2', dark='#0B2E4A', a1='#1B6EC9', a2='#F06AA8', light='#FFFFFF', water='#1E9AC9', sun='#FFF1C1'), 'whitehouses', ['coast', 'aegean', 'pink'], 'Whitewashed houses, bougainvillea and sailing boats.'),
    ('hatay', 'Hatay Antakya Mosaic', cp_mosaic, P(sky1='#3A1A10', sky2='#6A2A1A', dark='#2A100A', a1='#D96A3A', a2='#F2D9A8', light='#FFF4E2', mid='#1E8A9A', sun='#FFE9A8'), 'sunburst', ['mosaic', 'sunburst', 'terracotta'], 'A terracotta sunburst drawn like an ancient floor mosaic.'),
    ('kahramanmaras', 'Kahramanmaras Copper Bands', cp_mosaic, P(sky1='#2A1410', sky2='#5A2A1E', dark='#3A1A10', a1='#C97B3D', a2='#F2E2C2', light='#FFF6E8', mid='#8A3A2A', sun='#F2C14E'), 'diamond', ['mosaic', 'copper', 'warm'], 'Copper and cream geometric bands.'),
    ('malatya', 'Malatya Apricot Bloom', cp_mosaic, P(sky1='#0E4A4A', sky2='#1E7A6A', dark='#0B3A2E', a1='#F29A3A', a2='#FFE0A8', light='#FFF8EC', mid='#C97B2A', sun='#FFE9A8'), 'apricot', ['apricot', 'mosaic', 'orange'], 'Apricot orchards on a teal tile field.'),
    ('kocaeli', 'Kocaeli Osmangazi Bridge', cp_bridge, P(sky1='#0B1F3A', sky2='#1E4A7A', dark='#071426', a1='#F2A03A', a2='#FFD9A8', light='#F4FAFF', water='#0E4A6A', sun='#FFE9A8'), 'cable', ['bridge', 'coast', 'navy'], 'Cable-stayed bridge over a navy gulf.'),
    ('edirne', 'Edirne Selimiye Rose', cp_dome, P(sky1='#7A2A3A', sky2='#E28A8A', dark='#3A1420', a1='#E8B2A0', a2='#FFE9D2', light='#FFF6EE', sun='#FFE9A8'), 'dome', ['mosque', 'dome', 'rose'], 'Selimiye-inspired dome in rose and cream.'),
    ('canakkale', 'Canakkale Aegean Columns', cp_coast, P(sky1='#0E4A7A', sky2='#5AB0D9', dark='#2A1E14', a1='#C99A5A', a2='#F4EAD8', light='#F4EAD8', water='#1E7A9A', sun='#FFF1C1'), 'columns', ['coast', 'aegean', 'columns'], 'Classical columns watching the Aegean.'),
    # World
    ('paris', 'Paris Eiffel Dusk', cp_eiffel, P(sky1='#1B1B3A', sky2='#C96A7A', dark='#0B0B1E', a1='#C9A227', a2='#F2D9A0', light='#FFF4E2', water='#2A3A6A', sun='#FFE2B0'), 'eiffel', ['eiffel', 'sunset', 'gold'], 'A lattice tower silhouette against a dusk sky.'),
    ('london', 'London Big Ben Navy', cp_bigben, P(sky1='#0B1F3A', sky2='#2A4A7A', dark='#050B16', a1='#C8102E', a2='#F2E2B8', light='#F4F1EA', water='#12304A', sun='#FFE9B0'), 'bigben', ['bigben', 'night', 'red'], 'Big Ben and the London Eye over the Thames.'),
    ('rome', 'Rome Colosseum Gold', cp_colosseum, P(sky1='#6A2A1A', sky2='#E28A5A', dark='#2A1408', a1='#C98A4A', a2='#F2D9A0', light='#FFF4E2', sun='#FFF1C1'), 'colosseum', ['colosseum', 'stone', 'sunset'], 'Arched stone tiers in golden Italian light.'),
    ('berlin', 'Berlin TV Tower', cp_tvtower, P(sky1='#1B1F2A', sky2='#4A5A7A', dark='#0B0D12', a1='#F2C14E', a2='#D96A4A', light='#F4F1EA', sun='#FFE9B0'), 'tvtower', ['tvtower', 'night', 'yellow'], 'TV tower sphere, gate columns and flag bands.'),
    ('madrid', 'Madrid Plaza Red & Gold', cp_palace, P(sky1='#1B1B5A', sky2='#5A6AB0', dark='#0B0B2A', a1='#C98A5A', a2='#F2C14E', light='#FFF4E2', sun='#FFE9B0'), 'palace', ['palace', 'red', 'gold'], 'Palace arcades and red-gold flags.'),
    ('amsterdam', 'Amsterdam Canal Gables', cp_canal, P(sky1='#0B3B5A', sky2='#5AB0C9', dark='#06202E', a1='#C96A3A', a2='#E8D9B8', light='#FFF6E8', mid='#8A3A2A', water='#1E6E8A', sun='#FFE9A8'), 'canal', ['canal', 'orange', 'gables'], 'Stepped gable houses over a blue canal.'),
    ('prague', 'Prague Spires Burgundy', cp_spires, P(sky1='#1B1430', sky2='#6A2A4A', dark='#0B0818', a1='#C9A227', a2='#F2D9A0', light='#FFF4E2', water='#1A2A4A', sun='#FFE2A8'), 'spires', ['spires', 'night', 'burgundy'], 'Gothic spires and clock towers in burgundy dusk.'),
    ('vienna', 'Vienna Imperial Palace', cp_palace, P(sky1='#0B1F3A', sky2='#3A5A8A', dark='#07121E', a1='#E8D9B8', a2='#C9A227', light='#FFF8EC', sun='#FFE9B0'), 'palace', ['palace', 'royal', 'gold'], 'Cream palace arcades with royal blue shadows.'),
    ('lisbon', 'Lisbon Azulejo Tram', cp_mosaic, P(sky1='#0B3B6A', sky2='#3A8AC9', dark='#06203A', a1='#1B5A9A', a2='#F2C14E', light='#F4F8FF', mid='#6AA6D8', water='#1E6E9A', sun='#FFE9A8'), 'azulejo', ['azulejo', 'tiles', 'yellow'], 'Blue azulejo tiles with a yellow tram.'),
    ('athens', 'Athens Parthenon Blue', cp_parthenon, P(sky1='#0B3B7A', sky2='#4AA0D9', dark='#0B2A1E', a1='#F4EAD8', a2='#FFF8EC', light='#FFFFFF', water='#1E7A9A', sun='#FFF1C1'), 'parthenon', ['parthenon', 'columns', 'blue'], 'Marble columns against an Aegean sky.'),
    ('moscow', 'Moscow Onion Domes', cp_onion, P(sky1='#0B1436', sky2='#2A3A7A', dark='#070B1E', a1='#C8102E', a2='#F2C14E', light='#F4F1EA', mid='#2E9A5A', sun='#FFE9A8'), 'onion', ['onion', 'domes', 'night'], 'Colourful onion domes against a snowy night.'),
    ('dubai', 'Dubai Burj Gold', cp_skyline, P(sky1='#3A1A3A', sky2='#D97A4A', dark='#1B0E1E', a1='#F2C14E', a2='#FFE9B0', light='#FFF4E2', sun='#FFF1C1'), 'burj', ['burj', 'skyline', 'gold'], 'A tapering supertall tower over a desert-gold dusk.'),
    ('cairo', 'Cairo Pyramids Sand', cp_pyramids, P(sky1='#3A2A4A', sky2='#E28A4A', dark='#2A1A0E', a1='#C98A4A', a2='#F2D9A0', light='#FFF4E2', mid='#E0A860', sun='#FFF1C1'), 'pyramids', ['pyramids', 'desert', 'sand'], 'Pyramids, dunes and palms at sunset.'),
    ('rio', 'Rio Morros & Beach', cp_coast, P(sky1='#0E3B6A', sky2='#4AA0C9', dark='#0B2E22', a1='#F2C14E', a2='#FFF1C1', light='#FFFFFF', water='#1E7A9A', sun='#FFF1C1'), 'rio', ['coast', 'mountain', 'riodejaneiro'], 'Green morros, a hilltop statue and a golden sun.'),
    ('sydney', 'Sydney Opera Sails', cp_coast, P(sky1='#0B1F3A', sky2='#3A6AB0', dark='#07121E', a1='#F2C14E', a2='#DCEBF7', light='#FFFFFF', water='#0E4A7A', sun='#FFE9B0'), 'sails', ['coast', 'sails', 'harbour'], 'White sail roofs on a deep blue harbour.'),
    ('capetown', 'Cape Town Table Mountain', cp_mountain, P(sky1='#3A1A5A', sky2='#E2785A', dark='#1B0E2E', a1='#C96A5A', a2='#F2D9A0', light='#FFF4E2', water='#1E4A7A', sun='#FFF1C1'), 'table', ['mountain', 'table', 'sunset'], 'A flat-topped mountain above a sunset sea.'),
    ('singapore', 'Singapore Marina Bay', cp_skyline, P(sky1='#0B1F3A', sky2='#0E6A6A', dark='#06101A', a1='#F2C14E', a2='#9AF2E2', light='#F4FFFC', sun='#FFF1C1'), 'marina', ['marina', 'skyline', 'teal'], 'Three towers capped by a boat-shaped sky park.'),
    ('hongkong', 'Hong Kong Neon Night', cp_skyline, P(sky1='#120A2A', sky2='#3A1E5A', dark='#07040F', a1='#F2C14E', a2='#D9E2F2', light='#FFF4E2', sun='#FFF1C1'), 'hk', ['skyline', 'neon', 'night'], 'Dense neon signs and a junk boat sail.'),
    ('shanghai', 'Shanghai Pearl Neon', cp_skyline, P(sky1='#140A2E', sky2='#4A2A7A', dark='#08041A', a1='#F06AB0', a2='#D9B2F2', light='#FFF4FF', sun='#9AF2E2'), 'pearl', ['pearl', 'skyline', 'neon'], 'Sphere-stacked tower over a neon skyline.'),
    ('seoul', 'Seoul Night Tower', cp_asia, P(sky1='#0B1F3A', sky2='#2A4A7A', dark='#060F1E', a1='#D96A5A', a2='#F2E9D0', light='#F4F1EA', sun='#FFE9B0'), 'seoul', ['mountain', 'tower', 'night'], 'Mountain ridges, a hilltop tower and hanok roofs.'),
    ('bangkok', 'Bangkok Golden Spires', cp_asia, P(sky1='#2A1A3A', sky2='#E28A6A', dark='#1B0E1E', a1='#F2C14E', a2='#F26A8A', light='#FFF6E8', water='#1E5A6A', sun='#FFF1C1'), 'bangkok', ['temple', 'gold', 'spires'], 'Golden chedi spires over the Chao Phraya.'),
    ('mumbai', 'Mumbai Gateway Sunset', cp_gateway, P(sky1='#3A1A2A', sky2='#E28A4A', dark='#1B0E14', a1='#C9A227', a2='#F2D9A0', light='#FFF4E2', water='#1E5A7A', sun='#FFF1C1'), 'gateway', ['gateway', 'coast', 'sunset'], 'Gateway arches and sea breeze at sunset.'),
    ('losangeles', 'Los Angeles Sunset Palms', cp_skyline, P(sky1='#E25A8A', sky2='#F2A85A', dark='#2A0E2E', a1='#9A4AD9', a2='#FFE9B0', light='#FFF4F0', sun='#FFF1C1'), 'la', ['palms', 'sunset', 'skyline'], 'Palm silhouettes and a neon pink skyline.'),
]

NEW_CITY_TAGS = {
    'mosque': 'Mosque', 'dome': 'Dome', 'mosaic': 'Mosaic', 'bridge': 'Bridge',
    'sunset': 'Sunset', 'stone': 'Stone', 'hilltown': 'Hill Town', 'walls': 'City Walls',
    'lake': 'Lake', 'tea': 'Tea Gardens', 'pastel': 'Pastel', 'aegean': 'Aegean',
    'sunburst': 'Sunburst', 'apricot': 'Apricot', 'copper': 'Copper', 'warm': 'Warm',
    'eiffel': 'Eiffel Tower', 'bigben': 'Big Ben', 'colosseum': 'Colosseum',
    'tvtower': 'TV Tower', 'palace': 'Palace', 'canal': 'Canals', 'gables': 'Gables',
    'spires': 'Spires', 'royal': 'Royal', 'gold': 'Gold', 'azulejo': 'Azulejo',
    'tiles': 'Tiles', 'parthenon': 'Parthenon', 'columns': 'Columns', 'onion': 'Onion Domes',
    'domes': 'Domes', 'burj': 'Burj Khalifa', 'pyramids': 'Pyramids', 'desert': 'Desert',
    'sand': 'Sand', 'coast': 'Coast', 'mountain': 'Mountains', 'riodejaneiro': 'Rio de Janeiro',
    'sails': 'Opera House', 'harbour': 'Harbour', 'table': 'Table Mountain',
    'marina': 'Marina Bay', 'skyline': 'Skyline', 'teal': 'Teal', 'neon': 'Neon',
    'night': 'Night', 'pearl': 'Pearl Tower', 'tower': 'Tower', 'temple': 'Temple',
    'gateway': 'Gateway', 'palms': 'Palms', 'ship': 'Ship', 'burgundy': 'Burgundy',
    'rose': 'Rose', 'maroon': 'Maroon', 'purple': 'Purple', 'grey': 'Grey', 'sky': 'Sky',
    'blue': 'Blue', 'red': 'Red', 'yellow': 'Yellow', 'green': 'Green', 'white': 'White',
    'black': 'Black', 'orange': 'Orange', 'pink': 'Pink', 'turquoise': 'Turquoise',
    'emerald': 'Emerald', 'lime': 'Lime',
}

TEAM_DISPLAY_NAMES = {
    'samsunspor': 'Samsunspor', 'konyaspor': 'Konyaspor', 'kayserispor': 'Kayserispor',
    'antalyaspor': 'Antalyaspor', 'alanyaspor': 'Alanyaspor', 'gaziantepfk': 'Gaziantep FK',
    'goztepe': 'Göztepe', 'kasimpasa': 'Kasımpaşa', 'rizespor': 'Çaykur Rizespor',
    'bursaspor': 'Bursaspor', 'mancity': 'Manchester City', 'manutd': 'Manchester United',
    'arsenal': 'Arsenal', 'chelsea': 'Chelsea', 'tottenham': 'Tottenham',
    'newcastle': 'Newcastle', 'psg': 'Paris Saint-Germain', 'marseille': 'Marseille',
    'monaco': 'AS Monaco', 'inter': 'Inter', 'acmilan': 'AC Milan', 'napoli': 'Napoli',
    'roma': 'AS Roma', 'lazio': 'Lazio', 'dortmund': 'Borussia Dortmund',
    'leverkusen': 'Bayer Leverkusen', 'atletico': 'Atlético Madrid', 'sevilla': 'Sevilla',
    'valencia': 'Valencia', 'ajax': 'Ajax', 'psv': 'PSV', 'feyenoord': 'Feyenoord',
    'benfica': 'Benfica', 'porto': 'FC Porto', 'sporting': 'Sporting CP',
    'celtic': 'Celtic', 'rangers': 'Rangers', 'boca': 'Boca Juniors',
    'river': 'River Plate', 'flamengo': 'Flamengo',
}

CITY_DISPLAY_NAMES = {
    'trabzon': 'Trabzon', 'konya': 'Konya', 'kayseri': 'Kayseri', 'samsun': 'Samsun',
    'gaziantep': 'Gaziantep', 'adana': 'Adana', 'mardin': 'Mardin',
    'diyarbakir': 'Diyarbakır', 'erzurum': 'Erzurum', 'van': 'Van', 'rize': 'Rize',
    'eskisehir': 'Eskişehir', 'mugla': 'Muğla', 'hatay': 'Hatay',
    'kahramanmaras': 'Kahramanmaraş', 'malatya': 'Malatya', 'kocaeli': 'Kocaeli',
    'edirne': 'Edirne', 'canakkale': 'Çanakkale', 'paris': 'Paris', 'london': 'London',
    'rome': 'Rome', 'berlin': 'Berlin', 'madrid': 'Madrid', 'amsterdam': 'Amsterdam',
    'prague': 'Prague', 'vienna': 'Vienna', 'lisbon': 'Lisbon', 'athens': 'Athens',
    'moscow': 'Moscow', 'dubai': 'Dubai', 'cairo': 'Cairo', 'rio': 'Rio de Janeiro',
    'sydney': 'Sydney', 'capetown': 'Cape Town', 'singapore': 'Singapore',
    'hongkong': 'Hong Kong', 'shanghai': 'Shanghai', 'seoul': 'Seoul', 'bangkok': 'Bangkok',
    'mumbai': 'Mumbai', 'losangeles': 'Los Angeles',
}


def build_extra_themes():
    out = {}
    for team_id, (title, kind, colors, tags) in EXTRA_TEAMS.items():
        out[team_id] = ('football', title, tags, football_theme(kind, colors))
    for city_id, title, painter, palette, variant, tags, blurb in CITY_SPECS:
        def make(painter=painter, palette=palette, variant=variant):
            return lambda img, rnd: painter(img, palette, variant)
        out[city_id] = ('city', title, ['city', city_id] + tags, make())
    return out


THEMES.update(build_extra_themes())


def _install_expansion():
    """Adds the club-crest variations and the new original studio themes."""
    specs = []
    for team_id, spec in FOOTBALL.items():
        short, _title, _fn, colors, _kind, tags = spec
        name = TEAM_DISPLAY_NAMES.get(team_id, short)
        specs.append((team_id, name, colors, tags))
    for team_id, (title, _kind, colors, tags) in EXTRA_TEAMS.items():
        specs.append((team_id, TEAM_DISPLAY_NAMES.get(team_id, title), colors, tags))

    crests = wrap_x.crest_themes(specs)
    customs = wrap_x.original_themes()
    team_ids = {spec[0] for spec in specs}
    ordered = {}
    for theme_id, value in THEMES.items():
        ordered[theme_id] = value
        if theme_id in team_ids:
            ordered[f'{theme_id}-crest'] = crests[f'{theme_id}-crest']
            ordered[f'{theme_id}-emblem'] = crests[f'{theme_id}-emblem']
    for theme_id, value in customs.items():
        if theme_id not in ordered:
            ordered[theme_id] = value
    THEMES.clear()
    THEMES.update(ordered)


_install_expansion()


def render(theme_id: str, vehicle: str) -> Image.Image:
    folder = os.path.join(ROOT, vehicle)
    template = Image.open(os.path.join(folder, 'template.png')).convert('RGBA')
    w, h = template.size
    base = Image.new('RGB', (w, h), (10, 10, 10))
    wrap_x.attach_layout(base, template, vehicle)
    art = THEMES[theme_id][3]
    painted = art(base, random.Random(theme_id))
    if painted is None:
        painted = base
    result = painted.convert('RGBA')
    result.putalpha(template.getchannel('A'))
    return result


def _render_job(job):
    theme_id, vehicle = job
    img = render(theme_id, vehicle)
    # Palette-quantised PNG keeps the alpha channel and shrinks each atlas
    # from ~100 KB to ~25 KB without visible banding on the flat vector art.
    q = img.quantize(colors=96, method=Image.Quantize.FASTOCTREE, dither=Image.Dither.NONE)
    out_dir = os.path.join(ROOT, vehicle, 'theme')
    os.makedirs(out_dir, exist_ok=True)
    path = os.path.join(out_dir, theme_id + '.png')
    q.save(path, optimize=True)
    return os.path.getsize(path)




def emit_theme_dart():
    """Rewrites lib/services/theme_catalog.dart from THEMES."""
    counts = {}
    for kind, _title, _tags, _fn in THEMES.values():
        counts[kind] = counts.get(kind, 0) + 1
    entries = []
    for theme_id, (kind, title, tags, _fn) in THEMES.items():
        tags_dart = ', '.join("'%s'" % t for t in tags)
        if kind == 'football' and 'crest' in tags:
            blurb = 'Club crest hero artwork and club colours for %s.' % title
        elif kind == 'football' and 'emblem' in tags:
            blurb = 'Repeating club emblem camo and club colours for %s.' % title
        elif kind == 'football':
            blurb = 'Football club colours and pattern for %s.' % title
        elif kind == 'city':
            blurb = '%s: a city theme painted for the wrap panels.' % title
        else:
            blurb = '%s: an original studio theme.' % title
        entries.append(
            "    WrapTheme(\n"
            "      id: '%s',\n"
            "      name: '%s',\n"
            "      kind: '%s',\n"
            "      tags: [%s],\n"
            "      blurb: '%s',\n"
            "    )," % (theme_id, title.replace("'", "\\'"), kind, tags_dart, blurb.replace("'", "\\'"))
        )
    lines = [
        "import '../models/tesla_model.dart';",
        "",
        "/// A themed wrap collection painted for every vehicle.",
        "///",
        "/// The artwork lives in `<vehicle>/theme/<id>.png`, generated by",
        "/// `tool/generate_theme_wraps.py`. Ids, titles and tags mirror the THEMES map",
        "/// in that script — regenerate this file with `--emit-dart` after editing it.",
        "class WrapTheme {",
        "  /// Stable slug, also the file name of the atlas.",
        "  final String id;",
        "",
        "  /// Title printed on the gallery card.",
        "  final String name;",
        "",
        "  /// Collection slug: `football`, `city` or `custom`.",
        "  final String kind;",
        "",
        "  /// Filter tags, including [kind].",
        "  final List<String> tags;",
        "",
        "  /// A sentence describing the look, used in tooltips and prompts.",
        "  final String blurb;",
        "",
        "  const WrapTheme({",
        "    required this.id,",
        "    required this.name,",
        "    required this.kind,",
        "    required this.tags,",
        "    required this.blurb,",
        "  });",
        "}",
        "",
        "/// The themed collections shipped with the app: %d football themes, %d city"
        % (counts.get('football', 0), counts.get('city', 0)),
        "/// themes and %d original studio themes." % counts.get('custom', 0),
        "class ThemeCatalog {",
        "  const ThemeCatalog._();",
        "",
        "  /// Every theme, grouped by collection.",
        "  static const List<WrapTheme> themes = [",
    ]
    lines.extend(entries)
    lines.extend([
        "  ];",
        "",
        "  /// Looks up a theme by its slug.",
        "  static WrapTheme? byId(String id) {",
        "    for (final theme in themes) {",
        "      if (theme.id == id) return theme;",
        "    }",
        "    return null;",
        "  }",
        "",
        "  /// Asset path of [theme]'s atlas for [vehicle].",
        "  static String assetPath(TeslaModel vehicle, WrapTheme theme) =>",
        "      '${vehicle.folder}/theme/${theme.id}.png';",
        "}",
        "",
    ])
    path = os.path.join(ROOT, 'lib', 'services', 'theme_catalog.dart')
    with open(path, 'w') as fh:
        fh.write('\n'.join(lines))
    print('wrote', path, 'with', len(THEMES), 'themes')


def emit_labels_snippet():
    """Prints Dart label-map entries for tags missing from design_tags.dart."""
    import re
    dart_path = os.path.join(ROOT, 'lib', 'services', 'design_tags.dart')
    existing = set()
    if os.path.exists(dart_path):
        existing = set(re.findall(r"'([a-z0-9-]+)':", open(dart_path).read()))
    labels = {}
    labels.update(TEAM_DISPLAY_NAMES)
    labels.update(CITY_DISPLAY_NAMES)
    labels.update(NEW_CITY_TAGS)
    for _theme_id, (_kind, _title, tags, _fn) in THEMES.items():
        for tag in tags:
            if tag not in labels and tag not in existing and not tag.isdigit():
                labels[tag] = tag.replace('-', ' ').title()
    out = []
    for slug in sorted(labels):
        if slug in existing:
            continue
        out.append("    '%s': '%s'," % (slug, labels[slug].replace("'", "\\'")))
    print('\n'.join(out))


def main():
    import sys
    if '--emit-dart' in sys.argv:
        emit_theme_dart()
        if len(sys.argv) == 2:
            return
    if '--emit-labels' in sys.argv:
        emit_labels_snippet()
        if len(sys.argv) == 2:
            return
    only_new = '--only-new' in sys.argv
    jobs = []
    for vehicle in VEHICLES:
        for theme_id in THEMES:
            if only_new:
                path = os.path.join(ROOT, vehicle, 'theme', theme_id + '.png')
                if os.path.exists(path):
                    continue
            jobs.append((theme_id, vehicle))
    if not jobs:
        print('nothing to render')
        return
    import multiprocessing as mp
    ctx = mp.get_context('fork')
    with ctx.Pool(processes=min(4, os.cpu_count() or 2)) as pool:
        total = 0
        done = 0
        for size in pool.imap_unordered(_render_job, jobs, chunksize=4):
            total += size
            done += 1
            if done % 120 == 0:
                print('rendered', done, '/', len(jobs), flush=True)
    print('rendered', len(jobs), 'theme wraps, engine:', len(THEMES), 'themes x', len(VEHICLES), 'vehicles,', round(total / 1e6, 1), 'MB')


if __name__ == '__main__':
    main()
