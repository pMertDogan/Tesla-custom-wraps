import 'package:flutter_test/flutter_test.dart';
import 'package:tesla_custom_wraps/services/vehicle_service.dart';
import 'package:tesla_custom_wraps/services/vehicle_viewer.dart';

void main() {
  final vehicle = VehicleService.getVehicles().first;

  test('a failed 3D load says so instead of loading forever', () {
    expect(
      vehicleViewerMessage(vehicle: vehicle, loadFailed: true),
      'The 3D model could not be loaded. Check your connection and try again.',
    );
  });

  test('a pending 3D load still reports progress', () {
    expect(
      vehicleViewerMessage(vehicle: vehicle, loadFailed: false),
      'Loading the 3D model...',
    );
  });
}
