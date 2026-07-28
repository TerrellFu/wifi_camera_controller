import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/layout_orientation.dart';
import '../../app/theme.dart';
import '../../widgets/page_scroll.dart';
import '../../widgets/preview_area.dart';

class RecordPage extends StatefulWidget {
  const RecordPage({super.key});

  @override
  State<RecordPage> createState() => _RecordPageState();
}

class _RecordPageState extends State<RecordPage> {
  bool _recording = false;
  bool _busy = false;
  Duration _elapsed = Duration.zero;
  Timer? _timer;

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String get _elapsedLabel {
    final hours = _elapsed.inHours.toString().padLeft(2, '0');
    final minutes = _elapsed.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = _elapsed.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  Future<void> _toggleRecord() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (!_recording) {
        await AppDependencies.camera.startRecord();
        if (!mounted) return;
        setState(() {
          _recording = true;
          _elapsed = Duration.zero;
        });
        _timer?.cancel();
        _timer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          setState(() => _elapsed += const Duration(seconds: 1));
        });
      } else {
        await AppDependencies.camera.stopRecord();
        if (!mounted) return;
        _timer?.cancel();
        setState(() => _recording = false);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape = LayoutOrientation.isLandscapeOf(context);
    final isRecording = _recording;
    final hud = _CameraHud(
      isRecording: isRecording,
      elapsedLabel: isRecording ? _elapsedLabel : '00:00:00',
    );

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: isLandscape
          ? null
          : AppBar(
              backgroundColor: AppColors.surface,
              foregroundColor: AppColors.textPrimary,
              title: const Text('Record'),
            ),
      body: NonScrollablePageBody(
        child: SafeArea(
          child: isLandscape
              ? Stack(
                  children: [
                    Positioned.fill(
                      child: PreviewArea(
                        label: 'RTSP Preview Placeholder',
                        maximized: true,
                        overlay: hud,
                      ),
                    ),
                    Positioned(
                      left: 8,
                      top: 8,
                      child: IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.arrow_back, color: Colors.white),
                      ),
                    ),
                    Positioned(
                      left: 16,
                      bottom: 20,
                      child: _RecordStatus(isRecording: isRecording),
                    ),
                    Positioned(
                      right: 24,
                      bottom: 20,
                      child: _RecordButton(
                        isRecording: isRecording,
                        busy: _busy,
                        onToggle: _toggleRecord,
                        compact: true,
                      ),
                    ),
                  ],
                )
              : Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      PreviewArea(
                        label: 'RTSP Preview Placeholder',
                        overlay: hud,
                      ),
                      const SizedBox(height: 20),
                      _RecordStatus(isRecording: isRecording),
                      const Spacer(),
                      _RecordButton(
                        isRecording: isRecording,
                        busy: _busy,
                        onToggle: _toggleRecord,
                      ),
                      const SizedBox(height: 28),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class _CameraHud extends StatelessWidget {
  const _CameraHud({
    required this.isRecording,
    required this.elapsedLabel,
  });

  final bool isRecording;
  final String elapsedLabel;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      isRecording ? 'REC' : 'STBY',
                      style: TextStyle(
                        color: isRecording ? AppColors.record : Colors.white70,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color:
                            isRecording ? AppColors.record : Colors.white38,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  '4K 60FPS',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
          Align(
            alignment: Alignment.bottomLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                elapsedLabel,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontFamily: 'monospace',
                  fontSize: 13,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RecordStatus extends StatelessWidget {
  const _RecordStatus({required this.isRecording});

  final bool isRecording;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: isRecording ? AppColors.record : AppColors.connected,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            isRecording ? 'Recording' : 'Ready',
            style: TextStyle(
              color: isRecording ? AppColors.record : AppColors.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _RecordButton extends StatelessWidget {
  const _RecordButton({
    required this.isRecording,
    required this.busy,
    required this.onToggle,
    this.compact = false,
  });

  final bool isRecording;
  final bool busy;
  final VoidCallback onToggle;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final size = compact ? 72.0 : 88.0;
    final inner = isRecording ? (compact ? 26.0 : 32.0) : (compact ? 52.0 : 64.0);

    final button = GestureDetector(
      onTap: busy ? null : onToggle,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white70, width: 5),
        ),
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: inner,
            height: inner,
            decoration: BoxDecoration(
              color: AppColors.record,
              borderRadius: BorderRadius.circular(isRecording ? 8 : size / 2),
              boxShadow: [
                BoxShadow(
                  color: AppColors.record.withValues(alpha: 0.35),
                  blurRadius: 16,
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (compact) return button;

    return Column(
      children: [
        button,
        const SizedBox(height: 10),
        Text(
          isRecording ? 'Recording' : 'Ready',
          style: TextStyle(
            color: isRecording ? AppColors.record : AppColors.textSecondary,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}
