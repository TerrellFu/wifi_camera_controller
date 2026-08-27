@echo off
setlocal
title Camera Bridge LOG - keep this window open
color 0A
cd /d "%~dp0"

set "NO_PROXY=localhost,127.0.0.1,::1"
set "no_proxy=localhost,127.0.0.1,::1"

set "DART=C:\dev\flutter\bin\cache\dart-sdk\bin\dart.exe"
if not exist "%DART%" if defined FLUTTER_ROOT set "DART=%FLUTTER_ROOT%\bin\cache\dart-sdk\bin\dart.exe"
if not exist "%DART%" set "DART=dart"

cls
echo.
echo ============================================================
echo   Camera Bridge LOG WINDOW
echo   Keep open while testing Connect in the browser.
echo ============================================================
echo.
echo Working dir: %CD%
echo Dart:        %DART%
echo.

"%DART%" pub get
if errorlevel 1 (
  echo [ERROR] dart pub get failed. Check Dart/Flutter path.
  goto :end
)

echo.
echo Starting Bridge on http://localhost:8080 ...
echo.
"%DART%" run bin/main.dart
echo.
echo Bridge exited. Exit code: %ERRORLEVEL%

:end
echo.
echo Press any key to close.
pause >nul
endlocal
