# Tesla Wrap Studio

AI-powered Tesla custom wrap designer. Describe a wrap, generate it with a
text-to-image model, clip it to the real body panel layout and export a file
the car accepts.

Built on top of the official [`teslamotors/custom-wraps`](https://github.com/teslamotors/custom-wraps)
templates.

---

## What it does

1. **Pick a vehicle** — all 12 models Tesla publishes a wrap template for
   (Cybertruck, Model 3, Model S, Model X, Model Y and their trims).
2. **Describe the design — or don't** — a free text prompt plus a style preset
   (digital camo, gradient mesh, retro stripes, pixel art, …). Leave the box
   empty and the studio invents a concept for the selected style; **SURPRISE
   ME** picks a random style *and* concept and generates straight away.
3. **Generate** — the app sends the prompt *and* Tesla's UV template to the AI
   provider, so the artwork lands on the right panels.
4. **Clip to the panels** — the result is masked against the template so the
   body panels carry the artwork and the shut lines stay clean.
5. **Edit** — text, logo and freehand brush layers on top of the generated
   artwork, with undo/redo, visibility and opacity per layer. Text and logos
   are dragged straight onto position on the preview. In a fresh studio,
   tapping Draw, Text, Logo or Layers starts a blank canvas on demand instead
   of answering with a "start blank first" toast.
6. **Preview in 3D** — the vehicle model with the wrap on its body, rotatable
   and zoomable, with camera presets (3/4, front, side, rear), auto-rotate,
   reset, **SAVE IMAGE** for a shareable PNG and a **FULL** screen toggle that
   gives the stage the whole window. Two tabs only: the flat 2D print file and
   the 3D car. A third **LIVE** tab appears once a design exists: the 2D canvas
   and the 3D car side by side (stacked on phones), with every brush stroke,
   text move, undo and layer change painted onto the car within a frame or two
   — no reload, no camera reset.
7. **Gallery, tags and themes** — the gallery carries 2,950+ wraps: Tesla's own
   examples auto-tagged by style, 224 generated theme collections per vehicle
   (150 football themes including crest/emblem variants, 50 cities and 24
   originals such as Anatolian Kilim and Ottoman Tiles) and wraps published by
   the community. Cards show the wrap rendered on a 3D car with a small 2D
   proof-sheet inset. Filter by collection (FOOTBALL, CITIES, CUSTOM,
   COMMUNITY), by tag (Galatasaray, İstanbul, Camo, Racing, …), by vehicle and
   by free-text search.
8. **Publish and share** — PUBLISH in the studio app bar uploads the current
   wrap as a Tesla-ready PNG to the community gallery (`server/galleryd`, a
   small Go service behind nginx's `/api/`). Each published wrap gets a
   `/?share=<id>` link: the Share button on community cards opens the native
   share sheet (or copies the link), and opening the link loads the wrap
   straight into the studio.
9. **Export** — a PNG that satisfies every requirement of Tesla's Paint Shop,
   layer stack included, plus a built-in guide for the Tesla app and USB
   upload steps.

## Requirements

- Flutter 3.50 or newer (Dart 3.13+)
- An API key for one of the supported providers — or none at all, if you use
  **Pollinations**

## Getting started

```bash
flutter pub get
flutter run -d chrome          # or: flutter run -d web-server
```

The app is a Flutter **web** app. It also compiles for mobile and desktop,
the asset layout is platform independent.

A production build is one command:

```bash
flutter build web --release --base-href /
# the bundle is in build/web and can be served by any static host
```

`--base-href` has to match the path the app is served from: `/` for a root
domain, `/<repository>/` for a GitHub Pages project site.

The studio starts on **Pollinations FLUX** and **GENERATE WRAP** draws a wrap
right away: that provider needs no account and no key. Every other provider
needs its own key in Settings.

## Designing without a prompt

The prompt is optional. There are three ways to get a design without writing
one:

- **Generate with an empty prompt.** The studio invents a concept for the
  selected style — a colour story, a pattern and a finish, for example
  *"midnight navy with electric cyan accents, circuit board traces and solder
  points, satin sheen"* — and shows it in the prompt box so it can be edited
  and reused.
- **SURPRISE ME** picks a random style and a random concept, then generates.
- **The idea chips** under the prompt box offer a concept per style; tapping
  one fills the box without spending a generation.

Concepts come from `lib/services/wrap_ideas.dart`, which only combines colours,
patterns and finishes. It never mentions a vehicle, because naming one makes an
image model draw a car instead of a wrap.

## Editing layers

The tool rail on the right (or under the preview on a phone) holds four real
tools:

| Tool | What it does |
| --- | --- |
| **Draw** | Paint freehand on the wrap. Pick the colour and the brush size in the strip that appears; tap Draw again to stop. |
| **Text** | Add a text layer with colour and size. |
| **Logo** | Pick a PNG/JPEG/WebP/GIF from disk and place it on the wrap. |
| **Layers** | Reorder, hide, fade or delete layers. |

Undo and redo cover every change. The stack is stored per design
(`SharedPreferences`, capped at 1 MB per logo and 12 designs) and is baked into
the pixels at export time by `WrapCompositor`, so the preview, the 3D model and
the exported file always show the same wrap.

Text and logo layers can be dragged anywhere on the preview. The canvas always
keeps the template's aspect ratio, so a stroke or a layer lands on the same
pixels in the preview and in the exported PNG even in a very wide window.

The studio can switch vehicle from its title (no trip back to the home page),
and the empty state's **BROWSE READY-MADE WRAPS** button opens the current
vehicle's designs in a sheet, so there is no dead end.

## 3D preview

The **3D** tab shows the vehicle model with the current design on its body. The
studio has two tabs: **2D** (the flat print file that gets exported) and **3D**
(the car). The UV template and the reference render used to have tabs of their
own, but the template is an implementation detail of the export and the render
adds nothing next to the 3D car.

- The models live in `web/models/v4/` and are 18.5 MB together, down from 71 MB:
  Draco geometry, WebP textures, a 0.5 simplify ratio and quantised attributes.
  `tool/compress_models.sh` rebuilds them from `assets/models/`.
- The official models carry showroom-only geometry (ground shadow plane,
  headlight/taillight projection quads, light beams). `tool/strip_stage.py`
  removes those nodes during the build: left in, they stretch the bounding box
  to ~17 m, so the viewer auto-framed a tiny car in a black void and painted
  light wedges over the stage.
- The 3D toolbar exposes named camera views (`3/4`, `front`, `side`, `rear`),
  auto-rotate, reset, **SAVE IMAGE** (downloads the current view as a PNG) and
  **FULL** (hides the designer chrome until EXIT). `web/viewer.js` bridges
  those controls to `<model-viewer>`; `buildModelViewer` keeps the viewer
  future and the `HtmlElementView` stable across rebuilds, otherwise every
  toolbar tap reloaded the model and reset the camera to the default view.
  The vendored `model-viewer.min.js` has its default Draco URL rewritten to
  `vendor/draco/` so the decoder is served from this site, never from Google's
  CDN.
- **LIVE** is the split preview: 2D canvas and 3D car together (side by side on
  wide screens, stacked on phones). Layer edits never recreate the viewer:
  `_flushLivePush` sends a compact JSON layer stack (brush points, text, logo
  data URLs) to `studioViewer.updateLive`; `web/viewer.js` decodes the design
  once into a gap-filled base canvas (flood fill in JS), repaints the layers
  with the native 2D canvas API and uploads the texture through the official
  `<model-viewer>` `createTexture` + `baseColorTexture.setTexture` API on the
  materials that `GlbMaterialOverride` patched (`__wrapMaterialNames`, read
  from the GLB's last texture index). Brush strokes stream on a ~32 ms leading
  throttle with burst coalescing in the viewer, and live frames are encoded as
  JPEG (0.92; the base is opaque after the gap fill) — PNG encoding a 1024²
  canvas per pointer move blocked the UI for about a second. Exports stay
  lossless PNG; the car follows the finger without a model reload or camera
  reset.
- The preview runs in the browser build only. It uses the
  `<model-viewer>` element, which is downloaded when the 3D tab is opened
  together with its Draco decoder (`web/vendor/`), so neither the home page nor
  the 2D studio pays for it.
- **The design follows Tesla's panel atlas in 3D too.** The official Tesla-app
  models already carry the Paint Shop panel atlas in `TEXCOORD_1`: every door,
  hood, bumper and body vertex lands inside the matching island of the
  vehicle's `template.png`. `tool/bake_wrap_uvs.py` preserves those coordinates
  byte for byte and only writes a triplanar fallback for non-paint primitives
  that have no `TEXCOORD_1`; `tool/compress_models.sh` runs it before
  compressing, and `--prune-attributes false` keeps `TEXCOORD_1` through
  optimisation. Overwriting that atlas with a generic projection was what made
  a stroke on the right door appear on another panel.
- At run time `GlbMaterialOverride` appends the texture to the GLB and points
  the paint material at it through that coordinate set. Glass, tyres, lights
  and chrome keep their own materials and their own UVs.
- The texture is the exported atlas with its transparent gaps closed by growing
  every panel colour outwards (`WrapTexture`), so no holes appear on the body
  and the design stays where the artist put it.
- Model coverage: all 12 vehicles. Model S (2021+ and Plaid) shares the
  Palladium GLB, Model 3 2024+ Standard/Performance shares the Highland
  GLB, and Model Y 2025+ Performance/Premium shares the Juniper GLB.
- What is exact: the exported PNG carries Tesla's panel mask, and the 3D
  preview uses the same `TEXCOORD_1` panel atlas for the painted body, so a
  stroke painted on a panel in 2D lands on that same panel in 3D. Second-tier
  painted parts that ship without `TEXCOORD_1` fall back to the triplanar
  projection and may not line up panel for panel.

## Theme collections, tags and the community gallery

The gallery mixes three sources into one tagged catalogue:

- **Tesla's examples** — every `<vehicle>/example/*.png`, auto-tagged from the
  file name by `DesignTags.forPreset` (`Camo_Blue` → Camo, Blue; `Sakura` →
  Nature, Floral, Pink; …).
- **Theme collections** — 224 designs for every vehicle by
  `tool/generate_theme_wraps.py` and `tool/expand_theme_wraps.py` into
  `<vehicle>/theme/<id>.png` (2,688 atlases): 150 football themes (50 clubs ×
  base + Crest Hero + Emblem Camo), 50 cities and 24 original studio themes.
  The crest variants use the bundled club logos in `assets/team_crests/`
  (`CREDITS.md` lists sources). The scripts clip every painting to the
  vehicle's template alpha, so a theme is a paint-ready atlas. Titles, tags and
  ids mirror `lib/services/theme_catalog.dart` — keep the two in sync. Re-run
  the generator after editing palettes or logos:
  `python3 tool/generate_theme_wraps.py` and update the Dart catalogue with
  `python3 tool/generate_theme_wraps.py --emit-dart`.
- **3D preview cards** — `tool/render_theme_previews.py` rasterises each
  vehicle's GLB once into a deferred map and composites every theme and Tesla
  example atlas through it into `<name>-3d.webp` (2,945 previews). `WrapTile`
  shows the wrapped car as the main card image with a small 2D proof sheet
  inset, while the studio keeps both the 2D design canvas and the live 3D tab.
  Run `python3 tool/render_theme_previews.py --force` after adding atlases;
  `test/theme_preview_test.dart` checks every preview exists.
- **Community wraps** — published from the studio and stored by the small Go
  service in `server/galleryd/`.

Filtering is two-tiered: a collection row (`ALL`, `FOOTBALL`, `CITIES`,
`CUSTOM`, `COMMUNITY`) and a tag row with counts (`Galatasaray`, `İzmir`, Camo,
Gradient, …). Tags are ASCII slugs with proper labels from
`DesignTags.labels`. The search box matches titles, vehicle names, author
handles and tag labels. On phones the two chip rows scroll sideways, the
vehicle filter becomes a compact picker next to the search field and the card
grid is two columns with one specific tag pill and no arrow clutter; on wide
screens the chips wrap so nothing hides off-screen.

### Publishing and sharing

- **PUBLISH** in the studio app bar opens a dialog (title, optional author,
  1–6 tags) and uploads the current wrap as the same Tesla-ready PNG that
  EXPORT WRAP produces.
- `server/galleryd` validates the upload (PNG magic, ≤ 3 MB, title 2–48
  chars, ≤ 6 slug tags, 10 uploads/hour/IP) and keeps `<id>.json` + `<id>.png`
  under `/var/lib/tesla-wraps/gallery`. nginx proxies `/api/` to
  `127.0.0.1:8791`; see `DEPLOY.md` for the systemd unit.
- Community cards carry a share button: `navigator.share` when the browser
  offers it, otherwise the `/?share=<id>` link is copied to the clipboard.
  Opening such a link lands on the gallery, which fetches the design by id and
  opens it straight in the studio (`main.dart` routes `?share=` to the
  gallery).

## AI providers

Open **Settings** from the home or the studio and pick a provider:

| Provider | Model | Reference image | Cost |
| --- | --- | --- | --- |
| Pollinations FLUX | `flux` | no | free, no account, no key |
| Cloudflare FLUX 2 dev | `@cf/black-forest-labs/flux-2-dev` | yes | free daily allowance |
| Cloudflare FLUX 2 Klein 9B | `@cf/black-forest-labs/flux-2-klein-9b` | yes | free daily allowance |
| Cloudflare FLUX 2 Klein 4B | `@cf/black-forest-labs/flux-2-klein-4b` | yes | free daily allowance |
| Cloudflare FLUX 1 schnell | `@cf/black-forest-labs/flux-1-schnell` | no | free daily allowance |
| Gemini 3 Pro Image | `gemini-3-pro-image` | yes | paid |
| Gemini Nano Banana 2.1 | `gemini-nano-banana-2.1` | yes | paid |
| Gemini 2.5 Flash Image | `gemini-2.5-flash-image` | yes | paid |
| Gemini 3.1 Flash Image | `gemini-3.1-flash-image` | yes | paid |
| OpenRouter FLUX 3 Klein | `black-forest-labs/flux-3-image-klein` | yes | about \$0.009 per image |
| OpenRouter Qwen Image 2.1 Turbo | `qwen/qwen-image-2.1-turbo` | yes | about \$0.018 per image |
| OpenRouter Nano Banana 2.1 | `google/gemini-nano-banana-2.1` | yes | about \$0.04 per image |
| OpenRouter Gemini 3 Pro Image | `google/gemini-3-pro-image` | yes | about \$0.13 per image |
| OpenAI gpt-image-1 | `gpt-image-1` | no | paid |
| OpenAI DALL-E 3 | `dall-e-3` | no | paid |
| Custom OpenAI-compatible | your own | no | depends |

The Gemini, OpenRouter and FLUX 2 models receive Tesla's UV template as a
reference image, which is what keeps the artwork aligned with the real
panels. The OpenAI-compatible providers receive the layout described in text
only.

The **Custom OpenAI-compatible** option points the studio at any gateway that
speaks the OpenAI images API (LiteLLM, a local proxy). Set the base URL and
the model name in Settings.

### Which providers work in the browser build

The web build calls the providers straight from the browser, so the provider
has to answer the CORS preflight. This is what that means in practice:

| Provider | Works in the web build | Note |
| --- | --- | --- |
| Pollinations | yes | no key, no preflight |
| Gemini | yes | Google serves the CORS headers |
| OpenRouter | yes | key in the `Authorization` header |
| Cloudflare Workers AI | no | `405` on the preflight; use the Worker proxy below |
| OpenAI, custom gateways | depends on the gateway | `api.openai.com` sends no CORS headers |

The mobile and desktop builds have no such limit because they are not
browsers. Nothing is proxied by this app: when a provider refuses the browser,
the studio says so instead of reporting a dead network.

### Pollinations (no account, no key)

Press **GENERATE WRAP**. That is the whole setup: no sign-up, no card, no API
key, no account. It is the default provider, and unlike Cloudflare it also
works in the **web build**, because Pollinations answers with
`Access-Control-Allow-Origin: *`.

There are three things to know about it:

- **It does not copy the panel layout.** The studio therefore asks the model
  for a flat pattern and the panel mask clips that pattern onto the real body
  panels afterwards. The result is a proper wrap; the alignment is the mask's
  job, not the model's.
- **The prompt stays away from cars.** Naming a vehicle, even to rule it out,
  is enough to make an image model render one, and a wrap that shows a photo
  of a car instead of a pattern is worthless. The pattern prompt describes
  what the frame should hold and says nothing about vehicles.
- **The free tier is slow.** Pollinations answers **one image every 45
  seconds per address** and rejects the next request with `402` and a
  `FREE_LIMIT` code. The studio turns that into a message that says how long
  to wait.

The service puts a small logo in the corner; the studio asks for `nologo=true`,
and the panel mask crops anything that survives.

```powershell
# The same thing from the command line, with no key in sight:
dart run tool/generate_wrap.dart --model model3-2024-base `
  --provider pollinations-flux `
  --prompt "deep midnight blue carbon fibre with cyan circuitry" `
  --out build/wraps
```

### Cloudflare Workers AI (the free one)

Cloudflare gives every account **10,000 free neurons a day**, and no card is
needed. That is the only way to design a wrap without paying.

Create a token at <https://dash.cloudflare.com/profile/api-tokens> with the
**Workers AI** permission, then in Settings:

- **API key**: the token
- **Base URL**: `https://api.cloudflare.com/client/v4/accounts/<account id>/ai/run`
  (the account id is in the Cloudflare dashboard sidebar)
- **Model**: `@cf/black-forest-labs/flux-2-klein-4b` for the most wraps a day,
  or `@cf/black-forest-labs/flux-2-dev` for the strongest one

How many wraps a day that buys, at the 1024x1024 tier the studio asks for:

| Model | Neurons per image | Images per day | Reference image |
| --- | --- | --- | --- |
| `@cf/black-forest-labs/flux-2-klein-4b` | about 130 | about 75 | yes |
| `@cf/black-forest-labs/flux-1-schnell` | about 58 | about 170 | no, text only |
| `@cf/black-forest-labs/flux-2-dev` | about 900 | about 11 | yes |
| `@cf/black-forest-labs/flux-2-klein-9b` | about 1,545 | about 6 | yes |

The allowance is 10,000 neurons **for the whole account, shared by every
model**, and it resets at 00:00 UTC. The studio shows the neuron count of
every generation, so the real cost is always visible. A rejected request
never consumes neurons.

Cloudflare bills the same neurons after the free allowance runs out, at
\$0.011 per 1,000 neurons, which is about \$0.01 for another FLUX 2 dev
wrap. The **Workers Paid** plan starts at \$5 a month and still includes
the same 10,000 free neurons a day.

#### Request body shapes

Workers AI models do not agree on how a request looks, and the studio sends
what each one wants:

- The **FLUX 2** models only accept a multipart form, where the UV template
  travels as a file and the prompt as a field. They are picky about the
  optional fields, so the studio falls back from the full body to a shorter
  one and finally to a prompt-only body.
- **FLUX 1 schnell** only accepts JSON, and it wants the step count as an
  integer. A string is rejected, and so are `num_steps`, `seed`, `width` and
  `height`.

#### Cloudflare in the browser build

Cloudflare's AI endpoint answers `405` to the CORS preflight that a browser
sends before a multipart request with an `Authorization` header. The mobile
and desktop builds talk to it directly, but the **web build cannot** — the
request never leaves the browser. The studio says so instead of pretending
the network is down.

If you need the web build, put a small Worker in front of it and paste the
Worker URL into the base URL field as `https://<worker>.workers.dev/proxy`.
The Worker forwards the request and the token, and adds the CORS headers the
browser needs:

```js
const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

export default {
  async fetch(request, env) {
    // The browser sends a preflight before the multipart POST.
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: cors });
    }

    // /proxy/@cf/black-forest-labs/flux-2-dev -> the Cloudflare AI endpoint.
    const model = new URL(request.url).pathname.replace(/^\/proxy/, '');
    const target =
      `https://api.cloudflare.com/client/v4/accounts/${env.ACCOUNT_ID}` +
      `/ai/run${model}`;

    const upstream = await fetch(target, {
      method: 'POST',
      headers: {
        // The studio already sends the token in this header.
        Authorization: request.headers.get('authorization') || '',
        'Content-Type': request.headers.get('content-type') || '',
      },
      body: await request.arrayBuffer(),
    });

    return new Response(upstream.body, {
      status: upstream.status,
      headers: {
        ...cors,
        'Content-Type':
          upstream.headers.get('content-type') || 'application/json',
      },
    });
  },
};
```

Set `ACCOUNT_ID` as a Worker secret or variable. The key never has to be
embedded in the Worker: the studio sends it in the `Authorization` header and
the Worker passes it straight through.

### OpenRouter

OpenRouter is a first-class provider, not a "custom" one, because it speaks a
different dialect: the studio posts to `POST https://openrouter.ai/api/v1/images`
and hands the UV template over as an `input_references` entry, so the layout
survives even for models that never see a text description of it. The template's
own aspect ratio (`4:3`, `1:1`, …) is sent as `aspect_ratio`; if a model
rejects that ratio the request is retried once without it and the exporter
crops to the template.

Get a key at <https://openrouter.ai/keys> and put it in the API key field.

**OpenRouter has no free image models.** The `:free` tier covers text models
only, so image generation always draws on the account balance. Prices are per
image and start low:

| Model | Price per image |
| --- | --- |
| `black-forest-labs/flux-3-image-klein` | about \$0.008 |
| `qwen/qwen-image-2.1-turbo` | about \$0.018 |
| `google/gemini-nano-banana-2.1` | about \$0.04 |
| `google/gemini-3-pro-image` | about \$0.13 |

A failed generation is not billed, so a rejected prompt costs nothing.

The API key stays in memory for the session unless you tick *Remember this key
on this device*.

## How a wrap is built

```
prompt ─┐
         ├─► WrapPromptBuilder ─► AI provider ─┐
template ┘   (wrap contract)     (image)       ├─► panel mask ─► export
                                                 │
                            crop to template aspect ┘
```

- **WrapPromptBuilder** spells out the output contract: a flat 2D texture
  atlas, no car, no background, no text, flat colour, full bleed.
- **TemplateMasker** derives the panel layout from the alpha channel of the
  template. Every pixel the template leaves empty stays empty in the wrap,
  and the wrap carries the alpha channel of the template, byte for byte.
- **WrapExporter** crops the design to the template aspect, scales it, applies
  the panel layout last and shrinks the PNG until it fits the 1 MB budget.

## Command line

The same pipeline runs headless, which is handy for checking a key or
producing a wrap in a script:

```bash
# generate a wrap with a provider
OPENROUTER_API_KEY=sk-or-... \
  dart run tool/generate_wrap.dart \
    --model model3-2024-base \
    --provider openrouter-flux-3-image-klein \
    --prompt "midnight blue carbon fibre with cyan racing stripes" \
    --out build/wraps/

# run an existing image through crop, mask and export (no credits spent)
dart run tool/generate_wrap.dart \
  --model model3-2024-base \
  --from model3-2024-base/example/Sakura.png \
  --name sakura_pipeline \
  --out build/wraps/
```

| Option | Meaning |
| --- | --- |
| `--model` | Vehicle id, for example `model3-2024-base` |
| `--provider` | Provider id, for example `openrouter-flux-3-image-klein` |
| `--model-id` | Override the provider model |
| `--base-url` | Override the provider base URL |
| `--prompt` / `--style` | Design description and style preset |
| `--from` | Process an existing image instead of generating one |
| `--name` / `--out` | Output file name and directory |

The key is read from `GEMINI_API_KEY`, `OPENAI_API_KEY`,
`OPENROUTER_API_KEY` or `CLOUDFLARE_API_TOKEN`, depending on the provider.
`WRAP_API_KEY` overrides all of them. The **Pollinations** provider needs no
key at all, so the command runs with no environment set up.

## Tesla's requirements

The exported file obeys all of them:

| Rule | Value |
| --- | --- |
| Format | PNG |
| Size | 512 x 512 to 1024 x 1024 px |
| File size | max 1 MB |
| File name | max 30 characters, `A-Z a-z 0-9 _ -` and spaces only |
| Transparency | the alpha channel of the vehicle template |

Tesla's own example wraps carry the alpha channel of their template, byte for
byte, and they never paint a pixel outside the body panels. The exporter
reproduces that: the space around and between the panels stays empty, and the
file is a drop in replacement for the template.

### Installing the wrap on the car

- **Mobile app** (v4.59.0+): Creations → Wrap → Upload
- **USB stick**: format the drive as exFAT or FAT32 (NTFS is not supported),
  create a `Wraps` folder in the root and copy the PNG files in. The stick
  must not contain map or firmware updates.
- In the car: Toybox → Paint Shop → Wraps

## Deployment

The repository ships three ways to publish the studio. All of them build the
same release bundle, and all of them are safe to run without a server: there
is no backend, no database and no secret in the build. The user's API key is
typed into the app and sent straight from the browser to the provider.

### GitHub Pages (what the workflows are set up for)

1. In the repository: **Settings → Pages → Build and deployment → Source:
   GitHub Actions**.
2. Push to `master` (or run the workflow by hand).
3. `.github/workflows/deploy.yml` runs the analyzer, the test suite and the
   release build, then publishes `build/web` to
   `https://<owner>.github.io/<repository>/`.

If Pages is still switched off, the workflow does not fail: it runs the
checks, attaches the bundle to the run as the `web-build` artifact and leaves
a warning that points at the setting.

`.github/workflows/ci.yml` does the same work on every pull request. The
`build-web` job also checks that the bundle is complete and that the
unused 3D models did not sneak into it.

To publish on a custom domain, add a `web/CNAME` file with the domain, build
with `--base-href /` and set the domain under **Settings → Pages**.

### Any static host (Netlify, Vercel, S3, Cloudflare Pages)

```bash
flutter build web --release --base-href /
```

Upload the contents of `build/web`. The app has no server side routes, but it
is a single page app, so the host has to answer unknown paths with
`index.html` (a `200` rewrite). `web/404.html` covers hosts that serve a
static 404 page instead, like GitHub Pages.

Recommended cache policy:

| Path | Header |
| --- | --- |
| `index.html`, `flutter_bootstrap.js`, `flutter_service_worker.js`, `main.dart.js` | `Cache-Control: no-cache` |
| `canvaskit/*`, `assets/*` (images, fonts) | `Cache-Control: public, max-age=31536000, immutable` |

The JavaScript files keep their names across releases, so they must not be
cached for long: the entry point and the service worker are what tell the
browser that a new build exists.

### Docker

```bash
docker build -t tesla-wrap-studio .
docker run --rm -p 8080:8080 tesla-wrap-studio
# http://localhost:8080
```

`deploy/nginx.conf` serves the bundle with gzip, long lived caching for hashed
assets, `no-cache` for the entry point, the security headers and the SPA
fallback. `--build-arg BASE_HREF=/studio/` builds for a sub path, and
`/healthz` answers the container health check.

### Before a release

```bash
flutter analyze
flutter test
flutter build web --release --base-href /
```

The test suite is the release gate: it checks the provider catalog against the
asset folders on disk, the exporter against Tesla's rules (size, name, 1 MB
budget) and the panel mask against the real templates, including that the
exported alpha channel is byte for byte the template's. Generation itself is
never called by the tests, so the suite runs without a key and without
spending credits.

