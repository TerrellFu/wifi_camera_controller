import 'camera_event.dart';
import 'camera_event_type.dart';

/// Converts camera TCP/Bridge JSON maps into [CameraEvent]s.
///
/// Upper layers must not inspect JSON fields directly.
class CameraEventParser {
  CameraEventParser._();

  /// Returns a [CameraEvent] when [json] is an async notification; otherwise null.
  static CameraEvent? tryParse(Map<dynamic, dynamic> json) {
    if (!_isNotification(json)) return null;

    final msgId = _asInt(json['msg_id']) ?? _asInt(json['msgId']) ?? 0;
    final rawType = '${json['type'] ?? ''}';
    final param = json.containsKey('param') ? json['param'] : null;

    return CameraEvent(
      msgId: msgId,
      type: _mapType(rawType),
      rawType: rawType,
      param: param,
    );
  }

  /// Notifications carry a `type` string and typically no command `rval`.
  static bool _isNotification(Map<dynamic, dynamic> json) {
    final type = json['type'];
    if (type is! String || type.isEmpty) return false;
    if (json.containsKey('rval')) return false;
    return true;
  }

  static CameraEventType _mapType(String raw) {
    switch (raw) {
      case 'starting_video_record':
        return CameraEventType.recordStarting;
      case 'video_record_complete':
        return CameraEventType.recordComplete;
      case 'state_change':
        return CameraEventType.stateChange;
      case 'battery_change':
        return CameraEventType.batteryChange;
      case 'connection_lost':
        return CameraEventType.connectionLost;
      default:
        return CameraEventType.unknown;
    }
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('$value');
  }
}
