# Tesla Wrap Studio — production deploy

Live: https://wraps.763p.me

## Shape

Flutter web bundle (`--base-href /`) served by nginx on this host from
`/var/www/tesla-wraps`, behind Cloudflare (proxied A `wraps -> 150.230.50.210`,
zone SSL mode `full`).

- nginx vhost: `/etc/nginx/sites-available/wraps.763p.me` (443, self-signed
  origin cert `gastown` — Cloudflare terminates TLS at the edge)
- DNS: Cloudflare zone `763p.me`, A record `wraps` (proxied)
- The 3D viewer serves `models/v4/*.glb` with a one-year `immutable` cache
  header. After changing models, bump the directory (`models/v4/`) or purge
  the Cloudflare/browser cache.
- The vhost sends `X-Content-Type-Options: nosniff`, so every font extension
  must have a real MIME type. The vhost's `types` block maps `otf`, `ttf`,
  `woff` and `woff2`; `/etc/nginx/mime.types` was missing `otf`/`ttf` and the
  browser silently dropped every Material icon. The stock Debian mime.types
  also lacks them — check this first when icons vanish.

## Deploy

```bash
export PATH=/opt/flutter-3.50.4-arm64/bin:$PATH
cd /root/repos/Tesla-custom-wraps
flutter test
# --no-web-resources-cdn keeps CanvasKit in the bundle (/canvaskit/) instead of
# www.gstatic.com/flutter-canvaskit, which can be slow or blocked and leaves the
# app stuck on the splash with no console error.
flutter build web --release --base-href "/" --no-web-resources-cdn
# Cache-safe font names + FontManifest rewrite (needs the fixed font MIME type).
python3 tool/post_build_web.py build/web
stamp=$(date +%Y%m%d%H%M%S)
cp -a /var/www/tesla-wraps /var/www/tesla-wraps.bak-$stamp
rsync -a --delete build/web/ /var/www/tesla-wraps/
chmod -R a+rX /var/www/tesla-wraps
curl -sk https://wraps.763p.me/healthz
```

`post_build_web.py` renames the icon fonts to content-addressed file names in
`assets/FontManifest.json`. A CDN that cached a font with the old
`application/octet-stream` response keeps refusing it for hours; the new URL
makes the corrected `font/otf`/`font/ttf` Content-Type take effect at once.
It also versions the entry points (`flutter_bootstrap.js?v=<hash>` in
`index.html`, `main.dart.js?v=<hash>` inside the bootstrap) because Cloudflare
and browsers cache `.js` for four hours under the same URL; with these query
strings a deploy is live on the next page load.

## Community gallery service

The gallery page calls `/api/...` on the same origin. nginx proxies it to
`tesla-galleryd` on loopback; the static bundle keeps working without the
service (the COMMUNITY section just stays empty).

```bash
# build + install the Go binary (stdlib only, about 6 MB)
cd /root/repos/Tesla-custom-wraps/server/galleryd
go build -trimpath -ldflags="-s -w" -o /usr/local/bin/tesla-galleryd .
mkdir -p /var/lib/tesla-wraps/gallery/designs /var/lib/tesla-wraps/gallery/images
chown -R www-data:www-data /var/lib/tesla-wraps

# systemd unit: listen on 127.0.0.1:8791, store designs under /var/lib/tesla-wraps/gallery
# (see /etc/systemd/system/tesla-galleryd.service on this host)
systemctl daemon-reload && systemctl enable --now tesla-galleryd

# nginx vhost (443 server block)
#   location /api/ {
#       proxy_pass http://127.0.0.1:8791;
#       proxy_set_header Host $host;
#       proxy_set_header X-Real-IP $remote_addr;
#       proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
#       client_max_body_size 6m;
#   }
nginx -t && systemctl reload nginx
curl -sk https://wraps.763p.me/api/health   # -> ok
```

API: `GET /api/designs`, `GET /api/designs/{id}`, `GET /api/designs/{id}.png`,
`POST /api/designs` (`{title, author, vehicleId, tags, prompt, width, height,
image}` with base64 PNG). Uploads are size checked, PNG-checked and rate
limited to 10/hour/IP. Stored PNGs are served `immutable` for a year.

## Model pipeline

Official Tesla-app GLBs live in `assets/models/` (see `assets/models/README.md`).
Compressed viewer copies in `web/models/v4/` are rebuilt with
`tool/compress_models.sh` (bake UVs → Draco/WebP → fix defrost planes →
`tool/strip_stage.py` removes ground/light-beam/projection props).
Refreshing from a new app bundle needs the extractor + Meshopt decompression
first — see that script's header.

## Rollback

Restore the timestamped `/var/www/tesla-wraps.bak-<stamp>` directory over
`/var/www/tesla-wraps`.

## Known limits

- The exported PNG uses Tesla's panel mask, and the 3D body samples the same
  `TEXCOORD_1` panel atlas shipped on the official GLBs, so 2D strokes stay on
  the same panel in 3D. Painted sub-parts without `TEXCOORD_1` receive the
  triplanar fallback from `tool/bake_wrap_uvs.py` and are less exact.
- GitHub push from this host's token lacks `contents:write` (403); deploys
  are built and shipped from this host. CI runs on GitHub when pushed.
