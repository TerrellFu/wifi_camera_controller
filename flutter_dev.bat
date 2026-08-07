@echo off
setlocal
cd /d "%~dp0"

rem Avoid corporate proxy breaking localhost / offline Camera AP runs.
set "NO_PROXY=localhost,127.0.0.1,::1"
set "no_proxy=localhost,127.0.0.1,::1"
set "HTTP_PROXY="
set "HTTPS_PROXY="
set "http_proxy="
set "https_proxy="
set "ALL_PROXY="
set "all_proxy="

rem Always use flutter.bat (not the extensionless shell script on PATH).
set "FLUTTER=C:\dev\flutter\bin\flutter.bat"
if not exist "%FLUTTER%" if defined FLUTTER_ROOT set "FLUTTER=%FLUTTER_ROOT%\bin\flutter.bat"
if not exist "%FLUTTER%" (
  where flutter.bat >nul 2>&1
  if errorlevel 1 (
    echo [ERROR] flutter.bat not found. Install Flutter or set FLUTTER_ROOT.
    exit /b 1
  )
  for /f "delims=" %%i in ('where flutter.bat') do (
    set "FLUTTER=%%i"
    goto :flutter_found
  )
)
:flutter_found

echo Ensuring Camera Bridge...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\camera_bridge\ensure_running.ps1"
if errorlevel 1 (
  echo [ERROR] Camera Bridge failed to start.
  exit /b 1
)

echo Ensuring Media Bridge...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\media_bridge\ensure_running.ps1"
if errorlevel 1 (
  echo [ERROR] Media Bridge failed to start.
  exit /b 1
)

rem Default target: Chrome Web Phone Shell when no args.
set "ARGS=%*"
if "%~1"=="" set "ARGS=-d chrome"

rem Camera AP has no Internet:
rem   --no-web-resources-cdn  use local CanvasKit
rem   --no-pub                skip pub get (needs network)
set "EXTRA_FLAGS=--no-web-resources-cdn --no-pub"

echo.
echo Running: "%FLUTTER%" run %ARGS% %EXTRA_FLAGS%
echo.
call "%FLUTTER%" run %ARGS% %EXTRA_FLAGS%
exit /b %ERRORLEVEL%
