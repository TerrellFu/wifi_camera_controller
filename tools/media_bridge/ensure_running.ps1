# Ensures Web Media Bridge status API is up on port 8090.
# Do not POST /rtsp/stop to probe — that RSTs Camera-X1 :554.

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

function Test-RtspViaSanitizeProxy {
    try {
        $cfg = Invoke-RestMethod -Uri "http://127.0.0.1:$apiPort/v3/config/paths/get/live" -TimeoutSec 2
        return ("$($cfg.source)" -match '127\.0\.0\.1')
    }
    catch {
        return $false
    }
}

function Test-RtspSourceOnDemand {
    try {
        $cfg = Invoke-RestMethod -Uri "http://127.0.0.1:$apiPort/v3/config/paths/get/live" -TimeoutSec 2
        $v = $cfg.sourceOnDemand
        return ($v -eq $true -or "$v" -eq 'true' -or "$v" -eq 'yes')
    }
    catch {
        return $false
    }
}

function Test-MediaBridgeHasRtspControl {
    # NEVER POST /rtsp/stop here. That replace→publisher RSTs Camera-X1 :554.
    foreach ($hostName in @('127.0.0.1', 'localhost')) {
        try {
            $resp = Invoke-WebRequest -Uri "http://${hostName}:$statusPort/status" -UseBasicParsing -TimeoutSec 2
            if ($resp.StatusCode -eq 200) {
                $json = $resp.Content | ConvertFrom-Json
                if ($json.rtsp_control -eq $true) { return $true }
            }
        }
        catch {}
        try {
            $resp = Invoke-WebRequest `
                -Uri "http://${hostName}:$statusPort/rtsp/stop" `
                -Method GET `
                -UseBasicParsing `
                -TimeoutSec 2
            if ($resp.StatusCode -eq 200) { return $true }
        }
        catch {}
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
    if ((Test-MediaBridgeHasRtspControl) -and (Test-RtspSourceOnDemand) -and (Test-RtspViaSanitizeProxy)) {
        Write-Host "Media Bridge already running on port $statusPort"
        exit 0
    }
    Write-Host "Media Bridge on :$statusPort is stale (need on-demand + sanitize proxy) — restarting..."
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
    if ((Test-MediaBridgeUp) -and (Test-MediaBridgeHasRtspControl)) {
        Write-Host "Media Bridge Started (http://127.0.0.1:$statusPort/status)"
        exit 0
    }
}

Write-Host '[ERROR] Media Bridge did not become ready within 45s.'
exit 1