### What is in the browser bundle

| Content | Size |
| --- | --- |
| Flutter engine, CanvasKit | about 2 MB compressed |
| 3D models (9 files, fetched on demand) | 18.5 MB |
| model-viewer + Draco decoder (on demand) | 1.8 MB |
| Tesla templates (12 vehicles) | 1.5 MB |
| Tesla reference renders and hero art | 4 MB |
| Tesla example wraps (257 files) | 65 MB, fetched per tile |

That is about 80 MB of assets on top of the engine, and only the images a
screen actually shows are downloaded: the example gallery loads its tiles on
demand.
The 71 MB of original GLB models in `assets/models/` stay out of the bundle;
the compressed copies in `web/models/v4/` are served as static files and fetched
only when the 3D tab opens.

## Project structure

```
lib/
  core/theme.dart              colours and the dark theme
  models/
    ai_provider.dart            provider catalog
    ai_settings.dart            user configurable settings
    tesla_model.dart            vehicle metadata
    wrap_design.dart            a generated design
  screens/
    gallery_page.dart           Tesla's example designs
    home_page.dart              landing page
    studio_page.dart            the design screen
  services/
    ai_service.dart             real provider calls
    community_service.dart      community gallery API client
    design_tags.dart            tag labels, slugify, preset auto-tagging
    theme_catalog.dart          the 224 football / city / original themes
    share_service.dart          navigator.share + clipboard (web + stub)
    glb_texture_patch.dart      writes a wrap texture into a GLB
    wrap_texture.dart           atlas to preview texture, gaps filled
    image_source.dart           platform image picker (web + stub)
    layer_store.dart            layer persistence
    vehicle_viewer.dart         3D scene loading and the viewer widget
    wrap_compositor.dart        text/logo/brush rendering
    wrap_ideas.dart             prompt-free concept generator
    export_service.dart         Tesla compliant PNG export
    prompt_builder.dart         prompt contract and style presets
    settings_service.dart       persistence
    template_masker.dart        panel mask extraction
    vehicle_service.dart        the 12 vehicles
  state/
    app_scope.dart              InheritedNotifier scope
    app_state.dart              settings and session history
  widgets/
    settings_dialog.dart        provider configuration
    layer_canvas.dart           editable 2D preview (draw, drag layers)
    wrap_tile.dart              ready-made wrap card (3D car preview + 2D sheet inset)
.github/workflows/            CI and GitHub Pages deployment
server/galleryd/main.go       community gallery API (Go, stdlib only)
tool/generate_theme_wraps.py  paints the 224 theme collections for every vehicle
tool/render_theme_previews.py renders 3D car thumbnails for every wrap atlas
deploy/nginx.conf             static hosting config for the Docker image
Dockerfile                    release image, built on the stable Flutter SDK
```

