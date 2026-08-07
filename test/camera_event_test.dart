import 'package:flutter_test/flutter_test.dart';

import 'package:wifi_camera_controller/events/camera_event_parser.dart';
import 'package:wifi_camera_controller/events/camera_event_type.dart';
import 'package:wifi_camera_controller/state/camera_event_manager.dart';

void main() {
  group('CameraEventParser', () {
    test('starting_video_record → recordStarting', () {
      final event = CameraEventParser.tryParse({
        'msg_id': 7,
        'type': 'starting_video_record',
      });

      expect(event, isNotNull);
      expect(event!.type, CameraEventType.recordStarting);
      expect(event.msgId, 7);
      expect(event.param, isNull);
    });

    test('video_record_complete → recordComplete with param', () {
      final event = CameraEventParser.tryParse({
        'msg_id': 7,
        'type': 'video_record_complete',
        'param': 'file.mp4',
      });

      expect(event, isNotNull);
      expect(event!.type, CameraEventType.recordComplete);
      expect(event.msgId, 7);
      expect(event.param, 'file.mp4');
    });

    test('command response with rval is not a notification', () {
      final event = CameraEventParser.tryParse({
        'msg_id': 11,
        'rval': 0,
        'battery_level': 3,
      });
      expect(event, isNull);
    });
  });

  group('CameraEventManager', () {
    test('handleMessage stores and streams events', () async {
      final manager = CameraEventManager();
      final seen = <CameraEventType>[];
      final sub = manager.events.listen((e) => seen.add(e.type));

      manager.handleMessage({
        'msg_id': 7,
        'type': 'starting_video_record',
      });
      manager.handleMessage({
        'msg_id': 7,
        'type': 'video_record_complete',
        'param': 'file.mp4',
      });

      await Future<void>.delayed(Duration.zero);
      expect(seen, [
        CameraEventType.recordStarting,
        CameraEventType.recordComplete,
      ]);
      expect(manager.lastEvent?.type, CameraEventType.recordComplete);
      expect(manager.recentEvents.length, 2);

      await sub.cancel();
      manager.dispose();
    });
  });
}
