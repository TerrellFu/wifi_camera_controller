import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../video/video_player_adapter.dart';
import '../video/video_player_state.dart';

/// Global player adapter manager (media plane — below [VideoStreamManager]).
class VideoPlayerManager extends ChangeNotifier {
  VideoPlayerManager(this._adapter) {
    _adapter.onVideoState = notifyListeners;
  }

  final VideoPlayerAdapter _adapter;

  VideoPlayerState _state = VideoPlayerState.idle;
  String? _errorMessage;
  Future<void>? _initializeFuture;
  Future<void>? _playPipeline;
  int _generation = 0;

  VideoPlayerState get state => _state;

  String? get errorMessage => _errorMessage;

  String? get lastError => _errorMessage;

  /// Adapter has produced a visible frame (or mock/web surface).
  bool get hasRenderedFrame => _adapter.hasRenderedFrame;

  /// Live clock recently advanced — false when the picture is frozen.
  bool get isDisplayHealthy => _adapter.isDisplayHealthy;

  set onNeedsSessionRecover(VoidCallback? cb) {
    _adapter.onNeedsSessionRecover = cb;
  }

  /// Hide stale / not-yet-painted frames behind the live-page spinner.
  void beginAwaitingFreshFrame() => _adapter.beginAwaitingFreshFrame();

  bool get isPausedForModeSwitch => _adapter.isPausedForModeSwitch;

  Future<void> pauseForCameraModeSwitch() async {
    await _adapter.pauseForCameraModeSwitch();
    if (_state == VideoPlayerState.playing) {
      _state = VideoPlayerState.paused;
      notifyListeners();
    }
  }

  Future<void> resumeAfterCameraModeSwitch() async {
    await _adapter.resumeAfterCameraModeSwitch();
    if (_state == VideoPlayerState.paused ||
        _state == VideoPlayerState.ready ||
        _state == VideoPlayerState.playing) {
      _state = VideoPlayerState.playing;
      notifyListeners();
    }
  }

  Widget buildView() => _adapter.buildView();

  Future<void> initialize() async {
    if (_state == VideoPlayerState.ready ||
        _state == VideoPlayerState.playing ||
        _state == VideoPlayerState.paused) {
      return;
    }
    if (_initializeFuture != null) {
      return _initializeFuture!;
    }

    final generation = _generation;
    _state = VideoPlayerState.initializing;
    _errorMessage = null;
    notifyListeners();

    final future = () async {
      try {
        await _adapter.initialize().timeout(const Duration(seconds: 15));
        if (generation != _generation) return;
        _state = VideoPlayerState.ready;
        _errorMessage = null;
        notifyListeners();
      } catch (error) {
        if (generation != _generation) return;
        _state = VideoPlayerState.error;
        _errorMessage = error.toString();
        notifyListeners();
      }
    }();

    _initializeFuture = future;
    try {
      await future;
    } finally {
      if (identical(_initializeFuture, future)) {
        _initializeFuture = null;
      }
    }
  }

  Future<void> play() async {
    if (_state == VideoPlayerState.playing) return;
    if (_playPipeline != null) return _playPipeline!;

    final generation = _generation;
    final future = () async {
      if (_state != VideoPlayerState.ready &&
          _state != VideoPlayerState.paused) {
        await initialize();
      }
      if (generation != _generation) return;
      if (_state != VideoPlayerState.ready &&
          _state != VideoPlayerState.paused) {
        return;
      }
      try {
        await _adapter.play().timeout(const Duration(seconds: 8));
        if (generation != _generation) return;
        _state = VideoPlayerState.playing;
        _errorMessage = null;
        notifyListeners();
      } catch (error) {
        if (generation != _generation) return;
        _state = VideoPlayerState.error;
        _errorMessage = error.toString();
        notifyListeners();
      }
    }();

    _playPipeline = future;
    try {
      await future;
    } finally {
      if (identical(_playPipeline, future)) {
        _playPipeline = null;
      }
    }
  }

  Future<void> pause() async {
    if (_state != VideoPlayerState.playing) return;
    final generation = _generation;
    try {
      await _adapter.pause();
      if (generation != _generation) return;
      _state = VideoPlayerState.paused;
      notifyListeners();
    } catch (error) {
      if (generation != _generation) return;
      _state = VideoPlayerState.error;
      _errorMessage = error.toString();
      notifyListeners();
    }
  }

  void showError(String message) {
    _state = VideoPlayerState.error;
    _errorMessage = message;
    notifyListeners();
  }

  Future<void> reset() async => disposePlayer();

  Future<void> disposePlayer({bool releaseRemote = true}) async {
    if (!releaseRemote) {
      // Keep camera RTSP / MediaMTX pull attached.
      // Android: media_kit dispose == TEARDOWN/:554 drop → freezes Camera-X1.
      // Web: dispose local WHEP view only; skip releaseRemoteSource.
      if (kIsWeb) {
        _generation++;
        _initializeFuture = null;
        _playPipeline = null;
        try {
          await _adapter.dispose().timeout(const Duration(seconds: 8));
        } catch (_) {}
        _state = VideoPlayerState.idle;
        _errorMessage = null;
        notifyListeners();
      }
      return;
    }

    _generation++;
    _initializeFuture = null;
    _playPipeline = null;
    try {
      await _adapter.dispose().timeout(const Duration(seconds: 8));
    } catch (_) {}
    try {
      await _adapter.releaseRemoteSource();
    } catch (_) {}
    _state = VideoPlayerState.idle;
    _errorMessage = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _generation++;
    _initializeFuture = null;
    _playPipeline = null;
    _adapter.dispose();
    super.dispose();
  }
}
