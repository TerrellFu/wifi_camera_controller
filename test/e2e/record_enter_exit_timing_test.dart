import 'package:flutter_test/flutter_test.dart';
import 'package:wifi_camera_controller/app/app_dependencies.dart';
import 'package:wifi_camera_controller/app/app_keys.dart';

import '../support/app_harness.dart';

/// Example E2E-style suite: Home → Record → Back, timed for N rounds.
///
/// From repo root in PowerShell:
/// ```powershell
/// cd D:\workspace\wifi_camera_controller
/// flutter test test/e2e/record_enter_exit_timing_test.dart --dart-define=ITERS=10 -r expanded
/// ```
///
/// Uses Mock camera + Mock media. Device `integration_test/` can reuse the
/// same Keys + flow once Developer Mode / device targets are available.
void main() {
  const iterations = int.fromEnvironment('ITERS', defaultValue: 5);

  testWidgets('Record enter/exit timing x$iterations (mock media)', (
    tester,
  ) async {
    // ignore: avoid_print
    print('[record_timing] starting boot (ITERS=$iterations)…');
    await bootMockTestApp(tester);
    // ignore: avoid_print
    print('[record_timing] boot done, running rounds…');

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

      // ignore: avoid_print
      print(
        '[record_timing] #$i '
        'enter=${enterMs.last}ms exit=${exitMs.last}ms',
      );
    }

    final enterAvg = enterMs.reduce((a, b) => a + b) / enterMs.length;
    final exitAvg = exitMs.reduce((a, b) => a + b) / exitMs.length;
    // ignore: avoid_print
    print(
      '[record_timing] summary rounds=$iterations '
      'enter_avg=${enterAvg.toStringAsFixed(0)}ms '
      'exit_avg=${exitAvg.toStringAsFixed(0)}ms '
      'enter=$enterMs exit=$exitMs',
    );

    expect(enterMs, hasLength(iterations));
    expect(exitMs, hasLength(iterations));
    for (final ms in enterMs) {
      expect(ms, lessThan(20000));
    }
    for (final ms in exitMs) {
      expect(ms, lessThan(20000));
    }

    // Drop status polling + flush mock Future.delayed timers.
    AppDependencies.statusManager.stopMonitoring();
    await tester.pump(const Duration(milliseconds: 500));
    AppDependencies.useMockCamera();
    AppDependencies.useMockVideoStream();
    await tester.pump(const Duration(milliseconds: 100));
  });
}
