"""Extra theme artwork: club crest variations and original custom wraps.

Kept separate from ``generate_theme_wraps.py`` so the large procedural city
painters stay readable. Everything here draws at the vehicle template size and
is clipped to Tesla's panel alpha by the main generator.
"""

from __future__ import annotations

import math
import os
import random
from functools import lru_cache

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CREST_DIR = os.path.join(ROOT, 'assets', 'team_crests')

_LAYOUTS = {}


def _rgb(value):
    if not isinstance(value, str):
        return tuple(int(v) for v in value[:3])
    value = value.lstrip('#')
    return tuple(int(value[i:i + 2], 16) for i in (0, 2, 4))


def _mix(a, b, t):
    a, b = np.array(_rgb(a), np.float32), np.array(_rgb(b), np.float32)
    return tuple(int(v) for v in np.clip(a * (1 - t) + b * t, 0, 255))


def _shade(value, factor):
    rgb = np.array(_rgb(value), np.float32)
    return tuple(int(v) for v in np.clip(rgb * factor, 0, 255))


def _vgrad(w, h, top, bottom, end=None):
    a, b = np.array(_rgb(top), np.float32)[None, None, :], np.array(_rgb(bottom), np.float32)[None, None, :]
    c = np.array(_rgb(end), np.float32)[None, None, :] if end else b
    t = np.linspace(0, 1, h, dtype=np.float32)[:, None, None]
    lo = np.clip(t * 2, 0, 1)
    hi = np.clip((t - 0.5) * 2, 0, 1)
    arr = np.where(t < 0.5, a + (b - a) * lo, b + (c - b) * hi)
    arr = np.broadcast_to(arr, (h, w, 3)).astype(np.uint8)
    return Image.fromarray(arr, 'RGB')


def _dgrad(w, h, c1, c2, c3=None):
    c1, c2 = np.array(_rgb(c1), np.float32), np.array(_rgb(c2), np.float32)
    c3 = np.array(_rgb(c3 if c3 else c2), np.float32)
    xs = np.linspace(0, 1, w, dtype=np.float32)[None, :]
    ys = np.linspace(0, 1, h, dtype=np.float32)[:, None]
    t = (xs + ys) / 2
    lo = np.clip(t * 2, 0, 1)[..., None]
    hi = np.clip((t - 0.5) * 2, 0, 1)[..., None]
    arr = np.where((t < 0.5)[..., None],
                   c1 + (c2 - c1) * lo, c2 + (c3 - c2) * hi)
    return Image.fromarray(arr.astype(np.uint8), 'RGB')


def _composite(img, overlay):
    base = img.convert('RGBA')
    img.paste(Image.alpha_composite(base, overlay).convert('RGB'))
    return img


def _star(d, cx, cy, r, color, points=5, rot=-90):
    col = _rgb(color) if isinstance(color, str) else color
    pts = []
    for i in range(points * 2):
        rr = r if i % 2 == 0 else r * 0.4
        a = math.radians(rot + i * 180 / points)
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    d.polygon(pts, fill=col)


# ---------------------------------------------------------------------------
# Crests (from transparent PNGs in assets/team_crests)
# ---------------------------------------------------------------------------

@lru_cache(maxsize=64)
def load_crest(team_id):
    path = os.path.join(CREST_DIR, team_id + '.png')
    return Image.open(path).convert('RGBA')


def _logo_luminance(crest):
    arr = np.asarray(crest, dtype=np.float32)
    mask = arr[..., 3] > 20
    if not mask.any():
        return 128.0
    rgb = arr[..., :3][mask]
    return float(np.mean(rgb[:, 0] * 0.2126 + rgb[:, 1] * 0.7152 + rgb[:, 2] * 0.0722))


