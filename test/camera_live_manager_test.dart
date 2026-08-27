import 'package:flutter_test/flutter_test.dart';

import 'package:wifi_camera_controller/services/mock_video_stream_service.dart';
import 'package:wifi_camera_controller/state/camera_live_manager.dart';
import 'package:wifi_camera_controller/state/camera_live_state.dart';
import 'package:wifi_camera_controller/state/video_player_manager.dart';
import 'package:wifi_camera_controller/state/video_stream_manager.dart';
import 'package:wifi_camera_controller/state/video_stream_state.dart';
import 'package:wifi_camera_controller/video/mock_video_player_adapter.dart';
import 'package:wifi_camera_controller/video/video_player_state.dart';

void main() {
  test('startPreview reaches previewing with player playing', () async {
    final stream = VideoStreamManager(MockVideoStreamService());
    final player = VideoPlayerManager(MockVideoPlayerAdapter());
    final live = CameraLiveManager(
      streamManager: stream,
      playerManager: player,
    );

    await live.startPreview();

    expect(live.state, CameraLiveState.previewing);
    expect(stream.state, VideoStreamState.playing);
    expect(player.state, VideoPlayerState.playing);

    await live.stopPreview();
    expect(live.state, CameraLiveState.idle);

    live.dispose();
    stream.dispose();
    player.dispose();
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('stopPreview(releaseRemote:false) keeps player attached', () async {
    final stream = VideoStreamManager(MockVideoStreamService());
    final player = VideoPlayerManager(MockVideoPlayerAdapter());
    final live = CameraLiveManager(
      streamManager: stream,
      playerManager: player,
    );

    await live.startPreview();
    expect(player.state, VideoPlayerState.playing);

    await live.stopPreview(releaseRemote: false);
    expect(live.state, CameraLiveState.idle);
    // Soft stop must not tear down the player session.
    expect(player.state, VideoPlayerState.playing);

    await live.startPreview();
    expect(live.state, CameraLiveState.previewing);
    expect(player.state, VideoPlayerState.playing);

    await live.stopPreview(releaseRemote: true);
    expect(player.state, VideoPlayerState.idle);

    live.dispose();
    stream.dispose();
    player.dispose();
  }, timeout: const Timeout(Duration(seconds: 20)));
}
