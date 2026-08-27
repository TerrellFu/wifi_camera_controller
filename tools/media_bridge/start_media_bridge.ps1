# Start Web Media Bridge (MediaMTX RTSP→WebRTC + status :8090)
# Usage (from repo):
#   powershell -ExecutionPolicy Bypass -File tools\media_bridge\start_media_bridge.ps1

[CmdletBinding()]
param(
    [switch]$NoDownload
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $Root

$configPath = Join-Path $Root 'media_bridge_config.yml'
if (-not (Test-Path $configPath)) {
    throw "Missing config: $configPath"
}

# Lightweight YAML key reader (no external module).
function Get-YamlValue([string]$Text, [string]$Key, [string]$Default = '') {
    if ($Text -match "(?m)^\s*$([regex]::Escape($Key))\s*:\s*`"([^`"]+)`"") {
        return $Matches[1]
    }
    if ($Text -match "(?m)^\s*$([regex]::Escape($Key))\s*:\s*'([^']+)'") {
        return $Matches[1]
    }
    if ($Text -match "(?m)^\s*$([regex]::Escape($Key))\s*:\s*(\S+)") {
        return $Matches[1]
    }
    return $Default
}

$yaml = Get-Content -LiteralPath $configPath -Raw
$rtspUrl = Get-YamlValue $yaml 'rtsp_url' 'rtsp://192.168.42.1/live'
$rtspTransport = Get-YamlValue $yaml 'rtsp_transport' 'tcp'
$hostAddr = Get-YamlValue $yaml 'host' '127.0.0.1'
if ($hostAddr -eq 'localhost') { $hostAddr = '127.0.0.1' }
$statusPort = [int](Get-YamlValue $yaml 'status_port' '8090')
$webrtcPort = [int](Get-YamlValue $yaml 'webrtc_port' '8889')
$pathName = Get-YamlValue $yaml 'path' 'live'
$mtxVersion = Get-YamlValue $yaml 'version' '1.12.2'
$apiPort = [int](Get-YamlValue $yaml 'api_port' '9997')

Write-Host '=== Web Media Bridge ===' -ForegroundColor Cyan
Write-Host "Camera RTSP: $rtspUrl ($rtspTransport)"
Write-Host "WebRTC     : http://127.0.0.1`:$webrtcPort/$pathName"
Write-Host "Player     : http://localhost`:$statusPort/live"
Write-Host "Status     : http://localhost`:$statusPort/status"

$binDir = Join-Path $Root 'bin'
New-Item -ItemType Directory -Force -Path $binDir | Out-Null
$mtxExe = Join-Path $binDir 'mediamtx.exe'

if (-not (Test-Path $mtxExe)) {
    if ($NoDownload) {
        throw "mediamtx.exe not found at $mtxExe (run without -NoDownload once)"
    }
    $zipName = "mediamtx_v${mtxVersion}_windows_amd64.zip"
    $url = "https://github.com/bluenviron/mediamtx/releases/download/v$mtxVersion/$zipName"
    $zipPath = Join-Path $binDir $zipName
    Write-Host "Downloading MediaMTX $mtxVersion ..." -ForegroundColor Yellow
    Write-Host $url -ForegroundColor DarkGray
    $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
    if ($curl) {
        & curl.exe -L --retry 3 --connect-timeout 30 -o $zipPath $url
        if ($LASTEXITCODE -ne 0) {
            throw "curl failed with exit code $LASTEXITCODE"
        }
    }
    else {
        Invoke-WebRequest -Uri $url -OutFile $zipPath
    }
    Expand-Archive -LiteralPath $zipPath -DestinationPath $binDir -Force
    if (-not (Test-Path $mtxExe)) {
        throw "Download finished but mediamtx.exe missing under $binDir"
    }
    Write-Host 'MediaMTX ready.' -ForegroundColor Green
}

function Test-PortListen([int]$Port) {
    return $null -ne (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue | Select-Object -First 1)
}

# Stop previous bridge instances we own (best-effort)
Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
    Where-Object {
        $_.CommandLine -and (
            $_.CommandLine -like '*mediamtx.exe*' -or
            $_.CommandLine -like '*status_server.ps1*' -or
            $_.CommandLine -like '*rtsp_sanitize_proxy.dart*'
        )
    } |
    ForEach-Object {
        try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
    }
Start-Sleep -Seconds 1

$repoRoot = (Resolve-Path (Join-Path $Root '..\..')).Path
$dart = 'C:\dev\flutter\bin\cache\dart-sdk\bin\dart.exe'
if (-not (Test-Path $dart)) {
    if ($env:FLUTTER_ROOT) {
        $dart = Join-Path $env:FLUTTER_ROOT 'bin\cache\dart-sdk\bin\dart.exe'
    }
}
if (-not (Test-Path $dart)) {
    throw "dart.exe not found. Set FLUTTER_ROOT or install Flutter."
}

$proxyUrlFile = Join-Path $binDir 'sanitize_proxy_url.txt'
Remove-Item -LiteralPath $proxyUrlFile -Force -ErrorAction SilentlyContinue
Write-Host 'Starting RTSP sanitize proxy (rewrite URLs, drop client RTCP)...' -ForegroundColor Yellow
Start-Process -FilePath $dart -ArgumentList @(
    'run',
    '--verbosity=error',
    'bin/rtsp_sanitize_proxy.dart',
    '--url-file', $proxyUrlFile,
    $rtspUrl
) -WorkingDirectory $repoRoot -WindowStyle Minimized

$proxyRtspUrl = $null
$proxyDeadline = (Get-Date).AddSeconds(45)
while ((Get-Date) -lt $proxyDeadline) {
    if (Test-Path -LiteralPath $proxyUrlFile) {
        $proxyRtspUrl = (Get-Content -LiteralPath $proxyUrlFile -Raw).Trim()
        if ($proxyRtspUrl -match '^rtsp://127\.0\.0\.1:\d+') { break }
    }
    Start-Sleep -Milliseconds 300
}
if (-not $proxyRtspUrl) {
    throw "RTSP sanitize proxy did not publish a loopback URL to $proxyUrlFile"
}
Write-Host "Proxy RTSP  : $proxyRtspUrl" -ForegroundColor Green

# Generate mediamtx.yml — MediaMTX talks to the proxy, never to the camera.
$mtxYml = @"
logLevel: info
logDestinations: [stdout]

api: yes
apiAddress: :${apiPort}

rtsp: no
rtmp: no
hls: no
srt: no

webrtc: yes
webrtcAddress: :${webrtcPort}
webrtcEncryption: no
webrtcAllowOrigin: '*'
# Bind ICE to loopback IPv4 only. "localhost" hostnames in candidates break Chrome ICE.
webrtcLocalUDPAddress: 127.0.0.1:8189
webrtcLocalTCPAddress: 127.0.0.1:8189
webrtcIPsFromInterfaces: no
webrtcAdditionalHosts: [127.0.0.1]

paths:
  ${pathName}:
    source: ${proxyRtspUrl}
    rtspTransport: ${rtspTransport}
    # Pull only while Chrome has a WebRTC viewer.
    sourceOnDemand: yes
    sourceOnDemandStartTimeout: 15s
    sourceOnDemandCloseAfter: 60s
"@
$mtxYmlPath = Join-Path $Root 'mediamtx.yml'
Set-Content -LiteralPath $mtxYmlPath -Value $mtxYml -Encoding UTF8

# Start MediaMTX
$mtxArgs = @($mtxYmlPath)
Write-Host 'Starting MediaMTX...' -ForegroundColor Yellow
Start-Process -FilePath $mtxExe -ArgumentList $mtxArgs -WorkingDirectory $binDir -WindowStyle Minimized

# Wait for WebRTC port
$deadline = (Get-Date).AddSeconds(20)
while ((Get-Date) -lt $deadline) {
    if (Test-PortListen -Port $webrtcPort) { break }
    Start-Sleep -Milliseconds 400
}
if (-not (Test-PortListen -Port $webrtcPort)) {
    Write-Host "WARNING: WebRTC port $webrtcPort not listening yet." -ForegroundColor Yellow
}

# Start status server
$statusScript = Join-Path $Root 'status_server.ps1'
Write-Host 'Starting status server...' -ForegroundColor Yellow
Start-Process -FilePath 'powershell.exe' -ArgumentList @(
    '-NoProfile',
    '-ExecutionPolicy', 'Bypass',
    '-File', $statusScript,
    '-HostAddress', $hostAddr,
    '-StatusPort', "$statusPort",
    '-WebRtcPort', "$webrtcPort",
    '-ApiPort', "$apiPort",
    '-PathName', $pathName,
    '-RtspUrl', $proxyRtspUrl,
    '-RtspTransport', $rtspTransport
) -WindowStyle Minimized

Start-Sleep -Seconds 1
try {
    $st = Invoke-RestMethod -Uri "http://$hostAddr`:$statusPort/status" -TimeoutSec 2
    Write-Host ("Status OK: status={0} available={1}" -f $st.status, $st.available) -ForegroundColor Green
}
catch {
    Write-Host "Status server not reachable yet: $($_.Exception.Message)" -ForegroundColor Yellow
}

Write-Host 'MediaMTX pulls via loopback proxy; camera :554 only while Live View is open.' -ForegroundColor DarkGray

Write-Host ''
Write-Host 'Media Bridge started.' -ForegroundColor Green
Write-Host "  Status : http://$hostAddr`:$statusPort/status"
Write-Host "  WebRTC : http://$hostAddr`:$webrtcPort/$pathName"
Write-Host 'Keep these windows open, then: flutter run -d chrome'
Write-Host 'Enter Live View in the Web Phone Shell.'
