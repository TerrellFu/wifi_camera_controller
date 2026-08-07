import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../state/camera_live_manager.dart';
import '../state/camera_live_state.dart';
import '../state/video_player_manager.dart';
import '../state/video_stream_manager.dart';
import '../state/video_stream_state.dart';
import '../video/video_player_state.dart';

/// Shared live video surface for Record / Window Adjust / Live View test page.
///
/// Owns preview UI only — not Record, Orientation, or Camera commands.
class LivePreviewWidget extends StatelessWidget {
  const LivePreviewWidget({
    super.key,
    required this.liveManager,
    this.overlay,
    this.borderRadius = 14,
  });

  final CameraLiveManager liveManager;

  /// Optional chrome drawn above the video (e.g. REC UI on LiveViewPage).
  final Widget? overlay;

  /// Corner radius of the preview surface (0 = edge-to-edge).
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        liveManager,
        liveManager.streamManager,
        liveManager.playerManager,
      ]),
      builder: (context, _) {
        return _buildBody(
          liveManager.streamManager,
          liveManager.playerManager,
          liveManager,
        );
      },
    );
  }

  Widget _buildBody(
    VideoStreamManager stream,
    VideoPlayerManager player,
    CameraLiveManager live,
  ) {
    if (live.state == CameraLiveState.error &&
        stream.state != VideoStreamState.playing) {
      return _PreviewPanel(
        label: 'Live Error',
        subtitle: live.errorMessage ??
            stream.lastError ??
            player.errorMessage ??
            'Preview failed',
        foreground: AppColors.disconnected,
        borderRadius: borderRadius,
      );
    }

    switch (stream.state) {
      case VideoStreamState.idle:
      case VideoStreamState.stopped:
        if (live.state == CameraLiveState.starting) {
          return _PreviewPanel(
            label: 'Connecting Camera...',
            borderRadius: borderRadius,
            child: const CircularProgressIndicator(color: AppColors.accent),
          );
        }
        return _PreviewPanel(
          label: 'Preview',
          subtitle: 'Tap Start to open preview',
          borderRadius: borderRadius,
        );
      case VideoStreamState.connecting:
        return _PreviewPanel(
          label: 'Connecting Camera...',
          borderRadius: borderRadius,
          child: const CircularProgressIndicator(color: AppColors.accent),
        );
      case VideoStreamState.buffering:
        return _PreviewPanel(
          label: 'Buffering...',
          borderRadius: borderRadius,
          child: const CircularProgressIndicator(color: AppColors.accent),
        );
      case VideoStreamState.error:
        return _PreviewPanel(
          label: 'Stream Error',
          subtitle: stream.lastError ??
              live.errorMessage ??
              player.errorMessage ??
              'Stream failed',
          foreground: AppColors.disconnected,
          borderRadius: borderRadius,
        );
      case VideoStreamState.playing:
        return _PlayingSurface(
          player: player,
          live: live,
          overlay: overlay,
          borderRadius: borderRadius,
        );
    }
  }
}

class _PlayingSurface extends StatelessWidget {
  const _PlayingSurface({
    required this.player,
    required this.live,
    required this.borderRadius,
    this.overlay,
  });

  final VideoPlayerManager player;
  final CameraLiveManager live;
  final double borderRadius;
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    final Widget content;
    switch (player.state) {
      case VideoPlayerState.playing:
      case VideoPlayerState.paused:
      case VideoPlayerState.ready:
      case VideoPlayerState.initializing:
        content = player.buildView();
      case VideoPlayerState.idle:
        // Prefer adapter surface (Web shows Media Bridge status) over a
        // dead-end "Loading" panel while CameraLiveManager recovers play().
        content = Stack(
          fit: StackFit.expand,
          children: [
            player.buildView(),
            const ColoredBox(
              color: Color(0x66000000),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: AppColors.accent),
                    SizedBox(height: 12),
                    Text(
                      'Starting preview…',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      case VideoPlayerState.error:
        content = _PreviewPanel(
          label: 'Stream Error',
          subtitle: player.errorMessage ??
              live.errorMessage ??
              'Player failed',
          foreground: AppColors.disconnected,
        );
    }

    final showOverlay = overlay != null;

    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: content),
          if (showOverlay) Positioned.fill(child: overlay!),
        ],
      ),
    );
  }
}

class _PreviewPanel extends StatelessWidget {
  const _PreviewPanel({
    required this.label,
    this.subtitle,
    this.child,
    this.foreground = AppColors.textPrimary,
    this.borderRadius = 14,
  });

  final String label;
  final String? subtitle;
  final Widget? child;
  final Color foreground;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: AppColors.preview,
        borderRadius: BorderRadius.circular(borderRadius),
        border: borderRadius > 0
            ? Border.all(color: AppColors.border)
            : null,
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (child != null) ...[
                child!,
                const SizedBox(height: 16),
              ],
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
