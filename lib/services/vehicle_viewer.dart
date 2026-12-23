import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;

import '../models/tesla_model.dart';
import '../models/wrap_layer.dart';
import 'glb_texture_patch.dart';
import 'wrap_compositor.dart';
import 'wrap_texture.dart';
import 'model_viewer_stub.dart'
    if (dart.library.js_interop) 'model_viewer_web.dart';

/// Builds the URL the 3D view loads the vehicle model from.
///
/// The compressed models live in `web/models/v4/` (versioned path:
/// the unversioned URL shipped with an `immutable` cache header, which
/// pinned the broken red-glass GLBs in browsers for a year) rather than in the asset
/// bundle: the originals are 71 MB, the compressed set is 19 MB, and only the
/// browser build has a viewer. Every platform reaches them through the same
/// relative URL.
String? vehicleModelUrl(TeslaModel model) {
  final path = model.glbPath;
  if (path == null || path.isEmpty) return null;
  return 'models/v4/${path.split('/').last}';
}

/// Whether this build can embed the 3D viewer at all.
///
/// The viewer is a `<model-viewer>` element, so it needs the web build. The
/// mobile and desktop builds keep the reference render and say so instead of
/// showing an empty box.
bool get has3dViewer => viewerPlatformSupportsModel;

/// Turns the turntable rotation of the 3D preview on or off.
bool setVehicleViewerAutoRotate(bool on) => setViewerAutoRotate(on);

/// Moves the 3D camera to a named view (`three-quarter`, `front`, `side`, ...).
bool setVehicleViewerPreset(String name) => setViewerView(name);

/// Restores the default 3D camera view and stops auto-rotation.
bool resetVehicleViewer() => resetViewerView();

/// Saves the current 3D view as a PNG download.
Future<bool> saveVehicleViewerImage(String name) => saveViewerImage(name);

/// Prepares the live base texture (decoded, gaps filled) in the browser.
Future<bool> setVehicleViewerBase(Uint8List png, int width, int height) async =>
    await setViewerLiveBase(png, width, height) > 0;

/// Whether the browser already holds the live base texture.
bool hasVehicleViewerBase() => hasViewerLiveBase();

/// Repaints and uploads the live wrap texture from a JSON layer payload.
bool updateVehicleViewerLive(String payload) => updateViewerLive(payload);

/// Toggles a 3D animation group (trunk/frunk/doorsLeft/doorsRight/doors/charge).
Map<String, dynamic>? toggleVehicleViewerAnimation(String key) =>
    toggleViewerAnimation(key);

/// Animation availability/state for the active 3D model.
Map<String, dynamic>? vehicleViewerAnimationInfo() => viewerAnimationInfo();

/// Bakes [layers] into [base] at the vehicle's template resolution.
///
/// The 3D texture and the exported PNG have to share the template's aspect
/// ratio. Resizing to a fixed square stretches non-square UV atlases and puts
/// the artwork on the wrong panels.
Uint8List? composeVehicleTexture({
  required TeslaModel vehicle,
  required Uint8List base,
  required List<WrapLayer> layers,
  Map<String, Uint8List> stickerAssets = const <String, Uint8List>{},
}) {
  return WrapCompositor.composite(
    base: base,
    layers: layers,
    width: vehicle.templateWidth,
    height: vehicle.templateHeight,
    stickerAssets: stickerAssets,
  );
}

/// Loads and prepares the 3D scene of [vehicle].
///
/// Returns the patched model bytes: the vehicle GLB with [design] applied to
/// its painted body. [design] is the wrap artwork, or `null` for the car's own
/// paint.
///
/// Nothing here throws: a model that cannot be downloaded or patched comes
/// back as `null`, and the caller falls back to the reference render.
Future<Uint8List?> loadVehicleScene(
  TeslaModel vehicle, {
  Uint8List? design,
  http.Client? client,
}) async {
  final url = vehicleModelUrl(vehicle);
  if (url == null) return null;

  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient.get(Uri.parse(url));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) return null;

    if (design == null) return response.bodyBytes;

    final texture = WrapTexture.build(design);
    return GlbMaterialOverride.applyWrapTexture(
      response.bodyBytes,
      texture: texture,
      mimeType: 'image/png',
    );
  } on Object catch (error) {
    debugPrint('3D vehicle could not be prepared: $error');
    return null;
  } finally {
    // Only close a client this function created; a caller-owned client may be
    // reused for several vehicles.
    if (client == null) httpClient.close();
  }
}

/// Explains what the 3D panel is showing when there are no model bytes yet.
String vehicleViewerMessage({
  required TeslaModel vehicle,
  required bool loadFailed,
}) {
  if (loadFailed) {
    return 'The 3D model could not be loaded. Check your connection and '
        'try again.';
  }
  if (vehicleModelUrl(vehicle) == null) {
    return 'Tesla publishes no 3D model for the ${vehicle.name}. The '
        'reference render is shown instead.';
  }
  return 'Loading the 3D model...';
}

/// Renders a vehicle in 3D, or explains why this build cannot.
class VehicleViewer extends StatelessWidget {
  /// Vehicle the scene belongs to, used by the reference render fallback.
  final TeslaModel vehicle;

  /// Patched GLB bytes, or `null` while loading or when unavailable.
  final Uint8List? modelBytes;

  /// Whether loading finished without a model, so the fallback can explain a
  /// failure instead of claiming the model is still on its way.
  final bool loadFailed;

  /// Height the viewer takes.
  final double? height;

  /// Animation groups that should stay open after a model reload.
  final Set<String> openParts;

  /// Creates the viewer.
  const VehicleViewer({
    super.key,
    required this.vehicle,
    required this.modelBytes,
    this.loadFailed = false,
    this.height,
    this.openParts = const <String>{},
  });

  @override
  Widget build(BuildContext context) {
    final bytes = modelBytes;

    if (!has3dViewer) {
      return _ViewerFallback(
        vehicle: vehicle,
        height: height,
        message:
            'The 3D preview runs in the browser build. This platform '
            'shows the vehicle reference render.',
      );
    }

    if (bytes == null) {
      return _ViewerFallback(
        vehicle: vehicle,
        height: height,
        message: vehicleViewerMessage(vehicle: vehicle, loadFailed: loadFailed),
      );
    }

    return buildModelViewer(
      modelBytes: bytes,
      height: height,
      openParts: openParts,
    );
  }
}

/// Reference render with a short explanation, used when 3D is not available.
class _ViewerFallback extends StatelessWidget {
  const _ViewerFallback({
    required this.vehicle,
    required this.height,
    required this.message,
  });

  final TeslaModel vehicle;
  final double? height;
  final String message;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Expanded(child: Image.asset(vehicle.imagePath, fit: BoxFit.contain)),
          const SizedBox(height: 12),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white38, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
