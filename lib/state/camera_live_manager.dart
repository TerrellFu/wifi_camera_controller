import 'dart:async';

import 'package:flutter/foundation.dart';

import '../video/video_player_state.dart';
import 'camera_live_state.dart';
import 'camera_mode_manager.dart';
import 'camera_operating_mode.dart';
import 'video_player_manager.dart';
import 'video_stream_manager.dart';
import 'video_stream_state.dart';

/// Owns the Camera Live Session — start/stop preview for any work mode.
///
/// Does not talk to [CameraService]. Media plane only:
/// [VideoStreamManager] + [VideoPlayerManager].
class CameraLiveManager extends ChangeNotifier {
  CameraLiveManager({
    required VideoStreamManager streamManager,
    required VideoPlayerManager playerManager,
  })  : _stream = streamManager,
        _player = playerManager {
    _stream.addListener(_onChildChanged);
    _player.addListener(_onChildChanged);
    _player.onNeedsSessionRecover = () {
      unawaited(recoverPreview(reason: 'stall'));
    };
  }

  final VideoStreamManager _stream;
  final VideoPlayerManager _player;

  CameraModeManager? _modeManager;
  CameraLiveState _state = CameraLiveState.idle;
  String? _errorMessage;
  Future<void>? _pipeline;
  var _recoveringPlay = false;
  var _recoveringSession = false;
  /// After [Adjust:Exit], camera needs ~500ms to return to prerecording
  /// (`state_change`). Do not TEARDOWN the keep-zone RTSP during that window.
  DateTime? _postAdjustGraceUntil;

  CameraLiveState get state => _state;

  String? get errorMessage => _errorMessage;

  VideoStreamManager get streamManager => _stream;

  VideoPlayerManager get playerManager => _player;

  bool get isPreviewing => _state == CameraLiveState.previewing;

  /// True when the media plane can show live video without a full re-open.
  /// Requires a recently advancing display clock — a frozen last frame after
  /// camera `state_change` must not count as ready.
  bool get isPreviewReady =>
      _previewUsable &&
      _state == CameraLiveState.previewing &&
      _player.isDisplayHealthy;

  bool get isBusy =>
      _state == CameraLiveState.starting ||
      _state == CameraLiveState.stopping ||
      _pipeline != null ||
      _recoveringSession;

  /// Listen for camera `state_change` — encoder discontinuities freeze mpv;
  /// drop-buffers cannot recover (splice fills, display stays 0).
  void bindModeManager(CameraModeManager modeManager) {
    if (identical(_modeManager, modeManager)) return;
    _modeManager?.removeListener(_onCameraModeChanged);
    _modeManager = modeManager;
    modeManager.addListener(_onCameraModeChanged);
  }

  void _onCameraModeChanged() {
    final mode = _modeManager?.mode;
    // ignore: avoid_print
    print('CameraLive: state_change → ${mode?.name}');
    // Adjust:Exit settles here (~500ms later) as prerecording — RTSP should
    // already be kept; clear grace once display is healthy again.
    if (mode == CameraOperatingMode.prerecording &&
        _postAdjustGraceUntil != null &&
        !_player.isPausedForModeSwitch &&
        _player.isDisplayHealthy) {
      // ignore: avoid_print
      print('CameraLive: post-Adjust prerecording + healthy — clear grace');
      _postAdjustGraceUntil = null;
    }
    if (_state != CameraLiveState.previewing &&
        _state != CameraLiveState.starting) {
      return;
    }
    // Never auto-TEARDOWN on mode flicker — stall escalate / warm-stale handle
    // truly dead sessions after the Adjust settle window.
  }

  /// Call when [Adjust:Exit] is sent — camera mode settles to prerecording
  /// in ~500ms via `state_change`; keep RTSP through that transition.
  void noteAdjustExitSent() {
    _postAdjustGraceUntil =
        DateTime.now().add(const Duration(milliseconds: 2000));
    // ignore: avoid_print
    print('CameraLive: post-Adjust grace 2s (wait state_change→prerecording)');
  }

