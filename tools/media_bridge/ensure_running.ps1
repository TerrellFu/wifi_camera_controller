# Ensures Web Media Bridge status API is up on port 8090 with RTSP control routes.
# Restarts if POST /rtsp/stop is missing (stale status_server after updates).

$ErrorActionPreference = 'Stop'
$env:NO_PROXY = 'localhost,127.0.0.1,::1'
$env:no_proxy = 'localhost,127.0.0.1,::1'
$env:HTTP_PROXY = $null
$env:HTTPS_PROXY = $null
$env:http_proxy = $null
$env:https_proxy = $null

$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$statusPort = 8090
$webrtcPort = 8889
$apiPort = 9997
$startScript = Join-Path $Root 'start_media_bridge.ps1'

function Test-MediaBridgeUp {
    foreach ($hostName in @('127.0.0.1', 'localhost')) {
        try {
            $resp = Invoke-WebRequest -Uri "http://${hostName}:$statusPort/status" -UseBasicParsing -TimeoutSec 2
            if ($resp.StatusCode -ne 200) { continue }
            $json = $resp.Content | ConvertFrom-Json
            if ($json.available -eq $true -or "$($json.status)" -eq 'running') {
                return $true
            }
        }
        catch {
            # try next
        }
    }
    return $false
}

function Test-MediaBridgeHasRtspStop {
    foreach ($hostName in @('127.0.0.1', 'localhost')) {
        try {
            $resp = Invoke-WebRequest `
                -Uri "http://${hostName}:$statusPort/rtsp/stop" `
                -Method POST `
                -UseBasicParsing `
                -TimeoutSec 5
            return $true
        }
        catch {
            $status = $null
            try { $status = $_.Exception.Response.StatusCode.value__ } catch {}
            $msg = "$($_.ErrorDetails.Message)$($_.Exception.Message)"
            if ($status -eq 404 -or $msg -match 'Route not found|404|not_found') {
                return $false
            }
            # 200/500 from handler → route exists
            if ($status -eq 200 -or $status -eq 500) { return $true }
            if ($msg -match 'success|rtsp_stop|MediaMTX|paths') { return $true }
        }
    }
    return $false
}

function Stop-ListenersOnPort([int]$Port) {
    $conns = Get-NetTCPConnection -State Listen -LocalPort $Port -ErrorAction SilentlyContinue
    foreach ($c in $conns) {
        $procId = $c.OwningProcess
        if ($procId -and $procId -ne 0) {
            Write-Host "Stopping pid $procId on port $Port..."
            Stop-Process -Id $procId -Force -ErrorAction SilentlyContinue
        }
    }
}

$up = Test-MediaBridgeUp
if ($up) {
    if (Test-MediaBridgeHasRtspStop) {
        Write-Host "Media Bridge already running on port $statusPort"
        exit 0
    }
    Write-Host "Media Bridge on :$statusPort is stale (missing POST /rtsp/stop) — restarting..."
    Stop-ListenersOnPort $statusPort
    Stop-ListenersOnPort $webrtcPort
    Stop-ListenersOnPort $apiPort
    # Also kill orphaned mediamtx / status_server shells
    Get-CimInstance Win32_Process | Where-Object {
        $_.CommandLine -match 'mediamtx|status_server\.ps1|start_media_bridge'
    } | ForEach-Object {
        Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
    }
    Start-Sleep -Seconds 1
}

if (-not (Test-Path -LiteralPath $startScript)) {
    Write-Host "[ERROR] Missing $startScript"
    exit 1
}

Write-Host 'Starting Media Bridge...'
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $startScript
if ($LASTEXITCODE -ne 0) {
    Write-Host '[ERROR] start_media_bridge.ps1 failed.'
    exit 1
}

$deadline = (Get-Date).AddSeconds(45)
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Milliseconds 400
    if ((Test-MediaBridgeUp) -and (Test-MediaBridgeHasRtspStop)) {
        Write-Host "Media Bridge Started (http://127.0.0.1:$statusPort/status)"
        exit 0
    }
}

Write-Host '[ERROR] Media Bridge did not become ready within 45s.'
exit 1
