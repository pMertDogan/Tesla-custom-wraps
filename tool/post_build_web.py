#!/usr/bin/env python3
"""Post-processes the built web bundle before it is uploaded.

Three jobs:

1. **Content-addressed font names.** The nginx vhost sends
   `X-Content-Type-Options: nosniff`. A CDN that cached the fonts back when
   nginx had no `.otf`/`.ttf` MIME mapping keeps serving them as
   `application/octet-stream`, and the browser then refuses to load them —
   every Material icon in the app disappears. Renaming each font to
   `<name>.<hash>.<ext>` in `assets/FontManifest.json` gives the bundle a URL
   no cache has seen, so the fixed Content-Type takes effect immediately and
   any future font change is cache-busted too.
2. **Content-addressed entry points.** Cloudflare and browsers cache `.js`
   for hours with the same URL, so a fresh deploy could keep running the
   previous build for a while (and a cached `flutter_bootstrap.js` keeps
   pointing at the old `main.dart.js`). `index.html` is served `no-cache`, so
   it gets `flutter_bootstrap.js?v=<hash>` and the bootstrap gets
   `"mainJsPath":"main.dart.js?v=<hash>"`. A deploy is live on the next load.
3. **Fails loudly when the source font is missing.** A silent skip here would
   ship an icon-less bundle again.

Run after `flutter build web --release --base-href /`.
"""
import hashlib
import json
import pathlib
import shutil
import sys


def _hash8(data):
    return hashlib.sha256(data).hexdigest()[:8]


def version_entry_points(root):
    index_path = root / 'index.html'
    bootstrap_path = root / 'flutter_bootstrap.js'
    if not index_path.exists() or not bootstrap_path.exists():
        raise SystemExit('index.html or flutter_bootstrap.js is missing from the bundle')

    bootstrap = bootstrap_path.read_text()
    main_js = root / 'main.dart.js'
    if main_js.exists():
        main_version = _hash8(main_js.read_bytes())
        stale = '"mainJsPath":"main.dart.js"'
        if stale in bootstrap:
            bootstrap = bootstrap.replace(
                stale, f'"mainJsPath":"main.dart.js?v={main_version}"'
            )
    bootstrap_path.write_text(bootstrap)

    bootstrap_version = _hash8(bootstrap_path.read_bytes())
    index = index_path.read_text()
    index = index.replace(
        'src="flutter_bootstrap.js"', f'src="flutter_bootstrap.js?v={bootstrap_version}"'
    )
    index_path.write_text(index)
    print(
        'post_build_web: entry points versioned '
        f'(main.dart.js?v={main_version}, flutter_bootstrap.js?v={bootstrap_version})'
    )


def main(bundle):
    root = pathlib.Path(bundle)
    manifest_path = root / 'assets' / 'FontManifest.json'
    if not manifest_path.exists():
        raise SystemExit(f'{manifest_path} not found — build the web bundle first')

    manifest = json.loads(manifest_path.read_text())
    changed = False
    for family in manifest:
        for font in family.get('fonts', []):
            asset = font.get('asset')
            if not asset:
                continue
            source = root / 'assets' / asset
            if not source.exists():
                raise SystemExit(f'{source} is missing from the bundle')
            digest = _hash8(source.read_bytes())
            stem, extension = asset.rsplit('.', 1)
            target_rel = f'{stem}.{digest}.{extension}'
            target = root / 'assets' / target_rel
            if not target.exists():
                shutil.copyfile(source, target)
            if target_rel != asset:
                font['asset'] = target_rel
                changed = True

    if changed:
        manifest_path.write_text(json.dumps(manifest))
        print('post_build_web: gave font assets content-addressed names')
    else:
        print('post_build_web: font assets already content-addressed')

    version_entry_points(root)


if __name__ == '__main__':
    main(sys.argv[1] if len(sys.argv) > 1 else 'build/web')
