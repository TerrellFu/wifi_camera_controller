import '../app/app_dependencies.dart';
import '../services/bridge_camera_event_service.dart';
import '../services/bridge_camera_service.dart';

/// Flutter Web: HTTP → Windows Camera Bridge → TCP.
void configureControlPlane() {
  AppDependencies.configure(
    cameraService: BridgeCameraService(),
    cameraEventService: BridgeCameraEventService(),
  );
}
