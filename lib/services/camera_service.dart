import '../models/adjust_direction.dart';
import '../models/camera_model.dart';
import '../models/camera_status.dart';
import '../models/setting_model.dart';
import '../models/video_download.dart';
import '../models/video_model.dart';

/// Capability contract for camera communication.
///
/// Implementations must not leak transport details (HTTP / Socket / WiFi / RTSP)
/// into this interface — those belong in future concrete services.
abstract class CameraService {
  Future<bool> connect();

  Future<void> disconnect();

  /// Connection / overview model (existing).
  Future<CameraModel> getStatus();

  /// Live device status from camera (msg_id 11). Null if unavailable.
  Future<CameraStatus?> getCameraStatus();

  /// Enter Playback / FolderList mode (`FolderList_Enter`, msg_id 2055).
  Future<void> enterPlayback();

  /// Leave Playback / FolderList mode (`FolderList_Exit`, msg_id 2055).
  Future<void> exitPlayback();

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

  Future<List<SettingModel>> getSettings();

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

  /// Leave Window Adjust mode (`Exit_Adjust:`) before Feature exit.
  Future<void> exitWindowAdjust();

  Future<void> zoomIn();

  Future<void> zoomOut();
}
