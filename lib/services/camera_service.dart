import '../models/adjust_direction.dart';
import '../models/camera_model.dart';
import '../models/camera_status.dart';
import '../models/setting_model.dart';
import '../models/video_download.dart';
import '../models/video_model.dart';
import '../models/wifi_connect_status.dart';

/// Capability contract for camera communication.
///
/// Implementations must not leak transport details (HTTP / Socket / WiFi / RTSP)
/// into this interface — those belong in future concrete services.
abstract class CameraService {
  Future<bool> connect({
    void Function(String message)? onProgress,
    String? cameraWifiSsid,
    String? cameraWifiPassword,
    /// How long to wait for 192.168.42.x after manual Wi‑Fi join (×500ms).
    int wifiPollAttempts,
  });

  Future<void> disconnect();

  /// Clear local session state after Bridge reports connection lost (no HTTP).
  void noteSessionLost();

  /// Bridge Wi‑Fi + remembered camera (Connect page).
  Future<WifiConnectStatus> getWifiStatus();

  /// Ask Bridge to rejoin the remembered camera SSID (Windows).
  Future<WifiConnectStatus> reconnectWifi();

  /// Connection / overview model (existing).
  Future<CameraModel> getStatus();

  /// Live device status from camera (msg_id 11). Null if unavailable.
  Future<CameraStatus?> getCameraStatus();

  /// Enter Playback / FolderList mode (`FolderList_Enter`, msg_id 2055).
  ///
  /// Waits for camera `state_change: idle` before returning.
  /// Returns Bridge's last operating state wire string when known.
  Future<String?> enterPlayback();

  /// Leave Playback / FolderList mode (`FolderList_Exit`, msg_id 2055).
  ///
  /// Waits for camera `state_change: prerecording` before returning.
  /// Returns Bridge's last operating state wire string when known.
  Future<String?> exitPlayback();

  /// Ensure camera is in `prerecording` (safe for Record / Window Adjust).
  ///
  /// Exits FolderList when the camera is still `idle` after Playback.
  /// Returns Bridge's last operating state wire string when known.
  Future<String?> ensurePrerecording();

  /// Last known camera operating state from Bridge (`idle` / `prerecording` / …).
  Future<String?> getOperatingState();

  /// Whether the latest [getPlaybackIndex] covered the full camera listing.
  ///
  /// Bridge / on-device TCP set this on each index fetch. Null → caller heuristic.
  bool? get playbackIndexListingComplete => null;

  /// Light Playback index (LS only: path / size / date). No enter / info / thumbs.
  ///
  /// [limit]/[offset]: page the listing.
  /// [viewportWidth]/[viewportHeight]: first-screen fill using real folder headers.
  Future<List<VideoFolder>> getPlaybackIndex({
    int? offset,
    int? limit,
    double? viewportWidth,
    double? viewportHeight,
  });

  /// Video library with optional file-info (heavier than [getPlaybackIndex]).
  ///
  /// Prefer [getPlaybackIndex] + per-cell [getVideoThumbnail] for scrolling UX.
  /// [limit]: newest N videos only.
  /// [viewportWidth]/[viewportHeight]: first-screen fill using real folder headers.
  Future<List<VideoFolder>> getVideos({
    int? limit,
    double? viewportWidth,
    double? viewportHeight,
  });

  /// JPEG thumb as base64 for [remotePath], or null if unavailable.
  Future<String?> getVideoThumbnail(String remotePath);

  /// Thumb + file-info (duration / resolution) for a grid cell.
  ///
  /// Returns null when the camera rejects the file (info/thumb failure).
  Future<VideoCellMedia?> getVideoCellMedia(String remotePath);

  /// Start downloading a remote MP4 (Bridge → camera msg_id 1285).
  Future<VideoDownloadStatus> startVideoDownload(String remotePath);

  /// Poll download progress for [jobId].
  Future<VideoDownloadStatus> getVideoDownloadStatus(String jobId);

  /// Delete a remote video on the camera (Bridge → msg_id 1281).
  /// Camera removes the date folder itself when the last file is deleted.
  Future<void> deleteVideo(String remotePath);

  /// Delete an entire date folder on the camera (Bridge → msg_id 2056).
  Future<void> deleteFolder(String folderPath);

  /// Enter Settings menu (`Menu_Enter`, msg_id 2055).
  /// Bridge waits for ACK and camera `state_change: idle`.
  Future<void> enterSettings();

  /// Leave Settings menu (`Menu_Exit`, msg_id 2055).
  /// Bridge requires idle (after Enter) before Exit, then waits `prerecording`.
  Future<void> exitSettings();

  /// Current camera settings (msg_id 2049). Call after [enterSettings].
  Future<List<SettingModel>> getSettings();

  /// Options for one setting key (msg_id 2050). Icons ignored for now.
  Future<List<String>> getSettingOptions(String key);

  /// Apply one setting (msg_id 2052, param `key:value`).
  Future<void> setSetting(String key, dynamic value);

  Future<void> startRecord();

  /// Stops recording. Returns file path from command response when present.
  /// True completion is signaled by [CameraEventType.recordComplete].
  Future<String?> stopRecord();

  /// Single-step window adjust (`Adjust:Left` / …), msg_id 2053.
  Future<void> adjustStep(AdjustDirection direction);

  /// Start continuous adjust while a direction key is held.
  Future<void> adjustContinuousStart(AdjustDirection direction);

  /// Stop continuous adjust on key release (`Adjust_Continuous:Stop`).
  Future<void> adjustContinuousStop();

  /// Enter Window Adjust mode (`Adjust:Enter`), msg_id 2053.
  Future<void> enterWindowAdjust();

  /// Leave Window Adjust mode (`Adjust:Exit`) before Feature exit.
  Future<void> exitWindowAdjust();

  Future<void> zoomIn();

  Future<void> zoomOut();
}
