class VideoFile {
  const VideoFile({
    required this.id,
    required this.name,
    required this.duration,
    required this.resolution,
    required this.frameRate,
    required this.size,
    required this.remotePath,
    required this.thumbnail,
    required this.downloaded,
    required this.date,
  });

  final String id;
  final String name;
  final Duration duration;
  final String resolution;
  final String frameRate;
  final int size;
  final String remotePath;
  final String thumbnail;
  final bool downloaded;
  final String date;

  String get resolutionLabel => '$resolution $frameRate';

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
