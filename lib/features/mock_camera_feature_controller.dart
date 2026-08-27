import '../events/camera_event.dart';
import 'camera_feature_controller.dart';
import 'camera_feature_exit_policy.dart';
import 'camera_feature_type.dart';

/// Framework test double — no CameraService / Bridge / real commands.
class MockCameraFeatureController implements CameraFeatureController {
  MockCameraFeatureController({
    this.id = 'mock',
    this.type = CameraFeatureType.stateful,
    this.exitPolicy = CameraFeatureExitPolicy.waitForState,
    this.enterDelay = const Duration(milliseconds: 200),
    this.exitDelay = const Duration(milliseconds: 200),
    this.safeAfterExitDelay = const Duration(milliseconds: 150),
  });

  @override
  final String id;

  @override
  final CameraFeatureType type;

  @override
  final CameraFeatureExitPolicy exitPolicy;

  final Duration enterDelay;
  final Duration exitDelay;
  final Duration safeAfterExitDelay;

  bool _active = false;
  bool _exitRequested = false;
  bool _cameraSafe = true;

  bool get isActive => _active;

  int enterCount = 0;
  int exitCount = 0;

  @override
  Future<void> enter() async {
    enterCount += 1;
    _exitRequested = false;
    _cameraSafe = false;
    await Future<void>.delayed(enterDelay);
    _active = true;
    _cameraSafe = true;
  }

  @override
  Future<bool> canExit() async {
    if (!_exitRequested) {
      return true;
    }
    return _cameraSafe;
  }

  @override
  Future<void> exit() async {
    exitCount += 1;
    _exitRequested = true;
    _cameraSafe = false;
    await Future<void>.delayed(exitDelay);

    if (exitPolicy == CameraFeatureExitPolicy.notifyAndExit) {
      _active = false;
      _cameraSafe = true;
      return;
    }

    await Future<void>.delayed(safeAfterExitDelay);
    _active = false;
    _cameraSafe = true;
  }

  @override
  void onCameraEvent(CameraEvent event) {}

  void reset() {
    _active = false;
    _exitRequested = false;
    _cameraSafe = true;
    enterCount = 0;
    exitCount = 0;
  }
}
