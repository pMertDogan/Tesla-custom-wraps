#!/usr/bin/env python3
"""Renders 3D preview thumbnails for ready-made wrap atlases.

The gallery used to show the raw UV atlas of a theme, which is unreadable as a
flat print sheet. This tool renders the vehicle once into a deferred map (paint
UV, shading, non-paint colours) and then composites every theme/example atlas
through the same map into a small studio-lit car image (`.webp` next to the
source `.png`, e.g. `theme/galatasaray-3d.webp`).

    python3 tool/render_theme_previews.py                # all vehicles
    python3 tool/render_theme_previews.py --vehicles model3-2024-base
    python3 tool/render_theme_previews.py --limit 5 --force

Requires numpy and Pillow (the theme generator already uses both).
"""

from __future__ import annotations

import argparse
import json
import math
import os
import struct
import sys
import time

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODEL_DIR = os.path.join(ROOT, 'assets', 'models')

VEHICLE_GLBS = {
    'cybertruck': 'tesla-cybertruck.glb',
    'model3': 'tesla-model-3-2017-2023.glb',
    'model3-2024-base': 'tesla-model-3-2024-plus.glb',
    'model3-2024-performance': 'tesla-model-3-2024-plus.glb',
    'models-2021': 'tesla-model-s-2021-plus.glb',
    'models-2025-plaid': 'tesla-model-s-2021-plus.glb',
    'modelx-2021': 'tesla-model-x-2021-plus.glb',
    'modely': 'tesla-model-y-2020-2024.glb',
    'modely-2025-base': 'tesla-model-y-2025-standard.glb',
    'modely-2025-performance': 'tesla-model-y-2025-plus.glb',
    'modely-2025-premium': 'tesla-model-y-2025-plus.glb',
    'modely-l': 'tesla-model-y-long.glb',
}

# Materials that are interior, additive overlays or stage props: they only add
# noise (and triangles) to an exterior studio thumbnail.
SKIP_PATTERNS = (
    'ground', 'projection', 'beam', 'illumination', 'defrost', 'plate',
    'interior', 'fabric', 'leather', 'suede', 'carpet', 'seat', 'wood',
    'dashboard', 'console', 'screen', 'steering', 'wishbone', 'brake',
    'textile', 'pedal', 'seatbelt', 'cable', 'harness', 'grille',
)

# Render at 2x the output size so the 5% margin/edges are anti-aliased when
# downsampled to the final thumbnail.
RENDER_W, RENDER_H = 960, 600
OUT_W, OUT_H = 480, 300

# Camera: front three-quarter view (vehicles point along +X, width is Z).
EYE_DIR = np.array([0.98, 0.62, 1.0], dtype=np.float64)
EYE_DIR /= np.linalg.norm(EYE_DIR)
LOOK = -EYE_DIR
UP = np.array([0.0, 1.0, 0.0])
RIGHT = np.cross(LOOK, UP)
RIGHT /= np.linalg.norm(RIGHT)
TRUE_UP = np.cross(RIGHT, LOOK)
LIGHT = np.array([0.28, 0.82, 0.50], dtype=np.float64)
LIGHT /= np.linalg.norm(LIGHT)
HALF = LIGHT + EYE_DIR
HALF /= np.linalg.norm(HALF)


def read_glb(path):
    data = open(path, 'rb').read()
    magic, version, _ = struct.unpack_from('<III', data, 0)
    if magic != 0x46546C67 or version != 2:
        raise SystemExit(f'{path} is not a GLB 2.0 file')
    offset = 12
    doc = None
    blob = b''
    while offset + 8 <= len(data):
        length, kind = struct.unpack_from('<II', data, offset)
        chunk = data[offset + 8:offset + 8 + length]
        if kind == 0x4E4F534A:
            doc = json.loads(chunk.decode('utf-8').rstrip('\x00 '))
        elif kind == 0x004E4942:
            blob = chunk
        offset += 8 + length + ((4 - length % 4) % 4)
    return doc, blob


