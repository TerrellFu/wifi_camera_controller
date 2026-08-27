import '../events/camera_event.dart';

/// Source of parsed Camera async notifications.
abstract class CameraEventService {
  Stream<CameraEvent> get events;

  /// Optional start of a remote listener (SSE / WebSocket). No-op for Mock.
  Future<void> start() async {}

  /// Optional stop of a remote listener.
  Future<void> stop() async {}

  /// Release controllers / subscriptions. Default no-op.
  void dispose() {}
}
