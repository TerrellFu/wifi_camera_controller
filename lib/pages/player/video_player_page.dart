import 'package:flutter/material.dart';

import '../../app/layout_orientation.dart';
import '../../app/theme.dart';
import '../../models/video_model.dart';
import '../../widgets/control_button.dart';
import '../../widgets/page_scroll.dart';
import '../../widgets/preview_area.dart';

class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({super.key, this.video});

  final VideoFile? video;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  bool _playing = false;

  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments;
    final video = widget.video ?? (args is VideoFile ? args : null);
    final isLandscape = LayoutOrientation.isLandscapeOf(context);
    final title = video?.name ?? 'Video Player';
    final overlay = video == null
        ? null
        : Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: Colors.black54,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${video.name}  ·  ${video.resolutionLabel}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          );

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: isLandscape
          ? null
          : AppBar(
              backgroundColor: AppColors.surface,
              foregroundColor: AppColors.textPrimary,
              title: Text(title),
            ),
      body: NonScrollablePageBody(
        child: SafeArea(
          child: isLandscape
              ? Stack(
                  children: [
                    Positioned.fill(
                      child: PreviewArea(
                        label: '16:9 Video Area',
                        maximized: true,
                        overlay: overlay,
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
                      left: 0,
                      right: 0,
                      bottom: 16,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          ControlButton(
                            label: _playing ? 'Pause' : 'Play',
                            icon: _playing ? Icons.pause : Icons.play_arrow,
                            expanded: false,
                            onPressed: () =>
                                setState(() => _playing = !_playing),
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      PreviewArea(
                        label: '16:9 Video Area',
                        overlay: overlay,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        video?.durationLabel ?? '--:--',
                        style: const TextStyle(color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: ControlButton(
                              label: _playing ? 'Pause' : 'Play',
                              icon: _playing ? Icons.pause : Icons.play_arrow,
                              onPressed: () =>
                                  setState(() => _playing = !_playing),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: ControlButton(
                              label: 'Stop',
                              icon: Icons.stop,
                              style: ControlButtonStyle.secondary,
                              onPressed: _playing
                                  ? () => setState(() => _playing = false)
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      const Spacer(),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
