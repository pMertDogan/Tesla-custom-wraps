import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../core/theme.dart';
import '../models/tesla_model.dart';
import '../models/wrap_design.dart';
import '../services/export_service.dart';
import '../services/vehicle_service.dart';
import '../widgets/wrap_tile.dart';
import 'studio_page.dart';

/// Browses the ready-made wrap designs shipped with the app, grouped by
/// vehicle.
///
/// Tapping a design opens it in the studio already loaded — preview it on
/// the car in 3D, tweak it with layers, or export it as-is. No generation
/// (and no API key) is needed just to use a preset.
class GalleryPage extends StatefulWidget {
  /// Creates the gallery.
  const GalleryPage({super.key});

  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  final TextEditingController _searchController = TextEditingController();

  String? _selectedVehicleId;
  String _query = '';

  /// Asset paths whose bytes are still being loaded into the studio.
  ///
  /// Keyed by tile so the tapped tile can show progress instead of the whole
  /// page blocking.
  final Set<String> _loading = <String>{};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vehicles = VehicleService.getVehicles();
    final selected = _selectedVehicleId == null
        ? null
        : VehicleService.findById(_selectedVehicleId!);

    final entries = _entriesFor(vehicles, selected);
    final query = _query.trim().toLowerCase();
    final visible = query.isEmpty
        ? entries
        : entries
              .where(
                (entry) =>
                    entry.label.toLowerCase().contains(query) ||
                    entry.vehicle.name.toLowerCase().contains(query),
              )
              .toList();
    final totalDesigns = vehicles.fold<int>(
      0,
      (sum, vehicle) => sum + vehicle.exampleWraps.length,
    );

