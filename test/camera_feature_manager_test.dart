import 'package:flutter_test/flutter_test.dart';

import 'package:wifi_camera_controller/features/camera_feature_state.dart';
import 'package:wifi_camera_controller/features/mock_camera_feature_controller.dart';
import 'package:wifi_camera_controller/state/camera_feature_manager.dart';

void main() {
  test('Mock feature enter idle→entering→active and exit active→exiting→idle',
      () async {
    final manager = CameraFeatureManager();
    final feature = MockCameraFeatureController(
      enterDelay: const Duration(milliseconds: 20),
      exitDelay: const Duration(milliseconds: 20),
      safeAfterExitDelay: const Duration(milliseconds: 20),
    );

    final seen = <CameraFeatureState>[];
    manager.addListener(() => seen.add(manager.state));

    expect(manager.state, CameraFeatureState.idle);

    final enterFuture = manager.enterFeature(feature);
    expect(manager.state, CameraFeatureState.entering);
    await enterFuture;
    expect(manager.state, CameraFeatureState.active);
    expect(feature.isActive, isTrue);

    final exitFuture = manager.requestExit();
    expect(manager.state, CameraFeatureState.exiting);
    await exitFuture;
    expect(manager.state, CameraFeatureState.idle);
    expect(manager.currentFeature, isNull);
    expect(feature.isActive, isFalse);

    expect(seen, contains(CameraFeatureState.entering));
    expect(seen, contains(CameraFeatureState.active));
    expect(seen, contains(CameraFeatureState.exiting));
    expect(seen.last, CameraFeatureState.idle);
  });
}
