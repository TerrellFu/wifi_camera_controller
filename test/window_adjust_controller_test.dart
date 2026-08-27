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

  test('enter sends Adjust:Enter', () async {
    final camera = MockCameraService();
    final controller = WindowAdjustController(cameraService: camera);

    await controller.enter();
    expect(camera.lastAdjustParam, 'Adjust:Enter');
    controller.dispose();
  });

  test('exit without adjust skips Adjust:Exit', () async {
    final camera = MockCameraService();
    final controller = WindowAdjustController(cameraService: camera);
    var exitCalls = 0;
    camera.onExitWindowAdjust = () {
      exitCalls++;
    };

    await controller.enter();
    await controller.exit();
    expect(exitCalls, 0);
    expect(camera.lastAdjustParam, 'Adjust:Enter');
    controller.dispose();
  });

  test('exit after adjust sends Adjust:Exit', () async {
    final camera = MockCameraService();
    final controller = WindowAdjustController(cameraService: camera);

    await controller.enter();
    controller.onDirectionDown(AdjustDirection.left);
    await controller.onDirectionUp();
    await controller.exit();
    expect(camera.lastAdjustParam, 'Adjust:Exit');
    controller.dispose();
  });

  test('re-enter after light exit skips second Adjust:Enter', () async {
    final camera = MockCameraService();
    final controller = WindowAdjustController(cameraService: camera);
    var enterCalls = 0;
    camera.onEnterWindowAdjust = () {
      enterCalls++;
    };

    await controller.enter();
    await controller.exit();
    expect(enterCalls, 1);

    await controller.enter();
    expect(enterCalls, 1);
    controller.dispose();
  });

  test('double exit after adjust sends Adjust:Exit only once', () async {
    final camera = MockCameraService();
    final controller = WindowAdjustController(cameraService: camera);
    var exitCalls = 0;
    camera.onExitWindowAdjust = () {
      exitCalls++;
    };

    await controller.enter();
    controller.onDirectionDown(AdjustDirection.left);
    await controller.onDirectionUp();
    await Future.wait([controller.exit(), controller.exit()]);
    expect(exitCalls, 1);
    expect(camera.lastAdjustParam, 'Adjust:Exit');
    controller.dispose();
  });

  test('direction wire params', () {
    expect(AdjustDirection.left.stepParam, 'Adjust:Left');
    expect(AdjustDirection.right.continuousParam, 'Adjust_Continuous:Right');
  });
}
