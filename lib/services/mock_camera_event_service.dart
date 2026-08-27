import 'dart:async';

import '../events/camera_event.dart';
import '../events/camera_event_parser.dart';
import '../events/camera_event_type.dart';
import 'camera_event_service.dart';

/// Chrome / offline event source — injects simulated notifications.
class MockCameraEventService implements CameraEventService {
  final StreamController<CameraEvent> _controller =
      StreamController<CameraEvent>.broadcast();

  @override
  Stream<CameraEvent> get events => _controller.stream;

  @override
  Future<void> start() async {}

  @override
  Future<void> stop() async {}

  /// Push a pre-built event (test helpers).
  void emit(CameraEvent event) {
    if (_controller.isClosed) return;
    _controller.add(event);
  }

  /// Simulate record-start notification.
  void emitRecordStarting({int msgId = 7}) {
    emit(
      CameraEvent(
        msgId: msgId,
        type: CameraEventType.recordStarting,
        rawType: 'starting_video_record',
      ),
    );
  }

  /// Simulate record-complete notification.
  void emitRecordComplete({
    int msgId = 7,
    String param = r'C:\VIDEOS\SHOT0001.MP4',
  }) {
    emit(
      CameraEvent(
        msgId: msgId,
        type: CameraEventType.recordComplete,
        rawType: 'video_record_complete',
        param: param,
      ),
    );
  }

  /// Parse and emit from a raw JSON map (same path as Bridge).
  void emitRaw(Map<String, dynamic> json) {
    final event = CameraEventParser.tryParse(json);
    if (event != null) emit(event);
  }

  @override
  void dispose() {
    _controller.close();
  }
}