@lru_cache(maxsize=600)
def _badge(team_id, colors, size, shape):
    """A high-contrast club badge: shadow, ring, plate and the crest."""
    crest = load_crest(team_id)
    primary, secondary, accent = colors
    s = size
    light_logo = _logo_luminance(crest) > 165
    plate = _rgb('#F7F3E8') if not light_logo else _rgb('#101725')
    if _logo_luminance(crest) < 85:
        plate = _rgb('#F7F3E8')
    ring = _rgb(primary)
    if abs(sum(ring) - sum(plate)) < 150:
        ring = _rgb(accent)
    edge = _rgb('#FFFFFF') if sum(plate) < 350 else _rgb('#111111')

    layer = Image.new('RGBA', (s, s), (0, 0, 0, 0))
    # soft drop shadow
    shadow = Image.new('RGBA', (s, s), (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    if shape == 'hex':
        cx = cy = s / 2
        r = s * 0.43
        pts = [(cx + r * math.cos(math.radians(-90 + k * 60)),
                cy + r * math.sin(math.radians(-90 + k * 60))) for k in range(6)]
        sd.polygon([(px + s * 0.015, py + s * 0.03) for px, py in pts], fill=(0, 0, 0, 115))
    else:
        sd.ellipse((s * 0.055, s * 0.075, s * 0.945, s * 0.965), fill=(0, 0, 0, 115))
    shadow = shadow.filter(ImageFilter.GaussianBlur(max(2, s * 0.026)))
    layer.alpha_composite(shadow)

    d = ImageDraw.Draw(layer)
    if shape == 'hex':
        cx = cy = s / 2
        r = s * 0.43
        pts = [(cx + r * math.cos(math.radians(-90 + k * 60)),
                cy + r * math.sin(math.radians(-90 + k * 60))) for k in range(6)]
        d.polygon(pts, fill=edge)
        r2 = s * 0.405
        pts2 = [(cx + r2 * math.cos(math.radians(-90 + k * 60)),
                 cy + r2 * math.sin(math.radians(-90 + k * 60))) for k in range(6)]
        d.polygon(pts2, fill=ring)
        r3 = s * 0.365
        pts3 = [(cx + r3 * math.cos(math.radians(-90 + k * 60)),
                 cy + r3 * math.sin(math.radians(-90 + k * 60))) for k in range(6)]
        d.polygon(pts3, fill=plate)
        inner = [(cx + (r3 - s * 0.035) * math.cos(math.radians(-90 + k * 60)),
                  cy + (r3 - s * 0.035) * math.sin(math.radians(-90 + k * 60))) for k in range(6)]
        d.line(inner + [inner[0]], fill=edge, width=max(2, s // 70))
    else:
        d.ellipse((s * 0.035, s * 0.035, s * 0.965, s * 0.965), fill=edge)
        d.ellipse((s * 0.065, s * 0.065, s * 0.935, s * 0.935), fill=ring)
        d.ellipse((s * 0.11, s * 0.11, s * 0.89, s * 0.89), fill=plate)
        d.arc((s * 0.145, s * 0.145, s * 0.855, s * 0.855), 200, 340,
              fill=secondary, width=max(2, s // 55))

    lw, lh = crest.size
    scale = min((s * 0.60) / lw, (s * 0.62) / lh)
    c = crest.resize((max(1, round(lw * scale)), max(1, round(lh * scale))),
                     Image.Resampling.LANCZOS)
    layer.alpha_composite(c, ((s - c.width) // 2, (s - c.height) // 2))

    if shape != 'hex':
        # tiny stars on the bottom arc give the badge a football crest finish
        for ang in (55, 90, 125):
            a = math.radians(ang)
            _star(d, s * 0.5 + math.cos(a) * s * 0.355,
                  s * 0.5 + math.sin(a) * s * 0.355, s * 0.022, edge)
    return layer


def _find_spots(alpha, side_frac, count):
    """Find square placements with the most opaque template pixels.

    The same locator runs for every vehicle, so a crest lands on a broad panel
    (bonnet, door, roof) instead of in a transparent cut-out.
    """
    arr = np.asarray(alpha, dtype=np.float64)
    h, w = arr.shape
    side = max(48, int(min(w, h) * side_frac))
    a = (arr > 128).astype(np.float64)
    integral = np.pad(a, ((1, 0), (1, 0))).cumsum(0).cumsum(1)
    step = max(8, side // 12)
    ys = np.arange(0, h - side + 1, step)
    xs = np.arange(0, w - side + 1, step)
    if not len(ys) or not len(xs):
        return [(int((w - side) / 2), int((h - side) / 2), side)]
    suma = (integral[np.ix_(ys + side, xs + side)]
            - integral[np.ix_(ys, xs + side)]
            - integral[np.ix_(ys + side, xs)]
            + integral[np.ix_(ys, xs)]) / float(side * side)
    order = np.dstack(np.unravel_index(np.argsort(suma.ravel())[::-1], suma.shape))[0]
    chosen = []
    centers = []
    for yi, xi in order:
        x, y = int(xs[xi]), int(ys[yi])
        cx, cy = x + side / 2, y + side / 2
        if any(abs(cx - ox) < side * 1.04 and abs(cy - oy) < side * 1.04
               for ox, oy in centers):
            continue
        centers.append((cx, cy))
        chosen.append((x, y, side))
        if len(chosen) >= count:
            break
    return chosen


def attach_layout(base, template, vehicle):
    """Adds panel-aware crest placements to a blank canvas's ``info``."""
    if vehicle not in _LAYOUTS:
        alpha = template.getchannel('A')
        _LAYOUTS[vehicle] = {
            'hero': _find_spots(alpha, 0.245, 3),
            'mosaic': _find_spots(alpha, 0.185, 5),
            'small': _find_spots(alpha, 0.135, 7),
        }
    base.info['logo_spots'] = _LAYOUTS[vehicle]
    base.info['vehicle'] = vehicle


def _fallback_spots(w, h, frac, count):
    side = int(min(w, h) * frac)
    boxes = []
    for i in range(count):
        col = i % 2
        row = i // 2
        boxes.append((int(w * (0.12 + col * 0.42)),
                      int(h * (0.10 + row * 0.28)), side))
    return boxes


def _spots(img, key, fallback_frac, fallback_count):
    info = img.info.get('logo_spots') or {}
    boxes = info.get(key)
    if boxes:
        return boxes
    return _fallback_spots(img.width, img.height, fallback_frac, fallback_count)


def _paste_badge(img, team_id, colors, box, shape='circle', scale=0.84):
    x, y, side = box
    size = max(64, int(side * scale))
    badge = _badge(team_id, colors, size, shape)
    img.paste(badge, (int(x + (side - size) / 2), int(y + (side - size) / 2)), badge)


def _tile_watermark(img, crest, scale=0.26, opacity=0.16, angle=-24):
    w, h = img.size
    tile = crest.copy()
    tw = int(w * scale)
    ratio = tw / tile.width
    tile = tile.resize((tw, max(1, int(tile.height * ratio))), Image.Resampling.LANCZOS)
    alpha = tile.getchannel('A').point(lambda v: int(v * opacity))
    tile.putalpha(alpha)
    tile = tile.rotate(angle, expand=True, resample=Image.Resampling.BICUBIC)
    step_x = max(40, int(tile.width * 0.78))
    step_y = max(40, int(tile.height * 0.78))
    row = 0
    y = -tile.height
    while y < h + tile.height:
        x = -tile.width + (row % 2) * step_x // 2
        while x < w + tile.width:
            img.paste(tile, (x, y), tile)
            x += step_x
        y += step_y
        row += 1


def _sunburst(img, cx, cy, color, rays=28, alpha=42):
    w, h = img.size
    over = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    col = _rgb(color) + (alpha,)
    for i in range(rays):
        a0 = math.radians(i * 360 / rays)
        a1 = a0 + math.radians(180 / rays)
        r = max(w, h) * 1.4
        d.polygon([(cx, cy), (cx + r * math.cos(a0), cy + r * math.sin(a0)),
                   (cx + r * math.cos(a1), cy + r * math.sin(a1))], fill=col)
    img.paste(Image.alpha_composite(img.convert('RGBA'), over).convert('RGB'))


def _crest_art(team_id, colors, variant):
    primary, secondary, accent = colors
    dark = _mix(primary, '#090C12', 0.68)
    mid = _mix(primary, '#090C12', 0.28)

    def art(img, rnd):
        w, h = img.size
        if variant == 'crest':
            img.paste(_dgrad(w, h, dark, mid, _shade(secondary, 0.72)))
            _sunburst(img, w * 0.5, h * 0.48, accent, rays=32, alpha=30)
            d = ImageDraw.Draw(img)
            # crisp diagonal sash + twin pinstripes in club colours
            d.polygon([(w * 0.06, 0), (w * 0.30, 0), (w * 0.94, h), (w * 0.70, h)],
                      fill=_rgb(secondary))
            d.polygon([(w * 0.34, 0), (w * 0.37, 0), (w * 1.01, h), (w * 0.98, h)],
                      fill=_rgb(accent))
            d.polygon([(w * 0.0, h * 0.70), (w, h * 0.24), (w, h * 0.29), (0, h * 0.75)],
                      fill=_shade(primary, 0.62))
            d.rectangle((0, h * 0.955, w, h), fill=_rgb(accent))
            # a subtle grille of tonal lines gives the flat panels depth
            for x in range(0, w + w // 24, max(18, w // 24)):
                d.line([(x, 0), (x + w * 0.16, h)], fill=_shade(secondary, 0.85), width=1)
            for box in _spots(img, 'hero', 0.245, 3)[:3]:
                _paste_badge(img, team_id, colors, box, shape='circle', scale=0.88)
        else:
            img.paste(_vgrad(w, h, _mix(primary, '#06090F', 0.55),
                             _mix(secondary, '#06090F', 0.38)))
            # repeating crest watermark: unmistakable emblem camo
            _tile_watermark(img, load_crest(team_id), scale=0.30, opacity=0.20, angle=-22)
            d = ImageDraw.Draw(img)
            # flowing lightning bands in the two club colours
            for k, col in enumerate((secondary, accent, primary)):
                y0 = h * (0.20 + k * 0.25)
                pts = [(0, y0 + h * 0.08), (w * 0.24, y0 - h * 0.03),
                       (w * 0.48, y0 + h * 0.05), (w * 0.73, y0 - h * 0.06),
                       (w, y0 + h * 0.02)]
                d.line(pts, fill=_rgb(col), width=max(8, w // 55),
                       joint='curve')
            d.line([(0, h * 0.08), (w, h * 0.08)], fill=_rgb(accent), width=max(4, w // 140))
            d.line([(0, h * 0.92), (w, h * 0.92)], fill=_rgb(secondary), width=max(4, w // 140))
            for box in _spots(img, 'mosaic', 0.185, 5)[:5]:
                _paste_badge(img, team_id, colors, box, shape='hex', scale=0.90)
        return img

    return art


def crest_themes(team_specs):
    """Builds two extra themes per club: Crest Hero and Emblem Camo."""
    out = {}
    for team_id, name, colors, base_tags in team_specs:
        colour_tags = [t for t in base_tags if t not in ('football', team_id)]
        hero_tags = ['football', team_id, 'crest'] + colour_tags
        camo_tags = ['football', team_id, 'emblem', 'camo'] + colour_tags
        out[f'{team_id}-crest'] = (
            'football', f'{name} Crest Hero', hero_tags,
            _crest_art(team_id, colors, 'crest'))
        out[f'{team_id}-emblem'] = (
            'football', f'{name} Emblem Camo', camo_tags,
            _crest_art(team_id, colors, 'emblem'))
    return out


# ---------------------------------------------------------------------------
# Original custom themes
# ---------------------------------------------------------------------------

def art_urban_camo(img, rnd):
    w, h = img.size
    img.paste(_dgrad(w, h, '#0B1018', '#1D2B3A', '#394B5B'))
    d = ImageDraw.Draw(img)
    rng = random.Random(41)
    palette = ['#090D14', '#253647', '#53697A', '#C9D3DA', '#334B5F']
    for _ in range(95):
        cx, cy = rng.randint(-40, w + 40), rng.randint(-40, h + 40)
        rx, ry = rng.randint(w // 22, w // 7), rng.randint(h // 28, h // 8)
        pts = []
        for k in range(6):
            a = k * math.pi / 3 + rng.random() * 0.4
            rr = 0.7 + rng.random() * 0.55
            pts.append((cx + math.cos(a) * rx * rr, cy + math.sin(a) * ry * rr))
        d.polygon(pts, fill=_rgb(rng.choice(palette)))
    d.line([(0, h * 0.56), (w, h * 0.30)], fill=_rgb('#E8EEF2'), width=max(6, w // 100))
    return img


def art_gulf_racing(img, rnd):
    w, h = img.size
    img.paste(_vgrad(w, h, '#79C7E8', '#4BA6CE'))
    d = ImageDraw.Draw(img)
    # racing stripes through the middle, repeated along the length
    d.rectangle((0, h * 0.36, w, h * 0.64), fill=_rgb('#F58220'))
    d.rectangle((0, h * 0.328, w, h * 0.345), fill=_rgb('#0B1E3A'))
    d.rectangle((0, h * 0.655, w, h * 0.672), fill=_rgb('#0B1E3A'))
    for x in range(w // 10, w, w // 5):
        d.ellipse((x - w * 0.06, h * 0.5 - w * 0.06,
                   x + w * 0.06, h * 0.5 + w * 0.06), fill=_rgb('#FAF7EE'))
        d.ellipse((x - w * 0.052, h * 0.5 - w * 0.052,
                   x + w * 0.052, h * 0.5 + w * 0.052), outline=_rgb('#0B1E3A'),
                  width=max(3, w // 240))
        # a bold geometric 7 (no font dependency)
        x0 = x - w * 0.018
        d.line([(x0, h * 0.5 - w * 0.025), (x0 + w * 0.036, h * 0.5 - w * 0.025)],
               fill=_rgb('#0B1E3A'), width=max(4, w // 170))
        d.line([(x0 + w * 0.036, h * 0.5 - w * 0.025),
                (x0 + w * 0.008, h * 0.5 + w * 0.03)],
               fill=_rgb('#0B1E3A'), width=max(4, w // 170))
    for x in range(0, w, w // 28):
        d.line([(x, 0), (x + w * 0.07, h)], fill=_rgb('#1A78A0'), width=2)
    return img


def art_topographic(img, rnd):
    w, h = img.size
    img.paste(_dgrad(w, h, '#0B2B2A', '#15564C', '#2A7A5E'))
    d = ImageDraw.Draw(img)
    rng = random.Random(12)
    for cx, cy, scale in ((w * 0.28, h * 0.32, 1.0), (w * 0.76, h * 0.72, 0.85)):
        for i in range(26):
            base = (i + 2) * w * 0.021 * scale
            pts = []
            for k in range(73):
                a = k / 72 * math.tau
                wobble = 1 + 0.10 * math.sin(a * 3 + i * 0.22) + 0.05 * math.sin(a * 7)
                pts.append((cx + math.cos(a) * base * 1.25 * wobble,
                            cy + math.sin(a) * base * wobble))
            col = '#9AD7B7' if i % 3 else '#F2C66D'
            d.line(pts, fill=_rgb(col), width=2 if i % 3 else 3)
    for _ in range(18):
        x, y = rng.randint(0, w), rng.randint(0, h)
        d.ellipse((x, y, x + 6, y + 6), fill=_rgb('#F2C66D'))
    return img


def art_hex_forge(img, rnd):
    w, h = img.size
    img.paste(_dgrad(w, h, '#090B0F', '#161A21', '#29221A'))
    over = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    r = max(28, w // 21)
    rng = random.Random(7)
    for row, y in enumerate(range(-r, h + r * 2, int(r * 1.5))):
        for x in range(-r, w + r * 2, int(r * 1.732)):
            cx = x + (row % 2) * r * 0.866
            pts = [(cx + r * math.cos(math.radians(k * 60)),
                    y + r * math.sin(math.radians(k * 60))) for k in range(6)]
            roll = rng.random()
            if roll < 0.12:
                d.polygon(pts, fill=_rgb('#C99A3E') + (140,))
            elif roll < 0.22:
                d.polygon(pts, fill=_rgb('#7E5A22') + (80,))
            d.line(pts + [pts[0]], fill=_rgb('#D9B25A') + (115,), width=2)
    # molten gold diagonal slash
    d.polygon([(0, h * 0.68), (w * 0.38, 0), (w * 0.48, 0), (0, h * 0.84)],
              fill=_rgb('#F5C25B') + (175,))
    img.paste(Image.alpha_composite(img.convert('RGBA'), over).convert('RGB'))
    return img


def art_liquid_surge(img, rnd):
    w, h = img.size
    img.paste(_vgrad(w, h, '#061426', '#0B3C5D', '#19A7CE'))
    over = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    rng = random.Random(9)
    for i in range(15):
        base = h * (0.10 + i * 0.062)
        amp = h * (0.035 + 0.018 * math.sin(i * 1.3))
        col = _rgb(rng.choice(['#6FE7F2', '#E8FBFF', '#0E7FA8', '#83F0DD']))
        pts = [(0, h)]
        for x in range(0, w + 16, 16):
            y = base + math.sin(x / (w * 0.13) + i * 0.9) * amp + math.sin(x / (w * 0.045)) * amp * 0.25
            pts.append((x, y))
        pts += [(w, h)]
        d.polygon(pts, fill=col + (66,))
        d.line(pts[1:-1], fill=_rgb('#C8F7FF') + (125,), width=2)
    img.paste(Image.alpha_composite(img.convert('RGBA'), over).convert('RGB'))
    return img


def art_retro_sunset(img, rnd):
    w, h = img.size
    img.paste(_vgrad(w, h, '#100B3A', '#5B1A67', '#F06A47'))
    d = ImageDraw.Draw(img)
    cx, cy, r = w * 0.5, h * 0.38, w * 0.23
    # striped sun with a horizon cut-out
    for i in range(7):
        rr = r * (1 - i * 0.065)
        col = ['#FFE46B', '#FFC857', '#FF9B54', '#FF7088'][i % 4]
        d.ellipse((cx - rr, cy - rr, cx + rr, cy + rr), fill=_rgb(col))
        d.rectangle((cx - rr, cy + r * 0.16 + i * r * 0.085,
                     cx + rr, cy + r * 0.16 + (i + 1) * r * 0.085),
                    fill=_rgb('#5B1A67'))
    # horizon and neon perspective grid
    horizon = h * 0.66
    d.rectangle((0, horizon, w, h), fill=_rgb('#160D38'))
    for i in range(11):
        y = horizon + (h - horizon) * (i / 10) ** 1.7
        d.line([(0, y), (w, y)], fill=_rgb('#33D7DD'), width=2)
    for i in range(-9, 10):
        x_top = cx + i * w * 0.035
        x_bot = cx + i * w * 0.17
        d.line([(x_top, horizon), (x_bot, h)], fill=_rgb('#F260A4'), width=2)
    rng = random.Random(5)
    for _ in range(50):
        x, y = rng.randint(0, w), rng.randint(0, int(h * 0.45))
        d.rectangle((x, y, x + 2, y + 2), fill=_rgb('#FFF3D6'))
    return img


def art_emerald_canopy(img, rnd):
    w, h = img.size
    img.paste(_dgrad(w, h, '#052419', '#0C5136', '#2B855C'))
    over = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    rng = random.Random(21)
    greens = ['#0A3D2A', '#168254', '#5BC48A', '#A8E6B8', '#E5D7A5']
    for i in range(22):
        cx, cy = rng.randint(0, w), rng.randint(0, h)
        L, W = rng.randint(w // 10, w // 4), rng.randint(w // 36, w // 14)
        ang = rng.uniform(-0.9, 0.9)
        pts = []
        for k in range(25):
            t = k / 24
            pts.append((cx + math.cos(ang) * (t - 0.5) * 2 * L,
                        cy + math.sin(ang) * (t - 0.5) * 2 * L - math.sin(t * math.pi) * W))
        for k in range(25):
            t = 1 - k / 24
            pts.append((cx + math.cos(ang) * (t - 0.5) * 2 * L,
                        cy + math.sin(ang) * (t - 0.5) * 2 * L + math.sin(t * math.pi) * W))
        col = _rgb(rng.choice(greens))
        d.polygon(pts, fill=col + (120,))
        d.line([(cx - math.cos(ang) * L, cy - math.sin(ang) * L),
                (cx + math.cos(ang) * L, cy + math.sin(ang) * L)],
               fill=_rgb('#D8C58B') + (145,), width=3)
    img.paste(Image.alpha_composite(img.convert('RGBA'), over).convert('RGB'))
    return img


def art_marble_ink(img, rnd):
    w, h = img.size
    img.paste(_vgrad(w, h, '#F5F0E6', '#E3DED2'))
    over = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    rng = random.Random(33)
    for i in range(20):
        y = rng.randint(-100, h + 100)
        pts = [(x, y + math.sin(x / (w * 0.12) + i) * h * 0.12
                + math.sin(x / (w * 0.035) + i * 2) * h * 0.035)
               for x in range(-20, w + 30, 14)]
        col = _rgb(rng.choice(['#1B1D22', '#4A4F57', '#C39B45', '#8A6A2C']))
        d.line(pts, fill=col + (rng.randint(55, 135),), width=rng.choice([2, 4, 7, 11]))
    over = over.filter(ImageFilter.GaussianBlur(0.7))
    img.paste(Image.alpha_composite(img.convert('RGBA'), over).convert('RGB'))
    d = ImageDraw.Draw(img)
    for _ in range(9):
        x, y = rng.randint(0, w), rng.randint(0, h)
        _star(d, x, y, rng.randint(12, 24), '#C39B45', points=4, rot=45)
    return img


def art_rally_checker(img, rnd):
    w, h = img.size
    img.paste(_dgrad(w, h, '#8C0D14', '#D51B27', '#F2483F'))
    size = max(28, w // 15)
    checker = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    cd = ImageDraw.Draw(checker)
    for row, y in enumerate(range(-h, h * 2, size)):
        for col, x in enumerate(range(-w, w * 2, size)):
            if (row + col) % 2 == 0:
                cd.rectangle((x, y, x + size, y + size), fill=(250, 248, 240, 255))
            else:
                cd.rectangle((x, y, x + size, y + size), fill=(15, 17, 22, 235))
    checker = checker.rotate(-16, resample=Image.Resampling.BICUBIC, expand=False)
    mask = Image.new('L', (w, h), 0)
    md = ImageDraw.Draw(mask)
    md.polygon([(0, h * 0.24), (w, h * 0.12), (w, h * 0.64), (0, h * 0.76)], fill=165)
    img.paste(checker, (0, 0), mask)
    d = ImageDraw.Draw(img)
    d.polygon([(0, h * 0.82), (w, h * 0.72), (w, h * 0.79), (0, h * 0.89)],
              fill=_rgb('#F6D34B'))
    d.line([(0, h * 0.18), (w, h * 0.06)], fill=_rgb('#F6D34B'), width=max(6, w // 90))
    return img


def art_nebula_dust(img, rnd):
    w, h = img.size
    img.paste(_dgrad(w, h, '#09031A', '#1F0D3F', '#4A155E'))
    over = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    rng = random.Random(13)
    for _ in range(14):
        cx, cy = rng.randint(0, w), rng.randint(0, h)
        rx, ry = rng.randint(w // 10, w // 3), rng.randint(h // 14, h // 4)
        c = rng.choice([(121, 52, 255), (255, 75, 173), (38, 196, 236), (255, 168, 76)])
        d.ellipse((cx - rx, cy - ry, cx + rx, cy + ry), fill=c + (38,))
    over = over.filter(ImageFilter.GaussianBlur(max(8, w // 40)))
    img.paste(Image.alpha_composite(img.convert('RGBA'), over).convert('RGB'))
    d = ImageDraw.Draw(img)
    for _ in range(260):
        x, y = rng.randint(0, w), rng.randint(0, h)
        r = rng.choice([1, 1, 2, 2, 3])
        col = rng.choice(['#FFFFFF', '#D8C8FF', '#8CDBFF', '#FFE2A6'])
        d.ellipse((x, y, x + r, y + r), fill=col)
    for _ in range(10):
        _star(d, rng.randint(0, w), rng.randint(0, h), rng.randint(7, 18), '#FFFFFF')
    return img


def art_prism_shards(img, rnd):
    w, h = img.size
    img.paste(_dgrad(w, h, '#070A14', '#141C2F', '#2B1F46'))
    over = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    rng = random.Random(27)
    palette = ['#22D3EE', '#7C3AED', '#F43F5E', '#F59E0B', '#A7F3D0', '#FFFFFF']
    step = max(110, w // 7)
    for row in range(-1, h // step + 2):
        for col in range(-1, w // step + 2):
            x0 = col * step + rng.randint(-step // 3, step // 3)
            y0 = row * step + rng.randint(-step // 3, step // 3)
            p1 = (x0 + rng.randint(0, step), y0 + rng.randint(0, step // 3))
            p2 = (x0 + rng.randint(0, step // 3), y0 + rng.randint(0, step))
            colr = _rgb(rng.choice(palette))
            d.polygon([(x0, y0), p1, p2], fill=colr + (rng.randint(60, 160),),
                      outline=colr + (180,))
    img.paste(Image.alpha_composite(img.convert('RGBA'), over).convert('RGB'))
    return img


def art_koi_current(img, rnd):
    w, h = img.size
    img.paste(_dgrad(w, h, '#061223', '#0C3E5C', '#167B8C'))
    over = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    for i in range(10):
        cx, cy = w * (0.12 + (i % 3) * 0.36), h * (0.18 + (i // 3) * 0.27)
        for k in range(5):
            rr = max(18, w * (0.035 + k * 0.028))
            d.arc((cx - rr, cy - rr * 0.72, cx + rr, cy + rr * 0.72), 180, 395,
                  fill=_rgb('#BCEAF0') + (110,), width=3)
    for cx, cy, sx in ((w * 0.30, h * 0.48, 1), (w * 0.72, h * 0.72, -1)):
        d.ellipse((cx - w * 0.12, cy - h * 0.055, cx + w * 0.12, cy + h * 0.055),
                  fill=_rgb('#FF7A2F') + (190,))
        d.polygon([(cx - sx * w * 0.1, cy), (cx - sx * w * 0.22, cy - h * 0.07),
                   (cx - sx * w * 0.22, cy + h * 0.07)], fill=_rgb('#FF9A4A') + (190,))
        eye_outer = [cx + sx * w * 0.045, cy - h * 0.03, cx + sx * w * 0.07, cy - h * 0.005]
        ex0, ex1 = min(eye_outer[0], eye_outer[2]), max(eye_outer[0], eye_outer[2])
        ey0, ey1 = min(eye_outer[1], eye_outer[3]), max(eye_outer[1], eye_outer[3])
        d.ellipse((ex0, ey0, ex1, ey1), fill=_rgb('#111B28') + (230,))
        eye_inner = [cx + sx * w * 0.048, cy - h * 0.026, cx + sx * w * 0.058, cy - h * 0.016]
        ix0, ix1 = min(eye_inner[0], eye_inner[2]), max(eye_inner[0], eye_inner[2])
        iy0, iy1 = min(eye_inner[1], eye_inner[3]), max(eye_inner[1], eye_inner[3])
        d.ellipse((ix0, iy0, ix1, iy1), fill=(255, 255, 255, 230))
        for k in range(3):
            d.ellipse((cx - w * 0.05 + k * w * 0.045, cy - h * 0.026,
                       cx - w * 0.015 + k * w * 0.045, cy + h * 0.026),
                      outline=_rgb('#FFF3E0') + (140,), width=2)
    img.paste(Image.alpha_composite(img.convert('RGBA'), over).convert('RGB'))
    return img


def art_brutalist(img, rnd):
    w, h = img.size
    img.paste(_vgrad(w, h, '#8E8E8A', '#C4C2B8'))
    rng = random.Random(17)
    cols = ['#24262A', '#4F5258', '#D9D5C7', '#E0B341', '#C74B3C', '#7A7C7F']
    d = ImageDraw.Draw(img)
    y = 0
    while y < h:
        bh = rng.randint(h // 9, h // 4)
        x = -rng.randint(0, w // 5)
        while x < w:
            bw = rng.randint(w // 8, w // 3)
            col = rng.choice(cols)
            d.rectangle((x, y, x + bw, y + bh), fill=_rgb(col), outline=_rgb('#16181B'), width=max(3, w // 180))
            if rng.random() < 0.45:
                for k in range(3):
                    yy = y + bh * (0.2 + k * 0.25)
                    d.rectangle((x + bw * 0.1, yy, x + bw * 0.36, yy + bh * 0.13), fill=_rgb('#B5B2A6'))
            x += bw
        y += bh
    d.line([(0, h - 8), (w, h - 8)], fill=_rgb('#E0B341'), width=10)
    return img


def art_solar_flare(img, rnd):
    w, h = img.size
    img.paste(_vgrad(w, h, '#100704', '#35140B', '#7A2E11'))
    over = Image.new('RGBA', (w, h), (0, 0, 0, 0))
    d = ImageDraw.Draw(over)
    cx, cy = w * 0.5, h * 0.44
    for i in range(36):
        a0 = math.radians(i * 10)
        a1 = a0 + math.radians(4)
        r = max(w, h)
        d.polygon([(cx, cy), (cx + math.cos(a0) * r, cy + math.sin(a0) * r),
                   (cx + math.cos(a1) * r, cy + math.sin(a1) * r)],
                  fill=_rgb('#FF8C32') + (55,))
    for rr, col in ((w * 0.30, '#C23B14'), (w * 0.23, '#F06A1F'),
                    (w * 0.16, '#FFB23F'), (w * 0.09, '#FFE9A6')):
        d.ellipse((cx - rr, cy - rr, cx + rr, cy + rr), fill=_rgb(col) + (220,))
    for k in range(4):
        rr = w * (0.33 + k * 0.035)
        d.arc((cx - rr, cy - rr, cx + rr, cy + rr), 190 + k * 8, 350 - k * 8,
              fill=_rgb('#FFD27A') + (180,), width=5)
    img.paste(Image.alpha_composite(img.convert('RGBA'), over).convert('RGB'))
    return img


def art_velvet_damask(img, rnd):
    w, h = img.size
    img.paste(_vgrad(w, h, '#041710', '#0B3A24'))
    d = ImageDraw.Draw(img)
    gold = '#C9A24A'
    light = '#E8CD83'
    step = max(84, w // 10)
    for row in range(-1, h // step + 2):
        for col in range(-1, w // step + 2):
            cx = col * step + (row % 2) * step * 0.5
            cy = row * step * 0.72
            # diamond medallion with inner petals
            pts = [(cx, cy - step * 0.34), (cx + step * 0.25, cy),
                   (cx, cy + step * 0.34), (cx - step * 0.25, cy)]
            d.polygon(pts, outline=_rgb(gold), width=3)
            d.ellipse((cx - step * 0.13, cy - step * 0.13,
                       cx + step * 0.13, cy + step * 0.13), outline=_rgb(light), width=2)
            for ang in (0, 90, 180, 270):
                a = math.radians(ang)
                px, py = cx + math.cos(a) * step * 0.19, cy + math.sin(a) * step * 0.19
                d.ellipse((px - step * 0.055, py - step * 0.055,
                           px + step * 0.055, py + step * 0.055), fill=_rgb(gold))
            _star(d, cx, cy, step * 0.055, light, points=4, rot=45)
    for x in (w * 0.05, w * 0.95):
        d.line([(x, 0), (x, h)], fill=_rgb(gold), width=max(4, w // 160))
    return img


def art_arctic_camo(img, rnd):
    w, h = img.size
    img.paste(_dgrad(w, h, '#E8F2F7', '#B5D3E3', '#699BB8'))
    d = ImageDraw.Draw(img)
    rng = random.Random(29)
    palette = ['#F8FBFD', '#C9E1EC', '#8FB8CE', '#4F7F9C', '#2E536E', '#DDEBF2']
    for _ in range(110):
        cx, cy = rng.randint(-40, w + 40), rng.randint(-40, h + 40)
        rx, ry = rng.randint(w // 24, w // 8), rng.randint(h // 28, h // 10)
        pts = []
        for k in range(5):
            a = k * math.tau / 5 + rng.random() * 0.5
            rr = 0.65 + rng.random() * 0.6
            pts.append((cx + math.cos(a) * rx * rr, cy + math.sin(a) * ry * rr))
        d.polygon(pts, fill=_rgb(rng.choice(palette)))
    for _ in range(34):
        x, y = rng.randint(0, w), rng.randint(0, h)
        le = rng.randint(w // 28, w // 10)
        d.line([(x, y), (x + le, y - le * 0.45)], fill=_rgb('#FFFFFF'), width=2)
    return img


CUSTOM_THEMES = [
    ('urban-camo', 'Urban Stealth Camo', ['custom', 'camo', 'stealth', 'urban'], art_urban_camo),
    ('gulf-racing', 'Gulf Racing Heritage', ['custom', 'racing', 'stripes', 'blue'], art_gulf_racing),
    ('topographic', 'Topographic Flow', ['custom', 'topo', 'lines', 'outdoor'], art_topographic),
    ('hex-forge', 'Hex Forge', ['custom', 'hex', 'geometric', 'gold'], art_hex_forge),
    ('liquid-surge', 'Liquid Surge', ['custom', 'wave', 'blue', 'flow'], art_liquid_surge),
    ('retro-sunset', 'Retro Sunset Grid', ['custom', 'retro', 'sunset', 'neon'], art_retro_sunset),
    ('emerald-canopy', 'Emerald Canopy', ['custom', 'botanical', 'green', 'leaf'], art_emerald_canopy),
    ('marble-ink', 'Marble Ink', ['custom', 'marble', 'gold', 'luxury'], art_marble_ink),
    ('rally-checker', 'Rally Checker', ['custom', 'racing', 'checker', 'red'], art_rally_checker),
    ('nebula-dust', 'Nebula Dust', ['custom', 'space', 'purple', 'stars'], art_nebula_dust),
    ('prism-shards', 'Prism Shards', ['custom', 'prism', 'geometric', 'gradient'], art_prism_shards),
    ('koi-current', 'Koi Current', ['custom', 'waves', 'blue', 'orange'], art_koi_current),
    ('brutal-blocks', 'Brutalist Blocks', ['custom', 'blocks', 'urban', 'yellow'], art_brutalist),
    ('solar-flare', 'Solar Flare', ['custom', 'sun', 'orange', 'radial'], art_solar_flare),
    ('velvet-damask', 'Velvet Damask', ['custom', 'damask', 'green', 'gold'], art_velvet_damask),
    ('arctic-camo', 'Arctic Camo', ['custom', 'camo', 'arctic', 'ice'], art_arctic_camo),
]


def original_themes():
    return {
        theme_id: ('custom', title, tags, artist)
        for theme_id, title, tags, artist in CUSTOM_THEMES
    }
