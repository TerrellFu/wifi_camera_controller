import 'dart:async';

import 'package:flutter/foundation.dart';

import '../video/video_player_state.dart';
import 'camera_live_state.dart';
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
  }

  final VideoStreamManager _stream;
  final VideoPlayerManager _player;

  CameraLiveState _state = CameraLiveState.idle;
  String? _errorMessage;
  Future<void>? _pipeline;
  var _recoveringPlay = false;

  CameraLiveState get state => _state;

  String? get errorMessage => _errorMessage;

  VideoStreamManager get streamManager => _stream;

  VideoPlayerManager get playerManager => _player;

  bool get isPreviewing => _state == CameraLiveState.previewing;

  bool get isBusy =>
      _state == CameraLiveState.starting ||
      _state == CameraLiveState.stopping ||
      _pipeline != null;

  void _onChildChanged() {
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
    if ((_state == CameraLiveState.previewing ||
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

    notifyListeners();
  }

  Future<void> startPreview() async {
    if (_pipeline != null) {
      try {
        await _pipeline!.timeout(const Duration(seconds: 8));
      } catch (_) {}
      if (_state == CameraLiveState.previewing &&
          _stream.state == VideoStreamState.playing &&
          (_player.state == VideoPlayerState.playing ||
              _player.state == VideoPlayerState.paused)) {
        return;
      }
    }
    if (_state == CameraLiveState.previewing &&
        _stream.state == VideoStreamState.playing &&
        (_player.state == VideoPlayerState.playing ||
            _player.state == VideoPlayerState.paused)) {
      return;
    }

    final future = _runStartPreview();
    _pipeline = future;
    try {
      await future.timeout(const Duration(seconds: 10));
    } on TimeoutException {
      // Allow UI to proceed; recovery path may still bring player up.
      if (_stream.state == VideoStreamState.playing) {
        _state = CameraLiveState.previewing;
        notifyListeners();
      }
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
      // Only dispose a broken / non-idle player that is not already playing.
      if (!playerOk && _player.state != VideoPlayerState.idle) {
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
    if (_player.state == VideoPlayerState.playing ||
        _player.state == VideoPlayerState.error) {
      return;
    }
    // One quick retry only (stale dispose race).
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
    _stream.removeListener(_onChildChanged);
    _player.removeListener(_onChildChanged);
    _pipeline = null;
    super.dispose();
  }
}
