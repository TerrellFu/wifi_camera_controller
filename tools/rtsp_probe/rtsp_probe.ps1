# RTSP Capability Probe — wraps ffprobe (no Flutter dependency).
# Usage:
#   .\rtsp_probe.ps1
#   .\rtsp_probe.ps1 rtsp://192.168.42.1/live
#   .\rtsp_probe.ps1 -Url rtsp://xxx/live -Transport tcp

[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Url = 'rtsp://192.168.42.1/live',

    [ValidateSet('auto', 'tcp', 'udp')]
    [string]$Transport = 'auto',

    [int]$TimeoutSec = 10
)

$ErrorActionPreference = 'Stop'

function Write-Fail([string]$Message) {
    Write-Host $Message -ForegroundColor Red
    exit 1
}

function Find-Ffprobe {
    $cmd = Get-Command ffprobe -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $candidates = @(
        "$env:ProgramFiles\ffmpeg\bin\ffprobe.exe",
        "${env:ProgramFiles(x86)}\ffmpeg\bin\ffprobe.exe",
        "$env:LOCALAPPDATA\Microsoft\WinGet\Links\ffprobe.exe",
        "$env:USERPROFILE\scoop\shims\ffprobe.exe",
        "$env:USERPROFILE\ffmpeg\bin\ffprobe.exe"
    )
    foreach ($path in $candidates) {
        if (Test-Path -LiteralPath $path) { return $path }
    }
    return $null
}

function Find-Ffmpeg {
    $cmd = Get-Command ffmpeg -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $ffprobePath = Find-Ffprobe
    if ($ffprobePath) {
        $sibling = Join-Path (Split-Path -Parent $ffprobePath) 'ffmpeg.exe'
        if (Test-Path -LiteralPath $sibling) { return $sibling }
    }
    return $null
}

function Invoke-FfprobeJson {
    param(
        [string]$Ffprobe,
        [string]$RtspUrl,
        [string]$RtspTransport,
        [int]$TimeoutSeconds
    )

    # FFmpeg RTSP timeout is microseconds on many builds.
    $timeoutUs = [Math]::Max(1, $TimeoutSeconds) * 1000000

    $args = @(
        '-v', 'error',
        '-rtsp_transport', $RtspTransport,
        '-timeout', "$timeoutUs",
        '-show_streams',
        '-show_format',
        '-print_format', 'json',
        $RtspUrl
    )

    $stdoutFile = [System.IO.Path]::GetTempFileName()
    $stderrFile = [System.IO.Path]::GetTempFileName()
    try {
        $proc = Start-Process -FilePath $Ffprobe `
            -ArgumentList $args `
            -NoNewWindow `
            -Wait `
            -PassThru `
            -RedirectStandardOutput $stdoutFile `
            -RedirectStandardError $stderrFile

        $stdout = Get-Content -LiteralPath $stdoutFile -Raw -ErrorAction SilentlyContinue
        $stderr = Get-Content -LiteralPath $stderrFile -Raw -ErrorAction SilentlyContinue

        return [pscustomobject]@{
            ExitCode = $proc.ExitCode
            Stdout   = if ($stdout) { $stdout.Trim() } else { '' }
            Stderr   = if ($stderr) { $stderr.Trim() } else { '' }
        }
    }
    finally {
        Remove-Item -LiteralPath $stdoutFile, $stderrFile -Force -ErrorAction SilentlyContinue
    }
}

function Measure-FirstFrameLatencyMs {
    param(
        [string]$Ffmpeg,
        [string]$RtspUrl,
        [string]$RtspTransport,
        [int]$TimeoutSeconds
    )

    if (-not $Ffmpeg) { return $null }

    $timeoutUs = [Math]::Max(1, $TimeoutSeconds) * 1000000
    $args = @(
        '-hide_banner',
        '-loglevel', 'error',
        '-rtsp_transport', $RtspTransport,
        '-timeout', "$timeoutUs",
        '-i', $RtspUrl,
        '-frames:v', '1',
        '-an',
        '-f', 'null',
        '-'
    )

    $stdoutFile = [System.IO.Path]::GetTempFileName()
    $stderrFile = [System.IO.Path]::GetTempFileName()
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $proc = Start-Process -FilePath $Ffmpeg `
            -ArgumentList $args `
            -NoNewWindow `
            -Wait `
            -PassThru `
            -RedirectStandardError $stderrFile `
            -RedirectStandardOutput $stdoutFile
        $sw.Stop()

        if ($proc.ExitCode -ne 0) { return $null }
        return [int]$sw.ElapsedMilliseconds
    }
    catch {
        return $null
    }
    finally {
        Remove-Item -LiteralPath $stdoutFile, $stderrFile -Force -ErrorAction SilentlyContinue
    }
}

function Format-Fps($stream) {
    $candidates = @($stream.avg_frame_rate, $stream.r_frame_rate)
    foreach ($rate in $candidates) {
        if (-not $rate -or $rate -eq '0/0') { continue }
        if ($rate -match '^(\d+)/(\d+)$') {
            $num = [double]$Matches[1]
            $den = [double]$Matches[2]
            if ($den -eq 0) { continue }
            $fps = $num / $den
            if ($fps -le 0) { continue }
            if ([Math]::Abs($fps - [Math]::Round($fps)) -lt 0.05) {
                return [string][int][Math]::Round($fps)
            }
            return ('{0:0.##}' -f $fps)
        }
        return "$rate"
    }
    return 'unknown'
}

