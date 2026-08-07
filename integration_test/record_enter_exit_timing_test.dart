import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:wifi_camera_controller/app/app_dependencies.dart';
import 'package:wifi_camera_controller/app/app_keys.dart';

import '../test/support/app_harness.dart';

/// Device / desktop integration_test entry (same flow as test/e2e example).
///
/// Requires Windows Developer Mode (symlink) for `-d windows`, or Android.
/// Chrome web is not supported by Flutter integration_test yet.
///
/// Prefer the VM example while iterating:
/// `flutter test test/e2e/record_enter_exit_timing_test.dart`
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const iterations = int.fromEnvironment('ITERS', defaultValue: 5);

  testWidgets('Record enter/exit timing x$iterations (mock media)', (
    tester,
  ) async {
    await bootMockTestApp(tester);

    final enterMs = <int>[];
    final exitMs = <int>[];

    for (var i = 1; i <= iterations; i++) {
      final enterSw = Stopwatch()..start();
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
      enterSw.stop();
      enterMs.add(enterSw.elapsedMilliseconds);

      final exitSw = Stopwatch()..start();
      await tester.tap(find.byKey(AppKeys.recordBack), warnIfMissed: false);
      await pumpUntil(
        tester,
        find.byKey(AppKeys.homeRecordFeature),
        timeout: const Duration(seconds: 20),
      );
      exitSw.stop();
      exitMs.add(exitSw.elapsedMilliseconds);

      debugPrint(
        '[record_timing] #$i '
        'enter=${enterMs.last}ms exit=${exitMs.last}ms',
      );
    }

    final enterAvg = enterMs.reduce((a, b) => a + b) / enterMs.length;
    final exitAvg = exitMs.reduce((a, b) => a + b) / exitMs.length;
    debugPrint(
      '[record_timing] summary rounds=$iterations '
      'enter_avg=${enterAvg.toStringAsFixed(0)}ms '
      'exit_avg=${exitAvg.toStringAsFixed(0)}ms '
      'enter=$enterMs exit=$exitMs',
    );

    expect(enterMs, hasLength(iterations));
    expect(exitMs, hasLength(iterations));

    AppDependencies.statusManager.stopMonitoring();
    await tester.pump(const Duration(milliseconds: 500));
    AppDependencies.useMockCamera();
    AppDependencies.useMockVideoStream();
    await tester.pump(const Duration(milliseconds: 100));
  });
}
