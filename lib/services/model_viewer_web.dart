import 'dart:js_interop';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// Whether the platform can embed the `<model-viewer>` 3D element.
const bool viewerPlatformSupportsModel = true;

@JS('studioViewer.load')
external JSPromise<JSAny?> _loadViewer();

@JS('studioViewer.attach')
external void _attach(
  JSAny element,
  JSUint8Array bytes,
  JSString background,
  JSArray<JSString> openParts,
);

@JS('studioViewer.setAutoRotate')
external JSBoolean _setAutoRotate(JSBoolean on);

@JS('studioViewer.setView')
external JSBoolean _setView(JSString name);

@JS('studioViewer.resetView')
external JSBoolean _resetView();

@JS('studioViewer.saveImage')
external JSPromise<JSBoolean> _saveImage(JSString fileName);

@JS('studioViewer.setLiveBase')
external JSPromise<JSNumber> _setLiveBase(
  JSUint8Array bytes,
  JSNumber width,
  JSNumber height,
);

@JS('studioViewer.hasLiveBase')
external JSBoolean _hasLiveBase();

@JS('studioViewer.updateLive')
external JSBoolean _updateLive(JSString payload);

@JS('studioViewer.toggleAnimation')
external JSAny? _toggleAnimation(JSString key);

@JS('studioViewer.animationInfo')
external JSAny? _animationInfo();

Future<void>? _viewerLoad;

/// Toggles an animation group (trunk/frunk/doorsLeft/doorsRight/doors/charge).
Map<String, dynamic>? toggleViewerAnimation(String key) {
  try {
    final result = _toggleAnimation(key.toJS);
    if (result == null) return null;
    final dart = result.dartify();
    if (dart is Map) return Map<String, dynamic>.from(dart);
    return {'raw': dart};
  } on Object {
    return null;
  }
}

/// Returns available animations/capabilities for the loaded 3D model.
Map<String, dynamic>? viewerAnimationInfo() {
  try {
    final result = _animationInfo();
    if (result == null) return null;
    final dart = result.dartify();
    if (dart is Map) return Map<String, dynamic>.from(dart);
    return {'raw': dart};
  } on Object {
    return null;
  }
}

/// Downloads the viewer bundle if it is not there yet.
///
/// The future is memoized: every `VehicleViewer` rebuild used to call the
/// loader afresh and hand its `FutureBuilder` a new future, which sent the
/// builder back to its waiting state, tore down the `<model-viewer>` platform
/// view and reloaded the model (resetting the camera) on every toolbar tap.
Future<void> _ensureViewer() => _viewerLoad ??= _loadViewer().toDart;

/// Turns the slow turntable rotation on or off.
bool setViewerAutoRotate(bool on) => _setAutoRotate(on.toJS).toDart;

/// Moves the camera to a named view (`three-quarter`, `front`, `side`, ...).
bool setViewerView(String name) => _setView(name.toJS).toDart;

/// Restores the default view and stops auto-rotation.
bool resetViewerView() => _resetView().toDart;

/// Decodes [bytes] into the live base canvas (gaps filled), ready for layer
/// updates. Returns 1 on success, 0 when there is no viewer.
Future<int> setViewerLiveBase(Uint8List bytes, int width, int height) async {
  try {
    final result = await _setLiveBase(
      bytes.toJS,
      width.toJS,
      height.toJS,
    ).toDart;
    return result.toDartInt;
  } on Object {
    return 0;
  }
}

/// Whether the live base canvas exists for the current viewer instance.
bool hasViewerLiveBase() {
  try {
    return _hasLiveBase().toDart;
  } on Object {
    return false;
  }
}

/// Paints the layer payload (JSON) onto the live canvas and swaps the texture.
///
/// Fire and forget: `viewer.js` coalesces bursts and keeps only the newest
/// stack while a texture upload is in flight.
bool updateViewerLive(String payload) {
  try {
    return _updateLive(payload.toJS).toDart;
  } on Object {
    return false;
  }
}

/// Saves the current 3D view as a PNG download.
Future<bool> saveViewerImage(String fileName) async {
  try {
    return (await _saveImage(fileName.toJS).toDart).toDart;
  } on Object {
    return false;
  }
}

/// Builds the 3D view with the `<model-viewer>` web component.
///
/// The element is created by the browser, because a custom element cannot be
/// instantiated from Dart, and `web/viewer.js` hands it the model through an
/// object URL. The first frame waits for the viewer bundle, which is fetched
/// on demand rather than shipped in `index.html`.
Widget buildModelViewer({
  required Uint8List modelBytes,
  double? height,
  Set<String> openParts = const <String>{},
}) {
  return _ModelViewer(
    modelBytes: modelBytes,
    height: height,
    openParts: openParts,
  );
}

class _ModelViewer extends StatefulWidget {
  const _ModelViewer({
    required this.modelBytes,
    this.height,
    this.openParts = const <String>{},
  });

  final Uint8List modelBytes;
  final double? height;
  final Set<String> openParts;

  @override
  State<_ModelViewer> createState() => _ModelViewerState();
}

class _ModelViewerState extends State<_ModelViewer> {
  /// Created once for this mounted viewer, so ordinary rebuilds (camera
  /// presets, auto-rotate, saving the image) keep the same `FutureBuilder`
  /// result and the same `<model-viewer>` platform view alive.
  late final Future<void> _ready = _ensureViewer();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: FutureBuilder<void>(
        future: _ready,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(
              child: Text(
                'The 3D viewer could not be loaded. Check your connection.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white38, fontSize: 12),
              ),
            );
          }
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(
              child: CircularProgressIndicator(strokeWidth: 2),
            );
          }
          return HtmlElementView.fromTagName(
            tagName: 'model-viewer',
            onElementCreated: (Object element) {
              // `is` on a JS interop type is not platform-consistent; `isA`
              // asks the browser instead.
              if (element.isA<JSObject>()) {
                _attach(
                  element as JSObject,
                  widget.modelBytes.toJS,
                  'transparent'.toJS,
                  widget.openParts.map((key) => key.toJS).toList().toJS,
                );
              }
            },
          );
        },
      ),
    );
  }
}
