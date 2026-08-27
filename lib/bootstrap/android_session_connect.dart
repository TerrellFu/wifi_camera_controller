import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import '../app/app_dependencies.dart';
import '../platform/device_wifi.dart';

/// Android manual Wi‑Fi + START_SESSION (no in-app Wi‑Fi join).
class AndroidSessionConnect {
  AndroidSessionConnect._();

  static bool pendingWifiSettingsReturn = false;
  static bool _sessionInFlight = false;

  static bool get sessionInFlight => _sessionInFlight;

  static void cancelPending() {
    pendingWifiSettingsReturn = false;
  }

  /// Cold start: quick attempt if already on camera AP.
  static Future<void> tryOnLaunch() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      // ignore: avoid_print
      print('Launch: try START_SESSION (quick Wi‑Fi check)');
      final ok = await runStartSession(wifiPollAttempts: 3);
      // ignore: avoid_print
      print(ok ? 'Launch: START_SESSION OK' : 'Launch: no session');
    } catch (error) {
      // ignore: avoid_print
      print('Launch: no session ($error)');
    }
  }

  /// Home Connect (disconnected): open system Wi‑Fi settings or START_SESSION.
  static Future<void> startFromHome() async {
    if (kIsWeb || !Platform.isAndroid) return;
    if (_sessionInFlight) return;

    if (await DeviceWifi.isOnCameraSubnet()) {
      await runStartSession();
      return;
    }

    pendingWifiSettingsReturn = true;
    await DeviceWifi.openWifiSettings();
  }

  /// After user returns from system Wi‑Fi settings.
  static Future<bool> completeAfterWifiSettings() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    if (!pendingWifiSettingsReturn) return false;
    pendingWifiSettingsReturn = false;

    if (AppDependencies.statusManager.isConnected) {
      return true;
    }

    if (!await DeviceWifi.isOnCameraSubnet()) {
      throw StateError(
        'Still not on camera Wi‑Fi (need 192.168.42.x). '
        'Turn off mobile data, connect the camera SSID in Settings, '
        'then tap Connect again.',
      );
    }

    return runStartSession();
  }

  static Future<bool> runStartSession({
    int wifiPollAttempts = 24,
  }) async {
    if (_sessionInFlight) return AppDependencies.statusManager.isConnected;
    _sessionInFlight = true;
    try {
      AppDependencies.statusManager.setConnecting();
      final ok = await AppDependencies.camera.connect(
        wifiPollAttempts: wifiPollAttempts,
      );
      if (!ok) {
        AppDependencies.statusManager.setError('Connect failed');
        return false;
      }
      await AppDependencies.statusManager.startMonitoring();
      // Mode + battery: Home `_load(queryDeviceStatus: true)` does one msg_id 11.
      // Do not syncFromCamera here — that would double-query.
      return true;
    } catch (error) {
      final message = error.toString()
          .replaceFirst('Bad state: ', '')
          .replaceFirst('Exception: ', '');
      AppDependencies.statusManager.setError(message);
      rethrow;
    } finally {
      _sessionInFlight = false;
    }
  }

  static Future<void> disconnectFromHome() async {
    AndroidSessionConnect.cancelPending();
    await AppDependencies.cameraLiveManager.stopPreview(
      releaseRemote: !kIsWeb,
    );
    await AppDependencies.camera.disconnect();
    AppDependencies.statusManager.stopMonitoring();
  }
}
