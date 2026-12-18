import 'package:material_ui/material_ui.dart';

import '../services/design_tags.dart';

/// A ready-made wrap tile: the design laid out on a light "wrap sheet" with a
/// name plate below it.
///
/// The Tesla example files are UV atlases: they are transparent outside the
/// body panels and the panels themselves are often near-black. Drawn straight
/// on the dark page background most of them disappeared. A light proof-sheet
/// backdrop makes every design readable, and the name plate keeps the label
/// sharp without covering the artwork.
class WrapTile extends StatelessWidget {
  /// Asset path of the atlas image (built-in designs). Ignored when
  /// [imageProvider] is set.
  final String? assetPath;

  /// Rendered 3D preview of the wrap on the car, when available. The 2D atlas
  /// stays visible as a small proof-sheet thumbnail in the corner.
  final String? previewPath;

  /// Image source; defaults to the asset at [assetPath]. Community wraps pass
  /// a `NetworkImage` here.
  final ImageProvider? imageProvider;

  /// Design name, for example `Camo Blue`.
  final String label;

  /// Vehicle the design belongs to, for example `Cybertruck`.
  final String vehicleName;

  /// Called when the tile is tapped.
  final VoidCallback? onTap;

  /// Shows a progress indicator in place of the arrow while the design loads.
  final bool loading;

  /// Tooltip text; defaults to `Open <vehicle> - <label> in the studio`.
  final String? tooltip;

  /// Semantics label for screen readers.
  final String? semanticLabel;

  /// Smaller name plate and tighter padding, for dense grids.
  final bool dense;

  /// Whether the vehicle name is printed under the design name.
  final bool showVehicle;

  /// Tags printed as small pills under the name (up to two).
  final List<String> tags;

  /// When set, a share button is placed on the name plate.
  final VoidCallback? onShare;

  /// Tooltip of the share button.
  final String? shareTooltip;

  /// Optional author line for community designs.
  final String? subtitleSuffix;

