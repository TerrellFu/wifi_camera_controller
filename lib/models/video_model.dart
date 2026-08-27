class VideoFile {
  const VideoFile({
    required this.id,
    required this.name,
    required this.duration,
    required this.resolution,
    required this.frameRate,
    required this.size,
    required this.remotePath,
    required this.downloaded,
    required this.date,
    this.thumbnailBase64,
    this.thumbnail = '',
  });

  final String id;
  final String name;
  final Duration duration;
  final String resolution;
  final String frameRate;
  final int size;
  final String remotePath;

  /// JPEG thumbnail as base64 (from camera msg_id 1025 / :8787).
  final String? thumbnailBase64;

  /// Legacy placeholder id (mock catalog).
  final String thumbnail;
  final bool downloaded;
  final String date;

  bool get hasJpegThumbnail =>
      thumbnailBase64 != null && thumbnailBase64!.isNotEmpty;

  VideoFile copyWith({
    String? thumbnailBase64,
    bool clearThumbnail = false,
    Duration? duration,
    String? resolution,
    int? size,
    String? date,
  }) {
    return VideoFile(
      id: id,
      name: name,
      duration: duration ?? this.duration,
      resolution: resolution ?? this.resolution,
      frameRate: frameRate,
      size: size ?? this.size,
      remotePath: remotePath,
      downloaded: downloaded,
      date: date ?? this.date,
      thumbnailBase64:
          clearThumbnail ? null : (thumbnailBase64 ?? this.thumbnailBase64),
      thumbnail: thumbnail,
    );
  }

  String get resolutionLabel {
    if (frameRate.isEmpty) return resolution;
    return '$resolution $frameRate';
  }

  String get durationLabel {
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    final hours = duration.inHours;
    if (hours > 0) {
      return '${hours.toString().padLeft(2, '0')}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }
}

class VideoFolder {
  const VideoFolder({
    required this.date,
    required this.videos,
  });

  final String date;
  final List<VideoFile> videos;
}

/// JPEG + file-info for one Playback cell (thumb overlay duration, etc.).
class VideoCellMedia {
  const VideoCellMedia({
    required this.thumbnailBase64,
    required this.durationSec,
    required this.resolution,
    this.size,
    this.date,
  });

  final String thumbnailBase64;
  final int durationSec;
  final String resolution;
  final int? size;
  final String? date;
}
