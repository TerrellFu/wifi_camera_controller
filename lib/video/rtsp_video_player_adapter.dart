import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../app/theme.dart';
import '../config/video_config.dart';
import 'video_player_adapter.dart';

/// Android RTSP player backed by package:media_kit.
///
/// Uses [VideoConfig.liveRtspUrl] with TCP transport (Camera-X1).
/// Resolution / FPS follow the stream (no hard-coded size).
class RtspVideoPlayerAdapter implements VideoPlayerAdapter {
  Player? _player;
  VideoController? _controller;
  bool _opened = false;

  @override
  Future<void> initialize() async {
    await dispose();

    final player = Player(
      configuration: const PlayerConfiguration(
        // Default whitelist omits rtsp — required for Camera-X1 live URL.
        protocolWhitelist: [
          'udp',
          'rtp',
          'tcp',
          'tls',
          'data',
          'file',
          'http',
          'https',
          'crypto',
          'rtsp',
          'rtsps',
        ],
        bufferSize: 4 * 1024 * 1024,
      ),
    );

    final platform = player.platform;
    // NativePlayer.setProperty exists on mobile/desktop; web stub has no API.
    if (!kIsWeb) {
      try {
        final native = platform as dynamic;
        await native.setProperty('rtsp-transport', VideoConfig.rtspTransport);
        await native.setProperty('profile', 'low-latency');
        await native.setProperty('cache', 'no');
      } catch (_) {
        // Unsupported backend — open still proceeds.
      }
    }

    final controller = VideoController(player);

    try {
      await player.open(
        Media(VideoConfig.liveRtspUrl),
        play: false,
      );
    } catch (_) {
      await player.dispose();
      rethrow;
    }

    _player = player;
    _controller = controller;
    _opened = true;
  }

  @override
  Future<void> play() async {
    final player = _player;
    if (player == null || !_opened) {
      throw StateError('RTSP player not initialized');
    }
    await player.play();
  }

  @override
  Future<void> pause() async {
    final player = _player;
    if (player == null) return;
    await player.pause();
  }

  @override
  Future<void> dispose() async {
    _opened = false;
    final player = _player;
    _player = null;
    _controller = null;
    if (player != null) {
      await player.dispose();
    }
  }

  @override
  Future<void> releaseRemoteSource() async {}

  @override
  Widget buildView() {
    final controller = _controller;
    if (controller == null) {
      return Container(
        width: double.infinity,
        decoration: BoxDecoration(
          color: AppColors.preview,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border),
        ),
        child: const Center(
          child: Text(
            'RTSP Player',
            style: TextStyle(color: AppColors.textSecondary),
          ),
        ),
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: ColoredBox(
        color: AppColors.preview,
        child: Video(
          controller: controller,
          controls: NoVideoControls,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
}