_DTYPES = {5120: np.int8, 5121: np.uint8, 5122: np.int16,
           5123: np.uint16, 5125: np.uint32, 5126: np.float32}
_WIDTH = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}
_NORM = {5120: 127.0, 5121: 255.0, 5122: 32767.0,
         5123: 65535.0, 5125: 4294967295.0}


def read_accessor(doc, blob, index):
    acc = doc['accessors'][index]
    dtype = np.dtype(_DTYPES[acc['componentType']]).newbyteorder('<')
    width = _WIDTH[acc['type']]
    count = acc['count']
    if 'bufferView' not in acc:
        return np.zeros((count, width), dtype=np.float64)
    view = doc['bufferViews'][acc['bufferView']]
    item = dtype.itemsize * width
    start = view.get('byteOffset', 0) + acc.get('byteOffset', 0)
    stride = view.get('byteStride') or item
    if stride == item:
        values = np.frombuffer(blob, dtype=dtype, count=count * width,
                               offset=start).reshape(count, width).astype(np.float64)
    else:
        rows = np.ndarray(shape=(count, item), dtype=np.uint8, buffer=blob,
                          offset=start, strides=(stride, 1))
        values = rows.copy().view(dtype).reshape(count, width).astype(np.float64)
    if acc.get('normalized'):
        values /= _NORM[acc['componentType']]
    return values


def quat_matrix(q):
    x, y, z, w = q
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w), 0],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w), 0],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y), 0],
        [0, 0, 0, 1],
    ], dtype=np.float64)


def node_matrix(node):
    if 'matrix' in node:
        return np.array(node['matrix'], dtype=np.float64).reshape(4, 4).T
    m = np.eye(4)
    if 'scale' in node:
        m = np.diag(list(node['scale']) + [1.0]) @ m
    if 'rotation' in node:
        m = quat_matrix(node['rotation']) @ m
    if 'translation' in node:
        m[:3, 3] = node['translation']
    return m


def sRGB(v):
    v = max(0.0, min(1.0, v))
    return v ** (1.0 / 2.2)


def material_style(name, material):
    """Returns (kind, rgb) where kind is 'paint', 'flat' or None to skip."""
    lower = (name or '').lower()
    if any(p in lower for p in ('ground', 'projection', 'beam', 'illumination',
                                'defrost', 'plate', 'fade')):
        return None, None
    if 'glass' in lower or 'mirror' in lower:
        return 'flat', (0.11, 0.145, 0.20)
    if any(p in lower for p in SKIP_PATTERNS):
        return None, None

    extras = material.get('extras') or {}
    godot = extras.get('godot') or {}
    if godot.get('kind') == 'car_paint':
        return 'paint', None
    if 'paint' in lower and 'paintrough' not in lower and 'paint_rough' not in lower:
        # A paint-named material without the official marker still receives
        # the wrap in generic models; keep it textured as well.
        return 'paint', None

    if ('tire' in lower or 'tyre' in lower or lower in ('conti', 'pirelli')):
        return 'flat', (0.105, 0.11, 0.12)
    if ('wheel' in lower or 'rim' in lower or 'machina' in lower
            or 'wishbone' in lower or 'gemini' in lower or 'arachnid' in lower
            or 'cyberstream' in lower or 'costdown' in lower):
        return 'flat', (0.48, 0.50, 0.54)
    if 'light' in lower or 'lamp' in lower or 'led' in lower:
        return 'flat', (0.88, 0.88, 0.86)
    if ('chrome' in lower or 'silver' in lower or 'alumin' in lower
            or 'metal' in lower or 'stainless' in lower or 'badging' in lower):
        return 'flat', (0.68, 0.70, 0.73)
    if 'rubber' in lower:
        return 'flat', (0.050, 0.052, 0.058)
    if ('plastic' in lower or 'black' in lower or 'exterior' in lower
            or 'trim' in lower or 'decor' in lower or 'rubber' in lower):
        return 'flat', (0.125, 0.135, 0.155)

    pbr = material.get('pbrMetallicRoughness') or {}
    factor = pbr.get('baseColorFactor')
    if factor:
        rgb = tuple(sRGB(float(c)) for c in factor[:3])
        # Avoid washed-out white for interior clutter leaking through.
        return 'flat', tuple(min(0.55, c) for c in rgb)
    return 'flat', (0.20, 0.21, 0.23)


