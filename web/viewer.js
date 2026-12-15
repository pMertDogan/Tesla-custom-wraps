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

  window.studioViewer = {
    load: load,
    attach: attach,
    setAutoRotate: setAutoRotate,
    setView: setView,
    resetView: resetView,
    saveImage: saveImage
  };
})();
