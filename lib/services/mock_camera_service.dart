import 'dart:async';

import '../data/mock_video_catalog.dart';
import '../data/playback_memory_cache.dart';
import '../models/adjust_direction.dart';
import '../models/camera_model.dart';
import '../models/camera_status.dart';
import '../models/setting_model.dart';
import '../models/video_download.dart';
import '../models/video_model.dart';
import '../models/wifi_connect_status.dart';
import 'camera_service.dart';

class MockCameraService implements CameraService {
  CameraModel _camera = const CameraModel(
    id: 'camera-x1',
    name: 'Camera-X1',
    ip: '192.168.4.1',
    connectionStatus: CameraConnectionStatus.connected,
    battery: 85,
    storage: '64GB',
    wifiSignal: 'Strong',
    temperature: 32,
  );

  bool _recording = false;
  int _panX = 0;
  int _panY = 0;
  double _zoom = 1.0;
  String? _lastAdjustParam;
  bool _continuousActive = false;

  /// Settled live mode; Settings enter/exit briefly move through intermediates.
  String _cameraState = 'prerecording';

  @override
  bool? get playbackIndexListingComplete => true;

  /// Test hook — invoked once per [enterWindowAdjust] call.
  void Function()? onEnterWindowAdjust;

  /// Test hook — invoked once per [exitWindowAdjust] call.
  void Function()? onExitWindowAdjust;

  /// Test hook — raw camera notify (`state_change`, …) for ModeManager / SSE path.
  void Function(Map<String, dynamic> json)? onCameraNotify;

  String get mockCameraState => _cameraState;

  void _setCameraState(String state) {
    _cameraState = state;
    onCameraNotify?.call({
      'msg_id': 7,
      'type': 'state_change',
      'param': state,
    });
  }

  static const int _kbPerGb = 1024 * 1024;

  List<SettingModel> _settings = const [
    SettingModel(
      key: 'Target',
      name: 'Target',
      value: 'Clays',
      type: SettingType.choice,
      options: [
        'Clays',
        'Flying Birds',
        'Ground Game',
        'Paper Targets',
        'Shot Pattern Test',
      ],
    ),
    SettingModel(
      key: 'Shooting Device',
      name: 'Shooting Device',
      value: 'Shotgun       Over-and-Under',
      type: SettingType.choice,
      options: [
        'Shotgun       Over-and-Under',
        'Shotgun       Side-by-Side',
        'Rifle',
      ],
    ),
    SettingModel(
      key: 'Video Format',
      name: 'Video Format',
      value: '2.7k/120fps - Playback 1/3 Speed (Default)',
      type: SettingType.choice,
      options: [
        '2.7k/120fps - Playback 1/3 Speed (Default)',
        '1080p/60fps',
      ],
    ),
    SettingModel(
      key: 'Reticle',
      name: 'Reticle',
      value: 'Red Crosshair',
      type: SettingType.choice,
      options: ['Red Crosshair', 'None'],
    ),
    SettingModel(
      key: 'Date Stamp on Videos',
      name: 'Date Stamp on Videos',
      value: 'Logo Only',
      type: SettingType.choice,
      options: ['Logo Only', 'Date + Logo', 'Off'],
    ),
    SettingModel(
      key: 'Wake-Up Sensitivity',
      name: 'Wake-Up Sensitivity',
      value: 'Normal',
      type: SettingType.choice,
      options: ['Low', 'Normal', 'High'],
    ),
    SettingModel(
      key: 'Recoil Sensitivity',
      name: 'Recoil Sensitivity',
      value: 'Normal',
      type: SettingType.choice,
      options: ['Low', 'Normal', 'High'],
    ),
    SettingModel(
      key: 'Recording Time',
      name: 'Recording Time',
      value: 'Normal',
      type: SettingType.choice,
      options: ['Short', 'Normal', 'Long'],
    ),
    SettingModel(
      key: 'Playback Speed',
      name: 'Playback Speed',
      value: 'Normal',
      type: SettingType.choice,
      options: ['Slow', 'Normal', 'Fast'],
    ),
    SettingModel(
      key: 'Wi-Fi Frequency',
      name: 'Wi-Fi Frequency',
      value: '5G',
      type: SettingType.choice,
      options: ['2.4G', '5G'],
    ),
    SettingModel(
      key: 'Device Name',
      name: 'Device Name',
      value: 'Test',
      type: SettingType.text,
    ),
  ];

  static const List<VideoFolder> _videos = MockVideoCatalog.folders;