  bool get _inPostAdjustGrace {
    final until = _postAdjustGraceUntil;
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    _postAdjustGraceUntil = null;
    return false;
  }

  bool get isPausedForModeSwitch => _player.isPausedForModeSwitch;

  /// Before [Adjust:Exit]: pause decode, keep :554 / proxy TCP open.
  Future<void> pauseForCameraModeSwitch() async {
    // ignore: avoid_print
    print('CameraLive: pauseForCameraModeSwitch');
    await _player.pauseForCameraModeSwitch();
    notifyListeners();
  }

  /// After `state_change → prerecording`: restore RTSP.
  ///
  /// Soft-keeping mpv across the camera stream gap leaves display frozen while
  /// RTP continues; the next live-edge `drop-buffers` then zeros display.
  /// Reopen is allowed **after** settle — links were only required to stay up
  /// during the Adjust:Exit transition.
  Future<void> resumeAfterCameraModeSwitch() async {
    // ignore: avoid_print
    print('CameraLive: resumeAfterCameraModeSwitch → recover (post-Adjust)');
    _postAdjustGraceUntil = null;
    // Clear soft-pause so stop/start can TEARDOWN + reopen.
    await _player.resumeAfterCameraModeSwitch();
    await recoverPreview(reason: 'post-adjust');
  }

  /// Graceful TEARDOWN + reopen (Android cooldown inside adapter).
  Future<void> recoverPreview({required String reason}) async {
    if (_recoveringSession) return;
    if (_player.isPausedForModeSwitch && reason != 'post-adjust') {
      // ignore: avoid_print
      print('CameraLive: recoverPreview skipped ($reason) — mode-switch pause');
      return;
    }
    _recoveringSession = true;
    // ignore: avoid_print
    print('CameraLive: recoverPreview ($reason)');
    _player.beginAwaitingFreshFrame();
    try {
      await stopPreview(releaseRemote: true);
    } finally {
      // Clear before startPreview — otherwise start returns early.
      _recoveringSession = false;
    }
    await startPreview();
  }
  /// Android: open RTSP while still on Home so Record/Window only attach UI.
  ///
  /// Caller must only invoke when the camera is in **prerecording** (Home
  /// settled). Transient modes after Playback/Settings/Adjust exits must not
  /// start a second pull on :554.
  /// No-op on web and when already warm.
  Future<void> warmPreview() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (isPreviewReady) return;
    if (_player.isPausedForModeSwitch || _inPostAdjustGrace) {
      // ignore: avoid_print
      print('CameraLive: warmPreview — skip (Adjust mode-switch in flight)');
      return;
    }

    // Adjust:Exit → ~500ms mode switch → state_change prerecording.
    // Encoder/display clock often stalls during that window while :554 stays
    // up. TEARDOWN here forces Adjust→Home→Adjust through a cold reopen.
    if (_state == CameraLiveState.previewing && !_player.isDisplayHealthy) {
      final grace = _inPostAdjustGrace;
      // ignore: avoid_print
      print(
        'CameraLive: warmPreview — unhealthy '
        '(postAdjustGrace=$grace); wait for settle',
      );
      for (var i = 0; i < 25; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (_player.isPausedForModeSwitch) return;
        if (isPreviewReady) {
          // ignore: avoid_print
          print('CameraLive: warmPreview — settled, keep session');
          _postAdjustGraceUntil = null;
          return;
        }
        if (_state != CameraLiveState.previewing) break;
      }
      if (_inPostAdjustGrace || _player.isPausedForModeSwitch) {
        // ignore: avoid_print
        print('CameraLive: warmPreview — still in Adjust grace, keep session');
        return;
      }
      if (_state == CameraLiveState.previewing && !_player.isDisplayHealthy) {
        // ignore: avoid_print
        print('CameraLive: warmPreview → recover stale session');
        await recoverPreview(reason: 'warm-stale');
      }
      return;
    }

