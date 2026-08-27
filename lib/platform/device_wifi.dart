import 'dart:io';

import 'package:flutter/services.dart';

/// Camera AP Wi‑Fi helpers (Android only).
class DeviceWifi {
  DeviceWifi._();

  static const _channel = MethodChannel('wifi_camera_controller/wifi');
  static const _logTag = 'ConnectWifi';

  static void _log(String message) {
    // ignore: avoid_print
    print('$_logTag: $message');
  }

  /// Push a native network snapshot to logcat (tag CameraWifiHelper).
  static Future<Map<String, dynamic>?> logNetworkSnapshot(String reason) async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _channel
          .invokeMapMethod<String, dynamic>('logNetworkSnapshot', reason)
          .timeout(const Duration(seconds: 3));
      _log('snapshot($reason) → $raw');
      return raw;
    } catch (error) {
      _log('snapshot($reason) failed: $error');
      return null;
    }
  }

  /// Current Wi‑Fi SSID on the phone. Web / desktop return null.
  static Future<String?> currentSsid() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _channel
          .invokeMethod<String>('getSsid')
          .timeout(const Duration(seconds: 3));
      return _clean(raw);
    } catch (_) {
      return null;
    }
  }

  /// True when the phone has a DHCP address on the Camera-X1 AP subnet.
  static Future<bool> isOnCameraSubnet() async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel
          .invokeMethod<bool>('isOnCameraSubnet')
          .timeout(const Duration(seconds: 3));
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  /// Bind app traffic to the camera Wi‑Fi (192.168.42.x) — avoids mobile data route.
  static Future<bool> bindToCameraNetwork() async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel
          .invokeMethod<bool>('bindToCameraNetwork')
          .timeout(const Duration(seconds: 3));
      _log('bindToCameraNetwork → ${ok == true}');
      return ok == true;
    } catch (error) {
      _log('bindToCameraNetwork failed: $error');
      return false;
    }
  }

  /// Client DHCP address on the camera AP subnet, if any.
  static Future<String?> clientIpOnCameraSubnet() async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _channel
          .invokeMethod<String>('getClientIp')
          .timeout(const Duration(seconds: 3));
      final text = (raw ?? '').trim();
      return text.isEmpty ? null : text;
    } catch (_) {
      return null;
    }
  }

  /// Native TCP probe on the bound camera network (before Dart Socket.connect).
  static Future<bool> probeCameraTcp({
    String host = '192.168.42.1',
    int port = 7878,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel
          .invokeMethod<bool>('probeCameraTcp', {
        'host': host,
        'port': port,
      }).timeout(const Duration(seconds: 6));
      _log('probeCameraTcp $host:$port → ${ok == true}');
      return ok == true;
    } catch (error) {
      _log('probeCameraTcp failed: $error');
      return false;
    }
  }

  /// Open system Wi‑Fi settings (manual camera AP join).
  static Future<void> openWifiSettings() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('openWifiSettings');
    } catch (_) {}
  }

  /// Bind to camera Wi‑Fi when user joined manually in system settings.
  static Future<CameraRouteStatus> prepareCameraRoute() async {
    if (!Platform.isAndroid) {
      return const CameraRouteStatus(bound: false);
    }
    try {
      final raw = await _channel
          .invokeMapMethod<String, dynamic>('prepareCameraRoute')
          .timeout(const Duration(seconds: 5));
      if (raw == null) {
        _log('prepareCameraRoute → null');
        return const CameraRouteStatus(bound: false);
      }
      final status = CameraRouteStatus.fromMap(raw);
      _log(
        'prepareCameraRoute → bound=${status.bound} '
        'ip=${status.clientIp} ssid=${status.ssid}',
      );
      return status;
    } catch (error) {
      _log('prepareCameraRoute failed: $error');
      return const CameraRouteStatus(bound: false);
    }
  }

  /// Release held camera Wi‑Fi network request (Disconnect).
  static Future<void> releaseCameraNetwork() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('releaseCameraNetwork');
    } catch (_) {}
  }

  /// Wait until DHCP on the camera AP subnet (after join).
  static Future<bool> waitForCameraSubnet({
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (!Platform.isAndroid) return false;
    final end = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(end)) {
      if (await isOnCameraSubnet()) return true;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  /// Join the camera AP. Android 10+ shows a system confirmation sheet.
  static Future<CameraWifiJoinResult> joinCameraWifi({
    required String ssid,
    String? password,
  }) async {
    if (!Platform.isAndroid) {
      return const CameraWifiJoinResult(
        ok: false,
        error: 'Wi‑Fi join is Android-only',
      );
    }
    final trimmed = ssid.trim();
    if (trimmed.isEmpty) {
      return const CameraWifiJoinResult(
        ok: false,
        error: 'Enter the camera Wi‑Fi name (SSID)',
      );
    }
    try {
      final raw = await _channel
          .invokeMapMethod<String, dynamic>('connectToCameraWifi', {
        'ssid': trimmed,
        if (password != null && password.isNotEmpty) 'password': password,
      }).timeout(const Duration(seconds: 45));
      if (raw == null) {
        return const CameraWifiJoinResult(
          ok: false,
          error: 'Wi‑Fi join returned no result',
        );
      }
      return CameraWifiJoinResult.fromMap(raw);
    } on PlatformException catch (error) {
      return CameraWifiJoinResult(
        ok: false,
        error: error.message ?? error.code,
      );
    } catch (error) {
      return CameraWifiJoinResult(ok: false, error: error.toString());
    }
  }

  static String? _clean(String? raw) {
    var text = (raw ?? '').trim();
    if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
      text = text.substring(1, text.length - 1).trim();
    }
    if (text.isEmpty) return null;
    final lower = text.toLowerCase();
    if (lower == '<unknown ssid>' || lower == 'unknown ssid') return null;
    return text;
  }
}

class CameraRouteStatus {
  const CameraRouteStatus({
    required this.bound,
    this.clientIp,
    this.ssid,
  });

  final bool bound;
  final String? clientIp;
  final String? ssid;

  factory CameraRouteStatus.fromMap(Map<String, dynamic> map) {
    final ip = map['client_ip']?.toString().trim();
    final ssid = map['ssid']?.toString().trim();
    return CameraRouteStatus(
      bound: map['bound'] == true,
      clientIp: ip != null && ip.isNotEmpty ? ip : null,
      ssid: ssid != null && ssid.isNotEmpty ? ssid : null,
    );
  }
}

class CameraWifiJoinResult {
  const CameraWifiJoinResult({
    required this.ok,
    this.alreadyConnected = false,
    this.clientIp,
    this.error,
    this.needsPermission = false,
  });

  final bool ok;
  final bool alreadyConnected;
  final String? clientIp;
  final String? error;
  final bool needsPermission;

  factory CameraWifiJoinResult.fromMap(Map<String, dynamic> map) {
    return CameraWifiJoinResult(
      ok: map['ok'] == true,
      alreadyConnected: map['already'] == true,
      clientIp: map['client_ip']?.toString(),
      error: map['error']?.toString(),
      needsPermission: map['needs_permission'] == true,
    );
  }
}
