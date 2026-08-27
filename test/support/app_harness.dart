import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wifi_camera_controller/app/app.dart';
import 'package:wifi_camera_controller/app/app_dependencies.dart';
import 'package:wifi_camera_controller/app/app_keys.dart';
import 'package:wifi_camera_controller/services/mock_camera_service.dart';

/// Boots [CameraControllerApp] with Mock control + mock media.
///
/// Independent of Camera Bridge / Media Bridge / media_kit native libs.
Future<void> bootMockTestApp(WidgetTester tester) async {
  TestWidgetsFlutterBinding.ensureInitialized();

  AppDependencies.useMockCamera();
  AppDependencies.useMockVideoStream();
  _wireMockCameraStateNotifies();

  await tester.binding.setSurfaceSize(const Size(1280, 900));
  addTearDown(() async {
    await tester.binding.setSurfaceSize(null);
  });

  await tester.pumpWidget(const CameraControllerApp());
  await pumpUntil(
    tester,
    find.byKey(AppKeys.homeRecordFeature),
    timeout: const Duration(seconds: 20),
  );

  // Settled live mode after boot (connect / Home enter path).
  AppDependencies.cameraModeManager.applyWireState('prerecording');

  addTearDown(() async {
    AppDependencies.statusManager.stopMonitoring();
    await tester.pump(const Duration(milliseconds: 500));
    AppDependencies.useMockCamera();
    AppDependencies.useMockVideoStream();
    await tester.pump(const Duration(milliseconds: 100));
  });
}

/// Mock TCP `state_change` → EventManager (same path as Bridge SSE).
void _wireMockCameraStateNotifies() {
  final service = AppDependencies.cameraService;
  if (service is! MockCameraService) return;
  service.onCameraNotify = (json) {
    AppDependencies.cameraEventManager.handleMessage(json);
  };
}

/// Wait helper that does not require animations to settle (mock player loops).
Future<void> pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 15),
  Duration step = const Duration(milliseconds: 50),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(step);
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
  throw TestFailure('Timed out waiting for $finder');
}

/// Wait until [finder] matches nothing (e.g. route fully popped).
Future<void> pumpUntilAbsent(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 15),
  Duration step = const Duration(milliseconds: 50),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(step);
    if (finder.evaluate().isEmpty) {
      return;
    }
  }
  throw TestFailure('Timed out waiting for absence of $finder');
}

Future<void> pumpFor(
  WidgetTester tester,
  Duration duration, {
  Duration step = const Duration(milliseconds: 50),
}) async {
  var remaining = duration;
  while (remaining > Duration.zero) {
    final slice = remaining < step ? remaining : step;
    await tester.pump(slice);
    remaining -= slice;
  }
}
