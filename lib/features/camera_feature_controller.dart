import '../events/camera_event.dart';
import 'camera_feature_exit_policy.dart';
import 'camera_feature_type.dart';

/// Contract for a Camera Feature (Record, Window Adjust, …).
///
/// Pages must not drive Feature/Camera/exit logic themselves — they call
/// [CameraFeatureManager.enterFeature] / [CameraFeatureManager.requestExit].
abstract class CameraFeatureController {
  /// Stable id for logging / UI (e.g. `mock`, `record`).
  String get id;

  CameraFeatureType get type;

  CameraFeatureExitPolicy get exitPolicy;

  /// Enter the feature (may start live preview, arm record, etc.).
  Future<void> enter();

  /// Whether it is safe to leave (used with [CameraFeatureExitPolicy.waitForState]).
  Future<bool> canExit();

  /// Leave the feature (stop record, apply adjust, tear down UI session).
  Future<void> exit();

  /// Async camera notifications while this feature is active.
  void onCameraEvent(CameraEvent event);
}
