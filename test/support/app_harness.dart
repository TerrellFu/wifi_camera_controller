import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wifi_camera_controller/app/app.dart';
import 'package:wifi_camera_controller/app/app_dependencies.dart';
import 'package:wifi_camera_controller/app/app_keys.dart';

/// Boots [CameraControllerApp] with Mock control + mock media.
///
/// Independent of Camera Bridge / Media Bridge / media_kit native libs.
Future<void> bootMockTestApp(WidgetTester tester) async {
  TestWidgetsFlutterBinding.ensureInitialized();

  AppDependencies.useMockCamera();
  AppDependencies.useMockVideoStream();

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

  addTearDown(() async {
    AppDependencies.statusManager.stopMonitoring();
    await tester.pump(const Duration(milliseconds: 500));
    AppDependencies.useMockCamera();
    AppDependencies.useMockVideoStream();
    await tester.pump(const Duration(milliseconds: 100));
  });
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
