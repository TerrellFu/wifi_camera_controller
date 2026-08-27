import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../config/mock_video_config.dart';
import 'video_player_adapter.dart';

enum _MockPlayerUi {
  idle,
  playing,
  paused,
  error,
}

/// Chrome / offline stub player — animated fake frame, no RTSP.
class MockVideoPlayerAdapter implements VideoPlayerAdapter {
  _MockPlayerUi _ui = _MockPlayerUi.idle;
  String? _error;

  @override
  VoidCallback? onVideoState;

  @override
  VoidCallback? onNeedsSessionRecover;

  @override
  bool get hasRenderedFrame => _ui == _MockPlayerUi.playing;

  @override
  bool get isDisplayHealthy => _ui == _MockPlayerUi.playing;

  @override
  void beginAwaitingFreshFrame() {
    if (_ui == _MockPlayerUi.playing) {
      // Brief clear so live pages show spinner then mock frame again.
      onVideoState?.call();
    }
  }

  @override
  Future<void> pauseForCameraModeSwitch() async {
    if (_ui == _MockPlayerUi.playing) {
      _ui = _MockPlayerUi.paused;
      onVideoState?.call();
    }
  }

  @override
  Future<void> resumeAfterCameraModeSwitch() async {
    if (_ui == _MockPlayerUi.paused) {
      _ui = _MockPlayerUi.playing;
      onVideoState?.call();
    }
  }

  @override
  bool get isPausedForModeSwitch => _ui == _MockPlayerUi.paused;

  @override
  Future<void> initialize() async {
    _ui = _MockPlayerUi.idle;
    _error = null;
    onVideoState?.call();
  }

  @override
  Future<void> play() async {
    _ui = _MockPlayerUi.playing;
    _error = null;
    onVideoState?.call();
  }

  @override
  Future<void> pause() async {
    _ui = _MockPlayerUi.paused;
  }

  @override
  Future<void> dispose() async {
    _ui = _MockPlayerUi.idle;
    _error = null;
    onVideoState?.call();
  }

  @override
  Future<void> releaseRemoteSource() async {}

  @override
  Widget buildView() {
    switch (_ui) {
      case _MockPlayerUi.playing:
        return const _MockLivePreview();
      case _MockPlayerUi.paused:
        return const _MockPanel(label: 'Paused');
      case _MockPlayerUi.error:
        return _MockPanel(
          label: 'Error',
          subtitle: _error ?? 'Player failed',
          foreground: AppColors.disconnected,
        );
      case _MockPlayerUi.idle:
        return const _MockPanel(
          label: 'Starting preview…',
          subtitle: 'Mock player',
        );
    }
  }
}

/// Fake 16:9 live surface so Chrome UI is obviously “playing”.
class _MockLivePreview extends StatefulWidget {
  const _MockLivePreview();

  @override
  State<_MockLivePreview> createState() => _MockLivePreviewState();
}

class _MockLivePreviewState extends State<_MockLivePreview>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: ColoredBox(
        color: const Color(0xFF0A0E14),
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value;
            return Stack(
              fit: StackFit.expand,
              children: [
                // Moving fake “scene”
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment(-1 + 2 * t, -1),
                      end: Alignment(1 - 2 * t, 1),
                      colors: const [
                        Color(0xFF1B2A3A),
                        Color(0xFF0F1A24),
                        Color(0xFF243B55),
                        Color(0xFF152030),
                      ],
                      stops: const [0.0, 0.35, 0.7, 1.0],
                    ),
                  ),
                ),
                CustomPaint(painter: _GridPainter(phase: t)),
                // Soft vignette + product silhouette as stand-in frame
                Opacity(
                  opacity: 0.35,
                  child: Image.asset(
                    'assets/images/camera_x1.png',
                    fit: BoxFit.contain,
                    errorBuilder: (_, error, stackTrace) => const SizedBox.shrink(),
                  ),
                ),
                CustomPaint(painter: _ScanlinePainter(phase: t)),
                // LIVE HUD
                Positioned(
                  left: 12,
                  top: 12,
                  child: Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: AppColors.record,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.record.withValues(alpha: 0.8),
                              blurRadius: 6,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      const Text(
                        'LIVE',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                          fontSize: 12,
                          letterSpacing: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  right: 12,
                  top: 12,
                  child: Text(
                    '${MockVideoConfig.resolutionLabel} · ${MockVideoConfig.fps}fps',
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const Positioned(
                  left: 12,
                  bottom: 12,
                  child: Text(
                    'Mock Live Preview (Chrome)\nReal RTSP on Android',
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 11,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _MockPanel extends StatelessWidget {
  const _MockPanel({
    required this.label,
    this.subtitle,
    this.foreground = AppColors.textPrimary,
  });

  final String label;
  final String? subtitle;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.preview,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: foreground,
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 8),
                Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ScanlinePainter extends CustomPainter {
  _ScanlinePainter({required this.phase});

  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final y = (size.height * phase) % size.height;
    final line = Paint()
      ..color = const Color(0x664C8DFF)
      ..strokeWidth = 2;
    canvas.drawLine(Offset(0, y), Offset(size.width, y), line);

    final grid = Paint()
      ..color = const Color(0x14FFFFFF)
      ..strokeWidth = 1;
    for (double gy = 0; gy < size.height; gy += 8) {
      canvas.drawLine(Offset(0, gy), Offset(size.width, gy), grid);
    }
  }

  @override
  bool shouldRepaint(covariant _ScanlinePainter oldDelegate) =>
      oldDelegate.phase != phase;
}

class _GridPainter extends CustomPainter {
  _GridPainter({required this.phase});

  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0x224C8DFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final offset = phase * 40;
    for (double x = -40 + offset; x < size.width + 40; x += 40) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = -40 + offset; y < size.height + 40; y += 40) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }

    final pulse = 0.5 + 0.5 * math.sin(phase * math.pi * 2);
    final ring = Paint()
      ..color = Color.fromRGBO(76, 141, 255, 0.15 + 0.2 * pulse)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawCircle(
      Offset(size.width * 0.5, size.height * 0.45),
      36 + 10 * pulse,
      ring,
    );
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) =>
      oldDelegate.phase != phase;
}
