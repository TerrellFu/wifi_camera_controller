# Chrome Phone Shell - playback lifecycle UI E2E
#
# From repo root:
#   e2e_playback_lifecycle.cmd
#   e2e_playback_lifecycle.cmd smoke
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
            $proc = Get-Process -Id $procId -ErrorAction SilentlyContinue
            $name = if ($proc) { $proc.ProcessName } else { '?' }
            Write-Host "Freeing port $port (PID $procId $name)..." -ForegroundColor Yellow
            try { Stop-Process -Id $procId -Force -ErrorAction Stop } catch {
                Write-Host "  Could not stop PID $procId - $($_.Exception.Message)" -ForegroundColor DarkYellow
            }
        }
    }
}

function Stop-StaleFlutterE2E([int]$WebPort) {
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        Where-Object {
            $_.CommandLine -and (
                $_.CommandLine -like '*start_phone_shell.cmd*' -or
                ($_.CommandLine -like '*flutter_tools.snapshot*run*' -and (
                    $_.CommandLine -like "*--web-port=$WebPort*" -or
                    $_.CommandLine -like '*web-server*'
                ))
            )
        } |
        ForEach-Object {
            Write-Host "Stopping stale E2E process PID $($_.ProcessId)..." -ForegroundColor Yellow
            try { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } catch {}
        }
    Stop-PortListeners @($WebPort)
    Start-Sleep -Seconds 2
}

Write-Host '=== Chrome Phone Shell Playback Lifecycle ===' -ForegroundColor Cyan
Write-Host "Repo : $Root"
if ($Smoke) {
    Write-Host 'Mode : SMOKE (short counts)' -ForegroundColor Yellow
    $env:SMOKE = '1'
} else {
    Write-Host 'Mode : FULL (override with -OuterRounds)' -ForegroundColor Yellow
    $env:SMOKE = '0'
}
if ($OuterRounds -gt 0) { $env:OUTER_ROUNDS = "$OuterRounds" }
Write-Host 'Tip  : Ctrl+C aborts this window; q quits Flutter in the other console.' -ForegroundColor DarkGray
Write-Host 'Note : Phone Shell = visible Chrome window (opens after Flutter HTTP is up).' -ForegroundColor DarkGray

Write-Host 'Ensuring Camera Bridge...' -ForegroundColor Yellow
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'tools\camera_bridge\ensure_running.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Camera Bridge failed' }

Write-Host 'Ensuring Media Bridge...' -ForegroundColor Yellow
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Root 'tools\media_bridge\ensure_running.ps1')
if ($LASTEXITCODE -ne 0) { throw 'Media Bridge failed' }

try {
    Invoke-RestMethod -Method POST -Uri 'http://127.0.0.1:8080/connect' -TimeoutSec 12 | Out-Null
    Write-Host 'Camera Bridge session: connected' -ForegroundColor Green
}
catch {
    Write-Host "Camera Bridge connect warning: $($_.Exception.Message)" -ForegroundColor Yellow
}

$e2eDir = Join-Path $Root 'tools\e2e_chrome'
if (-not (Test-Path (Join-Path $e2eDir 'node_modules\puppeteer-core'))) {
    Write-Host 'npm install puppeteer-core...' -ForegroundColor Yellow
    Push-Location $e2eDir
    try {
        npm install --no-fund --no-audit --no-progress
        if ($LASTEXITCODE -ne 0) { throw 'npm install failed' }
    }
    finally { Pop-Location }
}

$appUrl = "http://localhost:$WebPort/"

if ($SkipFlutterLaunch) {
    if (-not (Test-HttpOk $appUrl)) {
        throw "SkipFlutterLaunch set but app not ready at $appUrl"
    }
    Write-Host "Reusing existing Flutter web-server at $appUrl" -ForegroundColor Green
}
else {
    # Always restart - reusing a half-dead DWDS session leaves a blank page
    # and looks like "Phone Shell never appeared".
    Write-Host 'Clearing stale Flutter and starting web-server...' -ForegroundColor Yellow
    Stop-StaleFlutterE2E -WebPort $WebPort

    $starter = Join-Path $e2eDir 'start_phone_shell.cmd'
    Start-Process -FilePath $env:ComSpec -ArgumentList @('/k', "`"$starter`" $WebPort") | Out-Null

    Write-Host "Waiting for $appUrl (Ctrl+C to abort)..." -ForegroundColor Yellow
    $deadline = (Get-Date).AddMinutes(8)
    $n = 0
    while ((Get-Date) -lt $deadline) {
        $n++
        $appReady = Test-HttpOk $appUrl
        Write-Host ("  [{0:mm\:ss}] waiting... app={1}" -f ([TimeSpan]::FromSeconds($n * 2)), $appReady)
        if ($appReady) {
            Write-Host 'Flutter web-server is ready.' -ForegroundColor Green
            break
        }
        Start-Sleep -Seconds 2
    }
    if (-not (Test-HttpOk $appUrl)) {
        throw "App did not serve on :$WebPort. Check the Flutter console window."
    }
    # HTTP 200 arrives before DDC/DWDS finishes - short head start; Chrome
    # waitForFlutterUi (reload) finishes the rest.
    Write-Host 'Waiting 20s for first DDC compile before Chrome...' -ForegroundColor Yellow
    Start-Sleep -Seconds 20
}

if (-not $env:UI_TIMEOUT_MS) { $env:UI_TIMEOUT_MS = '180000' }

$env:APP_URL = $appUrl
$env:HOLD_MS = '3000'
Write-Host "Opening Phone Shell Chrome against $appUrl ..." -ForegroundColor Yellow
Push-Location $e2eDir
try {
    node .\playback_lifecycle.mjs
    $code = $LASTEXITCODE
}
finally { Pop-Location }

if ($code -ne 0) { throw "playback_lifecycle.mjs failed with exit $code" }
Write-Host 'Done. Flutter web-server console left open (press q there to quit).' -ForegroundColor Green
