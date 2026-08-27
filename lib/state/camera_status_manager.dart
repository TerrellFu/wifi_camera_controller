import 'dart:async';

import 'package:flutter/foundation.dart';

import '../events/camera_event.dart';
import '../events/camera_event_type.dart';
import '../models/camera_status.dart';
import '../repositories/camera_repository.dart';
import 'camera_connection_state.dart';
import 'camera_event_manager.dart';

/// Global camera status + connection state (single app-wide instance).
///
/// Device status (TCP msg_id 11) is queried on every Home enter while connected
/// via [refreshOnHomeEnter]. Battery updates arrive via `battery_change`
/// (msg_id 7) on the shared Bridge SSE → [CameraEventManager] path.
///
/// UI: listeners use [ChangeNotifier] only — no extra ValueNotifier / frame hacks.
class CameraStatusManager extends ChangeNotifier {
  CameraStatusManager(
    this._repository, {
    CameraEventManager? eventManager,
  }) {
    bindEventManager(eventManager);
  }

  final CameraRepository _repository;

  CameraEventManager? _eventManager;
  VoidCallback? _hookRemover;

  CameraStatus? _status;
  CameraConnectionState _connectionState = CameraConnectionState.disconnected;
  bool _refreshing = false;
  String? _lastError;
  bool _disposed = false;
  bool _homeEnterOneShot = false;

  /// Incremented on Heart_Beat / TCP session loss (UI navigation listens).
  int _connectionLostSeq = 0;
  int get connectionLostSeq => _connectionLostSeq;

  /// Battery from SSE before the first msg_id 11 [status] exists.
  int? _pendingBatteryLevel;

  CameraStatus? get status {
    final current = _status;
    if (current == null) return null;
    final pending = _pendingBatteryLevel;
    if (pending == null || current.batteryLevel == pending) return current;
    return current.copyWith(batteryLevel: pending);
  }

  CameraConnectionState get connectionState => _connectionState;
  String? get lastError => _lastError;
  bool get isConnected =>
      _connectionState == CameraConnectionState.connected;
  bool get isMonitoring => isConnected;

  /// Subscribe to [CameraEventManager] for `battery_change` (sync hook only).
  void bindEventManager(CameraEventManager? eventManager) {
    if (identical(_eventManager, eventManager) && _hookRemover != null) {
      return;
    }
    _tearDownEventManager();
    _eventManager = eventManager;
    if (eventManager == null) return;
    _hookRemover = eventManager.addHook(_onCameraEvent);
  }

  void _tearDownEventManager() {
    _hookRemover?.call();
    _hookRemover = null;
  }

  void _onCameraEvent(CameraEvent event) {
    final isLost = event.type == CameraEventType.connectionLost ||
        event.rawType == 'connection_lost';
    if (isLost) {
      // ignore: avoid_print
      print('CameraStatus: connection_lost param=${event.param}');
      markConnectionLost(
        event.param == null ? 'Connection lost' : 'Connection lost (${event.param})',
      );
      return;
    }

    final isBattery = event.type == CameraEventType.batteryChange ||
        event.rawType == 'battery_change';
    if (!isBattery) return;
    final raw = event.param;
    final level = raw is int
        ? raw
        : int.tryParse('${raw ?? ''}'.trim());
    if (level == null) return;
    // ignore: avoid_print
    print('CameraStatus: battery_change from EventManager level=$level');
    applyBatteryLevel(level);
  }

  /// Heart_Beat / TCP drop: clear session locally and notify UI listeners.
  void markConnectionLost([String? message]) {
    try {
      _repository.noteSessionLost();
    } catch (_) {}
    _status = null;
    _pendingBatteryLevel = null;
    _connectionState = CameraConnectionState.disconnected;
    _lastError = message ?? 'Connection lost';
    _refreshing = false;
    _homeEnterOneShot = false;
    _connectionLostSeq++;
    _notifyUi();
  }

  /// Apply battery grade from async `battery_change` (param 0–5).
  void applyBatteryLevel(int level) {
    final clamped = level.clamp(0, CameraStatus.maxBatteryLevel);
    if (_pendingBatteryLevel == clamped &&
        (_status == null || _status!.batteryLevel == clamped)) {
      return;
    }
    _pendingBatteryLevel = clamped;
    if (_status != null && _status!.batteryLevel != clamped) {
      // ignore: avoid_print
      print(
        'CameraStatus: battery ${_status!.batteryLevel} → $clamped '
        '(battery_change)',
      );
      _status = _status!.copyWith(batteryLevel: clamped);
    } else if (_status == null) {
      // ignore: avoid_print
      print('CameraStatus: battery_change=$clamped (pending, no status yet)');
    }
    _lastError = null;
    _notifyUi();
  }

  void _notifyUi() {
    if (_disposed) return;
    notifyListeners();
  }

  void setConnecting() {
    _connectionState = CameraConnectionState.connecting;
    _lastError = null;
    _notifyUi();
  }

  void setError([String? message]) {
    _connectionState = CameraConnectionState.error;
    _lastError = message;
    _notifyUi();
  }

  Future<void> startMonitoring() async {
    _connectionState = CameraConnectionState.connected;
    _lastError = null;
    _notifyUi();
  }

  void stopMonitoring() {
    _status = null;
    _pendingBatteryLevel = null;
    _connectionState = CameraConnectionState.disconnected;
    _lastError = null;
    _refreshing = false;
    _homeEnterOneShot = false;
    _notifyUi();
  }

  Future<void> syncWithSession() async {
    final camera = await _repository.getStatus();
    if (camera.isConnected) {
      if (_connectionState != CameraConnectionState.connected) {
        _connectionState = CameraConnectionState.connected;
        _lastError = null;
        _notifyUi();
      }
    } else if (_connectionState != CameraConnectionState.disconnected ||
        _status != null) {
      stopMonitoring();
    }
  }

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
    _notifyUi();
    _homeEnterOneShot = true;
    await refresh();
  }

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
        // Device status (msg_id 11) is source of truth on Home enter.
        // Includes camera_state — apply mode only here (settled), not mid-exit.
        _status = next;
        _pendingBatteryLevel = next.batteryLevel;
        _lastError = null;
        _notifyUi();
      } else {
        _lastError = 'Camera status unavailable';
        _notifyUi();
      }
    } catch (error) {
      _lastError = error.toString();
      _notifyUi();
    } finally {
      _refreshing = false;
    }
  }

  void applyStatus(CameraStatus status) {
    _status = status;
    _pendingBatteryLevel = status.batteryLevel;
    _lastError = null;
    if (_connectionState != CameraConnectionState.connected) {
      _connectionState = CameraConnectionState.connected;
    }
    _notifyUi();
  }

  @override
  void dispose() {
    _disposed = true;
    _tearDownEventManager();
    _eventManager = null;
    super.dispose();
  }
}
