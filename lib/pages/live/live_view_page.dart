import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/theme.dart';
import '../../config/mock_video_config.dart';
import '../../state/camera_live_manager.dart';
import '../../state/camera_live_state.dart';
import '../../state/camera_status_manager.dart';
import '../../state/record_manager.dart';
import '../../widgets/live_preview_widget.dart';
import '../../widgets/page_scroll.dart';

/// Live View test entry — Record Mode chrome over shared [LivePreviewWidget].
class LiveViewPage extends StatefulWidget {
  const LiveViewPage({super.key});

  @override
  State<LiveViewPage> createState() => _LiveViewPageState();
}

class _LiveViewPageState extends State<LiveViewPage> {
  late final CameraLiveManager _live;
  late final RecordManager _record;
  late final CameraStatusManager _status;
  late final Listenable _listenables;

  @override
  void initState() {
    super.initState();
    _live = AppDependencies.cameraLiveManager;
    _record = AppDependencies.recordManager;
    _status = AppDependencies.statusManager;
    _listenables = Listenable.merge([
      _live,
      _live.streamManager,
      _live.playerManager,
      _record,
      _status,
    ]);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_start());
    });
  }

  Future<void> _start() async {
    await _record.stopRecord();
    _record.reset();
    await _live.startPreview();
  }

  Future<void> _stop() async {
    await _record.stopRecord();
    _record.reset();
    await _live.stopPreview(releaseRemote: !kIsWeb);
  }

  Future<void> _toggleRec() async {
    if (!_live.isPreviewing) return;
    if (_record.isRecording) {
      await _record.stopRecord();
    } else {
      await _record.startRecord();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        title: const Text('Live View'),
      ),
      body: NonScrollablePageBody(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: ListenableBuilder(
              listenable: _listenables,
              builder: (context, _) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: LivePreviewWidget(
                        liveManager: _live,
                        overlay: _LiveRecordOverlay(
                          status: _status,
                          record: _record,
                          onToggleRec: () => unawaited(_toggleRec()),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    _LiveActions(
                      live: _live,
                      onStart: () => unawaited(_start()),
                      onStop: () => unawaited(_stop()),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveRecordOverlay extends StatelessWidget {
  const _LiveRecordOverlay({
    required this.status,
    required this.record,
    required this.onToggleRec,
  });

  final CameraStatusManager status;
  final RecordManager record;
  final VoidCallback onToggleRec;

  String get _batteryText {
    final level = status.status?.batteryLevel;
    if (level == null) return 'Battery --%';
    final percent = ((level.clamp(0, 5) / 5) * 100).round();
    return 'Battery $percent%';
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned(
          left: 12,
          top: 12,
          child: Text(
            MockVideoConfig.cameraTitle,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w700,
              fontSize: 14,
              shadows: [Shadow(blurRadius: 6, color: Colors.black54)],
            ),
          ),
        ),
        Positioned(
          right: 12,
          top: 12,
          child: Text(
            _batteryText,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              fontSize: 13,
              shadows: [Shadow(blurRadius: 6, color: Colors.black54)],
            ),
          ),
        ),
        if (record.isRecording)
          Positioned(
            left: 12,
            top: 40,
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: AppColors.record,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  'REC ${record.elapsedLabel}',
                  style: const TextStyle(
                    color: AppColors.record,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    shadows: [Shadow(blurRadius: 6, color: Colors.black54)],
                  ),
                ),
              ],
            ),
          ),
        Positioned(
          left: 12,
          bottom: 16,
          child: Text(
            '${MockVideoConfig.resolutionLabel}  ·  ${MockVideoConfig.fps} FPS',
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              shadows: [Shadow(blurRadius: 6, color: Colors.black54)],
            ),
          ),
        ),
        Positioned(
          right: 16,
          bottom: 12,
          child: _RecButton(
            recording: record.isRecording,
            onPressed: onToggleRec,
          ),
        ),
      ],
    );
  }
}

class _RecButton extends StatelessWidget {
  const _RecButton({
    required this.recording,
    required this.onPressed,
  });

  final bool recording;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black54,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: SizedBox(
          width: 64,
          height: 64,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: recording ? 22 : 28,
              height: recording ? 22 : 28,
              decoration: BoxDecoration(
                color: AppColors.record,
                borderRadius: BorderRadius.circular(recording ? 4 : 28),
                border: Border.all(color: Colors.white, width: 2),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LiveActions extends StatelessWidget {
  const _LiveActions({
    required this.live,
    required this.onStart,
    required this.onStop,
  });

  final CameraLiveManager live;
  final VoidCallback onStart;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final active = live.state == CameraLiveState.starting ||
        live.state == CameraLiveState.previewing ||
        live.state == CameraLiveState.stopping ||
        live.isBusy;

    return Row(
      children: [
        Expanded(
          child: FilledButton.icon(
            onPressed: active ? null : onStart,
            icon: const Icon(Icons.play_arrow),
            label: const Text('Start'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: live.state == CameraLiveState.idle && !live.isBusy
                ? null
                : onStop,
            icon: const Icon(Icons.stop),
            label: const Text('Stop'),
          ),
        ),
      ],
    );
  }
}
