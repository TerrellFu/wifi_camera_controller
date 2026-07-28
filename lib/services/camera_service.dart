import '../models/camera_model.dart';
import '../models/setting_model.dart';
import '../models/video_model.dart';

/// Capability contract for camera communication.
///
/// Implementations must not leak transport details (HTTP / Socket / WiFi / RTSP)
/// into this interface — those belong in future concrete services.
abstract class CameraService {
  Future<bool> connect();

  Future<void> disconnect();

  Future<CameraModel> getStatus();

  Future<List<VideoFolder>> getVideos();

  Future<List<SettingModel>> getSettings();

  Future<void> setSetting(String key, dynamic value);

  Future<void> startRecord();

  Future<void> stopRecord();

  Future<void> moveUp();

  Future<void> moveDown();

  Future<void> moveLeft();

  Future<void> moveRight();

  Future<void> zoomIn();

  Future<void> zoomOut();
}
