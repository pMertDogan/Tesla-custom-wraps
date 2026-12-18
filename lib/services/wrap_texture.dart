import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// Turns the exported wrap atlas into the texture the 3D preview paints.
///
/// The wrap file is a UV atlas: opaque islands where Tesla's panels are, and
/// transparent gaps everywhere else. Painted straight onto a model the gaps
/// become holes, so the preview needs the artwork with those gaps closed.
///
/// Closing them by fading to a flat colour - or worse, by cropping the middle
/// of the atlas - is what made the 3D preview look wrong. This instead grows
/// every panel colour outwards, one pixel at a time, until the whole image is
/// covered: each gap takes the colour of the panel nearest to it, so the seams
/// between panels disappear and the design stays where the artist put it.
class WrapTexture {
  const WrapTexture._();

  /// Largest edge the preview texture keeps.
  ///
  /// The atlas is at most 1024 px and it travels through the DOM bridge, so
  /// this is a size the browser can upload without a stall.
  static const int maxEdge = 1024;

  /// Builds the preview texture from the exported [artwork].
  ///
  /// Returns the original bytes when they cannot be decoded, so a caller
  /// always has something to paint with.
  static Uint8List build(
    Uint8List artwork, {
    int maxEdge = WrapTexture.maxEdge,
  }) {
    final decoded = img.decodeImage(artwork);
    if (decoded == null) return artwork;

    final largest = decoded.width > decoded.height
        ? decoded.width
        : decoded.height;
    final resized = largest > maxEdge
        ? img.copyResize(
            decoded,
            width: decoded.width >= decoded.height ? maxEdge : null,
            height: decoded.height > decoded.width ? maxEdge : null,
            interpolation: img.Interpolation.average,
          )
        : decoded;

    final rgba = resized.convert(numChannels: 4);
    _fillGaps(rgba);

    return img.encodePng(rgba, level: 6);
  }

  /// Fills UV-seam gaps with the nearest panel colour, but keeps the panel
  /// mask transparent outside the panel islands.
  ///
  /// A wrap atlas is mostly transparent: only the painted body panels are
  /// opaque. Filling RGB into every transparent pixel (and making it opaque)
  /// makes that fill colour leak onto interior / back-facing paint surfaces
  /// that happen to sample outside a panel island. Instead we:
  /// 1. flood-fill RGB from every opaque pixel so seams sample a neighbour
  ///    colour, not black;
  /// 2. dilate the original alpha mask by a few pixels so UV seams at panel
  ///    edges stay covered;
  /// 3. keep everything outside that dilated mask fully transparent.
  static void _fillGaps(img.Image image) {
    final width = image.width;
    final height = image.height;
    final total = width * height;

    final red = Uint8List(total);
    final green = Uint8List(total);
    final blue = Uint8List(total);
    final originalAlpha = Uint8List(total);
    final filled = Uint8List(total);

    var opaque = 0;
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final pixel = image.getPixel(x, y);
        final index = y * width + x;
        red[index] = pixel.r.toInt();
        green[index] = pixel.g.toInt();
        blue[index] = pixel.b.toInt();
        originalAlpha[index] = pixel.a.toInt();
        if (pixel.a > 8) {
          filled[index] = 1;
          opaque++;
        }
      }
    }

    // Nothing painted at all: leave the artwork as it is instead of inventing
    // a colour for the whole image.
    if (opaque == 0) return;

    // 1) Flood-fill RGB to every pixel (nearest opaque colour wins).
    final queue = Uint32List(total);
    var head = 0;
    var tail = 0;
    for (var index = 0; index < total; index++) {
      if (filled[index] == 1) queue[tail++] = index;
    }
    while (head < tail) {
      final index = queue[head++];
      final x = index % width;
      final y = index ~/ width;
      final r = red[index];
      final g = green[index];
      final b = blue[index];

      void visit(int nx, int ny) {
        if (nx < 0 || ny < 0 || nx >= width || ny >= height) return;
        final neighbour = ny * width + nx;
        if (filled[neighbour] == 1) return;
        filled[neighbour] = 1;
        red[neighbour] = r;
        green[neighbour] = g;
        blue[neighbour] = b;
        queue[tail++] = neighbour;
      }

      visit(x + 1, y);
      visit(x - 1, y);
      visit(x, y + 1);
      visit(x, y - 1);
    }

    // 2) Dilate the original alpha mask a few pixels to cover UV seams.
    //    Outside this dilated mask we keep alpha 0 so interior/back faces
    //    that sample panel-exterior UVs stay transparent (not painted).
    const radius = 4;
    final dilated = Uint8List(total);
    // mark original opaque
    for (var i = 0; i < total; i++) {
      if (originalAlpha[i] > 8) dilated[i] = 255;
    }
    // cheap box dilate via distance in a small window
    if (radius > 0) {
      // build distance-to-opaque using a BFS from opaque pixels
      final dist = Uint16List(total);
      const inf = 0xFFFF;
      for (var i = 0; i < total; i++) {
        dist[i] = originalAlpha[i] > 8 ? 0 : inf;
      }
      final q2 = Uint32List(total);
      var h2 = 0;
      var t2 = 0;
      for (var i = 0; i < total; i++) {
        if (dist[i] == 0) q2[t2++] = i;
      }
      while (h2 < t2) {
        final index = q2[h2++];
        final d = dist[index];
        if (d >= radius) continue;
        final x = index % width;
        final y = index ~/ width;
        final nd = d + 1;
        void visitD(int nx, int ny) {
          if (nx < 0 || ny < 0 || nx >= width || ny >= height) return;
          final n = ny * width + nx;
          if (dist[n] <= nd) return;
          dist[n] = nd;
          q2[t2++] = n;
        }
        visitD(x + 1, y);
        visitD(x - 1, y);
        visitD(x, y + 1);
        visitD(x, y - 1);
      }
      for (var i = 0; i < total; i++) {
        if (dist[i] <= radius) {
          dilated[i] = 255;
        } else {
          dilated[i] = 0;
        }
      }
    }

    // Outside the dilated panel mask: keep opaque but force a neutral dark
    // colour. Making these pixels transparent would require alphaMode MASK/BLEND
    // on the paint material and would punch holes in exterior shells; leaving
    // the flood-filled wrap colour made interior/back-facing paint surfaces show
    // the wrap pattern. Neutral dark hides the leak without changing geometry.
    for (var i = 0; i < total; i++) {
      if (dilated[i] == 255) {
        image.setPixelRgba(i % width, i ~/ width, red[i], green[i], blue[i], 255);
      } else {
        image.setPixelRgba(i % width, i ~/ width, 18, 18, 20, 255);
      }
    }
  }
}
