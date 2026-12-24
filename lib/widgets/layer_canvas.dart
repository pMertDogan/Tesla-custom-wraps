import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../models/wrap_layer.dart';
import '../services/template_masker.dart';

/// Draws a wrap design with its editable layers on top.
///
/// The preview is a Flutter widget tree rather than a rasterised image: a
/// brush stroke has to appear while the finger is still moving, and
/// re-encoding a 1024 px PNG on every pointer event would make the canvas
/// unusable. The export runs the same stack through `WrapCompositor`, which
/// produces the pixels.
///
/// Layers use canvas-relative coordinates, so the preview and the export agree
/// no matter how large the window is. The canvas itself is always laid out at
/// the design's own aspect ratio: the artwork and the layers share one
/// rectangle, so a stroke or a layer lands on exactly the same pixels in the
/// preview and in the exported file, even when the window is much wider than
/// the template.
class LayerCanvas extends StatefulWidget {
  /// The wrapped vehicle design, already clipped to the panel mask.
  final ImageProvider design;

  /// Layers to draw on top, oldest first.
  final List<WrapLayer> layers;

  /// Opacity applied to the design itself.
  final double designOpacity;

  /// Reports the points of the stroke being drawn, in canvas units.
  final ValueChanged<List<double>>? onStroke;

  /// Reports a finished stroke, so the caller can turn it into a layer.
  final ValueChanged<List<double>>? onStrokeEnd;

  /// Size of the brush, as a fraction of the canvas width.
  final double brushSize;

  /// Colour of the brush stroke.
  final int brushColor;

  /// Whether a drag paints a brush stroke.
  final bool drawing;

  /// Design width divided by height (for example 1024 / 768 = 4 / 3).
  final double aspectRatio;

  /// PNG bytes of the bundled stickers, keyed by catalog id.
  ///
  /// Passed in so the canvas keeps no storage or asset lookups of its own and
  /// can be tested with plain in-memory PNGs.
  final Map<String, Uint8List> stickerBytes;

  /// Body-panel mask of the vehicle template.
  ///
  /// When set, the editable layers are clipped to the same panels the export
  /// clips to, so a sticker dragged into empty atlas space disappears from
  /// the 2D preview exactly where it would disappear from the 3D car.
  final PanelMask? mask;

  /// Reports a text or logo layer dragged to a new canvas position.
  ///
  /// Arguments are the layer index and its new centre in 0..1 canvas units.
  final void Function(int index, double x, double y)? onLayerMoved;

  /// Creates the canvas.
  const LayerCanvas({
    super.key,
    required this.design,
    required this.layers,
    this.designOpacity = 1,
    this.onStroke,
    this.onStrokeEnd,
    this.brushSize = 0.02,
    this.brushColor = 0xFFFFFFFF,
    this.drawing = false,
    this.aspectRatio = 1,
    this.onLayerMoved,
    this.stickerBytes = const <String, Uint8List>{},
    this.mask,
  });

  @override
  State<LayerCanvas> createState() => _LayerCanvasState();
}

class _LayerCanvasState extends State<LayerCanvas> {
  final List<double> _stroke = <double>[];

  /// Compiled body-panel mask used to clip the layers, once it is decoded.
  ui.Image? _maskImage;
  PanelMask? _maskSource;

  @override
  void initState() {
    super.initState();
    _syncMask();
  }

