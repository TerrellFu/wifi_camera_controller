import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../models/camera_model.dart';
import '../../widgets/camera_image_card.dart';
import '../../widgets/camera_status_card.dart';
import '../../widgets/page_scroll.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  CameraModel? _camera;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final camera = await AppDependencies.camera.getStatus();
    if (!mounted) return;
    setState(() {
      _camera = camera;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: _loading || camera == null
          ? const Center(child: CircularProgressIndicator())
          : NonScrollablePageBody(
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _HomeHeader(camera: camera),
                      const SizedBox(height: 12),
                      const CameraImageCard(),
                      const SizedBox(height: 10),
                      CameraStatusCard(camera: camera),
                      const SizedBox(height: 12),
                      Expanded(
                        child: _FeatureGrid(
                          onPlayback: () => Navigator.pushNamed(
                            context,
                            AppRoutes.playback,
                          ),
                          onSettings: () => Navigator.pushNamed(
                            context,
                            AppRoutes.settings,
                          ),
                          onRecord: () =>
                              Navigator.pushNamed(context, AppRoutes.record),
                          onWindow: () =>
                              Navigator.pushNamed(context, AppRoutes.window),
                          onConnect: () =>
                              Navigator.pushNamed(context, AppRoutes.connect),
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

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({required this.camera});

  final CameraModel camera;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          camera.name,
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
              camera.connectionStatusLabel,
              style: TextStyle(
                color: camera.isConnected
                    ? AppColors.connected
                    : AppColors.disconnected,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              camera.isConnected ? '🟢' : '🔴',
              style: const TextStyle(fontSize: 12),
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
  });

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
                  label: 'Record',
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
          child: _FeatureCard(
            label: 'Connect',
            icon: Icons.wifi_tethering,
            onTap: onConnect,
          ),
        ),
      ],
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard({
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
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