  /// Creates a ready-made wrap tile.
  const WrapTile({
    super.key,
    this.assetPath,
    this.previewPath,
    this.imageProvider,
    required this.label,
    required this.vehicleName,
    required this.onTap,
    this.loading = false,
    this.tooltip,
    this.semanticLabel,
    this.dense = false,
    this.showVehicle = true,
    this.tags = const <String>[],
    this.onShare,
    this.shareTooltip,
    this.subtitleSuffix,
  }) : assert(
         assetPath != null || imageProvider != null,
         'WrapTile needs an assetPath or an imageProvider',
       );

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    final visibleTags = dense
        ? const <String>[]
        : narrow
        ? _narrowTags()
        : tags.take(2).toList();
    final plateHeight =
        (dense ? 42.0 : 46.0) +
        (visibleTags.isEmpty ? 0.0 : 28.0) +
        (narrow ? 16.0 : 0.0);
    final showArrow = onShare == null && !narrow;
    final provider = imageProvider ?? AssetImage(assetPath ?? '');
    final tile = Semantics(
      label: semanticLabel ?? 'Open $vehicleName wrap $label in studio',
      button: true,
      container: true,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip ?? 'Open $vehicleName - $label in the studio',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: loading ? null : onTap,
            child: Container(
              decoration: BoxDecoration(
                color: const Color(0xFF141414),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white12),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: Column(
                  children: [
                    Expanded(
                      child: previewPath == null
                          ? _sheet(provider)
                          : _previewSheet(previewPath!, provider, dense),
                    ),
                    Container(
                      height: plateHeight,
                      padding: EdgeInsets.fromLTRB(
                        dense ? 10 : 12,
                        dense ? 0 : 6,
                        onShare != null ? 44 : (narrow ? 8 : 10),
                        dense ? 0 : 6,
                      ),
                      color: const Color(0xFF111111),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  label,
                                  maxLines: dense || narrow ? 2 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: dense
                                        ? 11.5
                                        : (narrow ? 12.5 : 13),
                                    fontWeight: FontWeight.w700,
                                    height: 1.15,
                                  ),
                                ),
                                if (showVehicle) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    subtitleSuffix == null || narrow
                                        ? vehicleName
                                        : '$vehicleName · $subtitleSuffix',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white54,
                                      fontSize: dense ? 10 : 11,
                                      height: 1.15,
                                    ),
                                  ),
                                ],
                                if (visibleTags.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      for (final tag in visibleTags)
                                        Flexible(
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              right: 4,
                                            ),
                                            child: _TagPill(
                                              text: DesignTags.label(tag)
                                                  .toUpperCase(),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          if (loading)
                            const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          else if (showArrow)
                            const Icon(
                              Icons.arrow_forward_rounded,
                              color: Colors.white38,
                              size: 18,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (onShare == null) return tile;

    // The share button sits outside the tile's Semantics node so screen
    // readers (and tooltip finders) can reach it as its own action.
    return Stack(
      children: [
        Positioned.fill(child: tile),
        Positioned(
          right: 2,
          bottom: (plateHeight - 40) / 2,
          child: Semantics(
            label: 'Share $vehicleName wrap $label',
            button: true,
            container: true,
            excludeSemantics: true,
            child: Tooltip(
              message: shareTooltip ?? 'Share this wrap',
              child: IconButton(
                onPressed: onShare,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 40,
                  height: 40,
                ),
                icon: const Icon(
                  Icons.ios_share_rounded,
                  color: Colors.white70,
                  size: 18,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// On a narrow card one tag is plenty; prefer the specific one
  /// (`Galatasaray`) over the collection (`Football`).
  List<String> _narrowTags() {
    final specific = tags
        .where((tag) => !DesignTags.themes.containsKey(tag))
        .toList();
    if (specific.isNotEmpty) return specific.take(1).toList();
    return tags.take(1).toList();
  }

  /// The rendered 3D car with the wrap applied. The 2D atlas stays available
  /// as a small proof-sheet inset in the corner, so the card reads as a real
  /// wrap on the car without losing the flat template.
  Widget _previewSheet(String preview, ImageProvider provider, bool dense) {
    final badge = dense ? 38.0 : 50.0;
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF1A202C)),
        Image.asset(
          preview,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) => _sheet(provider),
        ),
        Positioned(
          left: dense ? 6 : 8,
          top: dense ? 6 : 8,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: Colors.black.withAlpha(120),
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: Colors.white24),
            ),
            child: const Text(
              '3D',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 8,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
                height: 1,
              ),
            ),
          ),
        ),
        Positioned(
          right: dense ? 6 : 8,
          top: dense ? 6 : 8,
          child: Tooltip(
            message: '2D wrap sheet',
            child: Container(
              width: badge,
              height: badge,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFFF0F2F5), Color(0xFFDCE0E6)],
                ),
                borderRadius: BorderRadius.circular(7),
                border: Border.all(color: Colors.white38),
                boxShadow: const [
                  BoxShadow(color: Colors.black38, blurRadius: 4, offset: Offset(0, 1)),
                ],
              ),
              child: Image(
                image: ResizeImage(provider, width: 140, allowUpscaling: false),
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// The light proof-sheet backdrop with the atlas laid on it.
  Widget _sheet(ImageProvider provider) {
    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFF0F2F5), Color(0xFFDCE0E6)],
            ),
          ),
        ),
        // Faint corner grid, so the sheet reads as a print proof instead of a
        // flat grey box.
        Positioned.fill(child: CustomPaint(painter: _ProofGridPainter())),
        Padding(
          padding: EdgeInsets.all(dense ? 10 : 14),
          child: Image(
            image: ResizeImage(
              provider,
              width: dense ? 320 : 520,
              allowUpscaling: false,
            ),
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
            frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
              if (wasSynchronouslyLoaded) return child;
              return AnimatedOpacity(
                opacity: frame == null ? 0 : 1,
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                child: child,
              );
            },
          ),
        ),
      ],
    );
  }
}

class _TagPill extends StatelessWidget {
  const _TagPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white.withAlpha(12),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: Colors.white.withAlpha(22)),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white60,
          fontSize: 8.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          height: 1.1,
        ),
      ),
    );
  }
}

class _ProofGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0x0C000000)
      ..strokeWidth = 1;
    const step = 22.0;
    for (var x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (var y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _ProofGridPainter oldDelegate) => false;
}
