import 'dart:collection';
import 'dart:typed_data';

import '../models/video_model.dart';

/// In-memory last Playback catalog (with thumbs) for instant re-entry paint.
///
/// JPEG bytes are capped with an LRU so long scrolling does not grow without
/// bound (~100 frames ≈ 8–12MB typical).
class PlaybackMemoryCache {
  PlaybackMemoryCache._();

  static const int maxThumbEntries = 100;

  static List<VideoFolder>? folders;

  /// remotePath → Bridge media URL for already-downloaded videos.
  static final Map<String, String> _downloadedPlayUrls = {};

  /// Insertion-order map: least-recently-used at the front.
  static final LinkedHashMap<String, Uint8List> _thumbBytes = LinkedHashMap();

  /// Read-only view for diagnostics; prefer [getThumb] / [putThumb].
  static Map<String, Uint8List> get thumbBytes => _thumbBytes;

  static bool isDownloaded(String remotePath) =>
      remotePath.isNotEmpty && _downloadedPlayUrls.containsKey(remotePath);

  static String? playUrlFor(String remotePath) =>
      _downloadedPlayUrls[remotePath];

  static void markDownloaded(String remotePath, String playUrl) {
    if (remotePath.isEmpty || playUrl.isEmpty) return;
    _downloadedPlayUrls[remotePath] = playUrl;
  }

  static Uint8List? getThumb(String path) {
    if (path.isEmpty) return null;
    final bytes = _thumbBytes.remove(path);
    if (bytes == null) return null;
    _thumbBytes[path] = bytes;
    return bytes;
  }

  static void putThumb(String path, Uint8List bytes) {
    if (path.isEmpty || bytes.isEmpty) return;
    _thumbBytes.remove(path);
    _thumbBytes[path] = bytes;
    while (_thumbBytes.length > maxThumbEntries) {
      _thumbBytes.remove(_thumbBytes.keys.first);
    }
  }

  static void touchThumb(String path) {
    getThumb(path);
  }

  /// Remove one video from catalog / thumbs / download URLs after camera delete.
  static void removeVideo(String remotePath) {
    if (remotePath.isEmpty) return;
    _thumbBytes.remove(remotePath);
    _downloadedPlayUrls.remove(remotePath);
    final current = folders;
    if (current == null) return;
    final next = <VideoFolder>[];
    for (final f in current) {
      final videos =
          f.videos.where((v) => v.remotePath != remotePath).toList();
      if (videos.isEmpty) continue;
      next.add(VideoFolder(date: f.date, videos: videos));
    }
    folders = next.isEmpty ? null : next;
  }

  static void save(List<VideoFolder> next) {
    folders = [
      for (final f in next)
        VideoFolder(date: f.date, videos: List<VideoFile>.from(f.videos)),
    ];
  }

  /// Drop folder index only (keep thumbs / download URLs).
  ///
  /// Call after a new recording so Playback re-entry re-fetches LS instead of
  /// painting a pre-record grid and treating paths as "unchanged".
  static void invalidateIndex() {
    folders = null;
  }

  static void clear() {
    folders = null;
    _thumbBytes.clear();
    _downloadedPlayUrls.clear();
  }
}
