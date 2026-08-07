import 'package:flutter_test/flutter_test.dart';

import 'package:wifi_camera_controller/features/window/window_adjust_controller.dart';
import 'package:wifi_camera_controller/models/adjust_direction.dart';
import 'package:wifi_camera_controller/services/mock_camera_service.dart';

void main() {
  test('short press sends Adjust:Left', () async {
    final camera = MockCameraService();
    final controller = WindowAdjustController(
      cameraService: camera,
      holdThreshold: const Duration(milliseconds: 300),
    );

    controller.onDirectionDown(AdjustDirection.left);
    await controller.onDirectionUp();

    expect(camera.lastAdjustParam, 'Adjust:Left');
    expect(camera.continuousAdjustActive, isFalse);
    controller.dispose();
  });

  test('hold sends Continuous then Stop on release', () async {
    final camera = MockCameraService();
    final controller = WindowAdjustController(
      cameraService: camera,
      holdThreshold: const Duration(milliseconds: 50),
    );

    controller.onDirectionDown(AdjustDirection.up);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(camera.lastAdjustParam, 'Adjust_Continuous:Up');
    expect(camera.continuousAdjustActive, isTrue);

    await controller.onDirectionUp();
    expect(camera.lastAdjustParam, 'Adjust_Continuous:Stop');
    expect(camera.continuousAdjustActive, isFalse);
    controller.dispose();
  });

  test('exit sends Exit_Adjust:', () async {
    final camera = MockCameraService();
    final controller = WindowAdjustController(cameraService: camera);

    await controller.enter();
    await controller.exit();
    expect(camera.lastAdjustParam, 'Exit_Adjust:');
    controller.dispose();
  });

  test('double exit sends Exit_Adjust: only once', () async {
    final camera = MockCameraService();
    final controller = WindowAdjustController(cameraService: camera);
    var exitCalls = 0;
    camera.onExitWindowAdjust = () {
      exitCalls++;
    };

    await controller.enter();
    await Future.wait([controller.exit(), controller.exit()]);
    expect(exitCalls, 1);
    expect(camera.lastAdjustParam, 'Exit_Adjust:');
    controller.dispose();
  });

  test('direction wire params', () {
    expect(AdjustDirection.left.stepParam, 'Adjust:Left');
    expect(AdjustDirection.right.continuousParam, 'Adjust_Continuous:Right');
  });
}
