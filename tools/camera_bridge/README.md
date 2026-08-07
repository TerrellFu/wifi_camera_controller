# Camera Bridge (Windows)

Local HTTP ↔ TCP JSON bridge so Flutter Web can talk to Camera-X1.

## Quick start (recommended)

From repo root:

```bat
chrome.cmd
```

or:

```bat
fr.cmd
flutter_dev.bat -d chrome
```

`chrome.cmd` / `fr.cmd` / `flutter_dev.bat` will:

1. Start **Camera Bridge** if `:8080` is down  
2. Start **Media Bridge** if `:8090` is down  
3. Run Flutter (default device: Chrome)

> Note: plain `flutter run` cannot auto-start bridges. Use `chrome.cmd` / `fr.cmd`.

For Camera AP (no Internet), `flutter_dev.bat` adds `--no-web-resources-cdn` automatically so CanvasKit/fonts load from the local Flutter SDK instead of Google CDN.

## Manual Bridge only

1. Connect PC WiFi to the **correct** Camera-X1 AP.
2. Confirm client IP is like `192.168.42.x` (not `.1`).
3. Double-click `start_bridge.bat`, or:

```bat
cd tools\camera_bridge
start_bridge.bat
```

Keep the Bridge window open. It listens on `http://localhost:8080`.

## APIs

| Method | Path | Action |
|--------|------|--------|
| POST | `/connect` | TCP connect + START_SESSION (`257`) + SET_CLIENT_INFO (`261`, App IP) |
| POST | `/disconnect` | STOP_SESSION (`msg_id` 258) + close TCP; clear thumb + download file cache |
| GET | `/session` | `{ connected, token }` session probe |
| GET | `/status` | **Legacy alias of `/session`** (no camera TCP) |
| GET | `/device-status` | Device status via TCP `msg_id` 11 → `{ success, data }` |
| POST | `/record/start` | Start record TCP `msg_id` 513 |
| POST | `/record/stop` | Stop record TCP `msg_id` 514 → `{ success, param? }` |
| POST | `/camera/clock` | Set camera clock TCP `msg_id` 2 — body `{ "param": "2026-08-06 17:42:33" }` |
| POST | `/adjust` | Window Adjust TCP `msg_id` 2053 — body `{ "param": "Adjust:Left" \| … }` |
| POST | `/playback/enter` | `FolderList_Enter` (`msg_id` 2055) |
| POST | `/playback/exit` | `FolderList_Exit` (`msg_id` 2055) |
| GET | `/playback/index` | **Light LS-only index** (no enter/info/thumb); `?vw&vh` / `?offset&limit` |
| GET | `/playback/videos` | LS + cached `1026`; prefer `/playback/index` for scrolling UI |
| GET | `/playback/thumb` | Thumb (`1025`); `?meta=1` also returns duration/resolution (file info `1026`) |
| POST | `/playback/download` | Start MP4 download (`1285` + `:8787`); body `{ "path": "..." }` → `{ job_id, ... }` |
| GET | `/playback/download?job_id=` | Poll download progress / completion |
| GET | `/playback/media?job_id=` | Stream downloaded MP4 (Range supported) for playback |
| POST | `/playback/delete` | Delete file (`1281`); camera drops empty folder itself — no `2056` follow-up; body `{ "path": "..." }` |
| POST | `/playback/delete_folder` | Delete entire folder (`2056`); body `{ "path": "..." }` |
| GET | `/playback/bench` | Timing probe: info (`1026`) + thumb + base64 for newest N videos (`?count=12`) |
| GET | `/events` | SSE stream of Camera async notifications (`type` JSON) |

### Playback timing bench

Measure **file info**, **thumb fetch**, and (optionally) **Flutter JPEG decode** for optimization baselines.

1. Connect PC WiFi to Camera AP.
2. HTTP path (Bridge stays running):

```bat
cd tools\camera_bridge
bench_playback.bat 12
```

3. Direct TCP path (stop Bridge first — exclusive `:7878`):

```bat
cd tools\camera_bridge
dart run bin/bench_playback.dart --count 12
```

4. Flutter decode (same codec as `Image.memory`), after step 3 wrote `bench_out/*.jpg`:

```bat
cd ..\..
flutter test test/bench_jpeg_decode_test.dart
```

Reports include avg / p50 / p95 / min / max (ms). JSON is written under `tools/camera_bridge/bench_out/`.

### Window Adjust `param` values

| Gesture | `param` |
|---------|---------|
| Tap Left / Right / Up / Down | `Adjust:Left` (etc.) |
| Hold direction | `Adjust_Continuous:Left` (etc.) |
| Release after hold | `Adjust_Continuous:Stop` |
| Leave Feature | `Exit_Adjust:` |

## Expected Bridge log

```text
Camera Bridge Started
TCP Connecting:
192.168.42.1:7878
Sending:
{"token":0,"msg_id":257}
Received:
{ "rval": 0, "msg_id": 257, "param": ... }
Session Started
Token:
...
Sending:
{"token":...,"msg_id":261,"type":"TCP","param":"192.168.42.x"}
Received:
{ "rval": 0, "msg_id": 261 }
Client Info Registered: 192.168.42.x
```
