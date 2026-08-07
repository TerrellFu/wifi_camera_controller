import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../events/camera_event.dart';
import '../../events/camera_event_type.dart';
import '../../services/camera_service.dart';
import '../../services/mock_camera_event_service.dart';
import '../../state/camera_live_manager.dart';
import '../../state/video_stream_state.dart';
import '../camera_feature_controller.dart';
import '../camera_feature_exit_policy.dart';
import '../camera_feature_type.dart';
import 'record_state.dart';

/// Stateful Record Feature — commands via [CameraService], state via [CameraEvent].
class RecordController extends ChangeNotifier
    implements CameraFeatureController {
  RecordController({
    required CameraService cameraService,
    CameraLiveManager? liveManager,
    MockCameraEventService? mockEventService,
  })  : _camera = cameraService,
        _live = liveManager,
        _mockEvents = mockEventService;

  final CameraService _camera;
  final CameraLiveManager? _live;
  final MockCameraEventService? _mockEvents;

  RecordState _recordState = RecordState.idle;
  String? _lastFilePath;
  String? _errorMessage;
  Completer<void>? _idleGate;
  DateTime? _recordingStartedAt;
  Timer? _elapsedTicker;

  RecordState get recordState => _recordState;

  String? get lastFilePath => _lastFilePath;

  String? get errorMessage => _errorMessage;

  bool get isBusy =>
      _recordState == RecordState.starting ||
      _recordState == RecordState.stopping;

  bool get isRecording => _recordState == RecordState.recording;

  /// Elapsed time while recording (and while stopping, until idle).
  Duration get recordingElapsed {
    final started = _recordingStartedAt;
    if (started == null) return Duration.zero;
    return DateTime.now().difference(started);
  }

  String get recordingElapsedLabel {
    final elapsed = recordingElapsed;
    final hours = elapsed.inHours.toString().padLeft(2, '0');
    final minutes = elapsed.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = elapsed.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  @override
  String get id => 'record';

  @override
  CameraFeatureType get type => CameraFeatureType.stateful;

  @override
  CameraFeatureExitPolicy get exitPolicy => CameraFeatureExitPolicy.waitForState;

  void _setRecordState(RecordState next) {
    if (_recordState == next) return;
    final previous = _recordState;
    _recordState = next;
    if (next == RecordState.recording && previous != RecordState.recording) {
      _startElapsedTimer();
    }
    if (next == RecordState.idle || next == RecordState.error) {
      _stopElapsedTimer();
    }
    if (next == RecordState.idle) {
      _idleGate?.complete();
      _idleGate = null;
    }
    notifyListeners();
  }

  void _startElapsedTimer() {
    _elapsedTicker?.cancel();
    _recordingStartedAt = DateTime.now();
    _elapsedTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      notifyListeners();
    });
  }

  void _stopElapsedTimer() {
    _elapsedTicker?.cancel();
    _elapsedTicker = null;
    _recordingStartedAt = null;
  }

  @override
  Future<void> enter() async {
    _errorMessage = null;
    _lastFilePath = null;
    _setRecordState(RecordState.idle);
    final live = _live;
    if (live == null || live.isPreviewing) return;

    // Video may already be visible (stream playing) while live.state is still
    // catching up — never block Feature enter / REC controls on preview.
    if (live.streamManager.state == VideoStreamState.playing) {
      unawaited(live.startPreview());
      return;
    }

    try {
      await live.startPreview().timeout(const Duration(seconds: 8));
    } on TimeoutException {
      // Preview can keep warming; Record UI must still become usable.
      unawaited(live.startPreview());
    }
  }

  @override
  Future<bool> canExit() async {
    return _recordState == RecordState.idle;
  }

  @override
  Future<void> exit() async {
    if (_recordState == RecordState.recording ||
        _recordState == RecordState.starting) {
      await stopRecord();
    }
    if (_recordState == RecordState.stopping) {
      await _waitUntilIdle();
    }
    if (_recordState != RecordState.idle &&
        _recordState != RecordState.error) {
      await _waitUntilIdle();
    }
    // Leave preview running for other modes; RecordPage may stop on dispose.
  }

  @override
  void onCameraEvent(CameraEvent event) {
    switch (event.type) {
      case CameraEventType.recordStarting:
        if (_recordState == RecordState.starting ||
            _recordState == RecordState.idle) {
          _errorMessage = null;
          _setRecordState(RecordState.recording);
        }
      case CameraEventType.recordComplete:
        if (_recordState == RecordState.stopping ||
            _recordState == RecordState.recording) {
          final param = event.param;
          if (param != null) {
            _lastFilePath = '$param';
          }
          _errorMessage = null;
          _setRecordState(RecordState.idle);
        }
      case CameraEventType.unknown:
        break;
    }
  }

  Future<void> startRecord() async {
    if (_recordState != RecordState.idle) return;
    _errorMessage = null;
    _lastFilePath = null;
    _setRecordState(RecordState.starting);
    try {
      await _camera.startRecord();
      _scheduleMockStarting();
    } catch (error) {
      _errorMessage = error.toString();
      _setRecordState(RecordState.error);
      rethrow;
    }
  }

  Future<void> stopRecord() async {
    if (_recordState != RecordState.recording &&
        _recordState != RecordState.starting) {
      return;
    }
    _errorMessage = null;
    _setRecordState(RecordState.stopping);
    try {
      final path = await _camera.stopRecord();
      if (path != null && path.isNotEmpty) {
        _lastFilePath = path;
      }
      _scheduleMockComplete();
    } catch (error) {
      _errorMessage = error.toString();
      _setRecordState(RecordState.error);
      rethrow;
    }
  }

  /// Chrome MockCameraEventService: synthesize notifications after commands.
  void _scheduleMockStarting() {
    final mock = _mockEvents;
    if (mock == null) return;
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 250), () {
        if (_recordState == RecordState.starting) {
          mock.emitRecordStarting();
        }
      }),
    );
  }

  void _scheduleMockComplete() {
    final mock = _mockEvents;
    if (mock == null) return;
    unawaited(
      Future<void>.delayed(const Duration(milliseconds: 250), () {
        if (_recordState == RecordState.stopping) {
          mock.emitRecordComplete(
            param: _lastFilePath ?? r'C:\VIDEOS\MOCK\SHOT0001.MP4',
          );
        }
      }),
    );
  }

  Future<void> _waitUntilIdle() async {
    if (_recordState == RecordState.idle) return;
    _idleGate ??= Completer<void>();
    await _idleGate!.future.timeout(
      const Duration(seconds: 30),
      onTimeout: () {
        throw TimeoutException('Timed out waiting for record to become idle');
      },
    );
  }

  void clearError() {
    if (_recordState == RecordState.error) {
      _errorMessage = null;
      _setRecordState(RecordState.idle);
    }
  }

  @override
  void dispose() {
    _stopElapsedTimer();
    super.dispose();
  }
}