def build_primitives(doc, blob):
    """Yields exterior primitives with world-space positions/normals/uvs."""
    materials = doc.get('materials', [])
    meshes = doc.get('meshes', [])
    nodes = doc.get('nodes', [])

    single_uv1 = {}
    for mesh in meshes:
        for prim in mesh['primitives']:
            mat = prim.get('material')
            if mat is None:
                continue
            flag = prim['attributes'].get('TEXCOORD_1') is not None
            single_uv1[mat] = single_uv1.get(mat, True) and flag

    out = []
    scene_nodes = doc.get('scenes', [{}])[doc.get('scene', 0)].get('nodes', [])

    def walk(node_index, parent):
        node = nodes[node_index]
        world = parent @ node_matrix(node)
        if 'mesh' in node:
            mesh = meshes[node['mesh']]
            for prim in mesh['primitives']:
                mat_index = prim.get('material')
                if mat_index is None:
                    continue
                material = materials[mat_index]
                name = material.get('name') or f'mat_{mat_index}'
                kind, rgb = material_style(name, material)
                if kind is None:
                    continue
                attrs = prim['attributes']
                pos = read_accessor(doc, blob, attrs['POSITION'])
                pos_h = np.concatenate([pos, np.ones((len(pos), 1))], axis=1)
                world_pos = (pos_h @ world.T)[:, :3]
                if 'NORMAL' in attrs:
                    nrm = read_accessor(doc, blob, attrs['NORMAL'])
                    nmat = np.linalg.inv(world[:3, :3]).T
                    world_nrm = nrm @ nmat.T
                    lens = np.linalg.norm(world_nrm, axis=1, keepdims=True)
                    world_nrm = world_nrm / np.maximum(lens, 1e-9)
                else:
                    world_nrm = None
                uv = None
                if kind == 'paint':
                    attr = 'TEXCOORD_1' if attrs.get('TEXCOORD_1') is not None else 'TEXCOORD_0'
                    if attrs.get(attr) is not None:
                        uv = read_accessor(doc, blob, attrs[attr])
                if 'indices' in prim:
                    idx = read_accessor(doc, blob, prim['indices']).astype(np.int64).reshape(-1)
                else:
                    idx = np.arange(len(pos), dtype=np.int64)
                out.append({
                    'positions': world_pos,
                    'normals': world_nrm,
                    'uvs': uv,
                    'indices': idx,
                    'kind': kind,
                    'rgb': rgb,
                    'name': name,
                })
        for child in node.get('children', []):
            walk(child, world)

    for root_index in scene_nodes:
        walk(root_index, np.eye(4))
    return out


