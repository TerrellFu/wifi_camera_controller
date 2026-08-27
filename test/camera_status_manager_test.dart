import 'package:flutter_test/flutter_test.dart';
import 'package:wifi_camera_controller/models/camera_status.dart';
import 'package:wifi_camera_controller/repositories/camera_repository.dart';
import 'package:wifi_camera_controller/services/mock_camera_service.dart';
import 'package:wifi_camera_controller/state/camera_event_manager.dart';
import 'package:wifi_camera_controller/state/camera_status_manager.dart';

void main() {
  test('battery_change updates status via notifyListeners only', () {
    final repo = CameraRepository(MockCameraService());
    final events = CameraEventManager();
    final manager = CameraStatusManager(repo, eventManager: events);

    manager.applyStatus(
      const CameraStatus(
        brand: 'X',
        model: '1',
        fwVersion: '1',
        batteryLevel: 2,
        totalStorage: 1,
        freeStorage: 1,
        usbConnected: 0,
        chargingStatus: 0,
      ),
    );

    var notified = 0;
    manager.addListener(() => notified++);

    events.handleMessage({
      'msg_id': 7,
      'type': 'battery_change',
      'param': '5',
    });

    expect(manager.status?.batteryLevel, 5);
    expect(notified, greaterThanOrEqualTo(1));

    manager.dispose();
    events.dispose();
  });
}
