import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tesla_custom_wraps/models/tesla_model.dart';
import 'package:tesla_custom_wraps/models/wrap_layer.dart';
import 'package:tesla_custom_wraps/screens/gallery_page.dart';
import 'package:tesla_custom_wraps/screens/studio_page.dart';
import 'package:tesla_custom_wraps/services/ai_service.dart';
import 'package:tesla_custom_wraps/services/layer_store.dart';
import 'package:tesla_custom_wraps/services/prompt_builder.dart';
import 'package:tesla_custom_wraps/services/vehicle_service.dart';
import 'package:tesla_custom_wraps/state/app_scope.dart';
import 'package:tesla_custom_wraps/state/app_state.dart';

/// A plain PNG the fake provider hands back.
List<int> _solidPng() {
  final image = img.Image(width: 256, height: 256);
  img.fill(image, color: img.ColorRgb8(20, 90, 160));
  return img.encodePng(image);
}

/// A service that answers every request with a solid PNG and records the
/// prompts it was asked for.
class _RecordingClient {
  final List<Uri> requests = <Uri>[];

  AiService get service => AiService(
    client: MockClient((request) async {
      requests.add(request.url);
      return http.Response.bytes(_solidPng(), 200);
    }),
  );
}

Future<void> _pumpStudio(
  WidgetTester tester,
  AppState state, {
  Size size = const Size(1920, 1080),
  TeslaModel? vehicle,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    AppScope(
      state: state,
      child: MaterialApp(
        home: StudioPage(
          vehicle: vehicle ?? VehicleService.getVehicles().first,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({
      'ai.provider_id': 'pollinations-flux',
    });
  });

  testWidgets('an empty prompt still generates a wrap', (tester) async {
    final recording = _RecordingClient();
    final state = AppState(aiService: recording.service);
    await state.load();

    await _pumpStudio(tester, state);

    final generate = find.bySemanticsLabel('Generate wrap design');
    await tester.ensureVisible(generate);
    await tester.pumpAndSettle();
    await tester.tap(generate);
    await tester.pumpAndSettle();

    // A design was produced without typing anything.
    expect(state.history, hasLength(1));
    expect(state.history.first.prompt.trim(), isNotEmpty);
    expect(recording.requests, hasLength(1));

    // The invented concept is in the prompt box and in the request.
    final controllerText = tester
        .widget<TextField>(find.byType(TextField).last)
        .controller!
        .text;
    expect(controllerText, isNotEmpty);
    expect(
      Uri.decodeFull(recording.requests.first.path),
      contains(controllerText.split(',').first.trim()),
    );
  });

  testWidgets('SURPRISE ME picks a style and generates', (tester) async {
    final recording = _RecordingClient();
    final state = AppState(aiService: recording.service);
    await state.load();

    await _pumpStudio(tester, state);

    final surprise = find.bySemanticsLabel('Surprise me with a wrap');
    await tester.ensureVisible(surprise);
    await tester.pumpAndSettle();
    await tester.tap(surprise);
    await tester.pumpAndSettle();

    expect(state.history, hasLength(1));
    expect(recording.requests, hasLength(1));
  });

  testWidgets('the idea chips fill the prompt', (tester) async {
    final state = AppState(aiService: AiService());
    await state.load();

    await _pumpStudio(tester, state);

    // The generator offers one chip per idea, labelled with its style.
    final chips = find.byType(ActionChip);
    expect(chips, findsWidgets);

    await tester.ensureVisible(chips.first);
    await tester.pumpAndSettle();
    await tester.tap(chips.first);
    await tester.pumpAndSettle();

    final controller = tester
        .widget<TextField>(find.byType(TextField).last)
        .controller!;
    expect(controller.text.trim(), isNotEmpty);
  });

  testWidgets('the tool rail edits the layer stack', (tester) async {
    final recording = _RecordingClient();
    final state = AppState(aiService: recording.service);
    await state.load();

    await _pumpStudio(tester, state);

    // Without a design the tool starts a blank canvas and opens its dialog
    // instead of turning the tap into a toast telling the user what to do.
    await tester.tap(find.byTooltip('Text'));
    await tester.pumpAndSettle();
    expect(find.text('ADD TEXT'), findsOneWidget);
    await tester.tap(find.text('CANCEL'));
    await tester.pumpAndSettle();
    expect(state.history, hasLength(1));

    // Generate, then add text.
    final generate = find.bySemanticsLabel('Generate wrap design');
    await tester.ensureVisible(generate);
    await tester.pumpAndSettle();
    await tester.tap(generate);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Text'));
    await tester.pumpAndSettle();
    expect(find.text('ADD TEXT'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'TESLA');
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();

    final design = state.history.first;
    expect(state.layersFor(design.id), hasLength(1));
    expect(state.layersFor(design.id).first.text, 'TESLA');

    // Undo removes it again.
    await tester.tap(find.byTooltip('Undo'));
    await tester.pumpAndSettle();
    expect(state.layersFor(design.id), isEmpty);

    // Redo brings it back.
    await tester.tap(find.byTooltip('Redo'));
    await tester.pumpAndSettle();
    expect(state.layersFor(design.id), hasLength(1));
  });

  testWidgets('a preset design opens loaded and exports', (tester) async {
    final state = AppState(aiService: AiService());
    await state.load();

    final vehicle = VehicleService.getVehicles().firstWhere(
      (v) => v.id == 'model3',
    );
    final preset = await loadPresetDesign(
      vehicle,
      '${vehicle.folder}/example/Cosmic_Burst.png',
    );

    // Open the studio the way the gallery does: with the preset already
    // loaded as the starting design.
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          home: StudioPage(vehicle: vehicle, initialDesign: preset),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('PICK A READY-MADE WRAP OR START BLANK'), findsNothing);
    expect(find.byTooltip('Text'), findsOneWidget);

    await tester.tap(find.byTooltip('Text'));
    await tester.pumpAndSettle();
    expect(find.text('ADD TEXT'), findsOneWidget);
  });

  test('preset loader conforms square Tesla examples to the template', () async {
    final vehicle = VehicleService.getVehicles().firstWhere(
      (v) => v.id == 'cybertruck',
    );
    // Tesla ships five Cybertruck examples as 1024x1024 squares while the
    // template is 1024x768. Opening one must crop it exactly like export does,
    // otherwise the preview and the 3D car show a different design.
    final design = await loadPresetDesign(
      vehicle,
      'cybertruck/example/Ani.png',
    );
    final decoded = img.decodePng(design.bytes)!;
    expect(decoded.width, vehicle.templateWidth);
    expect(decoded.height, vehicle.templateHeight);
  });

  testWidgets('a reopened preset restores saved layers and history', (
    tester,
  ) async {
    final state = AppState(aiService: AiService());
    await state.load();

    final vehicle = VehicleService.getVehicles().firstWhere(
      (v) => v.id == 'model3',
    );
    final preset = await loadPresetDesign(
      vehicle,
      '${vehicle.folder}/example/Cosmic_Burst.png',
    );
    state.setLayers(preset.id, [
      WrapLayer.text(id: 'saved_text', text: 'PERSIST QA'),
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
    expect(
      state.history.any((design) => design.id == preset.id),
      isTrue,
      reason: 'The active preset should appear in the history strip',
    );
    expect(state.layersFor(preset.id), hasLength(1));

    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('PERSIST QA'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('layers saved before a slow load still reach the studio', (
    tester,
  ) async {
    final vehicle = VehicleService.getVehicles().firstWhere(
      (v) => v.id == 'model3',
    );
    final preset = await loadPresetDesign(
      vehicle,
      '${vehicle.folder}/example/Cosmic_Burst.png',
    );
    SharedPreferences.setMockInitialValues({
      'design.layers': jsonEncode({
        preset.id: [
          WrapLayer.text(id: 'slow_text', text: 'SLOW LOAD QA').toJson(),
        ],
      }),
    });

    final store = _DelayedLayerStore();
    final state = AppState(aiService: AiService(), layerStore: store);
    final loading = state.load();

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          home: StudioPage(vehicle: vehicle, initialDesign: preset),
        ),
      ),
    );
    await tester.pump();

    store.gate.complete();
    await loading;
    await tester.pumpAndSettle();

    expect(state.layersFor(preset.id), hasLength(1));
    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('SLOW LOAD QA'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('zoom controls change the preview scale', (tester) async {
    final state = AppState(aiService: AiService());
    await state.load();
    await _pumpStudio(tester, state);

    List<double> scales() => tester
        .widgetList<Transform>(find.byType(Transform))
        .map((widget) => widget.transform.storage[0])
        .toList();

    expect(scales().any((scale) => scale == 1), isTrue);
    await tester.tap(find.byTooltip('Zoom In'));
    await tester.pumpAndSettle();
    expect(scales().any((scale) => scale > 1), isTrue);

    await tester.tap(find.byTooltip('Zoom to fit'));
    await tester.pumpAndSettle();
    expect(scales().any((scale) => scale == 1), isTrue);
  });

  testWidgets('start blank creates an editable design', (tester) async {
    final state = AppState(aiService: AiService());
    await state.load();

    await _pumpStudio(tester, state);

    await tester.ensureVisible(find.bySemanticsLabel('Start blank canvas'));
    await tester.tap(find.bySemanticsLabel('Start blank canvas'));
    await tester.pumpAndSettle();

    expect(state.history, hasLength(1));
    expect(state.history.first.prompt, 'Blank canvas');
    expect(find.text('PICK A READY-MADE WRAP OR START BLANK'), findsNothing);
    // Starting blank does not leak the design's internal name into the AI
    // prompt box.
    final promptField = tester.widget<TextField>(find.byType(TextField).first);
    expect(promptField.controller!.text, isEmpty);
  });

  testWidgets('the layer panel toggles visibility and deletes', (tester) async {
    final recording = _RecordingClient();
    final state = AppState(aiService: recording.service);
    await state.load();

    await _pumpStudio(tester, state);
    final generate = find.bySemanticsLabel('Generate wrap design');
    await tester.ensureVisible(generate);
    await tester.pumpAndSettle();
    await tester.tap(generate);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Text'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'HELLO');
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();

    final design = state.history.first;

    await tester.tap(find.byTooltip('Layers'));
    await tester.pumpAndSettle();
    expect(find.text('LAYERS'), findsOneWidget);

    await tester.tap(find.byTooltip('Hide layer'));
    await tester.pumpAndSettle();
    expect(state.layersFor(design.id).first.visible, isFalse);

    await tester.tap(find.byTooltip('Delete layer'));
    await tester.pumpAndSettle();
    expect(state.layersFor(design.id), isEmpty);
  });

  testWidgets('the 3D tab is available and reports missing models', (
    tester,
  ) async {
    final state = AppState(aiService: AiService());
    await state.load();

    await _pumpStudio(tester, state);

    await tester.tap(find.widgetWithText(ChoiceChip, '3D'));
    await tester.pumpAndSettle();

    // The tests run on the Dart VM, so the viewer reports that the 3D preview
    // is a browser feature instead of rendering an empty box.
    expect(
      find.text(
        'The 3D preview runs in the browser build. This platform shows the '
        'vehicle reference render.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Model S now has a model and offers the 3D tab', (tester) async {
    final state = AppState(aiService: AiService());
    await state.load();

    final modelS = VehicleService.getVehicles().firstWhere(
      (vehicle) => vehicle.id == 'models-2021',
    );

    expect(modelS.glbPath, isNotNull);

    await _pumpStudio(tester, state, vehicle: modelS);

    expect(find.widgetWithText(ChoiceChip, '2D'), findsOneWidget);
    expect(find.widgetWithText(ChoiceChip, '3D'), findsOneWidget);
  });

  testWidgets('full screen gives the preview the whole window', (tester) async {
    final state = AppState(aiService: AiService());
    await state.load();

    await _pumpStudio(tester, state);

    await tester.tap(find.widgetWithText(ChoiceChip, '3D'));
    await tester.pumpAndSettle();
    expect(find.text('AI DESIGNER'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Full screen 3D preview'));
    await tester.pumpAndSettle();
    expect(find.text('AI DESIGNER'), findsNothing);
    expect(
      find.bySemanticsLabel('Exit full screen 3D preview'),
      findsOneWidget,
    );

    await tester.tap(find.bySemanticsLabel('Exit full screen 3D preview'));
    await tester.pumpAndSettle();
    expect(find.text('AI DESIGNER'), findsOneWidget);
  });

  testWidgets('export includes the layer stack', (tester) async {
    final recording = _RecordingClient();
    final state = AppState(aiService: recording.service);
    await state.load();

    await _pumpStudio(tester, state);
    final generate = find.bySemanticsLabel('Generate wrap design');
    await tester.ensureVisible(generate);
    await tester.pumpAndSettle();
    await tester.tap(generate);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Text'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'TESLA');
    await tester.tap(find.text('ADD'));
    await tester.pumpAndSettle();

    // Export is wired to the composited artwork; on the test platform the
    // file saver reports that it could not write, which the studio surfaces
    // instead of throwing.
    await tester.tap(find.bySemanticsLabel('Export wrap design'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.byType(SnackBar), findsWidgets);
  });

  testWidgets('the empty studio can browse ready-made wraps', (tester) async {
    final state = AppState(aiService: AiService());
    await state.load();
    await _pumpStudio(tester, state);

    await tester.tap(find.text('BROWSE READY-MADE WRAPS'));
    await tester.pumpAndSettle();
    expect(find.text('READY-MADE WRAPS'), findsOneWidget);

    final tiles = find.bySemanticsLabel(RegExp(r'^Open Cybertruck wrap'));
    expect(tiles, findsWidgets);
    await tester.ensureVisible(tiles.first);
    await tester.pumpAndSettle();
    await tester.tap(tiles.first);
    await tester.pumpAndSettle();

    expect(state.history, hasLength(1));
    expect(find.text('STUDIO: CYBERTRUCK'), findsOneWidget);
  });

  testWidgets('the studio vehicle picker switches vehicles', (tester) async {
    final state = AppState(aiService: AiService());
    await state.load();
    await _pumpStudio(tester, state);

    await tester.tap(find.byTooltip('Change vehicle'));
    await tester.pumpAndSettle();
    expect(find.text('CHOOSE YOUR TESLA'), findsOneWidget);

    await tester.tap(find.text('Model 3'));
    await tester.pumpAndSettle();
    expect(find.text('STUDIO: MODEL 3'), findsOneWidget);
  });

  testWidgets('the studio install guide explains the Paint Shop steps', (
    tester,
  ) async {
    final state = AppState(aiService: AiService());
    await state.load();
    await _pumpStudio(tester, state);

    await tester.tap(find.byTooltip('How to put it on your Tesla'));
    await tester.pumpAndSettle();
    expect(find.text('PUT IT ON YOUR TESLA'), findsOneWidget);
    expect(find.textContaining('Creations'), findsOneWidget);
    expect(find.textContaining('Toybox'), findsOneWidget);
  });

  testWidgets('a drag moves a text layer on the preview', (tester) async {
    final state = AppState(aiService: AiService());
    await state.load();
    final vehicle = VehicleService.getVehicles().first;
    final preset = await loadPresetDesign(
      vehicle,
      '${vehicle.folder}/example/Camo_Blue.png',
    );
    state.setLayers(preset.id, [
      WrapLayer.text(id: 'movable', text: 'MOVE ME', scale: 0.12),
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

    // Presets open on the car; the 2D sheet is one tap away.
    await tester.tap(find.widgetWithText(ChoiceChip, '2D'));
    await tester.pumpAndSettle();

    final before = state.layersFor(preset.id).first;
    expect(before.x, 0.5);
    expect(before.y, 0.5);

    await tester.drag(find.text('MOVE ME'), const Offset(60, 40));
    await tester.pumpAndSettle();

    final after = state.layersFor(preset.id).first;
    expect(after.x, greaterThan(before.x));
    expect(after.y, greaterThan(before.y));
  });

  test('the prompt builder keeps an empty concept valid', () {
    // The generator fills the gap, but the builder must stay usable on its
    // own for the command line tool.
    final prompt = WrapPromptBuilder.build(
      concept: '',
      vehicleName: 'Cybertruck',
      style: null,
    );
    expect(prompt, isNotEmpty);
    expect(prompt, contains('Cybertruck'));
  });
}

/// Holds the stored layers until the test releases [gate].
class _DelayedLayerStore extends LayerStore {
  final Completer<void> gate = Completer<void>();

  @override
  Future<Map<String, List<WrapLayer>>> load() async {
    await gate.future;
    return super.load();
  }
}