  @override
  void didUpdateWidget(covariant LayerCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mask != widget.mask) _syncMask();
  }

  @override
  void dispose() {
    _maskImage?.dispose();
    super.dispose();
  }

  /// Builds a white RGBA image whose alpha is the template's panel alpha.
  void _syncMask() {
    final mask = widget.mask;
    if (mask == null || identical(mask, _maskSource)) return;
    _maskSource = mask;
    final pixels = Uint8List(mask.width * mask.height * 4);
    for (var i = 0; i < mask.width * mask.height; i++) {
      pixels[i * 4] = 255;
      pixels[i * 4 + 1] = 255;
      pixels[i * 4 + 2] = 255;
      pixels[i * 4 + 3] = mask.alpha[i];
    }
    ui.decodeImageFromPixels(
      pixels,
      mask.width,
      mask.height,
      ui.PixelFormat.rgba8888,
      (image) {
        if (!mounted) {
          image.dispose();
          return;
        }
        setState(() {
          _maskImage?.dispose();
          _maskImage = image;
        });
      },
    );
  }

  /// Layer being dragged and its live position while the pointer is down.
  int? _dragIndex;
  double? _dragX;
  double? _dragY;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.biggest;
        final ratio = widget.aspectRatio > 0 ? widget.aspectRatio : 1.0;
        var width = available.width;
        var height = width / ratio;
        if (!height.isFinite || height > available.height) {
          height = available.height;
          width = height * ratio;
        }
        if (!width.isFinite || width <= 0) {
          width = available.width;
          height = available.height;
        }
        final size = Size(width, height);

        return Center(
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: widget.drawing ? (_) => _start(size) : null,
              onPanUpdate: widget.drawing
                  ? (details) => _extend(size, details)
                  : null,
              onPanEnd: widget.drawing ? (_) => _finish() : null,
              onPanCancel: widget.drawing ? _finish : null,
              child: Stack(
                fit: StackFit.expand,
                alignment: Alignment.center,
                children: [
                  Center(
                    child: Opacity(
                      opacity: widget.designOpacity,
                      child: Image(
                        image: widget.design,
                        fit: BoxFit.contain,
                        width: size.width,
                        height: size.height,
                      ),
                    ),
                  ),
                  Positioned.fill(child: _clippedLayers(size)),
                  if (widget.drawing)
                    Positioned(
                      top: 8,
                      left: 0,
                      right: 0,
                      child: IgnorePointer(
                        child: Center(
                          child: Chip(
                            avatar: const Icon(Icons.brush, size: 16),
                            label: const Text(
                              'DRAWING - DRAG ON THE WRAP',
                              style: TextStyle(fontSize: 11),
                            ),
                            backgroundColor: Colors.black87,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// Paints the editable layers, clipped to the panel mask when available.
  Widget _clippedLayers(Size size) {
    final layersStack = Stack(
      fit: StackFit.expand,
      alignment: Alignment.center,
      children: [
        for (var i = 0; i < widget.layers.length; i++)
          if (widget.layers[i].visible && !widget.layers[i].isEmpty)
            _positioned(size, widget.layers[i], i),
        if (widget.drawing && _stroke.length >= 4)
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: StrokePainter(
                  points: _stroke,
                  color: Color(widget.brushColor),
                  thickness: widget.brushSize * size.width,
                ),
              ),
            ),
          ),
      ],
    );
    final mask = _maskImage;
    if (mask == null) return layersStack;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => ui.ImageShader(
        mask,
        TileMode.clamp,
        TileMode.clamp,
        Matrix4.diagonal3Values(
          bounds.width / mask.width,
          bounds.height / mask.height,
          1,
        ).storage,
        filterQuality: FilterQuality.low,
      ),
      child: layersStack,
    );
  }

  void _start(Size size) {
    _stroke.clear();
    setState(() {});
  }

  void _extend(Size size, DragUpdateDetails details) {
    if (size.width <= 0 || size.height <= 0) return;
    setState(() {
      _stroke
        ..add((details.localPosition.dx / size.width).clamp(0.0, 1.0))
        ..add((details.localPosition.dy / size.height).clamp(0.0, 1.0));
    });
    widget.onStroke?.call(List<double>.of(_stroke));
  }

  void _finish() {
    if (_stroke.length >= 4) {
      widget.onStrokeEnd?.call(List<double>.of(_stroke));
    }
    setState(_stroke.clear);
  }

  /// Places one layer on the canvas.
  Widget _positioned(Size size, WrapLayer layer, int index) {
    switch (layer.type) {
      case WrapLayerType.text:
        return _positionedMovable(
          size,
          layer,
          index,
          _rotated(
            layer,
            Opacity(
              opacity: layer.opacity,
              child: Text(
                layer.text,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Color(layer.color),
                  fontSize: (layer.scale * size.width).clamp(6, 900),
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1,
                ),
              ),
            ),
          ),
        );

      case WrapLayerType.image:
        final bytes = layer.imageBytes;
        if (bytes == null) return const SizedBox.shrink();
        return _positionedMovable(
          size,
          layer,
          index,
          _rotated(
            layer,
            Opacity(
              opacity: layer.opacity,
              child: Image.memory(
                layerImageBytes(bytes),
                width: layer.scale * size.width,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
            ),
          ),
        );

      case WrapLayerType.sticker:
        final bytes = widget.stickerBytes[layer.stickerId];
        if (bytes == null) {
          return Positioned.fill(
            child: IgnorePointer(
              child: Align(
                alignment: _alignmentFor(layer, index),
                child: Icon(
                  Icons.image_not_supported_outlined,
                  color: Colors.white38,
                  size: layer.scale * size.width,
                ),
              ),
            ),
          );
        }
        return _positionedMovable(
          size,
          layer,
          index,
          _rotated(
            layer,
            Opacity(
              opacity: layer.opacity,
              child: Image.memory(
                layerImageBytes(bytes),
                width: layer.scale * size.width,
                fit: BoxFit.contain,
                gaplessPlayback: true,
              ),
            ),
          ),
        );

      case WrapLayerType.brush:
        return Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: StrokePainter(
                points: layer.points,
                color: Color(layer.color).withValues(alpha: layer.opacity),
                thickness: layer.scale * size.width,
              ),
            ),
          ),
        );
    }
  }

  Alignment _alignmentFor(WrapLayer layer, int index) {
    final x = _dragIndex == index ? (_dragX ?? layer.x) : layer.x;
    final y = _dragIndex == index ? (_dragY ?? layer.y) : layer.y;
    return Alignment(x * 2 - 1, y * 2 - 1);
  }

  /// Rotates [child] clockwise around its own centre, like the export does.
  Widget _rotated(WrapLayer layer, Widget child) {
    if (layer.rotation == 0) return child;
    return Transform.rotate(
      angle: layer.rotation * math.pi / 180,
      child: child,
    );
  }

  /// Places a movable layer's content at its canvas position.
  ///
  /// The drag detector wraps only the visible content, never the full-canvas
  /// [Align]: a canvas-filling detector on every layer would let the topmost
  /// layer swallow every drag anywhere on the preview, so lower layers could
  /// never be picked up once two text, logo or sticker layers exist.
  Widget _positionedMovable(
    Size size,
    WrapLayer layer,
    int index,
    Widget content,
  ) {
    final aligned = Align(
      alignment: _alignmentFor(layer, index),
      child: content,
    );
    if (widget.drawing || widget.onLayerMoved == null) return aligned;
    return Align(
      alignment: _alignmentFor(layer, index),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) {
          setState(() {
            _dragIndex = index;
            _dragX = layer.x;
            _dragY = layer.y;
          });
        },
        onPanUpdate: (details) {
          if (_dragIndex != index) return;
          if (size.width <= 0 || size.height <= 0) return;
          setState(() {
            _dragX = ((_dragX ?? layer.x) + details.delta.dx / size.width)
                .clamp(0.03, 0.97);
            _dragY = ((_dragY ?? layer.y) + details.delta.dy / size.height)
                .clamp(0.03, 0.97);
          });
        },
        onPanEnd: (_) => _finishDrag(index),
        onPanCancel: () => _finishDrag(index),
        child: content,
      ),
    );
  }

  void _finishDrag(int index) {
    final x = _dragX;
    final y = _dragY;
    setState(() {
      _dragIndex = null;
      _dragX = null;
      _dragY = null;
    });
    if (x != null && y != null) {
      widget.onLayerMoved?.call(index, x, y);
    }
  }
}

/// Paints a polyline of canvas-relative points.
class StrokePainter extends CustomPainter {
  /// Flat list of `x0, y0, x1, y1, ...` in canvas units.
  final List<double> points;

  /// Stroke colour.
  final Color color;

  /// Stroke width in pixels.
  final double thickness;

  /// Creates the painter.
  StrokePainter({
    required this.points,
    required this.color,
    required this.thickness,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 4) return;

    final paint = Paint()
      ..color = color
      ..strokeWidth = thickness.clamp(1, 512)
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    final path = Path()
      ..moveTo(points[0] * size.width, points[1] * size.height);

    for (var i = 2; i + 1 < points.length; i += 2) {
      path.lineTo(points[i] * size.width, points[i + 1] * size.height);
    }

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(StrokePainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.color != color ||
      oldDelegate.thickness != thickness;
}

/// Encodes [bytes] as the `Uint8List` an `Image.memory` needs.
Uint8List layerImageBytes(List<int> bytes) =>
    bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
