#!/usr/bin/env bash
# Rebuilds the compressed 3D models that the web build serves.
#
# The originals in assets/models/ are the decompressed official app models
# (71 MB). The viewer only needs the compressed copies in web/models/v3/ (19 MB):
# Draco for geometry, WebP for textures, a 0.5 simplify ratio and quantised
# attributes. The Draco and Meshopt decoders ship in web/vendor/draco/, so the
# page does not depend on a Google CDN at runtime.
#
# Before compressing, the wrap preview coordinates are baked in with
# tool/bake_wrap_uvs.py: the models carry their author's UV set, which has
# nothing to do with the wrap template, so the preview writes its own second
# UV set. The bake needs only the Python standard library.
#
# To refresh from a new Tesla app bundle, use the extractor first and
# decompress Meshopt before baking: bake_wrap_uvs.py reads plain buffers.
#
#   ./tool/compress_models.sh
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

command -v npx >/dev/null || { echo "npx is required (Node.js 18+)" >&2; exit 1; }
command -v python3 >/dev/null || { echo "python3 is required" >&2; exit 1; }

mkdir -p web/models/v3 build/models

echo "Baking wrap preview coordinates"
python3 tool/bake_wrap_uvs.py --source assets/models --target build/models

for source in build/models/*.glb; do
  target="web/models/v3/$(basename "$source")"
  echo "Compressing $source"
  # --prune-attributes false is what keeps TEXCOORD_1 alive: the optimiser
  # otherwise deletes any attribute no material references yet.
  npx --yes @gltf-transform/cli@4.1.1 optimize "$source" "$target" \
    --compress draco \
    --texture-compress webp \
    --texture-size 1024 \
    --simplify true \
    --simplify-ratio 0.5 \
    --simplify-error 0.001 \
    --palette false \
    --prune-attributes false
done

# --- Fix Tesla "defrost" shader planes -------------------------------------
# The app models carry Defrost_Front/Defrost_Rear nodes whose material is a
# Godot shader with a red baseColorFactor [0.847, 0.076, 0.044]. In the app a
# custom shader animates them (invisible normally); in a glTF viewer they
# render as solid red windshields. Hide those nodes and neutralise their
# materials so the glass shows. Idempotent: safe to re-run.
python3 - <<'PYEOF'
import glob, json, struct

def fix(path):
    d = open(path, 'rb').read()
    ln = struct.unpack('<I', d[12:16])[0]
    j = json.loads(d[20:20+ln])
    off = 20 + ln
    blen = struct.unpack('<I', d[off:off+4])[0]
    btyp = struct.unpack('<I', d[off+4:off+8])[0]
    binn = d[off+8:off+8+blen] if btyp == 0x004E4942 else b''
    mats = j.get('materials', [])
    bad = []
    for i, m in enumerate(mats):
        kind = ((m.get('extras') or {}).get('godot') or {}).get('kind')
        bcf = (m.get('pbrMetallicRoughness') or {}).get('baseColorFactor')
        is_def = 'defrost' in m.get('name', '').lower() or (
            kind == 'shader' and bcf and abs(bcf[0] - 0.84687) < 0.01)
        if is_def:
            bad.append(i)
            pbr = m.setdefault('pbrMetallicRoughness', {})
            pbr['baseColorFactor'] = [0.008, 0.01, 0.012, 0.85]
            pbr['metallicFactor'] = 0.0
            pbr['roughnessFactor'] = 0.12
            m['alphaMode'] = 'BLEND'
    bad_mesh = set()
    for mi, mesh in enumerate(j.get('meshes', [])):
        for pr in mesh.get('primitives', []):
            if pr.get('material') in bad:
                bad_mesh.add(mi)
    for n in j.get('nodes', []):
        if n.get('mesh') in bad_mesh:
            n.pop('mesh', None)
    jb = json.dumps(j, separators=(',', ':')).encode()
    jb += b' ' * ((4 - len(jb) % 4) % 4)
    bb = binn + b'\x00' * ((4 - len(binn) % 4) % 4)
    total = 12 + 8 + len(jb) + 8 + len(bb)
    out = struct.pack('<III', 0x46546C67, 2, total)
    out += struct.pack('<II', len(jb), 0x4E4F534A) + jb
    out += struct.pack('<II', len(bb), 0x004E4942) + bb
    open(path, 'wb').write(out)
    print(f'fixed {path}: {len(bad)} defrost material(s)')

for f in sorted(glob.glob('web/models/v3/*.glb')):
    fix(f)
PYEOF

# --- Drop showroom props (floor, light beams, projection planes) -----------
# They are presentation-only geometry from the app UI. In a plain glTF viewer
# they stretch the model's bounding box to ~17 m, so the 3D preview framed a
# tiny car in a sea of black and the light wedges washed over the stage.
python3 tool/strip_stage.py web/models/v3/*.glb