def rasterize(prims):
    """Rasterises the deferred map at RENDER_W x RENDER_H."""
    all_pos = np.vstack([p['positions'] for p in prims])
    proj_x = all_pos @ RIGHT
    proj_y = all_pos @ TRUE_UP
    min_x, max_x = float(proj_x.min()), float(proj_x.max())
    min_y, max_y = float(proj_y.min()), float(proj_y.max())
    span_x = max(max_x - min_x, 1e-6)
    span_y = max(max_y - min_y, 1e-6)
    scale = min((RENDER_W * 0.88) / span_x, (RENDER_H * 0.84) / span_y)
    mid_x = (min_x + max_x) / 2
    mid_y = (min_y + max_y) / 2
    cx = RENDER_W / 2
    cy = RENDER_H * 0.51

    width, height = RENDER_W, RENDER_H
    zbuf = np.full((height, width), -1e18, dtype=np.float64)
    paint = np.zeros((height, width), dtype=bool)
    uv_map = np.zeros((height, width, 2), dtype=np.float32)
    shade = np.zeros((height, width), dtype=np.float32)
    spec = np.zeros((height, width), dtype=np.float32)
    rim = np.zeros((height, width), dtype=np.float32)
    color = np.zeros((height, width, 3), dtype=np.float32)
    coverage = np.zeros((height, width), dtype=bool)

    light_dir = LIGHT
    half_dir = HALF

    for prim in prims:
        pos = prim['positions']
        idx = prim['indices'].reshape(-1, 3)
        if len(idx) == 0:
            continue
        sx = cx - (pos @ RIGHT - mid_x) * scale
        sy = cy - (pos @ TRUE_UP - mid_y) * scale
        depth = pos @ EYE_DIR
        nrm = prim['normals']
        uv = prim['uvs']
        is_paint = prim['kind'] == 'paint'
        rgb = prim['rgb']

        for tri in idx:
            x = sx[tri]
            y = sy[tri]
            z = depth[tri]
            tmin_x = max(int(math.floor(float(x.min()))), 0)
            tmax_x = min(int(math.ceil(float(x.max()))) + 1, width)
            tmin_y = max(int(math.floor(float(y.min()))), 0)
            tmax_y = min(int(math.ceil(float(y.max()))) + 1, height)
            if tmin_x >= tmax_x or tmin_y >= tmax_y:
                continue
            area = (x[1] - x[0]) * (y[2] - y[0]) - (x[2] - x[0]) * (y[1] - y[0])
            if abs(area) < 1e-7:
                continue

            grid_y, grid_x = np.mgrid[tmin_y:tmax_y, tmin_x:tmax_x]
            px = grid_x + 0.5
            py = grid_y + 0.5
            w0 = ((x[1] - px) * (y[2] - py) - (x[2] - px) * (y[1] - py)) / area
            w1 = ((x[2] - px) * (y[0] - py) - (x[0] - px) * (y[2] - py)) / area
            w2 = 1.0 - w0 - w1
            inside = (w0 >= -1e-5) & (w1 >= -1e-5) & (w2 >= -1e-5)
            if not inside.any():
                continue
            tri_depth = w0 * z[0] + w1 * z[1] + w2 * z[2]
            sub_z = zbuf[tmin_y:tmax_y, tmin_x:tmax_x]
            visible = inside & (tri_depth > sub_z)
            if not visible.any():
                continue

            if nrm is not None:
                n = (w0[..., None] * nrm[tri[0]] + w1[..., None] * nrm[tri[1]]
                     + w2[..., None] * nrm[tri[2]])
                nlen = np.linalg.norm(n, axis=-1, keepdims=True)
                n = n / np.maximum(nlen, 1e-9)
                # Two-sided shading for mirrored/negative-scale nodes and inner shells.
                facing = np.sign((n @ EYE_DIR) + 1e-9)
                facing = np.where(facing == 0, 1.0, facing)[..., None]
                n = n * facing
                lambert = np.clip(n @ light_dir, 0.0, 1.0)
                specular = np.power(np.clip(n @ half_dir, 0.0, 1.0), 28.0)
                sh = (0.58 + 0.42 * lambert).astype(np.float32)
                sp = (0.26 * specular).astype(np.float32)
                ndotv = np.abs(np.sum(n * EYE_DIR, axis=-1))
                rl = np.power(np.clip(1.0 - ndotv, 0.0, 1.0), 2.4).astype(np.float32)
            else:
                sh = np.full_like(w0, 0.72, dtype=np.float32)
                sp = np.zeros_like(w0, dtype=np.float32)
                rl = np.zeros_like(w0, dtype=np.float32)

            if is_paint and uv is not None:
                u = w0 * uv[tri[0], 0] + w1 * uv[tri[1], 0] + w2 * uv[tri[2], 0]
                v = w0 * uv[tri[0], 1] + w1 * uv[tri[1], 1] + w2 * uv[tri[2], 1]
                uv_map[tmin_y:tmax_y, tmin_x:tmax_x][visible, 0] = u[visible]
                uv_map[tmin_y:tmax_y, tmin_x:tmax_x][visible, 1] = v[visible]
                paint[tmin_y:tmax_y, tmin_x:tmax_x] |= visible
            elif not is_paint:
                color[tmin_y:tmax_y, tmin_x:tmax_x][visible] = np.array(rgb, dtype=np.float32)

            shade[tmin_y:tmax_y, tmin_x:tmax_x][visible] = sh[visible]
            spec[tmin_y:tmax_y, tmin_x:tmax_x][visible] = sp[visible]
            rim[tmin_y:tmax_y, tmin_x:tmax_x][visible] = rl[visible]
            coverage[tmin_y:tmax_y, tmin_x:tmax_x] |= visible
            zbuf[tmin_y:tmax_y, tmin_x:tmax_x][visible] = tri_depth[visible]

    return {
        'coverage': coverage, 'paint': paint, 'uv': uv_map, 'shade': shade,
        'spec': spec, 'rim': rim, 'color': color, 'width': width, 'height': height,
        'scale': scale, 'mid_x': mid_x, 'mid_y': mid_y, 'cx': cx, 'cy': cy,
        'bottom_y': max_y,
    }


