import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/video_stream_service.dart';
import 'video_stream_state.dart';

/// Global video preview monitor (media plane — independent of Control Plane).
class VideoStreamManager extends ChangeNotifier {
  VideoStreamManager(this._service) {
    final updates = _service.stateUpdates;
    if (updates != null) {
      _subscription = updates.listen(_onServiceState);
    }
  }

  final VideoStreamService _service;
  StreamSubscription<VideoStreamState>? _subscription;
  Future<void>? _inFlightStart;

  VideoStreamState _state = VideoStreamState.idle;
  String? _lastError;

  VideoStreamState get state => _state;

  String? get lastError => _lastError;

  bool get isPlaying =>
      _state == VideoStreamState.playing && _service.isPlaying;

  void _onServiceState(VideoStreamState next) {
    _state = next;
    if (next != VideoStreamState.error) {
      _lastError = null;
    }
    notifyListeners();
  }

  Future<void> start() async {
    if (_inFlightStart != null) {
      return _inFlightStart!;
    }
    if (_state == VideoStreamState.playing && _service.isPlaying) {
      return;
    }

    final run = _runStart();
    _inFlightStart = run;
    try {
      await run;
    } finally {
      if (identical(_inFlightStart, run)) {
        _inFlightStart = null;
      }
    }
  }

  Future<void> _runStart() async {
    _lastError = null;
    if (_service.stateUpdates == null) {
      _state = VideoStreamState.connecting;
      notifyListeners();
    }

    try {
      await _service.start();
      if (_service.stateUpdates == null) {
        _state = VideoStreamState.playing;
        _lastError = null;
        notifyListeners();
      } else if (_service.isPlaying && _state != VideoStreamState.playing) {
        // Broadcast delivery can lag one microtask; sync from service.
        _state = VideoStreamState.playing;
        _lastError = null;
        notifyListeners();
      }
    } catch (error) {
      _state = VideoStreamState.error;
      _lastError = error.toString();
      notifyListeners();
    }
  }

  Future<void> stop() async {
    _inFlightStart = null;
    try {
      await _service.stop();
    } catch (_) {
      // Always return to idle so UI can recover.
    }
    if (_service.stateUpdates == null) {
      _state = VideoStreamState.idle;
      _lastError = null;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _subscription = null;
    _inFlightStart = null;
    _service.stop();
    super.dispose();
  }
}
