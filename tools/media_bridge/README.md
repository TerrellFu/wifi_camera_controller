# Web Media Bridge (Windows runtime)

Independent process: **Camera-X1 RTSP → WebRTC** for Chrome **Web Phone Shell**.

Not part of Flutter. Not Camera Bridge (control TCP JSON).

## Scheme

**MediaMTX** pulls:

```text
rtsp://192.168.42.1/live
```

and publishes **WebRTC** for the browser.

| Port | Role |
|------|------|
| `8889` | MediaMTX WebRTC / WHEP (`/live/whep`) |
| `8090` | Status API + autoplay player (`GET /status`, `GET /live`, `POST /rtsp/stop|start`) |
| `9997` | MediaMTX API |

Flutter embeds `http://127.0.0.1:8090/live` (muted autoplay WHEP player), not the MediaMTX stock page (stock page often stays black due to Chrome autoplay).

Android still uses native RTSP (`RtspVideoPlayerAdapter`) — unchanged.

## Prerequisites

1. PC Wi‑Fi joined to **Camera-X1 AP** (`192.168.42.x`).
2. First run downloads MediaMTX into `tools/media_bridge/bin/` (needs network once).
3. Camera powered on.

## Start

From repo root:

```bat
tools\media_bridge\start_media_bridge.bat
```

Or:

```powershell
powershell -ExecutionPolicy Bypass -File tools\media_bridge\start_media_bridge.ps1
```

Then:

```bat
flutter run -d chrome
```

Open **Live View** (tap camera image on Home).

## Config

`media_bridge_config.yml`:

```yaml
input:
  rtsp_url: "rtsp://192.168.42.1/live"
  rtsp_transport: "tcp"

output:
  host: "127.0.0.1"
  status_port: 8090
  webrtc_port: 8889
  path: "live"
```

`start_media_bridge.ps1` regenerates `mediamtx.yml` from this file.

## Status API

```http
GET http://127.0.0.1:8090/status
```

Example:

```json
{
  "status": "running",
  "available": true,
  "detail": "webrtc_listening",
  "webrtc_url": "http://127.0.0.1:8889/live",
  "rtsp_input": "rtsp://192.168.42.1/live"
}
```

- `status`: `running` | `stopped`
- `available`: bridge can serve WebRTC to Chrome

## Flutter wiring

| Constant | Value |
|----------|--------|
| `VideoConfig.liveRtspUrl` | Camera RTSP |
| `VideoConfig.webStreamUrl` | `http://127.0.0.1:8090/live` (WHEP player) |
| `VideoConfig.mediaBridgeStatusUrl` | `http://127.0.0.1:8090/status` |

`WebVideoPlayerAdapter` states: `waiting_bridge` → `bridge_ready` → `playing`.

## Stop

Close the minimized MediaMTX / status PowerShell windows, or end `mediamtx.exe` in Task Manager.

## Why MediaMTX + WebRTC

- Chrome cannot play RTSP.
- WebRTC keeps Live View latency low vs HLS.
- Single Windows binary; no Flutter coupling.
- Control plane Camera Bridge stays untouched.
