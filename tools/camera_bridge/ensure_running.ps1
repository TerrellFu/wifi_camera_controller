# Ensures Camera Bridge is listening on port 8080 with current routes.
# Restarts if /adjust is missing (stale Bridge after code updates).
#
# -ForceRestart: kill whatever is on :8080 and open a visible LOG window
#   (use for E2E so TCP logs are always on screen).

[CmdletBinding()]
param(
    [switch]$ForceRestart
)

$ErrorActionPreference = 'Stop'
$env:NO_PROXY = 'localhost,127.0.0.1,::1'
$env:no_proxy = 'localhost,127.0.0.1,::1'
$env:HTTP_PROXY = $null
$env:HTTPS_PROXY = $null
$env:http_proxy = $null
$env:https_proxy = $null

$bridgeDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$port = 8080
$dart = 'C:\dev\flutter\bin\cache\dart-sdk\bin\dart.exe'
if (-not (Test-Path $dart)) {
  if ($env:FLUTTER_ROOT) {
    $dart = Join-Path $env:FLUTTER_ROOT 'bin\cache\dart-sdk\bin\dart.exe'
  }
}

function Test-BridgeSession {
  foreach ($hostName in @('127.0.0.1', 'localhost')) {
    try {
      $resp = Invoke-WebRequest -Uri "http://${hostName}:$port/session" -UseBasicParsing -TimeoutSec 2
      if ($resp.StatusCode -eq 200) { return $true }
    } catch {
      # try next
    }
  }
  return $false
}

function Test-BridgeHasAdjust {
  foreach ($hostName in @('127.0.0.1', 'localhost')) {
    try {
      # Empty body → 400 Missing param if route exists; never sends TCP to camera.
      $resp = Invoke-WebRequest `
        -Uri "http://${hostName}:$port/adjust" `
        -Method POST `
        -ContentType 'application/json' `
        -Body '{}' `
        -UseBasicParsing `
        -TimeoutSec 3
      return $true
    } catch {
      $status = $null
      try { $status = $_.Exception.Response.StatusCode.value__ } catch {}
      $msg = "$($_.ErrorDetails.Message)$($_.Exception.Message)"
      if ($status -eq 404 -or $msg -match 'Route not found|404') {
        return $false
      }
      # 400/500 means route exists (not connected / missing param / etc.).
      if ($status -eq 400 -or $status -eq 500) { return $true }
      if ($msg -match 'Not connected|Missing param|success') { return $true }
    }
  }
  return $false
}

function Stop-BridgeOnPort {
  $conns = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
  foreach ($c in $conns) {
    $procId = $c.OwningProcess
    if ($procId -and $procId -ne 0) {
      Write-Host "Stopping stale Camera Bridge (pid $procId)..."
      Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue
    }
  }
  Start-Sleep -Milliseconds 500
}

function Test-BridgeHasDeviceStatus {
  foreach ($hostName in @('127.0.0.1', 'localhost')) {
    try {
      $resp = Invoke-WebRequest `
        -Uri "http://${hostName}:$port/device-status" `
        -UseBasicParsing `
        -TimeoutSec 3
      return $true
    } catch {
      $status = $null
      try { $status = $_.Exception.Response.StatusCode.value__ } catch {}
      $msg = "$($_.ErrorDetails.Message)$($_.Exception.Message)"
      if ($status -eq 404 -or $msg -match 'Route not found|404') {
        return $false
      }
      # 400/500 → route exists
      if ($status -eq 400 -or $status -eq 500) { return $true }
      if ($msg -match 'Not connected|success') { return $true }
    }
  }
  return $false
}

function Test-BridgeHasPlayback {
  foreach ($hostName in @('127.0.0.1', 'localhost')) {
    try {
      # Lightweight — do not POST /playback/exit (may wait on camera idle).
      $resp = Invoke-WebRequest `
        -Uri "http://${hostName}:$port/camera/state" `
        -UseBasicParsing `
        -TimeoutSec 3
      if ($resp.StatusCode -eq 200) { return $true }
    } catch {
      $status = $null
      try { $status = $_.Exception.Response.StatusCode.value__ } catch {}
      $msg = "$($_.ErrorDetails.Message)$($_.Exception.Message)"
      if ($status -eq 404 -or $msg -match 'Route not found|404') {
        return $false
      }
      if ($status -eq 400 -or $status -eq 500) { return $true }
      if ($msg -match 'success|state|connected') { return $true }
    }
  }
  return $false
}

