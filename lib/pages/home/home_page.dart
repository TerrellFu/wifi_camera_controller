import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/app_keys.dart';
import '../../app/layout_orientation.dart';
import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../models/camera_model.dart';
import '../../models/camera_status.dart';
import '../../state/camera_connection_state.dart';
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

  CameraStatusManager get _statusManager => AppDependencies.statusManager;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) LayoutOrientation.ensurePortrait(context);
    });
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Session probe only — never poll camera status (msg_id 11) on resume.
      unawaited(_syncSessionOnly());
    }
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
      await _statusManager.refreshOnHomeEnter();
    } else {
      await _statusManager.syncWithSession();
    }
    if (!mounted) return;
    setState(() {
      _camera = camera;
      _loading = false;
    });
  }

  Future<void> _openRoute(String route) async {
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
                          GestureDetector(
                            key: AppKeys.homeCameraImage,
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _openRoute(AppRoutes.live),
                            child: const CameraImageCard(),
                          ),
                          const SizedBox(height: 10),
                          CameraStatusCard(
                            status: deviceStatus,
                            wifiSignal: camera.wifiSignal,
                            temperatureLabel: '${camera.temperature}C',
                          ),
                          const SizedBox(height: 12),
                          Expanded(
                            child: _FeatureGrid(
                              onPlayback: () => _openRoute(AppRoutes.playback),
                              onSettings: () => _openRoute(AppRoutes.settings),
                              onRecord: () => _openRoute(AppRoutes.record),
                              onWindow: () => _openRoute(AppRoutes.window),
                              onConnect: () => _openRoute(AppRoutes.connect),
                              onFeatureMock: () =>
                                  _openRoute(AppRoutes.featureMock),
                              onEventMock: () =>
                                  _openRoute(AppRoutes.eventMock),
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
    required this.onPlayback,
    required this.onSettings,
    required this.onRecord,
    required this.onWindow,
    required this.onConnect,
    required this.onFeatureMock,
    required this.onEventMock,
  });

  final VoidCallback onPlayback;
  final VoidCallback onSettings;
  final VoidCallback onRecord;
  final VoidCallback onWindow;
  final VoidCallback onConnect;
  final VoidCallback onFeatureMock;
  final VoidCallback onEventMock;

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
                  onTap: onPlayback,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _FeatureCard(
                  label: 'Settings',
                  icon: Icons.settings_outlined,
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
                  onTap: onRecord,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _FeatureCard(
                  label: 'Window Adjust',
                  icon: Icons.crop_free,
                  onTap: onWindow,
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
                  key: AppKeys.homeConnect,
                  label: 'Connect',
                  icon: Icons.wifi_tethering,
                  onTap: onConnect,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _FeatureCard(
                  label: 'Feature FW',
                  icon: Icons.account_tree_outlined,
                  onTap: onFeatureMock,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _FeatureCard(
                  label: 'Events',
                  icon: Icons.notifications_active_outlined,
                  onTap: onEventMock,
                ),
              ),
            ],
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
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final Color? accent;

  @override
  Widget build(BuildContext context) {
    final color = accent ?? AppColors.accent;

    return Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: Semantics(
        button: true,
        label: label,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: color, size: 26),
                const SizedBox(height: 10),
                ExcludeSemantics(
                  child: Text(
                    label,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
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
