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

rem Phone Shell window: slightly larger than phone frame (override with env).
if not defined SHELL_WINDOW_W set "SHELL_WINDOW_W=480"
if not defined SHELL_WINDOW_H set "SHELL_WINDOW_H=980"

rem Camera AP has no Internet.
set "EXTRA_FLAGS=--no-web-resources-cdn --no-pub"

rem Detect Chrome target.
set "USE_CHROME="
echo.%ARGS% | findstr /I /C:"-d chrome" /C:"--device chrome" /C:"-dchrome" >nul
if not errorlevel 1 set "USE_CHROME=1"

if defined USE_CHROME (
  rem Clear a stale wrapper from earlier attempts.
  set "CHROME_EXECUTABLE="
  rem Do NOT pass --window-size via --web-browser-flag: Flutter splits on commas
  rem and Chrome opens bare "980" as http://0.0.3.212/.
  rem Do NOT replace CHROME_EXECUTABLE with a wrapper: Flutter then fails reading
  rem profile tmp files under flutter_tools_chrome_device.
  rem Instead: normal Chrome launch + background resize of the Phone Shell window.
  set "EXTRA_FLAGS=%EXTRA_FLAGS% --web-hostname=localhost"
  start "PhoneShellResize" /min powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0tools\resize_phone_shell_chrome.ps1" -Width %SHELL_WINDOW_W% -Height %SHELL_WINDOW_H%
)

echo.
echo Running: "%FLUTTER%" run %ARGS% %EXTRA_FLAGS%
if defined USE_CHROME (
  echo Phone Shell window target: %SHELL_WINDOW_W%x%SHELL_WINDOW_H% ^(post-launch resize^)
)
echo.
call "%FLUTTER%" run %ARGS% %EXTRA_FLAGS%
exit /b %ERRORLEVEL%
