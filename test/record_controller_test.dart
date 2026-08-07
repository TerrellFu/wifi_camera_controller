import 'package:flutter_test/flutter_test.dart';

import 'package:wifi_camera_controller/events/camera_event.dart';
import 'package:wifi_camera_controller/events/camera_event_type.dart';
import 'package:wifi_camera_controller/features/record/record_controller.dart';
import 'package:wifi_camera_controller/features/record/record_state.dart';
import 'package:wifi_camera_controller/services/mock_camera_event_service.dart';
import 'package:wifi_camera_controller/services/mock_camera_service.dart';

void main() {
  test('RecordController start/stop driven by CameraEvent', () async {
    final camera = MockCameraService();
    // No mockEventService → no auto-simulate; inject events manually.
    final controller = RecordController(cameraService: camera);

    expect(controller.recordState, RecordState.idle);

    final startFuture = controller.startRecord();
    expect(controller.recordState, RecordState.starting);
    await startFuture;
    expect(controller.recordState, RecordState.starting);

    controller.onCameraEvent(
      const CameraEvent(
        msgId: 7,
        type: CameraEventType.recordStarting,
        rawType: 'starting_video_record',
      ),
    );
    expect(controller.recordState, RecordState.recording);

    final stopFuture = controller.stopRecord();
    expect(controller.recordState, RecordState.stopping);
    await stopFuture;
    expect(controller.recordState, RecordState.stopping);

    controller.onCameraEvent(
      const CameraEvent(
        msgId: 7,
        type: CameraEventType.recordComplete,
        rawType: 'video_record_complete',
        param: 'file.mp4',
      ),
    );
    expect(controller.recordState, RecordState.idle);
    expect(controller.lastFilePath, 'file.mp4');
  });

  test('cannot exit while recording until recordComplete', () async {
    final camera = MockCameraService();
    final controller = RecordController(cameraService: camera);

    await controller.startRecord();
    controller.onCameraEvent(
      const CameraEvent(
        msgId: 7,
        type: CameraEventType.recordStarting,
        rawType: 'starting_video_record',
      ),
    );
    expect(controller.recordState, RecordState.recording);
    expect(await controller.canExit(), isFalse);

    final exitFuture = controller.exit();
    // exit() calls stopRecord → stopping
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(controller.recordState, RecordState.stopping);
    expect(await controller.canExit(), isFalse);

    controller.onCameraEvent(
      const CameraEvent(
        msgId: 7,
        type: CameraEventType.recordComplete,
        rawType: 'video_record_complete',
        param: 'file.mp4',
      ),
    );
    await exitFuture;
    expect(controller.recordState, RecordState.idle);
    expect(await controller.canExit(), isTrue);
  });

  test('mock event service auto-simulates starting/complete', () async {
    final camera = MockCameraService();
    final events = MockCameraEventService();
    final controller = RecordController(
      cameraService: camera,
      mockEventService: events,
    );

    // Wire service → controller like FeatureManager would.
    final sub = events.events.listen(controller.onCameraEvent);

    await controller.startRecord();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(controller.recordState, RecordState.recording);

    await controller.stopRecord();
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(controller.recordState, RecordState.idle);

    await sub.cancel();
    events.dispose();
  });
}
