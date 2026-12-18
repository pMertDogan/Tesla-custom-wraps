// Path helpers for ready-made wrap assets.

/// Returns the rendered 3D preview for a wrap atlas path.
///
/// `tool/render_theme_previews.py` writes `<name>-3d.webp` next to every
/// `<name>.png` in the vehicle `theme/` and `example/` folders. When the input
/// is not a PNG the original path is returned unchanged (community shares).
String previewAssetPath(String assetPath) {
  if (!assetPath.endsWith('.png')) return assetPath;
  return '${assetPath.substring(0, assetPath.length - 4)}-3d.webp';
}
