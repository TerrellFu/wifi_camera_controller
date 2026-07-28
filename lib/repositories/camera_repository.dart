import '../models/camera_model.dart';
import '../models/setting_model.dart';
import '../models/video_model.dart';
import '../services/camera_service.dart';

/// UI-facing data entry point.
///
/// Pages depend on this repository only — never on [MockCameraService] directly.
class CameraRepository {
  CameraRepository(this._service);

  final CameraService _service;

  bool _recording = false;
  int _offsetX = 0;
  int _offsetY = 0;
  double _zoom = 1.0;

  bool get isRecording => _recording;
  int get offsetX => _offsetX;
  int get offsetY => _offsetY;
  double get zoom => _zoom;

  Future<bool> connect() => _service.connect();

  Future<void> disconnect() async {
    await _service.disconnect();
    _recording = false;
  }

  Future<CameraModel> getStatus() => _service.getStatus();

  Future<List<VideoFolder>> getVideos() => _service.getVideos();

  Future<List<SettingModel>> getSettings() => _service.getSettings();

  Future<void> setSetting(String key, dynamic value) {
    return _service.setSetting(key, value);
  }

  Future<void> startRecord() async {
    await _service.startRecord();
    _recording = true;
  }

  Future<void> stopRecord() async {
    await _service.stopRecord();
    _recording = false;
  }

  Future<void> moveUp() async {
    await _service.moveUp();
    _offsetY = (_offsetY - 5).clamp(-50, 50);
  }

  Future<void> moveDown() async {
    await _service.moveDown();
    _offsetY = (_offsetY + 5).clamp(-50, 50);
  }

  Future<void> moveLeft() async {
    await _service.moveLeft();
    _offsetX = (_offsetX - 5).clamp(-50, 50);
  }

  Future<void> moveRight() async {
    await _service.moveRight();
    _offsetX = (_offsetX + 5).clamp(-50, 50);
  }

  Future<void> zoomIn() async {
    await _service.zoomIn();
    _zoom = (_zoom + 0.1).clamp(1.0, 3.0);
  }

  Future<void> zoomOut() async {
    await _service.zoomOut();
    _zoom = (_zoom - 0.1).clamp(1.0, 3.0);
  }
}
