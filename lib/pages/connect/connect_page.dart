import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/app_keys.dart';
import '../../app/theme.dart';
import '../../models/camera_model.dart';
import '../../models/wifi_connect_status.dart';
import '../../platform/device_wifi.dart';
import '../../widgets/control_button.dart';
import '../../widgets/page_scroll.dart';

class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key});

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> with WidgetsBindingObserver {
  CameraModel? _camera;
  CameraConnectionStatus _status = CameraConnectionStatus.disconnected;
  WifiConnectStatus? _wifi;
  String? _errorMessage;
  bool _loading = true;
  bool _busy = false;
  String? _phoneClientIp;
  bool _pendingSessionOnResume = false;

  bool get _androidManualWifi => !kIsWeb && Platform.isAndroid;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppDependencies.statusManager.addListener(_onStatusManagerChanged);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppDependencies.statusManager.removeListener(_onStatusManagerChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    if (!_androidManualWifi || !_pendingSessionOnResume || _busy) return;
    _pendingSessionOnResume = false;
    unawaited(_afterWifiSettingsReturn());
  }

  void _onStatusManagerChanged() {
    if (!mounted || _busy) return;
    final connected = AppDependencies.statusManager.isConnected;
    if (!connected && _status == CameraConnectionStatus.connected) {
      _refresh();
      return;
    }
    if (connected && _status != CameraConnectionStatus.connected) {
      _refresh();
    }
  }

  Future<void> _refresh() async {
    try {
      final camera = await AppDependencies.camera.getStatus();
      await AppDependencies.statusManager.syncWithSession();
      if (!mounted) return;
      if (_busy) {
        setState(() {
          _camera = camera;
          _loading = false;
          if (camera.connectionStatus != CameraConnectionStatus.connected &&
              _status == CameraConnectionStatus.connected) {
            _status = camera.connectionStatus;
          }
        });
      } else {
        setState(() {
          _camera = camera;
          _status = camera.connectionStatus;
          _loading = false;
          if (camera.connectionStatus == CameraConnectionStatus.connected) {
            _errorMessage = null;
          }
        });
        if (camera.connectionStatus == CameraConnectionStatus.connected) {
          try {
            await AppDependencies.statusManager.startMonitoring();
          } catch (_) {}
        }
      }

      try {
        final wifi = await AppDependencies.camera.getWifiStatus();
        if (!mounted) return;
        String? phoneIp;
        if (_androidManualWifi) {
          phoneIp = await DeviceWifi.clientIpOnCameraSubnet();
        }
        setState(() {
          _wifi = wifi;
          _phoneClientIp = phoneIp;
        });
      } catch (_) {}
    } catch (error) {
      if (!mounted || _busy) return;
      setState(() {
        _loading = false;
        _errorMessage = error.toString();
      });
    }
  }

  /// Android: Connect → Wi‑Fi Settings → return → START_SESSION → Home.
  Future<void> _onConnectPressed() async {
    if (_busy) return;
    if (_status == CameraConnectionStatus.connected) {
      await _disconnect();
      return;
    }

    if (_androidManualWifi) {
      final onCameraWifi = await DeviceWifi.isOnCameraSubnet();
      if (onCameraWifi) {
        await _runStartSession();
        return;
      }
      setState(() => _errorMessage = null);
      _pendingSessionOnResume = true;
      await DeviceWifi.openWifiSettings();
      return;
    }

    await _runStartSession();
  }

  Future<void> _afterWifiSettingsReturn() async {
    await _refresh();
    if (!mounted) return;
    if (_status == CameraConnectionStatus.connected) {
      Navigator.of(context).pop();
      return;
    }
    if (await DeviceWifi.isOnCameraSubnet()) {
      await _runStartSession();
    } else {
      setState(() {
        _errorMessage =
            'Still not on camera Wi‑Fi (need 192.168.42.x). '
            'Turn off mobile data, connect the camera SSID in Settings, '
            'then tap Connect again.';
      });
    }
  }

  Future<void> _runStartSession() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _errorMessage = null;
      _status = CameraConnectionStatus.connecting;
    });
    AppDependencies.statusManager.setConnecting();

    try {
      final ok = await AppDependencies.camera.connect(
        wifiPollAttempts: _androidManualWifi ? 24 : 30,
      );
      if (!mounted) return;

      if (!ok) {
        AppDependencies.statusManager.setError('Connect failed');
        setState(() {
          _status = CameraConnectionStatus.error;
          _errorMessage = 'Connect failed';
        });
        return;
      }

      try {
        await AppDependencies.statusManager.startMonitoring();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _status = CameraConnectionStatus.connected;
        _errorMessage = null;
        _busy = false;
      });

      // Home refreshOnHomeEnter does the single msg_id 11 after pop.
      if (!mounted) return;
      Navigator.of(context).pop();
    } catch (error) {
      final message = error.toString()
          .replaceFirst('Bad state: ', '')
          .replaceFirst('Exception: ', '');
      final friendly = message.contains('TCP link dropped') ||
              message.contains('TCP force dropped')
          ? 'Camera link interrupted. Tap Connect again.'
          : message;
      AppDependencies.statusManager.setError(friendly);
      if (!mounted) return;
      setState(() {
        _status = CameraConnectionStatus.error;
        _errorMessage = friendly;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _errorMessage = null;
      _pendingSessionOnResume = false;
    });
    try {
      await AppDependencies.cameraLiveManager.stopPreview(
        releaseRemote: !kIsWeb,
      );
      await AppDependencies.camera.disconnect();
      AppDependencies.statusManager.stopMonitoring();
      if (!mounted) return;
      setState(() {
        _status = CameraConnectionStatus.disconnected;
        _busy = false;
        _loading = false;
      });
      try {
        final camera = await AppDependencies.camera.getStatus();
        WifiConnectStatus? wifi;
        try {
          wifi = await AppDependencies.camera.getWifiStatus();
        } catch (_) {}
        if (!mounted) return;
        setState(() {
          _camera = camera;
          _wifi = wifi;
          if (camera.connectionStatus != CameraConnectionStatus.connected) {
            _status = camera.connectionStatus;
          }
        });
      } catch (_) {}
    } catch (error) {
      AppDependencies.statusManager.setError(error.toString());
      if (!mounted) return;
      setState(() {
        _status = CameraConnectionStatus.error;
        _errorMessage = error.toString();
      });
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  Color get _statusColor {
    switch (_status) {
      case CameraConnectionStatus.connected:
        return AppColors.connected;
      case CameraConnectionStatus.error:
        return AppColors.disconnected;
      case CameraConnectionStatus.searching:
      case CameraConnectionStatus.connecting:
        return AppColors.accent;
      case CameraConnectionStatus.disconnected:
        return AppColors.disconnected;
    }
  }

  String get _statusLabel {
    switch (_status) {
      case CameraConnectionStatus.disconnected:
        return 'Disconnected';
      case CameraConnectionStatus.searching:
        return 'Searching';
      case CameraConnectionStatus.connecting:
        return 'Connecting';
      case CameraConnectionStatus.connected:
        return 'Connected';
      case CameraConnectionStatus.error:
        return 'Error';
    }
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    final wifi = _wifi;
    final known = wifi?.known;
    final inProgress = _status == CameraConnectionStatus.searching ||
        _status == CameraConnectionStatus.connecting;
    final connected = _status == CameraConnectionStatus.connected;
    final name = known?.displayName ?? camera?.name ?? 'Camera-X1';
    final ip = known?.commandIp ?? camera?.ip ?? '—';
    final currentSsid = wifi?.currentSsid?.trim() ?? '';

    return Scaffold(
      key: AppKeys.connectPage,
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        title: const Text('Connect'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Semantics(
        label: 'Connect page',
        container: true,
        explicitChildNodes: true,
        child: _loading || camera == null
            ? const Center(child: CircularProgressIndicator())
            : NonScrollablePageBody(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Device',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: AppColors.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              name,
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (_androidManualWifi && !connected) ...[
                              const SizedBox(height: 16),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: (_phoneClientIp != null)
                                      ? AppColors.connected
                                          .withValues(alpha: 0.12)
                                      : AppColors.disconnected
                                          .withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(color: AppColors.border),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _phoneClientIp != null
                                          ? 'Phone on camera Wi‑Fi: $_phoneClientIp'
                                          : 'Phone not on camera Wi‑Fi (need 192.168.42.x)',
                                      style: TextStyle(
                                        color: _phoneClientIp != null
                                            ? AppColors.connected
                                            : AppColors.textSecondary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    if (currentSsid.isNotEmpty) ...[
                                      const SizedBox(height: 6),
                                      Text(
                                        'Current SSID: $currentSsid',
                                        style: const TextStyle(
                                          color: AppColors.textSecondary,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 8),
                                    const Text(
                                      'Tap Connect → Wi‑Fi Settings → join camera AP '
                                      '(open network) → return here to connect automatically.',
                                      style: TextStyle(
                                        color: AppColors.textSecondary,
                                        fontSize: 12,
                                        height: 1.35,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            const Text(
                              'Camera IP:',
                              style: TextStyle(color: AppColors.textSecondary),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              ip,
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontSize: 16,
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Status:',
                              style: TextStyle(color: AppColors.textSecondary),
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                if (inProgress) ...[
                                  SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: _statusColor,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Text(
                                  _statusLabel,
                                  style: TextStyle(
                                    color: _statusColor,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 16,
                                  ),
                                ),
                              ],
                            ),
                            if (!inProgress && _errorMessage != null) ...[
                              const SizedBox(height: 10),
                              Text(
                                _errorMessage!,
                                style: const TextStyle(
                                  color: AppColors.disconnected,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                            const SizedBox(height: 20),
                            ControlButton(
                              label: connected ? 'Disconnect' : 'Connect',
                              icon: connected ? Icons.link_off : Icons.link,
                              style: connected
                                  ? ControlButtonStyle.secondary
                                  : ControlButtonStyle.primary,
                              onPressed: _busy ? null : _onConnectPressed,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