    return Scaffold(
      backgroundColor: StudioColors.background,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text(
          'READY-MADE WRAPS',
          overflow: TextOverflow.ellipsis,
          style: TextStyle(letterSpacing: 2),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1320),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                child: Text(
                  'Pick a design to open it on the car. Tweak it, put it in 3D or export it.',
                  style: TextStyle(
                    color: Colors.white.withAlpha(140),
                    fontSize: 13,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: _buildSearchField(),
              ),
              // Desktop wraps the filters so none hides past the right edge;
              // a phone keeps them on one swipeable row instead of spending a
              // third of the screen on chips.
              if (MediaQuery.sizeOf(context).width >= 760)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                  child: Wrap(
                    children: [
                      _vehicleChip('ALL', null, totalDesigns),
                      for (final vehicle in vehicles)
                        _vehicleChip(
                          vehicle.name,
                          vehicle.id,
                          vehicle.exampleWraps.length,
                        ),
                    ],
                  ),
                )
              else
                SizedBox(
                  height: 52,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    children: [
                      _vehicleChip('ALL', null, totalDesigns),
                      for (final vehicle in vehicles)
                        _vehicleChip(
                          vehicle.name,
                          vehicle.id,
                          vehicle.exampleWraps.length,
                        ),
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Text(
                  _summary(
                    visible.length,
                    selected,
                    totalDesigns,
                    vehicles.length,
                  ),
                  style: const TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ),
              Expanded(
                child: visible.isEmpty
                    ? _buildEmptyState()
                    : GridView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                        gridDelegate:
                            const SliverGridDelegateWithMaxCrossAxisExtent(
                              maxCrossAxisExtent: 260,
                              mainAxisSpacing: 14,
                              crossAxisSpacing: 14,
                              childAspectRatio: 0.95,
                            ),
                        itemCount: visible.length,
                        itemBuilder: (context, index) {
                          final entry = visible[index];
                          return WrapTile(
                            assetPath: entry.assetPath,
                            label: entry.label,
                            vehicleName: entry.vehicle.name,
                            loading: _loading.contains(entry.assetPath),
                            onTap: () => _openPreset(entry),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Entries for the current vehicle filter.
  ///
  /// "ALL" interleaves the vehicles (one design per car, then the next
  /// design) instead of listing 36 Cybertrucks first, so the first screen
  /// shows the variety the gallery actually has.
  List<_GalleryEntry> _entriesFor(
    List<TeslaModel> vehicles,
    TeslaModel? selected,
  ) {
    if (selected != null) {
      return [
        for (final path in selected.exampleWraps)
          _GalleryEntry(vehicle: selected, assetPath: path),
      ];
    }

    final largest = vehicles.fold<int>(
      0,
      (max, vehicle) =>
          vehicle.exampleWraps.length > max ? vehicle.exampleWraps.length : max,
    );
    final entries = <_GalleryEntry>[];
    // Rotate each vehicle's list by a different offset so one screen shows
    // twelve different designs instead of the same design twelve times.
    for (var index = 0; index < largest; index++) {
      for (var v = 0; v < vehicles.length; v++) {
        final list = vehicles[v].exampleWraps;
        if (list.isEmpty || index >= list.length) continue;
        final slot = (index + v * 5) % list.length;
        entries.add(_GalleryEntry(vehicle: vehicles[v], assetPath: list[slot]));
      }
    }
    return entries;
  }

  String _summary(
    int visible,
    TeslaModel? selected,
    int totalDesigns,
    int vehicleCount,
  ) {
    if (_query.trim().isNotEmpty) {
      return '$visible ${visible == 1 ? 'design' : 'designs'} match '
          '"${_query.trim()}"';
    }
    if (selected != null) {
      return '$visible designs for ${selected.name} · tap one to open it in 3D';
    }
    return '$totalDesigns designs across $vehicleCount vehicles';
  }

  Widget _buildSearchField() {
    final compact = MediaQuery.sizeOf(context).width < 600;
    return SizedBox(
      height: 44,
      child: TextField(
        controller: _searchController,
        style: const TextStyle(color: Colors.white, fontSize: 14),
        onChanged: (value) => setState(() => _query = value),
        decoration: InputDecoration(
          hintText: compact
              ? 'Search designs or models — try "camo"'
              : 'Search designs or models — try "camo" or "Model 3"',
          hintStyle: const TextStyle(color: Colors.white30, fontSize: 13),
          prefixIcon: const Icon(Icons.search, color: Colors.white38, size: 20),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(
                    Icons.close,
                    color: Colors.white54,
                    size: 18,
                  ),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _query = '');
                  },
                ),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.search_off, color: Colors.white24, size: 40),
            const SizedBox(height: 12),
            const Text(
              'No designs match this search.',
              style: TextStyle(color: Colors.white70, fontSize: 15),
            ),
            const SizedBox(height: 6),
            const Text(
              'Try another name or clear the filters.',
              style: TextStyle(color: Colors.white38, fontSize: 12),
            ),
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: () {
                _searchController.clear();
                setState(() {
                  _query = '';
                  _selectedVehicleId = null;
                });
              },
              child: const Text('CLEAR FILTERS'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _vehicleChip(String label, String? id, int count) {
    final selected = _selectedVehicleId == id;
    return Padding(
      padding: const EdgeInsets.only(right: 6, bottom: 6),
      child: ChoiceChip(
        label: Text('$label · $count'),
        selected: selected,
        onSelected: (_) => setState(() => _selectedVehicleId = id),
        labelStyle: TextStyle(
          color: selected ? Colors.black : Colors.white70,
          fontSize: 12,
          fontWeight: FontWeight.bold,
        ),
        backgroundColor: Colors.white.withAlpha(10),
        selectedColor: Colors.white,
        showCheckmark: false,
      ),
    );
  }

  /// Loads [entry]'s bytes and opens them in the studio for its vehicle.
  Future<void> _openPreset(_GalleryEntry entry) async {
    if (_loading.contains(entry.assetPath)) return;
    setState(() => _loading.add(entry.assetPath));
    try {
      final design = await loadPresetDesign(entry.vehicle, entry.assetPath);
      if (!mounted) return;

      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) =>
              StudioPage(vehicle: entry.vehicle, initialDesign: design),
        ),
      );
    } on Object catch (error) {
      debugPrint('Preset load failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('Could not load "${entry.label}".'),
              backgroundColor: StudioColors.surfaceHigh,
              duration: const Duration(seconds: 3),
            ),
          );
      }
    } finally {
      if (mounted) setState(() => _loading.remove(entry.assetPath));
    }
  }
}

class _GalleryEntry {
  const _GalleryEntry({required this.vehicle, required this.assetPath});

  final TeslaModel vehicle;
  final String assetPath;

  String get fileName => assetPath.split('/').last;

  /// Human readable design name, e.g. `Camo_Blue.png` -> `Camo Blue`.
  String get label => fileName.replaceAll('.png', '').replaceAll('_', ' ');
}

/// Loads a preset asset as a [WrapDesign] for [vehicle].
///
/// Shared by the gallery and any other surface that offers ready-made wraps
/// (home hero, vehicle cards) so every entry point behaves identically:
/// load bytes, hand them to the studio as the starting design.
Future<WrapDesign> loadPresetDesign(
  TeslaModel vehicle,
  String assetPath,
) async {
  final data = await rootBundle.load(assetPath);
  final raw = data.buffer.asUint8List();
  // Most Tesla examples match the template exactly, but five Cybertruck
  // examples are 1024x1024 squares. Conform every preset to the vehicle's
  // atlas here so the preview, the 3D texture and the export all see the same
  // pixels instead of letting each surface crop differently.
  final bytes =
      WrapExporter.coverCropToTemplate(
        raw,
        templateWidth: vehicle.templateWidth,
        templateHeight: vehicle.templateHeight,
      ) ??
      raw;
  final fileName = assetPath.split('/').last;
  final label = fileName.replaceAll('.png', '').replaceAll('_', ' ');
  return WrapDesign(
    id: 'preset_${vehicle.id}_$fileName',
    modelId: vehicle.id,
    prompt: label,
    bytes: bytes,
    mimeType: 'image/png',
    providerId: 'preset',
    createdAt: DateTime.now(),
  );
}
