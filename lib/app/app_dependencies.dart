import '../repositories/camera_repository.dart';
import '../services/bridge_camera_event_service.dart';
import '../services/bridge_camera_service.dart';
import '../services/camera_event_service.dart';
import '../services/camera_service.dart';
import '../services/mock_camera_event_service.dart';
import '../services/mock_camera_service.dart';
import '../services/mock_video_stream_service.dart';
import '../services/video_stream_service.dart';
import '../state/camera_event_manager.dart';
import '../state/camera_feature_manager.dart';
import '../state/camera_live_manager.dart';
import '../state/camera_mode_manager.dart';
import '../state/camera_status_manager.dart';
import '../state/record_manager.dart';
import '../state/video_player_manager.dart';
import '../state/video_stream_manager.dart';
import '../video/mock_video_player_adapter.dart';
import '../video/platform_video_player_adapter.dart';
import '../video/video_player_adapter.dart';
import '../video/web_video_player_adapter.dart';

/// Lightweight dependency holder (no Provider / Riverpod / GetX).
class AppDependencies {
  AppDependencies._();

  static CameraRepository? _cameraRepository;
  static CameraService? _cameraService;
  static CameraStatusManager? _statusManager;

  static VideoStreamService? _videoStreamService;
  static VideoStreamManager? _videoStreamManager;

  static VideoPlayerAdapter? _videoPlayerAdapter;
  static VideoPlayerManager? _videoPlayerManager;

  static CameraLiveManager? _cameraLiveManager;
  static CameraFeatureManager? _cameraFeatureManager;
  static RecordManager? _recordManager;

  static CameraEventService? _cameraEventService;
  static CameraEventManager? _cameraEventManager;
  static CameraModeManager? _cameraModeManager;

  static CameraService get cameraService {
    return _cameraService ??= MockCameraService();
  }

  static CameraRepository get camera {
    return _cameraRepository ??= CameraRepository(cameraService);
  }

  static CameraStatusManager get statusManager {
    return _statusManager ??= CameraStatusManager(
      camera,
      eventManager: cameraEventManager,
    );
  }

  static VideoStreamService get videoStreamService {
    return _videoStreamService ??= MockVideoStreamService();
  }

  static VideoStreamManager get videoStreamManager {
    return _videoStreamManager ??= VideoStreamManager(videoStreamService);
  }

  static VideoPlayerAdapter get videoPlayerAdapter {
    return _videoPlayerAdapter ??= createPlatformVideoPlayerAdapter();
  }

  static VideoPlayerManager get videoPlayerManager {
    return _videoPlayerManager ??= VideoPlayerManager(videoPlayerAdapter);
  }

  static CameraLiveManager get cameraLiveManager {
    final live = _cameraLiveManager ??= CameraLiveManager(
      streamManager: videoStreamManager,
      playerManager: videoPlayerManager,
    );
    live.bindModeManager(cameraModeManager);
    return live;
  }

  static CameraEventService get cameraEventService {
    return _cameraEventService ??= MockCameraEventService();
  }

  static CameraEventManager get cameraEventManager {
    return _cameraEventManager ??= CameraEventManager(
      service: cameraEventService,
    );
  }

  static CameraModeManager get cameraModeManager {
    return _cameraModeManager ??= CameraModeManager(
      eventManager: cameraEventManager,
      camera: camera,
    );
  }

  static CameraFeatureManager get cameraFeatureManager {
    return _cameraFeatureManager ??= CameraFeatureManager(
      liveManager: cameraLiveManager,
      eventManager: cameraEventManager,
      cameraService: cameraService,
      modeManager: cameraModeManager,
      mockEventService: cameraEventService is MockCameraEventService
          ? cameraEventService as MockCameraEventService
          : null,
    );
  }

  static RecordManager get recordManager {
    return _recordManager ??= RecordManager();
  }

