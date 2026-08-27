@echo off
setlocal
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0start_media_bridge.ps1" %*
exit /b %ERRORLEVEL%
