import '../state/video_stream_state.dart';

/// Media-plane preview interface — no player / RTSP dependency.
///
/// Implementations: [MockVideoStreamService], future Android / Web RTSP adapters.
abstract class VideoStreamService {
  Future<void> start();

  Future<void> stop();

  bool get isPlaying;

  /// Optional mid-flight lifecycle updates (Mock simulates RTSP timing).
  ///
  /// Real RTSP services may leave this null; [VideoStreamManager] then
  /// maps start/stop completion to playing / idle itself.
  Stream<VideoStreamState>? get stateUpdates => null;
}
