import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../events/camera_event.dart';
import '../../events/camera_event_type.dart';
import '../../models/adjust_direction.dart';
import '../../services/camera_service.dart';
import '../../state/camera_live_manager.dart';
import '../../state/camera_mode_manager.dart';
import '../../state/camera_operating_mode.dart';
import '../../state/video_stream_state.dart';
import '../camera_feature_controller.dart';
import '../camera_feature_exit_policy.dart';
import '../camera_feature_type.dart';

/// Transactional Window Adjust Feature.
///
/// Direction keys:
/// - short press → `Adjust:<Dir>`
/// - hold → `Adjust_Continuous:<Dir>`, release → `Adjust_Continuous:Stop`
///
/// Enter / exit (msg_id 2053):
/// - enter → `Adjust:Enter` (skipped if light-exit session still open) then preview
/// - exit → if only Enter was used, light exit (no `Adjust:Exit`, RTSP stays up).
///   Otherwise optional `Adjust_Continuous:Stop`, then `Adjust:Exit`.
class WindowAdjustController extends ChangeNotifier
    implements CameraFeatureController {
  WindowAdjustController({
    required CameraService cameraService,
    CameraLiveManager? liveManager,
    CameraModeManager? modeManager,
    this.holdThreshold = const Duration(milliseconds: 350),
  })  : _camera = cameraService,
        _live = liveManager,
        _modes = modeManager;

  final CameraService _camera;
  final CameraLiveManager? _live;
  final CameraModeManager? _modes;

  /// Press duration before switching from step to continuous adjust.
  final Duration holdThreshold;

  Timer? _holdTimer;
  AdjustDirection? _heldDirection;
  bool _continuousActive = false;
  int _pressGen = 0;
  bool _exiting = false;
  bool _exitAdjustSent = false;
  /// Camera still in Adjust after a light exit (Enter sent, no Exit yet).
  bool _adjustSessionOpen = false;
  /// User sent adjust commands beyond Enter — full Exit required on leave.
  bool _needsAdjustExit = false;
  String? _lastParam;
  String? _errorMessage;

  AdjustDirection? get heldDirection => _heldDirection;

  bool get isContinuous => _continuousActive;

  bool get isExiting => _exiting;

  /// True while exiting — pad stays usable during normal adjust commands.
  bool get isBusy => _exiting;

  String? get errorMessage => _errorMessage;

  String? get lastParam => _lastParam;

  String get statusLabel {
    final param = _lastParam;
    if (param == null || param.isEmpty) return 'Window Adjust';
    return param;
  }

  @override
  String get id => 'window';

  @override
  CameraFeatureType get type => CameraFeatureType.transactional;

  @override
  CameraFeatureExitPolicy get exitPolicy =>
      CameraFeatureExitPolicy.notifyAndExit;

  @override
  Future<void> enter() async {
    _errorMessage = null;
    _lastParam = null;
    _exitAdjustSent = false;
    _needsAdjustExit = false;
    notifyListeners();

    if (!_adjustSessionOpen) {
      await _send('Adjust:Enter', _camera.enterWindowAdjust);
      _adjustSessionOpen = true;
    } else {
      // ignore: avoid_print
      print('WindowAdjust: skip Adjust:Enter (session still open after light exit)');
    }

    final live = _live;
    if (live == null) return;

    // Keep-zone warm session: attach UI only. Never block Feature enter on
    // preview — LivePreview remounts the existing surface.
    if (live.isPausedForModeSwitch) {
      // Concurrent re-enter before exit finished resume — finish resume first.
      unawaited(live.resumeAfterCameraModeSwitch());
      return;
    }
    if (live.isPreviewing) {
      if (!live.isPreviewReady) {
        // ignore: avoid_print
        print(
          'WindowAdjust: previewing (briefly unhealthy after Exit) — '
          'keep session, no reopen',
        );
      }
      return;
    }

    if (live.isPreviewReady ||
        live.streamManager.state == VideoStreamState.playing) {
      unawaited(live.startPreview());
      return;
    }

    try {
      await live.startPreview().timeout(const Duration(seconds: 12));
    } on TimeoutException {
      // Leave the in-flight RTSP open. A second startPreview() dual-pulls :554.
    }
  }

  @override
  Future<bool> canExit() async => true;

  Future<void>? _exitInFlight;

  @override
  Future<void> exit() async {
    // Concurrent exits share one flight — Adjust:Exit at most once per enter.
    final inFlight = _exitInFlight;
    if (inFlight != null) return inFlight;

    final done = Completer<void>();
    _exitInFlight = done.future;
    _holdTimer?.cancel();
    _holdTimer = null;
    _pressGen++;
    _heldDirection = null;

    _exiting = true;
    _errorMessage = null;
    notifyListeners();
    try {
      if (_continuousActive) {
        _continuousActive = false;
        await _send('Adjust_Continuous:Stop', _camera.adjustContinuousStop);
      }

      if (!_needsAdjustExit) {
        // No direction commands — keep camera mode and RTSP warm (same as Record).
        // ignore: avoid_print
        print('WindowAdjust: light exit — skip Adjust:Exit');
        done.complete();
        return;
      }

      // Camera stops live RTP during Adjust:Exit mode switch. Keep :554 up
      // through idle→prerecording, then reopen RTSP (frozen mpv cannot be
      // saved by drop-buffers — that zeros display).
      final live = _live;
      if (live != null && !kIsWeb) {
        await live.pauseForCameraModeSwitch();
      }

      // Arm before Exit so we cannot miss idle → prerecording.
      final modes = _modes;
      final Future<void> settle = modes == null
          ? Future<void>.delayed(const Duration(milliseconds: 600))
          : modes.waitForNext(
              CameraOperatingMode.prerecording,
              timeout: const Duration(milliseconds: 2500),
            );

      if (!_exitAdjustSent) {
        _exitAdjustSent = true;
        // ignore: avoid_print
        print('WindowAdjust Adjust:Exit send (once per enter)');
        await _send('Adjust:Exit', _camera.exitWindowAdjust);
        live?.noteAdjustExitSent();
        _adjustSessionOpen = false;
      } else {
        // ignore: avoid_print
        print('WindowAdjust Adjust:Exit skipped (already sent)');
      }

      try {
        await settle;
        // ignore: avoid_print
        print('WindowAdjust: next state_change → prerecording');
      } on TimeoutException {
        // ignore: avoid_print
        print(
          'WindowAdjust: wait next prerecording timed out '
          '(have ${modes?.mode.wireName}) — resume anyway',
        );
      }

      if (live != null && !kIsWeb) {
        await live.resumeAfterCameraModeSwitch();
      } else if (live != null && kIsWeb) {
        await live.stopPreview(releaseRemote: false);
      }
      done.complete();
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
      done.completeError(error);
      rethrow;
    } finally {
      _exiting = false;
      _exitInFlight = null;
      notifyListeners();
    }
  }

  @override
  void onCameraEvent(CameraEvent event) {
    if (event.type == CameraEventType.connectionLost) {
      _adjustSessionOpen = false;
      _needsAdjustExit = false;
    }
  }

  /// Pointer down on a direction arrow.
  void onDirectionDown(AdjustDirection direction) {
    if (_exiting) return;

    _holdTimer?.cancel();
    final gen = ++_pressGen;
    _heldDirection = direction;
    _continuousActive = false;
    _errorMessage = null;

    _holdTimer = Timer(holdThreshold, () {
      unawaited(_beginContinuous(direction, gen));
    });
  }

  /// Pointer up / cancel — single step or continuous stop.
  Future<void> onDirectionUp() async {
    if (_exiting) return;

    _holdTimer?.cancel();
    _holdTimer = null;

    final wasContinuous = _continuousActive;
    final direction = _heldDirection;
    _pressGen++;
    _heldDirection = null;
    notifyListeners();

    if (wasContinuous) {
      _continuousActive = false;
      try {
        await _send('Adjust_Continuous:Stop', _camera.adjustContinuousStop);
      } catch (error) {
        _errorMessage = error.toString();
        notifyListeners();
      }
      return;
    }

    if (direction == null) return;
    try {
      await _send(direction.stepParam, () => _camera.adjustStep(direction));
    } catch (error) {
      _errorMessage = error.toString();
      notifyListeners();
    }
  }

  Future<void> _beginContinuous(AdjustDirection direction, int gen) async {
    if (gen != _pressGen || _heldDirection != direction || _exiting) {
      return;
    }
    _continuousActive = true;
    notifyListeners();
    try {
      await _send(
        direction.continuousParam,
        () => _camera.adjustContinuousStart(direction),
      );
    } catch (error) {
      _errorMessage = error.toString();
      _continuousActive = false;
      notifyListeners();
      return;
    }

    if (gen != _pressGen) {
      _continuousActive = false;
      try {
        await _send('Adjust_Continuous:Stop', _camera.adjustContinuousStop);
      } catch (_) {}
      notifyListeners();
    }
  }

  Future<void> _send(String param, Future<void> Function() action) async {
    if (param != 'Adjust:Enter' && param != 'Adjust:Exit') {
      _needsAdjustExit = true;
    }
    _lastParam = param;
    notifyListeners();
    await action();
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _holdTimer = null;
    super.dispose();
  }
}
