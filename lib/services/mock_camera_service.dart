import '../models/camera_model.dart';
import '../models/setting_model.dart';
import '../models/video_model.dart';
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

  List<SettingModel> _settings = const [
    SettingModel(
      key: 'resolution',
      name: 'Resolution',
      value: '4K',
      type: SettingType.choice,
      options: ['1080P', '2.7K', '4K'],
    ),
    SettingModel(
      key: 'frame_rate',
      name: 'Frame Rate',
      value: '60fps',
      type: SettingType.choice,
      options: ['30fps', '60fps', '120fps'],
    ),
    SettingModel(
      key: 'exposure',
      name: 'Exposure',
      value: 'Auto',
      type: SettingType.choice,
      options: ['Auto', '-1', '0', '+1'],
    ),
    SettingModel(
      key: 'audio',
      name: 'Audio',
      value: 'ON',
      type: SettingType.toggle,
      options: ['ON', 'OFF'],
    ),
    SettingModel(
      key: 'storage',
      name: 'Storage',
      value: '64GB free',
      type: SettingType.readonly,
    ),
  ];

  static const List<VideoFolder> _videos = [
    VideoFolder(
      date: '2026-07-28',
      videos: [
        VideoFile(
          id: 'vid-001',
          name: 'VID001',
          duration: Duration(seconds: 12),
          resolution: '4K',
          frameRate: '60FPS',
          size: 48000000,
          remotePath: '/DCIM/2026-07-28/VID001.MP4',
          thumbnail: 'placeholder_1',
          downloaded: false,
          date: '2026-07-28',
        ),
        VideoFile(
          id: 'vid-002',
          name: 'VID002',
          duration: Duration(minutes: 1, seconds: 42),
          resolution: '4K',
          frameRate: '60FPS',
          size: 210000000,
          remotePath: '/DCIM/2026-07-28/VID002.MP4',
          thumbnail: 'placeholder_2',
          downloaded: false,
          date: '2026-07-28',
        ),
        VideoFile(
          id: 'vid-003',
          name: 'VID003',
          duration: Duration(minutes: 3, seconds: 8),
          resolution: '4K',
          frameRate: '30FPS',
          size: 320000000,
          remotePath: '/DCIM/2026-07-28/VID003.MP4',
          thumbnail: 'placeholder_3',
          downloaded: false,
          date: '2026-07-28',
        ),
      ],
    ),
    VideoFolder(
      date: '2026-07-27',
      videos: [
        VideoFile(
          id: 'vid-004',
          name: 'VID004',
          duration: Duration(seconds: 58),
          resolution: '1080P',
          frameRate: '60FPS',
          size: 90000000,
          remotePath: '/DCIM/2026-07-27/VID004.MP4',
          thumbnail: 'placeholder_4',
          downloaded: false,
          date: '2026-07-27',
        ),
        VideoFile(
          id: 'vid-005',
          name: 'VID005',
          duration: Duration(minutes: 4, seconds: 21),
          resolution: '4K',
          frameRate: '60FPS',
          size: 510000000,
          remotePath: '/DCIM/2026-07-27/VID005.MP4',
          thumbnail: 'placeholder_5',
          downloaded: false,
          date: '2026-07-27',
        ),
      ],
    ),
  ];

  @override
  Future<bool> connect() async {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    _camera = _camera.copyWith(
      connectionStatus: CameraConnectionStatus.connected,
    );
    return true;
  }

  @override
  Future<void> disconnect() async {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    _camera = _camera.copyWith(
      connectionStatus: CameraConnectionStatus.disconnected,
    );
    _recording = false;
  }

  @override
  Future<CameraModel> getStatus() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return _camera;
  }

  @override
  Future<List<VideoFolder>> getVideos() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    return List<VideoFolder>.unmodifiable(_videos);
  }

  @override
  Future<List<SettingModel>> getSettings() async {
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return List<SettingModel>.unmodifiable(_settings);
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
  Future<void> stopRecord() async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    _recording = false;
  }

  @override
  Future<void> moveUp() async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    _panY = (_panY - 5).clamp(-50, 50);
  }

  @override
  Future<void> moveDown() async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    _panY = (_panY + 5).clamp(-50, 50);
  }

  @override
  Future<void> moveLeft() async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    _panX = (_panX - 5).clamp(-50, 50);
  }

  @override
  Future<void> moveRight() async {
    await Future<void>.delayed(const Duration(milliseconds: 40));
    _panX = (_panX + 5).clamp(-50, 50);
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
}