  static void configure({
    CameraRepository? cameraRepository,
    CameraService? cameraService,
    CameraEventService? cameraEventService,
  }) {
    _statusManager?.dispose();
    _statusManager = null;
    _cameraFeatureManager?.dispose();
    _cameraFeatureManager = null;
    _cameraModeManager?.dispose();
    _cameraModeManager = null;
    _disposeEvents();

    // Prefer an explicit event service; otherwise match the camera transport.
    _cameraEventService = cameraEventService ??
        (cameraService is BridgeCameraService
            ? BridgeCameraEventService()
            : MockCameraEventService());
    _cameraEventManager = CameraEventManager(service: _cameraEventService);

    if (cameraService != null) {
      _cameraService = cameraService;
      _cameraRepository = CameraRepository(cameraService);
      _statusManager = CameraStatusManager(
        _cameraRepository!,
        eventManager: _cameraEventManager,
      );
    } else if (cameraRepository != null) {
      _cameraRepository = cameraRepository;
      _statusManager = CameraStatusManager(
        _cameraRepository!,
        eventManager: _cameraEventManager,
      );
    } else {
      _cameraService = null;
      _cameraRepository = null;
    }

    _cameraModeManager = CameraModeManager(
      eventManager: _cameraEventManager!,
      camera: camera,
    );
    _cameraLiveManager?.bindModeManager(_cameraModeManager!);
  }

  /// Start SSE / event listening after app init.
  ///
  /// Mode stays unknown until connect `syncFromCamera` (msg_id 11) or SSE
  /// `state_change` — do not invent prerecording at startup.
  static Future<void> startCameraEvents() async {
    await cameraEventManager.start();
    // Battery listens on the same EventManager (one Bridge EventSource).
    statusManager.bindEventManager(cameraEventManager);
  }

  static void configureVideo({
    VideoStreamService? videoStreamService,
    VideoPlayerAdapter? videoPlayerAdapter,
  }) {
    _cameraFeatureManager?.dispose();
    _cameraFeatureManager = null;
    _cameraLiveManager?.dispose();
    _cameraLiveManager = null;
    _videoStreamManager?.dispose();
    _videoStreamManager = null;
    _videoPlayerManager?.dispose();
    _videoPlayerManager = null;
    _recordManager?.dispose();
    _recordManager = null;

    _videoStreamService = videoStreamService ?? MockVideoStreamService();
    _videoStreamManager = VideoStreamManager(_videoStreamService!);

    _videoPlayerAdapter =
        videoPlayerAdapter ?? createPlatformVideoPlayerAdapter();
    _videoPlayerManager = VideoPlayerManager(_videoPlayerAdapter!);
    _cameraLiveManager = CameraLiveManager(
      streamManager: _videoStreamManager!,
      playerManager: _videoPlayerManager!,
    );
    // Mode manager may already exist from Control Plane configure().
    final mode = _cameraModeManager;
    if (mode != null) {
      _cameraLiveManager!.bindModeManager(mode);
    }
    _recordManager = RecordManager();
  }

  static void _disposeEvents() {
    _cameraEventManager?.dispose();
    _cameraEventManager = null;
    final service = _cameraEventService;
    _cameraEventService = null;
    service?.dispose();
  }

  static void useBridgeCamera() {
    configure(
      cameraService: BridgeCameraService(),
      cameraEventService: BridgeCameraEventService(),
    );
  }

  static void useMockCamera() {
    configure(
      cameraService: MockCameraService(),
      cameraEventService: MockCameraEventService(),
    );
  }

  static void useWebPhoneShellMedia() {
    configureVideo(
      videoStreamService: MockVideoStreamService(),
      videoPlayerAdapter: WebVideoPlayerAdapter(),
    );
  }

  static void useMockVideoStream() {
    configureVideo(
      videoStreamService: MockVideoStreamService(),
      videoPlayerAdapter: MockVideoPlayerAdapter(),
    );
  }
}
