# Minimal HTTP status + WHEP player host for Web Media Bridge (port 8090).
# Started by start_media_bridge.ps1 — not used by Flutter Camera Bridge.
#
# Also exposes RTSP pull control. POST /rtsp/stop|start replaces the MediaMTX
# path and RSTs Camera-X1 — Flutter must not call them during preview.

param(
    [string]$HostAddress = '127.0.0.1',
    [int]$StatusPort = 8090,
    [int]$WebRtcPort = 8889,
    [int]$ApiPort = 9997,
    [string]$PathName = 'live',
    [string]$RtspUrl = 'rtsp://192.168.42.1/live',
    [string]$RtspTransport = 'tcp'
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$PlayerHtmlPath = Join-Path $Root 'player.html'

function Test-TcpPort([string]$TargetHost, [int]$Port) {
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $iar = $client.BeginConnect($TargetHost, $Port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne(400)
        if (-not $ok) { $client.Close(); return $false }
        $client.EndConnect($iar)
        $client.Close()
        return $true
    }
    catch {
        return $false
    }
}

function Get-BridgeStatusObject {
    $webrtcUp = Test-TcpPort -TargetHost $HostAddress -Port $WebRtcPort
    $apiUp = Test-TcpPort -TargetHost $HostAddress -Port $ApiPort
    $running = $webrtcUp
    $available = $false
    $detail = 'mediamtx_webrtc_down'
    $rtspPulling = $false

    if ($webrtcUp) {
        $detail = 'webrtc_listening'
        $available = $true
        if ($apiUp) {
            try {
                $uri = "http://$HostAddress`:$ApiPort/v3/paths/get/$PathName"
                $pathInfo = Invoke-RestMethod -Uri $uri -TimeoutSec 1
                if ($null -ne $pathInfo) {
                    if ($pathInfo.ready -eq $true) {
                        $detail = 'path_ready'
                        $rtspPulling = $true
                    }
                    else {
                        $detail = 'path_idle'
                    }
                    $available = $true
                }
            }
            catch {
                $detail = 'webrtc_up_path_idle'
                $available = $true
            }
        }
    }

    return [ordered]@{
        status       = $(if ($running) { 'running' } else { 'stopped' })
        available    = $available
        detail       = $detail
        rtsp_pulling = $rtspPulling
        # Capability flag — probes must use this, never POST /rtsp/stop.
        rtsp_control = $true
        webrtc_url   = "http://localhost`:$WebRtcPort/$PathName"
        player_url   = "http://localhost`:$StatusPort/live"
        rtsp_input   = $RtspUrl
    }
}

function Invoke-MtxPathPatch([hashtable]$Body) {
    $uri = "http://$HostAddress`:$ApiPort/v3/config/paths/patch/$PathName"
    $json = ($Body | ConvertTo-Json -Compress)
    Invoke-RestMethod -Method Patch -Uri $uri -ContentType 'application/json' -Body $json -TimeoutSec 5
}

function Stop-CameraRtspPull {
    # Detach RTSP source so MediaMTX closes TCP to the camera.
    # Prefer replace over patch so a stale RTSP source cannot linger.
    $uri = "http://$HostAddress`:$ApiPort/v3/config/paths/replace/$PathName"
    $body = @{
        name           = $PathName
        source         = 'publisher'
        sourceOnDemand = $false
    } | ConvertTo-Json -Compress
    try {
        Invoke-RestMethod -Method Post -Uri $uri -ContentType 'application/json' -Body $body -TimeoutSec 5
        return
    }
    catch {
        Write-Host "replace failed, falling back to patch: $($_.Exception.Message)" -ForegroundColor DarkYellow
        Invoke-MtxPathPatch @{ source = 'publisher' }
    }
}

function Get-ConfiguredRtspSource {
    try {
        $cfg = Invoke-RestMethod -Uri "http://$HostAddress`:$ApiPort/v3/config/paths/get/$PathName" -TimeoutSec 2
        return [string]$cfg.source
    }
    catch {
        return ''
    }
}

function Start-CameraRtspPull {
    $current = Get-ConfiguredRtspSource
    if ($current -eq $RtspUrl) {
        Write-Host "RTSP source already $RtspUrl — skip replace (SETUP-replay kills Camera-X1)" -ForegroundColor DarkGray
        return
    }

    $uri = "http://$HostAddress`:$ApiPort/v3/config/paths/replace/$PathName"
    $body = @{
        name            = $PathName
        source          = $RtspUrl
        rtspTransport   = $RtspTransport
        sourceOnDemand  = $true
    } | ConvertTo-Json -Compress
    try {
        Invoke-RestMethod -Method Post -Uri $uri -ContentType 'application/json' -Body $body -TimeoutSec 8
        return
    }
    catch {
        Write-Host "replace failed, falling back to patch: $($_.Exception.Message)" -ForegroundColor DarkYellow
        Invoke-MtxPathPatch @{
            source         = $RtspUrl
            rtspTransport  = $RtspTransport
            sourceOnDemand = $true
        }
    }
}

function Add-CorsHeaders([System.Net.HttpListenerResponse]$Response) {
    $Response.Headers.Set('Access-Control-Allow-Origin', '*')
    $Response.Headers.Set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS')
    $Response.Headers.Set('Access-Control-Allow-Headers', 'Content-Type')
    # Chrome Private Network Access (localhost page → loopback API)
    $Response.Headers.Set('Access-Control-Allow-Private-Network', 'true')
    $Response.Headers.Set('Access-Control-Max-Age', '86400')
}

function Write-JsonResponse([System.Net.HttpListenerResponse]$Response, [int]$StatusCode, [object]$BodyObj) {
    $json = ($BodyObj | ConvertTo-Json -Compress)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($json)
    $Response.StatusCode = $StatusCode
    $Response.ContentType = 'application/json; charset=utf-8'
    $Response.OutputStream.Write($bytes, 0, $bytes.Length)
}

$listener = New-Object System.Net.HttpListener
$prefix = "http://$HostAddress`:$StatusPort/"
$listener.Prefixes.Add($prefix)
try {
    $listener.Start()
}
catch {
    Write-Host "Failed to bind status server on $prefix" -ForegroundColor Red
    Write-Host $_.Exception.Message
    exit 1
}

Write-Host "Media Bridge status/player: $prefix" -ForegroundColor Green
Write-Host "  GET  /status" -ForegroundColor DarkGray
Write-Host "  GET  /live" -ForegroundColor DarkGray
Write-Host "  POST /rtsp/stop   (detach camera RTSP pull)" -ForegroundColor DarkGray
Write-Host "  POST /rtsp/start  (reattach camera RTSP pull)" -ForegroundColor DarkGray

while ($listener.IsListening) {
    $ctx = $listener.GetContext()
    $req = $ctx.Request
    $res = $ctx.Response
    try {
        Add-CorsHeaders $res

        if ($req.HttpMethod -eq 'OPTIONS') {
            $res.StatusCode = 204
            continue
        }

        $path = $req.Url.AbsolutePath.TrimEnd('/')
        if ([string]::IsNullOrEmpty($path)) { $path = '/' }

        if ($path -eq '/status' -or $path -eq '/health') {
            Write-JsonResponse $res 200 (Get-BridgeStatusObject)
        }
        elseif (($path -eq '/rtsp/stop' -or $path -eq '/rtsp/start') -and $req.HttpMethod -eq 'GET') {
            Write-JsonResponse $res 200 (@{
                    supported = $true
                    action    = $(if ($path -eq '/rtsp/stop') { 'rtsp_stop' } else { 'rtsp_start' })
                    probe     = $true
                })
        }
        elseif ($path -eq '/rtsp/stop' -and $req.HttpMethod -eq 'POST') {
            Write-Host 'POST /rtsp/stop → MediaMTX source=publisher' -ForegroundColor Yellow
            try {
                Stop-CameraRtspPull
                Write-JsonResponse $res 200 (@{ success = $true; action = 'rtsp_stop' })
            }
            catch {
                Write-JsonResponse $res 500 (@{ success = $false; error = $_.Exception.Message })
            }
        }
        elseif ($path -eq '/rtsp/start' -and $req.HttpMethod -eq 'POST') {
            Write-Host "POST /rtsp/start → MediaMTX source=$RtspUrl" -ForegroundColor Yellow
            try {
                Start-CameraRtspPull
                Write-JsonResponse $res 200 (@{ success = $true; action = 'rtsp_start' })
            }
            catch {
                Write-JsonResponse $res 500 (@{ success = $false; error = $_.Exception.Message })
            }
        }
        elseif ($path -eq '/live' -or $path -eq '/player') {
            if (-not (Test-Path -LiteralPath $PlayerHtmlPath)) {
                throw "Missing player.html at $PlayerHtmlPath"
            }
            $html = Get-Content -LiteralPath $PlayerHtmlPath -Raw -Encoding UTF8
            $bytes = [System.Text.Encoding]::UTF8.GetBytes($html)
            $res.StatusCode = 200
            $res.ContentType = 'text/html; charset=utf-8'
            $res.Headers.Set('Cache-Control', 'no-store')
            $res.OutputStream.Write($bytes, 0, $bytes.Length)
        }
        else {
            Write-JsonResponse $res 404 (@{
                    error = 'not_found'
                    hint  = 'GET /status|/live or POST /rtsp/stop|/rtsp/start'
                })
        }
    }
    catch {
        $err = @{ error = $_.Exception.Message } | ConvertTo-Json -Compress
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($err)
        $res.StatusCode = 500
        $res.ContentType = 'application/json'
        try { Add-CorsHeaders $res } catch {}
        $res.OutputStream.Write($bytes, 0, $bytes.Length)
    }
    finally {
        $res.OutputStream.Close()
    }
}
