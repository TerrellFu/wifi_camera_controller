/// Global connection lifecycle for [CameraStatusManager].
///
/// Separate from [CameraConnectionStatus] on [CameraModel] (UI/model enum).
enum CameraConnectionState {
  disconnected,
  connecting,
  connected,
  error,
}