function Format-Codec([string]$name) {
    if (-not $name) { return 'unknown' }
    return $name.ToUpperInvariant()
}

# ---- main ----

$ffprobe = Find-Ffprobe
if (-not $ffprobe) {
    Write-Host ''
    Write-Host 'RTSP Probe Error' -ForegroundColor Red
    Write-Host '================='
    Write-Host ''
    Write-Host 'ffprobe was not found on this system.'
    Write-Host ''
    Write-Host 'Install FFmpeg (includes ffprobe), then re-run this tool.'
    Write-Host ''
    Write-Host 'Windows options:'
    Write-Host '  1) winget install Gyan.FFmpeg'
    Write-Host '  2) choco install ffmpeg'
    Write-Host '  3) Download from https://ffmpeg.org/download.html'
    Write-Host '     and add the bin folder to PATH.'
    Write-Host ''
    Write-Host 'Verify:'
    Write-Host '  ffprobe -version'
    Write-Host ''
    exit 1
}

$ffmpeg = Find-Ffmpeg

$transports = @()
switch ($Transport) {
    'tcp' { $transports = @('tcp') }
    'udp' { $transports = @('udp') }
    default { $transports = @('tcp', 'udp') }
}

$probe = $null
$usedTransport = $null
$lastError = ''

foreach ($t in $transports) {
    Write-Host "Probing ($t): $Url ..." -ForegroundColor DarkGray
    $result = Invoke-FfprobeJson -Ffprobe $ffprobe -RtspUrl $Url -RtspTransport $t -TimeoutSeconds $TimeoutSec
    if ($result.ExitCode -eq 0 -and $result.Stdout) {
        try {
            $probe = $result.Stdout | ConvertFrom-Json
            $usedTransport = $t
            break
        }
        catch {
            $lastError = "Failed to parse ffprobe JSON ($t)."
        }
    }
    else {
        $lastError = if ($result.Stderr) { $result.Stderr } else { "ffprobe exit $($result.ExitCode) ($t)" }
    }
}

if (-not $probe) {
    Write-Host ''
    Write-Host 'RTSP Probe Result'
    Write-Host '================='
    Write-Host ''
    Write-Host 'URL:'
    Write-Host $Url
    Write-Host ''
    Write-Host 'Connection:'
    Write-Host 'FAILED'
    Write-Host ''
    Write-Host 'Detail:'
    Write-Host $lastError
    Write-Host ''
    Write-Host 'Hints:'
    Write-Host '  - PC WiFi must join Camera-X1 AP (192.168.42.x)'
    Write-Host '  - Confirm URL: rtsp://192.168.42.1/live'
    Write-Host '  - Camera must be powered on'
    Write-Host ''
    exit 2
}

$video = @($probe.streams | Where-Object { $_.codec_type -eq 'video' }) | Select-Object -First 1
$audio = @($probe.streams | Where-Object { $_.codec_type -eq 'audio' }) | Select-Object -First 1

$codec = if ($video) { Format-Codec $video.codec_name } else { 'none' }
$width = if ($video -and $video.width) { $video.width } else { '?' }
$height = if ($video -and $video.height) { $video.height } else { '?' }
$resolution = if ($video) { "${width}x${height}" } else { 'none' }
$fps = if ($video) { Format-Fps $video } else { 'n/a' }
$pixFmt = if ($video -and $video.pix_fmt) { $video.pix_fmt } else { 'unknown' }
$audioLabel = if ($audio) { Format-Codec $audio.codec_name } else { 'None' }

$latencyMs = Measure-FirstFrameLatencyMs `
    -Ffmpeg $ffmpeg `
    -RtspUrl $Url `
    -RtspTransport $usedTransport `
    -TimeoutSeconds $TimeoutSec

$latencyLabel = if ($null -ne $latencyMs) { "$latencyMs ms" } else { 'n/a (ffmpeg missing or frame grab failed)' }

Write-Host ''
Write-Host 'RTSP Probe Result'
Write-Host '================='
Write-Host ''
Write-Host 'URL:'
Write-Host $Url
Write-Host ''
Write-Host 'Connection:'
Write-Host 'OK'
Write-Host ''
Write-Host 'Video:'
Write-Host ''
Write-Host 'Codec:'
Write-Host $codec
Write-Host ''
Write-Host 'Resolution:'
Write-Host $resolution
Write-Host ''
Write-Host 'FPS:'
Write-Host $fps
Write-Host ''
Write-Host 'Pixel Format:'
Write-Host $pixFmt
Write-Host ''
Write-Host 'Audio:'
Write-Host ''
Write-Host $audioLabel
Write-Host ''
Write-Host 'Transport:'
Write-Host ''
Write-Host $usedTransport.ToUpperInvariant()
Write-Host ''
Write-Host 'First frame latency:'
Write-Host $latencyLabel
Write-Host ''

exit 0
