import 'dart:convert';

import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../data/playback_memory_cache.dart';
import '../models/video_model.dart';

/// Square thumbnail tile for the Playback grid.
class VideoThumbnail extends StatelessWidget {
  const VideoThumbnail({
    super.key,
    required this.video,
    required this.onTap,
    this.selectionMode = false,
    this.selected = false,
  });

  final VideoFile video;
  final VoidCallback onTap;
  final bool selectionMode;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    Widget preview;
    if (video.hasJpegThumbnail) {
      try {
        final path = video.remotePath;
        final cached =
            path.isNotEmpty ? PlaybackMemoryCache.getThumb(path) : null;
        final bytes = cached ?? base64Decode(video.thumbnailBase64!);
        if (path.isNotEmpty && cached == null) {
          PlaybackMemoryCache.putThumb(path, bytes);
        }
        preview = Image.memory(
          bytes,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (context, error, stackTrace) =>
              const _ThumbPlaceholder(),
        );
      } catch (_) {
        preview = const _ThumbPlaceholder();
      }
    } else {
      preview = const _ThumbPlaceholder();
    }

    return AspectRatio(
      aspectRatio: 1,
      child: Semantics(
        button: true,
        label: 'video ${video.name}',
        selected: selectionMode && selected,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Ink(
            decoration: BoxDecoration(
              color: AppColors.preview,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: selectionMode && selected
                    ? AppColors.accent
                    : AppColors.border,
                width: 2,
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(9),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  preview,
                  Positioned(
                    right: 5,
                    bottom: 5,
                    child: ExcludeSemantics(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          video.durationLabel,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 5,
                    right: (PlaybackMemoryCache.isDownloaded(video.remotePath) ||
                            video.downloaded)
                        ? 30
                        : 5,
                    top: 5,
                    child: ExcludeSemantics(
                      child: Text(
                        video.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 11,
                          shadows: [
                            Shadow(blurRadius: 4, color: Colors.black87),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (PlaybackMemoryCache.isDownloaded(video.remotePath) ||
                      video.downloaded)
                    Positioned(
                      right: 4,
                      top: 4,
                      child: ExcludeSemantics(
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.black87,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: AppColors.accent,
                              width: 1,
                            ),
                          ),
                          child: const Icon(
                            Icons.download_done_rounded,
                            color: AppColors.accent,
                            size: 16,
                          ),
                        ),
                      ),
                    ),
                  if (selectionMode)
                    Positioned(
                      left: 5,
                      bottom: 5,
                      child: ExcludeSemantics(
                        child: _SelectMark(selected: selected),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectMark extends StatelessWidget {
  const _SelectMark({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: selected ? AppColors.accent : Colors.black54,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 1.5),
      ),
      child: selected
          ? const Icon(Icons.check, color: Colors.white, size: 14)
          : null,
    );
  }
}

class _ThumbPlaceholder extends StatelessWidget {
  const _ThumbPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: AppColors.preview,
      child: Center(
        child: Icon(
          Icons.play_circle_outline,
          color: AppColors.textSecondary,
          size: 36,
        ),
      ),
    );
  }
}
