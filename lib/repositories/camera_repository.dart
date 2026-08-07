import '../models/adjust_direction.dart';
import '../models/camera_model.dart';
import '../models/camera_status.dart';
import '../models/setting_model.dart';
import '../models/video_download.dart';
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

  Future<CameraStatus?> getCameraStatus() => _service.getCameraStatus();

  Future<void> enterPlayback() => _service.enterPlayback();

  Future<void> exitPlayback() => _service.exitPlayback();

  Future<List<VideoFolder>> getPlaybackIndex({
    int? offset,
    int? limit,
    double? viewportWidth,
    double? viewportHeight,
  }) =>
      _service.getPlaybackIndex(
        offset: offset,
        limit: limit,
        viewportWidth: viewportWidth,
        viewportHeight: viewportHeight,
      );

  Future<List<VideoFolder>> getVideos({
    int? limit,
    double? viewportWidth,
    double? viewportHeight,
  }) =>
      _service.getVideos(
        limit: limit,
        viewportWidth: viewportWidth,
        viewportHeight: viewportHeight,
      );

  Future<String?> getVideoThumbnail(String remotePath) =>
      _service.getVideoThumbnail(remotePath);

  Future<VideoCellMedia?> getVideoCellMedia(String remotePath) =>
      _service.getVideoCellMedia(remotePath);

  Future<VideoDownloadStatus> startVideoDownload(String remotePath) =>
      _service.startVideoDownload(remotePath);

  Future<VideoDownloadStatus> getVideoDownloadStatus(String jobId) =>
      _service.getVideoDownloadStatus(jobId);

  Future<void> deleteVideo(String remotePath) =>
      _service.deleteVideo(remotePath);

  Future<List<SettingModel>> getSettings() => _service.getSettings();

  Future<void> setSetting(String key, dynamic value) {
    return _service.setSetting(key, value);
  }

  Future<void> startRecord() async {
    await _service.startRecord();
    _recording = true;
  }

  Future<String?> stopRecord() async {
    final path = await _service.stopRecord();
    _recording = false;
    return path;
  }

  Future<void> adjustStep(AdjustDirection direction) async {
    await _service.adjustStep(direction);
    switch (direction) {
      case AdjustDirection.left:
        _offsetX = (_offsetX - 5).clamp(-50, 50);
      case AdjustDirection.right:
        _offsetX = (_offsetX + 5).clamp(-50, 50);
      case AdjustDirection.up:
        _offsetY = (_offsetY - 5).clamp(-50, 50);
      case AdjustDirection.down:
        _offsetY = (_offsetY + 5).clamp(-50, 50);
    }
  }

  Future<void> adjustContinuousStart(AdjustDirection direction) =>
      _service.adjustContinuousStart(direction);

  Future<void> adjustContinuousStop() => _service.adjustContinuousStop();

  Future<void> exitWindowAdjust() => _service.exitWindowAdjust();

  Future<void> zoomIn() async {
    await _service.zoomIn();
    _zoom = (_zoom + 0.1).clamp(1.0, 3.0);
  }

  Future<void> zoomOut() async {
    await _service.zoomOut();
    _zoom = (_zoom - 0.1).clamp(1.0, 3.0);
  }
}
