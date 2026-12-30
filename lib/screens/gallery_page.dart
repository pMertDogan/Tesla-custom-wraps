import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../core/theme.dart';
import '../models/tesla_model.dart';
import '../models/wrap_design.dart';
import '../services/asset_paths.dart';
import '../services/community_service.dart';
import '../services/design_tags.dart';
import '../services/export_service.dart';
import '../services/share_service.dart';
import '../services/theme_catalog.dart';
import '../services/vehicle_service.dart';
import '../widgets/wrap_tile.dart';
import 'studio_page.dart';

/// Browses the wrap library: Tesla's ready-made examples, the football / city
/// / original theme collections and wraps shared by the community.
///
/// Tapping a design opens it in the studio already loaded — preview it on the
/// car in 3D, tweak it with layers, or export it as-is. No generation (and no
/// API key) is needed just to use a preset.
class GalleryPage extends StatefulWidget {
  /// Creates the gallery.
  const GalleryPage({super.key});

  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  final TextEditingController _searchController = TextEditingController();

  String? _selectedVehicleId;
  String? _themeFilter;
  String? _tagFilter;
  String _query = '';

  List<CommunityDesign> _community = const <CommunityDesign>[];

  /// Asset paths / entry keys whose bytes are still being loaded into the
  /// studio, so the tapped tile can show progress instead of blocking the
  /// page.
  final Set<String> _loading = <String>{};

  late final List<_GalleryEntry> _catalog = _buildCatalog();

  bool _sharedHandled = false;

