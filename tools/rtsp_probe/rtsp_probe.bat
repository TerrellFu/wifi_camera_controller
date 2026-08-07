@echo off
setlocal
REM RTSP Capability Probe (ffprobe wrapper). Independent of Flutter app.
REM Usage:
REM   rtsp_probe.bat
REM   rtsp_probe.bat rtsp://192.168.42.1/live

cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0rtsp_probe.ps1" %*
exit /b %ERRORLEVEL%
