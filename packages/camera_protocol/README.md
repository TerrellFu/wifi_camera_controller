# camera_protocol

Shared **Camera-X1 TCP JSON** protocol for this repo.

| Import | Safe on Flutter Web? | Contents |
|--------|----------------------|----------|
| `package:camera_protocol/camera_protocol_config.dart` | Yes | msg_id / IP / Heart_Beat constants |
| `package:camera_protocol/camera_protocol_io.dart` | **No** (`dart:io`) | `CameraTcpClient`, playback, Heart_Beat timer, thumb server |

## Who uses what

- **Windows Camera Bridge** (`tools/camera_bridge`): HTTP shell → `camera_protocol_io`
- **Flutter Web**: HTTP to Bridge only; may import **config** for constants
- **Flutter Android / desktop**: `ProtocolCameraService` → `camera_protocol_io` (no Bridge)

## Heartbeat

`CameraSessionHeartBeat` sends `Heart_Beat:6000` (msg_id 2053) every 3s. Missing ACK → `onLost`.
