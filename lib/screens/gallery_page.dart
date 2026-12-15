import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../core/theme.dart';
import '../models/tesla_model.dart';
import '../models/wrap_design.dart';
import '../services/export_service.dart';
import '../services/vehicle_service.dart';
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
  String? _selectedVehicleId;

  /// Asset paths whose bytes are still being loaded into the studio.
  ///
  /// Keyed by tile so the tapped tile can show progress instead of the whole
  /// page blocking.
  final Set<String> _loading = <String>{};

  @override
  Widget build(BuildContext context) {
    final vehicles = VehicleService.getVehicles();
    final selected = _selectedVehicleId == null
        ? null
        : VehicleService.findById(_selectedVehicleId!);

    final entries = selected == null
        ? <_GalleryEntry>[
            for (final vehicle in vehicles)
              for (final path in vehicle.exampleWraps)
                _GalleryEntry(vehicle: vehicle, assetPath: path),
          ]
        : <_GalleryEntry>[
            for (final path in selected.exampleWraps)
              _GalleryEntry(vehicle: selected, assetPath: path),
          ];

    return Scaffold(
      backgroundColor: StudioColors.background,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: const Text(
          'READY-MADE WRAPS',
          style: TextStyle(letterSpacing: 2),
        ),
        actions: [
          if (selected != null)
            TextButton(
              onPressed: () => setState(() => _selectedVehicleId = null),
              child: const Text('SHOW ALL'),
            ),
          const SizedBox(width: 20),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
            child: Text(
              'Pick a design to open it on the car. Then tweak it or export it.',
              style: TextStyle(color: Colors.white54, fontSize: 13),
            ),
          ),
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              children: [
                _vehicleChip('ALL', null),
                for (final vehicle in vehicles)
                  _vehicleChip(vehicle.name, vehicle.id),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: entries.isEmpty
                ? const Center(
                    child: Text(
                      'No designs for this vehicle yet.',
                      style: TextStyle(color: Colors.white38),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(20),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 260,
                          crossAxisSpacing: 16,
                          mainAxisSpacing: 16,
                        ),
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      return _GalleryTile(
                        entry: entry,
                        loading: _loading.contains(entry.assetPath),
                        onTap: () => _openPreset(entry),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _vehicleChip(String label, String? id) {
    final selected = _selectedVehicleId == id;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: selected,
        onSelected: (_) => setState(() => _selectedVehicleId = id),
        labelStyle: TextStyle(
          color: selected ? Colors.black : Colors.white70,
          fontSize: 12,
          fontWeight: FontWeight.bold,
        ),
        backgroundColor: Colors.white.withAlpha(10),
        selectedColor: Colors.white,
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

class _GalleryTile extends StatelessWidget {
  const _GalleryTile({
    required this.entry,
    required this.loading,
    required this.onTap,
  });

  final _GalleryEntry entry;
  final bool loading;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Open ${entry.vehicle.name} - ${entry.label} in the studio',
      child: Semantics(
        label: 'Open ${entry.vehicle.name} wrap ${entry.label} in studio',
        button: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: loading ? null : onTap,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              decoration: BoxDecoration(
                color: StudioColors.surfaceHigh,
                border: Border.all(color: Colors.white24),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.asset(
                    entry.assetPath,
                    fit: BoxFit.cover,
                    // Dark templates (stealth/camo) are near-black on near-black:
                    // the tile border + backing keep them readable as cards.
                    frameBuilder: (context, child, frame, wasSync) {
                      if (frame == null) {
                        return const ColoredBox(color: Color(0xFF1A1A1A));
                      }
                      return child;
                    },
                  ),
                  Container(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter,
                        end: Alignment.topCenter,
                        colors: [
                          Colors.black.withAlpha(200),
                          Colors.transparent,
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: 8,
                    left: 10,
                    right: 10,
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                entry.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              Text(
                                entry.vehicle.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (loading)
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          const Icon(
                            Icons.play_circle_outline,
                            color: Colors.white70,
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
    );
  }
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
