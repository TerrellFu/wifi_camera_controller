@echo off
REM Convenience: same as flutter_dev.bat -d web-server --web-hostname localhost --web-port 7357
call "%~dp0flutter_dev.bat" -d web-server --web-hostname localhost --web-port 7357 %*
