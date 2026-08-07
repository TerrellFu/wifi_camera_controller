import 'package:flutter/widgets.dart';

/// Platform-agnostic video view adapter — no concrete player dependency.
///
/// Implementations: [MockVideoPlayerAdapter], future Android / Web players.
abstract class VideoPlayerAdapter {
  Future<void> initialize();

  Future<void> play();

  Future<void> pause();

  Future<void> dispose();

  /// Detach remote camera media (e.g. MediaMTX RTSP pull). Default no-op.
  Future<void> releaseRemoteSource() async {}

  Widget buildView();
}
