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
    var queue = new Int32Array(total);
    var head = 0;
    var tail = 0;
    var opaque = 0;
    for (var i = 0; i < total; i++) {
      if (data[i * 4 + 3] > 8) {
        filled[i] = 1;
        queue[tail++] = i;
        opaque++;
      }
    }
    if (!opaque) {
      for (var k = 0; k < total; k++) data[k * 4 + 3] = 255;
      return;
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
        if (!filled[n]) { filled[n] = 1; ni = n * 4; data[ni] = r; data[ni + 1] = g; data[ni + 2] = b; data[ni + 3] = 255; queue[tail++] = n; }
      }
      if (x > 0) {
        n = index - 1;
        if (!filled[n]) { filled[n] = 1; ni = n * 4; data[ni] = r; data[ni + 1] = g; data[ni + 2] = b; data[ni + 3] = 255; queue[tail++] = n; }
      }
      if (y + 1 < h) {
        n = index + w;
        if (!filled[n]) { filled[n] = 1; ni = n * 4; data[ni] = r; data[ni + 1] = g; data[ni + 2] = b; data[ni + 3] = 255; queue[tail++] = n; }
      }
      if (y > 0) {
        n = index - w;
        if (!filled[n]) { filled[n] = 1; ni = n * 4; data[ni] = r; data[ni + 1] = g; data[ni + 2] = b; data[ni + 3] = 255; queue[tail++] = n; }
      }
    }
    for (var j = 0; j < total; j++) data[j * 4 + 3] = 255;
  }

  /**
   * Decodes the design PNG, fills its transparent gaps and keeps the result as
   * the live base canvas. Resolves with 1 on success, 0 on failure.
   */
  function setLiveBase(bytes, width, height) {
    var token = ++live.token;
    live.baseReady = false;
    live.base = null;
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
      fillGaps(imageData.data, w, h);
      ctx.putImageData(imageData, 0, 0);
      live.base = canvas;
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
      if (!layer || layer.type !== 'image' || !layer.src) continue;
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
        ctx.save();
        ctx.font = 'bold ' + size + 'px Arial, Helvetica, sans-serif';
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.fillStyle = cssColor(layer.color === undefined ? 0xffffffff : layer.color, opacity);
        ctx.fillText(layer.text || '', (layer.x === undefined ? 0.5 : layer.x) * w, (layer.y === undefined ? 0.5 : layer.y) * h);
        ctx.restore();
      } else if (layer.type === 'image') {
        var src = live.images[layer.id];
        if (!src) continue;
        var tw = Math.max(1, (layer.scale || 0.3) * w);
        var th = src.height * tw / src.width;
        ctx.save();
        ctx.globalAlpha = opacity;
        ctx.drawImage(src, (layer.x === undefined ? 0.5 : layer.x) * w - tw / 2, (layer.y === undefined ? 0.5 : layer.y) * h - th / 2, tw, th);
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
      drawLayers(ctx, layers, w, h);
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
  function attach(el, bytes, background) {
    var blob = new Blob([bytes], { type: 'model/gltf-binary' });
    var url = URL.createObjectURL(blob);

    // Remember which materials got the wrap texture so live edits can swap
    // the image without reloading the model.
    el.__wrapMaterialNames = wrapMaterialNames(bytes);
    resetLive();
    if (!el.__wrapLoadHooked) {
      el.__wrapLoadHooked = true;
      bindClickToggle(el);
      el.addEventListener('load', function () {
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

  // Per-element animation open/close state.
  function animState(el) {
    if (!el.__wrapAnim) el.__wrapAnim = {open: {}};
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
    // Model X falcon doors use split/complete names.
    if (key === 'doorsLeft' || key === 'doors') {
      ['LRDoorAnimationComplete','LRDoorAnimationTop','LRDoorAnimationBottom','LRDoorSensorAnimation'].forEach(function(n){ if (hasAnim(el,n) && out.indexOf(n)<0) out.push(n); });
    }
    if (key === 'doorsRight' || key === 'doors') {
      ['RRDoorAnimationComplete','RRDoorAnimationTop','RRDoorAnimationBottom','RRDoorSensorAnimation'].forEach(function(n){ if (hasAnim(el,n) && out.indexOf(n)<0) out.push(n); });
    }
    return out;
  }

  function setAnimationAtEnd(el, name, open) {
    try {
      el.animationName = name;
      el.loop = false;
      try { el.removeAttribute('loop'); } catch(e) {}
      el.timeScale = 1;
      // Jump to end state without playing.
      var dur = el.duration || 1;
      el.currentTime = open ? dur : 0;
      el.pause();
    } catch (e) {}
  }

  function playOnce(el, name, open, onDone) {
    try {
      el.animationName = name;
      el.loop = false;
      el.autoplay = false;
      try { el.removeAttribute('loop'); el.removeAttribute('autoplay'); } catch(e) {}
      var dur = el.duration || 1;
      if (!dur || !isFinite(dur) || dur <= 0) dur = 1;
      var from = open ? 0 : dur;
      var to = open ? dur : 0;
      var direction = open ? 1 : -1;
      el.timeScale = 1;
      el.currentTime = from;
      var token = (el.__animToken = (el.__animToken || 0) + 1);
      var finished = false;
      var finish = function () {
        if (finished || el.__animToken !== token) return;
        finished = true;
        try {
          if (el.__animTimer) { clearInterval(el.__animTimer); el.__animTimer = null; }
          el.pause();
          el.timeScale = 1;
          el.currentTime = to;
        } catch (e) {}
        el.removeEventListener('finished', onFinished);
        if (onDone) onDone();
      };
      var onFinished = function () { finish(); };
      el.addEventListener('finished', onFinished);

      // Manual stepper: model-viewer only exposes one active animationName and
      // headless/slow contexts may not advance rAF reliably. Stepping currentTime
      // is deterministic and guarantees we stop exactly at the end.
      var start = Date.now();
      var msTotal = Math.max(250, dur * 1000);
      if (el.__animTimer) { clearInterval(el.__animTimer); el.__animTimer = null; }
      // Try native play too (smooth in real browser), but don't depend on it.
      try { el.play(); } catch (e) {}
      el.__animTimer = setInterval(function () {
        if (finished || el.__animToken !== token) { clearInterval(el.__animTimer); el.__animTimer = null; return; }
        var t = Math.min(1, (Date.now() - start) / msTotal);
        var v = from + (to - from) * t;
        try { el.currentTime = v; } catch (e) {}
        if (t >= 1) finish();
      }, 32);
      // Hard safety stop.
      setTimeout(finish, msTotal + 200);
    } catch (e) { if (onDone) onDone(); }
  }

  /**
   * Toggles a named animation group (trunk/frunk/doorsLeft/doorsRight/doors/charge).
   * Plays the clip forward to open, backward to close. Only one animationName can
   * play at a time in model-viewer, so we animate primary clips sequentially and
   * snap secondary clips (windows/mirrors) to the end state.
   */
  function toggleAnimation(key) {
    var el = element();
    if (!el || !el.loaded) return { ok: false, reason: 'not-loaded' };
    var names = pickNames(el, key);
    if (!names.length) return { ok: false, reason: 'missing', names: [] };
    var st = animState(el);
    var open = !st.open[key];
    st.open[key] = open;

    // Split into primary (doors/hood/trunk/charge body motion) and secondary (windows/mirrors).
    var primary = [];
    var secondary = [];
    for (var i = 0; i < names.length; i++) {
      var n = names[i];
      if (/Window|Mirror|Sensor|Wiper/i.test(n)) secondary.push(n);
      else primary.push(n);
    }
    if (!primary.length) primary = names.slice();
    // Snap secondary animations to final state immediately.
    for (var j = 0; j < secondary.length; j++) setAnimationAtEnd(el, secondary[j], open);

    // Play primary animations sequentially.
    var idx = 0;
    var step = function () {
      if (idx >= primary.length) return;
      var name = primary[idx++];
      playOnce(el, name, open, step);
    };
    // If we snapped only (no primary distinct), still snap primaries.
    if (primary.length === 0) {
      for (var k = 0; k < names.length; k++) setAnimationAtEnd(el, names[k], open);
    } else {
      step();
    }
    return { ok: true, open: open, names: names };
  }

  /** Returns animation capability/state for the loaded model. */
  function animationInfo() {
    var el = element();
    if (!el || !el.loaded) return { loaded: false, available: [], open: {} };
    var st = animState(el);
    var available = availableNames(el);
    return {
      loaded: true,
      available: available,
      open: st.open || {},
      can: {
        trunk: pickNames(el, 'trunk').length > 0,
        frunk: pickNames(el, 'frunk').length > 0,
        doorsLeft: pickNames(el, 'doorsLeft').length > 0,
        doorsRight: pickNames(el, 'doorsRight').length > 0,
        charge: pickNames(el, 'charge').length > 0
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
    animationInfo: animationInfo
  };
})();
