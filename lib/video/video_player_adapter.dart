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

  /// True once a video frame (or mock surface) is actually showing.
  bool get hasRenderedFrame => true;

  /// Live display clock recently advanced (not a frozen last frame).
  bool get isDisplayHealthy => true;

  /// Fired when [hasRenderedFrame] changes (live spinner).
  VoidCallback? onVideoState;

  /// Adapter cannot unwedge locally — host should TEARDOWN + reopen :554.
  VoidCallback? onNeedsSessionRecover;

  /// Clear [hasRenderedFrame] until a newly painted live frame arrives.
  /// Call when a live page mounts or the RTSP session is reopened.
  void beginAwaitingFreshFrame() {}

  /// Pause decode/display for a camera mode switch (e.g. before [Adjust:Exit]).
  /// Must keep the RTSP/:554 session open — no TEARDOWN.
  Future<void> pauseForCameraModeSwitch() async {}

  /// Resume after `state_change → prerecording` (or equivalent settle).
  Future<void> resumeAfterCameraModeSwitch() async {}

  /// True while paused between [pauseForCameraModeSwitch] and resume.
  bool get isPausedForModeSwitch => false;

  Widget buildView();
}
