import '../models/adjust_direction.dart';
import '../models/camera_model.dart';
import '../models/camera_status.dart';
import '../models/setting_model.dart';
import '../models/video_download.dart';
import '../models/video_model.dart';
import '../models/wifi_connect_status.dart';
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

  Future<bool> connect({
    void Function(String message)? onProgress,
    String? cameraWifiSsid,
    String? cameraWifiPassword,
    int wifiPollAttempts = 30,
  }) =>
      _service.connect(
        onProgress: onProgress,
        cameraWifiSsid: cameraWifiSsid,
        cameraWifiPassword: cameraWifiPassword,
        wifiPollAttempts: wifiPollAttempts,
      );

  Future<void> disconnect() async {
    await _service.disconnect();
    _recording = false;
  }

  /// Local-only clear after Bridge SSE `connection_lost` (session already gone).
  void noteSessionLost() {
    _service.noteSessionLost();
    _recording = false;
  }

  Future<WifiConnectStatus> getWifiStatus() => _service.getWifiStatus();

  Future<WifiConnectStatus> reconnectWifi() => _service.reconnectWifi();

  Future<CameraModel> getStatus() => _service.getStatus();

  Future<CameraStatus?> getCameraStatus() => _service.getCameraStatus();

  Future<String?> enterPlayback() => _service.enterPlayback();

  Future<String?> exitPlayback() => _service.exitPlayback();

  Future<String?> ensurePrerecording() => _service.ensurePrerecording();

  Future<String?> getOperatingState() => _service.getOperatingState();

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

  Future<void> deleteFolder(String folderPath) =>
      _service.deleteFolder(folderPath);

  Future<void> enterSettings() => _service.enterSettings();

  Future<void> exitSettings() => _service.exitSettings();

  Future<List<SettingModel>> getSettings() => _service.getSettings();

  Future<List<String>> getSettingOptions(String key) =>
      _service.getSettingOptions(key);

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

  Future<void> enterWindowAdjust() => _service.enterWindowAdjust();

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