    // ignore: avoid_print
    print('CameraLive: warmPreview (background RTSP)');
    try {
      await startPreview().timeout(const Duration(seconds: 12));
    } on TimeoutException {
      // Leave the in-flight RTSP open — a second start dual-pulls :554.
    } catch (error) {
      // ignore: avoid_print
      print('CameraLive: warmPreview failed: $error');
    }
  }

  void _onChildChanged() {
    final previousState = _state;
    final previousError = _errorMessage;

    if (_state == CameraLiveState.previewing ||
        _state == CameraLiveState.starting) {
      if (_stream.state == VideoStreamState.error ||
          _player.state == VideoPlayerState.error) {
        _state = CameraLiveState.error;
        _errorMessage =
            _stream.lastError ?? _player.errorMessage ?? 'Live preview failed';
        notifyListeners();
        return;
      }
    }

    // Recover from stream→playing / player→idle races (stuck Loading).
    // Android RTSP: re-open while X1 still has a session → camera freeze.
    final androidRtsp =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    if (!androidRtsp &&
        (_state == CameraLiveState.previewing ||
            _state == CameraLiveState.starting ||
            _state == CameraLiveState.error) &&
        _stream.state == VideoStreamState.playing &&
        _player.state == VideoPlayerState.idle &&
        !_recoveringPlay &&
        _pipeline == null) {
      _recoveringPlay = true;
      unawaited(() async {
        try {
          await _ensurePlaying();
          if (_stream.state == VideoStreamState.playing &&
              _player.state == VideoPlayerState.playing) {
            _state = CameraLiveState.previewing;
            _errorMessage = null;
            notifyListeners();
          }
        } finally {
          _recoveringPlay = false;
        }
      }());
    }

    // Avoid rebuilding the Video surface on every child tick.
    if (_state == previousState && _errorMessage == previousError) return;
    notifyListeners();
  }

  bool get _previewUsable =>
      _stream.state == VideoStreamState.playing &&
      (_player.state == VideoPlayerState.playing ||
          _player.state == VideoPlayerState.paused ||
          _player.state == VideoPlayerState.ready ||
          _player.state == VideoPlayerState.initializing);

  Future<void> startPreview() async {
    // One in-flight start only. Timing out and starting another opens a second
    // RTSP client on Camera-X1 :554 and freezes the camera.
    if (_recoveringSession) {
      if (_pipeline != null) {
        try {
          await _pipeline;
        } catch (_) {}
      }
      return;
    }
    if (_pipeline != null) {
      try {
        await _pipeline;
      } catch (_) {}
      if (_previewUsable &&
          _state == CameraLiveState.previewing &&
          _player.isDisplayHealthy) {
        return;
      }
    }
    // Session looks "playing" but clock is frozen after camera state_change.
    if (_previewUsable &&
        _state == CameraLiveState.previewing &&
        !_player.isDisplayHealthy) {
      await recoverPreview(reason: 'stale-session');
      return;
    }
    if (_previewUsable && _state == CameraLiveState.previewing) return;

    final future = _runStartPreview();
    _pipeline = future;
    try {
      await future;
    } finally {
      if (identical(_pipeline, future)) {
        _pipeline = null;
      }
    }
  }

  Future<void> _runStartPreview() async {
    _errorMessage = null;
    _state = CameraLiveState.starting;
    notifyListeners();

    try {
      // Prefer resume over tear-down. Disposing the web player kills the WHEP
      // iframe and often leaves MediaMTX sessions around → 10s+ reconnects.
      final streamOk = _stream.state == VideoStreamState.playing;
      final playerOk = _player.state == VideoPlayerState.playing ||
          _player.state == VideoPlayerState.paused;

      if (streamOk && playerOk) {
        if (_player.state == VideoPlayerState.paused) {
          await _player.play();
        }
        _state = CameraLiveState.previewing;
        _errorMessage = null;
        notifyListeners();
        return;
      }

      if (!streamOk &&
          _stream.state != VideoStreamState.idle &&
          _stream.state != VideoStreamState.stopped) {
        await _stream.stop();
      }
      // Do not kill an in-flight RTSP open — SETUP/PLAY then RST freezes X1.
      final opening = _player.state == VideoPlayerState.initializing ||
          _player.state == VideoPlayerState.ready;
      if (!playerOk && !opening && _player.state != VideoPlayerState.idle) {
        await _player.disposePlayer();
      }

      await Future.wait<void>([
        if (!streamOk)
          () async {
            await _stream.start();
            await _waitForStreamPlaying();
          }(),
        _ensurePlaying(),
      ]);

      if (_stream.state == VideoStreamState.error) {
        _state = CameraLiveState.error;
        _errorMessage = _stream.lastError ?? 'Stream failed';
        notifyListeners();
        return;
      }

      if (_player.state == VideoPlayerState.error) {
        _state = CameraLiveState.error;
        _errorMessage = _player.errorMessage ?? 'Player failed';
        notifyListeners();
        return;
      }

      if (_stream.state == VideoStreamState.playing &&
          (_player.state == VideoPlayerState.playing ||
              _player.state == VideoPlayerState.paused ||
              _player.state == VideoPlayerState.ready ||
              _player.state == VideoPlayerState.initializing)) {
        _state = CameraLiveState.previewing;
        _errorMessage = null;
      } else if (_stream.state == VideoStreamState.playing) {
        // Stream up but player still idle — keep previewing; recovery will retry.
        _state = CameraLiveState.previewing;
        _errorMessage = null;
        unawaited(_ensurePlaying());
      } else if (_stream.state == VideoStreamState.error) {
        _state = CameraLiveState.error;
        _errorMessage = _stream.lastError ?? 'Stream failed';
      } else {
        _state = CameraLiveState.error;
        _errorMessage = 'Preview did not reach playing';
      }
      notifyListeners();
    } catch (error) {
      _state = CameraLiveState.error;
      _errorMessage = error.toString();
      notifyListeners();
    }
  }

  Future<void> _waitForStreamPlaying() async {
    if (_stream.state == VideoStreamState.playing ||
        _stream.state == VideoStreamState.error) {
      return;
    }
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      if (_stream.state == VideoStreamState.playing ||
          _stream.state == VideoStreamState.error) {
        return;
      }
    }
  }

  Future<void> _ensurePlaying() async {
    if (_player.state == VideoPlayerState.playing) return;
    await _player.play();
  }

  Future<void> stopPreview({bool releaseRemote = true}) async {
    if (_pipeline != null) {
      try {
        await _pipeline;
      } catch (_) {}
    }

    // Always run stop — Flutter idle does not mean MediaMTX RTSP is idle.
    final future = _runStopPreview(releaseRemote: releaseRemote);
    _pipeline = future;
    try {
      await future;
    } finally {
      if (identical(_pipeline, future)) {
        _pipeline = null;
      }
    }
  }

  Future<void> _runStopPreview({required bool releaseRemote}) async {
    _state = CameraLiveState.stopping;
    notifyListeners();

    try {
      // Web: leave MediaMTX attached (releaseRemote:false).
      // Android: disposePlayer(false) is a no-op; live pages release on pop.
      await _player.disposePlayer(releaseRemote: releaseRemote);
    } catch (_) {}
    try {
      await _stream.stop();
    } catch (_) {}

    _state = CameraLiveState.idle;
    _errorMessage = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _modeManager?.removeListener(_onCameraModeChanged);
    _modeManager = null;
    _player.onNeedsSessionRecover = null;
    _stream.removeListener(_onChildChanged);
    _player.removeListener(_onChildChanged);
    _pipeline = null;
    super.dispose();
  }
}
