# WiFi Camera Controller

Flutter app for controlling Camera-X1 over WiFi.

Current stage: **V0.3 Architecture Preparation** (UI prototype + Mock service).

## Run (Web Preview)

```bash
flutter pub get
flutter run -d chrome
```

## Architecture

```
UI (pages/widgets)
  → CameraRepository
    → CameraService
      → MockCameraService
```
