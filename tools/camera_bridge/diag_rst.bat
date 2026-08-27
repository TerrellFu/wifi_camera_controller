@echo off
REM Targeted diagnostics for accept-then-RST (no Flutter).
REM PC must already be on the camera Wi‑Fi.
cd /d "%~dp0"
echo.
echo === 1) E2E-like flap (session -^> disconnect -^> offline 10s -^> rejoin -^> TCP) ===
echo     dart run bin/diag_e2e_flap_session.dart --rounds=15
echo.
echo === 2) After first RST: measure recovery while Wi‑Fi held ===
echo     dart run bin/diag_measure_recovery.dart
echo.
echo === 3) After first RST: idle 60s (no TCP), then one probe ===
echo     dart run bin/diag_idle_then_probe.dart --idle-ms=60000
echo.
if "%1"=="" (
  dart run bin/diag_e2e_flap_session.dart --rounds=15
) else (
  dart run bin/%1 %2 %3 %4 %5 %6 %7 %8 %9
)
