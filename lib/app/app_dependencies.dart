import '../repositories/camera_repository.dart';
import '../services/camera_service.dart';
import '../services/mock_camera_service.dart';

/// Lightweight dependency holder (no Provider / Riverpod / GetX).
///
/// UI should resolve [CameraRepository] from here.
/// Swap [CameraService] later for a real WiFi implementation.
class AppDependencies {
  AppDependencies._();

  static CameraRepository? _cameraRepository;

  static CameraRepository get camera {
    return _cameraRepository ??= CameraRepository(MockCameraService());
  }

  /// Test / bootstrap override.
  static void configure({
    CameraRepository? cameraRepository,
    CameraService? cameraService,
  }) {
    if (cameraRepository != null) {
      _cameraRepository = cameraRepository;
      return;
    }
    if (cameraService != null) {
      _cameraRepository = CameraRepository(cameraService);
      return;
    }
    _cameraRepository = null;
  }
}
