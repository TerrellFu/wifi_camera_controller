import 'package:flutter/foundation.dart';

import '../models/camera_status.dart';
import '../repositories/camera_repository.dart';
import 'camera_connection_state.dart';

/// Global camera status + connection state (single app-wide instance).
///
/// Device status (TCP msg_id 11) is queried on every Home enter while connected
/// via [refreshOnHomeEnter]. No periodic polling.
class CameraStatusManager extends ChangeNotifier {
  CameraStatusManager(this._repository);

  final CameraRepository _repository;

  CameraStatus? _status;
  CameraConnectionState _connectionState = CameraConnectionState.disconnected;
  bool _refreshing = false;
  String? _lastError;

  /// Armed only by [refreshOnHomeEnter]; consumed by the next [refresh].
  bool _homeEnterOneShot = false;

  CameraStatus? get status => _status;

  CameraConnectionState get connectionState => _connectionState;

  String? get lastError => _lastError;

  bool get isConnected =>
      _connectionState == CameraConnectionState.connected;

  /// Kept for callers that used the old monitoring flag (= session connected).
  bool get isMonitoring => isConnected;

  void setConnecting() {
    _connectionState = CameraConnectionState.connecting;
    _lastError = null;
    notifyListeners();
  }

  void setError([String? message]) {
    _connectionState = CameraConnectionState.error;
    _lastError = message;
    notifyListeners();
  }

  /// Call after [CameraRepository.connect] succeeds — marks connected only.
  /// Does **not** query device status (Home entry does that).
  Future<void> startMonitoring() async {
    _connectionState = CameraConnectionState.connected;
    _lastError = null;
    _homeEnterOneShot = false;
    notifyListeners();
  }

  /// Call after [CameraRepository.disconnect] (or on fatal session loss).
  void stopMonitoring() {
    _status = null;
    _connectionState = CameraConnectionState.disconnected;
    _lastError = null;
    _refreshing = false;
    _homeEnterOneShot = false;
    notifyListeners();
  }

  /// Align connection flag with Bridge `/session` only — never queries status.
  Future<void> syncWithSession() async {
    final camera = await _repository.getStatus();
    if (camera.isConnected) {
      if (_connectionState != CameraConnectionState.connected) {
        _connectionState = CameraConnectionState.connected;
        _lastError = null;
        notifyListeners();
      }
    } else if (_connectionState != CameraConnectionState.disconnected ||
        _status != null) {
      stopMonitoring();
    }
  }

  /// Entering Home while session is connected → always query device status once.
  Future<void> refreshOnHomeEnter() async {
    final camera = await _repository.getStatus();
    if (!camera.isConnected) {
      if (_connectionState != CameraConnectionState.disconnected ||
          _status != null) {
        stopMonitoring();
      }
      return;
    }
    _connectionState = CameraConnectionState.connected;
    _lastError = null;
    notifyListeners();
    _homeEnterOneShot = true;
    await refresh();
  }

  /// One-shot device status query. Blocked unless armed by [refreshOnHomeEnter].
  Future<void> refresh() async {
    if (!_homeEnterOneShot) {
      // ignore: avoid_print
      print('CameraStatusManager.refresh blocked (not home-enter one-shot)');
      return;
    }
    _homeEnterOneShot = false;

    if (_refreshing) return;
    if (_connectionState != CameraConnectionState.connected) return;

    _refreshing = true;
    try {
      // ignore: avoid_print
      print('CameraStatusManager: one-shot getCameraStatus (home enter)');
      final next = await _repository.getCameraStatus();
      if (next != null) {
        _status = next;
        _lastError = null;
      } else {
        _lastError = 'Camera status unavailable';
      }
      notifyListeners();
    } catch (error) {
      _lastError = error.toString();
      notifyListeners();
    } finally {
      _refreshing = false;
    }
  }

  /// Apply a status snapshot pushed by the camera (Event path — no query).
  void applyStatus(CameraStatus status) {
    _status = status;
    _lastError = null;
    if (_connectionState != CameraConnectionState.connected) {
      _connectionState = CameraConnectionState.connected;
    }
    notifyListeners();
  }
}
