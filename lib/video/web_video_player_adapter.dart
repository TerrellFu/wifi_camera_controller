import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../config/video_config.dart';
import '../services/media_bridge_client.dart';
import 'video_player_adapter.dart';
import 'web_rtc_player_view_stub.dart'
    if (dart.library.js_interop) 'web_rtc_player_view_web.dart' as webrtc_view;
import 'web_video_player_ui_state.dart';

/// Chrome / Web Phone Shell player.
///
/// Polls Web Media Bridge `GET /status`, then embeds the WebRTC reader
/// (`VideoConfig.webStreamUrl`). Does not open RTSP in the browser.
class WebVideoPlayerAdapter implements VideoPlayerAdapter {
  WebVideoPlayerAdapter({MediaBridgeClient? bridgeClient})
      : _bridge = bridgeClient ?? MediaBridgeClient();

  final MediaBridgeClient _bridge;

  final GlobalKey _rtcHostKey = GlobalKey();

  WebVideoPlayerUiState _uiState = WebVideoPlayerUiState.waitingBridge;
  bool _wantPlay = false;
  String? _error;
  Timer? _pollTimer;
  VoidCallback? _onChanged;

  @override
  VoidCallback? onVideoState;

  @override
  VoidCallback? onNeedsSessionRecover;

  @override
  bool get hasRenderedFrame => _uiState == WebVideoPlayerUiState.playing;

  @override
  bool get isDisplayHealthy => _uiState == WebVideoPlayerUiState.playing;

  @override
  void beginAwaitingFreshFrame() {
    onVideoState?.call();
  }

  @override
  Future<void> pauseForCameraModeSwitch() async {
    // Web MediaMTX path is unchanged; Adjust exit stops preview separately.
  }

  @override
  Future<void> resumeAfterCameraModeSwitch() async {}

  @override
  bool get isPausedForModeSwitch => false;

  WebVideoPlayerUiState get uiState => _uiState;

  void _emit() {
    _onChanged?.call();
    onVideoState?.call();
  }

  void _setUi(WebVideoPlayerUiState next, {String? error}) {
    if (_uiState == next && _error == error) return;
    _uiState = next;
    _error = error;
    _emit();
  }

  /// Optional hook so [VideoPlayerManager] can rebuild when bridge status changes.
  // ignore: use_setters_to_change_properties
  void attachListener(VoidCallback listener) {
    _onChanged = listener;
  }

  Future<void> _refreshBridgeStatus() async {
    final status = await _bridge.fetchStatus(
      timeout: const Duration(milliseconds: 800),
    );
    if (!_wantPlay) {
      _setUi(
        status.available
            ? WebVideoPlayerUiState.bridgeReady
            : WebVideoPlayerUiState.waitingBridge,
        error: status.available
            ? null
            : (status.detail ?? 'Start tools/media_bridge'),
      );
      return;
    }

    if (!status.available) {
      // Keep a live WHEP iframe. Unmounting it drops the MediaMTX reader and
      // sourceOnDemand SETUP-replays :554 — Camera-X1 dies around 15–40s.
      if (_wantPlay && _uiState == WebVideoPlayerUiState.playing) {
        return;
      }
      _setUi(
        WebVideoPlayerUiState.waitingBridge,
        error: status.detail ?? 'Web Media Bridge not available',
      );
      return;
    }

    _setUi(WebVideoPlayerUiState.playing);
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      unawaited(_refreshBridgeStatus());
    });
  }

  @override
  Future<void> initialize() async {
    _error = null;
    _wantPlay = false;
    // Non-blocking: do not delay play() on status HTTP.
    _setUi(WebVideoPlayerUiState.bridgeReady);
    unawaited(_refreshBridgeStatus());
    _startPolling();
  }

  @override
  Future<void> play() async {
    _wantPlay = true;
    // MediaMTX already holds the one camera RTSP TCP (sourceOnDemand: no).
    // POST /rtsp/start replaces that path → SETUP-replay → Camera-X1 dies.
    _setUi(WebVideoPlayerUiState.playing);
    _startPolling();
    unawaited(_refreshBridgeStatus());
  }

  @override
  Future<void> pause() async {
    _wantPlay = false;
    if (_uiState == WebVideoPlayerUiState.playing) {
      _setUi(WebVideoPlayerUiState.bridgeReady);
    }
  }

  @override
  Future<void> dispose() async {
    _pollTimer?.cancel();
    _pollTimer = null;
    _wantPlay = false;
    _uiState = WebVideoPlayerUiState.waitingBridge;
    _error = null;
    _onChanged = null;
    // releaseRemoteSource is also invoked by VideoPlayerManager.disposePlayer.
  }

  @override
  Future<void> releaseRemoteSource() async {
    // Do not POST /rtsp/stop. MediaMTX path replace → publisher is a TCP RST
    // on :554 and freezes Camera-X1. Chrome only owns the WebRTC viewer.
  }

  @override
  Widget buildView() {
    return _WebVideoPlayerView(
      adapter: this,
    );
  }
}

class _WebVideoPlayerView extends StatefulWidget {
  const _WebVideoPlayerView({required this.adapter});

  final WebVideoPlayerAdapter adapter;

  @override
  State<_WebVideoPlayerView> createState() => _WebVideoPlayerViewState();
}

class _WebVideoPlayerViewState extends State<_WebVideoPlayerView> {
  @override
  void initState() {
    super.initState();
    widget.adapter.attachListener(_onAdapterChanged);
  }

  @override
  void didUpdateWidget(covariant _WebVideoPlayerView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.adapter != widget.adapter) {
      oldWidget.adapter.attachListener(() {});
      widget.adapter.attachListener(_onAdapterChanged);
    }
  }

  void _onAdapterChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.adapter.attachListener(() {});
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final adapter = widget.adapter;
    switch (adapter._uiState) {
      case WebVideoPlayerUiState.waitingBridge:
        return _StatusPanel(
          title: 'Waiting for Web Media Bridge',
          subtitle: adapter._error ??
              'Run tools\\media_bridge\\start_media_bridge.bat\n'
                  '${VideoConfig.mediaBridgeStatusUrl}',
        );
      case WebVideoPlayerUiState.bridgeReady:
        return const _StatusPanel(
          title: 'Bridge ready',
          subtitle: 'Starting WebRTC preview…',
        );
      case WebVideoPlayerUiState.error:
        return _StatusPanel(
          title: 'Web Stream Error',
          subtitle: adapter._error ?? 'Unknown error',
          accent: AppColors.disconnected,
        );
      case WebVideoPlayerUiState.playing:
        if (!kIsWeb) {
          return const _StatusPanel(
            title: 'WebRTC is Chrome-only',
            subtitle: 'Use Android RtspVideoPlayerAdapter on device',
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(0),
          child: Stack(
            fit: StackFit.expand,
            children: [
              const ColoredBox(color: AppColors.preview),
              SizedBox.expand(
                child: webrtc_view.WebRtcPlayerHost(key: adapter._rtcHostKey),
              ),
            ],
          ),
        );
    }
  }
}

class _StatusPanel extends StatelessWidget {
  const _StatusPanel({
    required this.title,
    required this.subtitle,
    this.accent = AppColors.accent,
  });

  final String title;
  final String subtitle;
  final Color accent;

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
              if (accent == AppColors.accent)
                const Padding(
                  padding: EdgeInsets.only(bottom: 16),
                  child: CircularProgressIndicator(color: AppColors.accent),
                )
              else
                Icon(Icons.error_outline, color: accent, size: 36),
              Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: accent == AppColors.disconnected
                      ? AppColors.disconnected
                      : AppColors.textPrimary,
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
