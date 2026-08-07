import 'dart:async';

import '../config/mock_video_config.dart';
import '../state/video_stream_state.dart';
import 'video_stream_service.dart';

/// Offline / Chrome UI stub for [VideoStreamService].
///
/// Simulates RTSP connect + first-frame wait without opening a real session.
class MockVideoStreamService implements VideoStreamService {
  bool _playing = false;
  int _session = 0;
  // sync: listeners update VideoStreamManager before start() completes,
  // so CameraLiveManager does not race past playing → stuck Loading.
  final StreamController<VideoStreamState> _states =
      StreamController<VideoStreamState>.broadcast(sync: true);

  @override
  bool get isPlaying => _playing;

  @override
  Stream<VideoStreamState>? get stateUpdates => _states.stream;

  void _emit(VideoStreamState state) {
    if (!_states.isClosed) {
      _states.add(state);
    }
  }

  @override
  Future<void> start() async {
    final session = ++_session;
    _playing = false;
    _emit(VideoStreamState.connecting);
    if (MockVideoConfig.connectDelayMs > 0) {
      await Future<void>.delayed(
        const Duration(milliseconds: MockVideoConfig.connectDelayMs),
      );
      if (session != _session) return;
    }

    _emit(VideoStreamState.buffering);
    if (MockVideoConfig.firstFrameDelayMs > 0) {
      await Future<void>.delayed(
        const Duration(milliseconds: MockVideoConfig.firstFrameDelayMs),
      );
      if (session != _session) return;
    }

    _playing = true;
    _emit(VideoStreamState.playing);
  }

  @override
  Future<void> stop() async {
    final session = ++_session;
    _playing = false;
    _emit(VideoStreamState.stopped);
    _emit(VideoStreamState.idle);
    if (session != _session) return;
  }

  void dispose() {
    _session++;
    _states.close();
  }
}
