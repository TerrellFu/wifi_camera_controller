# WiFi Camera Controller

Flutter app for controlling **Camera-X1** over WiFi (AP mode).

Current stage: **V0.6.9 Record Feature Integration**.

## Environments

### Chrome — Web Phone Shell

| Layer | What runs |
|-------|-----------|
| **UI** | Flutter Web inside a phone-frame shell (`WebPreviewHost`) |
| **Camera (control)** | **Real** Camera-X1 via Camera Bridge → TCP JSON `:7878` |
| **Media** | **Web Media Bridge** (RTSP → WebRTC) → `WebVideoPlayerAdapter` |

```bash
# 1) PC Wi‑Fi → Camera-X1 AP (192.168.42.x)
# 2) One command: Camera Bridge + Media Bridge + Chrome
chrome.cmd
# or:  fr.cmd
# or:  flutter_dev.bat -d chrome
```

> Plain `flutter run -d chrome` does **not** auto-start bridges. Use `chrome.cmd` / `fr.cmd`.

Media bridge: [`tools/media_bridge/README.md`](tools/media_bridge/README.md)

> **Web Phone Shell** means the Chrome phone chrome UI — not “mock camera”.  
> Connect / Status / Live View use the real device (media via bridge).

### Android — on-device TCP + native RTSP

| Layer | What runs |
|-------|-----------|
| **UI** | Flutter Android |
| **Camera (control)** | **On-device** `CameraTcpClient` (`ProtocolCameraService`) → `192.168.42.1:7878` |
| **Media** | `RtspVideoPlayerAdapter` + media_kit → `rtsp://192.168.42.1/live` |

No Camera Bridge on the phone. Join the camera Wi‑Fi AP in system settings, then:

```bash
flutter pub get
flutter devices
flutter run -d <android-device-id>
```

USB debugging must be on; phone and camera must share the camera AP (phone leaves PC Wi‑Fi).

## Architecture

```
Control Plane                              Media Plane
─────────────                              ───────────
Home / Connect / Status                    LivePreviewWidget
        │                                          │
CameraStatusManager                        CameraLiveManager
        │                                          │
CameraRepository                     VideoStreamManager / VideoPlayerManager
        │                                          │
CameraService / Bridge ────────────── Camera-X1 / Web Media Bridge
```

## Camera Event Infrastructure

Same TCP `:7878` carries commands, responses, and **async notifications**.
Features must not parse JSON — they consume [CameraEvent].

```
Camera-X1
    │ TCP 7878
CameraTcpClient
    │
Camera Bridge GET /events (SSE)
    │
CameraEventService (Bridge / Mock)
    │
CameraEventParser  →  CameraEvent
    │
CameraEventManager
    │ (future)
CameraFeatureController
```

| Piece | Role |
|-------|------|
| `CameraEvent` | `msgId` / `type` / `param` |
| `CameraEventType` | `recordStarting` / `recordComplete` / `unknown` |
| `CameraEventParser` | JSON Map → `CameraEvent` (notifications only) |
| `CameraEventManager` | `handleMessage`, `Stream<CameraEvent>`, recent list |
| Bridge `GET /events` | SSE of raw notification JSON |

Chrome test: Home → **Events** (`EventMockPage`).

## Record Feature

First **Stateful Feature** — commands via `CameraService`, state via `CameraEvent`.

```
RecordPage
    │ enterFeature / requestExit
CameraFeatureManager ──events──► RecordController.onCameraEvent
    │
    ├── LivePreviewWidget (shared)
    └── RecordControlWidget
```

State machine:

```
idle → starting → (recordStarting) → recording
                 → stopping → (recordComplete) → idle
```

Exit while recording: `stopRecord()` then wait for `recordComplete` (`waitForState`).

Home → **Record Feature**.

## Camera Live Session

Live preview is a **shared capability**, not only a page.

| Piece | Role |
|-------|------|
| `CameraLiveManager` | Session: `idle → starting → previewing → stopping` |
| `LivePreviewWidget` | Shared video UI |
| `LiveViewPage` | Test entry + Record chrome (overlay) |

## Camera Feature Framework

Pages only call `enterFeature` / `requestExit`.

| Type | Exit policy | Example |
|------|-------------|---------|
| Stateful | `waitForState` | Record |
| Transactional | `notifyAndExit` | Window Adjust |

### Window Adjust

Same shared live preview as Record (`LivePreviewWidget` / `CameraLiveManager`).

```
WindowAdjustPage
    │ enterFeature / requestExit
CameraFeatureManager ──► WindowAdjustController
    │
    ├── LivePreviewWidget (shared)
    └── WindowAdjustControlWidget (PTZ + zoom)
```

Enter: `Adjust:Enter`. Exit: `Adjust:Exit` first, then local preview UI teardown only (`notifyAndExit`).

Direction pad: tap → `Adjust:<Dir>`; hold → `Adjust_Continuous:<Dir>`; release → `Adjust_Continuous:Stop`.
Bridge: `POST /adjust` with `{ "param": "…" }`.

## RTSP (verified)

- URL: `rtsp://192.168.42.1/live`
- H264 / 1280×720 / 15 fps / TCP / no audio

## Quick commands

```bash
flutter pub get
flutter analyze
flutter test test/camera_event_test.dart
flutter run -d chrome
```
