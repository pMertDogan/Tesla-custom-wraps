import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_custom_wraps/services/asset_paths.dart';
import 'package:tesla_custom_wraps/services/theme_catalog.dart';
import 'package:tesla_custom_wraps/services/vehicle_service.dart';

void main() {
  group('3D previews for ready-made wraps', () {
    test('every theme and example has a rendered 3D preview', () {
      var checked = 0;
      for (final vehicle in VehicleService.getVehicles()) {
        for (final theme in ThemeCatalog.themes) {
          final path = previewAssetPath(ThemeCatalog.assetPath(vehicle, theme));
          final file = File(path);
          expect(file.existsSync(), isTrue, reason: 'missing $path');
          expect(file.lengthSync(), greaterThan(1000), reason: 'empty $path');
          checked++;
        }
        for (final example in vehicle.exampleWraps) {
          final path = previewAssetPath(example);
          final file = File(path);
          expect(file.existsSync(), isTrue, reason: 'missing $path');
          expect(file.lengthSync(), greaterThan(1000), reason: 'empty $path');
          checked++;
        }
      }
      expect(checked, 2945);
    });

    test('previewAssetPath swaps .png for -3d.webp only', () {
      expect(
        previewAssetPath('cybertruck/theme/acmilan.png'),
        'cybertruck/theme/acmilan-3d.webp',
      );
      expect(
        previewAssetPath('https://example.com/share.png'),
        'https://example.com/share-3d.webp',
      );
      expect(previewAssetPath('no-extension'), 'no-extension');
    });
  });
}
