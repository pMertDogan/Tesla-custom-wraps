#!/usr/bin/env python3
"""Strips the app showroom props from the viewer GLBs.

The official Tesla app models ship with presentation-only geometry: a ground
shadow plane, headlight/taillight projection planes, light beams and shader
"defrost" planes. They are invisible or animated inside the car's UI, but in a
plain glTF viewer they render as giant flat quads that blow up the model's
bounding box (the 3D preview auto-frames the car to a 17 m box instead of a
5.7 m one) and paint hard light wedges over the stage.

This removes those nodes from the scene graph. The meshes and buffers stay in
the file, but nothing references them, so they are neither drawn nor measured.
It only edits the JSON chunk, so it is fast and lossless for everything else.

    python3 tool/strip_stage.py web/models/v4/*.glb
"""
import json
import struct
import sys

STAGE_MATERIALS = {
    'ground_plane',
    'groundplane',
    'beam',
    'headlights_projection',
    'headlightprojection',
    'taillights_projection',
    'taillightprojection',
    'stoplights_projection',
    'brakelightprojection',
}


def is_stage(nodes, meshes, materials, index):
    node = nodes[index]
    name = node.get('name') or ''
    if name.lower().startswith('defrost'):
        return True
    mesh_index = node.get('mesh')
    if mesh_index is None:
        return False
    for primitive in meshes[mesh_index].get('primitives', []):
        material_index = primitive.get('material')
        if material_index is None:
            continue
        material_name = (materials[material_index].get('name') or '').lower()
        if material_name in STAGE_MATERIALS:
            return True
    return False


def strip(path):
    data = open(path, 'rb').read()
    magic, version, _ = struct.unpack_from('<III', data, 0)
    if magic != 0x46546C67 or version != 2:
        raise SystemExit(f'{path}: not a GLB 2 file')

    chunks = []
    offset = 12
    while offset + 8 <= len(data):
        length, kind = struct.unpack_from('<II', data, offset)
        chunks.append((kind, data[offset + 8:offset + 8 + length]))
        offset += 8 + length + ((4 - length % 4) % 4)

    json_index = next(i for i, (kind, _) in enumerate(chunks) if kind == 0x4E4F534A)
    doc = json.loads(chunks[json_index][1].decode('utf-8').rstrip('\x00 '))
    nodes = doc.get('nodes', [])
    meshes = doc.get('meshes', [])
    materials = doc.get('materials', [])

    removed = 0

    def prune_children(node):
        nonlocal removed
        kept = []
        for child in node.get('children', []):
            if is_stage(nodes, meshes, materials, child):
                removed += 1
            else:
                prune_children(nodes[child])
                kept.append(child)
        if 'children' in node:
            node['children'] = kept

    for scene in doc.get('scenes', []):
        kept_roots = []
        for root in scene.get('nodes', []):
            if is_stage(nodes, meshes, materials, root):
                removed += 1
            else:
                prune_children(nodes[root])
                kept_roots.append(root)
        scene['nodes'] = kept_roots

    if not removed:
        return 0

    encoded = json.dumps(doc, separators=(',', ':')).encode('utf-8')
    encoded += b' ' * ((4 - len(encoded) % 4) % 4)
    chunks[json_index] = (0x4E4F534A, encoded)

    out = bytearray(struct.pack('<III', 0x46546C67, 2, 0))
    for kind, payload in chunks:
        pad = b' ' if kind == 0x4E4F534A else b'\x00'
        payload = payload + pad * ((4 - len(payload) % 4) % 4)
        out += struct.pack('<II', len(payload), kind) + payload
    struct.pack_into('<I', out, 8, len(out))
    open(path, 'wb').write(out)
    return removed


def main(argv):
    for path in argv[1:]:
        count = strip(path)
        print(f'{path}: removed {count} stage node(s)')


if __name__ == '__main__':
    main(sys.argv)