  @override
  Future<bool> connect({
    void Function(String message)? onProgress,
    String? cameraWifiSsid,
    String? cameraWifiPassword,
    int wifiPollAttempts = 30,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    _camera = _camera.copyWith(
      connectionStatus: CameraConnectionStatus.connected,
    );
    _mockOnCameraWifi = true;
    return true;
  }

  bool _mockOnCameraWifi = true;

  @override
  Future<WifiConnectStatus> getWifiStatus() async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    return WifiConnectStatus(
      platform: 'mock',
      currentSsid: _mockOnCameraWifi ? 'Mock-Camera-AP' : 'Other-WiFi',
      wifiConnected: true,
      onCameraWifi: _mockOnCameraWifi,
      cameraReachable: _mockOnCameraWifi,
      sessionConnected:
          _camera.connectionStatus == CameraConnectionStatus.connected,
      known: const KnownCameraInfo(
        ssid: 'Mock-Camera-AP',
        commandIp: '192.168.42.1',
        commandPort: 7878,
        displayName: 'Camera-X1',
      ),
    );
  }

  @override
  Future<WifiConnectStatus> reconnectWifi() async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    _mockOnCameraWifi = true;
    return getWifiStatus();
  }

  @override
  Future<void> disconnect() async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    noteSessionLost();
    _recording = false;
  }

  @override
  void noteSessionLost() {
    PlaybackMemoryCache.clear();
    _downloads.clear();
    _camera = _camera.copyWith(
      connectionStatus: CameraConnectionStatus.disconnected,
    );
  }

  @override
  Future<CameraModel> getStatus() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return _camera;
  }

  @override
  Future<CameraStatus?> getCameraStatus() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (!_camera.isConnected) return null;
    return CameraStatus(
      brand: 'Mock',
      model: 'Camera',
      fwVersion: 'MOCK:1.0',
      batteryLevel: 4,
      // Camera protocol uses KB.
      totalStorage: 64 * _kbPerGb,
      freeStorage: 32 * _kbPerGb,
      usbConnected: 0,
      chargingStatus: 0,
      cameraState: _cameraState,
    );
  }

  @override
  Future<String?> enterPlayback() async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    return 'idle';
  }

  @override
  Future<String?> exitPlayback() async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    return 'prerecording';
  }

  @override
  Future<String?> ensurePrerecording() async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    if (_cameraState != 'prerecording') {
      _setCameraState('prerecording');
    }
    return _cameraState;
  }

  @override
  Future<String?> getOperatingState() async => _cameraState;

  @override
  Future<List<VideoFolder>> getPlaybackIndex({
    int? offset,
    int? limit,
    double? viewportWidth,
    double? viewportHeight,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    return _sliceVideos(
      offset: offset,
      limit: limit ??
          ((viewportWidth != null && viewportHeight != null) ? 15 : null),
    );
  }

  @override
  Future<List<VideoFolder>> getVideos({
    int? limit,
    double? viewportWidth,
    double? viewportHeight,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    return _sliceVideos(
      limit: limit ??
          ((viewportWidth != null && viewportHeight != null) ? 15 : null),
    );
  }

  List<VideoFolder> _sliceVideos({int? offset, int? limit}) {
    final start = offset ?? 0;
    if (limit == null || limit <= 0) {
      if (start <= 0) return List<VideoFolder>.unmodifiable(_videos);
    }
    var skip = start;
    var remaining = limit ?? 1 << 30;
    final out = <VideoFolder>[];
    for (final folder in _videos) {
      if (remaining <= 0) break;
      final videos = folder.videos;
      if (skip >= videos.length) {
        skip -= videos.length;
        continue;
      }
      final slice = videos.skip(skip).take(remaining).toList();
      skip = 0;
      if (slice.isEmpty) continue;
      out.add(VideoFolder(date: folder.date, videos: slice));
      remaining -= slice.length;
    }
    return out;
  }

  @override
  Future<String?> getVideoThumbnail(String remotePath) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return null;
  }

  @override
  Future<VideoCellMedia?> getVideoCellMedia(String remotePath) async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    // Tiny 1x1 JPEG so progressive reveal can paint in mock mode.
    const pixel =
        '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAgGBgcGBQgHBwcJCQgKDBQNDAsLDBkS'
        'Ew8UHRofHh0aHBwgJC4nICIsIxwcKDcpLDAxNDQ0Hyc5PTgyPC4zNDL/2wBDAQkJ'
        'CQwLDBgNDRgyIRwhMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIyMjIy'
        'MjIyMjIyMjIyMjIyMjL/wAARCAABAAEDASIAAhEBAxEB/8QAFQABAQAAAAAAAAAA'
        'AAAAAAAAAv/EABQBAQAAAAAAAAAAAAAAAAAAAAD/xAAUEAEAAAAAAAAAAAAAAAAA'
        'AAAA/8QAFBEBAAAAAAAAAAAAAAAAAAAAAP/aAAwDAQACEQMRAD8AfwD/2Q==';
    final hash = remotePath.hashCode.abs();
    return VideoCellMedia(
      thumbnailBase64: pixel,
      durationSec: 12 + (hash % 180),
      resolution: '1920x1080',
      size: 1 << 20,
    );
  }

  final Map<String, _MockDownload> _downloads = {};

  @override
  Future<VideoDownloadStatus> startVideoDownload(String remotePath) async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    final existing = _downloads[remotePath];
    if (existing != null && !existing.failed) {
      return existing.toStatus();
    }
    final job = _MockDownload(
      jobId: 'mock_${_downloads.length}',
      remotePath: remotePath,
      total: 2 * 1024 * 1024,
      startedAt: DateTime.now(),
    );
    _downloads[remotePath] = job;
    unawaited(job.run());
    return job.toStatus();
  }

  @override
  Future<VideoDownloadStatus> getVideoDownloadStatus(String jobId) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    for (final job in _downloads.values) {
      if (job.jobId == jobId) return job.toStatus();
    }
    throw StateError('Unknown job_id');
  }

  @override
  Future<void> deleteVideo(String remotePath) async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    _downloads.remove(remotePath);
  }

  @override
  Future<void> deleteFolder(String folderPath) async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final prefix = folderPath.endsWith('/') ? folderPath : '$folderPath/';
    _downloads.removeWhere((path, _) => path.startsWith(prefix));
  }

  @override
  Future<void> enterSettings() async {
    // Menu mode — not safe for Record until exit settles.
    await Future<void>.delayed(const Duration(milliseconds: 60));
    _setCameraState('idle');
  }

  @override
  Future<void> exitSettings() async {
    // Intermediate camera_state while leaving Settings (real camera flickers).
    _setCameraState('idle');
    await Future<void>.delayed(const Duration(milliseconds: 80));
    _setCameraState('prerecording');
  }

  @override
  Future<List<SettingModel>> getSettings() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return List<SettingModel>.unmodifiable(_settings);
  }

  @override
  Future<List<String>> getSettingOptions(String key) async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    for (final item in _settings) {
      if (item.key != key) continue;
      if (item.options.isNotEmpty) return List<String>.from(item.options);
      if (item.type == SettingType.text) return const [];
      return [item.displayValue];
    }
    return const [];
  }

  @override
  Future<void> setSetting(String key, dynamic value) async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _settings = _settings
        .map((item) => item.key == key ? item.copyWith(value: value) : item)
        .toList();
  }

  @override
  Future<void> startRecord() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    _recording = true;
  }

  @override
  Future<String?> stopRecord() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    _recording = false;
    return r'C:\VIDEOS\MOCK\SHOT0001.MP4';
  }

  @override
  Future<void> adjustStep(AdjustDirection direction) async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    _lastAdjustParam = direction.stepParam;
    switch (direction) {
      case AdjustDirection.left:
        _panX = (_panX - 5).clamp(-50, 50);
      case AdjustDirection.right:
        _panX = (_panX + 5).clamp(-50, 50);
      case AdjustDirection.up:
        _panY = (_panY - 5).clamp(-50, 50);
      case AdjustDirection.down:
        _panY = (_panY + 5).clamp(-50, 50);
    }
  }

  @override
  Future<void> adjustContinuousStart(AdjustDirection direction) async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    _lastAdjustParam = direction.continuousParam;
    _continuousActive = true;
  }

  @override
  Future<void> adjustContinuousStop() async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    _lastAdjustParam = 'Adjust_Continuous:Stop';
    _continuousActive = false;
  }

  @override
  Future<void> enterWindowAdjust() async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    _lastAdjustParam = 'Adjust:Enter';
    _continuousActive = false;
    onEnterWindowAdjust?.call();
  }

  @override
  Future<void> exitWindowAdjust() async {
    await Future<void>.delayed(const Duration(milliseconds: 80));
    _lastAdjustParam = 'Adjust:Exit';
    _continuousActive = false;
    onExitWindowAdjust?.call();
  }

  @override
  Future<void> zoomIn() async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    _zoom = (_zoom + 0.1).clamp(1.0, 3.0);
  }

  @override
  Future<void> zoomOut() async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    _zoom = (_zoom - 0.1).clamp(1.0, 3.0);
  }

  /// Exposed for mock/debug inspection only — not part of [CameraService].
  bool get isRecording => _recording;

  int get panX => _panX;

  int get panY => _panY;

  double get zoom => _zoom;

  String? get lastAdjustParam => _lastAdjustParam;

  bool get continuousAdjustActive => _continuousActive;
}

class _MockDownload {
  _MockDownload({
    required this.jobId,
    required this.remotePath,
    required this.total,
    required this.startedAt,
  });

  final String jobId;
  final String remotePath;
  final int total;
  final DateTime startedAt;
  var received = 0;
  var done = false;
  var failed = false;

  Future<void> run() async {
    const step = 256 * 1024;
    while (received < total) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      received = (received + step).clamp(0, total);
    }
    done = true;
  }

  VideoDownloadStatus toStatus() {
    final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
    return VideoDownloadStatus(
      jobId: jobId,
      remotePath: remotePath,
      received: received,
      total: total,
      elapsedMs: elapsed,
      progress: total <= 0 ? 0 : (received / total).clamp(0.0, 1.0),
      done: done,
      failed: failed,
      playUrl: done ? 'https://example.com/mock.mp4' : null,
    );
  }
}
