@echo off
REM Playback lifecycle UI E2E — from repo root.
REM   e2e_playback_lifecycle.cmd
REM   e2e_playback_lifecycle.cmd smoke
setlocal
cd /d "%~dp0"
if /I "%~1"=="smoke" (
  powershell -NoProfile -ExecutionPolicy Bypass -File "tools\e2e_chrome\run_playback_lifecycle.ps1" -Smoke
) else (
  powershell -NoProfile -ExecutionPolicy Bypass -File "tools\e2e_chrome\run_playback_lifecycle.ps1"
)
exit /b %ERRORLEVEL%