function Test-BridgeHasSettings {
  foreach ($hostName in @('127.0.0.1', 'localhost')) {
    try {
      # GET /settings returns 400 when not connected — proves route exists.
      $resp = Invoke-WebRequest `
        -Uri "http://${hostName}:$port/settings" `
        -UseBasicParsing `
        -TimeoutSec 3
      return $true
    } catch {
      $status = $null
      try { $status = $_.Exception.Response.StatusCode.value__ } catch {}
      $msg = "$($_.ErrorDetails.Message)$($_.Exception.Message)"
      if ($status -eq 404 -or $msg -match 'Route not found|404') {
        return $false
      }
      if ($status -eq 400 -or $status -eq 500) { return $true }
      if ($msg -match 'Not connected|success|settings') { return $true }
    }
  }
  return $false
}

function Test-BridgeHasDebugNotify {
  foreach ($hostName in @('127.0.0.1', 'localhost')) {
    try {
      $resp = Invoke-WebRequest `
        -Uri "http://${hostName}:$port/debug/notify" `
        -Method POST `
        -ContentType 'application/json' `
        -Body '{"msg_id":7,"type":"debug_ping","param":"ok"}' `
        -UseBasicParsing `
        -TimeoutSec 3
      return $true
    } catch {
      $status = $null
      try { $status = $_.Exception.Response.StatusCode.value__ } catch {}
      $msg = "$($_.ErrorDetails.Message)$($_.Exception.Message)"
      if ($status -eq 404 -or $msg -match 'Route not found|404') {
        return $false
      }
      if ($status -eq 400 -or $status -eq 500) { return $true }
      if ($msg -match 'success|injected') { return $true }
    }
  }
  return $false
}

function Test-BridgeCurrent {
  return (Test-BridgeHasAdjust) -and (Test-BridgeHasDeviceStatus) -and (Test-BridgeHasPlayback) -and (Test-BridgeHasSettings) -and (Test-BridgeHasDebugNotify)
}

$up = Test-BridgeSession
if ($ForceRestart) {
  Write-Host "ForceRestart: stopping Bridge on :$port for a visible LOG window..."
  Stop-BridgeOnPort
  $up = $false
}
if ($up) {
  if (Test-BridgeCurrent) {
    Write-Host "Camera Bridge already running on port $port"
    exit 0
  }
  Write-Host "Camera Bridge on :$port is stale (missing /adjust or /device-status) — restarting..."
  Stop-BridgeOnPort
}

Write-Host "Starting Camera Bridge (visible LOG window)..."
if (-not (Test-Path $dart)) {
  Write-Host "[ERROR] Dart not found: $dart"
  exit 1
}

# Thumbnails: App pulls JPEG from camera:8787 (outbound). No inbound firewall needed.
# Prefer start_bridge.bat so the window matches the manual "Camera Bridge LOG" UX.
$startBat = Join-Path $bridgeDir 'start_bridge.bat'
if (Test-Path $startBat) {
  Start-Process -FilePath $startBat -WorkingDirectory $bridgeDir
} else {
  Start-Process -FilePath 'cmd.exe' -WorkingDirectory $bridgeDir -ArgumentList @(
    '/k',
    "title Camera Bridge LOG - keep this window open & color 0A & set NO_PROXY=localhost,127.0.0.1,::1 & set no_proxy=localhost,127.0.0.1,::1 & `"$dart`" run bin/main.dart & echo. & echo Bridge exited. & pause"
  )
}

$deadline = (Get-Date).AddSeconds(45)
while ((Get-Date) -lt $deadline) {
  Start-Sleep -Milliseconds 400
  if ((Test-BridgeSession) -and (Test-BridgeCurrent)) {
    Write-Host "Camera Bridge Started (http://127.0.0.1:$port)"
    exit 0
  }
}

Write-Host "[ERROR] Bridge did not become ready within 45s. Check the Bridge LOG window."
exit 1
