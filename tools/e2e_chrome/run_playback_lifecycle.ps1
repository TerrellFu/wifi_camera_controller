# Chrome Phone Shell — playback lifecycle UI E2E
#
# From repo root:
#   e2e_playback_lifecycle.cmd
#   e2e_playback_lifecycle.cmd -Smoke
#   powershell -File tools\e2e_chrome\run_playback_lifecycle.ps1 -Smoke

[CmdletBinding()]
param(
    [switch]$Smoke,
    [int]$OuterRounds = 0,
    [int]$WebPort = 7357,
    [switch]$SkipFlutterLaunch
)

$ErrorActionPreference = 'Stop'
$Root = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
Set-Location $Root

$env:NO_PROXY = 'localhost,127.0.0.1,::1'
$env:no_proxy = 'localhost,127.0.0.1,::1'

function Test-HttpOk([string]$Url, [int]$TimeoutSec = 2) {
    try {
        $r = Invoke-WebRequest -Uri $Url -UseBasicParsing -TimeoutSec $TimeoutSec
        return $r.StatusCode -ge 200 -and $r.StatusCode -lt 500
    }
    catch { return $false }
}

function Stop-PortListeners([int[]]$Ports) {
    foreach ($port in $Ports) {
        $conns = Get-NetTCPConnection -State Listen -LocalPort $port -ErrorAction SilentlyContinue
        foreach ($c in $conns) {
            $procId = $c.OwningProcess
            if (-not $procId -or $procId -eq 0 -or $procId -eq 4) { continue }
            try { Stop-Process -Id $procId -Force -ErrorAction Stop } catch {}
        }
    }
}

Write-Host '=== Chrome Phone Shell Playback Lifecycle ===' -ForegroundColor Cyan
Write-Host "Repo : $Root"
if ($Smoke) {
    Write-Host 'Mode : SMOKE (short counts)' -ForegroundColor Yellow
    $env:SMOKE = '1'
} else {
    Write-Host 'Mode : FULL (10 rounds × 10 dates × 10 clips — very long)' -ForegroundColor Yellow
    $env:SMOKE = '0'
}
if ($OuterRounds -gt 0) { $env:OUTER_ROUNDS = "$OuterRounds" }

Write-Host 'Ensuring Camera Bridge...' -ForegroundColor Yellow
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'tools\camera_bridge\ensure_running.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Camera Bridge failed' }

Write-Host 'Ensuring Media Bridge...' -ForegroundColor Yellow
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'tools\media_bridge\ensure_running.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Media Bridge failed' }

try {
    Invoke-RestMethod -Method POST -Uri 'http://127.0.0.1:8080/connect' -TimeoutSec 12 | Out-Null
} catch {
    Write-Host "Camera Bridge connect warning: $($_.Exception.Message)" -ForegroundColor Yellow
}

$e2eDir = Join-Path $Root 'tools\e2e_chrome'
if (-not (Test-Path (Join-Path $e2eDir 'node_modules\puppeteer-core'))) {
    Push-Location $e2eDir
    try {
        npm install --no-fund --no-audit --no-progress
        if ($LASTEXITCODE -ne 0) { throw 'npm install failed' }
    }
    finally { Pop-Location }
}

$appUrl = "http://localhost:$WebPort/"
$appReady = Test-HttpOk $appUrl

if (-not $SkipFlutterLaunch -and -not $appReady) {
    Write-Host 'Starting Flutter Phone Shell...' -ForegroundColor Yellow
    Stop-PortListeners @($WebPort)
    $starter = Join-Path $e2eDir 'start_phone_shell.cmd'
    Start-Process -FilePath $env:ComSpec -ArgumentList @('/k', "`"$starter`" $WebPort") | Out-Null
    $deadline = (Get-Date).AddMinutes(5)
    while ((Get-Date) -lt $deadline) {
        if (Test-HttpOk $appUrl) { break }
        Start-Sleep -Seconds 2
    }
    if (-not (Test-HttpOk $appUrl)) {
        throw "App did not serve on :$WebPort"
    }
    Start-Sleep -Seconds 2
}
elseif (-not $appReady) {
    throw "App not ready at $appUrl"
}

$env:APP_URL = $appUrl
$env:HOLD_MS = '3000'
Write-Host "Launching lifecycle against $appUrl ..." -ForegroundColor Yellow
Push-Location $e2eDir
try {
    node .\playback_lifecycle.mjs
    $code = $LASTEXITCODE
}
finally { Pop-Location }

if ($code -ne 0) { throw "playback_lifecycle.mjs failed with exit $code" }
Write-Host 'Done.' -ForegroundColor Green
