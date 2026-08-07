import 'video_model.dart';

/// Progress snapshot for a Bridge Playback download job.
class VideoDownloadStatus {
  const VideoDownloadStatus({
    required this.jobId,
    required this.remotePath,
    required this.received,
    required this.total,
    required this.elapsedMs,
    required this.progress,
    required this.done,
    required this.failed,
    this.error,
    this.playUrl,
  });

  final String jobId;
  final String remotePath;
  final int received;
  final int total;
  final int elapsedMs;
  final double progress;
  final bool done;
  final bool failed;
  final String? error;

  /// HTTP URL on Camera Bridge to stream the downloaded MP4.
  final String? playUrl;

  String get elapsedLabel {
    final totalSec = (elapsedMs / 1000).floor();
    final m = (totalSec ~/ 60).toString().padLeft(2, '0');
    final s = (totalSec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String get sizeLabel {
    String fmt(int bytes) {
      if (bytes < 1024) return '$bytes B';
      if (bytes < 1024 * 1024) {
        return '${(bytes / 1024).toStringAsFixed(1)} KB';
      }
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }

    if (total <= 0) return fmt(received);
    return '${fmt(received)} / ${fmt(total)}';
  }

  factory VideoDownloadStatus.fromJson(
    Map<String, dynamic> json, {
    String? playUrl,
  }) {
    final jobId = '${json['job_id'] ?? ''}';
    final done = json['done'] == true;
    final failed = json['failed'] == true;
    final progressRaw = json['progress'];
    final progress = progressRaw is num
        ? progressRaw.toDouble()
        : double.tryParse('$progressRaw') ?? 0.0;
    return VideoDownloadStatus(
      jobId: jobId,
      remotePath: '${json['path'] ?? ''}',
      received: _asInt(json['received']) ?? 0,
      total: _asInt(json['total']) ?? 0,
      elapsedMs: _asInt(json['elapsed_ms']) ?? 0,
      progress: progress.clamp(0.0, 1.0),
      done: done,
      failed: failed,
      error: json['error']?.toString(),
      playUrl: playUrl,
    );
  }

  static int? _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse('$value');
  }
}

/// Route args for playback after download.
class PlaybackPlayArgs {
  const PlaybackPlayArgs({
    required this.video,
    required this.playUrl,
  });

  final VideoFile video;
  final String playUrl;
}
