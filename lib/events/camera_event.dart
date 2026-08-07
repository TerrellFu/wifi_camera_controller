import 'camera_event_type.dart';

/// Parsed Camera-X1 async notification (not a command response).
class CameraEvent {
  const CameraEvent({
    required this.msgId,
    required this.type,
    this.param,
    this.rawType = '',
  });

  final int msgId;

  /// Mapped event kind — Features use this, not raw JSON.
  final CameraEventType type;

  /// Original `type` string from the camera (for logs / unknown).
  final String rawType;

  final dynamic param;

  @override
  String toString() =>
      'CameraEvent(msgId=$msgId, type=$type, rawType=$rawType, param=$param)';
}
