/// Mock media timing / display params (Chrome UI).
///
/// Real RTSP / WebRTC latency comes from the camera or Media Bridge.
/// Keep these short so Chrome does not wait on fake delays before WebRTC.
class MockVideoConfig {
  MockVideoConfig._();

  /// Milliseconds: idle → connecting (0 = instant; real wait is WebRTC).
  static const int connectDelayMs = 0;

  /// Milliseconds: buffering → playing (0 = instant).
  static const int firstFrameDelayMs = 0;

  static const String resolutionLabel = '720P';
  static const int fps = 15;
  static const String cameraTitle = 'Camera-X1';
}
