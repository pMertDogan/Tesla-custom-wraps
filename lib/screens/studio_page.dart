import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../core/theme.dart';
import '../models/ai_provider.dart';
import '../models/tesla_model.dart';
import '../models/wrap_design.dart';
import '../models/wrap_layer.dart';
import '../services/ai_service.dart';
import '../services/asset_paths.dart';
import '../services/community_service.dart';
import '../services/design_tags.dart';
import '../services/export_service.dart';
import '../services/image_source.dart';
import '../services/platform_support.dart' show isWebPlatform;
import '../services/prompt_builder.dart';
import '../services/share_service.dart';
import '../services/sticker_catalog.dart';
import '../services/template_masker.dart';
import '../services/vehicle_service.dart';
import '../services/vehicle_viewer.dart';
import '../services/wrap_compositor.dart';
import '../services/wrap_ideas.dart';
import '../services/wrap_saver.dart';
import '../state/app_scope.dart';
import '../state/app_state.dart';
import '../widgets/layer_canvas.dart';
import '../widgets/settings_dialog.dart';
import '../widgets/wrap_tile.dart';

/// What the preview area is showing.
///
/// Two views, because there are two things worth looking at: the wrap as it
/// will be exported, and the wrap on the car. The UV template and the
/// reference render used to have tabs of their own, but the template is an
/// implementation detail of the export and the render adds nothing next to the
/// 3D car.
enum PreviewMode {
  /// The generated texture, exactly as it will be exported.
  design,

  /// The vehicle model with the design on its body.
  model3d,

  /// The 2D canvas and the 3D car side by side (stacked on phones), with every
  /// stroke and layer change painted onto the car live.
  split,
}

/// The design screen: prompt in, Tesla ready wrap out.
class StudioPage extends StatefulWidget {
  /// The vehicle the wrap is designed for.
  final TeslaModel vehicle;

  /// Optional ready-made wrap to open with, e.g. picked from the gallery.
  ///
  /// When set, the studio loads those bytes as the starting design so the
  /// user can preview it on the car, tweak it with layers and export it
  /// without generating anything.
  final WrapDesign? initialDesign;

  /// Creates the studio.
  const StudioPage({super.key, required this.vehicle, this.initialDesign});

  @override
  State<StudioPage> createState() => _StudioPageState();
}

class _StudioPageState extends State<StudioPage> {
  /// Width at which the studio switches from the three column desktop layout
  /// to the stacked one used on phones and small tablets.
  static const double _wideLayoutBreakpoint = 1100;

  /// Width of the prompt sidebar in the desktop layout.
  static const double _sidebarWidth = 350;

  /// Colours offered for text and brush layers.
  static const List<int> _layerColors = [
    0xFFFFFFFF,
    0xFF111111,
    0xFFE31937,
    0xFF3D7BFF,
    0xFFF5C542,
    0xFF22C55E,
  ];

  final TextEditingController _promptController = TextEditingController();
  final WrapIdeaGenerator _ideas = WrapIdeaGenerator();

  WrapDesign? _design;
  Uint8List? _templateBytes;
  PanelMask? _mask;

  /// In-flight template load, shared by every action that needs the mask.
  Future<void>? _templateLoad;

  /// True until the first template load attempt finishes. The template card
  /// shows a neutral loading line meanwhile instead of claiming the panel
  /// mask is unavailable.
  bool _templateLoading = true;

  /// Unmasked provider output for every design in the session, keyed by
  /// design id.
  ///
  /// The exporter applies the panel mask itself, so it needs the artwork as
  /// the provider returned it. Keeping the bytes per design means picking an
  /// older design from the history strip exports that design and not the one
  /// that happened to be generated last.
  /// PNG bytes of the bundled sticker pack, keyed by catalog id.
  Map<String, Uint8List> _stickerAssets = const <String, Uint8List>{};

  /// Undo history of the layer stack of the selected design.
  final List<List<WrapLayer>> _undo = <List<WrapLayer>>[];
  final List<List<WrapLayer>> _redo = <List<WrapLayer>>[];

  /// True while a slider gesture in the layers panel already pushed an undo
  /// snapshot, so a drag adds one history step instead of dozens.
  bool _layerSliderUndoPushed = false;

  /// The design the layer stack widgets are showing.
  String? _layersDesignId;
  List<WrapLayer> _layers = <WrapLayer>[];

  bool _isGenerating = false;
  bool _isExporting = false;
  bool _isMasking = false;
  bool _isPublishing = false;

  /// Debounce + serialisation for live 3D texture updates while drawing.
  Timer? _liveTimer;
  bool _liveBusy = false;
  bool _liveDirty = false;

  /// Points of the brush stroke currently being drawn, for the live car.
  List<double>? _liveStroke;

  /// Whether the next drag on the canvas paints a brush stroke.
  bool _drawing = false;
  int _brushColor = 0xFFFFFFFF;
  double _brushSize = 0.025;

  String _styleId = WrapStyle.presets.first.id;
  PreviewMode _mode = PreviewMode.design;
  double _overlayOpacity = 1;
  double _zoom = 1;
  bool _viewerExpanded = false;
  bool _mobilePanelCollapsed = false;
  bool _didRestoreInitialDesign = false;

  /// Last generation error, shown inline until the next attempt.
  String? _lastError;

  /// When the keyless provider accepts its next request (45 s free tier).
  DateTime? _freeReadyAt;
  Timer? _cooldownTimer;

  /// 3D camera state mirrored in the toolbar.
  bool _autoRotate = false;
  String _cameraView = 'three-quarter';
  bool _savingPreview = false;
  final Set<String> _openParts = <String>{};

  /// Ideas offered under the prompt box.
  late List<WrapIdea> _suggestions = _ideas.ideas();

  @override
  void initState() {
    super.initState();
    final initial = widget.initialDesign;
    if (initial != null) {
      _design = initial;
      _layersDesignId = initial.id;
    }
    _templateLoad = _loadTemplate();
    _loadStickers();
  }

