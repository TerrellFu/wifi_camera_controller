import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../events/camera_event.dart';
import '../../models/adjust_direction.dart';
import '../../services/camera_service.dart';
import '../../state/camera_live_manager.dart';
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
/// Exit (camera protocol — same order as other apps):
/// 1) optional `Adjust_Continuous:Stop` if still holding
/// 2) `Exit_Adjust` first (while RTSP may still be live)
/// 3) then tear down local preview UI only — never force-kill MediaMTX here
class WindowAdjustController extends ChangeNotifier
    implements CameraFeatureController {
  WindowAdjustController({
    required CameraService cameraService,
    CameraLiveManager? liveManager,
    this.holdThreshold = const Duration(milliseconds: 350),
  })  : _camera = cameraService,
        _live = liveManager;

  final CameraService _camera;
  final CameraLiveManager? _live;

  /// Press duration before switching from step to continuous adjust.
  final Duration holdThreshold;

  Timer? _holdTimer;
  AdjustDirection? _heldDirection;
  bool _continuousActive = false;
  int _pressGen = 0;
  bool _exiting = false;
  bool _exitAdjustSent = false;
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
    notifyListeners();
    final live = _live;
    if (live == null || live.isPreviewing) return;

    if (live.streamManager.state == VideoStreamState.playing) {
      unawaited(live.startPreview());
      return;
    }

    try {
      await live.startPreview().timeout(const Duration(seconds: 8));
    } on TimeoutException {
      unawaited(live.startPreview());
    }
  }

  @override
  Future<bool> canExit() async => true;

  Future<void>? _exitInFlight;

  @override
  Future<void> exit() async {
    // Concurrent exits share one flight — Exit_Adjust at most once per enter.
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

      // Protocol: Exit_Adjust first, then leave UI. Do not stop MediaMTX /
      // hard-detach RTSP around this command — that path freezes Camera-X1.
      // Flag set before await so a second enter-cycle is required to send again.
      if (!_exitAdjustSent) {
        _exitAdjustSent = true;
        // ignore: avoid_print
        print('WindowAdjust Exit_Adjust: send (once per enter)');
        await _send('Exit_Adjust:', _camera.exitWindowAdjust);
      } else {
        // ignore: avoid_print
        print('WindowAdjust Exit_Adjust: skipped (already sent)');
      }

      final live = _live;
      if (live != null) {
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
  void onCameraEvent(CameraEvent event) {}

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
