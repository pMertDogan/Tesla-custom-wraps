import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../models/tesla_model.dart';
import '../models/wrap_design.dart';
import '../services/asset_paths.dart';
import '../services/vehicle_service.dart';
import '../widgets/wrap_tile.dart';
import 'gallery_page.dart';
import 'studio_page.dart';

/// Landing page: pick a vehicle, browse the gallery, start designing.
class HomePage extends StatefulWidget {
  /// Creates the home page.
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final ScrollController _scrollController = ScrollController();

  /// Horizontal controller of the vehicle carousel, so the arrows next to it
  /// can bring the cars that sit past the right edge into view.
  final ScrollController _vehicleScroll = ScrollController();
  final GlobalKey _chooseKey = GlobalKey();

  bool _canScrollBack = false;
  bool _canScrollForward = false;

  /// One card plus its horizontal margin.
  static const double _vehicleCardStep = 346;

  @override
  void initState() {
    super.initState();
    _vehicleScroll.addListener(_syncCarouselArrows);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncCarouselArrows());
  }

  @override
  void dispose() {
    _vehicleScroll.removeListener(_syncCarouselArrows);
    _vehicleScroll.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _syncCarouselArrows() {
    if (!mounted || !_vehicleScroll.hasClients) return;
    final position = _vehicleScroll.position;
    final back = position.pixels > 1;
    final forward = position.pixels < position.maxScrollExtent - 1;
    if (back != _canScrollBack || forward != _canScrollForward) {
      setState(() {
        _canScrollBack = back;
        _canScrollForward = forward;
      });
    }
  }

  void _scrollVehicles(double direction) {
    if (!_vehicleScroll.hasClients) return;
    final position = _vehicleScroll.position;
    final target = (position.pixels + direction * _vehicleCardStep * 2).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    _vehicleScroll.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final vehicles = VehicleService.getVehicles();
    // The landing page is the first thing a phone sees: below 640 logical
    // pixels the labels in the app bar no longer fit next to the title.
    final compact = MediaQuery.sizeOf(context).width < 640;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        elevation: 0,
        title: Text(
          'TESLA WRAP STUDIO',
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
            fontSize: compact ? 16 : null,
            letterSpacing: compact ? 1 : 2,
          ),
        ),
        actions: compact
            ? [
                IconButton(
                  tooltip: 'Gallery',
                  icon: const Icon(Icons.grid_view, color: Colors.white),
                  onPressed: () => _openGallery(context),
                ),
                IconButton(
                  tooltip: 'Studio',
                  icon: const Icon(Icons.brush, color: Colors.white),
                  onPressed: () => _openStudio(context, vehicles.first),
                ),
                const SizedBox(width: 4),
              ]
            : [
                TextButton(
                  onPressed: () => _openGallery(context),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 44),
                  ),
                  child: const Text(
                    'GALLERY',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
                const SizedBox(width: 10),
                TextButton(
                  onPressed: () => _openStudio(context, vehicles.first),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 44),
                  ),
                  child: const Text(
                    'STUDIO',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
                const SizedBox(width: 20),
              ],
      ),
      body: SingleChildScrollView(
        controller: _scrollController,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHero(context, vehicles),
            _buildHowItWorks(context),
            _buildModelSelection(context, vehicles),
            _buildGallerySection(context, vehicles),
            _buildFooter(context),
          ],
        ),
      ),
    );
  }

  static void _openGallery(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const GalleryPage()),
    );
  }

  static void _openStudio(BuildContext context, TeslaModel vehicle) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => StudioPage(vehicle: vehicle)),
    );
  }

  static void _openStudioWithDesign(
    BuildContext context,
    TeslaModel vehicle,
    WrapDesign design,
  ) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) =>
            StudioPage(vehicle: vehicle, initialDesign: design),
      ),
    );
  }

  /// Loads [assetPath] for [vehicle] and opens it in the studio.
  ///
  /// The ready-made path: no generation, no API key. Failures surface as a
  /// short message instead of a dead tap.
  static Future<void> _openPreset(
    BuildContext context,
    TeslaModel vehicle,
    String assetPath,
  ) async {
    try {
      final design = await loadPresetDesign(vehicle, assetPath);
      if (!context.mounted) return;
      _openStudioWithDesign(context, vehicle, design);
    } on Object catch (error) {
      debugPrint('Preset load failed: $error');
      if (!context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Could not load that design. Try another one.'),
            duration: Duration(seconds: 3),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  /// Scrolls to the vehicle chooser instead of assuming which Tesla the
  /// visitor drives.
  void _scrollToVehicles() {
    final context = _chooseKey.currentContext;
    if (context == null) return;
    Scrollable.ensureVisible(
      context,
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      alignment: 0.02,
    );
  }

  // ---------------------------------------------------------------------
  // Hero
  // ---------------------------------------------------------------------

  Widget _buildHero(BuildContext context, List<TeslaModel> vehicles) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final compact = MediaQuery.sizeOf(context).width < 640;
    final horizontal = compact ? 20.0 : 40.0;

    final copy = Column(
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: StudioColors.accent.withAlpha(28),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: StudioColors.accent.withAlpha(96)),
          ),
          child: const Text(
            'FOR TESLA PAINT SHOP',
            style: TextStyle(
              color: Color(0xFFFF6B7D),
              fontSize: 11,
              letterSpacing: 1.8,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        SizedBox(height: compact ? 18 : 22),
        Text(
          'DESIGN WITHOUT\nLIMITS',
          textAlign: wide ? TextAlign.left : TextAlign.center,
          style: TextStyle(
            color: Colors.white,
            fontSize: wide ? 58 : (compact ? 34 : 42),
            height: 0.98,
            fontWeight: FontWeight.w900,
            letterSpacing: wide ? 2 : 1.2,
          ),
        ),
        SizedBox(height: compact ? 16 : 22),
        Text(
          'Pick a ready-made wrap, see it on your Tesla in 3D, make it yours '
          '— or describe your own and let AI draw it.',
          textAlign: wide ? TextAlign.left : TextAlign.center,
          style: TextStyle(
            color: Colors.white.withAlpha(185),
            fontSize: compact ? 15 : 18,
            height: 1.45,
            letterSpacing: 0.2,
          ),
        ),
        SizedBox(height: compact ? 24 : 32),
        Wrap(
          alignment: wide ? WrapAlignment.start : WrapAlignment.center,
          spacing: 14,
          runSpacing: 12,
          children: [
            ElevatedButton(
              onPressed: () {
                if (vehicles.isNotEmpty) _scrollToVehicles();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
                minimumSize: const Size(0, 48),
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 28 : 36,
                  vertical: compact ? 14 : 18,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              child: Text(
                'GET STARTED',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: compact ? 14 : 15,
                  letterSpacing: 0.6,
                ),
              ),
            ),
            OutlinedButton(
              onPressed: () => _openGallery(context),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white38),
                minimumSize: const Size(0, 48),
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 28 : 36,
                  vertical: compact ? 14 : 18,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              child: Text(
                'READY-MADE WRAPS',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: compact ? 14 : 15,
                  letterSpacing: 0.6,
                ),
              ),
            ),
          ],
        ),
        SizedBox(height: compact ? 18 : 24),
        Wrap(
          alignment: wide ? WrapAlignment.start : WrapAlignment.center,
          spacing: 18,
          runSpacing: 8,
          children: const [
            _HeroFact(text: 'No account needed'),
            _HeroFact(text: '3D preview'),
            _HeroFact(text: 'Tesla-ready PNG export'),
          ],
        ),
      ],
    );

    // The hero preview needs a bounded height of its own whenever it sits in
    // the narrow (stacked) column: without one the Stack inside it is laid
    // out with unbounded height, and the gradient overlay resolves to a NaN
    // shader that takes the whole app down before the first frame on phones
    // and narrow desktop windows.
    final preview = Container(
      height: wide ? null : (compact ? 220 : 340),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white12),
        boxShadow: const [
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 40,
            offset: Offset(0, 18),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(17),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              'images/hero-wraps.jpg',
              fit: BoxFit.cover,
              alignment: Alignment.center,
              filterQuality: FilterQuality.medium,
            ),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Color(0xCC000000),
                    Color(0xF2000000),
                  ],
                  stops: [0.45, 0.85, 1],
                ),
              ),
            ),
            const Positioned(
              left: 14,
              bottom: 12,
              child: Text(
                'Inside Tesla’s Paint Shop',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.6,
                  shadows: [Shadow(color: Colors.black, blurRadius: 6)],
                ),
              ),
            ),
          ],
        ),
      ),
    );

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          center: Alignment(0.55, -0.4),
          radius: 1.2,
          colors: [Color(0xFF1E2026), Color(0xFF0A0A0A)],
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              horizontal,
              compact ? 28 : 36,
              horizontal,
              compact ? 32 : 44,
            ),
            child: wide
                ? ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 520),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(flex: 5, child: copy),
                        const SizedBox(width: 44),
                        Expanded(
                          flex: 6,
                          child: SizedBox(height: 500, child: preview),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: [
                      copy,
                      const SizedBox(height: 26),
                      preview,
                    ],
                  ),
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // How it works
  // ---------------------------------------------------------------------

  Widget _buildHowItWorks(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 640;
    final steps = const [
      (
        icon: Icons.directions_car_outlined,
        title: 'Pick your Tesla',
        body:
            'All 12 models with an official wrap template — Cybertruck, '
            'Model 3, S, X and Y in every trim.',
      ),
      (
        icon: Icons.auto_awesome_outlined,
        title: 'Design it your way',
        body:
            'Start from a ready-made wrap, draw text and logos, or describe '
            'the look and let AI paint it on the right panels.',
      ),
      (
        icon: Icons.download_done_outlined,
        title: 'Put it on your car',
        body:
            'Export a Paint Shop ready PNG and upload it in the Tesla app or '
            'from a USB stick. No account, no server.',
      ),
    ];

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1280),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 20 : 40,
            compact ? 40 : 56,
            compact ? 20 : 40,
            8,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'HOW IT WORKS',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 2,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Three steps from an idea to a wrap on your touchscreen.',
                style: TextStyle(color: Colors.white54, fontSize: 14),
              ),
              const SizedBox(height: 22),
              if (compact)
                Column(
                  children: [
                    for (final step in steps)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _StepCard(
                          icon: step.icon,
                          title: step.title,
                          body: step.body,
                        ),
                      ),
                  ],
                )
              else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < steps.length; i++) ...[
                      if (i > 0) const SizedBox(width: 16),
                      Expanded(
                        child: _StepCard(
                          icon: steps[i].icon,
                          title: steps[i].title,
                          body: steps[i].body,
                        ),
                      ),
                    ],
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Vehicle picker
  // ---------------------------------------------------------------------

  Widget _buildModelSelection(BuildContext context, List<TeslaModel> vehicles) {
    final compact = MediaQuery.sizeOf(context).width < 700;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1280),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              key: _chooseKey,
              padding: EdgeInsets.fromLTRB(
                compact ? 20 : 40,
                compact ? 40 : 56,
                compact ? 20 : 40,
                6,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'CHOOSE YOUR TESLA',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 2,
                              ),
                            ),
                            SizedBox(height: 8),
                            Text(
                              'Pick your model to start a canvas with its official wrap template.',
                              style: TextStyle(
                                color: Colors.white54,
                                fontSize: 14,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!compact)
                        Row(
                          children: [
                            _CarouselArrow(
                              icon: Icons.arrow_back_ios_new_rounded,
                              tooltip: 'Previous models',
                              onPressed: _canScrollBack
                                  ? () => _scrollVehicles(-1)
                                  : null,
                            ),
                            const SizedBox(width: 8),
                            _CarouselArrow(
                              icon: Icons.arrow_forward_ios_rounded,
                              tooltip: 'More models',
                              onPressed: _canScrollForward
                                  ? () => _scrollVehicles(1)
                                  : null,
                            ),
                          ],
                        ),
                    ],
                  ),
                ],
              ),
            ),
            SizedBox(
              height: compact ? 430 : 480,
              child: ListView.builder(
                controller: _vehicleScroll,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                scrollDirection: Axis.horizontal,
                itemCount: vehicles.length,
                itemBuilder: (context, index) {
                  final vehicle = vehicles[index];
                  return _VehicleCard(
                    vehicle: vehicle,
                    compact: compact,
                    onTap: () => _openStudio(context, vehicle),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------
  // Ready-made wraps
  // ---------------------------------------------------------------------

  Widget _buildGallerySection(BuildContext context, List<TeslaModel> vehicles) {
    // One strong, different preset per vehicle so the home page shows the
    // variety the studio offers instead of the same camo twelve times.
    final presets = _featuredPresets(vehicles);
    final compact = MediaQuery.sizeOf(context).width < 700;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1280),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 20 : 40,
                compact ? 44 : 60,
                compact ? 20 : 40,
                6,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'READY-MADE WRAPS',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 2,
                          ),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Tap any design to open it on the car in 3D.',
                          style: TextStyle(color: Colors.white54, fontSize: 14),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => _openGallery(context),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(64, 44),
                    ),
                    child: const Text('SEE ALL'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                compact ? 20 : 40,
                14,
                compact ? 20 : 40,
                24,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // Four tiles across on a desktop, two on a phone. A fixed
                  // count squeezes the tiles into unreadable slivers on narrow
                  // screens.
                  final width = constraints.maxWidth;
                  final columns = width >= 1040 ? 4 : (width >= 520 ? 3 : 2);

                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 16,
                      childAspectRatio: 1.05,
                    ),
                    itemCount: presets.length,
                    itemBuilder: (context, index) => _buildGalleryTile(
                      context,
                      presets[index],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Picks a different hero design for every vehicle.
  static List<({TeslaModel vehicle, String path, String label})>
  _featuredPresets(List<TeslaModel> vehicles) {
    const preferred = [
      'Cosmic_Burst',
      'Sakura',
      'Acid_Drip',
      'Pixel_Art',
      'String_Lights',
      'Divide',
      'Valentine',
      'Vintage_Gradient',
      'Apocalypse',
      'Vintage_Stripes',
      'Leopard',
      'Doge',
      'Camo_Blue',
    ];

    final presets = <({TeslaModel vehicle, String path, String label})>[];
    for (var i = 0; i < vehicles.length; i++) {
      final vehicle = vehicles[i];
      if (vehicle.exampleWraps.isEmpty) continue;
      String? path;
      for (var offset = 0; offset < preferred.length; offset++) {
        final candidate =
            '${vehicle.folder}/example/${preferred[(i + offset) % preferred.length]}.png';
        if (vehicle.exampleWraps.contains(candidate)) {
          path = candidate;
          break;
        }
      }
      final chosen = path ?? vehicle.exampleWraps.first;
      presets.add((
        vehicle: vehicle,
        path: chosen,
        label: chosen
            .split('/')
            .last
            .replaceAll('.png', '')
            .replaceAll('_', ' '),
      ));
    }
    return presets;
  }

  Widget _buildGalleryTile(
    BuildContext context,
    ({TeslaModel vehicle, String path, String label}) preset,
  ) {
    return WrapTile(
      assetPath: preset.path,
      previewPath: previewAssetPath(preset.path),
      label: preset.label,
      vehicleName: preset.vehicle.name,
      onTap: () => _openPreset(context, preset.vehicle, preset.path),
    );
  }

  // ---------------------------------------------------------------------
  // Footer
  // ---------------------------------------------------------------------

  Widget _buildFooter(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 700;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1280),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 20 : 40,
            48,
            compact ? 20 : 40,
            64,
          ),
          child: Column(
            children: [
              const Divider(color: Colors.white12, height: 1),
              const SizedBox(height: 20),
              Wrap(
                spacing: 18,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                children: const [
                  Text(
                    'Tesla Wrap Studio — wraps for Tesla Paint Shop.',
                    style: TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                  Text(
                    'Templates from teslamotors/custom-wraps · Not affiliated '
                    'with Tesla, Inc.',
                    style: TextStyle(color: Colors.white38, fontSize: 12),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A single "how it works" card.
class _StepCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;

  const _StepCard({required this.icon, required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF121212),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white10),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: StudioColors.accent.withAlpha(26),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: const Color(0xFFFF6B7D), size: 21),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  body,
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A compact reassurance fact under the hero buttons.
class _HeroFact extends StatelessWidget {
  final String text;

  const _HeroFact({required this.text});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.check_circle, color: Color(0xFF4ADE80), size: 14),
        const SizedBox(width: 6),
        Text(
          text,
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
      ],
    );
  }
}

/// A vehicle card in the "choose your Tesla" carousel.
class _VehicleCard extends StatelessWidget {
  final TeslaModel vehicle;
  final bool compact;
  final VoidCallback onTap;

  const _VehicleCard({
    required this.vehicle,
    required this.compact,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: compact ? 270 : 330,
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF121212),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white10),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: const BoxDecoration(color: Color(0xFF1B1B1B)),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.asset(
                        vehicle.imagePath,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.medium,
                      ),
                      if (vehicle.glbPath != null)
                        const Positioned(
                          top: 12,
                          left: 12,
                          child: _Badge(text: '3D PREVIEW'),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      vehicle.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      vehicle.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 44,
                      width: double.infinity,
                      child: Semantics(
                        label: 'Design a wrap for ${vehicle.name}',
                        button: true,
                        container: true,
                        excludeSemantics: true,
                        child: ElevatedButton(
                          onPressed: onTap,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white10,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                          child: const Text(
                            'DESIGN THIS CAR',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.6,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Round previous/next control of the vehicle carousel.
class _CarouselArrow extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  const _CarouselArrow({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Semantics(
      label: tooltip,
      button: true,
      container: true,
      excludeSemantics: true,
      child: Tooltip(
        message: tooltip,
        child: Material(
          color: Colors.white.withAlpha(enabled ? 22 : 8),
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: SizedBox(
              width: 44,
              height: 44,
              child: Icon(
                icon,
                size: 16,
                color: Colors.white.withAlpha(enabled ? 220 : 70),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final String text;

  const _Badge({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withAlpha(170),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: Colors.white24),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white70,
          fontSize: 9,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
        ),
      ),
    );
  }
}
