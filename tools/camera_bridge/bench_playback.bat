@echo off
setlocal
cd /d "%~dp0"

rem Playback timing bench via Camera Bridge HTTP.
rem Prerequisites: PC on Camera AP, Bridge running on :8080.

set COUNT=%~1
if "%COUNT%"=="" set COUNT=12

echo Ensuring Camera Bridge...
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0ensure_running.ps1"
if errorlevel 1 exit /b 1

echo.
echo POST /connect
powershell -NoProfile -Command "try { Invoke-RestMethod -Method Post -Uri http://127.0.0.1:8080/connect -ContentType 'application/json' -Body '{}' | ConvertTo-Json -Compress } catch { $_.ErrorDetails.Message; exit 1 }"
if errorlevel 1 exit /b 1

echo POST /playback/enter
powershell -NoProfile -Command "try { Invoke-RestMethod -Method Post -Uri http://127.0.0.1:8080/playback/enter -ContentType 'application/json' -Body '{}' | ConvertTo-Json -Compress } catch { $_.ErrorDetails.Message; exit 1 }"
if errorlevel 1 exit /b 1

echo GET /playback/bench?count=%COUNT%
powershell -NoProfile -Command ^
  "$r = Invoke-RestMethod -Uri 'http://127.0.0.1:8080/playback/bench?count=%COUNT%' -TimeoutSec 300; " ^
  "$r | ConvertTo-Json -Depth 6; " ^
  "Write-Host ''; Write-Host '=== summary (ms) ==='; " ^
  "Write-Host ('info  avg={0:N1} p50={1:N1} p95={2:N1}' -f $r.summary.info_ms.avg,$r.summary.info_ms.p50,$r.summary.info_ms.p95); " ^
  "Write-Host ('thumb avg={0:N1} p50={1:N1} p95={2:N1}' -f $r.summary.thumb_ms.avg,$r.summary.thumb_ms.p50,$r.summary.thumb_ms.p95); " ^
  "Write-Host ('b64   avg={0:N1} p50={1:N1} p95={2:N1}' -f $r.summary.b64_ms.avg,$r.summary.b64_ms.p50,$r.summary.b64_ms.p95); " ^
  "Write-Host ('sum   avg={0:N1} p50={1:N1} p95={2:N1}' -f $r.summary.sum_ms.avg,$r.summary.sum_ms.p50,$r.summary.sum_ms.p95); " ^
  "Write-Host ('wall_ms=' + $r.wall_ms); " ^
  "$out = Join-Path '%~dp0' 'bench_out'; New-Item -ItemType Directory -Force -Path $out | Out-Null; " ^
  "$r | ConvertTo-Json -Depth 8 | Set-Content -Encoding utf8 (Join-Path $out 'bridge_bench.json'); " ^
  "Write-Host ('Wrote ' + (Join-Path $out 'bridge_bench.json')); " ^
  "Write-Host 'JPEG decode (Flutter): from repo root run'; " ^
  "Write-Host '  flutter test test/bench_jpeg_decode_test.dart'; " ^
  "Write-Host '(needs tools/camera_bridge/bench_out/*.jpg from: dart run bin/bench_playback.dart)'"

exit /b 0
