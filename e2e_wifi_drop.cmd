@echo off
setlocal
cd /d "%~dp0"

rem UI-linked Wi-Fi drop / reconnect stress (Chrome Phone Shell).
rem Usage:
rem   e2e_wifi_drop.cmd
rem   e2e_wifi_drop.cmd 20
rem
rem In THIS window: Ctrl+C to abort.
rem Flutter opens in another console (press q there to quit Flutter).

set "ITERS=%~1"
if "%ITERS%"=="" set "ITERS=20"

echo.
echo === e2e_wifi_drop (Chrome Phone Shell) ===
echo Iters: %ITERS%
echo This window = orchestrator (Ctrl+C to abort)
echo Other window = Flutter (q to quit)
echo Each round: Connect UI -^> netsh disconnect Wi-Fi (session live) -^> wait session lost -^> rejoin AP -^> Connect again
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\e2e_chrome\run_wifi_drop_reconnect.ps1" -Iters %ITERS%
set "ERR=%ERRORLEVEL%"
echo.
if not "%ERR%"=="0" (
  echo [FAILED] exit code %ERR%
  exit /b %ERR%
)
echo [OK] Done.
exit /b 0
