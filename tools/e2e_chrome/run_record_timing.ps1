# Real Chrome Phone Shell E2E (same path as manual test)
#
# One command from repo root:
#   e2e_record.cmd
#   e2e_record.cmd 10
#
# THIS window: Ctrl+C to abort.
# Flutter window: q to quit the web-server.

[CmdletBinding()]
param(
    [int]$Iters = 10,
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
    catch {
        return $false
    }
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

Write-Host '=== Chrome Phone Shell Record timing ===' -ForegroundColor Cyan
Write-Host "Repo : $Root"
Write-Host "Iters: $Iters"
Write-Host 'Tip  : Ctrl+C aborts this window; q quits Flutter in the other console.' -ForegroundColor DarkGray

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
$appReady = Test-HttpOk $appUrl

if ($SkipFlutterLaunch) {
    if (-not $appReady) {
        throw "SkipFlutterLaunch set but app not ready at $appUrl"
    }
    Write-Host "Reusing existing Flutter web-server at $appUrl" -ForegroundColor Green
}
elseif ($appReady) {
    Write-Host "Reusing existing Flutter web-server at $appUrl" -ForegroundColor Green
}
else {
    Write-Host 'Clearing stale Flutter and starting web-server...' -ForegroundColor Yellow
    Stop-StaleFlutterE2E -WebPort $WebPort

    $starter = Join-Path $e2eDir 'start_phone_shell.cmd'
    Start-Process -FilePath $env:ComSpec -ArgumentList @('/k', "`"$starter`" $WebPort") | Out-Null

    Write-Host "Waiting for $appUrl (Ctrl+C to abort)..." -ForegroundColor Yellow
    $deadline = (Get-Date).AddMinutes(5)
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
    # HTTP 200 arrives before DDC/DWDS finishes linking - give compile a head start.
    Write-Host 'Waiting 20s for first DDC compile before Chrome...' -ForegroundColor Yellow
    Start-Sleep -Seconds 20
}

Write-Host "Launching visible Chrome and running Record timing x$Iters..." -ForegroundColor Yellow
$env:APP_URL = $appUrl
$env:ITERS = "$Iters"
Push-Location $e2eDir
try {
    node .\record_timing.mjs
    $code = $LASTEXITCODE
}
finally { Pop-Location }

if ($code -ne 0) {
    throw "record_timing.mjs failed with exit $code"
}

Write-Host 'Done. Flutter web-server console left open (press q there to quit).' -ForegroundColor Green
