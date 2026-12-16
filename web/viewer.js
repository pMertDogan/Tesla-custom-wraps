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
  var pendingWrap = null;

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
    pendingWrap = null;
    if (!el.__wrapLoadHooked) {
      el.__wrapLoadHooked = true;
      el.addEventListener('load', function () {
        if (pendingWrap) {
          var latest = pendingWrap;
          pendingWrap = null;
          applyWrap(latest);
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
   * Swaps the wrap texture of the loaded model in place.
   *
   * Used while the user draws or edits layers so the 3D preview updates
   * live without reloading the GLB or resetting the camera. When the model
   * is not loaded yet the bytes are queued and applied on the next `load`
   * event.
   *
   * @param {Uint8Array} bytes PNG of the composed wrap texture
   * @returns {Promise<number>} number of materials updated, -1 if queued
   */
  function applyWrap(bytes) {
    var el = element();
    if (!el) return Promise.resolve(0);
    if (!el.model || !el.loaded) {
      pendingWrap = bytes;
      return Promise.resolve(-1);
    }
    if (typeof el.createTexture !== 'function') return Promise.resolve(0);

    var url = URL.createObjectURL(new Blob([bytes], { type: 'image/png' }));
    // Official Scene Graph API: createTexture wraps the PNG into a texture the
    // material wrapper can bind to every correlated three.js material.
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
      setTimeout(function () { URL.revokeObjectURL(url); }, 10000);
      return updated;
    }).catch(function () {
      URL.revokeObjectURL(url);
      return 0;
    });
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

  window.studioViewer = {
    load: load,
    attach: attach,
    applyWrap: applyWrap,
    setAutoRotate: setAutoRotate,
    setView: setView,
    resetView: resetView,
    saveImage: saveImage
  };
})();
