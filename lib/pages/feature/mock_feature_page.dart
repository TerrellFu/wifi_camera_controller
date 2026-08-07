import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/theme.dart';
import '../../features/camera_feature_state.dart';
import '../../features/mock_camera_feature_controller.dart';
import '../../state/camera_feature_manager.dart';
import '../../widgets/page_scroll.dart';

/// Framework test entry — Page only calls enterFeature / requestExit.
class MockFeaturePage extends StatefulWidget {
  const MockFeaturePage({super.key});

  @override
  State<MockFeaturePage> createState() => _MockFeaturePageState();
}

class _MockFeaturePageState extends State<MockFeaturePage> {
  late final CameraFeatureManager _manager;
  late final MockCameraFeatureController _feature;
  final List<String> _log = <String>[];

  @override
  void initState() {
    super.initState();
    _manager = AppDependencies.cameraFeatureManager;
    _feature = MockCameraFeatureController();
    _manager.addListener(_onManagerChanged);
    _append('ready · state=${_manager.state.name}');
  }

  @override
  void dispose() {
    _manager.removeListener(_onManagerChanged);
    super.dispose();
  }

  void _onManagerChanged() {
    if (!mounted) return;
    _append('state → ${_manager.state.name}');
    setState(() {});
  }

  void _append(String line) {
    _log.insert(0, line);
    if (_log.length > 24) {
      _log.removeLast();
    }
  }

  Future<void> _enter() async {
    try {
      await _manager.enterFeature(_feature);
    } catch (error) {
      _append('enter error: $error');
      if (mounted) setState(() {});
    }
  }

  Future<void> _exit() async {
    try {
      await _manager.requestExit();
    } catch (error) {
      _append('exit error: $error');
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = _manager.state;
    final busy = state == CameraFeatureState.entering ||
        state == CameraFeatureState.exiting;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        title: const Text('Feature Framework'),
      ),
      body: NonScrollablePageBody(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Mock Feature',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'State: ${state.name}',
                        style: const TextStyle(
                          color: AppColors.accent,
                          fontWeight: FontWeight.w600,
                          fontSize: 18,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Feature: ${_manager.currentFeature?.id ?? '—'}',
                        style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                      if (_manager.errorMessage != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _manager.errorMessage!,
                          style: const TextStyle(
                            color: AppColors.disconnected,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: busy || state == CameraFeatureState.active
                            ? null
                            : () => unawaited(_enter()),
                        icon: const Icon(Icons.login),
                        label: const Text('Enter'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: busy || state == CameraFeatureState.idle
                            ? null
                            : () => unawaited(_exit()),
                        icon: const Icon(Icons.logout),
                        label: const Text('Exit'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Text(
                  'Lifecycle log',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.preview,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: ListView.builder(
                      itemCount: _log.length,
                      itemBuilder: (context, index) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Text(
                            _log[index],
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                              fontFamily: 'monospace',
                            ),
                          ),
                        );
                      },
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
