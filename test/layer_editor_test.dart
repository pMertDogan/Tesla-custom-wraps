import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tesla_custom_wraps/models/wrap_layer.dart';
import 'package:tesla_custom_wraps/services/layer_store.dart';
import 'package:tesla_custom_wraps/services/wrap_compositor.dart';
import 'package:tesla_custom_wraps/widgets/layer_canvas.dart';

/// A plain opaque canvas to draw the layers on.
Uint8List _canvas(int width, int height, {int r = 0, int g = 0, int b = 0}) {
  final image = img.Image(width: width, height: height, numChannels: 4);
  img.fill(image, color: img.ColorRgba8(r, g, b, 255));
  return img.encodePng(image);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LayerStore', () {
    test('reads the double-encoded value the web build writes', () async {
      final layer = WrapLayer.text(id: 'web_text', text: 'WEB QA');
      SharedPreferences.setMockInitialValues({
        'design.layers': jsonEncode(
          jsonEncode({
            'design_1': [layer.toJson()],
          }),
        ),
      });

      final loaded = await const LayerStore().load();

      expect(loaded['design_1'], hasLength(1));
      expect(loaded['design_1']!.single.text, 'WEB QA');
    });

    test('still reads the single-encoded value native builds write', () async {
      final layer = WrapLayer.text(id: 'native_text', text: 'NATIVE QA');
      SharedPreferences.setMockInitialValues({
        'design.layers': jsonEncode({
          'design_2': [layer.toJson()],
        }),
      });

      final loaded = await const LayerStore().load();

      expect(loaded['design_2']!.single.text, 'NATIVE QA');
    });
  });

  group('WrapLayer', () {
    test('survives a JSON round trip', () {
      final original = WrapLayer.brush(
        id: 'brush_1',
        color: 0xFFE31937,
        scale: 0.03,
      ).copyWith(points: [0.1, 0.2, 0.3, 0.4], opacity: 0.5);

      final restored = WrapLayer.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
      );

      expect(restored, isNotNull);
      expect(restored!.id, original.id);
      expect(restored.type, WrapLayerType.brush);
      expect(restored.color, original.color);
      expect(restored.opacity, 0.5);
      expect(restored.points, original.points);
    });

    test('keeps logo bytes', () {
      final image = WrapLayer.image(
        id: 'logo_1',
        name: 'Badge',
        bytes: _canvas(8, 8),
      );
      final restored = WrapLayer.fromJson(image.toJson())!;
      expect(restored.imageBytes, isNotNull);
      expect(restored.imageBytes!.length, image.imageBytes!.length);
    });

    test('a damaged entry is skipped instead of throwing', () {
      expect(WrapLayer.fromJson({'type': 'unknown', 'id': 'x'}), isNull);
      expect(WrapLayer.fromJson({'type': 'text'}), isNull);
    });

    test('empty layers know they draw nothing', () {
      expect(WrapLayer.text(id: 'a', text: '  ').isEmpty, isTrue);
      expect(WrapLayer.text(id: 'a', text: 'TESLA').isEmpty, isFalse);
      expect(WrapLayer.brush(id: 'b', color: 0xFFFFFFFF).isEmpty, isTrue);
    });
  });

  group('WrapCompositor', () {
    test('returns the base untouched when there is nothing to draw', () {
      final base = _canvas(32, 32);
      final result = WrapCompositor.composite(
        base: base,
        layers: const [],
        width: 32,
        height: 32,
      );
      expect(result, same(base));
    });

    test('a hidden layer is not drawn', () {
      final base = _canvas(64, 64);
      final layer = WrapLayer.text(
        id: 't',
        text: 'TESLA',
      ).copyWith(visible: false);

      final result = WrapCompositor.composite(
        base: base,
        layers: [layer],
        width: 64,
        height: 64,
      )!;

      final decoded = img.decodePng(result)!;
      final original = img.decodePng(base)!;
      expect(
        decoded.getBytes(order: img.ChannelOrder.rgba),
        original.getBytes(order: img.ChannelOrder.rgba),
      );
    });

    test('draws text onto the canvas', () {
      final result = WrapCompositor.composite(
        base: _canvas(256, 256),
        layers: [WrapLayer.text(id: 't', text: 'TESLA', scale: 0.2)],
        width: 256,
        height: 256,
      )!;

      final decoded = img.decodePng(result)!;
      // The middle of the canvas is where the text is centred.
      var bright = 0;
      for (var y = 100; y < 160; y++) {
        for (var x = 60; x < 200; x++) {
          if (decoded.getPixel(x, y).r > 200) bright++;
        }
      }
      expect(bright, greaterThan(100));
    });

    test('paints brush strokes', () {
      final stroke = WrapLayer.brush(
        id: 'b',
        color: 0xFFFF0000,
        scale: 0.03,
      ).copyWith(points: [0.1, 0.5, 0.9, 0.5]);

      final result = WrapCompositor.composite(
        base: _canvas(200, 200),
        layers: [stroke],
        width: 200,
        height: 200,
      )!;

      final decoded = img.decodePng(result)!;
      final pixel = decoded.getPixel(100, 100);
      expect(pixel.r, greaterThan(180));
      expect(pixel.g, lessThan(80));
    });

    test('scales a logo to the layer size', () {
      final logo = _canvas(64, 64, r: 255, g: 255, b: 255);
      final result = WrapCompositor.composite(
        base: _canvas(256, 256),
        layers: [
          WrapLayer.image(id: 'l', name: 'logo', bytes: logo, scale: 0.5),
        ],
        width: 256,
        height: 256,
      )!;

      final decoded = img.decodePng(result)!;
      // 50% of the width, centred: the centre is inside the logo.
      expect(decoded.getPixel(128, 128).r, greaterThan(200));
      // Well outside it the base colour is untouched.
      expect(decoded.getPixel(4, 4).r, lessThan(50));
    });

    test('resizes the base to the export size', () {
      final result = WrapCompositor.composite(
        base: _canvas(40, 40),
        layers: [WrapLayer.text(id: 't', text: 'X')],
        width: 128,
        height: 96,
      )!;

      final decoded = img.decodePng(result)!;
      expect(decoded.width, 128);
      expect(decoded.height, 96);
    });

    test('reports an unreadable base instead of throwing', () {
      expect(
        WrapCompositor.composite(
          base: Uint8List.fromList([1, 2, 3]),
          layers: [WrapLayer.text(id: 't', text: 'X')],
          width: 64,
          height: 64,
        ),
        isNull,
      );
    });
  });

  testWidgets('a text layer can be dragged to a new position', (tester) async {
    double? movedX;
    double? movedY;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              height: 300,
              child: LayerCanvas(
                design: MemoryImage(_canvas(64, 64)),
                layers: [WrapLayer.text(id: 't', text: 'MOVE', scale: 0.15)],
                aspectRatio: 1,
                onLayerMoved: (index, x, y) {
                  movedX = x;
                  movedY = y;
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.drag(find.text('MOVE'), const Offset(45, 30));
    await tester.pumpAndSettle();

    expect(movedX, isNotNull);
    expect(movedY, isNotNull);
    expect(movedX!, greaterThan(0.5));
    expect(movedY!, greaterThan(0.5));
  });

  testWidgets('the canvas keeps the design aspect ratio in a wide box', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 200,
              child: LayerCanvas(
                design: MemoryImage(_canvas(64, 64)),
                layers: const [],
                aspectRatio: 2,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // The square design would be stretched to 400 px wide without the ratio;
    // with 2:1 it fills the 400x200 box exactly.
    final canvas = tester.getSize(
      find.descendant(
        of: find.byType(LayerCanvas),
        matching: find.byType(GestureDetector),
      ),
    );
    expect(canvas.width, 400);
    expect(canvas.height, 200);
  });
}
