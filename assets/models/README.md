# Official Tesla-app models

The GLB files in this folder and in `web/models/` are exported from the
official Tesla Android app with
[`tesla-model-extractor`](https://github.com/koenhendriks/tesla-model-extractor)
(`unreal` / GLB export), then prepared for this wrapper:

1. Meshopt/quantized geometry is decompressed with glTF Transform so
   `tool/bake_wrap_uvs.py` can read plain accessors.
2. `tool/bake_wrap_uvs.py` preserves the `TEXCOORD_1` Paint Shop panel atlas
   on the materials marked `extras.godot.kind == "car_paint"`; only painted
   primitives that lack `TEXCOORD_1` get a projection fallback.
3. `tool/compress_models.sh` Draco/WebP-compresses the baked models into
   `web/models/` for the browser viewer.

Source GLBs used for this refresh (Tesla Android 4.61.0-4607 exports mirrored
by `HelloClyde/tesla-media-center` at commit
`9d7cb51cf5ddf3e02fa8d6e1c129168d11af4aae`):

| File | Vehicle use in this app |
| --- | --- |
| `tesla-model-3-2017-2023.glb` | Model 3 (legacy) |
| `tesla-model-3-2024-plus.glb` | Model 3 (2024+) Standard / Performance |
| `tesla-model-y-2020-2024.glb` | Model Y (2020-2024) |
| `tesla-model-y-2025-plus.glb` | Model Y (2025+) Premium / Performance |
| `tesla-model-y-2025-standard.glb` | Model Y (2025+) Standard |
| `tesla-model-y-long.glb` | Model Y L |
| `tesla-model-s-2021-plus.glb` | Model S (2021+) / Plaid |
| `tesla-model-x-2021-plus.glb` | Model X (2021+) |
| `tesla-cybertruck.glb` | Cybertruck |

These meshes, textures and animations remain Tesla-owned material. Keep their
use inside this project; do not redistribute them as a standalone model pack.
