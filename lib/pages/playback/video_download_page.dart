import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_dependencies.dart';
import '../../app/routes.dart';
import '../../app/theme.dart';
import '../../data/playback_memory_cache.dart';
import '../../models/video_download.dart';
import '../../models/video_model.dart';

/// Full-screen download progress — covers the Playback list while active.
///
/// On success: [pushReplacement] to the player so the list never flashes.
/// On cancel/error dismiss: pops with `null`.
class VideoDownloadPage extends StatefulWidget {
  const VideoDownloadPage({super.key, this.video});

  final VideoFile? video;

  @override
  State<VideoDownloadPage> createState() => _VideoDownloadPageState();
}

class _VideoDownloadPageState extends State<VideoDownloadPage> {
  VideoDownloadStatus? _status;
  String? _error;
  Timer? _poll;
  var _started = false;
  var _openingPlayer = false;

  VideoFile? get _video {
    if (widget.video != null) return widget.video;
    final args = ModalRoute.of(context)?.settings.arguments;
    return args is VideoFile ? args : null;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_begin());
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _begin() async {
    if (_started) return;
    _started = true;
    final video = _video;
    if (video == null || video.remotePath.isEmpty) {
      setState(() => _error = 'Missing video path');
      return;
    }

    final cached = PlaybackMemoryCache.playUrlFor(video.remotePath);
    if (cached != null && cached.isNotEmpty) {
      await _openPlayer(video, cached);
      return;
    }

    try {
      final status =
          await AppDependencies.camera.startVideoDownload(video.remotePath);
      if (!mounted) return;
      setState(() => _status = status);
      if (status.done && status.playUrl != null) {
        PlaybackMemoryCache.markDownloaded(video.remotePath, status.playUrl!);
        await _openPlayer(video, status.playUrl!);
        return;
      }
      if (status.failed) {
        setState(() => _error = status.error ?? 'Download failed');
        return;
      }
      _poll = Timer.periodic(const Duration(milliseconds: 250), (_) {
        unawaited(_tick());
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    }
  }

  Future<void> _tick() async {
    final jobId = _status?.jobId;
    final video = _video;
    if (jobId == null || jobId.isEmpty) return;
    try {
      final next =
          await AppDependencies.camera.getVideoDownloadStatus(jobId);
      if (!mounted) return;
      setState(() => _status = next);
      if (next.failed) {
        _poll?.cancel();
        setState(() => _error = next.error ?? 'Download failed');
        return;
      }
      if (next.done && next.playUrl != null) {
        _poll?.cancel();
        if (video != null) {
          PlaybackMemoryCache.markDownloaded(
            video.remotePath,
            next.playUrl!,
          );
          await _openPlayer(video, next.playUrl!);
        }
      }
    } catch (error) {
      if (!mounted) return;
      _poll?.cancel();
      setState(() => _error = error.toString());
    }
  }

  /// Replace download with player — list stays under the stack, no flash.
  Future<void> _openPlayer(VideoFile video, String playUrl) async {
    if (_openingPlayer || !mounted) return;
    _openingPlayer = true;
    await Navigator.of(context).pushReplacementNamed(
      AppRoutes.player,
      arguments: PlaybackPlayArgs(video: video, playUrl: playUrl),
    );
  }

  void _cancel() {
    _poll?.cancel();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final video = _video;
    final status = _status;
    final progress = status?.progress ?? 0.0;
    final pct = (progress * 100).clamp(0, 100).toStringAsFixed(0);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _cancel();
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.surface,
          foregroundColor: AppColors.textPrimary,
          title: Text(video?.name ?? 'Download'),
          leading: IconButton(
            tooltip: 'Cancel',
            icon: const Icon(Icons.close),
            onPressed: _cancel,
          ),
        ),
        body: SafeArea(
          child: Semantics(
            label: _error != null ? 'Download failed' : 'Downloading',
            container: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Column(
                children: [
                  const Spacer(flex: 2),
                  const Icon(
                    Icons.download_rounded,
                    size: 56,
                    color: AppColors.accent,
                  ),
                  const SizedBox(height: 20),
                  Text(
                    _error != null ? 'Download failed' : 'Downloading…',
                    style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    video?.remotePath.split('/').last ?? '',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 28),
                  if (_error != null)
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 13,
                      ),
                    )
                  else ...[
                    LinearProgressIndicator(
                      // Avoid indeterminate mode: polling setState restarts the
                      // sweep animation every tick until total size is known.
                      value: status == null
                          ? 0.0
                          : (status.total <= 0 ? 0.0 : progress),
                      backgroundColor: AppColors.border,
                      color: AppColors.accent,
                      minHeight: 10,
                      borderRadius: BorderRadius.circular(5),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      status == null
                          ? 'Starting…'
                          : status.total <= 0
                              ? (status.received > 0
                                  ? 'Receiving…  ${status.sizeLabel}'
                                  : 'Starting…')
                              : '$pct%  ·  ${status.sizeLabel}',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Time  ${status?.elapsedLabel ?? '00:00'}',
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 14,
                      ),
                    ),
                  ],
                  const Spacer(flex: 3),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: _cancel,
                      child: Text(_error != null ? 'Close' : 'Cancel'),
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