  @override
  void initState() {
    super.initState();
    _loadCommunity();
    WidgetsBinding.instance.addPostFrameCallback((_) => _openSharedLink());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadCommunity({bool silent = false}) async {
    final designs = await CommunityService.list();
    if (!mounted) return;
    setState(() {
      _community = designs;
    });
    if (!silent) {
      // nothing else to do; the grid rebuilds with the fresh list
    }
  }

  /// Opens `?share=<id>` links straight in the studio.
  Future<void> _openSharedLink() async {
    if (_sharedHandled) return;
    final sharedId = Uri.base.queryParameters['share'];
    if (sharedId == null || sharedId.isEmpty) return;
    _sharedHandled = true;
    final design = await CommunityService.fetch(sharedId);
    if (!mounted) return;
    if (design == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('That shared wrap could not be found.'),
            backgroundColor: StudioColors.surfaceHigh,
          ),
        );
      return;
    }
    final entry = _entryForCommunity(design);
    await _openEntry(entry);
  }

  List<_GalleryEntry> _buildCatalog() {
    final vehicles = VehicleService.getVehicles();
    final entries = <_GalleryEntry>[];

    // Themed collections, interleaved across vehicles so the first screen
    // shows a spread of themes and models instead of 24 Cybertrucks.
    final themes = ThemeCatalog.themes;
    for (var index = 0; index < themes.length; index++) {
      for (var v = 0; v < vehicles.length; v++) {
        final theme = themes[(index + v * 3) % themes.length];
        final vehicle = vehicles[v];
        final path = ThemeCatalog.assetPath(vehicle, theme);
        entries.add(
          _GalleryEntry(
            key: path,
            vehicle: vehicle,
            title: theme.name,
            tags: theme.tags,
            assetPath: path,
            previewPath: previewAssetPath(path),
          ),
        );
      }
    }

    // Tesla's own examples, interleaved the same way.
    final largest = vehicles.fold<int>(
      0,
      (max, vehicle) =>
          vehicle.exampleWraps.length > max ? vehicle.exampleWraps.length : max,
    );
    for (var index = 0; index < largest; index++) {
      for (var v = 0; v < vehicles.length; v++) {
        final list = vehicles[v].exampleWraps;
        if (list.isEmpty || index >= list.length) continue;
        final slot = (index + v * 5) % list.length;
        final path = list[slot];
        final title = _titleForPath(path);
        entries.add(
          _GalleryEntry(
            key: path,
            vehicle: vehicles[v],
            title: title,
            tags: DesignTags.forPreset(title),
            assetPath: path,
            previewPath: previewAssetPath(path),
          ),
        );
      }
    }
    return entries;
  }

  _GalleryEntry _entryForCommunity(CommunityDesign design) {
    final vehicles = VehicleService.getVehicles();
    final vehicle = vehicles.firstWhere(
      (v) => v.id == design.vehicleId,
      orElse: () => vehicles.first,
    );
    return _GalleryEntry(
      key: 'community_${design.id}',
      vehicle: vehicle,
      title: design.title,
      tags: design.tags,
      community: design,
      isCommunity: true,
      author: design.author,
    );
  }

  bool _inTheme(_GalleryEntry entry, String theme) {
    if (theme == DesignTags.community) return entry.isCommunity;
    // Community wraps keep their own tags, so a published football wrap also
    // shows up under FOOTBALL.
    return entry.tags.contains(theme);
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final compact = width < 760;
    final vehicles = VehicleService.getVehicles();
    final selected = _selectedVehicleId == null
        ? null
        : VehicleService.findById(_selectedVehicleId!);

    // Ready-made themes and Tesla examples lead the grid (each has a rendered
    // 3D car preview); community uploads follow so the first screen is not
    // dominated by flat 2D atlases.
    final allEntries = <_GalleryEntry>[
      ..._catalog,
      for (final design in _community) _entryForCommunity(design),
    ];
    final byVehicle = selected == null
        ? allEntries
        : allEntries.where((entry) => entry.vehicle.id == selected.id).toList();

    final themeCounts = <String, int>{
      for (final theme in DesignTags.themes.keys)
        theme: byVehicle.where((entry) => _inTheme(entry, theme)).length,
    };
    final scoped = _themeFilter == null
        ? byVehicle
        : byVehicle.where((entry) => _inTheme(entry, _themeFilter!)).toList();

    // Tag counts for the active collection. Collection slugs themselves are
    // not offered as second row tags (they are the first row).
    final tagCounts = <String, int>{};
    for (final entry in scoped) {
      for (final tag in entry.tags) {
        if (DesignTags.themes.containsKey(tag)) continue;
        tagCounts[tag] = (tagCounts[tag] ?? 0) + 1;
      }
    }
    final sortedTags = tagCounts.keys.toList();
    // Ties (every club appears on 12 vehicles) follow the catalogue order, so
    // Galatasaray / Fenerbahçe / İstanbul / Ankara sit at the front of the row.
    final canonical = <String, int>{};
    var order = 0;
    for (final theme in ThemeCatalog.themes) {
      for (final tag in theme.tags) {
        canonical.putIfAbsent(tag, () => order++);
      }
    }
    // Inside a collection the 50 clubs / cities come first; colour and motif
    // tags follow, so the chip row starts with Galatasaray, Fenerbahçe, …
    final collectionIds = _themeFilter == null
        ? const <String>{}
        : ThemeCatalog.themes
              .where((theme) => theme.kind == _themeFilter)
              .map((theme) => theme.id)
              .toSet();
    sortedTags.sort((a, b) {
      if (_themeFilter != null) {
        final pa = collectionIds.contains(a) ? 0 : 1;
        final pb = collectionIds.contains(b) ? 0 : 1;
        if (pa != pb) return pa.compareTo(pb);
      }
      final diff = tagCounts[b]!.compareTo(tagCounts[a]!);
      if (diff != 0) return diff;
      final ia = canonical[a] ?? 99999;
      final ib = canonical[b] ?? 99999;
      if (ia != ib) return ia.compareTo(ib);
      return a.compareTo(b);
    });
    // A collection with 50 clubs or cities shows every tag; the unfiltered row
    // stays to the most common tags so it does not push the grid off screen.
    // Crest and emblem chips need room alongside the 50 club chips.
    final tagLimit = _themeFilter != null ? 90 : (compact ? 28 : 20);
    final tagOptions = sortedTags.take(tagLimit).toList();
    if (_tagFilter != null && !tagOptions.contains(_tagFilter)) {
      tagOptions.insert(0, _tagFilter!);
    }

    final query = _query.trim().toLowerCase();
    final visible = scoped.where((entry) {
      if (_tagFilter != null && !entry.tags.contains(_tagFilter)) return false;
      if (query.isEmpty) return true;
      if (entry.title.toLowerCase().contains(query)) return true;
      if (entry.vehicle.name.toLowerCase().contains(query)) return true;
      if ((entry.author ?? '').toLowerCase().contains(query)) return true;
      for (final tag in entry.tags) {
        if (tag.contains(query) ||
            DesignTags.label(tag).toLowerCase().contains(query)) {
          return true;
        }
      }
      return false;
    }).toList();

    final totalTagCount = tagCounts.length;

    return Scaffold(
      backgroundColor: StudioColors.background,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(
          'READY-MADE WRAPS',
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            letterSpacing: compact ? 1.2 : 2,
            fontSize: compact ? 17 : 20,
          ),
        ),
      ),
      floatingActionButton: SizedBox(
        width: 64,
        height: 64,
        child: FloatingActionButton(
          backgroundColor: StudioColors.accent,
          foregroundColor: Colors.white,
          shape: const CircleBorder(),
          tooltip: 'Create your own wrap in the studio',
          onPressed: () => _openCreate(selected ?? vehicles.first),
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.add, size: 22),
              Text(
                'CREATE',
                style: TextStyle(
                  fontSize: 8,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.4,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1320),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!compact)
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
                padding: EdgeInsets.fromLTRB(
                  compact ? 12 : 20,
                  compact ? 10 : 14,
                  compact ? 12 : 20,
                  0,
                ),
                child: Row(
                  children: [
                    Expanded(child: _buildSearchField(compact)),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: compact ? 124 : 210,
                      child: _buildVehiclePicker(vehicles, selected),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              _chipLayout(compact, [
                _themeChip('ALL', null, byVehicle.length),
                for (final theme in DesignTags.themes.entries)
                  if (themeCounts[theme.key]! > 0 ||
                      theme.key == DesignTags.community)
                    _themeChip(theme.value, theme.key, themeCounts[theme.key]!),
              ]),
              _chipLayout(compact, [
                if (tagOptions.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'No tags in this collection yet.',
                      style: TextStyle(color: Colors.white38, fontSize: 12),
                    ),
                  ),
                for (final tag in tagOptions)
                  _tagChip(tag, tagCounts[tag] ?? 0),
              ]),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  compact ? 12 : 20,
                  4,
                  compact ? 12 : 20,
                  8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _summary(
                          visible.length,
                          query,
                          selected,
                          vehicles.length,
                          totalTagCount,
                          byVehicle.length,
                        ),
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    if (_selectedVehicleId != null ||
                        _themeFilter != null ||
                        _tagFilter != null ||
                        query.isNotEmpty)
                      GestureDetector(
                        onTap: _clearFilters,
                        child: const Text(
                          'CLEAR',
                          style: TextStyle(
                            color: Color(0xFFFF6B7D),
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: visible.isEmpty
                    ? _buildEmptyState()
                    : GridView.builder(
                        padding: EdgeInsets.fromLTRB(
                          compact ? 12 : 20,
                          0,
                          compact ? 12 : 20,
                          compact ? 112 : 96,
                        ),
                        gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: compact ? 210 : 260,
                          mainAxisSpacing: compact ? 10 : 14,
                          crossAxisSpacing: compact ? 10 : 14,
                          childAspectRatio: compact ? 0.88 : 1.0,
                        ),
                        itemCount: visible.length,
                        itemBuilder: (context, index) {
                          final entry = visible[index];
                          final community = entry.community;
                          return WrapTile(
                            key: ValueKey(entry.key),
                            assetPath: entry.assetPath,
                            previewPath: entry.previewPath,
                            imageProvider: community == null
                                ? null
                                : NetworkImage(community.imageUri.toString()),
                            label: entry.title,
                            vehicleName: entry.vehicle.name,
                            loading: _loading.contains(entry.key),
                            tags: entry.tags,
                            subtitleSuffix: entry.isCommunity
                                ? (entry.author ?? 'Guest')
                                : null,
                            tooltip: entry.isCommunity
                                ? 'Open ${entry.title} by ${entry.author ?? 'Guest'} in the studio'
                                : null,
                            semanticLabel: entry.isCommunity
                                ? 'Open ${entry.vehicle.name} wrap ${entry.title} by ${entry.author ?? 'Guest'} in studio'
                                : null,
                            onShare: community == null
                                ? null
                                : () => _shareCommunity(community),
                            onTap: () => _openEntry(entry),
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

  /// Puts filter chips on one swipeable row on phones, and wraps them on
  /// wider screens so no chip hides past the right edge.
  Widget _chipLayout(bool compact, List<Widget> chips) {
    if (chips.isEmpty) return const SizedBox.shrink();
    if (compact) {
      return SizedBox(
        height: 46,
        child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          children: chips,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 20, 4),
      child: Wrap(children: chips),
    );
  }

  void _clearFilters() {
    _searchController.clear();
    setState(() {
      _query = '';
      _selectedVehicleId = null;
      _themeFilter = null;
      _tagFilter = null;
    });
  }

  String _summary(
    int visible,
    String query,
    TeslaModel? selected,
    int vehicleCount,
    int tagCount,
    int total,
  ) {
    if (query.isNotEmpty) {
      return '$visible ${visible == 1 ? 'design' : 'designs'} match "$query"';
    }
    if (_tagFilter != null) {
      return '$visible designs tagged ${DesignTags.label(_tagFilter!)}'
          '${selected == null ? '' : ' · ${selected.name}'}';
    }
    if (_themeFilter != null) {
      final label = DesignTags.label(_themeFilter!);
      return '$visible $label designs'
          '${selected == null ? '' : ' · ${selected.name}'}';
    }
    if (selected != null) {
      return '$visible designs for ${selected.name} · tap one to open it in 3D';
    }
    return '$total designs · $vehicleCount vehicles · $tagCount tags';
  }

  Widget _buildSearchField(bool compact) {
    return SizedBox(
      height: 44,
      child: Semantics(
        label: 'Search designs',
        textField: true,
        child: TextField(
          controller: _searchController,
          style: const TextStyle(color: Colors.white, fontSize: 14),
          textInputAction: TextInputAction.search,
          onChanged: (value) => setState(() => _query = value),
          decoration: InputDecoration(
            hintText: compact
                ? 'Search teams, cities, styles'
                : 'Search designs, teams or cities — try "camo" or "Istanbul"',
            hintStyle: const TextStyle(color: Colors.white30, fontSize: 13),
            prefixIcon: const Icon(
              Icons.search,
              color: Colors.white38,
              size: 20,
            ),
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
      ),
    );
  }

  Widget _buildVehiclePicker(List<TeslaModel> vehicles, TeslaModel? selected) {
    return PopupMenuButton<String?>(
      tooltip: 'Filter by vehicle',
      color: StudioColors.surfaceHigh,
      onSelected: (id) => setState(() => _selectedVehicleId = id),
      itemBuilder: (context) => [
        const PopupMenuItem<String?>(
          value: null,
          child: Text('All vehicles', style: TextStyle(fontSize: 13)),
        ),
        for (final vehicle in vehicles)
          PopupMenuItem<String?>(
            value: vehicle.id,
            child: Text(vehicle.name, style: const TextStyle(fontSize: 13)),
          ),
      ],
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: StudioColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white12),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.directions_car_outlined,
              size: 16,
              color: Colors.white54,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                selected?.name ?? 'All vehicles',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ),
            const Icon(Icons.expand_more, size: 16, color: Colors.white38),
          ],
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
              'Try another team, city or style — or clear the filters.',
              style: TextStyle(color: Colors.white38, fontSize: 12),
            ),
            const SizedBox(height: 14),
            OutlinedButton(
              onPressed: _clearFilters,
              child: const Text('CLEAR FILTERS'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _themeChip(String label, String? id, int count) {
    final selected = _themeFilter == id;
    final title = '$label · $count';
    return Padding(
      padding: const EdgeInsets.only(right: 6, bottom: 6),
      child: ChoiceChip(
        label: Text(title),
        selected: selected,
        onSelected: (_) => setState(() {
          _themeFilter = id;
          _tagFilter = null;
        }),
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

  Widget _tagChip(String tag, int count) {
    final selected = _tagFilter == tag;
    return Padding(
      padding: const EdgeInsets.only(right: 6, bottom: 6),
      child: ChoiceChip(
        label: Text('${DesignTags.label(tag)}  $count'),
        selected: selected,
        onSelected: (_) => setState(() {
          _tagFilter = selected ? null : tag;
        }),
        labelStyle: TextStyle(
          color: selected ? Colors.black : Colors.white70,
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
        ),
        backgroundColor: Colors.white.withAlpha(8),
        selectedColor: const Color(0xFFFF9A4D),
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  /// Loads [entry]'s bytes and opens them in the studio for its vehicle.
  Future<void> _openEntry(_GalleryEntry entry) async {
    if (_loading.contains(entry.key)) return;
    setState(() => _loading.add(entry.key));
    try {
      final WrapDesign design;
      final community = entry.community;
      if (community != null) {
        final bytes = await CommunityService.imageBytes(community);
        if (bytes == null) {
          throw StateError('The shared wrap image could not be downloaded.');
        }
        design = WrapDesign(
          id: 'community_${community.id}',
          modelId: entry.vehicle.id,
          prompt: community.prompt.isEmpty ? community.title : community.prompt,
          title: community.title,
          tags: community.tags,
          author: community.author,
          bytes: bytes,
          mimeType: 'image/png',
          providerId: 'community',
          createdAt: community.createdAt,
        );
      } else {
        final path = entry.assetPath;
        if (path == null) throw StateError('Missing preset asset.');
        design = await loadPresetDesign(
          entry.vehicle,
          path,
          title: entry.title,
          tags: entry.tags,
        );
      }
      if (!mounted) return;

      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) =>
              StudioPage(vehicle: entry.vehicle, initialDesign: design),
        ),
      );
      // A design may have been published from the studio.
      if (mounted) _loadCommunity(silent: true);
    } on Object catch (error) {
      debugPrint('Design load failed: $error');
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('Could not load "${entry.title}".'),
              backgroundColor: StudioColors.surfaceHigh,
              duration: const Duration(seconds: 3),
            ),
          );
      }
    } finally {
      if (mounted) setState(() => _loading.remove(entry.key));
    }
  }

  Future<void> _shareCommunity(CommunityDesign design) async {
    final url = design.shareUri.toString();
    final shared = await shareWrapLink(
      title: design.title,
      text: 'Check out this Tesla wrap: ${design.title}',
      url: url,
    );
    if (!mounted) return;
    final message = supportsNativeShare
        ? 'Share sheet opened for "${design.title}".'
        : shared
        ? 'Link copied — anyone with it can open "${design.title}".'
        : 'Share link: $url';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: StudioColors.surfaceHigh,
          duration: const Duration(seconds: 4),
        ),
      );
  }

  Future<void> _openCreate(TeslaModel vehicle) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => StudioPage(vehicle: vehicle)),
    );
    if (mounted) _loadCommunity(silent: true);
  }
}

String _titleForPath(String assetPath) {
  final fileName = assetPath.split('/').last;
  return fileName.replaceAll('.png', '').replaceAll('_', ' ');
}

class _GalleryEntry {
  const _GalleryEntry({
    required this.key,
    required this.vehicle,
    required this.title,
    required this.tags,
    this.assetPath,
    this.previewPath,
    this.community,
    this.isCommunity = false,
    this.author,
  });

  final String key;
  final TeslaModel vehicle;
  final String title;
  final List<String> tags;
  final String? assetPath;
  final String? previewPath;
  final CommunityDesign? community;
  final bool isCommunity;
  final String? author;

  String get label => title;
}

/// Loads a preset asset as a [WrapDesign] for [vehicle].
///
/// Shared by the gallery and any other surface that offers ready-made wraps
/// (home hero, vehicle cards) so every entry point behaves identically:
/// load bytes, hand them to the studio as the starting design.
Future<WrapDesign> loadPresetDesign(
  TeslaModel vehicle,
  String assetPath, {
  String? title,
  List<String> tags = const <String>[],
}) async {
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
  final displayTitle = title?.trim();
  return WrapDesign(
    id: 'preset_${vehicle.id}_$fileName',
    modelId: vehicle.id,
    prompt: label,
    title: displayTitle == null || displayTitle.isEmpty ? label : displayTitle,
    tags: tags.isEmpty ? DesignTags.forPreset(label) : tags,
    bytes: bytes,
    mimeType: 'image/png',
    providerId: 'preset',
    createdAt: DateTime.now(),
  );
}
