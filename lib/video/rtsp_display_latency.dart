/// Layer ⑥ — mpv [position] advance → display compositor.
class RtspDisplayPathLatencyTracker {
  int? _pendingPosWallMs;
  int? lastPosToFrameMs;
  int? lastPosToPostMs;
  int? lastPosToVsyncMs;
  int? emaPosToVsyncMs;
  var maxPosToVsyncMs = 0;
  var posToVsyncSamples = 0;
  int? emaPosToFrameMs;
  var posToFrameSamples = 0;
  final Stopwatch _wall = Stopwatch()..start();

  void reset() {
    _pendingPosWallMs = null;
    lastPosToFrameMs = null;
    lastPosToPostMs = null;
    lastPosToVsyncMs = null;
    emaPosToVsyncMs = null;
    maxPosToVsyncMs = 0;
    posToVsyncSamples = 0;
    emaPosToFrameMs = null;
    posToFrameSamples = 0;
    _wall
      ..reset()
      ..start();
  }

  /// Call when mpv `position` stream advances.
  void notePositionAdvance() {
    _pendingPosWallMs = _wall.elapsedMilliseconds;
  }

  int? _pendingAgeMs() {
    final pending = _pendingPosWallMs;
    if (pending == null) return null;
    return _wall.elapsedMilliseconds - pending;
  }

  /// Dart scheduler persistent frame callback (≈ next Flutter frame).
  void noteSchedulerFrame() {
    final ms = _pendingAgeMs();
    if (ms == null) return;
    lastPosToFrameMs = ms;
    posToFrameSamples++;
    emaPosToFrameMs =
        emaPosToFrameMs == null
            ? ms
            : (emaPosToFrameMs! * 0.9 + ms * 0.1).round();
  }

  /// [WidgetsBinding.addPostFrameCallback].
  void notePostFrame() {
    final ms = _pendingAgeMs();
    if (ms == null) return;
    lastPosToPostMs = ms;
  }

  /// Native [Choreographer] — primary layer-⑥ metric on Android.
  void noteNativeVsync(int ms) {
    if (ms < 0 || ms > 5000) return;
    lastPosToVsyncMs = ms;
    posToVsyncSamples++;
    emaPosToVsyncMs =
        emaPosToVsyncMs == null
            ? ms
            : (emaPosToVsyncMs! * 0.9 + ms * 0.1).round();
    if (ms > maxPosToVsyncMs) maxPosToVsyncMs = ms;
    _pendingPosWallMs = null;
  }
}
