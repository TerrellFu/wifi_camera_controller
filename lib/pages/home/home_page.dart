import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/app_keys.dart';
import '../../app/layout_orientation.dart';
import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../bootstrap/android_session_connect.dart';
import '../../models/camera_model.dart';
import '../../models/camera_status.dart';
import '../../state/camera_connection_state.dart';
import '../../state/camera_operating_mode.dart';
import '../../state/camera_status_manager.dart';
import '../../widgets/camera_image_card.dart';
import '../../widgets/camera_status_card.dart';
import '../../widgets/page_scroll.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  CameraModel? _camera;
  bool _loading = true;
  bool _connectBusy = false;

  bool get _androidHomeConnect => !kIsWeb && Platform.isAndroid;

  CameraStatusManager get _statusManager => AppDependencies.statusManager;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppDependencies.statusManager.addListener(_onHomeWarmTriggers);
    AppDependencies.cameraModeManager.addListener(_onHomeWarmTriggers);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) LayoutOrientation.ensurePortrait(context);
    });
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppDependencies.statusManager.removeListener(_onHomeWarmTriggers);
    AppDependencies.cameraModeManager.removeListener(_onHomeWarmTriggers);
    super.dispose();
  }

  /// Home RTSP warm-up only when connected **and** camera is prerecording.
  /// After Adjust:Exit the camera spends ~500ms switching mode, then App gets
  /// `state_change → prerecording` — wait for that; do not open :554 mid-switch.
  void _onHomeWarmTriggers() {
    if (!mounted) return;
    _tryWarmPreview();
  }

  void _tryWarmPreview() {
    if (!mounted) return;
    final onHome = ModalRoute.of(context)?.isCurrent ?? false;
    if (!onHome) return;
    if (!_statusManager.isConnected) return;
    if (!AppDependencies.cameraModeManager.isPrerecording) {
      // ignore: avoid_print
      print(
        'Home: skip warmPreview '
        '(mode=${AppDependencies.cameraModeManager.mode.wireName})',
      );
      return;
    }
    unawaited(AppDependencies.cameraLiveManager.warmPreview());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_androidHomeConnect &&
          AndroidSessionConnect.pendingWifiSettingsReturn) {
        unawaited(_completeConnectAfterWifiSettings());
        return;
      }
      unawaited(_syncSessionOnly());
    }
  }

  Future<void> _completeConnectAfterWifiSettings() async {
    if (_connectBusy) return;
    setState(() => _connectBusy = true);
    try {
      await AndroidSessionConnect.completeAfterWifiSettings();
      await _load(silent: true, queryDeviceStatus: true);
    } catch (error) {
      if (!mounted) return;
      final message = error.toString()
          .replaceFirst('Bad state: ', '')
          .replaceFirst('Exception: ', '');
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(message),
            behavior: SnackBarBehavior.floating,
          ),
        );
    } finally {
      if (mounted) setState(() => _connectBusy = false);
    }
  }

  Future<void> _onConnectOrDisconnect() async {
    if (_connectBusy || AndroidSessionConnect.sessionInFlight) return;

    if (_statusManager.isConnected) {
      setState(() => _connectBusy = true);
      try {
        await AndroidSessionConnect.disconnectFromHome();
        await _load(silent: true, queryDeviceStatus: false);
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$error'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } finally {
        if (mounted) setState(() => _connectBusy = false);
      }
      return;
    }

    if (_androidHomeConnect) {
      setState(() => _connectBusy = true);
      try {
        await AndroidSessionConnect.startFromHome();
        if (!AndroidSessionConnect.pendingWifiSettingsReturn) {
          await _load(silent: true, queryDeviceStatus: true);
        }
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('$error'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } finally {
        if (mounted) setState(() => _connectBusy = false);
      }
      return;
    }

    await _openRoute(AppRoutes.connect, requiresCamera: false);
  }

  Future<void> _syncSessionOnly() async {
    await _statusManager.syncWithSession();
    final camera = await AppDependencies.camera.getStatus();
    if (!mounted) return;
    setState(() => _camera = camera);
  }

  Future<void> _load({bool silent = false, bool queryDeviceStatus = true}) async {
    if (!silent && mounted) {
      setState(() => _loading = true);
    }
    final camera = await AppDependencies.camera.getStatus();
    if (queryDeviceStatus) {
      // One device-status query when entering Home while connected.
      // Camera is settled here (exits from Playback/Adjust/Settings finished).
      await _statusManager.refreshOnHomeEnter();
      final wire = _statusManager.status?.cameraState;
      if (wire != null && wire.isNotEmpty) {
        AppDependencies.cameraModeManager.applyWireState(wire);
      }
    } else {
      await _statusManager.syncWithSession();
    }
    if (!mounted) return;
    setState(() {
      _camera = camera;
      _loading = false;
    });
    _tryWarmPreview();
  }

  Future<void> _openRoute(String route, {bool requiresCamera = true}) async {
    if (requiresCamera && !_statusManager.isConnected) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Connect the camera first'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }
    // Record / Window Adjust require camera in prerecording — not Playback idle.
    if (route == AppRoutes.record || route == AppRoutes.window) {
      try {
        await AppDependencies.cameraModeManager.ensurePrerecording();
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Camera not ready for this feature: $error'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
    }
    if (!mounted) return;
    await Navigator.pushNamed(context, route);
    if (!mounted) return;
    // Home / Settings stay portrait — restore after landscape features (Record…).
    LayoutOrientation.ensurePortrait(context);
    // After any feature, refresh Home once including device status (msg_id 11).
    unawaited(_load(silent: true, queryDeviceStatus: true));
  }

  @override
  Widget build(BuildContext context) {
    // Lock portrait only while Home is the visible route — do not fight
    // landscape while Record / other features are on top.
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? false;
    if (isCurrent && LayoutOrientation.isLandscapeOf(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
          LayoutOrientation.ensurePortrait(context);
        }
      });
    }

    final camera = _camera;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: _loading || camera == null
          ? const Center(child: CircularProgressIndicator())
          : ListenableBuilder(
              listenable: _statusManager,
              builder: (context, _) {
                final deviceStatus = _statusManager.status;
                final connected = _statusManager.isConnected;
                final connectBusy = _connectBusy || AndroidSessionConnect.sessionInFlight;
                // Do NOT mount Video here. buildView() uses a GlobalKey; Home
                // stays under Record/Window, so a Home Offstage Video + page
                // Video = duplicate key / broken Android texture (black screen).
                // warmPreview() still opens RTSP without a surface; Live pages
                // attach the single Video when they become visible.
                return NonScrollablePageBody(
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _HomeHeader(
                            camera: camera,
                            deviceStatus: deviceStatus,
                            connectionState: _statusManager.connectionState,
                          ),
                          const SizedBox(height: 12),
                          Opacity(
                            opacity: connected ? 1 : 0.45,
                            child: GestureDetector(
                              key: AppKeys.homeCameraImage,
                              behavior: HitTestBehavior.opaque,
                              onTap: connected
                                  ? () => _openRoute(AppRoutes.live)
                                  : null,
                              child: const CameraImageCard(),
                            ),
                          ),
                          const SizedBox(height: 14),
                          CameraStatusCard(
                            key: ValueKey<Object?>(
                              deviceStatus?.batteryLevel ?? 'offline',
                            ),
                            status: deviceStatus,
                          ),
                          const SizedBox(height: 16),
                          Expanded(
                            child: _FeatureGrid(
                              cameraFeaturesEnabled: connected,
                              connected: connected,
                              connectBusy: connectBusy,
                              onPlayback: () =>
                                  _openRoute(AppRoutes.playback),
                              onSettings: () =>
                                  _openRoute(AppRoutes.settings),
                              onRecord: () => _openRoute(AppRoutes.record),
                              onWindow: () => _openRoute(AppRoutes.window),
                              onConnect: _onConnectOrDisconnect,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({
    required this.camera,
    required this.deviceStatus,
    required this.connectionState,
  });

  final CameraModel camera;
  final CameraStatus? deviceStatus;
  final CameraConnectionState connectionState;

  @override
  Widget build(BuildContext context) {
    final title = deviceStatus == null
        ? camera.name
        : deviceStatus!.displayName;
    final connected = connectionState == CameraConnectionState.connected;
    final label = switch (connectionState) {
      CameraConnectionState.disconnected => 'Disconnected',
      CameraConnectionState.connecting => 'Connecting',
      CameraConnectionState.connected => 'Connected',
      CameraConnectionState.error => 'Error',
    };

    return Column(
      children: [
        Text(
          title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 22,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              key: AppKeys.homeConnectionLabel,
              style: TextStyle(
                color: connected
                    ? AppColors.connected
                    : AppColors.disconnected,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              Icons.circle,
              size: 10,
              color: connected
                  ? AppColors.connected
                  : AppColors.disconnected,
            ),
          ],
        ),
      ],
    );
  }
}

class _FeatureGrid extends StatelessWidget {
  const _FeatureGrid({
    required this.cameraFeaturesEnabled,
    required this.connected,
    required this.connectBusy,
    required this.onPlayback,
    required this.onSettings,
    required this.onRecord,
    required this.onWindow,
    required this.onConnect,
  });

  final bool cameraFeaturesEnabled;
  final bool connected;
  final bool connectBusy;
  final VoidCallback onPlayback;
  final VoidCallback onSettings;
  final VoidCallback onRecord;
  final VoidCallback onWindow;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: _FeatureCard(
                  key: AppKeys.homePlaybackFeature,
                  label: 'Video Playback',
                  icon: Icons.video_library_outlined,
                  enabled: cameraFeaturesEnabled,
                  onTap: onPlayback,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _FeatureCard(
                  key: AppKeys.homeSettingsFeature,
                  label: 'Settings',
                  icon: Icons.settings_outlined,
                  enabled: cameraFeaturesEnabled,
                  onTap: onSettings,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: _FeatureCard(
                  key: AppKeys.homeRecordFeature,
                  label: 'Record Feature',
                  icon: Icons.fiber_manual_record,
                  accent: AppColors.record,
                  enabled: cameraFeaturesEnabled,
                  onTap: onRecord,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _FeatureCard(
                  label: 'Window Adjust',
                  icon: Icons.crop_free,
                  enabled: cameraFeaturesEnabled,
                  onTap: onWindow,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: _FeatureCard(
            key: AppKeys.homeConnect,
            label: connected ? 'Disconnect' : 'Connect',
            icon: connected ? Icons.link_off : Icons.wifi_tethering,
            accent: connected ? AppColors.disconnected : null,
            enabled: !connectBusy,
            onTap: connectBusy ? () {} : onConnect,
          ),
        ),
      ],
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({
    super.key,
    required this.label,
    required this.icon,
    required this.onTap,
    this.accent,
    this.enabled = true,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final Color? accent;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final color = enabled
        ? (accent ?? AppColors.accent)
        : AppColors.textSecondary.withValues(alpha: 0.55);
    final textColor = enabled
        ? AppColors.textPrimary
        : AppColors.textSecondary.withValues(alpha: 0.7);
    final surface = enabled
        ? AppColors.surface
        : AppColors.surface.withValues(alpha: 0.55);
    final border = enabled
        ? AppColors.border
        : AppColors.border.withValues(alpha: 0.5);

    return Material(
      color: surface,
      borderRadius: BorderRadius.circular(14),
      child: Semantics(
        button: true,
        enabled: enabled,
        label: label,
        onTap: enabled ? onTap : null,
        child: ExcludeSemantics(
          child: InkWell(
            onTap: enabled ? onTap : null,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: border),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: color, size: 30),
                  const SizedBox(height: 10),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: textColor,
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
