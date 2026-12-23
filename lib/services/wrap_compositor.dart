import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/wrap_layer.dart';

/// Draws the layer stack over a wrap design.
///
/// The studio keeps the AI artwork untouched and stores text, logos and brush
/// strokes as layers. Rendering them into the pixels is this class' job, and it
/// happens at the export resolution so a logo is as sharp on the car as it is
/// in the preview.
///
/// Everything is drawn with the `image` package rather than the Flutter canvas:
/// the same code has to run in the browser (where Flutter rasterises to a
/// canvas, not to bytes), on the command line and in the tests.
class WrapCompositor {
  const WrapCompositor._();

  /// Renders [layers] over [base] at the given size.
  ///
  /// Returns [base] unchanged when nothing draws. Returns `null` when [base]
  /// cannot be decoded.
  static Uint8List? composite({
    required Uint8List base,
    required List<WrapLayer> layers,
    required int width,
    required int height,
    Map<String, Uint8List> stickerAssets = const <String, Uint8List>{},
  }) {
    final visible = layers.where((layer) => layer.visible && !layer.isEmpty);
    if (visible.isEmpty) return base;

    final decoded = img.decodeImage(base);
    if (decoded == null) return null;

    final canvas = decoded.width == width && decoded.height == height
        ? decoded.convert(numChannels: 4)
        : img.copyResize(
            decoded.convert(numChannels: 4),
            width: width,
            height: height,
            interpolation: img.Interpolation.average,
          );

    for (final layer in visible) {
      switch (layer.type) {
        case WrapLayerType.text:
          _drawText(canvas, layer);
        case WrapLayerType.image:
          _drawImage(canvas, layer);
        case WrapLayerType.brush:
          _drawBrush(canvas, layer);
        case WrapLayerType.sticker:
          _drawSticker(canvas, layer, stickerAssets);
      }
    }

    return img.encodePng(canvas, level: 6);
  }

  /// Draws a text layer centred on its position.
  static void _drawText(img.Image canvas, WrapLayer layer) {
    final desiredHeight = (layer.scale * canvas.width).clamp(6.0, 900.0);
    final font = _fontFor(desiredHeight);
    final color = _color(layer.color, layer.opacity);

    // The bitmap fonts are fixed size, so the text is rendered into a scratch
    // image, trimmed to its ink and then scaled to the layer size. The scratch
    // width doubles the glyph count to survive long strings.
    final scratch = img.Image(
      width: (layer.text.length * font.lineHeight * 2 + 16).clamp(32, 8192),
      height: font.lineHeight + 4,
      numChannels: 4,
    );
    img.drawString(scratch, layer.text, font: font, color: color);

    final box = _inkBox(scratch);
    if (box == null) return;

    final glyphs = img.copyCrop(
      scratch,
      x: box.$1,
      y: box.$2,
      width: box.$3,
      height: box.$4,
    );

    final factor = desiredHeight / box.$4;
    final target = img.copyResize(
      glyphs,
      width: (box.$3 * factor).round().clamp(1, 8192),
      height: (box.$4 * factor).round().clamp(1, 8192),
      interpolation: img.Interpolation.average,
    );

    _compositeCentered(canvas, layer, target);
  }

  /// Places [image] at the layer centre, rotated clockwise by its angle.
  static void _compositeCentered(
    img.Image canvas,
    WrapLayer layer,
    img.Image image,
  ) {
    final placed = layer.rotation == 0
        ? image
        : img.copyRotate(
            image,
            angle: layer.rotation,
            interpolation: img.Interpolation.linear,
          );
    img.compositeImage(
      canvas,
      placed,
      dstX: (layer.x * canvas.width - placed.width / 2).round(),
      dstY: (layer.y * canvas.height - placed.height / 2).round(),
    );
  }

