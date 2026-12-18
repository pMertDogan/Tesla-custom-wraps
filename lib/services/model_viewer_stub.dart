import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// Whether the platform can embed the `<model-viewer>` 3D element.
///
/// Only the browser build can; everywhere else the studio falls back to the
/// vehicle reference render.
const bool viewerPlatformSupportsModel = false;

/// Camera controls are browser-only; these no-ops keep the studio screen free
/// of conditional imports.
bool setViewerAutoRotate(bool on) => false;

/// Camera controls are browser-only.
bool setViewerView(String name) => false;

/// Camera controls are browser-only.
bool resetViewerView() => false;

/// Preview image export is browser-only.
Future<bool> saveViewerImage(String fileName) async => false;

/// Live texture updates are browser-only.
Future<int> setViewerLiveBase(Uint8List bytes, int width, int height) async =>
    0;

/// Live texture updates are browser-only.
bool hasViewerLiveBase() => false;

/// Live texture updates are browser-only.
bool updateViewerLive(String payload) => false;

/// 3D model animation controls are browser-only.
Map<String, dynamic>? toggleViewerAnimation(String key) => null;

/// 3D model animation controls are browser-only.
Map<String, dynamic>? viewerAnimationInfo() => null;

/// Builds the 3D view.
///
/// This is the non-browser implementation and is never called: [VehicleViewer]
/// checks [viewerPlatformSupportsModel] first. Keeping the symbol means the
/// screen does not need a conditional import of its own.
Widget buildModelViewer({
  required Uint8List modelBytes,
  double? height,
  Set<String> openParts = const <String>{},
}) {
  return SizedBox(
    height: height,
    child: const Center(
      child: Text(
        '3D preview is available in the browser build.',
        style: TextStyle(color: Colors.white38, fontSize: 12),
      ),
    ),
  );
}
