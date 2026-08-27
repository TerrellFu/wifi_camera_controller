import 'dart:async';

import 'package:flutter/foundation.dart';

import '../events/camera_event.dart';
import '../features/camera_feature_controller.dart';
import '../features/camera_feature_exit_policy.dart';
import '../features/camera_feature_state.dart';
import '../features/record/record_controller.dart';
import '../features/window/window_adjust_controller.dart';
import '../services/camera_service.dart';
import '../services/mock_camera_event_service.dart';
import 'camera_event_manager.dart';
import 'camera_live_manager.dart';
import 'camera_mode_manager.dart';

/// Owns the current Camera Feature lifecycle.
///
/// Pages only call [enterFeature] / [requestExit] — they do not manage
/// Feature state, Camera state, or exit policy themselves.
class CameraFeatureManager extends ChangeNotifier {
  CameraFeatureManager({
    this._liveManager,
    this._eventManager,
    this._cameraService,
    this._modeManager,
    this._mockEventService,
  }) {
    final events = _eventManager;
    if (events != null) {
      _eventSub = events.events.listen(_dispatchCameraEvent);
    }
  }

  final CameraLiveManager? _liveManager;
  final CameraEventManager? _eventManager;
  final CameraService? _cameraService;
  final CameraModeManager? _modeManager;
  final MockCameraEventService? _mockEventService;

  CameraFeatureController? _current;
  RecordController? _recordController;
  WindowAdjustController? _windowAdjustController;
  CameraFeatureState _state = CameraFeatureState.idle;
  String? _errorMessage;
  Future<void>? _pipeline;
  StreamSubscription? _eventSub;

  /// Optional live session shared by Features (preview).
  CameraLiveManager? get liveManager => _liveManager;

  CameraFeatureController? get currentFeature => _current;

  /// Lazily created / cached Record Feature controller.
  RecordController get recordController {
    final existing = _recordController;
    if (existing != null) return existing;

    final camera = _cameraService;
    if (camera == null) {
      throw StateError('CameraService required for RecordController');
    }
    final created = RecordController(
      cameraService: camera,
      liveManager: _liveManager,
      mockEventService: _mockEventService,
    );
    _recordController = created;
    return created;
  }

  /// Lazily created / cached Window Adjust Feature controller.
  WindowAdjustController get windowAdjustController {
    final existing = _windowAdjustController;
    if (existing != null) return existing;

    final camera = _cameraService;
    if (camera == null) {
      throw StateError('CameraService required for WindowAdjustController');
    }
    final created = WindowAdjustController(
      cameraService: camera,
      liveManager: _liveManager,
      modeManager: _modeManager,
    );
    _windowAdjustController = created;
    return created;
  }

  CameraFeatureState get state => _state;

  String? get errorMessage => _errorMessage;

  bool get hasActiveFeature =>
      _current != null &&
      (_state == CameraFeatureState.active ||
          _state == CameraFeatureState.entering ||
          _state == CameraFeatureState.exiting);

  void _dispatchCameraEvent(CameraEvent event) {
    final feature = _current;
    if (feature == null) return;
    // Include entering: preview warm-up can still be running when REC is shown
    // after enter timeout, and record notifications must not be dropped.
    if (_state != CameraFeatureState.active &&
        _state != CameraFeatureState.entering &&
        _state != CameraFeatureState.exiting) {
      return;
    }
    feature.onCameraEvent(event);
  }

  Future<void> enterFeature(CameraFeatureController feature) async {
    if (_pipeline != null) {
      try {
        await _pipeline!.timeout(const Duration(seconds: 8));
      } catch (_) {
        _pipeline = null;
      }
    }

    // Re-entering the same active Feature (e.g. fast Record re-open).
    if (_state == CameraFeatureState.active && _current?.id == feature.id) {
      return;
    }

    if (_state == CameraFeatureState.exiting) {
      try {
        await (_pipeline ?? Future<void>.value())
            .timeout(const Duration(seconds: 3));
      } catch (_) {
        _pipeline = null;
        _current = null;
        _state = CameraFeatureState.idle;
        notifyListeners();
      }
    }

    if (_state != CameraFeatureState.idle &&
        _state != CameraFeatureState.error) {
      // Best-effort clear leftover session so Feature is not stuck spinner.
      if (_current?.id == feature.id) {
        _current = null;
        _state = CameraFeatureState.idle;
        _pipeline = null;
        notifyListeners();
      } else {
        throw StateError(
          'Cannot enter feature while state is $_state (current=${_current?.id})',
        );
      }
    }

    final future = _runEnter(feature);
    _pipeline = future;
    try {
      await future;
    } finally {
      if (identical(_pipeline, future)) {
        _pipeline = null;
      }
    }
  }

  Future<void> _runEnter(CameraFeatureController feature) async {
    _errorMessage = null;
    _current = feature;
    _state = CameraFeatureState.entering;
    notifyListeners();

    try {
      await feature.enter();
      _state = CameraFeatureState.active;
      _errorMessage = null;
      notifyListeners();
    } catch (error) {
      _state = CameraFeatureState.error;
      _errorMessage = error.toString();
      _current = null;
      notifyListeners();
      rethrow;
    }
  }

  /// Page-facing exit API.
  Future<void> requestExit() => exitFeature();

  Future<void> exitFeature() async {
    final feature = _current;
    if (feature == null || _state == CameraFeatureState.idle) {
      return;
    }

    // Join in-flight exit — never start a second _runExit (would re-enter
    // feature.exit() after the first finished and _exiting cleared).
    if (_state == CameraFeatureState.exiting) {
      final pipeline = _pipeline;
      if (pipeline != null) {
        try {
          await pipeline;
        } catch (_) {}
      }
      return;
    }

    // Already safe to leave — do not wait on an unrelated in-flight pipeline.
    final canLeaveNow =
        _state == CameraFeatureState.active && await feature.canExit();
    if (!canLeaveNow && _pipeline != null) {
      try {
        await _pipeline;
      } catch (_) {}
    }

    final current = _current;
    if (current == null ||
        _state == CameraFeatureState.idle ||
        _state == CameraFeatureState.exiting) {
      return;
    }

    final future = _runExit(current);
    _pipeline = future;
    try {
      await future;
    } finally {
      if (identical(_pipeline, future)) {
        _pipeline = null;
      }
    }
  }

  Future<void> _runExit(CameraFeatureController feature) async {
    _errorMessage = null;
    _state = CameraFeatureState.exiting;
    notifyListeners();

    try {
      switch (feature.exitPolicy) {
        case CameraFeatureExitPolicy.waitForState:
          await feature.exit();
          await _waitUntilCanExit(feature);
        case CameraFeatureExitPolicy.notifyAndExit:
          await feature.exit();
      }

      _current = null;
      _state = CameraFeatureState.idle;
      _errorMessage = null;
      notifyListeners();
    } catch (error) {
      _state = CameraFeatureState.error;
      _errorMessage = error.toString();
      notifyListeners();
      rethrow;
    }
  }

  Future<void> _waitUntilCanExit(CameraFeatureController feature) async {
    const maxAttempts = 200;
    for (var i = 0; i < maxAttempts; i++) {
      if (await feature.canExit()) return;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    throw TimeoutException(
      'Feature ${feature.id} did not reach a safe exit state',
    );
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _eventSub = null;
    _pipeline = null;
    _current = null;
    _recordController?.dispose();
    _recordController = null;
    _windowAdjustController?.dispose();
    _windowAdjustController = null;
    super.dispose();
  }
}
