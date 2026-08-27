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
///
/// Keep-zone remount (Record ↔ Home ↔ Adjust): if the RTSP session is still
/// open and a frame was painted before, show immediately. Fresh-frame await /
/// drop-buffers only when there is no usable session.
class LivePreviewWidget extends StatefulWidget {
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
  State<LivePreviewWidget> createState() => _LivePreviewWidgetState();
}

class _LivePreviewWidgetState extends State<LivePreviewWidget> {
  @override
  void initState() {
    super.initState();
    _armFreshFrameIfNeeded();
  }

  @override
  void didUpdateWidget(covariant LivePreviewWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.liveManager, widget.liveManager)) {
      _armFreshFrameIfNeeded();
    }
  }

  void _armFreshFrameIfNeeded() {
    final live = widget.liveManager;
    final player = live.playerManager;
    // Mode-switch pause (pre-Adjust:Exit): never show last texture.
    if (player.isPausedForModeSwitch) {
      player.beginAwaitingFreshFrame();
      return;
    }
    // Keep-zone remount (Adjust/Record ↔ Home): session still open and we
    // already painted once → show immediately. Do NOT require isPreviewReady
    // (Adjust:Exit briefly stalls the clock and would force a useless flush).
    if (live.isPreviewing && player.hasRenderedFrame) {
      return;
    }
    // Headless Home warm / open session without a painted frame yet: attach VO
    // only — no drop-buffers.
    if (live.isPreviewing || live.isPreviewReady) {
      return;
    }
    player.beginAwaitingFreshFrame();
  }

  @override
  Widget build(BuildContext context) {
    final live = widget.liveManager;
    return ListenableBuilder(
      listenable: Listenable.merge([
        live,
        live.streamManager,
        live.playerManager,
      ]),
      builder: (context, _) {
        return _buildBody(
          live.streamManager,
          live.playerManager,
          live,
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
        borderRadius: widget.borderRadius,
      );
    }

    // Keep an opaque spinner for the whole open/recover / mode-switch gap —
    // do not paint a freeze while paused or before the first fresh frame.
    final waitingForPicture = (player.isPausedForModeSwitch ||
            !player.hasRenderedFrame) &&
        player.state != VideoPlayerState.error &&
        live.state != CameraLiveState.error;

    switch (stream.state) {
      case VideoStreamState.idle:
      case VideoStreamState.stopped:
        if (player.state == VideoPlayerState.playing ||
            player.state == VideoPlayerState.ready ||
            player.state == VideoPlayerState.initializing ||
            live.state == CameraLiveState.starting ||
            live.state == CameraLiveState.stopping ||
            waitingForPicture) {
          return _PlayingSurface(
            player: player,
            live: live,
            overlay: widget.overlay,
            borderRadius: widget.borderRadius,
            waitingForPicture: waitingForPicture,
          );
        }
        return _PreviewPanel(
          label: 'Preview',
          subtitle: 'Tap Start to open preview',
          borderRadius: widget.borderRadius,
        );
      case VideoStreamState.connecting:
      case VideoStreamState.buffering:
        return _PlayingSurface(
          player: player,
          live: live,
          overlay: widget.overlay,
          borderRadius: widget.borderRadius,
          waitingForPicture: true,
        );
      case VideoStreamState.error:
        return _PreviewPanel(
          label: 'Stream Error',
          subtitle: stream.lastError ??
              live.errorMessage ??
              player.errorMessage ??
              'Stream failed',
          foreground: AppColors.disconnected,
          borderRadius: widget.borderRadius,
        );
      case VideoStreamState.playing:
        return _PlayingSurface(
          player: player,
          live: live,
          overlay: widget.overlay,
          borderRadius: widget.borderRadius,
          waitingForPicture: waitingForPicture,
        );
    }
  }
}

class _PlayingSurface extends StatelessWidget {
  const _PlayingSurface({
    required this.player,
    required this.live,
    required this.borderRadius,
    required this.waitingForPicture,
    this.overlay,
  });

  final VideoPlayerManager player;
  final CameraLiveManager live;
  final double borderRadius;
  final bool waitingForPicture;
  final Widget? overlay;

  @override
  Widget build(BuildContext context) {
    final Widget content;
    switch (player.state) {
      case VideoPlayerState.playing:
      case VideoPlayerState.paused:
      case VideoPlayerState.ready:
      case VideoPlayerState.initializing:
      case VideoPlayerState.idle:
        content = player.buildView();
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

    // Never paint Video while waiting — warm RTSP still holds the last
    // texture; Stack overlay can lose one frame to that freeze on remount.
    // Visibility(maintainState) keeps the platform view alive for VO attach.
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: Visibility(
              visible: !waitingForPicture,
              maintainState: true,
              maintainAnimation: true,
              maintainSize: true,
              child: content,
            ),
          ),
          if (waitingForPicture)
            const Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: AppColors.preview,
                  child: Center(
                    child: CircularProgressIndicator(color: AppColors.accent),
                  ),
                ),
              ),
            ),
          if (showOverlay && !waitingForPicture)
            Positioned.fill(child: overlay!),
        ],
      ),
    );
  }
}

class _PreviewPanel extends StatelessWidget {
  const _PreviewPanel({
    required this.label,
    this.subtitle,
    this.foreground = AppColors.textPrimary,
    this.borderRadius = 14,
  });

  final String label;
  final String? subtitle;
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
