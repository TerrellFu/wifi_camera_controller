# RTSP Probe (Windows)

Independent tool to inspect Camera-X1 live RTSP without touching the Flutter app.

Default URL:

```text
rtsp://192.168.42.1/live
```

## Requirements

Install **FFmpeg** so `ffprobe` is on `PATH` (optionally also `ffmpeg` for first-frame latency).

### Install FFmpeg on Windows

**Option A — winget**

```bat
winget install Gyan.FFmpeg
```

Close and reopen the terminal, then verify:

```bat
ffprobe -version
```

**Option B — Chocolatey**

```bat
choco install ffmpeg
```

**Option C — Manual**

1. Download a Windows build from https://ffmpeg.org/download.html  
2. Extract and add the `bin` folder (contains `ffprobe.exe`) to PATH  
3. Verify with `ffprobe -version`

## Run

From repo root:

```bat
tools\rtsp_probe\rtsp_probe.bat
```

Or from this folder:

```bat
rtsp_probe.bat
```

Override URL:

```bat
rtsp_probe.bat rtsp://192.168.42.1/live
```

Optional PowerShell flags:

```bat
powershell -NoProfile -ExecutionPolicy Bypass -File rtsp_probe.ps1 -Url rtsp://192.168.42.1/live -Transport tcp
```

`-Transport` values: `auto` (default, tries TCP then UDP), `tcp`, `udp`.

## Before probing

1. Connect the PC Wi‑Fi to the **Camera-X1 AP**.
2. Confirm the PC has an address like `192.168.42.x` (not `.1`).
3. Camera powered on.

## Example success output

```text
RTSP Probe Result
=================

URL:
rtsp://192.168.42.1/live

Connection:
OK

Video:

Codec:
H264

Resolution:
1920x1080

FPS:
30

Pixel Format:
yuv420p

Audio:

None

Transport:

TCP

First frame latency:
320 ms
```

## If ffprobe is missing

The tool exits with a clear install hint and does not call into the Flutter project.

## Notes

- No Flutter / Dart dependency.
- Does not modify Control Plane or Media Plane app code.
- Uses `ffprobe` for stream metadata; uses `ffmpeg` (if present) only to measure first-frame latency.