  Future<void> _loadStickers() async {
    final loaded = await StickerCatalog.loadAll();
    if (!mounted) return;
    setState(() => _stickerAssets = loaded);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    final initial = widget.initialDesign;
    if (initial == null) return;
    final state = AppScope.read(context);

    // AppState.load() is asynchronous and may finish after the first frame.
    // Restore the saved stack whenever it becomes available, not only on the
    // first dependency pass; otherwise a fast gallery tap loses the layers
    // that are already in local storage.
    if (_layers.isEmpty) {
      final stored = state.layersFor(initial.id);
      if (stored.isNotEmpty) _layers = List.of(stored);
    }

    if (_didRestoreInitialDesign) return;
    _didRestoreInitialDesign = true;

    // Notifying AppScope synchronously here would mark it dirty during its
    // child's first build. Register the gallery pick after that frame instead.
    if (!state.history.any((design) => design.id == initial.id)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (!state.history.any((design) => design.id == initial.id)) {
          state.addDesign(initial);
        }
      });
    }
  }

  @override
  void dispose() {
    _cooldownTimer?.cancel();
    _liveTimer?.cancel();
    _promptController.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------
  // Design and generation
  // ---------------------------------------------------------------------

  Future<void> _loadTemplate() async {
    Uint8List? bytes;
    PanelMask? mask;
    try {
      final data = await rootBundle.load(widget.vehicle.templatePath);
      bytes = data.buffer.asUint8List();
      mask = TemplateMasker.buildMask(bytes);
    } on Object {
      // A missing asset throws a `FlutterError`, which is an `Error` and not
      // an `Exception`. Catching only `Exception` here would leave an
      // unhandled async error in the zone and take the release build down.
      //
      // Losing the template only costs the panel mask; the studio still
      // works with the raw design.
    }
    if (!mounted) return;
    setState(() {
      _templateBytes = bytes;
      _mask = mask;
      _templateLoading = false;
    });
  }

  /// Waits for the template to finish loading (or fail) and returns its bytes.
  Future<Uint8List?> _waitForTemplate() async {
    if (_templateBytes != null) return _templateBytes;
    final pending = _templateLoad;
    if (pending != null) await pending;
    return _templateBytes;
  }

  /// Makes sure there is a design to add layers to.
  ///
  /// Tapping Draw, Text, Logo or Layers in a fresh studio used to answer with
  /// a toast telling the user to start blank first. Starting the blank canvas
  /// for them removes that dead end: the tool does what its label says.
  Future<bool> _ensureDesign() async {
    if (_design != null) return true;
    await _startBlankCanvas(announce: false);
    return _design != null;
  }

  /// Generates a wrap.
  ///
  /// An empty prompt is not an error: the studio invents a concept for the
  /// selected style, so pressing GENERATE WRAP always produces a design.
  Future<void> _generate({WrapIdea? idea}) async {
    final state = AppScope.read(context);
    final provider = state.provider;

    if (provider.requiresApiKey && !state.settings.hasApiKey) {
      _notify('Add your API key in Settings to generate a wrap.');
      await SettingsDialog.show(context);
      return;
    }
    if (_freeCoolingDown) return;

    // Give the template load a chance to finish so the first generation of a
    // session is masked and cropped like every later one.
    if (_templateBytes == null) {
      await _waitForTemplate();
      if (!mounted) return;
    }

    var concept = _promptController.text.trim();
    var styleId = _styleId;
    WrapIdea? invented;

    if (idea != null) {
      concept = idea.concept;
      styleId = idea.style.id;
      invented = idea;
    } else if (concept.isEmpty) {
      final generated = _ideas.idea(style: WrapStyle.byId(_styleId));
      concept = generated.concept;
      styleId = generated.style.id;
      invented = generated;
    }

    if (invented != null && _promptController.text.trim().isEmpty) {
      _promptController.text = concept;
    }

    final startedAt = DateTime.now();

    setState(() {
      _isGenerating = true;
      _styleId = styleId;
      _lastError = null;
    });

    String? failure;
    try {
      final prompt = WrapPromptBuilder.build(
        concept: concept,
        vehicleName: widget.vehicle.name,
        style: WrapStyle.byId(styleId).hint,
        hasReferenceTemplate: _templateBytes != null,
        flatPatternOnly: !provider.followsReferenceLayout,
      );

      final result = await state.aiService.generate(
        provider: provider,
        settings: state.settings,
        prompt: prompt,
        referenceImage: _templateBytes,
        aspectRatio: widget.vehicle.aspectRatio,
        width: widget.vehicle.templateWidth,
        height: widget.vehicle.templateHeight,
      );

      final design = await _conform(result.bytes, concept);

      state.addDesign(design);

      if (!mounted) return;
      setState(() {
        _design = design;
        _layersDesignId = design.id;
        _layers = <WrapLayer>[];
        _undo.clear();
        _redo.clear();
        // A freshly generated wrap is a full-body artwork: show it on the car
        // first. The flat print file is one tap away under DESIGN.
        _mode = PreviewMode.model3d;
        _cameraView = 'three-quarter';
        _autoRotate = false;
        _lastError = null;
        _mobilePanelCollapsed = _isPortraitPhone(context);
      });
      _notify(
        '${invented == null ? 'Wrap generated' : 'Wrap invented and generated'} '
        'with ${provider.label}.'
        '${result.cost == null ? '' : ' Cost: \$${result.cost!.toStringAsFixed(4)}'}'
        '${result.units == null ? '' : ' Usage: ${result.units} neurons'}',
      );
    } on AiException catch (error) {
      failure = error.message;
      _fail(error.message);
    } on ExportException catch (error) {
      failure = error.message;
      _fail(error.message);
    } on Object catch (error) {
      const message = 'The wrap could not be generated. Try again.';
      failure = message;
      _fail(message);
      debugPrint('Wrap generation failed: $error');
    } finally {
      if (mounted) {
        setState(() => _isGenerating = false);
      }
      // The keyless provider answers one request per 45 seconds per address.
      // Start the wait at the moment of the request, not at the reply, so a
      // slow response does not push the next allowed request further out.
      if (!provider.requiresApiKey) {
        _armFreeCooldown(startedAt, failure);
      }
    }
  }

  /// Whether the keyless provider's 45 second window is still closed.
  bool get _freeCoolingDown {
    final readyAt = _freeReadyAt;
    return readyAt != null && DateTime.now().isBefore(readyAt);
  }

  /// Whole seconds until the keyless provider accepts another request.
  int get _freeCooldownSeconds {
    final readyAt = _freeReadyAt;
    if (readyAt == null) return 0;
    final ms = readyAt.difference(DateTime.now()).inMilliseconds;
    return ms <= 0 ? 0 : (ms / 1000).ceil();
  }

  /// Closes the keyless provider's 45 second window after an attempt.
  void _armFreeCooldown(DateTime startedAt, String? failure) {
    var readyAt = startedAt.add(const Duration(seconds: 45));
    if (failure != null) {
      final match = RegExp(
        r'try again in (\d+) seconds',
        caseSensitive: false,
      ).firstMatch(failure);
      if (match != null) {
        readyAt = DateTime.now().add(
          Duration(seconds: int.parse(match.group(1)!)),
        );
      }
    }
    if (!readyAt.isAfter(DateTime.now())) {
      if (mounted) setState(() => _freeReadyAt = null);
      return;
    }
    if (mounted) setState(() => _freeReadyAt = readyAt);
    _cooldownTimer?.cancel();
    _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_freeReadyAt == null || !DateTime.now().isBefore(_freeReadyAt!)) {
        timer.cancel();
        setState(() => _freeReadyAt = null);
      } else {
        setState(() {});
      }
    });
  }

  /// Records a generation error so the sidebar can show it inline.
  void _fail(String message) {
    if (!mounted) return;
    setState(() => _lastError = message);
  }

  /// Generates a wrap from a randomly invented style and concept.
  Future<void> _surpriseMe() async {
    if (_freeCoolingDown) return;
    final idea = _ideas.idea();
    setState(() {
      _suggestions = _ideas.ideas();
      _styleId = idea.style.id;
      _lastError = null;
    });
    _promptController.text = idea.concept;
    await _generate(idea: idea);
  }

  /// Fills the prompt box with [idea] instead of generating straight away.
  void _applyIdea(WrapIdea idea) {
    setState(() => _styleId = idea.style.id);
    _promptController.text = idea.concept;
  }

  /// Loads a preset design (gallery pick) into the studio.
  ///
  /// Loads the asset bytes, conforms them to this vehicle's template and
  /// makes the result the active design, ready for 3D preview and export.
  ///
  /// Returns false (and notifies) when the asset cannot be loaded or decoded.
  Future<bool> loadPreset(String assetPath, String label) async {
    try {
      final data = await rootBundle.load(assetPath);
      final bytes = data.buffer.asUint8List();
      final design = await _conform(bytes, label);
      if (!mounted) return false;
      _loadReadyDesign(design);
      setState(() {
        _mode = PreviewMode.model3d;
        _cameraView = 'three-quarter';
        _autoRotate = false;
        _mobilePanelCollapsed = _isPortraitPhone(context);
      });
      _notify(
        'Preset "$label" loaded. Preview it on the car, tweak it, or export it.',
      );
      return true;
    } on Object catch (error) {
      debugPrint('Preset load failed: $error');
      if (mounted) _notify('Could not load preset "$label".');
      return false;
    }
  }

  /// Starts a blank canvas the user can draw, text and logo onto.
  Future<void> _startBlankCanvas({bool announce = true}) async {
    final bytes = await _waitForTemplate();
    if (!mounted) return;
    if (bytes == null) {
      _notify(
        'The template could not be loaded. Reload the page and try again.',
      );
      return;
    }
    // A template is a line-art guide, not a blank design. Start from white
    // panel pixels so its black cut lines never appear on the car.
    final mask = _mask ?? TemplateMasker.buildMask(bytes);
    final blank = mask == null ? bytes : TemplateMasker.blankCanvas(mask);
    final design = await _conform(blank, 'Blank canvas');
    if (!mounted) return;
    _loadReadyDesign(design);
    // White is useful over dark presets but invisible on a blank white wrap.
    setState(() => _brushColor = 0xFF111111);
    if (announce) {
      _notify('Blank canvas ready. Use Draw, Text or Logo to make it yours.');
    }
  }

  /// Loads a ready-made wrap (gallery preset or blank canvas) into the
  /// studio.
  ///
  /// Registers it in the session history so it survives the history-strip
  /// filtering, then makes it the active design. Template conforming happens
  /// in [_selectDesign] callers via [_conform]; presets are loaded already
  /// template-sized, blank canvases come from the edited template.
  void _loadReadyDesign(WrapDesign design) {
    final state = AppScope.read(context);
    if (!state.history.any((d) => d.id == design.id)) {
      state.addDesign(design);
    }
    if (!mounted) return;
    _resetLiveTextureCache();
    setState(() {
      _design = design;
      _layersDesignId = design.id;
      _layers = List.of(state.layersFor(design.id));
      _undo.clear();
      _redo.clear();
      _drawing = false;
      _mode = PreviewMode.design;
      _lastError = null;
    });
  }

  /// Drops pending live state whenever the active design changes.
  ///
  /// The viewer is keyed by design, so changing designs re-attaches the model
  /// and `viewer.js` drops its live base canvas; the next edit prepares a new
  /// base for the design on screen.
  void _resetLiveTextureCache() {
    _liveTimer?.cancel();
    _liveStroke = null;
    _liveDirty = false;
  }

  /// Crops the design to the vehicle template and clips it to the panels.
  Future<WrapDesign> _conform(Uint8List bytes, String concept) async {
    final state = AppScope.read(context);
    var working = bytes;

    if (_mask != null) {
      setState(() => _isMasking = true);
      try {
        final masked = await _applyMask(working, _mask!);
        if (masked != null) working = masked;
      } finally {
        if (mounted) setState(() => _isMasking = false);
      }
    }

    return WrapDesign(
      id: 'wrap_${DateTime.now().microsecondsSinceEpoch}',
      modelId: widget.vehicle.id,
      prompt: concept,
      bytes: working,
      mimeType: 'image/png',
      providerId: state.provider.id,
      createdAt: DateTime.now(),
    );
  }

  Future<Uint8List?> _applyMask(Uint8List bytes, PanelMask mask) async {
    final cropped = WrapExporter.coverCropToTemplate(
      bytes,
      templateWidth: widget.vehicle.templateWidth,
      templateHeight: widget.vehicle.templateHeight,
    );
    if (cropped == null) return null;
    return TemplateMasker.applyMask(cropped, mask);
  }

  // ---------------------------------------------------------------------
  // Layers
  // ---------------------------------------------------------------------

  /// Loads the stored stack of [design] into the editor.
  void _selectDesign(AppState state, WrapDesign design) {
    _resetLiveTextureCache();
    setState(() {
      _design = design;
      _layersDesignId = design.id;
      _layers = List.of(state.layersFor(design.id));
      _undo.clear();
      _redo.clear();
      _drawing = false;
    });
  }

  /// Applies a layer stack change, keeping the undo history.
  ///
  /// [recordUndo] is false for the continuous updates of a slider drag: the
  /// gesture pushes one snapshot on its first change instead, so Undo jumps
  /// back to where the drag started rather than one pixel at a time.
  void _updateLayers(List<WrapLayer> next, {bool recordUndo = true}) {
    final designId = _design?.id;
    if (designId == null) return;

    setState(() {
      if (recordUndo) {
        _undo.add(List.of(_layers));
        if (_undo.length > 30) _undo.removeAt(0);
        _redo.clear();
      }
      _layers = next;
    });
    AppScope.read(context).setLayers(designId, next);
    _scheduleLivePush();
  }

  /// Pushes one undo snapshot at the start of a continuous slider drag.
  void _beginSliderUndo() {
    if (_layerSliderUndoPushed) return;
    _layerSliderUndoPushed = true;
    _undo.add(List.of(_layers));
    if (_undo.length > 30) _undo.removeAt(0);
    _redo.clear();
  }

  void _endSliderUndo() {
    _layerSliderUndoPushed = false;
  }

  void _undoLayers() {
    final designId = _design?.id;
    if (designId == null || _undo.isEmpty) return;
    setState(() {
      _redo.add(List.of(_layers));
      _layers = _undo.removeLast();
    });
    AppScope.read(context).setLayers(designId, _layers);
    _scheduleLivePush();
  }

  void _redoLayers() {
    final designId = _design?.id;
    if (designId == null || _redo.isEmpty) return;
    setState(() {
      _undo.add(List.of(_layers));
      _layers = _redo.removeLast();
    });
    AppScope.read(context).setLayers(designId, _layers);
    _scheduleLivePush();
  }

  Future<void> _addTextLayer() async {
    if (!await _ensureDesign() || !mounted) return;
    await _waitForTemplate();
    if (!mounted) return;
    final layer = await _showTextDialog();
    if (layer == null || !mounted) return;
    final spot = _stickerSpot();
    _updateLayers([
      ..._layers,
      layer.copyWith(x: spot.$1, y: spot.$2),
    ]);
    _notify(
      'Text added. Drag it on the preview to move it; Layers → size, rotate, colour.',
    );
  }

  Future<void> _addLogoLayer() async {
    if (!await _ensureDesign() || !mounted) return;
    await _waitForTemplate();
    if (!mounted) return;
    final picked = await pickImage();
    if (!mounted) return;
    if (picked == null) {
      _notify(
        'No logo selected. The browser file picker is available in the web '
        'build.',
      );
      return;
    }
    final spot = _stickerSpot();
    _updateLayers([
      ..._layers,
      WrapLayer.image(
        id: 'logo_${DateTime.now().microsecondsSinceEpoch}',
        name: picked.name,
        bytes: layerImageBytes(picked.bytes),
      ).copyWith(x: spot.$1, y: spot.$2),
    ]);
    _notify(
      'Logo "${picked.name}" added. Drag it on the preview to move it; '
      'Layers → size, rotate, opacity.',
    );
  }

  /// Adds a sticker from the bundled pack at an on-panel spot.
  Future<void> _addStickerLayer() async {
    if (!await _ensureDesign() || !mounted) return;
    await _waitForTemplate();
    if (!mounted) return;
    if (_stickerAssets.isEmpty) {
      final loaded = await StickerCatalog.loadAll();
      if (!mounted) return;
      setState(() => _stickerAssets = loaded);
    }
    if (!mounted) return;
    if (_stickerAssets.isEmpty) {
      _notify('The sticker pack is still loading. Try again in a moment.');
      return;
    }
    final item = await _showStickerPicker();
    if (item == null || !mounted) return;
    final spot = _stickerSpot();
    _updateLayers([
      ..._layers,
      WrapLayer.sticker(
        id: 'sticker_${DateTime.now().microsecondsSinceEpoch}',
        stickerId: item.id,
        name: item.name,
        scale: item.defaultScale,
        x: spot.$1,
        y: spot.$2,
      ),
    ]);
    _notify(
      'Sticker "${item.name}" added. Drag it on the preview to move it; '
      'Layers → size, rotate, opacity.',
    );
  }

  /// Finds a point well inside a body panel near the canvas centre.
  ///
  /// The UV atlas is mostly empty space between panels, so the geometric
  /// centre can land in a gap where a sticker would vanish on the 3D car.
  /// Walking outwards from the centre for the first solid patch keeps new
  /// stickers visible in both previews.
  (double, double) _stickerSpot() {
    final mask = _mask;
    if (mask == null || mask.width == 0 || mask.height == 0) {
      return (0.5, 0.5);
    }
    final paintable = mask.paintable;
    final width = mask.width;
    final height = mask.height;

    bool solid(int x, int y) {
      for (var dy = -4; dy <= 4; dy++) {
        for (var dx = -4; dx <= 4; dx++) {
          final nx = (x + dx).clamp(0, width - 1);
          final ny = (y + dy).clamp(0, height - 1);
          if (paintable[ny * width + nx] == 0) return false;
        }
      }
      return true;
    }

    final cx = width / 2;
    final cy = height / 2;
    for (var radius = 0; radius < math.max(width, height) / 2; radius += 8) {
      final steps = math.max(1, (2 * math.pi * radius / 8).round());
      for (var step = 0; step < steps; step++) {
        final angle = 2 * math.pi * step / steps;
        final x = (cx + math.cos(angle) * radius).round();
        final y = (cy + math.sin(angle) * radius).round();
        if (x < 0 || y < 0 || x >= width || y >= height) continue;
        if (solid(x, y)) {
          return (x / (width - 1), y / (height - 1));
        }
      }
    }
    return (0.5, 0.5);
  }

  /// Lets the user pick a sticker from the bundled pack.
  Future<StickerItem?> _showStickerPicker() {
    return showDialog<StickerItem>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: StudioColors.surfaceHigh,
        title: const Text('STICKERS'),
        content: SizedBox(
          width: math.min(460, MediaQuery.sizeOf(context).width - 96).clamp(240, 460).toDouble(),
          height: math.min(420, MediaQuery.sizeOf(context).height * 0.62).clamp(200, 420).toDouble(),
          child: ListView(
            children: [
              for (final category in StickerCatalog.categories) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 8),
                  child: Text(
                    category.toUpperCase(),
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.1,
                    ),
                  ),
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final item in StickerCatalog.inCategory(category))
                      _stickerTile(item),
                  ],
                ),
                const SizedBox(height: 12),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('CLOSE'),
          ),
        ],
      ),
    );
  }

  Widget _stickerTile(StickerItem item) {
    final bytes = _stickerAssets[item.id];
    return Tooltip(
      message: item.name,
      child: Semantics(
        label: 'Add sticker ${item.name}',
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => Navigator.of(context).pop(item),
          child: Container(
            width: 82,
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: Colors.white.withAlpha(12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white12),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 54,
                  height: 54,
                  child: bytes == null
                      ? const Icon(Icons.local_activity, color: Colors.white38)
                      : Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true),
                ),
                const SizedBox(height: 4),
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 10),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Moves a text or logo layer after a drag on the preview.
  void _onLayerMoved(int index, double x, double y) {
    if (index < 0 || index >= _layers.length) return;
    final current = _layers[index];
    if ((current.x - x).abs() < 0.001 && (current.y - y).abs() < 0.001) return;
    final next = List<WrapLayer>.of(_layers);
    next[index] = current.copyWith(x: x, y: y);
    _updateLayers(next);
  }

  void _onStrokeEnd(List<double> points) {
    _liveStroke = null;
    if (points.length < 4) return;
    _updateLayers([
      ..._layers,
      WrapLayer.brush(
        id: 'brush_${DateTime.now().microsecondsSinceEpoch}',
        color: _brushColor,
        scale: _brushSize,
      ).copyWith(points: points),
    ]);
  }

  // ---------------------------------------------------------------------
  // Live 3D preview
  // ---------------------------------------------------------------------

  /// Whether a `<model-viewer>` is on screen that can receive live textures.
  bool get _live3dVisible =>
      has3dViewer &&
      vehicleModelUrl(widget.vehicle) != null &&
      _design != null &&
      (_mode == PreviewMode.model3d || _mode == PreviewMode.split);

  /// Schedules a live repaint of the 3D car (serialised, trailing-edge).
  ///
  /// This only ships the layer description: `viewer.js` draws on a native 2D
  /// canvas and uploads the texture, so no PNG is encoded on the Dart side.
  void _scheduleLivePush() {
    if (!_live3dVisible) return;
    _liveDirty = true;
    if (_liveBusy || (_liveTimer?.isActive ?? false)) return;
    _liveTimer = Timer(const Duration(milliseconds: 60), _flushLivePush);
  }

  Future<void> _flushLivePush() async {
    if (_liveBusy) return;
    if (!_live3dVisible) {
      _liveDirty = false;
      return;
    }
    _liveBusy = true;
    _liveDirty = false;
    try {
      final design = _design;
      if (design != null) {
        if (!hasVehicleViewerBase()) {
          final base = design.bytes;
          await setVehicleViewerBase(
            base,
            widget.vehicle.templateWidth,
            widget.vehicle.templateHeight,
          );
        }
        final layers = List<WrapLayer>.of(_layers);
        final stroke = _liveStroke;
        if (_drawing && stroke != null && stroke.length >= 4) {
          layers.add(
            WrapLayer.brush(
              id: 'live_stroke',
              color: _brushColor,
              scale: _brushSize,
            ).copyWith(points: List<double>.of(stroke)),
          );
        }
        updateVehicleViewerLive(
          jsonEncode(<String, Object?>{
            'layers': [
              for (final layer in layers)
                if (layer.visible && !layer.isEmpty) _liveLayerPayload(layer),
            ],
          }),
        );
      }
    } on Object catch (error) {
      debugPrint('Live 3D update failed: $error');
    }
    _liveBusy = false;
    if (_liveDirty && mounted && _live3dVisible) {
      _liveTimer?.cancel();
      _liveTimer = Timer(const Duration(milliseconds: 40), _flushLivePush);
    }
  }

  /// Compact shape of [layer] understood by `studioViewer.updateLive` in
  /// `web/viewer.js`. Coordinates are canvas-relative like [WrapLayer].
  Map<String, Object?> _liveLayerPayload(WrapLayer layer) {
    final payload = <String, Object?>{
      'id': layer.id,
      'type': layer.type.name,
      'visible': layer.visible,
      'opacity': layer.opacity,
      'x': layer.x,
      'y': layer.y,
      'scale': layer.scale,
      'color': layer.color & 0xFFFFFFFF,
      'rotation': layer.rotation,
    };
    switch (layer.type) {
      case WrapLayerType.text:
        payload['text'] = layer.text;
      case WrapLayerType.brush:
        payload['points'] = layer.points;
      case WrapLayerType.image:
        final bytes = layer.imageBytes;
        if (bytes != null) {
          final jpeg = bytes.length > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8;
          payload['src'] =
              'data:${jpeg ? 'image/jpeg' : 'image/png'};base64,'
              '${base64Encode(bytes)}';
        }
      case WrapLayerType.sticker:
        payload['stickerId'] = layer.stickerId;
        final bytes = _stickerAssets[layer.stickerId];
        if (bytes != null) {
          payload['src'] = 'data:image/png;base64,${base64Encode(bytes)}';
        }
    }
    return payload;
  }

  /// Streams the stroke being drawn to the 3D car while the finger moves.
  ///
  /// Leading throttle: at most one flush per ~32 ms, and while a base texture
  /// is still being prepared the newest points wait for the next round.
  void _onStrokeLive(List<double> points) {
    _liveStroke = points;
    if (!_live3dVisible) return;
    _liveDirty = true;
    if (_liveBusy || (_liveTimer?.isActive ?? false)) return;
    _liveTimer = Timer(const Duration(milliseconds: 32), _flushLivePush);
  }

  /// The design with its layers baked in, at the template size.
  ///
  /// The 3D texture and the export both start here, which keeps the preview,
  /// the model and the file in sync.
  Uint8List? _composedArtwork(WrapDesign design) {
    final base = design.bytes;
    final layers = design.id == _layersDesignId
        ? _layers
        : AppScope.read(context).layersFor(design.id);
    return WrapCompositor.composite(
          base: base,
          layers: layers,
          width: widget.vehicle.templateWidth,
          height: widget.vehicle.templateHeight,
          stickerAssets: _stickerAssets,
        ) ??
        base;
  }

  // ---------------------------------------------------------------------
  // Export
  // ---------------------------------------------------------------------

  Future<void> _export() async {
    final design = _design;
    if (design == null) {
      _notify('Pick a ready-made wrap or start blank, then export it.');
      return;
    }

    setState(() => _isExporting = true);
    try {
      // Cropping, masking and PNG encoding all run on the UI isolate, which
      // is what Flutter gives you on the web. Yielding once lets the progress
      // state paint before the work starts, so a 1024 px export does not look
      // like a frozen page.
      await Future<void>.delayed(Duration.zero);

      final source =
          _composedArtwork(design) ?? design.bytes;
      final wrap = WrapExporter.buildPng(
        source,
        templateWidth: widget.vehicle.templateWidth,
        templateHeight: widget.vehicle.templateHeight,
        fileName: _exportName(design),
        mask: _mask,
      );
      // Paint Shop checker: Tesla drops non-compliant files silently, so
      // verify before saving and tell the user either way.
      final problems = WrapExporter.validatePng(
        wrap.bytes,
        fileName: wrap.fileName,
      );
      if (problems.isNotEmpty) {
        _notify('Not Tesla-ready yet: ${problems.first}');
        return;
      }
      final saved = await WrapSaver.save(wrap);
      if (!mounted) return;
      setState(() => _lastError = null);
      _showToast(
        'Saved ${wrap.fileNameWithExtension} '
        '(${wrap.width}x${wrap.height}, ${wrap.sizeInMegabytes.toStringAsFixed(2)} MB, '
        'Tesla-ready)${saved.isEmpty ? '' : ' -> $saved'}',
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: 'HOW TO INSTALL',
          textColor: const Color(0xFF8AB4FF),
          onPressed: _showInstallGuide,
        ),
      );
    } on ExportException catch (error) {
      _notify(error.message);
    } on Object catch (error) {
      _notify('The wrap could not be saved. Try again.');
      debugPrint('Wrap export failed: $error');
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  /// Name Tesla accepts, derived from the concept that produced [design].
  ///
  /// The prompt box may have been edited since the design was made, so the
  /// design's own prompt wins; the current text is only the fallback.
  String _exportName(WrapDesign design) {
    final prompt = design.prompt.trim().isNotEmpty
        ? design.prompt.trim()
        : _promptController.text.trim();
    if (prompt.isEmpty) return '${widget.vehicle.id}_wrap';
    return WrapExporter.sanitizeFileName(prompt);
  }

  // ---------------------------------------------------------------------
  // Community gallery
  // ---------------------------------------------------------------------

  /// Asks for a title, author and tags, then uploads a Tesla-ready PNG.
  Future<void> _openPublishDialog() async {
    final design = _design;
    if (design == null) {
      _notify('Pick a ready-made wrap or start blank, then publish it.');
      return;
    }
    final payload = await showDialog<_PublishPayload>(
      context: context,
      builder: (context) => _PublishDialog(
        design: design,
        vehicleName: widget.vehicle.name,
        initialTags: design.tags.isEmpty
            ? const <String>[DesignTags.custom]
            : design.tags,
      ),
    );
    if (payload == null || !mounted) return;
    await _publishDesign(design, payload);
  }

  Future<void> _publishDesign(
    WrapDesign design,
    _PublishPayload payload,
  ) async {
    if (_isPublishing) return;
    setState(() => _isPublishing = true);
    try {
      await Future<void>.delayed(Duration.zero);
      final source =
          _composedArtwork(design) ?? design.bytes;
      final wrap = WrapExporter.buildPng(
        source,
        templateWidth: widget.vehicle.templateWidth,
        templateHeight: widget.vehicle.templateHeight,
        fileName: _exportName(design),
        mask: _mask,
      );
      final published = await CommunityService.publish(
        title: payload.title,
        author: payload.author,
        vehicleId: widget.vehicle.id,
        tags: payload.tags,
        prompt: design.prompt,
        image: wrap.bytes,
        width: wrap.width,
        height: wrap.height,
      );
      if (!mounted) return;
      final link = published.shareUri.toString();
      _showToast(
        'Published "${published.title}" to the gallery.',
        duration: const Duration(seconds: 8),
        action: SnackBarAction(
          label: 'COPY LINK',
          textColor: const Color(0xFF8AB4FF),
          onPressed: () => _copyShareLink(link),
        ),
      );
    } on CommunityException catch (error) {
      _notify(error.message);
    } on Object catch (error) {
      debugPrint('Publish failed: $error');
      _notify('The wrap could not be published. Try again.');
    } finally {
      if (mounted) setState(() => _isPublishing = false);
    }
  }

  Future<void> _copyShareLink(String link) async {
    final copied = await copyWrapText(link);
    if (!mounted) return;
    _notify(
      copied ? 'Share link copied to the clipboard.' : 'Share link: $link',
    );
  }

  /// Shows the steps for loading an exported PNG in Tesla Paint Shop.
  Future<void> _showInstallGuide() {
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: StudioColors.surfaceHigh,
        title: const Text(
          'PUT IT ON YOUR TESLA',
          style: TextStyle(fontSize: 18, letterSpacing: 1.2),
        ),
        content: SizedBox(
          width: 520,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _guideStep(
                  '1',
                  'EXPORT THE WRAP',
                  'EXPORT WRAP saves a PNG that already passes the Paint Shop '
                      'rules: 512–1024 px, max 1 MB, transparent outside the '
                      'body panels, and a safe file name.',
                ),
                _guideStep(
                  '2',
                  'UPLOAD IT — TESLA APP',
                  'Open the Tesla app (4.59 or newer) → Creations → Wrap → '
                      'Upload and pick the PNG. The car needs software 2026.26 '
                      'or newer.',
                ),
                _guideStep(
                  '3',
                  'OR USE A USB STICK',
                  'Copy the PNG into a folder named Wraps at the root of an '
                      'exFAT or FAT32 USB stick. The stick must not hold map '
                      'or firmware updates.',
                ),
                _guideStep(
                  '4',
                  'PICK IT IN THE CAR',
                  'On the touchscreen: Toybox → Paint Shop → Wraps, then choose '
                      'your design.',
                ),
                const SizedBox(height: 6),
                const Text(
                  'Your designs and API keys stay in this browser. Nothing is '
                  'uploaded to a server.',
                  style: TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('GOT IT'),
          ),
        ],
      ),
    );
  }

  Widget _guideStep(String number, String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: StudioColors.aiAccent.withAlpha(36),
              shape: BoxShape.circle,
            ),
            child: Text(
              number,
              style: const TextStyle(
                color: Color(0xFF8AB4FF),
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  body,
                  style: const TextStyle(
                    color: Colors.white60,
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Floating toast that sits above the preview instead of covering the
  /// bottom toolbar and the sidebar's zoom slider.
  void _showToast(
    String message, {
    Duration duration = const Duration(seconds: 4),
    SnackBarAction? action,
  }) {
    if (!mounted) return;
    final wide = MediaQuery.sizeOf(context).width >= _wideLayoutBreakpoint;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            message,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              height: 1.3,
            ),
          ),
          backgroundColor: const Color(0xFF2B3038),
          behavior: SnackBarBehavior.floating,
          elevation: 10,
          duration: duration,
          action: action,
          margin: wide
              ? const EdgeInsets.fromLTRB(_sidebarWidth + 20, 0, 120, 164)
              : const EdgeInsets.fromLTRB(12, 0, 12, 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: const BorderSide(color: Colors.white12),
          ),
        ),
      );
  }

  void _notify(String message) => _showToast(message);

  // ---------------------------------------------------------------------
  // Pickers: ready-made wraps and vehicle
  // ---------------------------------------------------------------------

  /// Opens the current vehicle's ready-made wraps as a sheet in the studio.
  Future<void> _openReadyMadePicker() async {
    final vehicle = widget.vehicle;
    if (vehicle.exampleWraps.isEmpty) return;

    final chosen = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: StudioColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.82;
        return SafeArea(
          top: false,
          child: SizedBox(
            height: maxHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 8, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'READY-MADE WRAPS',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.5,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${vehicle.name} · tap a design to load it here',
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 190,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 1.0,
                        ),
                    itemCount: vehicle.exampleWraps.length,
                    itemBuilder: (context, index) {
                      final path = vehicle.exampleWraps[index];
                      final label = path
                          .split('/')
                          .last
                          .replaceAll('.png', '')
                          .replaceAll('_', ' ');
                      return WrapTile(
                        assetPath: path,
                        previewPath: previewAssetPath(path),
                        label: label,
                        vehicleName: vehicle.name,
                        dense: true,
                        showVehicle: false,
                        onTap: () => Navigator.of(sheetContext).pop(path),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (chosen == null || !mounted) return;
    final label = chosen
        .split('/')
        .last
        .replaceAll('.png', '')
        .replaceAll('_', ' ');
    await loadPreset(chosen, label);
  }

  /// Lets the user switch the vehicle without going back to the home page.
  Future<void> _openVehiclePicker() async {
    final vehicles = VehicleService.getVehicles();
    final chosen = await showModalBottomSheet<TeslaModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: StudioColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.82;
        return SafeArea(
          top: false,
          child: SizedBox(
            height: maxHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 8, 0),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'CHOOSE YOUR TESLA',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 1.5,
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              'Switching starts a fresh canvas for that model.',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close',
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.of(sheetContext).pop(),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 20),
                    itemCount: vehicles.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, color: Colors.white10),
                    itemBuilder: (context, index) {
                      final vehicle = vehicles[index];
                      final selected = vehicle.id == widget.vehicle.id;
                      return ListTile(
                        onTap: () => Navigator.of(sheetContext).pop(vehicle),
                        leading: SizedBox(
                          width: 56,
                          height: 40,
                          child: Image.asset(
                            vehicle.imagePath,
                            fit: BoxFit.contain,
                          ),
                        ),
                        title: Text(
                          vehicle.name,
                          style: TextStyle(
                            color: selected
                                ? const Color(0xFF8AB4FF)
                                : Colors.white,
                            fontWeight: selected
                                ? FontWeight.bold
                                : FontWeight.w500,
                          ),
                        ),
                        subtitle: Text(
                          vehicle.description,
                          style: const TextStyle(
                            color: Colors.white38,
                            fontSize: 12,
                          ),
                        ),
                        trailing: selected
                            ? const Icon(
                                Icons.check_circle,
                                color: Color(0xFF8AB4FF),
                                size: 20,
                              )
                            : vehicle.glbPath != null
                            ? const Text(
                                '3D',
                                style: TextStyle(
                                  color: Colors.white38,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1,
                                ),
                              )
                            : null,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (chosen == null || !mounted || chosen.id == widget.vehicle.id) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (context) => StudioPage(vehicle: chosen)),
    );
  }

  // ---------------------------------------------------------------------
  // 3D camera controls
  // ---------------------------------------------------------------------

  void _setCameraView(String view) {
    setState(() => _cameraView = view);
    setVehicleViewerPreset(view);
  }

  void _toggleAutoRotate() {
    final next = !_autoRotate;
    setState(() => _autoRotate = next);
    setVehicleViewerAutoRotate(next);
  }

  void _resetCamera() {
    setState(() {
      _cameraView = 'three-quarter';
      _autoRotate = false;
      _openParts.clear();
    });
    resetVehicleViewer();
  }

  /// Portrait phones get the stacked layout; only there does the bottom
  /// designer panel collapse into a slim handle so the 3D car can use the
  /// whole screen.
  bool _isPortraitPhone(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return size.width < 700 && size.height >= size.width;
  }

  void _selectMode(PreviewMode mode) {
    setState(() {
      _mode = mode;
      if (mode == PreviewMode.model3d) _drawing = false;
      // The full-screen layout has no sidebar to switch modes from;
      // picking 2D brings the designer back.
      if (mode == PreviewMode.design) _viewerExpanded = false;
      if (_isPortraitPhone(context)) {
        _mobilePanelCollapsed = mode != PreviewMode.design;
      }
    });
  }

  void _togglePart(String key, String label) {
    final res = toggleVehicleViewerAnimation(key);
    final ok = res?['ok'] == true;
    if (ok) {
      final open = res?['open'] == true;
      setState(() {
        if (open) {
          _openParts.add(key);
        } else {
          _openParts.remove(key);
        }
      });
    } else {
      _notify('$label is not available on this model.');
    }
  }

  /// Gives the preview the whole window, hiding the sidebar, the tool rail
  /// and the history strip until the user leaves full screen.
  void _toggleFullscreen() {
    setState(() {
      _viewerExpanded = !_viewerExpanded;
      if (_viewerExpanded) {
        _mode = PreviewMode.model3d;
        _drawing = false;
        if (_isPortraitPhone(context)) _mobilePanelCollapsed = true;
      }
    });
  }

  Future<void> _savePreviewImage() async {
    if (_savingPreview || !has3dViewer) return;
    final design = _design;
    setState(() => _savingPreview = true);
    final name = design == null
        ? '${widget.vehicle.id}_preview.png'
        : '${_exportName(design)}_preview.png';
    final ok = await saveVehicleViewerImage(name);
    if (!mounted) return;
    setState(() => _savingPreview = false);
    _notify(
      ok
          ? '3D preview saved as $name'
          : 'Could not save the 3D preview. Try again.',
    );
  }

  // ---------------------------------------------------------------------
  // Layout
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final compact = MediaQuery.sizeOf(context).width < 700;

    // A design made in another studio tab, or restored from the session, has
    // to bring its layer stack with it. AppState.load() can finish after the
    // first frame, so also pick up a stored stack when the notifier rebuilds
    // the studio; an intentionally empty stack stays empty.
    final design = _design;
    if (design != null && _layers.isEmpty) {
      final stored = state.layersFor(design.id);
      if (stored.isNotEmpty) _layers = List.of(stored);
    }
    if (design != null && design.id != _layersDesignId) {
      _layersDesignId = design.id;
      _layers = List.of(state.layersFor(design.id));
    }

    return Scaffold(
      backgroundColor: StudioColors.background,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Semantics(
          label: 'Change vehicle, current model ${widget.vehicle.name}',
          button: true,
          container: true,
          excludeSemantics: true,
          child: Tooltip(
            message: 'Change vehicle',
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: _openVehiclePicker,
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        'STUDIO: ${widget.vehicle.name.toUpperCase()}',
                        overflow: TextOverflow.ellipsis,
                        style: compact
                            ? const TextStyle(
                                fontSize: 12.5,
                                letterSpacing: 0.2,
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(width: 4),
                    const Icon(
                      Icons.expand_more,
                      size: 18,
                      color: Colors.white70,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        actions: [
          Semantics(
            label: 'Open install guide',
            button: true,
            container: true,
            excludeSemantics: true,
            child: Tooltip(
              message: 'How to put it on your Tesla',
              child: IconButton(
                icon: const Icon(Icons.help_outline),
                onPressed: _showInstallGuide,
              ),
            ),
          ),
          Semantics(
            label: 'Open settings',
            button: true,
            container: true,
            excludeSemantics: true,
            child: Tooltip(
              message: 'Settings',
              child: IconButton(
                icon: const Icon(Icons.settings),
                onPressed: () => SettingsDialog.show(context),
              ),
            ),
          ),
          const SizedBox(width: 4),
          Semantics(
            label: 'Publish wrap to gallery',
            button: true,
            container: true,
            excludeSemantics: true,
            child: Tooltip(
              message: 'Publish to gallery',
              child: IconButton(
                onPressed: (_isPublishing || _design == null)
                    ? null
                    : _openPublishDialog,
                icon: _isPublishing
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.publish_outlined),
              ),
            ),
          ),
          Semantics(
            label: 'Export wrap design',
            button: true,
            container: true,
            excludeSemantics: true,
            child: Tooltip(
              message: 'Export your design',
              child: compact
                  ? IconButton(
                      onPressed: (_isExporting || _design == null)
                          ? null
                          : _export,
                      icon: _isExporting
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.download),
                    )
                  : ElevatedButton.icon(
                      onPressed: (_isExporting || _design == null)
                          ? null
                          : _export,
                      icon: _isExporting
                          ? const SizedBox(
                              height: 16,
                              width: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.black,
                              ),
                            )
                          : const Icon(Icons.download),
                      label: const Text('EXPORT WRAP'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        disabledBackgroundColor: Colors.white12,
                        disabledForegroundColor: Colors.white24,
                        minimumSize: const Size(0, 44),
                      ),
                    ),
            ),
          ),
          SizedBox(width: compact ? 4 : 20),
        ],
      ),
      body: _viewerExpanded
          ? _buildPreviewArea(context, state)
          : LayoutBuilder(
              builder: (context, constraints) {
                // Below the breakpoint the three columns do not fit. The preview
                // stays on top and the designer moves into a scrollable panel
                // underneath it, so the studio is usable on a phone without a
                // single overflowing row.
                if (constraints.maxWidth < _wideLayoutBreakpoint) {
                  // Give the designer between 240 and 420 pixels, but never at the
                  // cost of the preview.
                  var designerHeight = constraints.maxHeight * 0.45;
                  if (designerHeight < 240) designerHeight = 240;
                  if (designerHeight > 420) designerHeight = 420;
                  if (designerHeight > constraints.maxHeight - 260) {
                    designerHeight = constraints.maxHeight - 260;
                    if (designerHeight < 160) designerHeight = 160;
                  }
                  return Column(
                    children: [
                      Expanded(child: _buildPreviewArea(context, state)),
                      _buildMobilePanelBar(),
                      if (!_mobilePanelCollapsed) ...[
                        _buildToolStrip(horizontal: true),
                        SizedBox(
                          height: designerHeight,
                          child: _buildSidebar(state, width: double.infinity),
                        ),
                      ],
                    ],
                  );
                }

                return Row(
                  children: [
                    _buildSidebar(state, width: _sidebarWidth),
                    Expanded(child: _buildPreviewArea(context, state)),
                    _buildToolStrip(horizontal: false),
                  ],
                );
              },
            ),
    );
  }

  // ---------------------------------------------------------------------
  // Left sidebar: provider, style, prompt, ideas
  // ---------------------------------------------------------------------

  Widget _buildSidebar(AppState state, {required double width}) {
    final provider = state.provider;

    return Container(
      width: width,
      decoration: const BoxDecoration(
        color: StudioColors.surface,
        border: Border(right: BorderSide(color: Colors.white10)),
      ),
      // A scroll view rather than a lazy list: the sidebar is a fixed form,
      // and every control has to exist for keyboard and screen reader users
      // even when it is scrolled out of view.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // The template facts come first: they describe the canvas the user
            // designs for and the mask that clips the artwork to it.
            _buildTemplateInfo(),
            const SizedBox(height: 14),
            const Text(
              'AI DESIGNER',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.5,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 14),
            const Text(
              'AI PROVIDER',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const SizedBox(height: 6),
            _buildDropdown<String>(
              value: provider.id,
              items: _providerOptions(provider),
              onChanged: (value) async {
                await state.updateSettings(
                  state.settings.copyWith(providerId: value),
                );
              },
            ),
            const SizedBox(height: 6),
            Text(
              _providerHint(provider),
              style: const TextStyle(color: Colors.white54, fontSize: 11),
            ),
            const SizedBox(height: 14),
            const Text(
              'STYLE',
              style: TextStyle(color: Colors.white54, fontSize: 12),
            ),
            const SizedBox(height: 6),
            _buildDropdown<String>(
              value: _styleId,
              items: [
                for (final item in WrapStyle.presets) (item.id, item.label),
              ],
              onChanged: (value) => setState(() => _styleId = value),
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'PROMPT',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
                Text(
                  'OPTIONAL',
                  style: TextStyle(
                    color: Colors.white.withAlpha(90),
                    fontSize: 10,
                    letterSpacing: 1,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _promptController,
              maxLines: 4,
              maxLength: WrapPromptBuilder.maxConceptLength,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: provider.followsReferenceLayout
                    ? 'Describe your wrap design, or leave it empty and let the '
                          'studio invent one...'
                    : 'Describe the pattern, or leave it empty...',
                hintStyle: const TextStyle(color: Colors.white24),
                counterStyle: const TextStyle(color: Colors.white24),
              ),
            ),
            const SizedBox(height: 4),
            _buildIdeaChips(),
            const SizedBox(height: 12),
            Tooltip(
              message: 'Generate a new wrap design based on your prompt',
              child: Semantics(
                label: 'Generate wrap design',
                button: true,
                container: true,
                excludeSemantics: true,
                child: ElevatedButton(
                  onPressed: (_isGenerating || _freeCoolingDown)
                      ? null
                      : () => _generate(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: StudioColors.aiAccent,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: StudioColors.aiAccent.withAlpha(
                      70,
                    ),
                    minimumSize: const Size(0, 48),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: _isGenerating
                      ? Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(
                              height: 16,
                              width: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              _isMasking
                                  ? 'CLIPPING TO PANELS…'
                                  : 'PAINTING YOUR WRAP…',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                letterSpacing: 0.6,
                              ),
                            ),
                          ],
                        )
                      : Text(
                          _freeCoolingDown
                              ? 'NEXT FREE IMAGE IN ${_freeCooldownSeconds}s'
                              : 'GENERATE WRAP',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            letterSpacing: 0.4,
                          ),
                        ),
                ),
              ),
            ),
            if (_lastError != null) ...[
              const SizedBox(height: 10),
              _buildErrorBanner(_lastError!),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: Tooltip(
                    message: 'Start from a blank canvas instead of generating',
                    child: Semantics(
                      label: 'Start blank canvas',
                      button: true,
                      container: true,
                      excludeSemantics: true,
                      child: OutlinedButton.icon(
                        onPressed: _isGenerating ? null : _startBlankCanvas,
                        icon: const Icon(Icons.edit_outlined, size: 16),
                        label: const Text('START BLANK'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          disabledForegroundColor: Colors.white24,
                          side: const BorderSide(color: Colors.white24),
                          minimumSize: const Size(0, 44),
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 6,
                          ),
                          textStyle: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Tooltip(
                    message: 'Invent a style and a concept, then generate',
                    child: Semantics(
                      label: 'Surprise me with a wrap',
                      button: true,
                      container: true,
                      excludeSemantics: true,
                      child: OutlinedButton.icon(
                        onPressed: (_isGenerating || _freeCoolingDown)
                            ? null
                            : _surpriseMe,
                        icon: const Icon(Icons.casino_outlined, size: 16),
                        label: const Text('SURPRISE ME'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          disabledForegroundColor: Colors.white24,
                          side: const BorderSide(color: Colors.white24),
                          minimumSize: const Size(0, 44),
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 6,
                          ),
                          textStyle: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (_mode == PreviewMode.design) ...[
              const Divider(height: 36, color: Colors.white10),
              const Text(
                'PREVIEW CONTROLS',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
              // Opacity only affects the flat artwork; the 3D view bakes the
              // texture, so both controls belong to the design view only.
              _buildControlSlider(
                'Opacity',
                _overlayOpacity,
                (value) => setState(() => _overlayOpacity = value),
              ),
              _buildControlSlider(
                'Zoom',
                _zoom,
                (value) => setState(() => _zoom = value),
                min: 0.5,
                max: 3,
                divisions: 10,
                semanticLabel: 'Zoom level',
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Providers the current platform can actually use.
  ///
  /// In the browser, providers without CORS headers cannot be reached at all,
  /// so listing them only leads to a guaranteed error.
  List<(String, String)> _providerOptions(AiProvider current) {
    final providers = AiProviderCatalog.providersFor(web: isWebPlatform);
    final items = [for (final item in providers) (item.id, item.label)];
    if (!providers.any((item) => item.id == current.id)) {
      items.insert(0, (current.id, current.label));
    }
    return items;
  }

  /// Inline generation error with a retry hint.
  Widget _buildErrorBanner(String message) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 9, 4, 9),
      decoration: BoxDecoration(
        color: const Color(0xFF3A1518),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF7F1D1D)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 2),
            child: Icon(
              Icons.error_outline,
              color: Color(0xFFFF8B8B),
              size: 16,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: Color(0xFFFFC9C9),
                fontSize: 12,
                height: 1.35,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Dismiss',
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            icon: const Icon(Icons.close, color: Color(0xFFFFC9C9), size: 16),
            onPressed: () => setState(() => _lastError = null),
          ),
        ],
      ),
    );
  }

  /// One line summary of what the selected provider does with the template.
  String _providerHint(AiProvider provider) {
    if (!provider.requiresApiKey) {
      return 'No API key needed. Draws a flat pattern and clips it to the '
          'panels. One free image every 45 seconds.';
    }
    if (!provider.supportsReferenceImage) {
      return 'Receives the panel layout as text only.';
    }
    if (!provider.followsReferenceLayout) {
      return 'Draws a flat pattern; the panel mask places it on the car.';
    }
    return 'Sends the UV template as a reference image.';
  }

  /// Slim handle that lets a phone user hide the whole bottom designer panel
  /// (AI controls, template facts and the draw/text/logo strip) to give the
  /// 3D preview the screen. Tapping it again brings the panel back.
  Widget _buildMobilePanelBar() {
    final collapsed = _mobilePanelCollapsed;
    return Semantics(
      label: collapsed
          ? 'Show tools and AI designer'
          : 'Hide tools and AI designer',
      button: true,
      container: true,
      excludeSemantics: true,
      child: Material(
        color: StudioColors.surface,
        child: InkWell(
          onTap: () => setState(() => _mobilePanelCollapsed = !collapsed),
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: Colors.white10)),
            ),
            child: Row(
              children: [
                Icon(
                  collapsed
                      ? Icons.keyboard_arrow_up
                      : Icons.keyboard_arrow_down,
                  size: 20,
                  color: Colors.white70,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    collapsed
                        ? 'SHOW TOOLS & AI DESIGNER'
                        : 'TOOLS & AI DESIGNER',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
                if (!collapsed)
                  const Text(
                    'HIDE',
                    style: TextStyle(
                      color: Colors.white38,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTemplateInfo() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: Colors.white.withAlpha(8),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'TEMPLATE',
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.2,
                  color: Colors.white54,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${widget.vehicle.templateWidth} × '
                '${widget.vehicle.templateHeight} px',
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              if (_templateLoading)
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                )
              else
                Icon(
                  _mask == null ? Icons.error_outline : Icons.check_circle,
                  size: 12,
                  color: _mask == null ? Colors.orange : Colors.greenAccent,
                ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  _templateLoading
                      ? 'Loading template and panel mask…'
                      : _mask == null
                      ? 'Panel mask unavailable'
                      : 'Panel mask active · clipped to body panels',
                  style: TextStyle(
                    color: _templateLoading
                        ? Colors.white54
                        : _mask == null
                        ? Colors.orange
                        : Colors.greenAccent,
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          const Text(
            'Export: PNG, 512-1024 px, max 1 MB',
            style: TextStyle(color: Colors.white38, fontSize: 11),
          ),
        ],
      ),
    );
  }

  /// The idea chips under the prompt box.
  Widget _buildIdeaChips() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final idea in _suggestions)
              Tooltip(
                message: 'Use this idea: ${idea.concept}',
                child: ActionChip(
                  onPressed: _isGenerating ? null : () => _applyIdea(idea),
                  avatar: const Icon(Icons.auto_awesome, size: 14),
                  label: Text(
                    idea.style.label,
                    style: const TextStyle(fontSize: 11),
                  ),
                  backgroundColor: Colors.white10,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildDropdown<T>({
    required T value,
    required List<(T, String)> items,
    required ValueChanged<T> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.white.withAlpha(13),
        borderRadius: BorderRadius.circular(8),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          dropdownColor: StudioColors.surfaceHigh,
          items: [
            for (final (id, label) in items)
              DropdownMenuItem(
                value: id,
                child: Text(label, style: const TextStyle(color: Colors.white)),
              ),
          ],
          onChanged: (selected) {
            if (selected == null) return;
            onChanged(selected);
          },
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Tools: draw, text, logo, layers
  // ---------------------------------------------------------------------

  Widget _buildToolStrip({required bool horizontal}) {
    return Container(
      width: horizontal ? double.infinity : 100,
      height: horizontal ? 64 : double.infinity,
      decoration: BoxDecoration(
        color: StudioColors.surface,
        border: horizontal
            ? const Border(top: BorderSide(color: Colors.white10))
            : const Border(left: BorderSide(color: Colors.white10)),
      ),
      child: Material(
        color: Colors.transparent,
        child: horizontal
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    _buildToolButton(
                      Icons.brush,
                      'Draw',
                      _toggleDrawing,
                      active: _drawing,
                    ),
                    _buildToolButton(Icons.text_fields, 'Text', _addTextLayer),
                    _buildToolButton(Icons.image, 'Logo', _addLogoLayer),
                    _buildToolButton(Icons.local_activity, 'Sticker', _addStickerLayer),
                    _buildToolButton(Icons.layers, 'Layers', _showLayers),
                    _buildToolButton(
                      Icons.undo,
                      'Undo',
                      _undoLayers,
                      enabled: _undo.isNotEmpty,
                    ),
                    _buildToolButton(
                      Icons.redo,
                      'Redo',
                      _redoLayers,
                      enabled: _redo.isNotEmpty,
                    ),
                  ],
                ),
              )
            : Column(
                children: [
                  const SizedBox(height: 16),
                  _buildToolButton(
                    Icons.brush,
                    'Draw',
                    _toggleDrawing,
                    active: _drawing,
                  ),
                  _buildToolButton(Icons.text_fields, 'Text', _addTextLayer),
                  _buildToolButton(Icons.image, 'Logo', _addLogoLayer),
                  _buildToolButton(Icons.local_activity, 'Sticker', _addStickerLayer),
                  _buildToolButton(Icons.layers, 'Layers', _showLayers),
                  const Divider(height: 16, color: Colors.white10),
                  _buildToolButton(
                    Icons.undo,
                    'Undo',
                    _undoLayers,
                    enabled: _undo.isNotEmpty,
                  ),
                  _buildToolButton(
                    Icons.redo,
                    'Redo',
                    _redoLayers,
                    enabled: _redo.isNotEmpty,
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildToolButton(
    IconData icon,
    String label,
    VoidCallback onTap, {
    bool active = false,
    bool enabled = true,
  }) {
    final color = !enabled
        ? Colors.white12
        : active
        ? StudioColors.aiAccent
        : Colors.white70;

    return Semantics(
      label: label,
      button: true,
      enabled: enabled,
      container: true,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: color, size: 24),
                const SizedBox(height: 3),
                Text(label, style: TextStyle(fontSize: 10, color: color)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _toggleDrawing() async {
    if (!await _ensureDesign() || !mounted) return;
    setState(() {
      _drawing = !_drawing;
      // Drawing works on the 2D canvas, which is also on screen in the live
      // split view; only the full 3D tab has to switch back to show it.
      if (_mode == PreviewMode.model3d) _mode = PreviewMode.design;
    });
    if (_drawing) {
      _notify('Drag on the preview to paint. Tap Draw again to stop.');
    }
  }

  Future<WrapLayer?> _showTextDialog() {
    final controller = TextEditingController(text: 'TESLA');
    var color = _layerColors.first;
    var size = 0.14;

    return showDialog<WrapLayer>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          backgroundColor: StudioColors.surfaceHigh,
          title: const Text('ADD TEXT'),
          content: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                maxLength: 40,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(labelText: 'TEXT'),
              ),
              const SizedBox(height: 12),
              const Text(
                'COLOUR',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              const SizedBox(height: 8),
              _buildColorRow(
                color,
                (value) => setDialogState(() => color = value),
              ),
              const SizedBox(height: 16),
              const Text(
                'SIZE',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              Slider(
                value: size,
                min: 0.04,
                max: 0.4,
                divisions: 18,
                activeColor: StudioColors.aiAccent,
                label: '${(size * 100).round()}%',
                onChanged: (value) => setDialogState(() => size = value),
              ),
            ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('CANCEL'),
            ),
            ElevatedButton(
              onPressed: () {
                final text = controller.text.trim();
                if (text.isEmpty) {
                  Navigator.of(context).pop();
                  return;
                }
                Navigator.of(context).pop(
                  WrapLayer.text(
                    id: 'text_${DateTime.now().microsecondsSinceEpoch}',
                    text: text,
                    color: color,
                    scale: size,
                  ),
                );
              },
              child: const Text('ADD'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _compactSlider({
    required double value,
    required double min,
    required double max,
    required String label,
    ValueChanged<double>? onChanged,
    VoidCallback? onChangeStart,
    VoidCallback? onChangeEnd,
    int? divisions,
  }) {
    return SliderTheme(
      data: SliderThemeData(
        trackHeight: 2,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
        activeTrackColor: StudioColors.aiAccent,
        inactiveTrackColor: Colors.white24,
        thumbColor: StudioColors.aiAccent,
        valueIndicatorColor: StudioColors.surfaceHigh,
        valueIndicatorTextStyle: const TextStyle(color: Colors.white, fontSize: 10),
      ),
      child: SizedBox(
        height: 26,
        child: Slider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          label: label,
          onChanged: onChanged,
          onChangeStart: onChangeStart == null ? null : (_) => onChangeStart(),
          onChangeEnd: onChangeEnd == null ? null : (_) => onChangeEnd(),
        ),
      ),
    );
  }

  Widget _buildColorRow(int selected, ValueChanged<int> onSelected) {
    String colorName(int color) {
      switch (color) {
        case 0xFFFFFFFF:
          return 'White';
        case 0xFF111111:
          return 'Black';
        case 0xFFE31937:
          return 'Red';
        case 0xFF3D7BFF:
          return 'Blue';
        case 0xFFF5C542:
          return 'Yellow';
        case 0xFF22C55E:
          return 'Green';
        default:
          return 'Custom';
      }
    }

    return Wrap(
      spacing: 8,
      children: [
        for (final color in _layerColors)
          Semantics(
            label: 'Colour ${colorName(color)}',
            button: true,
            selected: selected == color,
            container: true,
            excludeSemantics: true,
            child: Tooltip(
              message: 'Colour: ${colorName(color)}',
              child: GestureDetector(
                onTap: () => onSelected(color),
                child: Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: Color(color),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected == color
                          ? StudioColors.aiAccent
                          : Colors.white24,
                      width: selected == color ? 3 : 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _showLayers() async {
    if (!await _ensureDesign() || !mounted) return;
    _layerSliderUndoPushed = false;

    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          void apply(List<WrapLayer> next, {bool recordUndo = true}) {
            _updateLayers(next, recordUndo: recordUndo);
            setDialogState(() {});
          }

          return AlertDialog(
            backgroundColor: StudioColors.surfaceHigh,
            title: const Text('LAYERS'),
            content: SizedBox(
              width: math.min(420, MediaQuery.sizeOf(context).width - 96).clamp(240, 420).toDouble(),
              height: math.min(380, MediaQuery.sizeOf(context).height * 0.62).clamp(200, 380).toDouble(),
              child: _layers.isEmpty
                  ? const Center(
                      child: Text(
                        'No layers yet.\nAdd text, a logo, a sticker or a brush stroke.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white38),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _layers.length,
                      itemBuilder: (context, index) {
                        // The list shows the topmost layer first, the way a
                        // layer panel is expected to read.
                        final position = _layers.length - 1 - index;
                        final layer = _layers[position];
                        return _buildLayerTile(layer, position, apply);
                      },
                    ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('CLOSE'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildLayerTile(
    WrapLayer layer,
    int position,
    void Function(List<WrapLayer>, {bool recordUndo}) apply,
  ) {
    void replace(WrapLayer updated, {bool recordUndo = true}) {
      final next = List<WrapLayer>.of(_layers);
      next[position] = updated;
      apply(next, recordUndo: recordUndo);
    }

    void move(int delta) {
      final target = position + delta;
      if (target < 0 || target >= _layers.length) return;
      final next = List<WrapLayer>.of(_layers);
      final moved = next.removeAt(position);
      next.insert(target, moved);
      apply(next);
    }

    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: IconButton(
        tooltip: layer.visible ? 'Hide layer' : 'Show layer',
        icon: Icon(
          layer.visible ? Icons.visibility : Icons.visibility_off,
          color: Colors.white70,
        ),
        onPressed: () => replace(layer.copyWith(visible: !layer.visible)),
      ),
      title: Text(
        layer.name.isEmpty ? layer.type.name : layer.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Colors.white, fontSize: 13),
      ),
      subtitle: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (layer.type != WrapLayerType.brush) ...[
            _compactSlider(
              value: layer.scale.clamp(0.04, 0.8),
              min: 0.04,
              max: 0.8,
              label: 'Size ${(layer.scale * 100).round()}%',
              onChangeStart: _beginSliderUndo,
              onChangeEnd: _endSliderUndo,
              onChanged: (value) =>
                  replace(layer.copyWith(scale: value), recordUndo: false),
            ),
            _compactSlider(
              value: layer.rotation.clamp(-180, 180),
              min: -180,
              max: 180,
              divisions: 72,
              label: 'Rotation ${layer.rotation.round()}°',
              onChangeStart: _beginSliderUndo,
              onChangeEnd: _endSliderUndo,
              onChanged: (value) =>
                  replace(layer.copyWith(rotation: value), recordUndo: false),
            ),
          ],
          _compactSlider(
            value: layer.opacity,
            min: 0,
            max: 1,
            divisions: 20,
            label: 'Opacity ${(layer.opacity * 100).round()}%',
            onChangeStart: _beginSliderUndo,
            onChangeEnd: _endSliderUndo,
            onChanged: (value) =>
                replace(layer.copyWith(opacity: value), recordUndo: false),
          ),
          if (layer.type == WrapLayerType.text) ...[
            const SizedBox(height: 2),
            _buildColorRow(
              layer.color,
              (value) => replace(layer.copyWith(color: value)),
            ),
          ],
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Move up',
            icon: const Icon(Icons.arrow_upward, size: 18),
            onPressed: () => move(1),
          ),
          IconButton(
            tooltip: 'Move down',
            icon: const Icon(Icons.arrow_downward, size: 18),
            onPressed: () => move(-1),
          ),
          IconButton(
            tooltip: 'Delete layer',
            icon: const Icon(Icons.delete_outline, size: 18),
            onPressed: () {
              final next = List<WrapLayer>.of(_layers)..removeAt(position);
              apply(next);
            },
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Preview
  // ---------------------------------------------------------------------

  Widget _buildPreviewArea(BuildContext context, AppState state) {
    return Container(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (context, constraints) {
          // On a very short window the history strip and the viewport
          // controls would push the preview out of the screen. The image
          // matters more than the furniture around it.
          final cramped = constraints.maxHeight < 260;
          final is3d =
              _mode == PreviewMode.model3d || _mode == PreviewMode.split;
          // On phones the stacked split view needs every pixel for the two
          // stages, so the 3D toolbar is left out there (camera controls come
          // back in the full 3D tab).
          final phoneWidth = MediaQuery.sizeOf(context).width < 700;
          final splitCompact = _mode == PreviewMode.split && phoneWidth;
          // On a portrait phone the history thumbnails would steal a large
          // slice of the 3D stage; the 2D tab still carries them.
          final hideHistoryOnPhone = phoneWidth && _mode == PreviewMode.model3d;

          return Column(
            children: [
              _buildModeSwitcher(),
              Expanded(child: _buildPreviewBody()),
              // Full screen is for looking at the car: the history strip
              // would sit on top of the enlarged stage as a stray thumbnail.
              // The live split view needs that height for its two stages.
              if (!cramped &&
                  !_viewerExpanded &&
                  _mode != PreviewMode.split &&
                  !hideHistoryOnPhone)
                _buildHistoryStrip(state),
              if (!cramped && !splitCompact)
                is3d ? _build3dToolbar() : _buildViewportControls(),
            ],
          );
        },
      ),
    );
  }

  Widget _buildPreviewBody() {
    final design = _design;
    final ratio = widget.vehicle.templateWidth / widget.vehicle.templateHeight;

    final body = switch (_mode) {
      PreviewMode.design when design != null => _build2dStage(
        design,
        ratio,
        18,
      ),
      // Empty studio: the blank print sheet, faint panel layout included, so
      // the 2D tab looks like the canvas it will become instead of a second
      // copy of the 3D car.
      PreviewMode.design => Center(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: AspectRatio(
            aspectRatio: ratio,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white12),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 24,
                    offset: Offset(0, 10),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: Container(
                  color: const Color(0xFF24272D),
                  padding: const EdgeInsets.all(26),
                  child: Opacity(
                    opacity: _templateBytes != null ? 0.32 : 0.55,
                    child: _templateBytes != null
                        ? Image.memory(
                            _templateBytes!,
                            fit: BoxFit.contain,
                            gaplessPlayback: true,
                          )
                        : Image.asset(
                            widget.vehicle.imagePath,
                            fit: BoxFit.contain,
                            filterQuality: FilterQuality.medium,
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      PreviewMode.model3d => _build3dPreview(design),
      PreviewMode.split => _buildSplitBody(design, ratio),
    };

    return Stack(
      alignment: Alignment.center,
      children: [
        if (_mode == PreviewMode.design)
          Transform.scale(scale: _zoom, child: body)
        else
          Positioned.fill(child: body),
        // The hint belongs to the design view only.
        if (design == null && _mode == PreviewMode.design)
          Positioned(
            bottom: 18,
            left: 16,
            right: 16,
            child: Center(
              child: Container(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
                decoration: BoxDecoration(
                  color: Colors.black.withAlpha(205),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white24),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'PICK A READY-MADE WRAP OR START BLANK',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ElevatedButton.icon(
                          onPressed: _openReadyMadePicker,
                          icon: const Icon(Icons.grid_view, size: 16),
                          label: const Text('BROWSE READY-MADE WRAPS'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.black,
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            textStyle: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 0.6,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                        Semantics(
                          label: 'Start a blank canvas from the preview',
                          button: true,
                          child: OutlinedButton.icon(
                            onPressed: _startBlankCanvas,
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            label: const Text('START BLANK'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.white,
                              side: const BorderSide(color: Colors.white38),
                              minimumSize: const Size(0, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              textStyle: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.6,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (_drawing)
          Positioned(
            bottom: 12,
            right: 12,
            child: Row(
              children: [
                _buildColorRow(_brushColor, (value) {
                  setState(() => _brushColor = value);
                }),
                const SizedBox(width: 12),
                SizedBox(
                  width: 120,
                  child: Slider(
                    value: _brushSize,
                    min: 0.005,
                    max: 0.08,
                    activeColor: StudioColors.aiAccent,
                    onChanged: (value) => setState(() => _brushSize = value),
                  ),
                ),
              ],
            ),
          ),
        if (_isGenerating)
          Positioned.fill(
            child: ColoredBox(
              color: Colors.black.withAlpha(160),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(
                      height: 30,
                      width: 30,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _isMasking
                          ? 'CLIPPING TO THE BODY PANELS…'
                          : 'PAINTING YOUR WRAP…',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      AppScope.of(context).provider.requiresApiKey
                          ? 'Usually takes 5–20 seconds.'
                          : 'Free model — can take up to 45 seconds.',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// The editable 2D proof sheet with its brush/text/logo layers.
  Widget _build2dStage(WrapDesign design, double ratio, double padding) {
    return Center(
      child: Padding(
        padding: EdgeInsets.all(padding),
        child: AspectRatio(
          aspectRatio: ratio,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white12),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x66000000),
                  blurRadius: 24,
                  offset: Offset(0, 10),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(11),
              child: Container(
                color: const Color(0xFF24272D),
                child: LayerCanvas(
                  design: MemoryImage(design.bytes),
                  layers: _layers,
                  designOpacity: _overlayOpacity,
                  drawing: _drawing,
                  brushSize: _brushSize,
                  brushColor: _brushColor,
                  onStroke: _drawing ? _onStrokeLive : null,
                  onStrokeEnd: _onStrokeEnd,
                  aspectRatio: ratio,
                  onLayerMoved: _drawing ? null : _onLayerMoved,
                  stickerBytes: _stickerAssets,
                  mask: _mask,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 2D canvas and live 3D car together: side by side on wide screens, stacked
  /// on phones.
  Widget _buildSplitBody(WrapDesign? design, double ratio) {
    final dirty = design ?? _design;
    return LayoutBuilder(
      builder: (context, constraints) {
        final sideBySide = constraints.maxWidth >= 700;
        final canvas = dirty == null
            ? Container(
                color: const Color(0xFF16181C),
                child: const Center(
                  child: Text(
                    'Create a design to draw on it.',
                    style: TextStyle(color: Colors.white38, fontSize: 12),
                  ),
                ),
              )
            : _build2dStage(dirty, ratio, sideBySide ? 12 : 8);
        final car = _build3dPreview(design);
        if (sideBySide) {
          return Row(
            children: [
              Expanded(flex: 5, child: canvas),
              ColoredBox(
                color: Colors.white10,
                child: const SizedBox(width: 1, height: double.infinity),
              ),
              Expanded(flex: 4, child: car),
            ],
          );
        }
        return Column(
          children: [
            Expanded(flex: 5, child: canvas),
            ColoredBox(
              color: Colors.white10,
              child: const SizedBox(height: 1, width: double.infinity),
            ),
            Expanded(flex: 5, child: car),
          ],
        );
      },
    );
  }

  Widget _build3dPreview(WrapDesign? design) {
    if (vehicleModelUrl(widget.vehicle) == null) {
      return Center(
        child: Image.asset(widget.vehicle.imagePath, fit: BoxFit.contain),
      );
    }

    // Keyed by design only: layer edits must NOT recreate the platform view
    // (that reloads the GLB and resets the camera). They flow through the live
    // paint channel instead (`studioViewer.updateLive`).
    final key = 'model3d:${widget.vehicle.id}:${design?.id ?? 'stock'}';

    final scene = _VehicleSceneView(
      key: ValueKey(key),
      vehicle: widget.vehicle,
      baseArtwork: design?.bytes,
      layers: List<WrapLayer>.of(_layers),
      openParts: Set<String>.of(_openParts),
      stickerAssets: _stickerAssets,
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, -0.25),
              radius: 1.05,
              colors: [Color(0xFF232830), Color(0xFF06070A)],
            ),
          ),
        ),
        scene,
        if (has3dViewer)
          Positioned(
            left: 0,
            right: 0,
            top: 10,
            child: IgnorePointer(
              child: Center(
                child: Text(
                  MediaQuery.sizeOf(context).width < 700
                      ? 'DRAG TO ROTATE · PINCH TO ZOOM'
                      : 'DRAG TO ROTATE · SCROLL TO ZOOM',
                  style: const TextStyle(
                    color: Colors.white38,
                    fontSize: 10,
                    letterSpacing: 1.1,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildModeSwitcher() {
    // Models exist for most, but not all, vehicles. A 3D tab that can only
    // show a photograph would be a promise the app cannot keep, so it is
    // offered only when there is a model to load.
    final hasModel = vehicleModelUrl(widget.vehicle) != null;

    return Container(
      height: 48,
      color: Colors.white.withAlpha(5),
      child: Center(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _modeChip('2D', PreviewMode.design),
              if (hasModel && _design != null)
                _modeChip('LIVE', PreviewMode.split),
              if (hasModel) _modeChip('3D', PreviewMode.model3d),
              if (!hasModel)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    'No 3D model for the ${widget.vehicle.name}',
                    style: const TextStyle(color: Colors.white38, fontSize: 11),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _modeChip(String label, PreviewMode mode) {
    final selected = _mode == mode;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => _selectMode(mode),
        labelStyle: TextStyle(
          color: selected ? Colors.black : Colors.white70,
          fontSize: 11,
          letterSpacing: 1,
          fontWeight: FontWeight.bold,
        ),
        backgroundColor: Colors.white.withAlpha(10),
        selectedColor: Colors.white,
      ),
    );
  }

  Widget _buildHistoryStrip(AppState state) {
    // The session history is shared by every studio tab, so a design made for
    // another vehicle would preview and export against the wrong template.
    // Only this vehicle's designs belong in this strip.
    final designs = state.history
        .where((design) => design.modelId == widget.vehicle.id)
        .toList();
    if (designs.isEmpty) return const SizedBox.shrink();

    return Container(
      height: 92,
      color: Colors.white.withAlpha(5),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: designs.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final design = designs[index];
          final selected = design.id == _design?.id;
          return Tooltip(
            message: design.prompt.isEmpty ? design.id : design.prompt,
            child: InkWell(
              onTap: () => _selectDesign(state, design),
              child: Container(
                width: 76,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: selected ? StudioColors.aiAccent : Colors.white10,
                    width: selected ? 2 : 1,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: ColoredBox(
                    color: const Color(0xFFE6E8EC),
                    child: Image.memory(design.bytes, fit: BoxFit.contain),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildViewportControls() {
    return Container(
      height: 60,
      color: Colors.white.withAlpha(5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Semantics(
            label: 'Zoom in on vehicle',
            button: true,
            container: true,
            excludeSemantics: true,
            child: Tooltip(
              message: 'Zoom In',
              child: IconButton(
                icon: const Icon(Icons.zoom_in, color: Colors.white),
                onPressed: () => setState(() {
                  if (_zoom < 3) _zoom = (_zoom + 0.25).clamp(0.5, 3);
                }),
              ),
            ),
          ),
          Semantics(
            label: 'Zoom out from vehicle',
            button: true,
            container: true,
            excludeSemantics: true,
            child: Tooltip(
              message: 'Zoom Out',
              child: IconButton(
                icon: const Icon(Icons.zoom_out, color: Colors.white),
                onPressed: () => setState(() {
                  if (_zoom > 0.5) _zoom = (_zoom - 0.25).clamp(0.5, 3);
                }),
              ),
            ),
          ),
          const SizedBox(width: 24),
          Semantics(
            label: 'Reset zoom',
            button: true,
            container: true,
            excludeSemantics: true,
            child: Tooltip(
              message: 'Zoom to fit',
              child: IconButton(
                icon: const Icon(Icons.fit_screen, color: Colors.white),
                onPressed: () => setState(() => _zoom = 1),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The 3D camera bar: view presets, auto-rotate, reset and "save image".
  Widget _build3dToolbar() {
    return Container(
      height: 60,
      color: Colors.white.withAlpha(5),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: Row(
          children: [
            _cameraButton('3/4', 'three-quarter', 'Three-quarter view'),
            _cameraButton('FRONT', 'front', 'Front view'),
            _cameraButton('SIDE', 'side', 'Side view'),
            _cameraButton('REAR', 'rear', 'Rear view'),
            const SizedBox(width: 4),
            Container(width: 1, height: 22, color: Colors.white12),
            const SizedBox(width: 8),
            _partButton('TRUNK', 'trunk', 'Open or close the trunk'),
            _partButton('FRUNK', 'frunk', 'Open or close the frunk'),
            _partButton('LEFT', 'doorsLeft', 'Open or close the left doors'),
            _partButton('RIGHT', 'doorsRight', 'Open or close the right doors'),
            _partButton('CHARGE', 'charge', 'Open or close the charge port'),
            const SizedBox(width: 4),
            Container(width: 1, height: 22, color: Colors.white12),
            const SizedBox(width: 4),
            Semantics(
              label: 'Toggle auto-rotate',
              button: true,
              container: true,
              excludeSemantics: true,
              child: Tooltip(
                message: _autoRotate ? 'Stop auto-rotate' : 'Auto-rotate',
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _toggleAutoRotate,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.threesixty,
                          size: 20,
                          color: _autoRotate
                              ? StudioColors.aiAccent
                              : Colors.white70,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'SPIN',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: _autoRotate
                                ? StudioColors.aiAccent
                                : Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Semantics(
              label: 'Reset 3D view',
              button: true,
              container: true,
              excludeSemantics: true,
              child: Tooltip(
                message: 'Reset view',
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _resetCamera,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.restart_alt,
                          size: 20,
                          color: Colors.white70,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'RESET',
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Semantics(
              label: 'Save 3D preview image',
              button: true,
              container: true,
              excludeSemantics: true,
              child: Tooltip(
                message: 'Save the 3D view as a PNG',
                child: TextButton.icon(
                  onPressed: (_savingPreview || !has3dViewer)
                      ? null
                      : _savePreviewImage,
                  icon: _savingPreview
                      ? const SizedBox(
                          height: 14,
                          width: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.photo_camera_outlined, size: 18),
                  label: const Text('SAVE IMAGE'),
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    disabledForegroundColor: Colors.white24,
                    textStyle: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
              ),
            ),
            Semantics(
              label: _viewerExpanded
                  ? 'Exit full screen 3D preview'
                  : 'Full screen 3D preview',
              button: true,
              container: true,
              excludeSemantics: true,
              child: Tooltip(
                message: _viewerExpanded ? 'Exit full screen' : 'Full screen',
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: _toggleFullscreen,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _viewerExpanded
                              ? Icons.fullscreen_exit
                              : Icons.fullscreen,
                          size: 20,
                          color: Colors.white70,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _viewerExpanded ? 'EXIT' : 'FULL',
                          style: const TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _partButton(String label, String key, String tooltip) {
    final open = _openParts.contains(key);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Semantics(
        label: tooltip,
        button: true,
        container: true,
        excludeSemantics: true,
        child: Tooltip(
          message: '$tooltip (or click the part on the car)',
          child: InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: () => _togglePart(key, label),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: open
                    ? StudioColors.aiAccent
                    : Colors.white.withAlpha(12),
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: open ? StudioColors.aiAccent : Colors.white24,
                ),
              ),
              child: Text(
                label,
                style: TextStyle(
                  color: open ? Colors.white : Colors.white70,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _cameraButton(String label, String view, String tooltip) {
    final selected = _cameraView == view;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Semantics(
        label: tooltip,
        button: true,
        container: true,
        excludeSemantics: true,
        child: Tooltip(
          message: tooltip,
          child: InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: () => _setCameraView(view),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: selected ? Colors.white : Colors.white.withAlpha(12),
                borderRadius: BorderRadius.circular(7),
                border: Border.all(
                  color: selected ? Colors.white : Colors.white24,
                ),
              ),
              child: Text(
                label,
                style: TextStyle(
                  color: selected ? Colors.black : Colors.white70,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildControlSlider(
    String label,
    double value,
    ValueChanged<double> onChanged, {
    double min = 0,
    double max = 1,
    int divisions = 100,
    String? semanticLabel,
  }) {
    String format(double val) =>
        max <= 1 ? '${(val * 100).round()}%' : val.toStringAsFixed(2);

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The slider below announces both the label and the value. Leaving
          // these two texts in the semantics tree makes a screen reader say
          // "Opacity" twice.
          ExcludeSemantics(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  label,
                  style: const TextStyle(fontSize: 12, color: Colors.white70),
                ),
                Text(
                  format(value),
                  style: const TextStyle(fontSize: 12, color: Colors.white),
                ),
              ],
            ),
          ),
          Tooltip(
            message: 'Adjust $label',
            child: Semantics(
              label: semanticLabel ?? label,
              child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                onChanged: onChanged,
                divisions: divisions,
                label: format(value),
                semanticFormatterCallback: format,
                activeColor: StudioColors.aiAccent,
                inactiveColor: Colors.white12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Loads the 3D scene of a vehicle in the background and hands it to the
/// platform viewer.
class _VehicleSceneView extends StatefulWidget {
  const _VehicleSceneView({
    super.key,
    required this.vehicle,
    this.baseArtwork,
    this.layers = const <WrapLayer>[],
    this.openParts = const <String>{},
    this.stickerAssets = const <String, Uint8List>{},
  });

  final TeslaModel vehicle;

  /// Unmasked design the layers are drawn over, or `null` for a stock car.
  final Uint8List? baseArtwork;

  /// Layer stack to bake into the texture.
  final List<WrapLayer> layers;

  /// Open 3D parts to restore when a new design reloads the viewer.
  final Set<String> openParts;

  /// Bundled sticker PNGs, keyed by catalog id.
  final Map<String, Uint8List> stickerAssets;

  @override
  State<_VehicleSceneView> createState() => _VehicleSceneViewState();
}

class _VehicleSceneViewState extends State<_VehicleSceneView> {
  // `late final`: the scene is loaded once per design and never replaced, but
  // the loader needs `widget`, which a plain field initializer cannot read.
  late final Future<Uint8List?> _scene = _load();

  Future<Uint8List?> _load() async {
    final base = widget.baseArtwork;
    if (base == null) {
      return loadVehicleScene(widget.vehicle);
    }

    // The texture is the design with its layers baked in, so the 3D preview
    // shows exactly what the export will contain. It has to keep the vehicle's
    // template aspect ratio: a square texture stretches every non-square UV
    // atlas (the Cybertruck is 1024x768) and misplaces the artwork on the car.
    final composed = composeVehicleTexture(
      vehicle: widget.vehicle,
      base: base,
      layers: widget.layers,
      stickerAssets: widget.stickerAssets,
    );
    return loadVehicleScene(widget.vehicle, design: composed ?? base);
  }

  @override
  Widget build(BuildContext context) {
    if (!has3dViewer) {
      return VehicleViewer(
        vehicle: widget.vehicle,
        modelBytes: null,
        openParts: widget.openParts,
      );
    }

    return FutureBuilder<Uint8List?>(
      future: _scene,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(strokeWidth: 2),
                SizedBox(height: 12),
                Text(
                  'Preparing the 3D model...',
                  style: TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ],
            ),
          );
        }

        final bytes = snapshot.data;
        if (bytes == null) {
          return VehicleViewer(
            vehicle: widget.vehicle,
            modelBytes: null,
            loadFailed: true,
            openParts: widget.openParts,
          );
        }
        return VehicleViewer(
          vehicle: widget.vehicle,
          modelBytes: bytes,
          openParts: widget.openParts,
        );
      },
    );
  }
}

/// Result of the publish dialog.
class _PublishPayload {
  const _PublishPayload({
    required this.title,
    required this.author,
    required this.tags,
  });

  final String title;
  final String author;
  final List<String> tags;
}

/// Collects a title, an author handle and up to six tags before a wrap goes
/// to the community gallery.
class _PublishDialog extends StatefulWidget {
  const _PublishDialog({
    required this.design,
    required this.vehicleName,
    required this.initialTags,
  });

  final WrapDesign design;
  final String vehicleName;
  final List<String> initialTags;

  @override
  State<_PublishDialog> createState() => _PublishDialogState();
}

class _PublishDialogState extends State<_PublishDialog> {
  late final TextEditingController _titleController;
  final TextEditingController _authorController = TextEditingController();
  final TextEditingController _tagController = TextEditingController();
  late final Set<String> _tags;
  String? _error;

  static const List<String> _suggestions = [
    'custom',
    'football',
    'city',
    'racing',
    'camo',
    'luxury',
    'geometric',
    'turkish',
    'floral',
    'night',
  ];

  @override
  void initState() {
    super.initState();
    final proposed = widget.design.title?.trim();
    final fallback = widget.design.prompt.trim();
    final title = (proposed == null || proposed.isEmpty) ? fallback : proposed;
    _titleController = TextEditingController(
      text: title.length > 48 ? title.substring(0, 48) : title,
    );
    _tags = widget.initialTags.take(6).toSet();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _authorController.dispose();
    _tagController.dispose();
    super.dispose();
  }

  void _addTag(String raw) {
    final slug = DesignTags.slugify(raw);
    if (slug.isEmpty) return;
    if (_tags.contains(slug)) return;
    if (_tags.length >= 6) {
      setState(() => _error = 'Up to six tags.');
      return;
    }
    setState(() {
      _tags.add(slug);
      _tagController.clear();
      _error = null;
    });
  }

  void _submit() {
    final title = _titleController.text.trim();
    if (title.length < 2) {
      setState(() => _error = 'Give the wrap a title (2+ characters).');
      return;
    }
    if (_tags.isEmpty) {
      setState(() => _error = 'Pick at least one tag.');
      return;
    }
    Navigator.of(context).pop(
      _PublishPayload(
        title: title,
        author: _authorController.text.trim().isEmpty
            ? 'Guest'
            : _authorController.text.trim(),
        tags: _tags.toList(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final remaining = _suggestions.where((t) => !_tags.contains(t)).toList();
    return AlertDialog(
      backgroundColor: StudioColors.surfaceHigh,
      title: const Text(
        'PUBLISH TO GALLERY',
        style: TextStyle(fontSize: 18, letterSpacing: 1.2),
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Your wrap is saved as a Tesla-ready PNG (clipped to the body '
                'panels) and shown in the Community section of the gallery.',
                style: TextStyle(color: Colors.white54, fontSize: 12),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  height: 110,
                  width: double.infinity,
                  color: const Color(0xFFEFF1F4),
                  padding: const EdgeInsets.all(8),
                  child: Image.memory(
                    widget.design.bytes,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                'TITLE',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 4),
              TextField(
                controller: _titleController,
                maxLength: 48,
                decoration: const InputDecoration(
                  hintText: 'e.g. Istanbul Night Skyline',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'AUTHOR (OPTIONAL)',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 4),
              TextField(
                controller: _authorController,
                maxLength: 24,
                decoration: const InputDecoration(
                  hintText: 'Guest',
                  counterText: '',
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'TAGS (1–6)',
                style: TextStyle(
                  color: Colors.white70,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 1,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final tag in _tags)
                    InputChip(
                      label: Text(DesignTags.label(tag)),
                      onDeleted: () => setState(() => _tags.remove(tag)),
                      deleteButtonTooltipMessage: 'Remove tag',
                      backgroundColor: Colors.white.withAlpha(16),
                      side: const BorderSide(color: Colors.white24),
                      labelStyle: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                      ),
                      deleteIconColor: Colors.white60,
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _tagController,
                      onSubmitted: _addTag,
                      decoration: const InputDecoration(
                        hintText: 'Add a tag (e.g. football)',
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: () => _addTag(_tagController.text),
                    child: const Text('ADD'),
                  ),
                ],
              ),
              if (remaining.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final tag in remaining)
                      ActionChip(
                        label: Text('+ ${DesignTags.label(tag)}'),
                        onPressed: () => _addTag(tag),
                        backgroundColor: Colors.white.withAlpha(8),
                        side: const BorderSide(color: Colors.white12),
                        labelStyle: const TextStyle(
                          color: Colors.white60,
                          fontSize: 11,
                        ),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: Color(0xFFFF8A80),
                    fontSize: 12,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('CANCEL'),
        ),
        ElevatedButton.icon(
          onPressed: _submit,
          icon: const Icon(Icons.publish_outlined, size: 16),
          label: const Text('PUBLISH'),
          style: ElevatedButton.styleFrom(
            backgroundColor: StudioColors.accent,
            foregroundColor: Colors.white,
            textStyle: const TextStyle(
              fontWeight: FontWeight.w800,
              letterSpacing: 0.8,
            ),
          ),
        ),
      ],
    );
  }
}
