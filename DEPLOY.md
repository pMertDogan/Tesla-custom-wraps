# Tesla Wrap Studio — production deploy

Live: https://wraps.763p.me

## Shape

Flutter web bundle (`--base-href /`) served by nginx on this host from
`/var/www/tesla-wraps`, behind Cloudflare (proxied A `wraps -> 150.230.50.210`,
zone SSL mode `full`).

- nginx vhost: `/etc/nginx/sites-available/wraps.763p.me` (443, self-signed
  origin cert `gastown` — Cloudflare terminates TLS at the edge)
- DNS: Cloudflare zone `763p.me`, A record `wraps` (proxied)

## Deploy

```bash
export PATH=/opt/flutter-3.50.3-arm64/bin:$PATH
cd /root/repos/Tesla-custom-wraps
flutter test
flutter build web --release --base-href "/"
stamp=$(date +%Y%m%d%H%M%S)
cp -a /var/www/tesla-wraps /var/www/tesla-wraps.bak-$stamp
rsync -a --delete build/web/ /var/www/tesla-wraps/
chmod -R a+rX /var/www/tesla-wraps
curl -sk https://wraps.763p.me/healthz
```

## Model pipeline

Official Tesla-app GLBs live in `assets/models/` (see `assets/models/README.md`).
Compressed viewer copies in `web/models/v2/` are rebuilt with
`tool/compress_models.sh`. Refreshing from a new app bundle needs the
extractor + Meshopt decompression first — see that script's header.

## Rollback

Restore the timestamped `/var/www/tesla-wraps.bak-<stamp>` directory over
`/var/www/tesla-wraps`.

## Known limits

- 3D preview chord/guide: wrap coordinates are a triplanar projection baked
  into `TEXCOORD_1`, not Tesla's panel atlas. The exported PNG is exact.
- GitHub push from this host's token lacks `contents:write` (403); deploys
  are built and shipped from this host. CI runs on GitHub when pushed.
