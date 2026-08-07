@echo off
:: Elevate once to allow Camera-X1 → PC :8787 thumbnail pushes.
powershell -NoProfile -ExecutionPolicy Bypass -Command ^
  "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File \"%~dp0allow_thumb_port.ps1\"' -Wait"
echo.
echo If UAC was approved, thumbnail port 8787 is open.
pause