  /// Bounding box of the pixels that carry any alpha.
  ///
  /// Returns `(x, y, width, height)`, or `null` when nothing was drawn.
  static (int, int, int, int)? _inkBox(img.Image image) {
    var left = image.width;
    var top = image.height;
    var right = -1;
    var bottom = -1;

    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        if (image.getPixel(x, y).a == 0) continue;
        if (x < left) left = x;
        if (x > right) right = x;
        if (y < top) top = y;
        if (y > bottom) bottom = y;
      }
    }

    if (right < left || bottom < top) return null;
    return (left, top, right - left + 1, bottom - top + 1);
  }

  /// Draws an image layer centred on its position.
  static void _drawImage(img.Image canvas, WrapLayer layer) {
    final bytes = layer.imageBytes;
    if (bytes == null) return;
    final logo = img.decodeImage(bytes);
    if (logo == null) return;

    final targetWidth = (layer.scale * canvas.width).round().clamp(1, 4096);
    final targetHeight = (logo.height * targetWidth / logo.width).round().clamp(
      1,
      4096,
    );
    var scaled = img.copyResize(
      logo,
      width: targetWidth,
      height: targetHeight,
      interpolation: img.Interpolation.average,
    );

    if (layer.opacity < 1) {
      scaled = _withOpacity(scaled, layer.opacity);
    }

    _compositeCentered(canvas, layer, scaled);
  }

  /// Draws a catalog sticker centred on its position.
  static void _drawSticker(
    img.Image canvas,
    WrapLayer layer,
    Map<String, Uint8List> assets,
  ) {
    final bytes = assets[layer.stickerId];
    if (bytes == null) return;
    final sticker = img.decodeImage(bytes);
    if (sticker == null) return;

    final targetWidth = (layer.scale * canvas.width).round().clamp(1, 4096);
    final targetHeight = (sticker.height * targetWidth / sticker.width)
        .round()
        .clamp(1, 4096);
    var scaled = img.copyResize(
      sticker,
      width: targetWidth,
      height: targetHeight,
      interpolation: img.Interpolation.average,
    );
    if (layer.opacity < 1) {
      scaled = _withOpacity(scaled, layer.opacity);
    }

    _compositeCentered(canvas, layer, scaled);
  }

  /// Draws the points of a brush layer as a polyline.
  static void _drawBrush(img.Image canvas, WrapLayer layer) {
    final points = layer.points;
    if (points.length < 4) return;

    final thickness = (layer.scale * canvas.width).round().clamp(1, 512);
    final color = _color(layer.color, layer.opacity);

    for (var i = 0; i + 3 < points.length; i += 2) {
      img.drawLine(
        canvas,
        x1: (points[i] * canvas.width).round(),
        y1: (points[i + 1] * canvas.height).round(),
        x2: (points[i + 2] * canvas.width).round(),
        y2: (points[i + 3] * canvas.height).round(),
        color: color,
        thickness: thickness,
        antialias: true,
      );
    }
  }

  /// The bitmap font closest to [pixelHeight].
  static img.BitmapFont _fontFor(double pixelHeight) {
    if (pixelHeight >= 40) return img.arial48;
    if (pixelHeight >= 22) return img.arial24;
    return img.arial14;
  }

  /// `0xAARRGGBB` with [opacity] folded into the alpha channel.
  static img.Color _color(int argb, double opacity) {
    final alpha = ((argb >> 24) & 0xFF) / 255;
    return img.ColorRgba8(
      (argb >> 16) & 0xFF,
      (argb >> 8) & 0xFF,
      argb & 0xFF,
      (alpha * opacity * 255).round().clamp(0, 255),
    );
  }

  /// Scales the alpha channel of [image] by [opacity].
  static img.Image _withOpacity(img.Image image, double opacity) {
    final result = image.convert(numChannels: 4);
    final rgba = result.getBytes(order: img.ChannelOrder.rgba);
    for (var i = 3; i < rgba.length; i += 4) {
      rgba[i] = (rgba[i] * opacity).round().clamp(0, 255);
    }
    return img.Image.fromBytes(
      width: result.width,
      height: result.height,
      bytes: rgba.buffer,
      bytesOffset: rgba.offsetInBytes,
      numChannels: 4,
    );
  }
}
