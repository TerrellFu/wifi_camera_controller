import 'package:flutter_test/flutter_test.dart';

import 'package:wifi_camera_controller/events/camera_event_parser.dart';
import 'package:wifi_camera_controller/events/camera_event_type.dart';
import 'package:wifi_camera_controller/models/camera_status.dart';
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

    test('state_change → stateChange with idle/prerecording/recording', () {
      final idle = CameraEventParser.tryParse({
        'msg_id': 7,
        'type': 'state_change',
        'param': 'idle',
      });
      expect(idle, isNotNull);
      expect(idle!.type, CameraEventType.stateChange);
      expect(idle.param, 'idle');

      final pre = CameraEventParser.tryParse({
        'msg_id': 7,
        'type': 'state_change',
        'param': 'prerecording',
      });
      expect(pre, isNotNull);
      expect(pre!.type, CameraEventType.stateChange);
      expect(pre.param, 'prerecording');

      final recording = CameraEventParser.tryParse({
        'msg_id': 7,
        'type': 'state_change',
        'param': 'recording',
      });
      expect(recording, isNotNull);
      expect(recording!.type, CameraEventType.stateChange);
      expect(recording.param, 'recording');
    });

    test('battery_change → batteryChange with level param', () {
      final event = CameraEventParser.tryParse({
        'msg_id': 7,
        'type': 'battery_change',
        'param': '4',
      });
      expect(event, isNotNull);
      expect(event!.type, CameraEventType.batteryChange);
      expect(event.msgId, 7);
      expect(event.param, '4');
    });

    test('battery_change with int param', () {
      final event = CameraEventParser.tryParse({
        'msg_id': 7,
        'type': 'battery_change',
        'param': 3,
      });
      expect(event, isNotNull);
      expect(event!.type, CameraEventType.batteryChange);
      expect(event.param, 3);
    });

    test('command response with rval is not a notification', () {
      final event = CameraEventParser.tryParse({
        'msg_id': 11,
        'rval': 0,
        'battery_level': 3,
        'camera_state': 'prerecording',
      });
      expect(event, isNull);
    });
  });

  group('CameraStatus.camera_state', () {
    test('fromJson reads camera_state', () {
      final status = CameraStatus.fromJson({
        'brand': 'X',
        'model': '1',
        'fw_ver': '1',
        'battery_level': 4,
        'total_storage': 1,
        'free_storage': 1,
        'usb_connect': 0,
        'charging_status': 0,
        'camera_state': 'prerecording',
      });
      expect(status.cameraState, 'prerecording');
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
