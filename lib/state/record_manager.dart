import 'dart:async';

import 'package:flutter/foundation.dart';

import 'record_state.dart';

/// Mock record controller for Live View REC UI.
///
/// Does not touch CameraService / Bridge — Chrome-safe.
class RecordManager extends ChangeNotifier {
  RecordState _state = RecordState.idle;
  Duration _elapsed = Duration.zero;
  Timer? _timer;

  RecordState get state => _state;

  Duration get elapsed => _elapsed;

  bool get isRecording => _state == RecordState.recording;

  String get elapsedLabel {
    final hours = _elapsed.inHours.toString().padLeft(2, '0');
    final minutes = _elapsed.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = _elapsed.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  Future<void> startRecord() async {
    if (_state == RecordState.recording) return;
    _timer?.cancel();
    _elapsed = Duration.zero;
    _state = RecordState.recording;
    notifyListeners();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _elapsed += const Duration(seconds: 1);
      notifyListeners();
    });
  }

  Future<void> stopRecord() async {
    if (_state != RecordState.recording) return;
    _timer?.cancel();
    _timer = null;
    _state = RecordState.stopped;
    notifyListeners();
  }

  void reset() {
    _timer?.cancel();
    _timer = null;
    _elapsed = Duration.zero;
    _state = RecordState.idle;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