BG = (26, 32, 44)  # keep in sync with WrapTile's 3D stage colour


def make_background(map_data):
    """Flat studio backdrop with a soft glow and floor shadow."""
    base = np.array(BG, dtype=np.float32)
    bg = np.ones((RENDER_H, RENDER_W, 3), dtype=np.float32) * base
    yy, xx = np.mgrid[0:RENDER_H, 0:RENDER_W].astype(np.float32)
    gx = (xx - RENDER_W * 0.50) / (RENDER_W * 0.46)
    gy = (yy - RENDER_H * 0.42) / (RENDER_H * 0.42)
    glow = np.clip(1.0 - np.sqrt(gx * gx + gy * gy), 0.0, 1.0) ** 1.6
    bg += glow[..., None] * np.array([92, 114, 144], dtype=np.float32)
    img = Image.fromarray(np.clip(bg, 0, 255).astype(np.uint8))
    ys, xs = np.where(map_data['coverage'])
    if len(xs):
        car_left, car_right = float(xs.min()), float(xs.max())
        car_bottom = float(ys.max())
    else:
        car_left, car_right, car_bottom = 0.0, float(RENDER_W), RENDER_H * 0.8
    shadow = Image.new('RGBA', img.size, (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    width = (car_right - car_left) * 0.84
    cx = (car_left + car_right) / 2
    cy = car_bottom - RENDER_H * 0.018
    sd.ellipse((cx - width / 2, cy - RENDER_H * 0.070,
                cx + width / 2, cy + RENDER_H * 0.070), fill=(0, 0, 0, 205))
    shadow = shadow.filter(ImageFilter.GaussianBlur(18))
    img = Image.alpha_composite(img.convert('RGBA'), shadow).convert('RGB')
    return img


def _sample_bilinear(tex, uv):
    th, tw = tex.shape[:2]
    x = uv[:, 0] * (tw - 1)
    y = uv[:, 1] * (th - 1)
    x = np.clip(x, 0, tw - 1)
    y = np.clip(y, 0, th - 1)
    x0 = np.floor(x).astype(np.int32)
    y0 = np.floor(y).astype(np.int32)
    x1 = np.minimum(x0 + 1, tw - 1)
    y1 = np.minimum(y0 + 1, th - 1)
    dx = (x - x0)[:, None]
    dy = (y - y0)[:, None]
    tex_f = tex.astype(np.float32) / 255.0
    top = tex_f[y0, x0] * (1 - dx) + tex_f[y0, x1] * dx
    bottom = tex_f[y1, x0] * (1 - dx) + tex_f[y1, x1] * dx
    return top * (1 - dy) + bottom * dy


def sample_theme(map_data, texture_path):
    """Applies one wrap atlas to the precomputed vehicle map."""
    tex = np.asarray(Image.open(texture_path).convert('RGBA'))
    paint = map_data['paint']
    coarse = map_data['coverage'] & ~paint
    out = np.zeros((RENDER_H, RENDER_W, 3), dtype=np.float32)
    sh = map_data['shade'][..., None]
    sp = map_data['spec'][..., None]
    rim = map_data['rim']
    out[coarse] = (map_data['color'][coarse] * sh[coarse] + sp[coarse]
                   + rim[coarse][:, None] * np.array([0.10, 0.13, 0.18], dtype=np.float32))
    uv = map_data['uv'][paint]
    rgba = _sample_bilinear(tex, uv)
    samples = rgba[:, :3] * rgba[:, 3:4] + np.array([0.075, 0.08, 0.09], dtype=np.float32) * (1 - rgba[:, 3:4])
    out[paint] = (samples * sh[paint] + sp[paint]
                  + rim[paint][:, None] * np.array([0.30, 0.36, 0.46], dtype=np.float32))
    out = np.clip(out, 0.0, 1.0)
    return np.clip(out * 255.0, 0, 255).astype(np.uint8)


def compose(map_data, background, texture_path, out_path):
    rgb = sample_theme(map_data, texture_path)
    coverage = map_data['coverage']
    rgba = np.zeros((RENDER_H, RENDER_W, 4), dtype=np.uint8)
    rgba[..., :3] = rgb
    rgba[..., 3] = np.where(coverage, 255, 0).astype(np.uint8)
    car = Image.fromarray(rgba, 'RGBA')
    img = Image.alpha_composite(background.convert('RGBA'), car).convert('RGB')
    img = img.resize((OUT_W, OUT_H), Image.Resampling.LANCZOS)
    img.save(out_path, 'WEBP', quality=84, method=4)


def vehicle_previews(vehicle, limit=None, force=False):
    glb_path = os.path.join(MODEL_DIR, VEHICLE_GLBS[vehicle])
    if not os.path.exists(glb_path):
        print(f'Missing model {glb_path}', file=sys.stderr)
        return 0
    started = time.time()
    doc, blob = read_glb(glb_path)
    prims = build_primitives(doc, blob)
    tris = sum(len(p['indices']) // 3 for p in prims)
    print(f'{vehicle}: {len(prims)} primitives, {tris} triangles, rasterising...', flush=True)
    map_data = rasterize(prims)
    print(f'{vehicle}: map ready in {time.time() - started:.1f}s, coverage {map_data["coverage"].mean()*100:.1f}%', flush=True)
    background = make_background(map_data)

    jobs = []
    for sub in ('theme', 'example'):
        folder = os.path.join(ROOT, vehicle, sub)
        if not os.path.isdir(folder):
            continue
        for name in sorted(os.listdir(folder)):
            if not name.endswith('.png') or name.endswith('-3d.webp'):
                continue
            src = os.path.join(folder, name)
            dst = os.path.join(folder, name[:-4] + '-3d.webp')
            if force or not os.path.exists(dst):
                jobs.append((src, dst))
    if limit is not None:
        jobs = jobs[:limit]
    print(f'{vehicle}: {len(jobs)} previews to render', flush=True)
    done = 0
    for src, dst in jobs:
        compose(map_data, background, src, dst)
        done += 1
        if done % 40 == 0 or done == len(jobs):
            print(f'{vehicle}: {done}/{len(jobs)}', flush=True)
    return done


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument('--vehicles', nargs='*', default=None)
    parser.add_argument('--limit', type=int, default=None)
    parser.add_argument('--force', action='store_true')
    args = parser.parse_args(argv)

    vehicles = args.vehicles or list(VEHICLE_GLBS)
    total = 0
    for vehicle in vehicles:
        if vehicle not in VEHICLE_GLBS:
            print(f'Unknown vehicle: {vehicle}', file=sys.stderr)
            continue
        total += vehicle_previews(vehicle, limit=args.limit, force=args.force)
    print(f'Done: {total} previews')


if __name__ == '__main__':
    main()
