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

  static CameraService get cameraService {
    return _cameraService ??= MockCameraService();
  }

  static CameraRepository get camera {
    return _cameraRepository ??= CameraRepository(cameraService);
  }

  static CameraStatusManager get statusManager {
    return _statusManager ??= CameraStatusManager(camera);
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
    return _cameraLiveManager ??= CameraLiveManager(
      streamManager: videoStreamManager,
      playerManager: videoPlayerManager,
    );
  }

  static CameraEventService get cameraEventService {
    return _cameraEventService ??= MockCameraEventService();
  }

  static CameraEventManager get cameraEventManager {
    return _cameraEventManager ??= CameraEventManager(
      service: cameraEventService,
    );
  }

  static CameraFeatureManager get cameraFeatureManager {
    return _cameraFeatureManager ??= CameraFeatureManager(
      liveManager: cameraLiveManager,
      eventManager: cameraEventManager,
      cameraService: cameraService,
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
    _disposeEvents();

    if (cameraService != null) {
      _cameraService = cameraService;
      _cameraRepository = CameraRepository(cameraService);
      _statusManager = CameraStatusManager(_cameraRepository!);
    } else if (cameraRepository != null) {
      _cameraRepository = cameraRepository;
      _statusManager = CameraStatusManager(_cameraRepository!);
    } else {
      _cameraService = null;
      _cameraRepository = null;
    }

    _cameraEventService = cameraEventService ??
        (cameraService is BridgeCameraService
            ? BridgeCameraEventService()
            : MockCameraEventService());
    _cameraEventManager = CameraEventManager(service: _cameraEventService);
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
    _recordManager = RecordManager();
  }

  static void _disposeEvents() {
    _cameraEventManager?.dispose();
    _cameraEventManager = null;
    final service = _cameraEventService;
    _cameraEventService = null;
    if (service is MockCameraEventService) {
      service.dispose();
    } else if (service is BridgeCameraEventService) {
      service.dispose();
    }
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
