import 'package:material_ui/material_ui.dart';

/// A ready-made wrap tile: the design laid out on a light "wrap sheet" with a
/// name plate below it.
///
/// The Tesla example files are UV atlases: they are transparent outside the
/// body panels and the panels themselves are often near-black. Drawn straight
/// on the dark page background most of them disappeared. A light proof-sheet
/// backdrop makes every design readable, and the name plate keeps the label
/// sharp without covering the artwork.
class WrapTile extends StatelessWidget {
  /// Asset path of the atlas image.
  final String assetPath;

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

  /// Creates a ready-made wrap tile.
  const WrapTile({
    super.key,
    required this.assetPath,
    required this.label,
    required this.vehicleName,
    required this.onTap,
    this.loading = false,
    this.tooltip,
    this.semanticLabel,
    this.dense = false,
    this.showVehicle = true,
  });

  @override
  Widget build(BuildContext context) {
    final plateHeight = dense ? 42.0 : 46.0;

    return Semantics(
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
                    Expanded(child: _sheet()),
                    Container(
                      height: plateHeight,
                      padding: EdgeInsets.symmetric(
                        horizontal: dense ? 10 : 12,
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
                                  maxLines: dense ? 2 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: dense ? 11.5 : 13,
                                    fontWeight: FontWeight.w700,
                                    height: 1.15,
                                  ),
                                ),
                                if (showVehicle) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    vehicleName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white54,
                                      fontSize: dense ? 10 : 11,
                                      height: 1.15,
                                    ),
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
                          else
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
  }

  /// The light proof-sheet backdrop with the atlas laid on it.
  Widget _sheet() {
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
          child: Image.asset(
            assetPath,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            cacheWidth: 520,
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
