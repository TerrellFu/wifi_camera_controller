@echo off
setlocal
cd /d "%~dp0..\.."

rem Serves the Phone Shell app without opening Chrome.
rem Chrome is launched by record_timing.mjs (visible) for E2E.

set "NO_PROXY=localhost,127.0.0.1,::1"
set "no_proxy=localhost,127.0.0.1,::1"
set "HTTP_PROXY="
set "HTTPS_PROXY="
set "http_proxy="
set "https_proxy="

set "WEB_PORT=7357"
if not "%~1"=="" set "WEB_PORT=%~1"

set "FLUTTER=C:\dev\flutter\bin\flutter.bat"
if not exist "%FLUTTER%" if defined FLUTTER_ROOT set "FLUTTER=%FLUTTER_ROOT%\bin\flutter.bat"
if not exist "%FLUTTER%" (
  where flutter.bat >nul 2>&1
  if errorlevel 1 (
    echo [ERROR] flutter.bat not found.
    exit /b 1
  )
  for /f "delims=" %%i in ('where flutter.bat') do (
    set "FLUTTER=%%i"
    goto :found
  )
)
:found

echo === Flutter web-server (E2E) ===
echo App : http://localhost:%WEB_PORT%/
echo Keep this window open. Press q to quit Flutter.
echo.

call "%FLUTTER%" run -d web-server --web-hostname=localhost --web-port=%WEB_PORT% --no-web-resources-cdn --no-pub

echo.
echo Flutter exited. You can close this window.
exit /b %ERRORLEVEL%
