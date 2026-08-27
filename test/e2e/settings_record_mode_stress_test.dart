import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wifi_camera_controller/app/app_dependencies.dart';
import 'package:wifi_camera_controller/app/app_keys.dart';
import 'package:wifi_camera_controller/services/mock_camera_service.dart';
import 'package:wifi_camera_controller/state/camera_operating_mode.dart';

import '../support/app_harness.dart';

/// Home → Settings (immediate back) → Record (immediate) → Home, ×N.
///
/// Stresses mode / `camera_state` judgment while Settings exit still has
/// intermediate wire states. Mock camera flips `idle` → `prerecording` on exit.
///
/// ```powershell
/// flutter test test/e2e/settings_record_mode_stress_test.dart --dart-define=ITERS=20 -r expanded
/// ```
void main() {
  const iterations = int.fromEnvironment('ITERS', defaultValue: 20);

  testWidgets(
    'Home→Settings→Home→Record→Home mode stress x$iterations',
    (tester) async {
      // ignore: avoid_print
      print('[settings_record_stress] boot (ITERS=$iterations)…');
      await bootMockTestApp(tester);
      // ignore: avoid_print
      print('[settings_record_stress] running rounds…');

      final mock = AppDependencies.cameraService as MockCameraService;
      final modeFailures = <String>[];
      final roundMs = <int>[];

      for (var i = 1; i <= iterations; i++) {
        final sw = Stopwatch()..start();

        // --- Home → Settings → leave ASAP after list paints ---
        await tester.ensureVisible(find.byKey(AppKeys.homeSettingsFeature));
        await tester.tap(
          find.byKey(AppKeys.homeSettingsFeature),
          warnIfMissed: false,
        );
        await pumpUntil(
          tester,
          find.byKey(AppKeys.settingsBack),
          timeout: const Duration(seconds: 15),
        );
        // List visible ⇒ Menu_Enter ACK + 2049 done; leave immediately.
        await pumpUntil(
          tester,
          find.text('Target'),
          timeout: const Duration(seconds: 15),
        );

        await tester.tap(
          find.byKey(AppKeys.settingsBack),
          warnIfMissed: false,
        );
        // Home keys stay in the tree under Settings — wait until Settings is gone.
        await pumpUntilAbsent(
          tester,
          find.byKey(AppKeys.settingsPage),
          timeout: const Duration(seconds: 15),
        );
        // Menu_Exit + intermediate camera_state must settle before Record.
        await _waitPrerecording(tester, timeout: const Duration(seconds: 5));

        _assertPrerecordingReady(
          round: i,
          phase: 'after Settings→Home',
          mock: mock,
          failures: modeFailures,
        );

        // --- Home → Record immediately ---
        await tester.ensureVisible(find.byKey(AppKeys.homeRecordFeature));
        await tester.tap(
          find.byKey(AppKeys.homeRecordFeature),
          warnIfMissed: false,
        );
        await pumpUntil(
          tester,
          find.byKey(AppKeys.recordControls),
          timeout: const Duration(seconds: 20),
        );

        expect(
          find.textContaining('Camera not ready'),
          findsNothing,
          reason: 'round #$i: Record blocked by mode gate',
        );
        _assertPrerecordingReady(
          round: i,
          phase: 'on Record page',
          mock: mock,
          failures: modeFailures,
        );

        // --- Record → Home ---
        await tester.tap(find.byKey(AppKeys.recordBack), warnIfMissed: false);
        await pumpUntilAbsent(
          tester,
          find.byKey(AppKeys.recordPage),
          timeout: const Duration(seconds: 15),
        );
        await pumpUntil(
          tester,
          find.byKey(AppKeys.homeRecordFeature),
          timeout: const Duration(seconds: 5),
        );

        _assertPrerecordingReady(
          round: i,
          phase: 'after Record→Home',
          mock: mock,
          failures: modeFailures,
        );

        sw.stop();
        roundMs.add(sw.elapsedMilliseconds);
        // ignore: avoid_print
        print(
          '[settings_record_stress] #$i '
          '${roundMs.last}ms mode=${AppDependencies.cameraModeManager.mode.wireName} '
          'mock=${mock.mockCameraState}',
        );
      }

      final avg = roundMs.reduce((a, b) => a + b) / roundMs.length;
      // ignore: avoid_print
      print(
        '[settings_record_stress] summary rounds=$iterations '
        'avg=${avg.toStringAsFixed(0)}ms failures=${modeFailures.length} '
        'detail=$modeFailures',
      );

      expect(modeFailures, isEmpty, reason: modeFailures.join('\n'));
      expect(find.byType(SnackBar), findsNothing);

      AppDependencies.statusManager.stopMonitoring();
      await tester.pump(const Duration(milliseconds: 500));
      AppDependencies.useMockCamera();
      AppDependencies.useMockVideoStream();
      await tester.pump(const Duration(milliseconds: 100));
    },
  );
}

void _assertPrerecordingReady({
  required int round,
  required String phase,
  required MockCameraService mock,
  required List<String> failures,
}) {
  final mode = AppDependencies.cameraModeManager.mode;
  final wire = mock.mockCameraState;
  if (mode != CameraOperatingMode.prerecording || wire != 'prerecording') {
    failures.add(
      'round #$round $phase: mode=${mode.wireName} mock=$wire '
      '(want prerecording)',
    );
  }
}

Future<void> _waitPrerecording(
  WidgetTester tester, {
  Duration timeout = const Duration(seconds: 5),
  Duration step = const Duration(milliseconds: 50),
}) async {
  final end = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(end)) {
    await tester.pump(step);
    final mode = AppDependencies.cameraModeManager.mode;
    final mock = AppDependencies.cameraService;
    final wire = mock is MockCameraService ? mock.mockCameraState : null;
    if (mode == CameraOperatingMode.prerecording && wire == 'prerecording') {
      return;
    }
  }
  final mode = AppDependencies.cameraModeManager.mode.wireName;
  final mock = AppDependencies.cameraService;
  final wire = mock is MockCameraService ? mock.mockCameraState : '?';
  throw TestFailure(
    'Timed out waiting for prerecording (mode=$mode mock=$wire)',
  );
}
