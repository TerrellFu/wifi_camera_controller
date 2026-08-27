# Integration / E2E tests

## Recommended for “same as manual” (real Chrome Phone Shell)

```text
e2e_record.cmd
e2e_record.cmd 10
```

See `tools/e2e_chrome/README.md`.

## VM mock example (no Chrome window)

```powershell
cd D:\workspace\wifi_camera_controller
flutter test test/e2e/record_enter_exit_timing_test.dart --dart-define=ITERS=10 -r expanded
```

Logic-only timing with Mock camera/media. Helpers: `test/support/app_harness.dart`.  
Keys: `lib/app/app_keys.dart`.

## Device `integration_test/` (optional)

Needs Windows Developer Mode (symlinks). Chrome web is not supported by
Flutter `integration_test` yet.

```bash
flutter test integration_test/record_enter_exit_timing_test.dart -d windows --dart-define=ITERS=10
```

## Adding more suites

1. Add keys in `lib/app/app_keys.dart`.
2. Reuse `test/support/app_harness.dart` for mock VM tests.
3. Add real Chrome flows under `tools/e2e_chrome/`.