## Tests

```bash
flutter test
```

The suite covers the prompt contract, the exporter (naming, size budget,
masking), the panel mask against the real Tesla templates, the provider
catalog on disk, the AI service against a mocked HTTP client, the layer editor,
and the 3D path: every shipped model is checked for a paintable material and for
the baked wrap coordinates, and the preview texture is checked for filled gaps
and preserved proportions.

## Tooling

| Script | What it does |
| --- | --- |
| `tool/compress_models.sh` | preserves the wrap UVs (fallback only when missing), compresses `assets/models/` into `web/models/v4/`, fixes the defrost planes and strips showroom props |
| `tool/strip_stage.py` | removes the ground shadow, light beams and projection planes from the viewer GLBs |
| `tool/post_build_web.py` | after a web build: content-addressed font URLs in `FontManifest.json` (cache-safe MIME fix) and cache-busted `flutter_bootstrap.js` / `main.dart.js` entry points |
| `tool/bake_wrap_uvs.py` | preserves the Tesla `TEXCOORD_1` panel atlas; fills only painted primitives missing it (standard library only) |
| `tool/render_theme_previews.py` | renders the 3D car thumbnails (`<name>-3d.webp`) for every theme and example atlas |
| `tool/check_viewer_anim.cjs` | Node regression test for multi-part 3D animation state (trunk, doors, charge port) |
| `tool/render_uv_check.py` | software render of a model's paint through a texture, for checking UVs without a browser (needs NumPy) |

## Roadmap

- Material controls (metallic, roughness, gloss) on the 3D preview.
- Exact 3D placement: the projection follows the car's shape, not Tesla's panel
  boundaries. Pixel-accurate previews need hand-authored UVs per vehicle.

## License

The application code in this repository is MIT licensed, see [LICENSE](LICENSE).

The templates and example designs are from
[`teslamotors/custom-wraps`](https://github.com/teslamotors/custom-wraps) and
remain subject to Tesla's own terms.
