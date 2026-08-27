import '../app/app_dependencies.dart';
import '../services/protocol_camera_event_service.dart';
import '../services/protocol_camera_service.dart';

/// Android / desktop: own [CameraTcpClient] in-process (no Camera Bridge).
void configureControlPlane() {
  final camera = ProtocolCameraService();
  AppDependencies.configure(
    cameraService: camera,
    cameraEventService: ProtocolCameraEventService(camera.tcp),
  );
}
