#Requires -RunAsAdministrator
<#
.SYNOPSIS
  Capture TCP :7878 while inducing accept-then-RST. Run elevated.

.EXAMPLE
  Right-click diag_capture_rst.bat → Run as administrator
#>
$ErrorActionPreference = 'Stop'

# Elevated / 32-bit PowerShell may redirect System32 → SysWOW64 (no PktMon there).
$env:Path = @(
  'C:\Windows\System32'
  'C:\Windows\Sysnative'
  'C:\Windows'
  'C:\Windows\System32\Wbem'
  'C:\Windows\System32\WindowsPowerShell\v1.0'
  'C:\dev\flutter\bin'
  'C:\dev\flutter\bin\cache\dart-sdk\bin'
  $env:Path
) -join ';'

function Resolve-PktMon {
  $candidates = @(
    (Join-Path $env:windir 'Sysnative\PktMon.exe')
    (Join-Path $env:windir 'System32\PktMon.exe')
    'C:\Windows\Sysnative\PktMon.exe'
    'C:\Windows\System32\PktMon.exe'
  )
  foreach ($p in $candidates) {
    if ($p -and (Test-Path -LiteralPath $p)) { return (Resolve-Path -LiteralPath $p).Path }
  }
  $fromWhere = & "$env:windir\System32\where.exe" PktMon.exe 2>$null | Select-Object -First 1
  if (-not $fromWhere) {
    $fromWhere = & "$env:windir\Sysnative\where.exe" PktMon.exe 2>$null | Select-Object -First 1
  }
  if ($fromWhere -and (Test-Path -LiteralPath $fromWhere)) { return $fromWhere }

  $bits = "Is64BitProcess=$([Environment]::Is64BitProcess) Is64BitOS=$([Environment]::Is64BitOperatingSystem)"
  throw "PktMon.exe not found. $bits — re-run via diag_capture_rst.bat (forces 64-bit PowerShell)."
}

function Resolve-Dart {
  $cmd = Get-Command dart -ErrorAction SilentlyContinue
  if ($cmd) {
    $src = $cmd.Source
    if ($src -like '*.bat' -or $src -like '*.cmd') {
      $sdk = Join-Path (Split-Path $src) 'cache\dart-sdk\bin\dart.exe'
      if (Test-Path $sdk) { return $sdk }
    }
    if (Test-Path $src) { return $src }
  }
  $candidates = @(
    'C:\dev\flutter\bin\cache\dart-sdk\bin\dart.exe'
    (Join-Path $env:LOCALAPPDATA 'flutter\bin\cache\dart-sdk\bin\dart.exe')
    (Join-Path $env:USERPROFILE 'flutter\bin\cache\dart-sdk\bin\dart.exe')
    'C:\flutter\bin\cache\dart-sdk\bin\dart.exe'
    'C:\src\flutter\bin\cache\dart-sdk\bin\dart.exe'
  )
  foreach ($p in $candidates) {
    if ($p -and (Test-Path $p)) { return $p }
  }
  throw 'dart.exe not found. In a normal terminal run "where dart" and tell me the path.'
}

$PktMon = Resolve-PktMon
Write-Host "Using PktMon=$PktMon (Is64BitProcess=$([Environment]::Is64BitProcess))"

$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$outDir = Join-Path $root 'diag_capture'
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$etl = Join-Path $outDir 'rst_7878.etl'
$pcap = Join-Path $outDir 'rst_7878.pcapng'
$txt = Join-Path $outDir 'rst_7878.txt'
# Unique log each run — avoids "file in use" from a previous Tee-Object.
$dartLog = Join-Path $outDir "dart_induce_$stamp.log"
$Dart = Resolve-Dart

function Log([string]$m) {
  $line = '{0} {1}' -f (Get-Date -Format 'o'), $m
  Write-Host $line
  Add-Content -Path (Join-Path $outDir 'run.log') -Value $line
}

function Invoke-PktMon {
  param(
    [Parameter(Mandatory)][string[]]$PktArgs,
    [switch]$IgnoreFail
  )
  $prev = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    & $PktMon @PktArgs 2>&1 | ForEach-Object {
      if ($_ -is [System.Management.Automation.ErrorRecord]) {
        $msg = $_.ToString()
        if ($msg -match '没有运行|not running|is not running') { return }
        Write-Host $msg
      } else {
        $_
      }
    }
    if (-not $IgnoreFail -and $LASTEXITCODE -ne 0 -and $null -ne $LASTEXITCODE) {
      throw "PktMon $($PktArgs -join ' ') failed exit=$LASTEXITCODE"
    }
  } finally {
    $ErrorActionPreference = $prev
  }
}

Set-Location $root
Log "PktMon=$PktMon"
Log "Dart=$Dart"
Log "DartLog=$dartLog"
Log "Is64BitProcess=$([Environment]::Is64BitProcess)"

$rc = 1
try {
  Log 'pktmon stop/filter'
  Invoke-PktMon -PktArgs @('stop') -IgnoreFail
  Invoke-PktMon -PktArgs @('filter','remove') -IgnoreFail
  Invoke-PktMon -PktArgs @('filter','add','Tcp7878','-t','TCP','-p','7878')
  Invoke-PktMon -PktArgs @('filter','list') | Tee-Object -FilePath (Join-Path $outDir 'filters.txt')

  Log "start capture -> $etl"
  Invoke-PktMon -PktArgs @(
    'start','--capture','--pkt-size','0','--comp','all',
    '-f',$etl,'-m','circular','-s','256'
  )
  Invoke-PktMon -PktArgs @('status') -IgnoreFail

  Log 'induce RST (dart) — keep this window open until DONE (~3-5 min)'
  $prevEa = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    # cmd redirect closes the log file when dart exits (no Tee-Object lock).
    $dartCmd = '"' + $Dart + '" run bin/diag_capture_rst.dart --max-rounds=20 --extra-tries=10'
    cmd /c "$dartCmd > `"$dartLog`" 2>&1"
    $rc = $LASTEXITCODE
    if ($null -eq $rc) { $rc = 0 }
    if (Test-Path $dartLog) {
      Write-Host '--- dart log (tail) ---'
      Get-Content $dartLog -Tail 50 | ForEach-Object { Write-Host $_ }
    }
  } finally {
    $ErrorActionPreference = $prevEa
  }
  Log "dart exit=$rc"
}
finally {
  Log 'pktmon stop (always)'
  Invoke-PktMon -PktArgs @('stop') -IgnoreFail

  Log 'convert etl'
  try {
    Invoke-PktMon -PktArgs @('etl2pcap',$etl,'--out',$pcap) -IgnoreFail
    Invoke-PktMon -PktArgs @('etl2txt',$etl,'--out',$txt,'--verbose','--hex','--timestamp') -IgnoreFail
  } catch {
    Log "convert error: $_"
  }

  Log "PCAP=$pcap"
  Log "TXT=$txt"
  if (Test-Path $pcap) {
    Log "pcap bytes=$((Get-Item $pcap).Length)"
  }
  if (Test-Path $txt) {
    $lines = (Get-Content $txt | Measure-Object -Line).Lines
    Log "txt lines=$lines"
    Log '--- packet/RST lines (first 80) ---'
    Select-String -Path $txt -Pattern '数据包|Packet|RST|SYN|ACK|Flags|7878|192\.168\.42' |
      Select-Object -First 80 |
      ForEach-Object { Log $_.Line }
  }
  Log 'DONE — you can close this window'
}

exit $rc
