import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/theme.dart';
import '../../config/camera_config.dart';
import '../../models/camera_model.dart';
import '../../widgets/control_button.dart';
import '../../widgets/page_scroll.dart';

class ConnectPage extends StatefulWidget {
  const ConnectPage({super.key});

  @override
  State<ConnectPage> createState() => _ConnectPageState();
}

class _ConnectPageState extends State<ConnectPage> {
  CameraModel? _camera;
  CameraConnectionStatus _status = CameraConnectionStatus.disconnected;
  String? _errorMessage;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final camera = await AppDependencies.camera.getStatus();
    await AppDependencies.statusManager.syncWithSession();
    if (!mounted) return;
    setState(() {
      _camera = camera;
      _status = camera.connectionStatus;
      _loading = false;
    });
  }

  Future<void> _connectFlow() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _errorMessage = null;
      _status = CameraConnectionStatus.connecting;
    });
    AppDependencies.statusManager.setConnecting();

    try {
      final ok = await AppDependencies.camera.connect();
      if (!mounted) return;

      if (!ok) {
        AppDependencies.statusManager.setError('Connect failed');
        setState(() {
          _status = CameraConnectionStatus.error;
          _errorMessage = 'Connect failed';
        });
        return;
      }

      await AppDependencies.statusManager.startMonitoring();
      final camera = await AppDependencies.camera.getStatus();
      if (!mounted) return;
      setState(() {
        _camera = camera;
        _status = CameraConnectionStatus.connected;
        _errorMessage = null;
      });
    } catch (error) {
      final message = error.toString().replaceFirst('Bad state: ', '');
      AppDependencies.statusManager.setError(message);
      if (!mounted) return;
      setState(() {
        _status = CameraConnectionStatus.error;
        _errorMessage = message;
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
    });
    try {
      await AppDependencies.camera.disconnect();
      AppDependencies.statusManager.stopMonitoring();
      await _refresh();
    } catch (error) {
      AppDependencies.statusManager.setError(error.toString());
      if (!mounted) return;
      setState(() {
        _status = CameraConnectionStatus.error;
        _errorMessage = error.toString();
      });
    } finally {
      if (mounted) setState(() => _busy = false);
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
    final inProgress = _status == CameraConnectionStatus.searching ||
        _status == CameraConnectionStatus.connecting;
    final connected = _status == CameraConnectionStatus.connected;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        title: const Text('Connect'),
      ),
      body: _loading || camera == null
          ? const Center(child: CircularProgressIndicator())
          : NonScrollablePageBody(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Device List',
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
                            camera.name,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 16),
                          const Text(
                            'IP:',
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            CameraConfig.commandIp,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 16,
                            ),
                          ),
                          const SizedBox(height: 16),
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
                          if (_errorMessage != null) ...[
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
                            onPressed: _busy
                                ? null
                                : (connected ? _disconnect : _connectFlow),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
