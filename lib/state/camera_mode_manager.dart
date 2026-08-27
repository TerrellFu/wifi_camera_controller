import 'dart:async';

import 'package:flutter/foundation.dart';

import '../events/camera_event.dart';
import '../events/camera_event_type.dart';
import '../repositories/camera_repository.dart';
import 'camera_event_manager.dart';
import 'camera_operating_mode.dart';

/// Tracks camera operating mode and gates Record/Adjust.
///
/// Sources (preferred order):
/// 1. Live SSE `state_change`
/// 2. msg_id 11 `camera_state` via [syncFromCamera] (authoritative poll)
/// 3. Bridge HTTP `state` on enter/exit/ensure (command settlement)
///
/// **Do not** poll msg_id 11 for mode while exiting Playback / Adjust / Settings:
/// `camera_state` can move through intermediate values. Sync after those exits
/// settle (Home enter / connect), or after Bridge has waited on the final
/// `state_change`.
class CameraModeManager extends ChangeNotifier {
  CameraModeManager({
    required CameraEventManager eventManager,
    required this._camera,
  }) {
    _sub = eventManager.events.listen(_onEvent);
  }

  final CameraRepository _camera;
  StreamSubscription<CameraEvent>? _sub;

  CameraOperatingMode _mode = CameraOperatingMode.unknown;

  CameraOperatingMode get mode => _mode;

  bool get isPrerecording => _mode == CameraOperatingMode.prerecording;
  bool get isPlaybackIdle => _mode == CameraOperatingMode.idle;

  void _onEvent(CameraEvent event) {
    if (event.type != CameraEventType.stateChange) return;
    applyWireState(event.param);
  }

  /// Apply a camera / Bridge wire state string (`idle`, `prerecording`, …).
  void applyWireState(Object? param) {
    final next = CameraOperatingModeX.fromParam(param);
    if (next == CameraOperatingMode.other) {
      // ignore: avoid_print
      print('CameraMode: wire state other param=$param');
    }
    if (_mode == next) return;
    // ignore: avoid_print
    print('CameraMode: $_mode → $next');
    _mode = next;
    notifyListeners();
  }

  /// Authoritative poll: msg_id 11 `camera_state` (via Bridge `/device-status`).
  ///
  /// Call when the camera is expected to be **settled** (connect, Home enter),
  /// not mid-exit from Playback / Adjust / Settings.
  Future<void> syncFromCamera() async {
    // ignore: avoid_print
    print('CameraMode: syncFromCamera (msg_id 11 camera_state)');
    final status = await _camera.getCameraStatus();
    final wire = status?.cameraState;
    if (wire == null || wire.isEmpty) {
      // ignore: avoid_print
      print('CameraMode: syncFromCamera — no camera_state in status');
      await syncFromBridgeCache();
      return;
    }
    applyWireState(wire);
  }

  /// Bridge cache only (`GET /camera/state`) — last notify / last msg_id 11.
  Future<void> syncFromBridgeCache() async {
    final state = await _camera.getOperatingState();
    if (state == null) {
      // ignore: avoid_print
      print('CameraMode: syncFromBridgeCache — no state yet');
      return;
    }
    applyWireState(state);
  }

  /// Block until [mode] (or timeout).
  Future<void> waitFor(
    CameraOperatingMode mode, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    if (_mode == mode) return;
    final completer = Completer<void>();
    void listener() {
      if (_mode == mode && !completer.isCompleted) {
        completer.complete();
      }
    }

    addListener(listener);
    try {
      if (_mode == mode) return;
      await completer.future.timeout(timeout);
    } on TimeoutException {
      throw TimeoutException(
        'Timed out waiting for camera mode ${mode.wireName} '
        '(have ${_mode.wireName})',
        timeout,
      );
    } finally {
      removeListener(listener);
    }
  }

  /// Wait for a **future** transition to [mode].
  ///
  /// Unlike [waitFor], does **not** return early if already in [mode].
  /// Use after commands that briefly leave and return (e.g. Adjust:Exit →
  /// idle → prerecording while App still showed prerecording).
  Future<void> waitForNext(
    CameraOperatingMode mode, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final completer = Completer<void>();
    void listener() {
      if (_mode == mode && !completer.isCompleted) {
        completer.complete();
      }
    }

    addListener(listener);
    try {
      await completer.future.timeout(timeout);
    } on TimeoutException {
      throw TimeoutException(
        'Timed out waiting for next ${mode.wireName} '
        '(have ${_mode.wireName})',
        timeout,
      );
    } finally {
      removeListener(listener);
    }
  }

  /// Leave Playback/FolderList if needed so Record / Adjust are safe.
  Future<void> ensurePrerecording({
    Duration timeout = const Duration(seconds: 12),
  }) async {
    if (_mode == CameraOperatingMode.prerecording) return;
    if (_mode == CameraOperatingMode.recording) {
      throw StateError(
        'Camera is recording — stop record before Record/Adjust',
      );
    }
    // ignore: avoid_print
    print('CameraMode: ensurePrerecording (have ${_mode.wireName})');
    final bridgeState = await _camera.ensurePrerecording();
    await _settleAfterCommand(
      CameraOperatingMode.prerecording,
      bridgeState: bridgeState,
      sseTimeout: const Duration(seconds: 2),
    );
  }

  /// Prefer live SSE; then Bridge command `state`; then settled msg_id 11 poll.
  Future<void> _settleAfterCommand(
    CameraOperatingMode want, {
    String? bridgeState,
    Duration sseTimeout = const Duration(seconds: 2),
  }) async {
    try {
      await waitFor(want, timeout: sseTimeout);
      return;
    } catch (_) {
      // SSE lag — fall through.
    }
    if (bridgeState != null) {
      applyWireState(bridgeState);
    }
    if (_mode != want) {
      // Command finished → camera should be settled; safe to query.
      await syncFromCamera();
    }
    if (_mode != want) {
      throw StateError(
        'Camera not in ${want.wireName} after command '
        '(have ${_mode.wireName}, bridgeState=$bridgeState)',
      );
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _sub = null;
    super.dispose();
  }
}
