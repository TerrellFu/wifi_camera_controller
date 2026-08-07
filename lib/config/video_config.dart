/// Shared RTSP / media endpoints (media plane).
///
/// Independent of [CameraConfig] (control plane TCP / Bridge).
class VideoConfig {
  VideoConfig._();

  /// Camera-X1 live preview RTSP URL (Android native / Media Bridge input).
  static const String liveRtspUrl = 'rtsp://192.168.42.1/live';

  /// RTSP transport preferred by Camera-X1 (verified via rtsp_probe).
  /// Values: `tcp` | `udp`
  static const String rtspTransport = 'tcp';

  /// WHEP autoplay player page (status_server.ps1 → MediaMTX WebRTC).
  /// Use localhost (not 127.0.0.1) so Chrome Private Network Access matches Flutter web.
  static const String webStreamUrl = 'http://localhost:8090/live';

  /// Web Media Bridge health endpoint (Windows status_server.ps1).
  static const String mediaBridgeStatusUrl = 'http://localhost:8090/status';

  /// Detach MediaMTX RTSP pull from the camera.
  static const String mediaBridgeRtspStopUrl =
      'http://localhost:8090/rtsp/stop';

  /// Re-attach MediaMTX RTSP pull from the camera.
  static const String mediaBridgeRtspStartUrl =
      'http://localhost:8090/rtsp/start';
}
