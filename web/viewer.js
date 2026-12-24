/*
 * Bridge between the Flutter studio and the <model-viewer> element.
 *
 * Two things live here:
 *
 * - `load()` downloads the model-viewer bundle and its Draco decoder the first
 *   time the studio opens the 3D tab. Keeping it out of index.html means the
 *   home page and the 2D studio do not pay for 1.1 MB of viewer they never
 *   use.
 * - `attach()` hands a prepared GLB (the vehicle model with the wrap already
 *   written into its paint material) to an element Flutter created, through an
 *   object URL instead of a second copy of the bytes in the Flutter layer.
 * - Camera helpers: the 3D toolbar (views, auto-rotate, reset) and the
 *   "save preview image" action talk to the element through these functions.
 */
(function () {
  'use strict';

  var loading = null;
  var objectUrls = [];

  // Live preview state: a native 2D canvas keeps the gap-filled base texture
  // and repaints the layer stack (brush strokes, text, logos) on every edit.
  // Drawing in the browser and encoding with canvas.toBlob keeps a stroke under
  // a few milliseconds; compositing PNGs in Dart on the main isolate locked the
  // UI for ~1 s per pointer move.
  var live = {
    token: 0,
    canvas: null,
    ctx: null,
    base: null,
    baseReady: false,
    width: 0,
    height: 0,
    images: {},
    pending: null,
    busy: false
  };

  function resetLive() {
    live.token++;
    live.canvas = null;
    live.ctx = null;
    live.base = null;
    live.baseReady = false;
    live.images = {};
    live.pending = null;
    live.busy = false;
  }

  /** ARGB int + opacity -> CSS rgba(). */
  function cssColor(argb, opacity) {
    var a = ((argb >>> 24) & 255) / 255;
    if (opacity !== undefined && opacity !== null) a *= opacity;
    return 'rgba(' + ((argb >>> 16) & 255) + ',' + ((argb >>> 8) & 255) + ',' + (argb & 255) + ',' + a + ')';
  }

  /** Grow panel colours into transparent gaps (same pass WrapTexture does). */
  function fillGaps(data, w, h) {
    var total = w * h;
    var filled = new Uint8Array(total);
    var origAlpha = new Uint8Array(total);
    var queue = new Int32Array(total);
    var head = 0;
    var tail = 0;
    var opaque = 0;
    for (var i = 0; i < total; i++) {
      var a = data[i * 4 + 3];
      origAlpha[i] = a;
      if (a > 8) {
        filled[i] = 1;
        queue[tail++] = i;
        opaque++;
      }
    }
    if (!opaque) {
      for (var k = 0; k < total; k++) data[k * 4 + 3] = 255;
      return null;
    }
    while (head < tail) {
      var index = queue[head++];
      var x = index % w;
      var y = (index / w) | 0;
      var di = index * 4;
      var r = data[di], g = data[di + 1], b = data[di + 2];
      var n, ni;
      if (x + 1 < w) {
        n = index + 1;
        if (!filled[n]) { filled[n] = 1; ni = n * 4; data[ni] = r; data[ni + 1] = g; data[ni + 2] = b; queue[tail++] = n; }
      }
      if (x > 0) {
        n = index - 1;
        if (!filled[n]) { filled[n] = 1; ni = n * 4; data[ni] = r; data[ni + 1] = g; data[ni + 2] = b; queue[tail++] = n; }
      }
      if (y + 1 < h) {
        n = index + w;
        if (!filled[n]) { filled[n] = 1; ni = n * 4; data[ni] = r; data[ni + 1] = g; data[ni + 2] = b; queue[tail++] = n; }
      }
      if (y > 0) {
        n = index - w;
        if (!filled[n]) { filled[n] = 1; ni = n * 4; data[ni] = r; data[ni + 1] = g; data[ni + 2] = b; queue[tail++] = n; }
      }
    }
    // Dilate original alpha by a small radius so UV seams at panel edges are
    // covered, but keep outside-panel pixels transparent. Making them opaque
    // leaked the wrap colour onto interior/back-facing paint surfaces.
    var radius = 4;
    var dist = new Uint16Array(total);
    var inf = 0xffff;
    for (var i = 0; i < total; i++) dist[i] = origAlpha[i] > 8 ? 0 : inf;
    head = 0; tail = 0;
    for (var i = 0; i < total; i++) { if (dist[i] === 0) queue[tail++] = i; }
    while (head < tail) {
      var index = queue[head++];
      var d = dist[index];
      if (d >= radius) continue;
      var x = index % w; var y = (index / w) | 0; var nd = d + 1;
      if (x + 1 < w) { var n = index + 1; if (dist[n] > nd) { dist[n] = nd; queue[tail++] = n; } }
      if (x > 0) { var n = index - 1; if (dist[n] > nd) { dist[n] = nd; queue[tail++] = n; } }
      if (y + 1 < h) { var n = index + w; if (dist[n] > nd) { dist[n] = nd; queue[tail++] = n; } }
      if (y > 0) { var n = index - w; if (dist[n] > nd) { dist[n] = nd; queue[tail++] = n; } }
    }
    // Outside the dilated panel mask: keep opaque but force neutral dark.
    // Transparent pixels would need alphaMode changes and could punch holes in
    // exterior shells; flood-filled wrap colours leaked onto interior/back faces.
    for (var j = 0; j < total; j++) {
      if (dist[j] <= radius) {
        data[j * 4 + 3] = 255;
      } else {
        data[j * 4] = 18;
        data[j * 4 + 1] = 18;
        data[j * 4 + 2] = 20;
        data[j * 4 + 3] = 255;
      }
    }
    // Hand back the panel alpha so the live overlay can clip text, logos and
    // stickers to the same panels as the export.
    return origAlpha;
  }

  /**
   * Decodes the design PNG, fills its transparent gaps and keeps the result as
   * the live base canvas. Resolves with 1 on success, 0 on failure.
   */
  function setLiveBase(bytes, width, height) {
    var token = ++live.token;
    live.baseReady = false;
    live.base = null;
    live.mask = null;
    live.pending = null;
    live.busy = false;
    var blob = new Blob([bytes], { type: 'image/png' });
    var url = URL.createObjectURL(blob);
    return createImageBitmap(blob).then(function (bitmap) {
      URL.revokeObjectURL(url);
      if (token !== live.token) return 0;
      var w = Math.max(1, width | 0 || bitmap.width);
      var h = Math.max(1, height | 0 || bitmap.height);
      var canvas = document.createElement('canvas');
      canvas.width = w;
      canvas.height = h;
      var ctx = canvas.getContext('2d', { willReadFrequently: true });
      ctx.drawImage(bitmap, 0, 0, w, h);
      if (bitmap.close) bitmap.close();
      var imageData = ctx.getImageData(0, 0, w, h);
      var panelAlpha = fillGaps(imageData.data, w, h);
      ctx.putImageData(imageData, 0, 0);
      live.base = canvas;
      live.mask = null;
      if (panelAlpha) {
        var maskCanvas = document.createElement('canvas');
        maskCanvas.width = w;
        maskCanvas.height = h;
        var maskCtx = maskCanvas.getContext('2d');
        var maskData = maskCtx.createImageData(w, h);
        for (var mi = 0; mi < w * h; mi++) {
          maskData.data[mi * 4] = 255;
          maskData.data[mi * 4 + 1] = 255;
          maskData.data[mi * 4 + 2] = 255;
          maskData.data[mi * 4 + 3] = panelAlpha[mi];
        }
        maskCtx.putImageData(maskData, 0, 0);
        live.mask = maskCanvas;
      }
      var work = document.createElement('canvas');
      work.width = w;
      work.height = h;
      live.canvas = work;
      live.ctx = work.getContext('2d');
      live.width = w;
      live.height = h;
      live.baseReady = true;
      live.images = {};
      return 1;
    }).catch(function () {
      URL.revokeObjectURL(url);
      return 0;
    });
  }

  function hasLiveBase() {
    return !!(live.canvas && live.baseReady);
  }

  /**
   * Repaints the wrap texture for the layer stack in `payloadText` (JSON:
   * {layers: [{id, type, visible, opacity, x, y, scale, color, text, src,
   * points}]}) and swaps it onto the car. Coalesces bursts: only the newest
   * stack is drawn once the current frame is uploaded.
   */
  function updateLive(payloadText) {
    if (!live.canvas || !live.baseReady) return false;
    try {
      live.pending = typeof payloadText === 'string' ? JSON.parse(payloadText) : payloadText;
    } catch (e) {
      return false;
    }
    pumpLive();
    return true;
  }

  function loadImageLayers(layers) {
    var waits = [];
    for (var i = 0; i < layers.length; i++) {
      var layer = layers[i];
      if (!layer || (layer.type !== 'image' && layer.type !== 'sticker') || !layer.src) continue;
      var key = layer.id || ('image_' + i);
      if (live.images[key]) continue;
      waits.push(new Promise((function (key, src) {
        return function (resolve) {
          var img = new Image();
          img.onload = function () {
            live.images[key] = img;
            resolve();
          };
          img.onerror = function () { resolve(); };
          img.src = src;
        };
      })(key, layer.src)));
    }
    return Promise.all(waits);
  }

  function drawLayers(ctx, layers, w, h) {
    for (var i = 0; i < layers.length; i++) {
      var layer = layers[i];
      if (!layer || layer.visible === false) continue;
      var opacity = layer.opacity === undefined || layer.opacity === null ? 1 : layer.opacity;
      if (layer.type === 'brush') {
        var pts = layer.points || [];
        if (pts.length < 4) continue;
        ctx.save();
        ctx.strokeStyle = cssColor(layer.color === undefined ? 0xffffffff : layer.color, opacity);
        ctx.lineWidth = Math.max(1, (layer.scale || 0.02) * w);
        ctx.lineCap = 'round';
        ctx.lineJoin = 'round';
        ctx.beginPath();
        ctx.moveTo(pts[0] * w, pts[1] * h);
        for (var k = 2; k + 1 < pts.length; k += 2) {
          ctx.lineTo(pts[k] * w, pts[k + 1] * h);
        }
        ctx.stroke();
        ctx.restore();
      } else if (layer.type === 'text') {
        var size = Math.max(6, Math.min(900, (layer.scale || 0.14) * w));
        var tx = (layer.x === undefined ? 0.5 : layer.x) * w;
        var ty = (layer.y === undefined ? 0.5 : layer.y) * h;
        var grad = (layer.rotation || 0) * Math.PI / 180;
        ctx.save();
        ctx.translate(tx, ty);
        if (grad) ctx.rotate(grad);
        ctx.font = 'bold ' + size + 'px Arial, Helvetica, sans-serif';
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillStyle = cssColor(layer.color === undefined ? 0xffffffff : layer.color, opacity);
        ctx.fillText(layer.text || '', 0, 0);
        ctx.restore();
      } else if (layer.type === 'image' || layer.type === 'sticker') {
        var src = live.images[layer.id];
        if (!src) continue;
        var tw = Math.max(1, (layer.scale || 0.3) * w);
        var th = src.height * tw / src.width;
        var ix = (layer.x === undefined ? 0.5 : layer.x) * w;
        var iy = (layer.y === undefined ? 0.5 : layer.y) * h;
        var rot = (layer.rotation || 0) * Math.PI / 180;
        ctx.save();
        ctx.globalAlpha = opacity;
        ctx.translate(ix, iy);
        if (rot) ctx.rotate(rot);
        ctx.drawImage(src, -tw / 2, -th / 2, tw, th);
        ctx.restore();
      }
    }
  }

  function pumpLive() {
    if (live.busy || !live.canvas || !live.baseReady) return;
    var payload = live.pending;
    live.pending = null;
    if (!payload) return;
    var el = element();
    if (!el || !el.model || !el.loaded) {
      live.pending = payload;
      return;
    }
    var token = live.token;
    var ctx = live.ctx;
    var w = live.width;
    var h = live.height;
    var layers = payload.layers || [];
    live.busy = true;
    loadImageLayers(layers).then(function () {
      if (token !== live.token) return Promise.resolve();
      ctx.clearRect(0, 0, w, h);
      ctx.drawImage(live.base, 0, 0, w, h);
      if (layers.length && live.mask) {
        // Paint the editable layers on their own canvas and clip them to the
        // body panels before compositing, so a sticker dragged onto empty
        // atlas space cannot show up on the car (or leak onto interior
        // surfaces) while the opaque base texture still covers the whole UV.
        if (!live.overlay) {
          live.overlay = document.createElement('canvas');
          live.overlay.width = w;
          live.overlay.height = h;
          live.overlayCtx = live.overlay.getContext('2d');
        }
        var octx = live.overlayCtx;
        octx.clearRect(0, 0, w, h);
        drawLayers(octx, layers, w, h);
        octx.save();
        octx.globalCompositeOperation = 'destination-in';
        octx.drawImage(live.mask, 0, 0, w, h);
        octx.restore();
        ctx.drawImage(live.overlay, 0, 0, w, h);
      } else {
        drawLayers(ctx, layers, w, h);
      }
      return new Promise(function (resolve) {
        live.canvas.toBlob(function (blob) {
          if (!blob || token !== live.token) {
            resolve();
            return;
          }
          var url = URL.createObjectURL(blob);
          applyTextureUrl(url).then(function () {
            setTimeout(function () { URL.revokeObjectURL(url); }, 5000);
            resolve();
          });
        }, 'image/jpeg', 0.92);
      });
    }).catch(function () {}).then(function () {
      if (token !== live.token) return;
      live.busy = false;
      if (live.pending && live.baseReady) pumpLive();
    });
  }

  /** Binds a texture URL to every wrap material on the loaded model. */
  function applyTextureUrl(url) {
    var el = element();
    if (!el || !el.model || !el.loaded || typeof el.createTexture !== 'function') {
      return Promise.resolve(0);
    }
    return el.createTexture(url).then(function (texture) {
      var names = el.__wrapMaterialNames;
      var materials = (el.model && el.model.materials) || [];
      var updated = 0;
      for (var i = 0; i < materials.length; i++) {
        var material = materials[i];
        if (!material) continue;
        if (names && !names[material.name]) continue;
        var pbr = material.pbrMetallicRoughness;
        var base = pbr && pbr.baseColorTexture;
        if (base && typeof base.setTexture === 'function') {
          base.setTexture(texture);
          updated++;
        }
      }
      return updated;
    }).catch(function () {
      return 0;
    });
  }

  /**
   * Reads the patched GLB and returns the names of the materials that carry
   * the added wrap texture (always the last texture in the JSON chunk).
   *
   * The live preview uses this to swap only the wrap material's texture
   * image; glass, lights and interior keep their own maps.
   */
  function wrapMaterialNames(bytes) {
    try {
      var dv = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
      if (dv.getUint32(0, true) !== 0x46546C67) return null;
      var chunkLen = dv.getUint32(12, true);
      var jsonBytes = new Uint8Array(bytes.buffer, bytes.byteOffset + 20, chunkLen);
      var json = JSON.parse(new TextDecoder().decode(jsonBytes));
      var textures = json.textures || [];
      if (!textures.length) return null;
      var wrapTexture = textures.length - 1;
      var names = {};
      var count = 0;
      var materials = json.materials || [];
      for (var i = 0; i < materials.length; i++) {
        var material = materials[i];
        var pbr = material.pbrMetallicRoughness || {};
        var base = pbr.baseColorTexture;
        if (base && base.index === wrapTexture && material.name) {
          names[material.name] = true;
          count++;
        }
      }
      return count > 0 ? names : null;
    } catch (e) {
      return null;
    }
  }

  /*
   * model-viewer reads `window.ModelViewerElement` when its script evaluates,
   * so the decoder locations have to be set before the script is injected.
   * The decoders are served from this site; without this the viewer would
   * fetch them from a Google CDN.
   */
  window.ModelViewerElement = window.ModelViewerElement || {};
  window.ModelViewerElement.dracoDecoderLocation = 'vendor/draco/';
  window.ModelViewerElement.meshoptDecoderLocation = 'vendor/draco/';

  // Named camera positions. "three-quarter" is the first thing a user sees:
  // the front left corner with the side panels in view.
  var VIEWS = {
    'three-quarter': '150deg 74deg 88%',
    'front': '180deg 78deg 92%',
    'side': '90deg 78deg 92%',
    'rear': '0deg 74deg 92%',
    'high': '150deg 55deg 92%'
  };
  var DEFAULT_VIEW = VIEWS['three-quarter'];

  /** Downloads the viewer once and resolves when the element is defined. */
  function load() {
    if (window.customElements && customElements.get('model-viewer')) {
      return Promise.resolve();
    }
    if (loading) {
      return loading;
    }

    loading = new Promise(function (resolve, reject) {
      var script = document.createElement('script');
      script.src = 'vendor/model-viewer.min.js';
      script.async = true;
      script.onload = function () {
        if (window.customElements && customElements.get('model-viewer')) {
          resolve();
        } else {
          reject(new Error('model-viewer did not register'));
        }
      };
      script.onerror = function () {
        loading = null;
        reject(new Error('model-viewer could not be downloaded'));
      };
      document.head.appendChild(script);
    });

    return loading;
  }

  function releaseAll(keep) {
    var kept = [];
    for (var i = 0; i < objectUrls.length; i++) {
      if (objectUrls[i] === keep) {
        kept.push(objectUrls[i]);
      } else {
        URL.revokeObjectURL(objectUrls[i]);
      }
    }
    objectUrls = kept;
  }

  function element() {
    return document.querySelector('model-viewer');
  }

  /**
   * Points an element at a GLB.
   *
   * @param {HTMLElement} element the <model-viewer> created by Flutter
   * @param {Uint8Array} bytes the patched GLB
   * @param {string} background CSS colour for the stage
   */
  function attach(el, bytes, background, openKeys) {
    el.__wrapOpenKeys = Array.isArray(openKeys) ? openKeys.slice() : [];
    var blob = new Blob([bytes], { type: 'model/gltf-binary' });
    var url = URL.createObjectURL(blob);

    // Remember which materials got the wrap texture so live edits can swap
    // the image without reloading the model.
    el.__wrapMaterialNames = wrapMaterialNames(bytes);
    if (el.__wrapAnim) el.__wrapAnim.cache = {};
    resetLive();
    if (!el.__wrapLoadHooked) {
      el.__wrapLoadHooked = true;
      bindClickToggle(el);
      el.addEventListener('load', function () {
        restoreAnimations(el);
        if (live.pending && live.baseReady && !live.busy) {
          pumpLive();
        }
      });
    }

    el.setAttribute('camera-controls', '');
    el.setAttribute('disable-pan', '');
    el.setAttribute('touch-action', 'pan-y');
    el.setAttribute('interaction-prompt', 'none');
    el.setAttribute('shadow-intensity', '0.9');
    el.setAttribute('shadow-softness', '0.9');
    el.setAttribute('exposure', '1.9');
    el.setAttribute('tone-mapping', 'neutral');
    el.setAttribute('environment-image', 'neutral');
    el.setAttribute('field-of-view', '30deg');
    el.setAttribute('camera-orbit', DEFAULT_VIEW);
    el.setAttribute('min-camera-orbit', 'auto auto 35%');
    el.setAttribute('max-camera-orbit', 'auto auto 220%');
    el.setAttribute('auto-rotate-delay', '0');
    el.setAttribute('rotation-per-second', '12deg');
    el.setAttribute('alt', '3D preview of the vehicle wrap');
    el.style.width = '100%';
    el.style.height = '100%';
    el.style.backgroundColor = background || 'transparent';
    el.setAttribute('src', url);

    releaseAll(url);
  }

  /** Toggles the slow turntable rotation. */
  function setAutoRotate(on) {
    var el = element();
    if (!el) return false;
    if (on) {
      el.setAttribute('auto-rotate', '');
    } else {
      el.removeAttribute('auto-rotate');
    }
    return true;
  }

  /** Jumps to a named camera position. */
  function setView(name) {
    var el = element();
    if (!el) return false;
    var orbit = VIEWS[name] || DEFAULT_VIEW;
    el.fieldOfView = '30deg';
    el.cameraTarget = 'auto auto auto';
    el.cameraOrbit = orbit;
    if (el.jumpCameraToGoal) {
      el.jumpCameraToGoal();
    }
    return true;
  }

  /** Restores the default three-quarter view and stops auto-rotation. */
  function resetView() {
    var el = element();
    if (!el) return false;
    setAutoRotate(false);
    resetAnimations();
    return setView('three-quarter');
  }

  /**
   * Saves the current 3D view as a PNG through a browser download.
   *
   * Keeps the current camera, lighting and poster framing, so the result is
   * the picture the user is looking at instead of a second, unstyled render.
   *
   * @returns {Promise<boolean>} true when a file was offered for download
   */
  function saveImage(fileName) {
    var el = element();
    if (!el || !el.toBlob) return Promise.resolve(false);
    return el.toBlob({ mimeType: 'image/png' }).then(function (blob) {
      if (!blob) return false;
      var url = URL.createObjectURL(blob);
      var link = document.createElement('a');
      link.href = url;
      link.download = fileName || 'tesla-wrap-preview.png';
      document.body.appendChild(link);
      link.click();
      document.body.removeChild(link);
      setTimeout(function () { URL.revokeObjectURL(url); }, 2000);
      return true;
    }).catch(function () {
      return false;
    });
  }

  // -----------------------------------------------------------------
  // Animation (doors / trunk / frunk / charge port)
  // -----------------------------------------------------------------

  var OPEN_NAMES = {
    trunk: ['TrunkAnimation'],
    frunk: ['HoodAnimation'],
    charge: ['ChargeportAnimation', 'ChargeportGlobalAnimation'],
    doorsLeft: ['LFDoorAnimation', 'LRDoorAnimation', 'LFWindowAnimation', 'LRWindowAnimation', 'LFDoorMirrorAnimation'],
    doorsRight: ['RFDoorAnimation', 'RRDoorAnimation', 'RFWindowAnimation', 'RRWindowAnimation', 'RFDoorMirrorAnimation'],
    doors: ['LFDoorAnimation', 'LRDoorAnimation', 'RFDoorAnimation', 'RRDoorAnimation',
            'LFWindowAnimation', 'LRWindowAnimation', 'RFWindowAnimation', 'RRWindowAnimation',
            'LFDoorMirrorAnimation', 'RFDoorMirrorAnimation']
  };

  // Per-element animation state. State is kept per group (not per clip) so
  // trunk, hood, doors and charge port can be open at the same time: each
  // group remembers its own target and progress instead of resetting when
  // another group is selected.
  function animState(el) {
    if (!el.__wrapAnim) el.__wrapAnim = { groups: {}, cache: {} };
    if (!el.__wrapAnim.groups) el.__wrapAnim.groups = {};
    if (!el.__wrapAnim.cache) el.__wrapAnim.cache = {};
    return el.__wrapAnim;
  }

  function availableNames(el) {
    if (!el || !el.availableAnimations) return [];
    return el.availableAnimations.slice();
  }

  function hasAnim(el, name) {
    return availableNames(el).indexOf(name) >= 0;
  }

  function pickNames(el, key) {
    var wanted = OPEN_NAMES[key] || [key];
    var out = [];
    for (var i = 0; i < wanted.length; i++) {
      if (hasAnim(el, wanted[i])) out.push(wanted[i]);
    }
    // Model S/X ship a corrupt-looking ChargeportGlobalAnimation alongside
    // the working local clip; prefer the local clip when present.
    if (key === 'charge' && out.indexOf('ChargeportAnimation') >= 0) {
      out = out.filter(function (n) { return n !== 'ChargeportGlobalAnimation'; });
    }
    // Model X falcon doors ship both a combined clip and split Top/Bottom
    // clips targeting the same nodes. Use the combined clip when present so
    // the two sets never fight over the same transforms.
    if (key === 'doorsLeft' || key === 'doors') {
      if (hasAnim(el, 'LRDoorAnimationComplete')) {
        if (out.indexOf('LRDoorAnimationComplete') < 0) out.push('LRDoorAnimationComplete');
        if (out.indexOf('LRDoorSensorAnimation') < 0 && hasAnim(el, 'LRDoorSensorAnimation')) out.push('LRDoorSensorAnimation');
      } else {
        ['LRDoorAnimationTop', 'LRDoorAnimationBottom', 'LRDoorSensorAnimation'].forEach(function (n) {
          if (hasAnim(el, n) && out.indexOf(n) < 0) out.push(n);
        });
      }
    }
    if (key === 'doorsRight' || key === 'doors') {
      if (hasAnim(el, 'RRDoorAnimationComplete')) {
        if (out.indexOf('RRDoorAnimationComplete') < 0) out.push('RRDoorAnimationComplete');
        if (out.indexOf('RRDoorSensorAnimation') < 0 && hasAnim(el, 'RRDoorSensorAnimation')) out.push('RRDoorSensorAnimation');
      } else {
        ['RRDoorAnimationTop', 'RRDoorAnimationBottom', 'RRDoorSensorAnimation'].forEach(function (n) {
          if (hasAnim(el, n) && out.indexOf(n) < 0) out.push(n);
        });
      }
    }
    return out;
  }

  /**
   * Finds model-viewer's internal Three scene.
   *
   * model-viewer keeps it behind a private symbol. We only use it to evaluate
   * the GLB's animation tracks directly: its public animationName API allows
   * one clip at a time, which made a second part close the first one.
   */
  function viewerScene(el) {
    if (!el) return null;
    if (el.__wrapScene) return el.__wrapScene;
    var symbols = Object.getOwnPropertySymbols(el);
    for (var i = 0; i < symbols.length; i++) {
      var value;
      try { value = el[symbols[i]]; } catch (e) { continue; }
      if (value && value.isObject3D && Array.isArray(value.mixers) && value.animations) {
        el.__wrapScene = value;
        return value;
      }
    }
    return null;
  }

  /** The node whose charge-port door can be animated directly if the model
   *  ships no usable charge clip (Cybertruck, 2020-2024 Model Y). */
  function chargeCapNode(el) {
    var scene = viewerScene(el);
    if (!scene || !scene.getObjectByName) return null;
    return scene.getObjectByName('Charge_Cap_Spatial') || null;
  }

  /**
   * Synthesises a charge-door rotation for models whose source data has no
   * usable charge clip (Cybertruck has none at all; Model Y 2020-2024 ships a
   * mislabelled clip that targets the rear-right window instead).
   *
   * Model 3/Y charge caps hinge around local X; the Cybertruck flap hinges
   * vertically around local Y. Both swing ~85 degrees outward.
   */
  function syntheticChargeEntry(scene, node) {
    var q = node.quaternion;
    var rest = node.__wrapRestQuat;
    if (!rest && q && q.toArray) {
      rest = q.toArray();
      node.__wrapRestQuat = rest.slice();
    }
    if (!rest) {
      rest = [
        (q && q.x) || 0, (q && q.y) || 0, (q && q.z) || 0,
        q && q.w != null ? q.w : 1,
      ];
      node.__wrapRestQuat = rest.slice();
    }
    var cybertruck = !!(scene.getObjectByName && scene.getObjectByName('Cybertruck'));
    var axis = cybertruck ? [0, 1, 0] : [1, 0, 0];
    var angle = 85 * Math.PI / 180;
    var duration = 1.2;
    return {
      node: node,
      prop: 'quaternion',
      duration: duration,
      interpolant: {
        evaluate: function (t) {
          var p = Math.max(0, Math.min(1, t / duration));
          var a = angle * p;
          var s = Math.sin(a / 2);
          var c = Math.cos(a / 2);
          var x = rest[0], y = rest[1], z = rest[2], w = rest[3];
          return [
            w * axis[0] * s + x * c + y * axis[2] * s - z * axis[1] * s,
            w * axis[1] * s - x * axis[2] * s + y * c + z * axis[0] * s,
            w * axis[2] * s + x * axis[1] * s - y * axis[0] * s + z * c,
            w * c - x * axis[0] * s - y * axis[1] * s - z * axis[2] * s,
          ];
        },
      },
    };
  }

  /** Builds (and caches) the track list and duration of one animation group. */
  function groupData(el, key) {
    var st = animState(el);
    if (st.cache[key]) return st.cache[key];
    var names = pickNames(el, key);
    var scene = viewerScene(el);
    var entries = [];
    var seen = {};
    var duration = 0;
    if (scene && scene.animations) {
      var byName = {};
      for (var c = 0; c < scene.animations.length; c++) {
        byName[scene.animations[c].name] = scene.animations[c];
      }
      for (var i = 0; i < names.length; i++) {
        var clip = byName[names[i]];
        if (!clip) continue;
        var clipDur = clip.duration > 0 ? clip.duration : 1.5;
        var tracks = clip.tracks || [];
        for (var t = 0; t < tracks.length; t++) {
          var track = tracks[t];
          if (seen[track.name]) continue;
          var dot = track.name.lastIndexOf('.');
          if (dot <= 0) continue;
          var nodeName = track.name.slice(0, dot);
          // A few official models mislabel unrelated clips as
          // ChargeportAnimation (Model Y 2020-2024 targets the rear-right
          // window). Only charge/cap/port nodes may drive the charge group.
          if (key === 'charge' && !/charge/i.test(nodeName)) continue;
          var prop = track.name.slice(dot + 1);
          var node = scene.getObjectByName(nodeName);
          if (!node) continue;
          // Single-keyframe tracks don't animate; some models ship broken
          // 1-key constant pose tracks (e.g. Y-Long charge spatial) that
          // would pin the node to a wrong orientation.
          if (!track.times || track.times.length < 2) continue;
          var interpolant = null;
          try { interpolant = track.createInterpolant(); } catch (e) { interpolant = null; }
          if (!interpolant) continue;
          seen[track.name] = true;
          if (clipDur > duration) duration = clipDur;
          entries.push({
            node: node,
            prop: prop,
            interpolant: interpolant,
            duration: clipDur
          });
        }
      }
    }
    if (key === 'charge' && entries.length === 0 && scene) {
      var cap = chargeCapNode(el);
      if (cap) {
        var synthetic = syntheticChargeEntry(scene, cap);
        entries.push(synthetic);
        if (synthetic.duration > duration) duration = synthetic.duration;
      }
    }
    var data = { names: names, entries: entries, duration: duration || 1.5 };
    st.cache[key] = data;
    return data;
  }

  /** Applies one group pose at [progress] in 0..1 directly to the scene nodes. */
  function applyGroup(el, key, progress) {
    var data = groupData(el, key);
    var p = Math.max(0, Math.min(1, progress));
    for (var i = 0; i < data.entries.length; i++) {
      var entry = data.entries[i];
      try {
        var value = entry.interpolant.evaluate(p * entry.duration);
        var node = entry.node;
        if (entry.prop === 'quaternion') {
          node.quaternion.fromArray(value);
        } else if (entry.prop === 'position' || entry.prop === 'translation') {
          node.position.fromArray(value);
        } else if (entry.prop === 'scale') {
          node.scale.fromArray(value);
        } else if (entry.prop === 'rotation') {
          node.rotation.fromArray(value);
        }
      } catch (e) {
        // A malformed track should not stop the other parts from animating.
      }
    }
  }

  function queueSceneRender(el) {
    var scene = viewerScene(el);
    if (scene && scene.queueRender) scene.queueRender();
  }

  /**
   * Re-applies remembered group poses after a new GLB is attached (wrap
   * changes and vehicle reloads reset the scene to its closed bind pose).
   */
  function stopAnimTimer(el) {
    if (el.__wrapAnimRaf) {
      cancelAnimationFrame(el.__wrapAnimRaf);
      el.__wrapAnimRaf = 0;
    }
    if (el.__wrapAnimTimer) {
      clearInterval(el.__wrapAnimTimer);
      el.__wrapAnimTimer = null;
    }
  }

  function restoreAnimations(el) {
    stopAnimTimer(el);
    var st = animState(el);
    st.cache = {};
    var wanted = Array.isArray(el.__wrapOpenKeys) ? el.__wrapOpenKeys : [];
    // Keep model-viewer's own single-clip mixer paused; this module owns the
    // pose through the same tracks so multiple parts can stay open together.
    try { if (el.pause) el.pause(); } catch (e) {}
    // Capture rest quaternions for charge-cap nodes before any restore pose
    // is applied, so synthetic fallback never bakes an open pose as "rest".
    var cap = chargeCapNode(el);
    if (cap && cap.quaternion && cap.quaternion.toArray && !cap.__wrapRestQuat) {
      cap.__wrapRestQuat = cap.quaternion.toArray();
    }
    for (var key in st.groups) {
      if (!Object.prototype.hasOwnProperty.call(st.groups, key)) continue;
      if (wanted.indexOf(key) < 0) {
        var old = st.groups[key];
        old.open = false;
        old.target = 0;
        old.progress = 0;
        old.active = false;
      }
    }
    for (var i = 0; i < wanted.length; i++) {
      var k = wanted[i];
      var g = st.groups[k];
      if (!g) {
        g = { open: true, target: 1, progress: 0, active: false };
        st.groups[k] = g;
      } else {
        g.open = true;
        g.target = 1;
        g.progress = 0;
        g.active = false;
      }
    }
    for (var key in st.groups) {
      if (!Object.prototype.hasOwnProperty.call(st.groups, key)) continue;
      var group = st.groups[key];
      group.progress = group.target || 0;
      group.active = false;
      applyGroup(el, key, group.progress);
    }
    queueSceneRender(el);
  }

  /** Closes every open part (camera RESET clears the toolbar highlights). */
  function resetAnimations() {
    var el = element();
    if (!el) return false;
    stopAnimTimer(el);
    var st = animState(el);
    el.__wrapOpenKeys = [];
    for (var key in st.groups) {
      if (!Object.prototype.hasOwnProperty.call(st.groups, key)) continue;
      var g = st.groups[key];
      g.open = false;
      g.target = 0;
      g.progress = 0;
      g.active = false;
      applyGroup(el, key, 0);
    }
    queueSceneRender(el);
    return true;
  }

  /** Advances every active group independently, frame by frame. */
  function startAnimLoop(el) {
    if (el.__wrapAnimRaf || el.__wrapAnimTimer) return;
    var clock = function () {
      return (window.performance && performance.now) ? performance.now() : Date.now();
    };
    var last = clock();
    var step = function () {
      var st = el.__wrapAnim;
      if (!st) { stopAnimTimer(el); return; }
      var t = clock();
      var dt = (t - last) / 1000;
      last = t;
      if (!isFinite(dt) || dt < 0) dt = 0;
      if (dt > 0.05) dt = 0.05;
      var active = false;
      for (var key in st.groups) {
        if (!Object.prototype.hasOwnProperty.call(st.groups, key)) continue;
        var g = st.groups[key];
        if (!g.active) continue;
        var data = groupData(el, key);
        var delta = dt / Math.max(0.1, data.duration);
        if (g.progress < g.target) {
          g.progress = Math.min(g.target, g.progress + delta);
        } else if (g.progress > g.target) {
          g.progress = Math.max(g.target, g.progress - delta);
        }
        if (Math.abs(g.progress - g.target) < 1e-4) {
          g.progress = g.target;
          g.active = false;
        } else {
          active = true;
        }
        applyGroup(el, key, g.progress);
      }
      queueSceneRender(el);
      if (active) {
        if (el.__wrapAnimRaf) {
          el.__wrapAnimRaf = requestAnimationFrame(step);
        } else {
          el.__wrapAnimTimer = setInterval(step, 33);
        }
      } else {
        stopAnimTimer(el);
      }
    };
    if (typeof requestAnimationFrame === 'function') {
      el.__wrapAnimRaf = requestAnimationFrame(step);
    } else {
      el.__wrapAnimTimer = setInterval(step, 33);
    }
  }

  /**
   * Toggles a named animation group (trunk/frunk/doorsLeft/doorsRight/doors/charge).
   *
   * Each group has its own progress, so opening the trunk and then a door
   * leaves the trunk open; toggling a part mid-flight reverses from its
   * current position instead of jumping back to 0.
   */
  function toggleAnimation(key) {
    var el = element();
    if (!el || !el.loaded) return { ok: false, reason: 'not-loaded' };
    var names = pickNames(el, key);
    var syntheticCharge = key === 'charge' && !!chargeCapNode(el);
    if (!names.length && !syntheticCharge) {
      return { ok: false, reason: 'missing', names: [] };
    }
    var st = animState(el);
    var g = st.groups[key];
    if (!g) {
      g = { open: false, target: 0, progress: 0, active: false };
      st.groups[key] = g;
    }
    g.open = !g.open;
    g.target = g.open ? 1 : 0;
    var openKeys = [];
    for (var k in st.groups) {
      if (Object.prototype.hasOwnProperty.call(st.groups, k) && st.groups[k].open) openKeys.push(k);
    }
    el.__wrapOpenKeys = openKeys;
    if (Math.abs(g.progress - g.target) < 1e-4) {
      g.progress = g.target;
      g.active = false;
      applyGroup(el, key, g.progress);
      queueSceneRender(el);
    } else {
      g.active = true;
      startAnimLoop(el);
    }
    return { ok: true, open: g.open, names: names };
  }

  /** Returns animation capability/state for the loaded model. */
  function animationInfo() {
    var el = element();
    if (!el || !el.loaded) return { loaded: false, available: [], open: {} };
    var st = animState(el);
    var available = availableNames(el);
    var open = {};
    for (var key in st.groups) {
      if (!Object.prototype.hasOwnProperty.call(st.groups, key)) continue;
      open[key] = !!st.groups[key].open;
    }
    return {
      loaded: true,
      available: available,
      open: open,
      can: {
        trunk: pickNames(el, 'trunk').length > 0,
        frunk: pickNames(el, 'frunk').length > 0,
        doorsLeft: pickNames(el, 'doorsLeft').length > 0,
        doorsRight: pickNames(el, 'doorsRight').length > 0,
        charge: pickNames(el, 'charge').length > 0 || !!chargeCapNode(el)
      }
    };
  }

  function hitAnimationKey(el, clientX, clientY) {
    try {
      var rect = el.getBoundingClientRect();
      var x = clientX - rect.left;
      var y = clientY - rect.top;
      // materialFromPoint gives us the material name under the pointer.
      var mat = el.materialFromPoint ? el.materialFromPoint(x, y) : null;
      var mname = (mat && mat.name ? mat.name : '').toLowerCase();
      // surfaceFromPoint gives a stable primitive string; use it as fallback.
      var surf = '';
      try { surf = (el.surfaceFromPoint ? el.surfaceFromPoint(x, y) : '') || ''; } catch (e2) {}
      var s = (mname + ' ' + surf).toLowerCase();

      // Prefer explicit material/node hints first.
      if (s.indexOf('trunk') >= 0 || s.indexOf('tailgate') >= 0 || s.indexOf('boot') >= 0) return 'trunk';
      if (s.indexOf('hood') >= 0 || s.indexOf('frunk') >= 0) return 'frunk';
      if (s.indexOf('charge') >= 0) return 'charge';
      if (s.indexOf('door_lf') >= 0 || s.indexOf('door_lr') >= 0 || s.indexOf('window_l') >= 0) return 'doorsLeft';
      if (s.indexOf('door_rf') >= 0 || s.indexOf('door_rr') >= 0 || s.indexOf('window_r') >= 0) return 'doorsRight';
      if (s.indexOf('door') >= 0) return (x < rect.width / 2) ? 'doorsLeft' : 'doorsRight';

      // Heuristic fallback by hit position when names are not exposed.
      var nx = (x / Math.max(1, rect.width));
      var ny = (y / Math.max(1, rect.height));
      // rear area
      if (nx < 0.28 && ny > 0.30 && ny < 0.78) return pickNames(el, 'trunk').length ? 'trunk' : null;
      // front hood area
      if (nx > 0.72 && ny > 0.28 && ny < 0.70) return pickNames(el, 'frunk').length ? 'frunk' : null;
      // side doors
      if (ny > 0.25 && ny < 0.78 && nx > 0.28 && nx < 0.72) return (y < rect.height * 0.52) ? 'doorsLeft' : 'doorsRight';
      return null;
    } catch (e) {
      return null;
    }
  }

  function bindClickToggle(el) {
    if (el.__wrapClickBound) return;
    el.__wrapClickBound = true;
    try { el.loop = false; el.removeAttribute('loop'); el.autoplay = false; el.removeAttribute('autoplay'); } catch (e) {}
    var down = null;
    el.addEventListener('pointerdown', function (ev) {
      down = {x: ev.clientX, y: ev.clientY, t: Date.now()};
    }, true);
    el.addEventListener('pointerup', function (ev) {
      if (!down) return;
      var dx = ev.clientX - down.x;
      var dy = ev.clientY - down.y;
      var dt = Date.now() - down.t;
      var moved = Math.sqrt(dx * dx + dy * dy);
      down = null;
      // Ignore drags/orbit gestures; treat only quick taps as clicks.
      if (moved > 8 || dt > 700) return;
      var key = hitAnimationKey(el, ev.clientX, ev.clientY);
      if (!key) return;
      var result = toggleAnimation(key);
      // Expose last action for Flutter polling/debug.
      el.__wrapLastAnim = { key: key, result: result, at: Date.now() };
      el.dispatchEvent(new CustomEvent('wrap-animation', { detail: { key: key, result: result } }));
    }, true);
  }

  window.studioViewer = {
    load: load,
    attach: attach,
    setLiveBase: setLiveBase,
    hasLiveBase: hasLiveBase,
    updateLive: updateLive,
    setAutoRotate: setAutoRotate,
    setView: setView,
    resetView: resetView,
    saveImage: saveImage,
    toggleAnimation: toggleAnimation,
    resetAnimations: resetAnimations,
    animationInfo: animationInfo
  };
})();
