@echo off
REM Prefer 64-bit PowerShell so System32\PktMon.exe is visible (not redirected to SysWOW64).
cd /d "%~dp0"

set "PS64=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe" (
  set "PS64=%SystemRoot%\Sysnative\WindowsPowerShell\v1.0\powershell.exe"
)

net session >nul 2>&1
if %errorlevel% neq 0 (
  echo Requesting Administrator...
  "%PS64%" -NoProfile -Command "Start-Process -FilePath '%PS64%' -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File \"%~dp0diag_capture_rst.ps1\"' -Verb RunAs"
  exit /b
)

"%PS64%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0diag_capture_rst.ps1"
echo.
echo If you see DONE in the log above, capture finished.
echo Outputs: tools\camera_bridge\diag_capture\
pause
