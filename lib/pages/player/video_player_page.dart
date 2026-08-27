import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../app/app_dependencies.dart';
import '../../app/layout_orientation.dart';
import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../data/playback_memory_cache.dart';
import '../../models/video_download.dart';
import '../../models/video_model.dart';
import '../../widgets/control_button.dart';
import '../../widgets/page_scroll.dart';
import '../../widgets/playback_action_sheet.dart';

/// Playback layout mirrors [RecordPage]: 16:9 preview + controls below
/// (portrait), full-bleed preview + floating chrome (landscape).
class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({super.key, this.video, this.playUrl});

  final VideoFile? video;
  final String? playUrl;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  static const double _previewAspectRatio = 16 / 9;
  /// Reserved space under the video for scrubber row (time | slider | time).
  static const double _progressReserve = 32;
  static const double _controlsH = 64;
  static const double _gap = 16;

  Player? _player;
  VideoController? _controller;
  final List<StreamSubscription<dynamic>> _subs = [];
  VideoFile? _currentVideo;
  String? _currentPlayUrl;
  var _playing = false;
  var _ready = false;
  var _switching = false;
  /// Landscape: filename / menu / progress / Play visible; auto-hides 1s after play.
  var _landscapeChromeVisible = true;
  Timer? _chromeHideTimer;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  String? _error;

  List<VideoFile> get _playlist {
    final folders = PlaybackMemoryCache.folders;
    if (folders == null || folders.isEmpty) {
      final v = _currentVideo;
      return v == null ? const [] : [v];
    }
    return [for (final f in folders) ...f.videos];
  }

  int get _index {
    final path = _currentVideo?.remotePath ?? '';
    if (path.isEmpty) return -1;
    return _playlist.indexWhere((v) => v.remotePath == path);
  }

  VideoFile? get _prevVideo {
    final i = _index;
    if (i <= 0) return null;
    return _playlist[i - 1];
  }

  VideoFile? get _nextVideo {
    final i = _index;
    if (i < 0 || i >= _playlist.length - 1) return null;
    return _playlist[i + 1];
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      LayoutOrientation.ensurePortrait(context);
      final args = ModalRoute.of(context)?.settings.arguments;
      if (widget.video != null) {
        _currentVideo = widget.video;
        _currentPlayUrl = widget.playUrl;
      } else if (args is PlaybackPlayArgs) {
        _currentVideo = args.video;
        _currentPlayUrl = args.playUrl;
      } else if (args is VideoFile) {
        _currentVideo = args;
      }
      unawaited(_open());
    });
  }

  Future<void> _open() async {
    final url = _currentPlayUrl;
    if (url == null || url.isEmpty) {
      setState(() => _error = 'No playable URL');
      return;
    }
    try {
      if (_player == null) {
        final player = Player(
          configuration: const PlayerConfiguration(
            protocolWhitelist: [
              'file',
              'http',
              'https',
              'tcp',
              'tls',
              'data',
            ],
            bufferSize: 8 * 1024 * 1024,
          ),
        );
        final controller = VideoController(player);
        _subs.addAll([
          player.stream.playing.listen(_onPlayingChanged),
          player.stream.position.listen((position) {
            if (mounted) setState(() => _position = position);
          }),
          player.stream.duration.listen((duration) {
            if (mounted) setState(() => _duration = duration);
          }),
        ]);
        _player = player;
        _controller = controller;
      }
      await _player!.open(Media(url), play: true);
      await _player!.setSubtitleTrack(SubtitleTrack.no());
      // Ensure autoplay after prev/next switch (some backends ignore play:true).
      await _player!.play();
      if (!mounted) return;
      setState(() {
        _ready = true;
        _playing = true;
        _error = null;
        _position = Duration.zero;
      });
      _armLandscapeChromeHide();
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    }
  }

  void _onPlayingChanged(bool playing) {
    if (!mounted) return;
    setState(() => _playing = playing);
    if (playing) {
      _armLandscapeChromeHide();
    } else {
      _chromeHideTimer?.cancel();
      setState(() => _landscapeChromeVisible = true);
    }
  }

  void _armLandscapeChromeHide() {
    _chromeHideTimer?.cancel();
    if (!_landscapeChromeVisible) {
      setState(() => _landscapeChromeVisible = true);
    }
    _chromeHideTimer = Timer(const Duration(seconds: 1), () {
      if (mounted && _playing) {
        setState(() => _landscapeChromeVisible = false);
      }
    });
  }

  Future<void> _switchTo(VideoFile video, String playUrl) async {
    if (_switching) return;
    _switching = true;
    setState(() {
      _currentVideo = video;
      _currentPlayUrl = playUrl;
      _ready = false;
      _error = null;
      _position = Duration.zero;
      _duration = Duration.zero;
    });
    try {
      await _open();
    } finally {
      _switching = false;
    }
  }

  /// Download (if needed) then play adjacent video in the Playback list.
  Future<void> _goAdjacent(int delta) async {
    if (_switching) return;
    final target = delta < 0 ? _prevVideo : _nextVideo;
    if (target == null || target.remotePath.isEmpty) return;

    final cached = PlaybackMemoryCache.playUrlFor(target.remotePath);
    if (cached != null && cached.isNotEmpty) {
      await _switchTo(target, cached);
      return;
    }

    final playUrl = await Navigator.pushNamed(
      context,
      AppRoutes.download,
      arguments: target,
    );
    if (!mounted) return;
    if (playUrl is! String || playUrl.isEmpty) return;
    await _switchTo(target, playUrl);
  }

  @override
  void dispose() {
    _chromeHideTimer?.cancel();
    for (final sub in _subs) {
      unawaited(sub.cancel());
    }
    _subs.clear();
    _player?.dispose();
    super.dispose();
  }

  /// Idle / paused → Play. Playing → Stop (pause + seek to start).
  Future<void> _onPlayStop() async {
    final player = _player;
    if (player == null) return;
    if (_playing) {
      await player.pause();
      await player.seek(Duration.zero);
    } else {
      await player.play();
    }
  }

  /// Tap on the video surface: pause ↔ play (does not seek to start).
  Future<void> _onVideoTapToggle() async {
    final player = _player;
    if (player == null || !_ready || _switching) return;
    if (_playing) {
      await player.pause();
    } else {
      await player.play();
    }
  }

  void _handleBack() {
    LayoutOrientation.ensurePortrait(context);
    Navigator.of(context).pop();
  }

  Future<void> _openActions() async {
    final video = _currentVideo;
    if (video == null) return;
    final action = await showPlaybackActionSheet(context);
    if (!mounted || action == null || action == PlaybackSheetAction.cancel) {
      return;
    }
    switch (action) {
      case PlaybackSheetAction.viewDetails:
        await showPlaybackVideoDetails(context, video: video);
      case PlaybackSheetAction.saveToPhotos:
        _toast('Save to Photos — coming soon');
      case PlaybackSheetAction.share:
        _toast('Share — coming soon');
      case PlaybackSheetAction.airPlay:
        _toast('AirPlay — coming soon');
      case PlaybackSheetAction.delete:
        await _confirmAndDelete(video);
      case PlaybackSheetAction.cancel:
        break;
    }
  }

  Future<void> _confirmAndDelete(VideoFile video) async {
    final confirmed = await confirmPlaybackDelete(context, video: video);
    if (!mounted || !confirmed) return;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return const PopScope(
          canPop: false,
          child: Center(
            child: Card(
              color: AppColors.surfaceElevated,
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: AppColors.accent),
                    SizedBox(height: 16),
                    Text(
                      'Deleting…',
                      style: TextStyle(color: AppColors.textPrimary),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    try {
      await AppDependencies.camera.deleteVideo(video.remotePath);
      PlaybackMemoryCache.removeVideo(video.remotePath);
      if (!mounted) return;
      Navigator.of(context).pop(); // dismiss progress
      LayoutOrientation.ensurePortrait(context);
      Navigator.of(context).pop(true); // back to Playback list
    } catch (error) {
      if (!mounted) return;
      Navigator.of(context).pop(); // dismiss progress
      _toast('Delete failed: $error');
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _seekTo(double fraction) async {
    final player = _player;
    if (player == null || _duration <= Duration.zero) return;
    final ms = (_duration.inMilliseconds * fraction).round();
    await player.seek(Duration(milliseconds: ms));
  }

  static String _fmt(Duration d) {
    final total = d.inSeconds;
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    final h = d.inHours;
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:$m:$s';
    }
    return '$m:$s';
  }

  Widget _navArrow({
    required IconData icon,
    required VoidCallback? onPressed,
  }) {
    if (onPressed == null) return const SizedBox.shrink();
    return Material(
      color: Colors.black54,
      shape: const CircleBorder(),
      child: IconButton(
        icon: Icon(icon, color: Colors.white, size: 28),
        onPressed: onPressed,
      ),
    );
  }

  Widget _previewSurface({
    required bool showBorder,
    required bool landscape,
  }) {
    Widget child;
    if (_error != null) {
      child = ColoredBox(
        color: Colors.black,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _error!,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70),
            ),
          ),
        ),
      );
    } else if (!_ready || _controller == null) {
      child = const ColoredBox(
        color: Colors.black,
        child: Center(child: CircularProgressIndicator()),
      );
    } else {
      child = Video(
        controller: _controller!,
        controls: NoVideoControls,
        subtitleViewConfiguration: const SubtitleViewConfiguration(
          visible: false,
        ),
      );
    }

    // Portrait: arrows only when paused. Landscape: also keep for 1s after play.
    final showArrows = _ready &&
        _error == null &&
        (!_playing || (landscape && _landscapeChromeVisible));
    // Landscape filename stays through the 1s grace after play starts.
    final showLandscapeTitle = landscape &&
        _ready &&
        _error == null &&
        _currentVideo != null &&
        (!_playing || _landscapeChromeVisible);
    final prev = _prevVideo;
    final next = _nextVideo;

    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        if (_ready && _error == null)
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => unawaited(_onVideoTapToggle()),
            ),
          ),
        if (showLandscapeTitle)
          Positioned(
            top: 12,
            left: 56,
            right: 56,
            child: IgnorePointer(
              child: Text(
                _currentVideo!.name,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  shadows: [
                    Shadow(blurRadius: 6, color: Colors.black87),
                  ],
                ),
              ),
            ),
          ),
        if (showArrows && prev != null)
          Positioned(
            left: 8,
            top: 0,
            bottom: 0,
            child: Center(
              child: _navArrow(
                icon: Icons.chevron_left,
                onPressed: () => unawaited(_goAdjacent(-1)),
              ),
            ),
          ),
        if (showArrows && next != null)
          Positioned(
            right: 8,
            top: 0,
            bottom: 0,
            child: Center(
              child: _navArrow(
                icon: Icons.chevron_right,
                onPressed: () => unawaited(_goAdjacent(1)),
              ),
            ),
          ),
        if (showBorder)
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.border, width: 1),
              ),
              child: const SizedBox.expand(),
            ),
          ),
      ],
    );
  }

  /// Scrubber with current / total time at the two ends (portrait + landscape).
  Widget _progressBar({bool onDark = false}) {
    final totalMs = _duration.inMilliseconds;
    final posMs = _position.inMilliseconds.clamp(0, totalMs < 0 ? 0 : totalMs);
    final value = totalMs <= 0 ? 0.0 : (posMs / totalMs).clamp(0.0, 1.0);
    final timeStyle = TextStyle(
      color: onDark ? Colors.white70 : AppColors.textSecondary,
      fontSize: 11,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          Text(_fmt(_position), style: timeStyle),
          Expanded(
            child: SizedBox(
              height: 28,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 6),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 12),
                  activeTrackColor: AppColors.accent,
                  inactiveTrackColor:
                      onDark ? Colors.white24 : AppColors.border,
                  thumbColor: AppColors.accent,
                ),
                child: Slider(
                  value: value,
                  onChanged: !_ready || totalMs <= 0
                      ? null
                      : (v) => unawaited(_seekTo(v)),
                ),
              ),
            ),
          ),
          Text(_fmt(_duration), style: timeStyle),
        ],
      ),
    );
  }

  Widget _playStopButton() {
    return ControlButton(
      label: _playing ? 'Stop' : 'Play',
      icon: _playing ? Icons.stop : Icons.play_arrow,
      expanded: false,
      onPressed: _ready && !_switching ? _onPlayStop : null,
    );
  }

  Widget _buildPortraitBody(BoxConstraints constraints) {
    final bottomBlock = _progressReserve + _gap + _controlsH;
    final maxPreviewH =
        (constraints.maxHeight - bottomBlock).clamp(80.0, double.infinity);
    final idealPreviewH = constraints.maxWidth / _previewAspectRatio;
    final previewH =
        idealPreviewH > maxPreviewH ? maxPreviewH : idealPreviewH;

    return Column(
      children: [
        const Spacer(flex: 2),
        SizedBox(
          width: constraints.maxWidth,
          height: previewH,
          child: _previewSurface(showBorder: true, landscape: false),
        ),
        _progressBar(),
        SizedBox(height: _gap),
        SizedBox(
          height: _controlsH,
          child: Center(child: _playStopButton()),
        ),
        const Spacer(flex: 3),
      ],
    );
  }

  Widget _buildLandscapeBody() {
    // Same rule as filename / progress: idle or paused, or ~1s after play.
    final showChrome = !_playing || _landscapeChromeVisible;

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: _previewSurface(showBorder: false, landscape: true),
        ),
        // Back stays available while playing (exit without pausing first).
        Positioned(
          left: 8,
          top: 8,
          child: SafeArea(
            right: false,
            bottom: false,
            child: Material(
              color: Colors.black45,
              shape: const CircleBorder(),
              child: IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: _handleBack,
              ),
            ),
          ),
        ),
        if (showChrome)
          Positioned(
            right: 8,
            top: 8,
            child: SafeArea(
              left: false,
              bottom: false,
              child: Material(
                color: Colors.black45,
                shape: const CircleBorder(),
                child: IconButton(
                  tooltip: 'More',
                  icon: const Icon(Icons.more_horiz, color: Colors.white),
                  onPressed: () => unawaited(_openActions()),
                ),
              ),
            ),
          ),
        if (showChrome)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black54,
                  ],
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _playStopButton(),
                      const SizedBox(height: 8),
                      _progressBar(onDark: true),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final video = _currentVideo;
    final isLandscape = LayoutOrientation.isLandscapeOf(context);
    final title = video?.name ?? 'Video Player';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBack();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: isLandscape
            ? null
            : AppBar(
                backgroundColor: AppColors.surface,
                foregroundColor: AppColors.textPrimary,
                title: Text(title),
                leading: IconButton(
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back),
                  onPressed: _handleBack,
                ),
                actions: [
                  IconButton(
                    tooltip: 'More',
                    icon: const Icon(Icons.more_horiz),
                    onPressed: () => unawaited(_openActions()),
                  ),
                ],
              ),
        body: Semantics(
          label: 'Video Player',
          container: true,
          child: NonScrollablePageBody(
            child: SafeArea(
              left: false,
              right: false,
              top: !isLandscape,
              bottom: !isLandscape,
              child: isLandscape
                  ? _buildLandscapeBody()
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        return _buildPortraitBody(constraints);
                      },
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
