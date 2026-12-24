import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tesla_custom_wraps/models/wrap_layer.dart';
import 'package:tesla_custom_wraps/screens/gallery_page.dart';
import 'package:tesla_custom_wraps/screens/home_page.dart';
import 'package:tesla_custom_wraps/screens/studio_page.dart';
import 'package:tesla_custom_wraps/services/ai_service.dart';
import 'package:tesla_custom_wraps/services/vehicle_service.dart';
import 'package:tesla_custom_wraps/state/app_scope.dart';
import 'package:tesla_custom_wraps/state/app_state.dart';
import 'package:tesla_custom_wraps/widgets/layer_canvas.dart';

Uint8List _png(int r, int g, int b) {
  final image = img.Image(width: 8, height: 8, numChannels: 4);
  img.fill(image, color: img.ColorRgba8(r, g, b, 255));
  return img.encodePng(image);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('layer hit testing', () {
    testWidgets('a drag picks the layer under the pointer, not the topmost one',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(500, 375));
      final moved = <int>[];
      final layers = [
        WrapLayer.text(id: 'a', text: 'LEFT', scale: 0.12).copyWith(
          x: 0.25,
          y: 0.25,
        ),
        WrapLayer.text(id: 'b', text: 'RIGHT', scale: 0.12).copyWith(
          x: 0.75,
          y: 0.75,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LayerCanvas(
              design: MemoryImage(_png(0, 0, 0)),
              layers: layers,
              aspectRatio: 4 / 3,
              onLayerMoved: (index, x, y) => moved.add(index),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.drag(find.text('LEFT'), const Offset(20, 20));
      await tester.pumpAndSettle();

      expect(moved, [0]);
    });
  });

  group('home page responsive hero', () {
    testWidgets('narrow hero preview has a bounded height', (tester) async {
      tester.view.physicalSize = const Size(780, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        AppScope(
          state: AppState(aiService: AiService()),
          child: const MaterialApp(home: HomePage()),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      final hero = find.byWidgetPredicate(
        (widget) =>
            widget is Image &&
            widget.image is AssetImage &&
            (widget.image as AssetImage).assetName == 'images/hero-wraps.jpg',
      );
      expect(hero, findsOneWidget);
      final size = tester.getSize(hero);
      expect(size.height.isFinite, isTrue);
      expect(size.height, greaterThan(100));
      expect(size.height, lessThanOrEqualTo(360));
    });
  });

  group('studio dialogs on a phone', () {
    testWidgets('sticker picker and layers dialog fit a 360 px phone',
        (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final state = AppState(aiService: AiService());
      await state.load();
      final vehicle = VehicleService.getVehicles().first;
      final preset = await loadPresetDesign(
        vehicle,
        '${vehicle.folder}/example/Camo_Blue.png',
      );

      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            home: StudioPage(vehicle: vehicle, initialDesign: preset),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Layers'));
      await tester.pumpAndSettle();
      expect(find.text('LAYERS'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('CLOSE'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Sticker'));
      await tester.pumpAndSettle();
      expect(find.text('STICKERS'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('CLOSE'));
      await tester.pumpAndSettle();
    });

    testWidgets('one undo reverts a whole slider drag', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final state = AppState(aiService: AiService());
      await state.load();
      final vehicle = VehicleService.getVehicles().first;
      final preset = await loadPresetDesign(
        vehicle,
        '${vehicle.folder}/example/Camo_Blue.png',
      );
      state.setLayers(preset.id, [
        WrapLayer.text(id: 't', text: 'SIZE ME', scale: 0.2),
      ]);

      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            home: StudioPage(vehicle: vehicle, initialDesign: preset),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Layers'));
      await tester.pumpAndSettle();

      final sliders = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(Slider),
      );
      expect(sliders, findsWidgets);
      // First slider in the tile is the size control.
      await tester.ensureVisible(sliders.first);
      await tester.pumpAndSettle();
      await tester.drag(sliders.first, const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(state.layersFor(preset.id).first.scale, greaterThan(0.2));

      await tester.tap(find.text('CLOSE'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Undo'));
      await tester.pumpAndSettle();
      expect(state.layersFor(preset.id).first.scale, closeTo(0.2, 0.0001));
    });
  });
}
