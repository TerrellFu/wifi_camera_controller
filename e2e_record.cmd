@echo off
setlocal
cd /d "%~dp0"

rem One command: start Chrome Phone Shell + Record enter/exit timing.
rem Usage:
rem   e2e_record.cmd
rem   e2e_record.cmd 10
rem
rem In THIS window: Ctrl+C to abort.
rem Flutter opens in another console (press q there to quit Flutter).

set "ITERS=%~1"
if "%ITERS%"=="" set "ITERS=10"

echo.
echo === e2e_record (Chrome Phone Shell) ===
echo Iters: %ITERS%
echo This window = orchestrator (Ctrl+C to abort)
echo Other window = Flutter (q to quit)
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\e2e_chrome\run_record_timing.ps1" -Iters %ITERS%
set "ERR=%ERRORLEVEL%"
echo.
if not "%ERR%"=="0" (
  echo [FAILED] exit code %ERR%
  exit /b %ERR%
)
echo [OK] Done.
exit /b 0
