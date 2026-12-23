import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:tesla_custom_wraps/models/wrap_layer.dart';
import 'package:tesla_custom_wraps/services/sticker_catalog.dart';
import 'package:tesla_custom_wraps/services/wrap_compositor.dart';
import 'package:tesla_custom_wraps/widgets/layer_canvas.dart';

Uint8List _solid(int width, int height, int r, int g, int b) {
  final image = img.Image(width: width, height: height, numChannels: 4);
  img.fill(image, color: img.ColorRgba8(r, g, b, 255));
  return img.encodePng(image);
}

Uint8List _split(int width, int height) {
  final image = img.Image(width: width, height: height, numChannels: 4);
  img.fill(image, color: img.ColorRgba8(226, 30, 48, 255));
  for (var y = 0; y < height; y++) {
    for (var x = width ~/ 2; x < width; x++) {
      image.setPixelRgba(x, y, 30, 80, 220, 255);
    }
  }
  return img.encodePng(image);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('StickerCatalog', () {
    test('has unique ids and categories', () {
      final ids = StickerCatalog.items.map((item) => item.id).toSet();
      expect(ids.length, StickerCatalog.items.length);
      for (final category in StickerCatalog.categories) {
        expect(StickerCatalog.inCategory(category), isNotEmpty);
      }
      for (final item in StickerCatalog.items) {
        expect(StickerCatalog.byId(item.id), same(item));
      }
    });

    test('every catalog sticker loads from the bundle', () async {
      final assets = await StickerCatalog.loadAll();
      expect(assets.keys.toSet(), StickerCatalog.items.map((e) => e.id).toSet());
      for (final bytes in assets.values) {
        expect(img.decodeImage(bytes), isNotNull);
      }
    });
  });

  group('WrapLayer sticker', () {
    test('keeps id and rotation through JSON', () {
      final layer = WrapLayer.sticker(
        id: 'sticker_1',
        stickerId: 'racing-bolt',
        name: 'Lightning Bolt',
        scale: 0.3,
        rotation: 45,
        x: 0.25,
        y: 0.7,
      );
      final restored = WrapLayer.fromJson(
        jsonDecode(jsonEncode(layer.toJson())) as Map<String, dynamic>,
      );

      expect(restored, isNotNull);
      expect(restored!.type, WrapLayerType.sticker);
      expect(restored.stickerId, 'racing-bolt');
      expect(restored.name, 'Lightning Bolt');
      expect(restored.scale, 0.3);
      expect(restored.rotation, 45);
      expect(restored.x, 0.25);
      expect(restored.y, 0.7);
      expect(restored.isEmpty, isFalse);
    });

    test('a sticker without an id draws nothing', () {
      expect(
        WrapLayer.sticker(id: 's', stickerId: ' ', name: 'Blank').isEmpty,
        isTrue,
      );
    });
  });

  group('WrapCompositor stickers', () {
    test('draws a sticker centred at its scale', () {
      final base = _solid(64, 64, 0, 0, 0);
      final sticker = _solid(8, 8, 230, 20, 40);
      final layer = WrapLayer.sticker(
        id: 's1',
        stickerId: 'red',
        name: 'Red',
        scale: 0.5,
      );

      final result = WrapCompositor.composite(
        base: base,
        layers: [layer],
        width: 64,
        height: 64,
        stickerAssets: {'red': sticker},
      )!;
      final decoded = img.decodeImage(result)!;

      final centre = decoded.getPixel(32, 32);
      expect(centre.r, greaterThan(200));
      expect(centre.g, lessThan(60));
      expect(decoded.getPixel(4, 4).r, lessThan(20));
    });

    test('rotates clockwise around the centre', () {
      final base = _solid(64, 64, 0, 0, 0);
      // Left half red, right half blue, rotated 90 degrees clockwise:
      // the red half ends up on top and the blue half below.
      final layer = WrapLayer.sticker(
        id: 's2',
        stickerId: 'split',
        name: 'Split',
        scale: 0.4,
        rotation: 90,
      );

      final result = WrapCompositor.composite(
        base: base,
        layers: [layer],
        width: 64,
        height: 64,
        stickerAssets: {'split': _split(12, 8)},
      )!;
      final decoded = img.decodeImage(result)!;

      final top = decoded.getPixel(32, 26);
      final bottom = decoded.getPixel(32, 38);
      expect(top.r, greaterThan(180));
      expect(top.b, lessThan(80));
      expect(bottom.b, greaterThan(180));
      expect(bottom.r, lessThan(80));
    });

    test('a missing sticker asset is skipped without failing', () {
      final base = _solid(32, 32, 10, 10, 10);
      final layer = WrapLayer.sticker(id: 's3', stickerId: 'gone', name: 'Gone');
      final result = WrapCompositor.composite(
        base: base,
        layers: [layer],
        width: 32,
        height: 32,
      )!;
      expect(img.decodeImage(result), isNotNull);
      expect(img.decodeImage(result)!.getPixel(16, 16).r, 10);
    });
  });

  group('LayerCanvas stickers', () {
    testWidgets('renders a sticker and its rotation', (tester) async {
      await tester.binding.setSurfaceSize(const Size(500, 400));
      final png = _solid(16, 16, 230, 30, 40);
      final layer = WrapLayer.sticker(
        id: 's',
        stickerId: 'dot',
        name: 'Dot',
        rotation: 30,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LayerCanvas(
              design: MemoryImage(_solid(64, 48, 0, 0, 0)),
              layers: [layer],
              aspectRatio: 4 / 3,
              stickerBytes: {'dot': png},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(Transform), findsWidgets);
      final image = find.byWidgetPredicate(
        (widget) => widget is Image && widget.image is MemoryImage,
      );
      // One design image plus the sticker image.
      expect(image, findsNWidgets(2));
    });
  });
}
